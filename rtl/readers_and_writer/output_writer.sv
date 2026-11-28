/**************************************************************************************
*   File Name   : output_writer.sv
*   Description : Writes one 128 bit word (ROW_PE lanes of ACC_W bits, lane i at
*                 bits [ACC_W*i +: ACC_W]) to bank 2 at base_addr_i + 16*offset.
*   Author      : Erfan Taheri
**************************************************************************************/
`default_nettype none

module output_writer #(
    parameter int ROW_PE = 4,
    parameter int ACC_W  = 32,
    parameter int OFFSET_W = $clog2(basil_sram_pkg::BANK_WORDS[2])
)(
    // Hold write, output_array, and output_offset until write_ready is high.
    input  wire logic write,
    input  wire logic [ACC_W-1:0] output_array [0:ROW_PE-1],
    input  wire logic [OFFSET_W-1:0] output_offset, // 128-bit word index from base_addr_i
    input  wire logic [15:0] base_addr_i,            // global byte address, from the CSR

    output basil_sram_pkg::sram_b_req_t b_req_o,
    input  wire basil_sram_pkg::sram_b_rsp_t b_rsp_i,
    output logic write_ready,
    output logic write_done,
    output logic write_error
);

    import basil_sram_pkg::*;

    if (ROW_PE * ACC_W != DATA_WIDTH) begin : check_width
        $fatal(1, "output_writer: row widths must total DATA_WIDTH");
    end

    always_comb begin
        b_req_o = '0;
        b_req_o.valid = write;
        b_req_o.we = 1'b1;
        b_req_o.addr = AW'(32'(base_addr_i) + 32'(output_offset) * WORD_BYTES);
        b_req_o.rsp_ready = 1'b1;

        for (int i = 0; i < ROW_PE; i++) begin
            b_req_o.wdata[i*ACC_W +: ACC_W] = output_array[i];
        end
    end

    assign write_ready = b_rsp_i.req_ready;
    assign write_done = b_rsp_i.rsp_valid && !b_rsp_i.error;
    assign write_error = b_rsp_i.rsp_valid && b_rsp_i.error;

    logic unused;
    assign unused = ^{b_rsp_i.busy, b_rsp_i.rdata};

endmodule

`default_nettype wire
