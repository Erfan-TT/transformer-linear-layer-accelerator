
module mul_block #(
    parameter  int               IN_W         = 8,           // width of A and B
    parameter  int               ACC_W        = 32,          // width of every output row
    parameter  logic [ACC_W-1:0] CONST_ROW    = '0,          // added to the correction row: PE_CONST for block 0, 0 for the others
    localparam int               ROWS_PER_MUL = IN_W/2 + 1   // IN_W/2 Booth rows + the correction row
)
(
    input  logic [IN_W-1:0]  A,
    input  logic [IN_W-1:0]  B,
    output logic [ACC_W-1:0] block_pps [0:ROWS_PER_MUL-1]
);

localparam int num_rows = ROWS_PER_MUL;

// Padded B, added zero to lsb
logic [IN_W:0] B_padded;

// Booth encoder outputs
logic [2:0] sel_array [0:IN_W/2-1];

// Negation bits
logic [IN_W/2-1:0] neg_bits;

// Correction vector
logic [2*IN_W-1:0] correction_v;

// Local partial products
logic [2*IN_W-1:0] local_pp_array [0:num_rows-1];

assign B_padded = {B, 1'b0};

// Generate Booth partial products
for (genvar i = 0; i < IN_W/2; i++) begin : gen_booth

    booth_encoder encoder_i (
        .b_in(B_padded[2*i+2:2*i]),
        .sel(sel_array[i])
    );

    mux_and_shift #(
        .N(IN_W)
    ) mux_and_shift_i (
        .A(A),
        .sel(sel_array[i]),
        .pp(local_pp_array[i])
    );

    assign neg_bits[i] = sel_array[i][2];

end

// Correction vector
corrector #(
    .N(IN_W)
) corrector_i (
    .neg_bits(neg_bits),
    .correction_V(correction_v)
);

// Last partial-product row
assign local_pp_array[num_rows-1] = correction_v;

// Shift and extend partial products
for (genvar i = 0; i < num_rows; i++) begin : gen_outputs

    if (i < num_rows-1) begin
        assign block_pps[i] = $unsigned(local_pp_array[i]) << (2*i);
    end
    else begin
        // CONST_ROW is zero below bit IN_W, so OR is the same as add here
        assign block_pps[i] = ACC_W'(correction_v) | CONST_ROW;
    end

end

endmodule
