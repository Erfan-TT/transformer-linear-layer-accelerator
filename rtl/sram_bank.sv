/**************************************************************************************
*   File Name   : sram_bank.sv
*   Description : Parameterizable 2 port SRAM bank with interleaved address space
*                 - Both ports support 32 bit and full width access
*                 - Physical SRAM macros are 256 words x 32 bits
*   Author      : Erfan Taheri
**************************************************************************************/
`default_nettype none

module sram_bank #(
    parameter int DATA_WIDTH = 128,
    parameter int NUM_WORDS  = 1024,

    localparam int ADDR_W   = $clog2(NUM_WORDS),
    localparam int A_ADDR_W = $clog2(NUM_WORDS * (DATA_WIDTH / 32))
)(
    input wire logic clk_i,
    input wire logic rst_ni,

    // *_word_i selects 32 bit access when high, full width access when low
    // In word mode, the selected 32 bit word uses the low bits of the data bus 

    // Port A
    input  wire logic                  a_en_i,
    input  wire logic                  a_we_i,
    input  wire logic [3:0]            a_be_i,   // byte enables, word mode only
    input  wire logic                  a_word_i,
    input  wire logic [A_ADDR_W-1:0]   a_addr_i,
    input  wire logic [DATA_WIDTH-1:0] a_wdata_i,
    output logic [DATA_WIDTH-1:0] a_rdata_o,

    // Port B
    input  wire logic                  b_en_i,
    input  wire logic                  b_we_i,
    input  wire logic                  b_word_i,
    input  wire logic [A_ADDR_W-1:0]   b_addr_i,
    input  wire logic [DATA_WIDTH-1:0] b_wdata_i,
    output logic [DATA_WIDTH-1:0] b_rdata_o
);

    localparam int MACRO_W = 32;
    localparam int MACRO_D = 256;

    localparam int N_WIDTH = DATA_WIDTH / MACRO_W;
    localparam int N_DEPTH = NUM_WORDS / MACRO_D;

`ifndef SYNTHESIS
    initial begin
        if (DATA_WIDTH < MACRO_W || DATA_WIDTH % MACRO_W != 0)
            $fatal(1, "sram_bank: DATA_WIDTH must be a multiple of 32");
        if (NUM_WORDS < MACRO_D || NUM_WORDS % MACRO_D != 0)
            $fatal(1, "sram_bank: NUM_WORDS must be a multiple of 256");
    end
