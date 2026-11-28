`timescale 1ns/1ps
// Testbench for row_requant_array (no bias, no handshake).
//
// Driver   : drives one PE column per negedge while requant_en_i = 1 and
//            builds the expected packed words + the cycle they must appear.
// Monitor  : every negedge checks
//              - each write pulse matches the next expected word, at the
//                exact expected cycle,
//              - the write pulse is never high two cycles in a row,
//              - when enable was 0 at the last edge, write = 0 and all
//                output words are zero.
//
// Tests
//   1. ReLU off, shift 5, 16 columns back-to-back            -> 4 words
//   2. ReLU on,  shift 3, 16 columns back-to-back            -> 4 words
//   3. enable drops after 3 columns (partial group dropped),
//      then 4 columns                                        -> 1 word
//   4. shift 0 then shift 31, back-to-back                   -> 2 words
module tb_row_requant_array;

  localparam int ARRAY_ROWS     = 16;
  localparam int ACC_W          = 32;
  localparam int SHIFT_W        = 5;
  localparam int MAX_WORDS      = 64;
  localparam int EXPECTED_WRITES = 11;

  logic                       clk_i;
  logic                       rst_ni;
  logic                       requant_en_i;
  logic signed [ACC_W-1:0]    pe_acc_i [ARRAY_ROWS];
  logic                       relu_enable_i;
  logic        [SHIFT_W-1:0]  shift_i;
  logic                       result_mem_write_o;
  logic        [31:0]         result_mem_wdata_o [ARRAY_ROWS];

  // Scoreboard. Each variable has exactly one writing process.
  // Written by the driver (main initial):
  logic [31:0] exp_word  [MAX_WORDS][ARRAY_ROWS];
  int          exp_cycle [MAX_WORDS];
  int          exp_wr      = 0;
  logic [31:0] group_word [ARRAY_ROWS];   // word the driver is building
  int          group_count = 0;           // mirrors the DUT counter
  // Written by the monitor:
  int          exp_rd      = 0;
  int          error_count = 0;
  int          writes_seen = 0;
  logic        prev_write  = 1'b0;
  // Written by the cycle counter:
  int          cycle       = 0;
  logic        en_sampled  = 1'b0;        // requant_en_i at the last posedge

  initial begin
    $dumpfile("row_requant_array.vcd");
    $dumpvars(0, tb_row_requant_array);
  end

  // ------------------------------------------------------------
  // DUT
  // ------------------------------------------------------------
  row_requant_array #(
    .ARRAY_ROWS (ARRAY_ROWS),
    .ACC_W      (ACC_W),
    .SHIFT_W    (SHIFT_W)
  ) i_dut (
    .clk_i              (clk_i),
    .rst_ni             (rst_ni),
    .requant_en_i       (requant_en_i),
    .pe_acc_i           (pe_acc_i),
    .relu_enable_i      (relu_enable_i),
    .shift_i            (shift_i),
    .result_mem_write_o (result_mem_write_o),
    .result_mem_wdata_o (result_mem_wdata_o)
  );

  // ------------------------------------------------------------
  // 10 ns clock + cycle counter
  // ------------------------------------------------------------
  initial begin
    clk_i = 1'b0;
    forever #5 clk_i = ~clk_i;
  end

  initial begin
    forever begin
      @(posedge clk_i);
      cycle      = cycle + 1;
      en_sampled = requant_en_i;
    end
  end

  // ------------------------------------------------------------
  // Golden model
  // ------------------------------------------------------------
  function automatic logic [7:0] requant_golden(
    input int value,
    input int shift_amount,
    input bit relu_enable
  );
    int shifted;
    shifted = value >>> shift_amount;
    if (relu_enable && (shifted < 0)) shifted = 0;
    if (shifted >  127)               shifted = 127;
    if (shifted < -128)               shifted = -128;
    return shifted[7:0];
  endfunction

  // ------------------------------------------------------------
  // Drive one column (one clock with enable high)
  // ------------------------------------------------------------
  task automatic drive_column(
    input int col_id,
    input int shift_amount,
    input bit relu
  );
    int acc;
    begin
      @(negedge clk_i);
      requant_en_i  = 1'b1;
      shift_i       = shift_amount[SHIFT_W-1:0];
      relu_enable_i = relu;

      for (int r = 0; r < ARRAY_ROWS; r++) begin
        // Different scale for each byte position so we get small values,
        // big positives (saturate to 127) and big negatives (-128).
        acc = (r * 85 + col_id * 61 - 500) * (1 + (col_id % 4) * 20);
        pe_acc_i[r] = acc;

        group_word[r] = {requant_golden(acc, shift_amount, relu),
                         group_word[r][31:8]};
      end

      group_count = group_count + 1;
      if (group_count == 4) begin
        for (int r = 0; r < ARRAY_ROWS; r++)
          exp_word[exp_wr][r] = group_word[r];
        exp_cycle[exp_wr] = cycle + 1;   // pulse right after the next posedge
        exp_wr      = exp_wr + 1;
        group_count = 0;
      end
    end
  endtask

  // ------------------------------------------------------------
  // Enable low for n clocks
  // ------------------------------------------------------------
  task automatic idle(input int n);
    repeat (n) begin
      @(negedge clk_i);
      requant_en_i = 1'b0;
      group_count  = 0;                 // DUT discards a partial group
    end
  endtask

  // ------------------------------------------------------------
  // Monitor
  // ------------------------------------------------------------
  initial begin
    forever begin
      @(negedge clk_i);
      if (rst_ni) begin

        if (result_mem_write_o && prev_write) begin
          $error("cycle %0d: write pulse longer than 1 cycle", cycle);
          error_count++;
        end

        if (result_mem_write_o) begin
          writes_seen++;
          if (exp_rd == exp_wr) begin
            $error("cycle %0d: unexpected write", cycle);
            error_count++;
          end else begin
            if (cycle != exp_cycle[exp_rd]) begin
              $error("word %0d: write at cycle %0d, expected cycle %0d",
                     exp_rd, cycle, exp_cycle[exp_rd]);
              error_count++;
            end
            for (int r = 0; r < ARRAY_ROWS; r++) begin
              if (result_mem_wdata_o[r] !== exp_word[exp_rd][r]) begin
                $error("word %0d row %0d: expected %08h got %08h",
                       exp_rd, r, exp_word[exp_rd][r], result_mem_wdata_o[r]);
                error_count++;
              end
            end
            $display("  cycle %4d: word %0d OK", cycle, exp_rd);
            exp_rd++;
          end
        end

        if (!en_sampled) begin
          if (result_mem_write_o) begin
            $error("cycle %0d: write while disabled", cycle);
            error_count++;
          end
          for (int r = 0; r < ARRAY_ROWS; r++) begin
            if (result_mem_wdata_o[r] !== 32'h0) begin
              $error("cycle %0d row %0d: output %08h not zero while disabled",
                     cycle, r, result_mem_wdata_o[r]);
              error_count++;
            end
          end
        end

      end
      prev_write = result_mem_write_o;
    end
  end

  // ------------------------------------------------------------
  // Main
  // ------------------------------------------------------------
  initial begin
    int total_errors;

    rst_ni        = 1'b0;
    requant_en_i  = 1'b0;
    relu_enable_i = 1'b0;
    shift_i       = '0;
    for (int r = 0; r < ARRAY_ROWS; r++) begin
      pe_acc_i[r]   = '0;
      group_word[r] = '0;
    end

    repeat (3) @(posedge clk_i);
    @(negedge clk_i);
    rst_ni = 1'b1;
    idle(3);

    $display("Test 1: ReLU off, shift 5, 16 columns back-to-back");
    for (int c = 0; c < 16; c++) drive_column(c, 5, 1'b0);
    idle(3);

    $display("Test 2: ReLU on, shift 3, 16 columns back-to-back");
    for (int c = 16; c < 32; c++) drive_column(c, 3, 1'b1);
    idle(3);

    $display("Test 3: enable drops after 3 columns, then a full group");
    for (int c = 32; c < 35; c++) drive_column(c, 4, 1'b0);
    idle(1);
    for (int c = 35; c < 39; c++) drive_column(c, 4, 1'b0);
    idle(3);

    $display("Test 4: shift 0 then shift 31, back-to-back");
    for (int c = 39; c < 43; c++) drive_column(c, 0,  1'b0);
    for (int c = 43; c < 47; c++) drive_column(c, 31, 1'b0);
    idle(3);

    total_errors = error_count;
    if (exp_rd != exp_wr) begin
      $error("%0d expected words never written", exp_wr - exp_rd);
      total_errors++;
    end
    if (writes_seen != EXPECTED_WRITES) begin
      $error("saw %0d writes, expected %0d", writes_seen, EXPECTED_WRITES);
      total_errors++;
    end

    if (total_errors == 0) begin
      $display("");
      $display("==================================");
      $display(" TEST PASSED (%0d packed writes)", writes_seen);
      $display("==================================");
    end else begin
      $fatal(1, "TEST FAILED: %0d errors", total_errors);
    end
    $finish;
  end

endmodule
