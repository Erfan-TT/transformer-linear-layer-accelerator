/********************************************************************************
*   File Name   : carry_sel_adder.sv
*   Description : Carry select adder with different configuration
                    - Two RCAs working in parallel for both carry value with 
                      carry in selection
                    - One RCA 4 bits
*   Author      : Erfan Taheri
********************************************************************************/
`default_nettype none 

module carry_sel_adder #(
    parameter int NBITS     = 4,
    parameter bit USE_RCA   = 1'b0 
)
(
    input  wire logic [NBITS-1:0]  A_i,
    input  wire logic [NBITS-1:0]  B_i,
    input  wire logic              C_i,
    output logic [NBITS-1:0]  S_o,
    output logic              C_o
);

    if (USE_RCA) begin : ONE_RCA
        RCA #(
            .NBITS  (NBITS)
        )u_rca(
            .A_i    (A_i),    
            .B_i    (B_i),
            .C_i    (C_i),
            .S_o    (S_o),
            .C_o    (C_o)
        );
    end
    else begin : TWO_RCA
        wire                C1_s, C0_s;
        wire [NBITS-1:0]    S1_s, S0_s;

        RCA #(
            .NBITS  (NBITS)
        )u_rca0(
            .A_i    (A_i),    
            .B_i    (B_i),
            .C_i    (1'b0),
            .S_o    (S0_s),
            .C_o    (C0_s)
        );
        RCA #(
            .NBITS  (NBITS)
        )u_rca1(
            .A_i    (A_i),    
            .B_i    (B_i),
            .C_i    (1'b1),
            .S_o    (S1_s),
            .C_o    (C1_s)
        );

        always_comb begin
            if (C_i == 1'b0) begin
                S_o = S0_s;
                C_o = C0_s;    
            end 
            else begin
                S_o = S1_s;
                C_o = C1_s;
            end 
        end
    end
endmodule

`default_nettype wire