`endif

    localparam int SEL_W  = (N_DEPTH > 1) ? $clog2(N_DEPTH) : 1;
    localparam int LANE_W = (N_WIDTH > 1) ? $clog2(N_WIDTH) : 1;

    // Each macro has a 32 bit output
    wire [31:0] qa [N_DEPTH][N_WIDTH];
    wire [31:0] qb [N_DEPTH][N_WIDTH];

    logic [SEL_W-1:0]  a_sel_q, b_sel_q;
    logic [LANE_W-1:0] a_lane_q, b_lane_q;
    logic a_word_q, b_word_q;

    // 32 bit word addresses -> wide word addresses and lanes
    wire [ADDR_W-1:0] a_wide_addr = ADDR_W'(int'(a_addr_i) / N_WIDTH);
    wire [LANE_W-1:0] a_lane      = LANE_W'(int'(a_addr_i) % N_WIDTH);
    wire [ADDR_W-1:0] b_wide_addr = ADDR_W'(int'(b_addr_i) / N_WIDTH);
    wire [LANE_W-1:0] b_lane      = LANE_W'(int'(b_addr_i) % N_WIDTH);

    // Interleaved depth addressing
    wire [SEL_W-1:0] a_bank = SEL_W'(int'(a_wide_addr) % N_DEPTH);
    wire [SEL_W-1:0] b_bank = SEL_W'(int'(b_wide_addr) % N_DEPTH);

    wire [7:0] a_row = 8'(int'(a_wide_addr) / N_DEPTH);
    wire [7:0] b_row = 8'(int'(b_wide_addr) / N_DEPTH);

    // Port A bit mask (1 = write the bit). Byte enables apply in word mode,
    // full width writes always write every bit. Port B is always full mask.
    wire [31:0] a_bm = a_word_i ? {{8{a_be_i[3]}}, {8{a_be_i[2]}}, {8{a_be_i[1]}}, {8{a_be_i[0]}}}
                                : 32'hFFFF_FFFF;

    // Register the selected depth region and word lane on reads
    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            a_sel_q  <= '0;
            a_lane_q <= '0;
            b_lane_q <= '0;
            a_word_q <= 1'b0;
            b_word_q <= 1'b0;
            b_sel_q  <= '0;
        end else begin
            if (a_en_i && !a_we_i) begin
                a_sel_q  <= a_bank;
                a_lane_q <= a_lane;
                a_word_q <= a_word_i;
            end

            if (b_en_i && !b_we_i) begin
                b_sel_q  <= b_bank;
                b_lane_q <= b_lane;
                b_word_q <= b_word_i;
            end
        end
    end

    // Word reads return the selected lane. Full width reads return every lane
    for (genvar w = 0; w < N_WIDTH; w++) begin : GEN_OUTPUT
        if (w == 0) begin : g_w0
        always_comb begin
            if (a_word_q) 
                a_rdata_o[w*32 +: 32] = qa[a_sel_q][a_lane_q];
            else          
                a_rdata_o[w*32 +: 32] = qa[a_sel_q][w];

            if (b_word_q)
                b_rdata_o[w*32 +: 32] = qb[b_sel_q][b_lane_q];
            else          
                b_rdata_o[w*32 +: 32] = qb[b_sel_q][w];
        end
        end else begin : g_wn
        always_comb begin
            if (a_word_q) 
                a_rdata_o[w*32 +: 32] = 32'b0;
            else          
                a_rdata_o[w*32 +: 32] = qa[a_sel_q][w];

            if (b_word_q) 
                b_rdata_o[w*32 +: 32] = 32'b0;
            else          
                b_rdata_o[w*32 +: 32] = qb[b_sel_q][w];
        end
        end
    end

    // Physical SRAM array
    for (genvar d = 0; d < N_DEPTH; d++) begin : GEN_DEPTH

        wire a_sel = (a_bank == d);
        wire b_sel = (b_bank == d);

        for (genvar w = 0; w < N_WIDTH; w++) begin : GEN_WIDTH

            // Select one lane in word mode, or all lanes in full width mode
            wire a_word_sel = a_sel && (!a_word_i || (a_lane == w));
            wire b_word_sel = b_sel && (!b_word_i || (b_lane == w));

            RM_IHPSG13_2P_256x32_c2_bm_bist u_sram (
                // Port A
                .A_CLK       (clk_i),
                .A_MEN       (a_en_i && a_word_sel),
                .A_WEN       (a_en_i && a_word_sel && a_we_i),
                .A_REN       (a_en_i && a_word_sel && !a_we_i),
                .A_ADDR      (a_row),
                .A_DIN       (a_word_i ? a_wdata_i[31:0] : a_wdata_i[(w+1)*32-1 : w*32]),
                .A_DOUT      (qa[d][w]),
                .A_BM        (a_bm),
                .A_DLY       (1'b1),

                // Port B
                .B_CLK       (clk_i),
                .B_MEN       (b_en_i && b_word_sel),
                .B_WEN       (b_en_i && b_word_sel && b_we_i),
                .B_REN       (b_en_i && b_word_sel && !b_we_i),
                .B_ADDR      (b_row),
                .B_DIN       (b_word_i ? b_wdata_i[31:0] : b_wdata_i[(w+1)*32-1 : w*32]),
                .B_DOUT      (qb[d][w]),
                .B_BM        (32'hFFFF_FFFF),
                .B_DLY       (1'b1),

                // BIST disabled
                .A_BIST_CLK  (1'b0),
                .A_BIST_EN   (1'b0),
                .A_BIST_MEN  (1'b0),
                .A_BIST_WEN  (1'b0),
                .A_BIST_REN  (1'b0),
                .A_BIST_ADDR ('0),
                .A_BIST_DIN  ('0),
                .A_BIST_BM   ('0),

                .B_BIST_CLK  (1'b0),
                .B_BIST_EN   (1'b0),
                .B_BIST_MEN  (1'b0),
                .B_BIST_WEN  (1'b0),
                .B_BIST_REN  (1'b0),
                .B_BIST_ADDR ('0),
                .B_BIST_DIN  ('0),
                .B_BIST_BM   ('0)
            );

        end
    end

endmodule

`default_nettype wire
