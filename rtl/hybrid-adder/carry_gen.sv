/*********************************************************************************************************************
*   File Name   : carry_gen.sv
*   Description : partial Larner-Fisher network generating carry values every 4 bits. Using the pg_elem and PG blocks.  
*   Author      : Erfan Taheri
**********************************************************************************************************************/
`default_nettype none 

module carry_gen #(
    parameter int unsigned NBITS = 32
) (
    input  wire [NBITS-1:0]         A_i,
    input  wire [NBITS-1:0]         B_i,
    input  wire                     C_i,
    output wire [(NBITS/4)-1:0]     Co_o
);

    localparam int LOG2_N_4     = $clog2(NBITS / 4);
    localparam int MAX_LAYERS   = 2 + LOG2_N_4;

    typedef logic [NBITS-1:0] signal_matrix_t [MAX_LAYERS:0];
    // split_var: each layer only reads the previous one, but kept as one
    // array the lint tool reports a false combinational loop (UNOPTFLAT)
    signal_matrix_t   P_s /*verilator split_var*/;
    signal_matrix_t   G_s /*verilator split_var*/;
    logic           p0_s, g0_s;

    /********************************************************************************************/
    // LAYER GENERATING PROPAGATE AND GENERATE VALUES FOR SINGULAR BITS. INCLUDING CARRY IN     //
    for (genvar i = 0; i < NBITS; i++) begin : LAYER0_GEN                                       //
        if (i == 0) begin : BIT0_CARRYIN                                                         //
            pg_elem u_pg(                                                                       //
                .a_i    (A_i[i]),                                                               //
                .b_i    (B_i[i]),                                                               //
                .p_o    (p0_s),                                                                   //
                .g_o    (g0_s)                                                                    //
            );                                                                                  //
            G u_g(                                                                              //
                .Gik_i  (g0_s),                                                                 //
                .Pik_i  (p0_s),                                                                 //
                .Gk1j_i (C_i),                                                                  //
                .Gij_o  (G_s[0][i])                                                            //
            );                                                                                  //
            assign P_s[0][i] = 1'b0;                                                                  //
        end                                                                                     //
                                                                                                //
        if (i > 0) begin : OTHER_BITS                                                           //
            pg_elem u_pg(                                                                       //
                .a_i    (A_i[i]),                                                               //
                .b_i    (B_i[i]),                                                               //
                .p_o    (P_s[0][i]),                                                            //
                .g_o    (G_s[0][i])                                                             //
            );                                                                                  //
        end                                                                                     //
    end                                                                                         //
    /********************************************************************************************/

    /********************************************************************************************/
    // BINARY TREE REDUCING BIT GRANURALITY TO 4 BIT GRANURALITY                                //
    for (genvar i = 1; i<=2; i++) begin : BIN_LAYERS                                            //
        localparam int DISTANCE = 2**(i-1);                                                     //
        localparam int MOD_VAL  = 2**i;                                                         //
        localparam int TARGET_I = MOD_VAL - 1;                                                  //
                                                                                                //
        for (genvar j = 0; j < NBITS; j++) begin : GEN_LAYERS                                    //
            if ((j % MOD_VAL) != TARGET_I) begin : PASSIVE_NODES                                //
                assign P_s[i][j] = P_s[i-1][j];                                                 //
                assign G_s[i][j] = G_s[i-1][j];                                                 //
            end                                                                                 //
                                                                                                //
            if ((j % MOD_VAL) == TARGET_I) begin : ACTIVE_NODES                                 //
                if (j == TARGET_I) begin : G_BLK                                                 //
                    G u_g (                                                                         //
                        .Gik_i  (G_s[i-1][j]),                                                  //
                        .Pik_i  (P_s[i-1][j]),                                                  //
                        .Gk1j_i (G_s[i-1][j-DISTANCE]),                                         //
                        .Gij_o  (G_s[i][j])                                                    //
                    );                                                                          //
                    assign P_s[i][j] = 1'b0;                                                    //
                end                                                                             //
                if (j > TARGET_I) begin : PG_BLK                                                //
                    PG u_g (                                                                        //
                        .Gik_i  (G_s[i-1][j]),                                                  //
                        .Pik_i  (P_s[i-1][j]),                                                  //
                        .Gk1j_i (G_s[i-1][j-DISTANCE]),                                         //
                        .Pk1j_i (P_s[i-1][j-DISTANCE]),                                         //
                        .Gij_o  (G_s[i][j]),                                                   //
                        .Pij_o  (P_s[i][j])                                                     //
                    );                                                                          //
                end                                                                             //
            end                                                                                 //
        end                                                                                     //
    end                                                                                         //
    /********************************************************************************************/

    /********************************************************************************************/
    // LARNER-FISHER TREE GENERATING CARRY BITS EVERY 4 POSITIONS. 8 INPUT 8 CARRY OUTPUT       //
    for (genvar i = 1; i <= LOG2_N_4; i++) begin : LF_NET                                       //
        localparam int L = i + 2;                                                               //
        localparam int D = 2**(i-1);                                                            //
                                                                                                //
        for (genvar j = 0; j < NBITS; j++) begin : GEN_LAYERS                                   //
            if (j % 4 != 3) begin : PASSIVE_NODES                                               //
                assign P_s[L][j] = P_s[L-1][j];                                                       //
                assign G_s[L][j] = G_s[L-1][j];                                                       //
            end                                                                                 //
            if (j % 4 == 3) begin : ACTIVE_NODES                                                //
                localparam int GROUP        = (j+1)/4;                                          //
                localparam int CLUSTER      = (GROUP - D - 1)/D;                                //
                localparam logic IS_ACTIVE  = ((i == 1) && (GROUP % 2 == 0)) || ((i>1)          //
                                              && (GROUP > D) && (CLUSTER % 2 == 0));          //
                                                                                                //
                if (IS_ACTIVE) begin : ACTIVE_GROUP                                               //
                    localparam int   lower_in_grp  = ((GROUP - 1)/D) * D;                       //
                    localparam int   lower_in_node = (4 * lower_in_grp) - 1;                    //
                    localparam logic is_g_blk      = (lower_in_grp == D);                        //
                    if (is_g_blk) begin : G_BLK                                                   //
                        G u_g (                                                                     //
                            .Gik_i  (G_s[L-1][j]),                                              //
                            .Pik_i  (P_s[L-1][j]),                                              //
                            .Gk1j_i (G_s[L-1][lower_in_node]),                                  //
                            .Gij_o  (G_s[L][j])                                                //
                        );                                                                      //
                        assign P_s[L][j] = 1'b0;                                                  //
                    end                                                                         //
                    if (!is_g_blk) begin : PG_BLK                                               //
                                                                                                //
                        PG u_g (                                                                    //
                            .Gik_i  (G_s[L-1][j]),                                              //
                            .Pik_i  (P_s[L-1][j]),                                              //
                            .Gk1j_i (G_s[L-1][lower_in_node]),                                  //
                            .Pk1j_i (P_s[L-1][lower_in_node]),                                  //
                            .Gij_o  (G_s[L][j]),                                               //
                            .Pij_o  (P_s[L][j])                                                 //
                        );                                                                      //
                    end                                                                         //
                end                                                                             //
                if (!IS_ACTIVE) begin : PASS_GROUP                                              //
                    // group node not combined in this layer: carry its (P,G) forward          //
                    assign P_s[L][j] = P_s[L-1][j];                                             //
                    assign G_s[L][j] = G_s[L-1][j];                                             //
                end                                                                             //
            end                                                                                 //
        end                                                                                     //
    end                                                                                         //
    /********************************************************************************************/

    /********************************************************************************************/
    // OUTPUT ASSIGNMENT                                                                        //
    for (genvar i = 0; i < (NBITS/4); i++) begin : CARRY_ASGN                                   //       
        assign Co_o[i] = G_s[MAX_LAYERS][(i+1)*4 - 1];                                                //   
    end                                                                                         //           
    /********************************************************************************************/
endmodule
`default_nettype wire
