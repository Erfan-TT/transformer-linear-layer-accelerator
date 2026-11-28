/******************************************************************************************
*   File Name   : G.sv
*   Description : generate value used in left most block of a layer in Larner-Fisher network
*                    - Input: generate upper (G(i,k)), propagate lower P(k-1, j), and generate lower G(k-1, j)
*                    - Output: G(i,j) combining the two intervals 
*   Author      : Erfan Taheri
******************************************************************************************/
`default_nettype none 

module G (
    input  wire Gik_i,
    input  wire Pik_i,
    input  wire Gk1j_i,
    output wire Gij_o
);

    assign Gij_o = Gik_i | (Pik_i & Gk1j_i);
endmodule
`default_nettype wire

