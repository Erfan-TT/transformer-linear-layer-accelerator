/********************************************************************************
*   File Name   : RCA.sv
*   Description : Ripple carry adder built from hyb_fa cells, used in the
*                 carry select blocks of the hybrid adder
*   Author      : Erfan Taheri
********************************************************************************/
`default_nettype none

module RCA #(
    parameter int NBITS = 4
)
(
    input  wire logic [NBITS-1:0]  A_i,
    input  wire logic [NBITS-1:0]  B_i,
    input  wire logic              C_i,
    output logic [NBITS-1:0]  S_o,
    output logic              C_o
);

    wire [NBITS:0] carry_array_s;

    assign carry_array_s[0] = C_i;
    assign C_o              = carry_array_s[NBITS];

    for(genvar i = 0; i < NBITS; i++) begin : FA_CHAIN
        hyb_fa u_fa (
            .A_i    (A_i[i]),
            .B_i    (B_i[i]),
            .C_i    (carry_array_s[i]),
            .S_o    (S_o[i]),
            .C_o    (carry_array_s[i+1])
        );
    end
endmodule

`default_nettype wire
