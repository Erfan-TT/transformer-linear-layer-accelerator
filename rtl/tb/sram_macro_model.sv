// Simulation model for the SRAM macro used by rtl/sram_bank.sv.
// Compile this file only in simulation, instead of the foundry macro model.
//
// Both ports live in ONE always_ff: Questa rejects an array written from two
// always_ff blocks. That ties the ports to one clock, A_CLK, which is how
// sram_bank uses the macro (A_CLK = B_CLK = clk_i).
//
// Writes honour the bit masks (1 = write the bit). Port A is applied first,
// so port B wins a same-address write; sram_wrapper never lets that happen.
// Reads return the old content (read before write), and DOUT holds its value
// when the port does not read.
`default_nettype none

/* verilator lint_off DECLFILENAME */
module RM_IHPSG13_2P_256x32_c2_bm_bist (
/* verilator lint_on DECLFILENAME */
    input  wire logic A_CLK, A_MEN, A_WEN, A_REN,
    input  wire logic [7:0] A_ADDR,
    input  wire logic [31:0] A_DIN,
    output logic [31:0] A_DOUT,
    input  wire logic [31:0] A_BM,
    input  wire logic A_DLY,
    input  wire logic B_CLK, B_MEN, B_WEN, B_REN,
    input  wire logic [7:0] B_ADDR,
    input  wire logic [31:0] B_DIN,
    output logic [31:0] B_DOUT,
    input  wire logic [31:0] B_BM,
    input  wire logic B_DLY,
    input  wire logic A_BIST_CLK, A_BIST_EN, A_BIST_MEN, A_BIST_WEN, A_BIST_REN,
    input  wire logic [7:0] A_BIST_ADDR,
    input  wire logic [31:0] A_BIST_DIN, A_BIST_BM,
    input  wire logic B_BIST_CLK, B_BIST_EN, B_BIST_MEN, B_BIST_WEN, B_BIST_REN,
    input  wire logic [7:0] B_BIST_ADDR,
    input  wire logic [31:0] B_BIST_DIN, B_BIST_BM
);
    logic [31:0] mem [0:255];

    always_ff @(posedge A_CLK) begin
        if (A_MEN && A_REN)
            A_DOUT <= mem[A_ADDR];
        if (B_MEN && B_REN)
            B_DOUT <= mem[B_ADDR];

        if (A_MEN && A_WEN)
            mem[A_ADDR] <= (mem[A_ADDR] & ~A_BM) | (A_DIN & A_BM);
        if (B_MEN && B_WEN)
            mem[B_ADDR] <= (mem[B_ADDR] & ~B_BM) | (B_DIN & B_BM);
    end

    // Delay trims, BIST pins and the B clock are not modelled.
    logic unused;
    assign unused = ^{A_DLY, B_DLY, B_CLK,
                      A_BIST_CLK, A_BIST_EN, A_BIST_MEN, A_BIST_WEN, A_BIST_REN,
                      A_BIST_ADDR, A_BIST_DIN, A_BIST_BM,
                      B_BIST_CLK, B_BIST_EN, B_BIST_MEN, B_BIST_WEN, B_BIST_REN,
                      B_BIST_ADDR, B_BIST_DIN, B_BIST_BM};
endmodule

`default_nettype wire
