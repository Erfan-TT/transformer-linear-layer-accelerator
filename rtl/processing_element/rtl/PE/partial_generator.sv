module partial_generator #(
    parameter  int IN_W         = 8,                        // width of one operand
    parameter  int NUM_MUL      = 4,                        // number of mul_blocks
    parameter  int ACC_W        = 32,                       // width of every row
    localparam int ROWS_PER_MUL = IN_W/2 + 1,               // IN_W/2 Booth rows + the correction row
    localparam int NROWS        = NUM_MUL*ROWS_PER_MUL + 2  // + the S and Carry feedback rows
)
(
    input logic [NUM_MUL*IN_W-1:0] A,      // NUM_MUL lanes of IN_W bits, lane k = A[k*IN_W +: IN_W]
    input logic [NUM_MUL*IN_W-1:0] B,
    input logic [ACC_W-1:0]        S,      // accumulator feedback
    input logic [ACC_W-1:0]        Carry,

    output logic [ACC_W-1:0] pp_arrays [0:NROWS-1]
);

`include "pe_const.svh"   // PE_CONST for this IN_W, NUM_MUL, ACC_W

for(genvar i = 0; i < NUM_MUL; i ++) begin
    mul_block #(
        .IN_W      (IN_W),
        .ACC_W     (ACC_W),
        .CONST_ROW ((i == 0) ? PE_CONST : '0)   // the shared bias constant goes into block 0 only
    ) mul_block_i (
        .A(A[i*IN_W +: IN_W]),
        .B(B[i*IN_W +: IN_W]),
        .block_pps(pp_arrays[i*ROWS_PER_MUL:(i+1)*ROWS_PER_MUL-1])
    );
end

assign pp_arrays[NROWS-2] = S;
assign pp_arrays[NROWS-1] = Carry;

endmodule
