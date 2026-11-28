/********************************************************************************
*   File Name   : hyb_adder.sv
*   Description : N-bit adder implementation using hybrid CLA carry generation
*                 and carry select adder
*   Author      : Erfan Taheri
********************************************************************************/
`default_nettype none

module hyb_adder #(
    parameter int NBITS     = 32,
    parameter int RCA_SET   = 0    // 0 to use 2 parallel RCAs, 1 to use only one RCA.
)(
    input  wire logic [NBITS-1:0]  A_i,
    input  wire logic [NBITS-1:0]  B_i,
    input  wire logic              C_i,
    output logic [NBITS-1:0]  S_o,
    output logic              C_o
);

    // carry_array_s[g] is the carry out of 4-bit group g, i.e. the carry into
    // bit 4*(g+1). Block 0 of sum_gen takes the adder carry-in.
    wire [(NBITS/4)-1:0] carry_array_s;

    if (NBITS % 4 != 0 || NBITS < 8) begin : check_nbits
        $fatal(1, "hyb_adder: NBITS = %0d, it must be a multiple of 4 and at least 8", NBITS);
    end

    carry_gen #(
        .NBITS (NBITS)
    ) u_carry_gen (
        .A_i    (A_i),
        .B_i    (B_i),
        .C_i    (C_i),
        .Co_o   (carry_array_s)
    );

    sum_gen #(
        .NBITS      (NBITS),
        .RCA_SET    (RCA_SET)
    )
    u_sum_gen (
        .A_i    (A_i),
        .B_i    (B_i),
        .C_i    ({carry_array_s, C_i}),
        .S_o    (S_o),
        .C_o    (C_o)
    );

endmodule

`default_nettype wire
