/**************************************************************************************
*   File Name   : sum_gen.sv
*   Description : Sum generator: NBITS/4 carry select blocks of 4 bits. Block i takes
*                 the carry into bit 4*i, C_i[i] (C_i[0] is the adder carry-in), and
*                 C_i[NBITS/4] is the carry out of the whole adder.
*   Author      : Erfan Taheri
***************************************************************************************/
`default_nettype none

module sum_gen #(
    parameter int NBITS   = 32,
    parameter int RCA_SET = 0
)
(
    input  wire logic [NBITS-1:0]    A_i,
    input  wire logic [NBITS-1:0]    B_i,
    input  wire logic [(NBITS/4):0]  C_i,
    output logic [NBITS-1:0]    S_o,
    output logic                C_o
);

    localparam int N_BLOCKS = NBITS/4;

    assign C_o = C_i[N_BLOCKS];

    for(genvar i = 0; i < N_BLOCKS; i++) begin : GEN_BLOCKS
        carry_sel_adder #(
            .NBITS      (4),
            .USE_RCA    (RCA_SET[0])
        ) u_adder (
            .A_i    (A_i[i*4+:4]),
            .B_i    (B_i[i*4+:4]),
            .C_i    (C_i[i]),
            .S_o    (S_o[i*4+:4]),
            /* verilator lint_off PINCONNECTEMPTY */
            .C_o    ()   // the block carries come from carry_gen
            /* verilator lint_on PINCONNECTEMPTY */
        );
    end
endmodule

`default_nettype wire
