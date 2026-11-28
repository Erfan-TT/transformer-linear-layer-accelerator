// =============================================================================
// dadda_tree : Dadda reduction of the NROWS partial-product rows to two rows.
//
// The whole schedule (which bit goes into which FA/HA and which bit is just
// passed down) is computed at elaboration time by constructing_dadda, then
// the generate loops below place the adders.
//
// VHDL -> SystemVerilog notes:
//   * entity + architecture                 -> module
//   * "component FA is ... end component"   -> nothing. SV finds the FA and HA
//     modules by name, no component declaration is needed.
//   * "constant" inside a generate          -> "localparam" inside the
//     generate block. Like in VHDL, it is recomputed for every iteration.
//   * "for ... generate" with a label       -> "for (genvar ...) begin : label"
//   * "if ... generate"                     -> plain "if" inside the module
//   * "FA_i : FA port map (A => x, ...)"    -> "FA FA_i (.A(x), ...)"
//   * signal "<=" outside a process         -> "assign ... ="
//   * The VHDL signal had a default value: layer := (others => ... '0'). An SV
//     variable that is driven by assign/port connections cannot also have an
//     initial value, and bits nobody drives would be X. Only the outputs read
//     such bits (for example C(0) never receives a carry), so the outputs are
//     tied to '0' where the schedule (remaining_system(0)) has no bit.
// =============================================================================
module dadda_tree #(
  parameter  int IN_W         = 8,                        // width of one operand
  parameter  int NUM_MUL      = 4,                        // number of mul_blocks feeding the tree
  parameter  int ACC_W        = 32,                       // width of every row and of C, S
  localparam int ROWS_PER_MUL = IN_W/2 + 1,               // IN_W/2 Booth rows + the correction row
  localparam int NROWS        = NUM_MUL*ROWS_PER_MUL + 2  // + the S and Carry feedback rows
)(
  input  logic [ACC_W-1:0] PP [0:NROWS-1],   // NROWS rows
  output logic [ACC_W-1:0] C,                // carry vector
  output logic [ACC_W-1:0] S                 // sum vector
);

  typedef logic [ACC_W-1:0] pp_word;
  typedef pp_word           pp_array [0:NROWS-1];

  // The schedule functions and types are include files, not packages: pasted
  // here, they see this instance's parameters, so every dadda_tree instance
  // can have its own size. Order matters, each file uses names of the one before.
  `include "pe_const.svh"       // PE_CONST, used by making_inital_layer
  `include "dadda_types.svh"    // NUM_LAYERS_D, col_t, row_t, sys_t, ...
  `include "dadda_math.svh"     // the functions

  localparam full_sys_t full_system = constructing_dadda();

  localparam sys_t remaining_system = full_system[0]; // zero index return remaining_sys
  localparam sys_t HA_matrix        = full_system[1]; // one index return ha matrix
  localparam sys_t FA_matrix        = full_system[2]; // two two return fa matrix


  // one entry per layer, each holding a full set of rows
  typedef pp_array layer_array [0:NUM_LAYERS_D-1];

  layer_array layer;


  assign layer[NUM_LAYERS_D-1] = PP;

  for (genvar lev = NUM_LAYERS_D-1; lev >= 1; lev--) begin : tree // last layer, layer(0) no need to analyze, its the result

    localparam int num_rows_current = num_rows_dadda(lev);

    for (genvar col = 0; col <= ACC_W-1; col++) begin : columns

      localparam int            remaining_count = remaining_counting_func(remaining_system, lev, num_rows_current, col);
      localparam int            fa_count_col    = fa_count_col_dadda(FA_matrix, lev, num_rows_current, col);
      localparam int            ha_flag_col     = ha_flag_col_dadda(HA_matrix, lev, num_rows_current, col);
      localparam int            C_out_counting  = num_C_out_from_prev_col(FA_matrix, HA_matrix, lev, col);
      localparam int            filled_rows     = fa_count_col + ha_flag_col + C_out_counting; //c_out from prev layer
      localparam fa_args_t      FA_args         = fa_arg_func(FA_matrix, num_rows_current, fa_count_col, lev, col);
      localparam rem_bit_args_t rem_bit_args    = remaining_bit_pos(remaining_system, num_rows_current, remaining_count, lev, col);


      for (genvar ID = 0; ID <= fa_count_col-1; ID++) begin : maping_fa

        localparam int row_first_arg = FA_args[ID][0];
        localparam int row_sec_arg   = FA_args[ID][1];
        localparam int row_third_arg = FA_args[ID][2];
        localparam int sum_bit_arg   = ID + C_out_counting;
        localparam int carry_out_arg = ID;

        logic Co_i; // carry out of this FA

        FA FA_i (
          .A  (layer[lev][row_first_arg][col]),
          .B  (layer[lev][row_sec_arg][col]),
          .Ci (layer[lev][row_third_arg][col]),
          .S  (layer[lev-1][sum_bit_arg][col]),        // putting the sum bits after the positions that the prev layer c_out filled
          .Co (Co_i)
        );

        // the top column can have FAs now (the S and Carry rows are full width),
        // so col+1 can be out of range: that carry is dropped (result is mod 2**(ACC_W)),
        // the same as constructing_dadda does with "if (col <= ACC_W-2)"
        if (col+1 <= ACC_W-1) begin : gen_co
          assign layer[lev-1][carry_out_arg][col+1] = Co_i;
        end
      end : maping_fa

      if (ha_flag_col == 1) begin : gen_HA
        localparam ha_args_t HA_args       = ha_arg_func(HA_matrix, num_rows_current, lev, col);
        localparam int       row_first_arg = HA_args[0];
        localparam int       row_sec_arg   = HA_args[1];
        localparam int       sum_bit_arg   = fa_count_col + C_out_counting;
        localparam int       carry_out_arg = fa_count_col;

        logic Co_i; // carry out of this HA

        HA HA_i (
          .A  (layer[lev][row_first_arg][col]),
          .B  (layer[lev][row_sec_arg][col]),
          .S  (layer[lev-1][sum_bit_arg][col]),        // putting after the sum bits of FAs and c_out bits from prev layer
          .Co (Co_i)
        );

        if (col+1 <= ACC_W-1) begin : gen_co      // dropped in the top column, see maping_fa
          assign layer[lev-1][carry_out_arg][col + 1] = Co_i;
        end
      end : gen_HA

      // passing the rest, loop over the remaining system bits at col, for all rows, and find the i_th bit position
      for (genvar i = 0; i <= (remaining_count -1); i++) begin : passing_loop
        localparam int bit_position = rem_bit_args[i];
        assign layer[lev-1][filled_rows + i][col] = layer[lev][bit_position][col];
      end : passing_loop

    end : columns

  end : tree


  // C <= layer(0)(0); S <= layer(0)(1);
  // plus the '0 for the positions where the last layer holds no bit (see header)
  for (genvar col = 0; col <= ACC_W-1; col++) begin : outputs
    if (remaining_system[0][0][col] == 1'b1) begin : C_bit
      assign C[col] = layer[0][0][col];
    end else begin : C_zero
      assign C[col] = 1'b0;
    end

    if (remaining_system[0][1][col] == 1'b1) begin : S_bit
      assign S[col] = layer[0][1][col];
    end else begin : S_zero
      assign S[col] = 1'b0;
    end
  end : outputs

endmodule : dadda_tree
