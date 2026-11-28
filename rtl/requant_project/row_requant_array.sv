// ARRAY_ROWS requant units fed by one PE column per clock.
//
// requant_en_i = 1 : every unit takes the current column (pe_acc_i[r] is
//                    row r of the selected column). The controller sequences
//                    the readout: COLS enabled cycles, one per column.
// requant_en_i = 0 : the packed words hold.
//
// requant_set selects int8 requantized packing or int32 packing, see
// row_requant_unit.
`default_nettype none

module row_requant_array #(
  parameter int unsigned ARRAY_ROWS = 16,
  parameter int unsigned ACC_W      = 32,
  parameter int unsigned SHIFT_W    = 5,
  parameter int unsigned COLS       = 4
) (
  input  wire logic                        clk_i,
  input  wire logic                        rst_ni,
  input  wire logic                        requant_en_i,
  input  wire logic                        requant_set,

  input  wire logic signed [ACC_W-1:0]     pe_acc_i [ARRAY_ROWS],   // final PE results, one per row

  input  wire logic                        relu_enable_i,
  input  wire logic        [SHIFT_W-1:0]   shift_i,

  output logic        [COLS*ACC_W-1:0]     result_mem_wdata_o [ARRAY_ROWS]
);

  for (genvar r = 0; r < ARRAY_ROWS; r++) begin : gen_row_unit
    row_requant_unit #(
      .ACC_W   (ACC_W),
      .SHIFT_W (SHIFT_W),
      .COLS    (COLS)
    ) i_row_requant_unit (
      .clk_i         (clk_i),
      .rst_ni        (rst_ni),
      .en_i          (requant_en_i),
      .requant_set   (requant_set),
      .acc_i         (pe_acc_i[r]),
      .relu_enable_i (relu_enable_i),
      .shift_i       (shift_i),
      .out_data_o    (result_mem_wdata_o[r])
    );
  end

endmodule

`default_nettype wire
