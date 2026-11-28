// =============================================================================
// pe_const.svh : the PE bias cancellation constant.
//
// This is an include file, not a package: it is pasted inside every module
// that needs PE_CONST, so it can see that module's parameters. A package can
// not, its contents are fixed at one size for the whole compile.
//
// The including module must declare, before the `include:
//   IN_W, NUM_MUL, ACC_W  (int parameters)
//
// It declares:
//   pe_const()  and  localparam PE_CONST
// =============================================================================

  // mux_and_shift flips the sign bit of every (IN_W+1)-bit Booth row. For a
  // two's complement number v that gives the unsigned value v + 2**IN_W, which
  // is never negative, so zero-filling above it needs no sign extension. Row i
  // sits at weight 2**(2i), so it is 2**(IN_W+2i) too large.
  //
  // One block is too large by sum(i = 0 .. IN_W/2-1) 2**(IN_W+2i)
  // (0x5500 for IN_W = 8), all NUM_MUL blocks by NUM_MUL times that. This
  // function returns minus the total, mod 2**ACC_W (0xFFFEAC00 for 4 x 8 bits,
  // ACC_W = 32). It goes once into the correction row of block 0.
  //
  // The VHDL multiplier used 0xAB00 = 2**16 - 0x5500, which cancels the bias
  // only mod 2**(2*IN_W): it leaves an extra 2**16, invisible in a 16-bit
  // product but not in a 32-bit accumulator. That is why the constant has to
  // be computed at ACC_W bits.
  //
  // Every term is a multiple of 2**IN_W, so the constant is zero below bit
  // IN_W and never collides with the Booth "+1" bits (bits 0 .. IN_W-2).
  function automatic logic [ACC_W-1:0] pe_const();
    logic [ACC_W-1:0] v = '0;
    for (int b = 0; b < NUM_MUL; b++) begin
      for (int i = 0; i <= IN_W/2-1; i++) begin
        v = v - (ACC_W'(1) << (IN_W + 2*i));
      end
    end
    return v;
  endfunction : pe_const

  localparam logic [ACC_W-1:0] PE_CONST = pe_const();
