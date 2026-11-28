/******************************************************************************************
*   File Name   : PG.sv
*   Description : propagate and generate used in the carry look ahead tree
                    - Input: generate upper (G(i,k)), propagate upper P(i,k), propagate lower P(k-1, j), and generate lower G(k-1, j)
                    - Output P(i,j) and G(i,j) combining the two intervals 
*   Author      : Erfan Taheri
******************************************************************************************/
`default_nettype none 

module PG (
    input  wire Gik_i,
    input  wire Pik_i,
    input  wire Gk1j_i,
    input  wire Pk1j_i,
    output wire Gij_o,
    output wire Pij_o
);

    assign Gij_o = Gik_i | (Pik_i & Gk1j_i);
    assign Pij_o = Pik_i & Pk1j_i;
endmodule
`default_nettype wire

