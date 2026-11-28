/**************************************************************************************
*   File Name   : activation_reader.sv
*   Description : Reads one 128 bit word of transposed activations from bank 0 and
*                 hands one NUM_MUL lane vector to every PE row.
*
*                 Memory layout (written by software): 32 bit word p of the A
*                 region holds column p of A, byte i = A[i][p]. So in 128 bit
*                 word m, lane l (bits [32l +: 32]) is column 4m+l and
*                 byte i of that lane is A[i][4m+l]. Row i of the PE array needs
*                 the NUM_MUL elements A[i][4m+0..3]:
*                     row_i[IN_W*l +: IN_W] = word[ROW_PE*IN_W*l + IN_W*i +: IN_W]
*
*                 The outputs are zero whenever no valid response is present:
*                 the PEs accumulate every cycle and zero inputs leave them
*                 unchanged.
*   Author      : Erfan Taheri
**************************************************************************************/
`default_nettype none

module activation_reader #(
    parameter int ROW_PE  = 4,
    parameter int IN_W    = 8,
    parameter int NUM_MUL = 4,
    parameter int OFFSET_W = $clog2(basil_sram_pkg::BANK_WORDS[0])
)(
    // Hold read_activation and activation_offset until read_ready is high.
    input  wire logic read_activation,
    input  wire logic [OFFSET_W-1:0] activation_offset, // 128-bit word index from base_addr_i
    input  wire logic [15:0] base_addr_i,                // global byte address, from the CSR

    output basil_sram_pkg::sram_b_req_t b_req_o,
    input  wire basil_sram_pkg::sram_b_rsp_t b_rsp_i,
    output logic read_ready,
    output logic read_valid,
    output logic read_error,
    output logic [NUM_MUL*IN_W-1:0] activation_array [0:ROW_PE-1]
);

    import basil_sram_pkg::*;

    localparam int LANE_W = NUM_MUL * IN_W;

    if (ROW_PE * LANE_W != DATA_WIDTH) begin : check_width
        $fatal(1, "activation_reader: row widths must total DATA_WIDTH");
    end

    always_comb begin
        b_req_o = '0;
        b_req_o.valid = read_activation;
        b_req_o.we = 1'b0;
        b_req_o.addr = AW'(32'(base_addr_i) + 32'(activation_offset) * WORD_BYTES);
        b_req_o.rsp_ready = 1'b1;

        for (int i = 0; i < ROW_PE; i++) begin
            for (int l = 0; l < NUM_MUL; l++) begin
                activation_array[i][IN_W*l +: IN_W] =
                    read_valid ? b_rsp_i.rdata[ROW_PE*IN_W*l + IN_W*i +: IN_W] : '0;
            end
        end
    end

    assign read_ready = b_rsp_i.req_ready;
    assign read_valid = b_rsp_i.rsp_valid && !b_rsp_i.error;
    assign read_error = b_rsp_i.rsp_valid && b_rsp_i.error;

    logic unused;
    assign unused = b_rsp_i.busy;

endmodule

`default_nettype wire
