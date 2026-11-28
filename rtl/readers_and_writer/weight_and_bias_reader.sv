/**************************************************************************************
*   File Name   : weight_and_bias_reader.sv
*   Description : Reads weights or the bias vector from bank 1 and hands one 32 bit
*                 lane to every PE column.
*
*                 Weights (written by software, not transposed): 32 bit word p of
*                 the B region is row p of B, byte j = B[p][j]. In 128 bit word m,
*                 lane l is row 4m+l, byte j = B[4m+l][j]. Column j of the PE
*                 array needs B[4m+0..3][j]:
*                     col_j[IN_W*l +: IN_W] = word[COL_PE*IN_W*l + IN_W*j +: IN_W]
*
*                 Bias: one 128 bit word, lane j = bias[j] (int32), passed through
*                 unchanged: col_j = word[LANE_W*j +: LANE_W].
*
*                 bias_pending_q remembers which kind of request was accepted, so
*                 the response one cycle later is decoded the right way. The
*                 outputs are zero whenever no valid response is present.
*   Author      : Erfan Taheri
**************************************************************************************/
`default_nettype none

module weight_and_bias_reader #(
    parameter int COL_PE  = 4,
    parameter int IN_W    = 8,
    parameter int NUM_MUL = 4,
    parameter int OFFSET_W = $clog2(basil_sram_pkg::BANK_WORDS[1])
)(
    input  wire logic clk_i,
    input  wire logic rst_ni,

    // Bias has priority if both requests are asserted.
    // Hold the selected request and offset until read_ready is high.
    input  wire logic read_bias,
    input  wire logic read_weight,

    input  wire logic [15:0] weight_base_i,   // global byte address of B, from the CSR
    input  wire logic [15:0] bias_base_i,     // global byte address of the bias, from the CSR
    input  wire logic [OFFSET_W-1:0] bias_offset,   // 128-bit word index from bias_base_i
    input  wire logic [OFFSET_W-1:0] weight_offset, // 128-bit word index from weight_base_i

    output basil_sram_pkg::sram_b_req_t b_req_o,
    input  wire basil_sram_pkg::sram_b_rsp_t b_rsp_i,
    output logic read_ready,
    output logic read_valid,
    output logic read_error,
    output logic [NUM_MUL*IN_W-1:0] weight_array [0:COL_PE-1]
);

    import basil_sram_pkg::*;

    localparam int LANE_W = NUM_MUL * IN_W;

    if (COL_PE * LANE_W != DATA_WIDTH) begin : check_width
        $fatal(1, "weight_and_bias_reader: column widths must total DATA_WIDTH");
    end

    logic bias_pending_q;

    always_comb begin
        b_req_o = '0;
        b_req_o.valid = read_bias || read_weight;
        b_req_o.we = 1'b0;
        b_req_o.addr = read_bias ?
            AW'(32'(bias_base_i)   + 32'(bias_offset)   * WORD_BYTES) :
            AW'(32'(weight_base_i) + 32'(weight_offset) * WORD_BYTES);
        b_req_o.rsp_ready = 1'b1;

        for (int j = 0; j < COL_PE; j++) begin
            if (!read_valid)
                weight_array[j] = '0;
            else if (bias_pending_q)
                weight_array[j] = b_rsp_i.rdata[LANE_W*j +: LANE_W];
            else
                for (int l = 0; l < NUM_MUL; l++)
                    weight_array[j][IN_W*l +: IN_W] = b_rsp_i.rdata[COL_PE*IN_W*l + IN_W*j +: IN_W];
        end
    end

    // The bank answers the cycle after it accepts and rsp_ready is tied high,
    // so there is never more than one request in flight.
    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni)
            bias_pending_q <= 1'b0;
        else if (b_req_o.valid && read_ready)
            bias_pending_q <= read_bias;
    end

    assign read_ready = b_rsp_i.req_ready;
    assign read_valid = b_rsp_i.rsp_valid && !b_rsp_i.error;
    assign read_error = b_rsp_i.rsp_valid && b_rsp_i.error;

    logic unused;
    assign unused = b_rsp_i.busy;

endmodule

`default_nettype wire
