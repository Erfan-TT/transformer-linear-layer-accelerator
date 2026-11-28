/**************************************************************************************
*   File Name   : controller.sv
*   Description : Control FSM for one 4x4 output tile per START.
*
*   state    | what happens                                        | exit
*   ---------+-----------------------------------------------------+----------------
*   IDLE     | on START: check DIMENSION, clear DONE / ERROR       | BIAS
*            | (invalid dims: set ERROR and DONE, stay in IDLE)    |
*   BIAS     | bias_en: read_bias until w_ready. Either way        | READ
*            | load_bias_o is high the next cycle (without bias the |
*            | reader returns 0, so the PEs load 0)                |
*   READ     | read A and B word k_cnt, only when both readies are | K/4 reads -> DRAIN
*            | high (they must fire together to stay aligned)      |
*   DRAIN    | 2 cycles: the response of the last read is consumed | READOUT
*            | and passes compute_tree's input register            |
*   READOUT  | COL_PE cycles, requant_en_o = 1, col_sel_o = col    | WRITE
*   WRITE    | requant: 1 word at offset 0. int32: ROW_PE words,   | WRESP
*            | word r = row r at offset r                          |
*   WRESP    | the last write response                             | IDLE, set DONE
*
*   Timeline: bias request at t0, response at t1. compute_tree registers the
*   reader outputs and load_bias once before the PE array, so column j loads
*   the bias at t2+j. Reads go out at t1..T_last, responses arrive at
*   t2..T_last+1 and reach column 0 at t3..T_last+2. Column c holds its final
*   value from T_last+3+c on (zero inputs afterwards), so DRAIN covers
*   T_last+1 .. T_last+2 and READOUT covers T_last+3 .. T_last+2+COL_PE with
*   col_sel = 0..COL_PE-1.
*
*   ERROR is sticky: any read / write error response, or invalid dimensions.
*   DONE and ERROR are cleared by START, CLEAR and RESET. RESET sends the FSM
*   back to IDLE from any state. START is ignored while busy.
*   Author      : Erfan Taheri
**************************************************************************************/
`default_nettype none

module controller #(
    parameter int ROW_PE   = 4,
    parameter int COL_PE   = 4,
    parameter int NUM_MUL  = 4,
    parameter int OFFSET_W = 8,
    localparam int COL_SEL_W = (COL_PE > 1) ? $clog2(COL_PE) : 1,
    localparam int ROW_SEL_W = (ROW_PE > 1) ? $clog2(ROW_PE) : 1
) (
    input  wire logic                 clk_i,
    input  wire logic                 rst_ni,

    // CSR commands (one cycle pulses) and configuration
    input  wire logic                 start_i,
    input  wire logic                 clear_i,
    input  wire logic                 soft_reset_i,
    input  wire logic                 bias_en_i,
    input  wire logic                 requant_set_i,
    input  wire logic [7:0]           dim_r_i,
    input  wire logic [7:0]           dim_c_i,
    input  wire logic [7:0]           dim_k_i,

    // readers and writer
    input  wire logic                 act_ready_i,
    input  wire logic                 w_ready_i,
    input  wire logic                 write_ready_i,
    input  wire logic                 read_error_i,
    input  wire logic                 write_error_i,

    output logic                      read_activation_o,
    output logic                      read_weight_o,
    output logic                      read_bias_o,
    output logic [OFFSET_W-1:0]       read_offset_o,    // A and B word index
    output logic [OFFSET_W-1:0]       bias_offset_o,
    output logic                      write_o,
    output logic [OFFSET_W-1:0]       write_offset_o,

    // datapath
    output logic                      load_bias_o,
    output logic                      requant_en_o,
    output logic [COL_SEL_W-1:0]      col_sel_o,
    output logic [ROW_SEL_W-1:0]      out_row_sel_o,

    // status
    output logic                      busy_o,
    output logic                      done_o,
    output logic                      error_o
);

    typedef enum logic [2:0] {
        IDLE,
        BIAS,
        READ,
        DRAIN,
        READOUT,
        WRITE,
        WRESP
    } state_t;

    localparam int K_W = 6;   // K/4 - 1 <= 62

    state_t                 state_q, state_d;
    logic                   drain_q, drain_d;   // 1 in the second DRAIN cycle
    logic [K_W-1:0]         k_cnt_q, k_cnt_d;
    logic [K_W-1:0]         k_last_q, k_last_d;
    logic [COL_SEL_W-1:0]   col_cnt_q, col_cnt_d;
    logic [ROW_SEL_W-1:0]   wr_cnt_q, wr_cnt_d;
    logic                   load_bias_q, load_bias_d;
    logic                   done_q, done_d;
    logic                   error_q, error_d;

    logic dims_ok;
    logic read_fire;

    // One output tile of ROW_PE x COL_PE, K a nonzero multiple of NUM_MUL.
    // K is 8 bit, so the largest multiple of 4 is 252 = MAX_K.
    assign dims_ok = (dim_r_i == 8'(ROW_PE)) && (dim_c_i == 8'(COL_PE)) &&
                     (dim_k_i != 8'd0) && (dim_k_i % 8'(NUM_MUL) == 8'd0);

    assign read_fire = act_ready_i && w_ready_i;

    always_comb begin
        state_d     = state_q;
        drain_d     = drain_q;
        k_cnt_d     = k_cnt_q;
        k_last_d    = k_last_q;
        col_cnt_d   = col_cnt_q;
        wr_cnt_d    = wr_cnt_q;
        load_bias_d = 1'b0;
        done_d      = done_q;
        error_d     = error_q;

        read_activation_o = 1'b0;
        read_weight_o     = 1'b0;
        read_bias_o       = 1'b0;
        write_o           = 1'b0;
        requant_en_o      = 1'b0;

        // errors reported by any response are sticky
        if (read_error_i || write_error_i)
            error_d = 1'b1;

        if (clear_i) begin
            done_d  = 1'b0;
            error_d = 1'b0;
        end

        unique case (state_q)
            IDLE: begin
                if (start_i) begin
                    done_d  = 1'b0;
                    error_d = 1'b0;
                    if (dims_ok) begin
                        k_cnt_d  = '0;
                        k_last_d = K_W'(dim_k_i / 8'(NUM_MUL) - 8'd1);
                        state_d  = BIAS;
                    end else begin
                        error_d = 1'b1;
                        done_d  = 1'b1;
                    end
                end
            end

            BIAS: begin
                if (bias_en_i) begin
                    read_bias_o = 1'b1;
                    if (w_ready_i) begin
                        load_bias_d = 1'b1;
                        state_d     = READ;
                    end
                end else begin
                    load_bias_d = 1'b1;
                    state_d     = READ;
                end
            end

            READ: begin
                read_activation_o = read_fire;
                read_weight_o     = read_fire;
                if (read_fire) begin
                    if (k_cnt_q == k_last_q)
                        state_d = DRAIN;
                    else
                        k_cnt_d = k_cnt_q + K_W'(1);
                end
            end

            // Two cycles: one for the last response, one for compute_tree's
            // input register. No reads go out here.
            DRAIN: begin
                col_cnt_d = '0;
                if (!drain_q) begin
                    drain_d = 1'b1;
                end else begin
                    drain_d = 1'b0;
                    state_d = READOUT;
                end
            end

            READOUT: begin
                requant_en_o = 1'b1;
                col_cnt_d    = col_cnt_q + COL_SEL_W'(1);
                if (col_cnt_q == COL_SEL_W'(COL_PE - 1)) begin
                    wr_cnt_d = '0;
                    state_d  = WRITE;
                end
            end

            WRITE: begin
                write_o = 1'b1;
                if (write_ready_i) begin
                    if (requant_set_i || wr_cnt_q == ROW_SEL_W'(ROW_PE - 1))
                        state_d = WRESP;
                    else
                        wr_cnt_d = wr_cnt_q + ROW_SEL_W'(1);
                end
            end

            WRESP: begin
                done_d  = 1'b1;
                state_d = IDLE;
            end

            default: state_d = IDLE;
        endcase

        // RESET command: back to IDLE from anywhere, status cleared
        if (soft_reset_i) begin
            state_d     = IDLE;
            drain_d     = 1'b0;
            k_cnt_d     = '0;
            col_cnt_d   = '0;
            wr_cnt_d    = '0;
            load_bias_d = 1'b0;
            done_d      = 1'b0;
            error_d     = 1'b0;
        end
    end

    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            state_q     <= IDLE;
            drain_q     <= 1'b0;
            k_cnt_q     <= '0;
            k_last_q    <= '0;
            col_cnt_q   <= '0;
            wr_cnt_q    <= '0;
            load_bias_q <= 1'b0;
            done_q      <= 1'b0;
            error_q     <= 1'b0;
        end else begin
            state_q     <= state_d;
            drain_q     <= drain_d;
            k_cnt_q     <= k_cnt_d;
            k_last_q    <= k_last_d;
            col_cnt_q   <= col_cnt_d;
            wr_cnt_q    <= wr_cnt_d;
            load_bias_q <= load_bias_d;
            done_q      <= done_d;
            error_q     <= error_d;
        end
    end

    assign read_offset_o  = OFFSET_W'(k_cnt_q);
    assign bias_offset_o  = '0;
    assign write_offset_o = OFFSET_W'(wr_cnt_q);   // requant: wr_cnt_q stays 0

    assign load_bias_o    = load_bias_q;
    assign col_sel_o      = col_cnt_q;
    assign out_row_sel_o  = wr_cnt_q;

    assign busy_o  = (state_q != IDLE);
    assign done_o  = done_q;
    assign error_o = error_q;

endmodule

`default_nettype wire
