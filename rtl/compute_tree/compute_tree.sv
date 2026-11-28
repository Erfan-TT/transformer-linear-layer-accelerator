/**************************************************************************************
*   File Name   : compute_tree.sv
*   Description : ROW_PE x COL_PE output stationary PE array, the final carry-save
*                 adders and the requant / packing unit.
*
*   Dataflow (one 4x4 output tile):
*     - input_array[i]  : NUM_MUL activations of row i, valid in the cycle the
*                         activation reader has a response (zero otherwise)
*     - weight_array[j] : NUM_MUL weights of column j, or bias[j] when the reader
*                         returns the bias word (zero otherwise)
*     - input stage: input_array, weight_array and load_bias_i are registered
*       once (in_act, in_w, in_lb) before anything else. The readers decode
*       the SRAM response combinationally, so without this stage the path is
*       SRAM clk -> DOUT (~5.3 ns slow) -> reader -> a whole PE in one cycle.
*       All three are delayed together, so their alignment is unchanged.
*     - column j sees the registered activations and its registered weights
*       delayed by j more cycles, and in_lb delayed by j more cycles, so the
*       data reaching column j stays aligned with its bias load. In total
*       column j is 1+j cycles behind the reader outputs.
*     - every PE accumulates S + Carry += dot(A, B) every cycle. Zero inputs
*       leave the value unchanged (mod 2^ACC_W).
*
*   Readout (sequenced by the controller):
*     - requant_en = 1, col_sel = c : row i of column c is summed by the hybrid
*       adders and shifted into the row's packing register
*     - after COL_PE readout cycles the packing registers hold the tile:
*         requant mode   : output lane i = row i = {C[i][3], .., C[i][0]} (int8)
*         no requant     : output lane j = C[out_row_sel][j]              (int32)
*
*   rst is synchronous and active high, the PE convention.
*   Author      : Erfan Taheri
**************************************************************************************/
`default_nettype none

module compute_tree #(
    parameter int ROW_PE  = 4,
    parameter int COL_PE  = 4,
    parameter int IN_W    = 8,                 // width of one signed operand
    parameter int NUM_MUL = 4,                 // multiplications per PE
    parameter int ACC_W   = 32,                // accumulator and bias width
    parameter int SHIFT_W = $clog2(ACC_W),     // requant shift width
    localparam int COL_SEL_W = (COL_PE > 1) ? $clog2(COL_PE) : 1,
    localparam int ROW_SEL_W = (ROW_PE > 1) ? $clog2(ROW_PE) : 1
) (
    input  wire logic                     clk,
    input  wire logic                     rst,

    input  wire logic                     requant_en,     // readout: take the selected column
    input  wire logic                     requant_set_i,  // CONFIG.REQUANT_EN: int8 or int32 packing
    input  wire logic [SHIFT_W-1:0]       shift_i,

    input  wire logic [NUM_MUL*IN_W-1:0]  input_array  [0:ROW_PE-1],
    input  wire logic [NUM_MUL*IN_W-1:0]  weight_array [0:COL_PE-1],
    input  wire logic                     load_bias_i,    // column j loads 1+j cycles later (input stage + stagger)
    input  wire logic [COL_SEL_W-1:0]     col_sel,
    input  wire logic [ROW_SEL_W-1:0]     out_row_sel_i,

    output logic [ACC_W-1:0]              output_array [0:ROW_PE-1]
);

    localparam int LANE_W = NUM_MUL * IN_W;

    // The bias rides on the weight lane, so a lane must be exactly one bias.
    if (LANE_W != ACC_W) begin : check_lane_w
        $fatal(1, "compute_tree: NUM_MUL*IN_W = %0d must equal ACC_W = %0d", LANE_W, ACC_W);
    end
    // One output word: ROW_PE int8 rows (requant) or COL_PE int32 lanes.
    if (ROW_PE != COL_PE || COL_PE < 2) begin : check_shape
        $fatal(1, "compute_tree: the output packing needs ROW_PE == COL_PE >= 2");
    end
    if (COL_PE * 8 > ACC_W) begin : check_pack
        $fatal(1, "compute_tree: COL_PE int8 results must fit one ACC_W lane");
    end

    typedef logic [LANE_W-1:0] lane_t;

    // ---------------------------------------------------------------------
    // Input stage: ROW_PE activation lanes, COL_PE weight lanes and the bias
    // load flag, registered once. Column 0 takes them directly, the stagger
    // chains below start from them. The bias word rides on the weight lane,
    // so in_lb must move with in_w.
    // ---------------------------------------------------------------------
    lane_t in_act [0:ROW_PE-1];
    lane_t in_w   [0:COL_PE-1];
    logic  in_lb;

    always_ff @(posedge clk) begin
        if (rst) begin
            in_lb <= 1'b0;
            for (int i = 0; i < ROW_PE; i++) in_act[i] <= '0;
            for (int j = 0; j < COL_PE; j++) in_w[j]   <= '0;
        end else begin
            in_lb  <= load_bias_i;
            in_act <= input_array;
            in_w   <= weight_array;
        end
    end

    // ---------------------------------------------------------------------
    // Stagger. act_q[j] / lb_q[j] feed column j (j >= 1): the column j-1
    // value one cycle later. Column j's weights get their own chain of j
    // registers, since every column has different weights.
    // ---------------------------------------------------------------------
    lane_t act_q [1:COL_PE-1][0:ROW_PE-1];
    logic  lb_q  [1:COL_PE-1];

    always_ff @(posedge clk) begin
        if (rst) begin
            for (int j = 1; j < COL_PE; j++) begin
                lb_q[j] <= 1'b0;
                for (int i = 0; i < ROW_PE; i++)
                    act_q[j][i] <= '0;
            end
        end else begin
            lb_q[1]  <= in_lb;
            act_q[1] <= in_act;
            for (int j = 2; j < COL_PE; j++) begin
                lb_q[j]  <= lb_q[j-1];
                act_q[j] <= act_q[j-1];
            end
        end
    end

    logic [ACC_W-1:0] sum_m   [0:ROW_PE-1][0:COL_PE-1];
    logic [ACC_W-1:0] carry_m [0:ROW_PE-1][0:COL_PE-1];

    for (genvar j = 0; j < COL_PE; j++) begin : g_col
        lane_t w_col;
        logic  lb_col;
        lane_t act_col [0:ROW_PE-1];

        if (j == 0) begin : g_first
            assign w_col   = in_w[0];
            assign lb_col  = in_lb;
            assign act_col = in_act;
        end else begin : g_delayed
            lane_t w_q [0:j-1];

            always_ff @(posedge clk) begin
                if (rst) begin
                    for (int d = 0; d < j; d++)
                        w_q[d] <= '0;
                end else begin
                    w_q[0] <= in_w[j];
                    for (int d = 1; d < j; d++)
                        w_q[d] <= w_q[d-1];
                end
            end

            assign w_col   = w_q[j-1];
            assign lb_col  = lb_q[j];
            assign act_col = act_q[j];
        end

        for (genvar i = 0; i < ROW_PE; i++) begin : g_row
            PE #(
                .IN_W    (IN_W),
                .NUM_MUL (NUM_MUL),
                .ACC_W   (ACC_W)
            ) PE_i (
                .clk       (clk),
                .rst       (rst),
                .A         (act_col[i]),
                .B         (w_col),
                .bias      (w_col),       // the bias word arrives on the weight lane
                .load_bias (lb_col),
                .S         (sum_m[i][j]),
                .Carry     (carry_m[i][j])
            );
        end
    end

    // ---------------------------------------------------------------------
    // Readout: row i of the selected column, carry-save -> binary
    // ---------------------------------------------------------------------
    logic [ROW_PE*ACC_W-1:0] sum_sel_packed, carry_sel_packed, final_packed;
    logic [ACC_W-1:0]        final_array [ROW_PE];

    for (genvar i = 0; i < ROW_PE; i++) begin : g_sel
        assign sum_sel_packed  [i*ACC_W +: ACC_W] = sum_m  [i][col_sel];
        assign carry_sel_packed[i*ACC_W +: ACC_W] = carry_m[i][col_sel];
        assign final_array[i] = final_packed[i*ACC_W +: ACC_W];
    end

    /* verilator lint_off PINCONNECTEMPTY */
    adder_array #(
        .NBITS    (ACC_W),
        .N_ADDERS (ROW_PE),
        .ADD_MODE (0)
    ) adder_array_i (
        .A_arr_i  (sum_sel_packed),
        .B_arr_i  (carry_sel_packed),
        .C_arr_i  ('0),
        .S__arr_o (final_packed),
        .C_arr_o  ()                // carry out of the mod 2^ACC_W sum: dropped
    );
    /* verilator lint_on PINCONNECTEMPTY */

    // ---------------------------------------------------------------------
    // Requant and packing, one unit per row
    // ---------------------------------------------------------------------
    logic [COL_PE*ACC_W-1:0] pack [ROW_PE];

    row_requant_array #(
        .ARRAY_ROWS (ROW_PE),
        .ACC_W      (ACC_W),
        .SHIFT_W    (SHIFT_W),
        .COLS       (COL_PE)
    ) row_requant_array_i (
        .clk_i              (clk),
        .rst_ni             (~rst),
        .requant_en_i       (requant_en),
        .requant_set        (requant_set_i),
        .pe_acc_i           (final_array),
        .relu_enable_i      (1'b0),        // the golden model has no ReLU
        .shift_i            (shift_i),
        .result_mem_wdata_o (pack)
    );

    // requant: lane i = the int8 row i, no requant: lane j = C[out_row_sel][j]
    for (genvar l = 0; l < ROW_PE; l++) begin : g_out
        assign output_array[l] = requant_set_i ? ACC_W'(pack[l][COL_PE*8-1:0])
                                               : pack[out_row_sel_i][l*ACC_W +: ACC_W];
    end

endmodule

`default_nettype wire
