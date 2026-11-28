// Requantization and output packing for one row of the PE array.
//
//   value = acc >>> shift            (acc = final PE result, already summed)
//   value = ReLU(value)              (if relu_enable_i)
//   byte  = saturate_to_int8(value)
//
// The controller reads the row out column by column, one column per cycle
// with en_i high, and pack_q collects COLS values:
//
//   requant_set = 1 : int8 results, shifted into pack_q[8*COLS-1:0], the first
//                     column ends in [7:0]. After COLS columns
//                     pack_q[31:0] = {C[i][3], C[i][2], C[i][1], C[i][0]}.
//   requant_set = 0 : int32 results, shifted into the whole register, the first
//                     column ends in lane 0. After COLS columns
//                     lane j (pack_q[ACC_W*j +: ACC_W]) = C[i][j].
//
// en_i = 0 : pack_q holds its value. The writer reads it after the readout,
//            so it must not be cleared.
`default_nettype none

module row_requant_unit #(
  parameter int unsigned ACC_W   = 32,
  parameter int unsigned SHIFT_W = 5,
  parameter int unsigned COLS    = 4
) (
  input  wire logic                        clk_i,
  input  wire logic                        rst_ni,
  input  wire logic                        en_i,

  input  wire logic                        requant_set,

  input  wire logic signed [ACC_W-1:0]     acc_i,
  input  wire logic                        relu_enable_i,
  input  wire logic        [SHIFT_W-1:0]   shift_i,

  output logic        [COLS*ACC_W-1:0]     out_data_o
);

  localparam int unsigned PACK_W = COLS * ACC_W;
  localparam int unsigned BYTE_W = COLS * 8;

  localparam logic signed [ACC_W-1:0] INT8_MAX = 127;
  localparam logic signed [ACC_W-1:0] INT8_MIN = -128;

  logic signed [ACC_W-1:0] shifted_value;
  logic        [7:0]       requant_value;
  logic        [PACK_W-1:0] pack_q;

  always_comb begin
    shifted_value = acc_i >>> shift_i;

    if (relu_enable_i && (shifted_value < 0))
      requant_value = 8'h00;
    else if (shifted_value > INT8_MAX)
      requant_value = 8'h7f;
    else if (shifted_value < INT8_MIN)
      requant_value = 8'h80;
    else
      requant_value = shifted_value[7:0];
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni)
      pack_q <= '0;
    else if (en_i) begin
      if (requant_set)
        pack_q[BYTE_W-1:0] <= {requant_value, pack_q[BYTE_W-1:8]};
      else
        pack_q <= {acc_i, pack_q[PACK_W-1:ACC_W]};
    end
  end

  assign out_data_o = pack_q;

endmodule

`default_nettype wire
