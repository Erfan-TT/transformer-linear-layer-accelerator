/********************************************************************************
*   File Name   : hyb_fa.sv
*   Description : Full Adder implementation used in RCA for the hybrid adder.
*                 Named hyb_fa (not FA) because the PE already defines a
*                 module FA in rtl/processing_element/rtl/common/fa.sv.
*   Author      : Erfan Taheri
********************************************************************************/
`default_nettype none

module hyb_fa (
    input  wire   A_i,
    input  wire   B_i,
    input  wire   C_i,
    output wire   S_o,
    output wire   C_o
);

    assign S_o = A_i ^ B_i ^ C_i;
    assign C_o = (A_i & B_i) | (A_i & C_i) | (B_i & C_i);

endmodule

`default_nettype wire
