// =============================================================================
// dadda_types.svh : bitmap types for the Dadda schedule, plus the layer heights.
//
// Include file, pasted inside dadda_tree (and tb_dadda_tree), so the types can
// follow that module's parameters. The including module must declare, before
// the `include: ACC_W and NROWS.
//
// VHDL -> SystemVerilog notes:
//   * VHDL type "array of bit"         -> SV 2-state "bit" vector
//   * VHDL "natural"                   -> SV "int". It is signed on purpose:
//     with lev = 0, "lev-1" must be -1 so that "for i = 0 to lev-1" runs zero
//     times. With "int unsigned" it would wrap to 4294967295.
//   * VHDL deferred constant (declared in the package, valued in the body).
//     SV has no deferred constants, so NUM_LAYERS_D is written after the
//     functions it needs. A name has to be declared before it is used, so the
//     order of this file matters.
//   * Unconstrained arrays (natural range <>) do not exist for SV typedefs.
//     fa_args_t and rem_bit_args_t get a fixed upper bound (NROWS), and the
//     caller only reads the first fa_count_col / remaining_count entries.
//   * The multi-level types (row_t, sys_t, full_sys_t, fa_pos_t, fa_args_t)
//     are PACKED arrays. Verilator evaluates constant functions only over
//     packed data and 1-D unpacked arrays of basic types: an array of arrays
//     ("Array of non-basic dtype") or a write into an element of one ("Select
//     LHS isn't simple variable") stops elaboration. Indexing reads the same
//     either way, x[lev][row][col], so the functions and the generated
//     hardware do not change. Initialise them with '0, not '{default: ...}.
// =============================================================================
  typedef bit   [0:ACC_W-1] col_t;                // one bit per column, '1' = a bit lives there
  typedef col_t [0:NROWS-1] row_t;                // all rows of one layer

  typedef logic [0:2][31:0] fa_pos_t;             // the three input rows of one FA
  typedef fa_pos_t [0:NROWS-1] fa_args_t;         // VHDL: array(natural range <>), sized here to the max
  typedef int    ha_args_t [0:1];                  // the two input rows of one HA

  typedef int    rem_bit_args_t [0:NROWS-1];       // VHDL: array(natural range <>), sized here to the max


  function automatic int height_dadda(int lev);
    int temp = 2;
    for (int i = 0; i <= lev-1; i++) begin // i changed lev-2 to lev -1
      temp = (temp*3)/2;
    end
    return temp;
  endfunction : height_dadda


  function automatic int num_layers_dadda(int NROWS);
    int temp  = 2;
    int level = 1;
    while (NROWS > temp) begin
      temp  = height_dadda(level);
      level = level + 1;
    end
    return level;
  endfunction : num_layers_dadda


  // now we can give value to the number of layer constant
  localparam int NUM_LAYERS_D = num_layers_dadda(NROWS);

  // VHDL sys_t was unconstrained (natural range <>), but it was only ever used
  // as sys_t(0 to NUM_LAYERS_D-1), so it is fixed to that size here.
  typedef row_t [0:NUM_LAYERS_D-1] sys_t;
