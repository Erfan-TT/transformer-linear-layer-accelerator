// Synthesis implementation of tc_clk_gating: the IHP SG13G2 integrated
// clock-gating cell (latch + AND in one cell, glitch-free). Simulation uses
// the behavioural tc_clk_gating from tech_cells_generic; accel.core picks
// one or the other per target.

module tc_clk_gating #(
    parameter bit IS_FUNCTIONAL = 1'b1
) (
    input  logic clk_i,
    input  logic en_i,
    input  logic test_en_i,
    output logic clk_o
);

  sg13g2_slgcp_1 i_icg (
      .CLK (clk_i),
      .GATE(en_i),
      .SCE (test_en_i),
      .GCLK(clk_o)
  );

endmodule
