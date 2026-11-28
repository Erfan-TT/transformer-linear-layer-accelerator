// 1-bit half adder: two bits in, sum plus carry out.
// Used by the Dadda tree, where a column sometimes needs shaving by exactly one.
module HA (
  input  logic A,
  input  logic B,
  output logic S,
  output logic Co
);

  assign S  = A ^ B;    // sum
  assign Co = A & B;    // carry-out

endmodule : HA
