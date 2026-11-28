/**************************************************************************************
*   File Name   : linear_obi_to_mem.sv
*   Description : OBI slave to the 32 bit A ports of the NUM_BANKS SRAM banks.
*                 - the bank whose [bank_base(i), bank_base(i+1)) range holds the
*                   address gets the request; anything above the last bank goes to
*                   the last bank, whose range check answers with an error
*                   response, so an unmapped access still gets rvalid
*                 - gnt is the selected bank's req_ready
*                 - every bank answers exactly one cycle after accepting and
*                   rsp_ready is tied high, so at most one response is in flight
*                   and rvalid / rdata are a plain OR over the banks (the wrapper
*                   zeroes rdata when no response is valid)
*                 Inspired by the X-HEEP obi_to_sram adapter (M. Caon).
*   Author      : Erfan Taheri
**************************************************************************************/
`default_nettype none

/* verilator lint_off DECLFILENAME */
module linear_obi_to_sram
/* verilator lint_on DECLFILENAME */
    import basil_sram_pkg::*;
#(
    parameter type obi_req_t = linear_obi_pkg::obi_req_t,
    parameter type obi_rsp_t = linear_obi_pkg::obi_resp_t
) (
    // OBI interface
    input  wire obi_req_t    obi_req_i,
    output obi_rsp_t         obi_rsp_o,

    // SRAM A ports
    output sram_a_req_t      sram_req_o [NUM_BANKS],
    input  wire sram_a_rsp_t sram_rsp_i [NUM_BANKS]
);

    localparam int BANK_SEL_W = (NUM_BANKS > 1) ? $clog2(NUM_BANKS) : 1;

    logic [AW-1:0]         addr;
    logic [BANK_SEL_W-1:0] bank_sel;

    // Bits above AW would alias into the SRAM map: force such an address out
    // of range (and misaligned) so the wrapper reports an error instead.
    assign addr = (|obi_req_i.addr[31:AW]) ? '1 : obi_req_i.addr[AW-1:0];

    always_comb begin
        bank_sel = BANK_SEL_W'(NUM_BANKS - 1);
        for (int i = NUM_BANKS - 1; i >= 0; i--) begin
            if (32'(addr) >= bank_base(i) && 32'(addr) < bank_base(i + 1))
                bank_sel = BANK_SEL_W'(i);
        end
    end

    always_comb begin
        obi_rsp_o = '0;

        for (int i = 0; i < NUM_BANKS; i++) begin
            sram_req_o[i]           = '0;
            sram_req_o[i].valid     = obi_req_i.req && (bank_sel == BANK_SEL_W'(i));
            sram_req_o[i].we        = obi_req_i.we;
            sram_req_o[i].be        = obi_req_i.be;
            sram_req_o[i].addr      = addr;
            sram_req_o[i].wdata     = obi_req_i.wdata;
            sram_req_o[i].rsp_ready = 1'b1;

            if (bank_sel == BANK_SEL_W'(i))
                obi_rsp_o.gnt = sram_rsp_i[i].req_ready;

            obi_rsp_o.rvalid = obi_rsp_o.rvalid | sram_rsp_i[i].rsp_valid;
            obi_rsp_o.rdata  = obi_rsp_o.rdata  | sram_rsp_i[i].rdata;
        end
    end

    // The flat OBI response has no error field: an error response is an
    // rvalid with zero rdata. The busy flags are not needed either.
    logic unused;
    always_comb begin
        unused = 1'b0;
        for (int i = 0; i < NUM_BANKS; i++)
            unused = unused ^ sram_rsp_i[i].busy ^ sram_rsp_i[i].error;
    end

endmodule

`default_nettype wire
