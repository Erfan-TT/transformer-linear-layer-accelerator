/********************************************************************************
*   File Name   : adder_array.sv
*   Description : N input N output parallel M bit adder array
*                 Operand i is A_arr_i[i*NBITS +: NBITS], same for B and S.
*   Author      : Erfan Taheri
********************************************************************************/
`default_nettype none

module adder_array #(
    parameter int NBITS     = 32,
    parameter int N_ADDERS  = 16,
    parameter int ADD_MODE  = 0
)
(
    input  wire logic [(NBITS*N_ADDERS)-1:0]     A_arr_i,
    input  wire logic [(NBITS*N_ADDERS)-1:0]     B_arr_i,
    input  wire logic [N_ADDERS-1:0]             C_arr_i,
    output logic [(NBITS*N_ADDERS)-1:0]     S__arr_o,
    output logic [N_ADDERS-1:0]             C_arr_o
);

    for(genvar i = 0; i < N_ADDERS; i++) begin : GEN_ARRAY
        localparam int ADD_WIN_H = (i+1) * NBITS - 1;
        localparam int ADD_WIN_L = i * NBITS;
        hyb_adder #(
            .NBITS      (NBITS),
            .RCA_SET    (ADD_MODE)
        ) u_adder (
            .A_i    (A_arr_i[ADD_WIN_H:ADD_WIN_L]),
            .B_i    (B_arr_i[ADD_WIN_H:ADD_WIN_L]),
            .C_i    (C_arr_i[i]),
            .S_o    (S__arr_o[ADD_WIN_H:ADD_WIN_L]),
            .C_o    (C_arr_o[i])
        );
    end
endmodule

`default_nettype wire
