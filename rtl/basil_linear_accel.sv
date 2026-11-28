/**************************************************************************************
*   File Name   : basil_linear_accel.sv
*   Description : top component of the accelerator connecting CSR slave, OBI slave,
*                 datapath and control
*
*   C (4x4) = A (4xK) * B (Kx4) + bias, int8 operands, int32 accumulation,
*   optional requantization to int8. One output tile per START.
*
*   - CSRs (reggen, data/accel.hjson) configure and start a run.
*   - The OBI slave gives the CPU access to the internal SRAM: it loads A, B
*     and the bias, and reads C back.
*   - Three SRAM banks of 256 x 128 bit, 32 bit A ports for OBI and 128 bit
*     B ports for the datapath:
*       bank 0: activations A   (activation_reader)
*       bank 1: weights + bias  (weight_and_bias_reader)
*       bank 2: outputs C       (output_writer)
*   - controller sequences one tile, compute_tree holds the 4x4 PE array.
*   - compute_tree runs on a gated clock, enabled only while a run is in
*     flight (and during reset, so its synchronous reset takes effect).
*   Author      : Erfan Taheri
**************************************************************************************/
`default_nettype none

module basil_linear_accel #(
    parameter type reg_req_t  = basil_linear_accel_pkg::reg_req_t,
    parameter type reg_rsp_t  = basil_linear_accel_pkg::reg_rsp_t,
    parameter type obi_req_t  = linear_obi_pkg::obi_req_t,
    parameter type obi_rsp_t  = linear_obi_pkg::obi_resp_t,

    parameter int AW = 6,
    // Kept for the testbench's parameter list only. The SRAM always answers
    // one cycle after the grant, the OBI adapter needs no delay setting.
    parameter int unsigned MEM_DELAY = 1
) (
    input  wire logic clk_i,
    input  wire logic rst_ni,

    // CSR slave interface
    input  wire reg_req_t reg_req_i,
    output reg_rsp_t      reg_rsp_o,

    // OBI slave interface
    input  wire obi_req_t obi_req_i,
    output obi_rsp_t      obi_rsp_o,

    // Return an error for unmapped CSR accesses
    input  wire logic devmode_i
);

    import basil_linear_accel_reg_pkg::*;
    import basil_sram_pkg::sram_a_req_t;
    import basil_sram_pkg::sram_a_rsp_t;
    import basil_sram_pkg::sram_b_req_t;
    import basil_sram_pkg::sram_b_rsp_t;
    import basil_sram_pkg::NUM_BANKS;
    import basil_sram_pkg::BANK_WORDS;

    localparam int ROW_PE  = basil_linear_accel_pkg::ROW_PE;
    localparam int COL_PE  = basil_linear_accel_pkg::COL_PE;
    localparam int IN_W    = basil_linear_accel_pkg::IN_W;
    localparam int NUM_MUL = basil_linear_accel_pkg::NUM_MUL;
    localparam int ACC_W   = basil_linear_accel_pkg::ACC_W;
    localparam int SHIFT_W = basil_linear_accel_pkg::SHIFT_W;

    localparam int OFFSET_W  = $clog2(BANK_WORDS[0]);
    localparam int COL_SEL_W = $clog2(COL_PE);
    localparam int ROW_SEL_W = $clog2(ROW_PE);

    if (NUM_BANKS != 3) begin : check_banks
        $fatal(1, "basil_linear_accel: expects 3 SRAM banks (A, B + bias, C)");
    end
    if (BANK_WORDS[0] != BANK_WORDS[1] || BANK_WORDS[1] != BANK_WORDS[2]) begin : check_depth
        $fatal(1, "basil_linear_accel: the controller uses one offset width for all banks");
    end

    // ---------------------------------------------------------------------
    // CSR register block
    // ---------------------------------------------------------------------
    basil_linear_accel_reg2hw_t reg2hw;
    basil_linear_accel_hw2reg_t hw2reg;

    basil_linear_accel_reg_top #(
        .reg_req_t (reg_req_t),
        .reg_rsp_t (reg_rsp_t),
        .AW        (AW)
    ) u_reg_top (
        .clk_i     (clk_i),
        .rst_ni    (rst_ni),

        .reg_req_i (reg_req_i),
        .reg_rsp_o (reg_rsp_o),

        .reg2hw    (reg2hw),
        .hw2reg    (hw2reg),

        .devmode_i (devmode_i)
    );

    // prim_subreg registers qe together with q, so q & qe is a clean one
    // cycle pulse on every write of 1
    logic start_pulse, clear_pulse, reset_pulse;
    assign start_pulse = reg2hw.ctrl.start.q & reg2hw.ctrl.start.qe;
    assign clear_pulse = reg2hw.ctrl.clear.q & reg2hw.ctrl.clear.qe;
    assign reset_pulse = reg2hw.ctrl.reset.q & reg2hw.ctrl.reset.qe;

    logic requant_set, bias_en;
    assign requant_set = reg2hw.cfg.requant_en.q;
    assign bias_en     = reg2hw.cfg.bias_en.q;

    // ---------------------------------------------------------------------
    // Memory: OBI -> A ports, readers / writer -> B ports
    // ---------------------------------------------------------------------
    sram_a_req_t          a_req [NUM_BANKS];
    sram_a_rsp_t          a_rsp [NUM_BANKS];
    sram_b_req_t          b_req [NUM_BANKS];
    sram_b_rsp_t          b_rsp [NUM_BANKS];
    logic [NUM_BANKS-1:0] bank_busy;

    linear_obi_to_sram #(
        .obi_req_t (obi_req_t),
        .obi_rsp_t (obi_rsp_t)
    ) u_obi2mem (
        .obi_req_i  (obi_req_i),
        .obi_rsp_o  (obi_rsp_o),
        .sram_req_o (a_req),
        .sram_rsp_i (a_rsp)
    );

    sram_wrapper u_sram (
        .clk_i       (clk_i),
        .rst_ni      (rst_ni),
        .a_req_i     (a_req),
        .a_rsp_o     (a_rsp),
        .b_req_i     (b_req),
        .b_rsp_o     (b_rsp),
        .bank_busy_o (bank_busy)
    );

    // controller <-> readers / writer
    logic                   read_activation, read_weight, read_bias, write;
    logic [OFFSET_W-1:0]    read_offset, bias_offset, write_offset;
    logic                   act_ready, act_valid, act_error;
    logic                   w_ready, w_valid, w_error;
    logic                   write_ready, write_done, write_error;

    logic [NUM_MUL*IN_W-1:0] activation_array [0:ROW_PE-1];
    logic [NUM_MUL*IN_W-1:0] weight_array     [0:COL_PE-1];
    logic [ACC_W-1:0]        output_array     [0:ROW_PE-1];

    activation_reader #(
        .ROW_PE   (ROW_PE),
        .IN_W     (IN_W),
        .NUM_MUL  (NUM_MUL),
        .OFFSET_W (OFFSET_W)
    ) u_act_reader (
        .read_activation   (read_activation),
        .activation_offset (read_offset),
        .base_addr_i       (reg2hw.src_a_offset.address.q),
        .b_req_o           (b_req[0]),
        .b_rsp_i           (b_rsp[0]),
        .read_ready        (act_ready),
        .read_valid        (act_valid),
        .read_error        (act_error),
        .activation_array  (activation_array)
    );

    weight_and_bias_reader #(
        .COL_PE   (COL_PE),
        .IN_W     (IN_W),
        .NUM_MUL  (NUM_MUL),
        .OFFSET_W (OFFSET_W)
    ) u_w_reader (
        .clk_i         (clk_i),
        .rst_ni        (rst_ni),
        .read_bias     (read_bias),
        .read_weight   (read_weight),
        .weight_base_i (reg2hw.src_b_offset.address.q),
        .bias_base_i   (reg2hw.src_bias_offset.address.q),
        .bias_offset   (bias_offset),
        .weight_offset (read_offset),
        .b_req_o       (b_req[1]),
        .b_rsp_i       (b_rsp[1]),
        .read_ready    (w_ready),
        .read_valid    (w_valid),
        .read_error    (w_error),
        .weight_array  (weight_array)
    );

    output_writer #(
        .ROW_PE   (ROW_PE),
        .ACC_W    (ACC_W),
        .OFFSET_W (OFFSET_W)
    ) u_writer (
        .write         (write),
        .output_array  (output_array),
        .output_offset (write_offset),
        .base_addr_i   (reg2hw.dst_c_offset.address.q),
        .b_req_o       (b_req[2]),
        .b_rsp_i       (b_rsp[2]),
        .write_ready   (write_ready),
        .write_done    (write_done),
        .write_error   (write_error)
    );

    // ---------------------------------------------------------------------
    // Controller
    // ---------------------------------------------------------------------
    logic                 load_bias, requant_en;
    logic [COL_SEL_W-1:0] col_sel;
    logic [ROW_SEL_W-1:0] out_row_sel;
    logic                 busy, done, error;

    controller #(
        .ROW_PE   (ROW_PE),
        .COL_PE   (COL_PE),
        .NUM_MUL  (NUM_MUL),
        .OFFSET_W (OFFSET_W)
    ) u_controller (
        .clk_i             (clk_i),
        .rst_ni            (rst_ni),
        .start_i           (start_pulse),
        .clear_i           (clear_pulse),
        .soft_reset_i      (reset_pulse),
        .bias_en_i         (bias_en),
        .requant_set_i     (requant_set),
        .dim_r_i           (reg2hw.dimension.r.q),
        .dim_c_i           (reg2hw.dimension.c.q),
        .dim_k_i           (reg2hw.dimension.k.q),
        .act_ready_i       (act_ready),
        .w_ready_i         (w_ready),
        .write_ready_i     (write_ready),
        .read_error_i      (act_error | w_error),
        .write_error_i     (write_error),
        .read_activation_o (read_activation),
        .read_weight_o     (read_weight),
        .read_bias_o       (read_bias),
        .read_offset_o     (read_offset),
        .bias_offset_o     (bias_offset),
        .write_o           (write),
        .write_offset_o    (write_offset),
        .load_bias_o       (load_bias),
        .requant_en_o      (requant_en),
        .col_sel_o         (col_sel),
        .out_row_sel_o     (out_row_sel),
        .busy_o            (busy),
        .done_o            (done),
        .error_o           (error)
    );

    assign hw2reg.status.busy.d  = busy;
    assign hw2reg.status.done.d  = done;
    assign hw2reg.status.ready.d = !busy;
    assign hw2reg.status.error.d = error;

    // ---------------------------------------------------------------------
    // Datapath on a gated clock
    // ---------------------------------------------------------------------
    // compute_tree uses a synchronous, active high reset (the PE convention).
    // It comes from a flop rather than straight from rst_ni: asserted with
    // rst_ni, released on a clock edge, so the synchronous reset never sees
    // the asynchronous reset input directly.
    logic ct_rst_q;
    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) ct_rst_q <= 1'b1;
        else         ct_rst_q <= 1'b0;
    end

    // The gate latches en while clk_i is low, so an enable that rises after a
    // clk_i edge already passes the next one. busy covers BIAS .. WRESP,
    // start_pulse adds the edge that moves into BIAS, and ct_rst_q keeps the
    // clock running during reset for the synchronous reset of the PEs. While
    // the gate is closed every register in compute_tree holds, including the
    // packing registers the writer reads.
    logic ct_clk_en, ct_clk;
    assign ct_clk_en = busy | start_pulse | ct_rst_q;

    tc_clk_gating #(
        // Power saving only (the datapath holds anyway), but keep the cell:
        // 0 would allow a technology mapping to replace it with a wire.
        .IS_FUNCTIONAL (1'b1)
    ) u_ct_clk_gate (
        .clk_i     (clk_i),
        .en_i      (ct_clk_en),
        .test_en_i (1'b0),
        .clk_o     (ct_clk)
    );

    compute_tree #(
        .ROW_PE  (ROW_PE),
        .COL_PE  (COL_PE),
        .IN_W    (IN_W),
        .NUM_MUL (NUM_MUL),
        .ACC_W   (ACC_W),
        .SHIFT_W (SHIFT_W)
    ) u_compute_tree (
        .clk           (ct_clk),
        .rst           (ct_rst_q),
        .requant_en    (requant_en),
        .requant_set_i (requant_set),
        .shift_i       (reg2hw.rq_shift.q[SHIFT_W-1:0]),
        .input_array   (activation_array),
        .weight_array  (weight_array),
        .load_bias_i   (load_bias),
        .col_sel       (col_sel),
        .out_row_sel_i (out_row_sel),
        .output_array  (output_array)
    );

    // ---------------------------------------------------------------------
    // Accepted but unused: TRANSPOSE_OUTPUT and SRAM_ID are ignored (each
    // operand has a fixed bank), RQ_SHIFT[7:5] is out of the requant range.
    // ---------------------------------------------------------------------
    logic unused;
    assign unused = ^{reg2hw.cfg.transpose_output.q,
                      reg2hw.src_a_offset.sram_id.q, reg2hw.src_b_offset.sram_id.q,
                      reg2hw.dst_c_offset.sram_id.q, reg2hw.src_bias_offset.sram_id.q,
                      reg2hw.rq_shift.q[7:SHIFT_W],
                      bank_busy, act_valid, w_valid, write_done, 32'(MEM_DELAY)};

endmodule

`default_nettype wire
