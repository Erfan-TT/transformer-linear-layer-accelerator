`timescale 1ns/1ps

// =============================================================================
// tb_PE : self-checking testbench for the processing element.
//
// Every clock the PE does  S + Carry <= S + Carry + sum(k) a_k * b_k  (mod 2**ACC_W)
// where a_k, b_k are the signed IN_W-bit lanes of A and B. load_bias loads S
// with bias and clears Carry (the products of that cycle are not added), rst
// clears both.
//
// The PE keeps the accumulator in carry-save form, so only S + Carry is
// checked, never S or Carry alone. A golden model (acc_ref) is updated with the
// same rule, and compared after every rising edge.
//
// The PE size is a parameter of the testbench itself (IN_W, NUM_MUL, ACC_W),
// so another size needs no edit, only an override when starting vsim:
//   vsim -gIN_W=16 -gNUM_MUL=2 -gACC_W=40 work.tb_PE
//
// Inputs change on the falling edge, so they are stable when the PE samples
// them on the rising edge.
//
//   1. reset
//   2. directed corners: min*min, min*max, max*max, -1*1, zero, mixed lanes,
//      negative bias, bias near the top so the sum wraps
//   3. exhaustive, only if IN_W <= 8: every pair on every lane (2**(2*IN_W) cycles)
//   4. random: N_RANDOM cycles, with random bias loads and resets
// =============================================================================
module tb_PE #(
  parameter int IN_W    = 8,
  parameter int NUM_MUL = 4,
  parameter int ACC_W   = 32
);

  localparam int  NROWS      = NUM_MUL*(IN_W/2 + 1) + 2;
  localparam time CLK_PERIOD = 10ns;
  localparam int  N_RANDOM   = 20000;
  localparam int  AW         = NUM_MUL*IN_W;          // width of the A and B buses
  localparam int  W          = ACC_W;                 // accumulator width
  localparam int  MAXW       = (AW > W) ? AW : W;     // widest bus, for the random generator
  localparam bit  DO_EXH     = (IN_W <= 8);           // exhaustive only while it stays small
  localparam int  NPAIRS     = DO_EXH ? (1 << (2*IN_W)) : 0;  // all (a, b) pairs of one lane, 65536 for IN_W = 8

  // corner values of one signed lane
  localparam logic [IN_W-1:0] LANE_MIN = {1'b1, {(IN_W-1){1'b0}}};  // -2**(IN_W-1), -128 for 8 bits
  localparam logic [IN_W-1:0] LANE_MAX = {1'b0, {(IN_W-1){1'b1}}};  //  2**(IN_W-1)-1, 127 for 8 bits
  localparam logic [IN_W-1:0] LANE_ONE = IN_W'(1);
  localparam logic [IN_W-1:0] LANE_M1  = '1;                         // -1

  logic          clk = 1'b0;
  logic          rst;
  logic          load_bias;
  logic [AW-1:0] A;
  logic [AW-1:0] B;
  logic [W-1:0]  bias;
  logic [W-1:0]  S;
  logic [W-1:0]  Carry;

  logic [W-1:0]  acc_ref;   // golden accumulator
  int errors = 0;
  int checks = 0;

  PE #(
    .IN_W    (IN_W),
    .NUM_MUL (NUM_MUL),
    .ACC_W   (ACC_W)
  ) uut (
    .clk       (clk),
    .rst       (rst),
    .A         (A),
    .B         (B),
    .bias      (bias),
    .load_bias (load_bias),
    .S         (S),
    .Carry     (Carry)
  );

  always #(CLK_PERIOD/2) clk = ~clk;


  // sum of the signed lane products, mod 2**W
  function automatic logic [W-1:0] dot_ref(logic [AW-1:0] a, logic [AW-1:0] b);
    logic [W-1:0] sum = '0;
    for (int k = 0; k < NUM_MUL; k++) begin
      logic signed [IN_W-1:0] ak;
      logic signed [IN_W-1:0] bk;
      logic signed [W-1:0]    p;
      ak  = a[k*IN_W +: IN_W];
      bk  = b[k*IN_W +: IN_W];
      p   = ak * bk;   // both signed: sign-extended to W bits before the multiply
      sum = sum + p;
    end
    return sum;
  endfunction : dot_ref


  // random bits of any width ($urandom alone gives only 32)
  function automatic logic [MAXW-1:0] rand_bits();
    logic [MAXW-1:0] v;
    for (int i = 0; i < MAXW; i++) begin
      v[i] = $urandom_range(0, 1);
    end
    return v;
  endfunction : rand_bits


  // the same lane value in every lane
  function automatic logic [AW-1:0] lanes(logic [IN_W-1:0] v);
    return {NUM_MUL{v}};
  endfunction : lanes


  task automatic check();
    logic [W-1:0] got;
    got    = S + Carry;
    checks = checks + 1;
    if (got !== acc_ref) begin
      errors = errors + 1;
      if (errors <= 10) begin
        $error("t=%0t: S+Carry = %h, expected %h (S = %h, Carry = %h, A = %h, B = %h, bias = %h, load_bias = %b)",
               $time, got, acc_ref, S, Carry, A, B, bias, load_bias);
      end
      acc_ref = got;   // resync, so one error does not make every later check fail
    end
  endtask : check


  // one clock: drive the inputs, update the golden model, check after the edge
  task automatic step(input logic rst_i, input logic load_i,
                      input logic [AW-1:0] a_i, input logic [AW-1:0] b_i, input logic [W-1:0] bias_i);
    @(negedge clk);
    rst       = rst_i;
    load_bias = load_i;
    A         = a_i;
    B         = b_i;
    bias      = bias_i;

    if (rst_i)       acc_ref = '0;
    else if (load_i) acc_ref = bias_i;
    else             acc_ref = acc_ref + dot_ref(a_i, b_i);

    @(posedge clk);
    #1;
    check();
  endtask : step


  initial begin
    logic [AW-1:0] a_mix;
    logic [AW-1:0] b_mix;

    $display("PE: %0d lanes of %0d x %0d bits, ACC_W = %0d, NROWS = %0d, NUM_LAYERS_D = %0d, PE_CONST = %h",
             NUM_MUL, IN_W, IN_W, ACC_W, NROWS,
             uut.dadda_tree_i.NUM_LAYERS_D, uut.partial_generator_i.PE_CONST);   // read from inside the PE

    rst = 1'b1; load_bias = 1'b0; A = '0; B = '0; bias = '0; acc_ref = '0;

    // 1. reset
    step(1'b1, 1'b0, '0, '0, '0);
    step(1'b1, 1'b0, '0, '0, '0);

    // 2. directed corners
    step(1'b0, 1'b1, '0, '0, '0);                                         // bias 0
    repeat (5) step(1'b0, 1'b0, lanes(LANE_MIN), lanes(LANE_MIN), '0);    // min * min, the largest product
    repeat (5) step(1'b0, 1'b0, lanes(LANE_MIN), lanes(LANE_MAX), '0);    // min * max, the most negative
    repeat (5) step(1'b0, 1'b0, lanes(LANE_MAX), lanes(LANE_MAX), '0);    // max * max
    repeat (3) step(1'b0, 1'b0, lanes(LANE_M1),  lanes(LANE_ONE), '0);    //  -1 * 1
    repeat (3) step(1'b0, 1'b0, '0, '0, '0);                              // nothing added

    // mixed lanes: lane k cycles through min*max, max*min, 1*-1, -1*1
    for (int k = 0; k < NUM_MUL; k++) begin
      case (k % 4)
        0: begin a_mix[k*IN_W +: IN_W] = LANE_MIN; b_mix[k*IN_W +: IN_W] = LANE_MAX; end
        1: begin a_mix[k*IN_W +: IN_W] = LANE_MAX; b_mix[k*IN_W +: IN_W] = LANE_MIN; end
        2: begin a_mix[k*IN_W +: IN_W] = LANE_ONE; b_mix[k*IN_W +: IN_W] = LANE_M1;  end
        3: begin a_mix[k*IN_W +: IN_W] = LANE_M1;  b_mix[k*IN_W +: IN_W] = LANE_ONE; end
      endcase
    end
    step(1'b0, 1'b1, '0, '0, {W{1'b1}} << IN_W);                          // negative bias
    repeat (5) step(1'b0, 1'b0, a_mix, b_mix, '0);
    step(1'b0, 1'b1, '0, '0, {1'b0, {(W-1){1'b1}}} - W'(15));             // bias near the top: the sum wraps
    repeat (5) step(1'b0, 1'b0, lanes(LANE_MIN), lanes(LANE_MIN), '0);

    // 3. exhaustive: lane k gets pair (j + k*NPAIRS/NUM_MUL) mod NPAIRS, so every lane sees every pair
    if (DO_EXH) begin
      step(1'b0, 1'b1, '0, '0, '0);
      for (int j = 0; j < NPAIRS; j++) begin
        logic [AW-1:0] a_v;
        logic [AW-1:0] b_v;
        for (int k = 0; k < NUM_MUL; k++) begin
          logic [2*IN_W-1:0] pair;
          pair = (j + k*(NPAIRS/NUM_MUL)) % NPAIRS;
          a_v[k*IN_W +: IN_W] = pair[2*IN_W-1:IN_W];
          b_v[k*IN_W +: IN_W] = pair[IN_W-1:0];
        end
        step(1'b0, 1'b0, a_v, b_v, '0);
      end
    end else begin
      $display("exhaustive phase skipped: IN_W = %0d gives 2**%0d pairs", IN_W, 2*IN_W);
    end

    // 4. random, with an occasional bias load (3%) or reset (0.5%)
    repeat (N_RANDOM) begin
      int r;
      logic [MAXW-1:0] ra;
      logic [MAXW-1:0] rb;
      logic [MAXW-1:0] rbias;
      r     = $urandom_range(0, 999);
      ra    = rand_bits();
      rb    = rand_bits();
      rbias = rand_bits();
      step(r < 5, (r >= 5) && (r < 35), ra[AW-1:0], rb[AW-1:0], rbias[W-1:0]);
    end

    if (errors == 0) begin
      $display("PASS: %0d checks, no errors", checks);
    end else begin
      $display("FAIL: %0d errors out of %0d checks", errors, checks);
    end
    $finish;
  end

endmodule : tb_PE
