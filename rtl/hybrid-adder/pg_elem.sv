/******************************************************************************************
*   File Name   : pg_elem.sv
*   Description : propagate and generate for the primary inputs of the adder 
*   Author      : Erfan Taheri
******************************************************************************************/
`default_nettype none 

module pg_elem (
    input  wire a_i,
    input  wire b_i,
    output wire p_o,
    output wire g_o
);

    assign p_o = a_i ^ b_i;
    assign g_o = a_i & b_i;
endmodule
`default_nettype wire
