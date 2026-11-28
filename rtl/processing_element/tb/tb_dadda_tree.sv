`timescale 1ns/1ps

// =============================================================================
// tb_dadda_tree : self-checking testbench for dadda_tree on its own.
//
// The VHDL project only tests the tree inside BOOTHMUL. Here the tree is
// tested alone: each row of PP gets random bits, but only in the positions
// that making_inital_layer marks with '1' (the shape the tree is built for).
// The tree is correct if C + S equals the sum of all rows, mod 2**(ACC_W).
//
// The tree size is a parameter of the testbench, override it when starting vsim:
//   vsim -gIN_W=16 -gNUM_MUL=2 -gACC_W=40 work.tb_dadda_tree
// =============================================================================
module tb_dadda_tree #(
  parameter int IN_W    = 8,
  parameter int NUM_MUL = 4,
  parameter int ACC_W   = 32
);

  localparam int ROWS_PER_MUL = IN_W/2 + 1;
  localparam int NROWS        = NUM_MUL*ROWS_PER_MUL + 2;

  typedef logic [ACC_W-1:0] pp_word;
  typedef pp_word           pp_array [0:NROWS-1];

  // the same include files as dadda_tree, for making_inital_layer and NUM_LAYERS_D
  `include "pe_const.svh"
  `include "dadda_types.svh"
  `include "dadda_math.svh"

  localparam time TSTEP    = 10ns;
  localparam int  N_RANDOM = 20000;

  // where the input bits live, the same bitmap the tree schedule starts from
  localparam row_t INIT_LAYER = making_inital_layer(IN_W, NUM_MUL);

  pp_array PP;
  pp_word  C;
  pp_word  S;

  int errors = 0;
  int tests  = 0;

  dadda_tree #(
    .IN_W    (IN_W),
    .NUM_MUL (NUM_MUL),
    .ACC_W   (ACC_W)
  ) uut (
    .PP (PP),
    .C  (C),
    .S  (S)
  );


  // mask of one input row. col_t is "0 to" (ascending) and pp_word is
  // "downto", so a plain whole-vector copy would reverse the bits: copy by index.
  function automatic pp_word row_mask(int row);
    pp_word m = '0;
    for (int col = 0; col <= ACC_W-1; col++) begin
      m[col] = INIT_LAYER[row][col];
    end
    return m;
  endfunction : row_mask


  // apply PP, wait, compare C + S against the sum of the rows
  task automatic check();
    pp_word expected = '0;
    pp_word got;

    foreach (PP[r]) expected = expected + PP[r];   // wraps mod 2**(ACC_W)

    #TSTEP;
    got   = C + S;
    tests = tests + 1;

    if (got !== expected) begin
      errors = errors + 1;
      if (errors <= 10) begin
        $error("mismatch: C+S = %h, expected %h (C = %h, S = %h)", got, expected, C, S);
      end
    end
  endtask : check


  initial begin
    $display("dadda_tree: IN_W = %0d, NUM_MUL = %0d, ACC_W = %0d, NROWS = %0d, NUM_LAYERS_D = %0d", IN_W, NUM_MUL, ACC_W, NROWS, NUM_LAYERS_D);

    // corner case: all inputs zero
    foreach (PP[r]) PP[r] = '0;
    check();

    // corner case: every used position one
    foreach (PP[r]) PP[r] = row_mask(r);
    check();

    // corner case: one row at a time fully set
    for (int k = 0; k < NROWS; k++) begin
      foreach (PP[r]) PP[r] = (r == k) ? row_mask(r) : '0;
      check();
    end

    // random
    repeat (N_RANDOM) begin
      foreach (PP[r]) begin
        for (int col = 0; col <= ACC_W-1; col++) begin
          PP[r][col] = $urandom_range(0, 1);
        end
        PP[r] = PP[r] & row_mask(r);
      end
      check();
    end

    if (errors == 0) begin
      $display("PASS: %0d tests, no errors", tests);
    end else begin
      $display("FAIL: %0d errors out of %0d tests", errors, tests);
    end
    $finish;
  end

endmodule : tb_dadda_tree
