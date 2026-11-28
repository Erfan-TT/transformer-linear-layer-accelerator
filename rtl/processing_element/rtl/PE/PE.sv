module PE #(
    parameter  int IN_W         = 8,                        // width of one signed operand, even (radix-4 Booth works on bit pairs)
    parameter  int NUM_MUL      = 4,                        // number of multiplications per PE (one mul_block each)
    parameter  int ACC_W        = 32,                       // width of the accumulator and of the bias, at least 2*IN_W
    localparam int ROWS_PER_MUL = IN_W/2 + 1,               // IN_W/2 Booth rows + the correction row
    localparam int NROWS        = NUM_MUL*ROWS_PER_MUL + 2  // + the S and Carry feedback rows (22 for 4 x 8 bits)
)
(
    input logic clk, rst,
    input logic [NUM_MUL*IN_W-1:0] A,         // NUM_MUL lanes of IN_W bits
    input logic [NUM_MUL*IN_W-1:0] B,         // the weights, same lanes
    input logic [ACC_W-1:0]        bias,
    input logic                    load_bias, // 1: S is loaded with bias and Carry is cleared, instead of taking the dadda tree outputs

    output logic [ACC_W-1:0] S,               // accumulator in carry-save form, the value is S + Carry
    output logic [ACC_W-1:0] Carry
);

// the parameters must make sense, checked at elaboration
if (IN_W < 2 || IN_W % 2 != 0) begin : check_in_w
    $fatal(1, "PE: IN_W = %0d, it must be even and at least 2 (radix-4 Booth works on bit pairs)", IN_W);
end
if (NUM_MUL < 1) begin : check_num_mul
    $fatal(1, "PE: NUM_MUL = %0d, it must be at least 1", NUM_MUL);
end
if (ACC_W < 2*IN_W) begin : check_acc_w
    $fatal(1, "PE: ACC_W = %0d, it must be at least 2*IN_W = %0d to hold one product", ACC_W, 2*IN_W);
end


logic [ACC_W-1:0] pp_array_t [0:NROWS-1];
logic [ACC_W-1:0] S_t;
logic [ACC_W-1:0] Carry_t;

partial_generator #(
    .IN_W    (IN_W),
    .NUM_MUL (NUM_MUL),
    .ACC_W   (ACC_W)
) partial_generator_i (
    .A(A),
    .B(B),
    .S(S),
    .Carry(Carry),
    .pp_arrays(pp_array_t)
);

dadda_tree #(
    .IN_W    (IN_W),
    .NUM_MUL (NUM_MUL),
    .ACC_W   (ACC_W)
) dadda_tree_i (
    .PP(pp_array_t),
    .C(Carry_t),
    .S(S_t)
);

always_ff @(posedge clk) begin

    if(rst) begin
        S <= '0;
        Carry <= '0;
    end
    else if(load_bias) begin
        S <= bias;
        Carry <= '0;
    end
    else begin
        S <= S_t;
        Carry <= Carry_t;
    end
end

endmodule
