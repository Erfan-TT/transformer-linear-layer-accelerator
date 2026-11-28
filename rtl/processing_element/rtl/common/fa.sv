// 1-bit full adder
//
// VHDL entity + architecture -> one SV module.
// The VHDL configuration CFG_FA_BEHAVIORAL has no counterpart: an SV module
// has a single body, so there is no architecture to choose.
module FA (
  input  logic A,
  input  logic B,
  input  logic Ci,
  output logic S,
  output logic Co
);

  assign S  = A ^ B ^ Ci;                      // sum
  assign Co = (A & B) | (B & Ci) | (A & Ci);   // carry-out

endmodule : FA
