/**************************************************************************************
*   File Name   : sram_wrapper.sv
*   Description : SRAM bank wrapper providing parallel access to NUM_BANKS dual port banks
*                 - translates byte addresses to physical addresses
*                 - implements request/response handshaking
*   Author      : Erfan Taheri
**************************************************************************************/
`default_nettype none

module sram_wrapper
    import basil_sram_pkg::*;
(
    input wire logic clk_i,
    input wire logic rst_ni,

    // 32 bit ports
    input  wire sram_a_req_t a_req_i [NUM_BANKS],
    output sram_a_rsp_t a_rsp_o [NUM_BANKS],

    // full width ports
    input  wire sram_b_req_t b_req_i [NUM_BANKS],
    output sram_b_rsp_t b_rsp_o [NUM_BANKS],

    output logic [NUM_BANKS-1:0] bank_busy_o
);

    localparam int WORD_SHIFT = $clog2(WORD_BYTES);

    for (genvar i = 0; i < NUM_BANKS; i++) begin : GEN_SRAM

        localparam int NW = BANK_WORDS[i];

        localparam int unsigned BASE = bank_base(i);
        localparam int unsigned LIMIT = BASE + NW * WORD_BYTES;
        localparam logic [AW-1:0] BASE_ADDR = AW'(BASE);
        localparam logic [AW-1:0] LIMIT_ADDR = AW'(LIMIT);

        localparam int A_ADDR_W = $clog2(NW * (DATA_WIDTH / 32));
        localparam int B_ADDR_W = A_ADDR_W;

        logic [A_ADDR_W-1:0]    a_phy_addr;
        logic [B_ADDR_W-1:0]    b_phy_addr;
        logic [AW-1:0] a_relative_addr, b_relative_addr;

        logic [DATA_WIDTH-1:0]  a_bank_rdata;
        logic [DATA_WIDTH-1:0]  b_bank_rdata;

        logic a_addr_ok, b_addr_ok;
        logic a_accept, b_accept;
        logic write_conflict;

        logic a_valid_q, b_valid_q;
        logic a_error_q, b_error_q;
        logic a_read_q, b_read_q;
        logic a_held_q, b_held_q;
        logic [31:0] a_rdata_hold_q;
        logic [DATA_WIDTH-1:0] b_rdata_hold_q;

        // Check bank range and byte alignment. Bank 0 has no lower bound.
        if (i == 0) begin : GEN_FIRST_BANK_CHECK
            assign a_addr_ok = (a_req_i[i].addr < LIMIT_ADDR) &&
                               (a_req_i[i].addr[1:0] == '0);
            assign b_addr_ok = (b_req_i[i].addr < LIMIT_ADDR) &&
                               (b_req_i[i].addr[WORD_SHIFT-1:0] == '0);
        end else begin : GEN_OTHER_BANK_CHECK
            assign a_addr_ok = (a_req_i[i].addr >= BASE_ADDR) &&
                               (a_req_i[i].addr < LIMIT_ADDR) &&
                               (a_req_i[i].addr[1:0] == '0);
            assign b_addr_ok = (b_req_i[i].addr >= BASE_ADDR) &&
                               (b_req_i[i].addr < LIMIT_ADDR) &&
                               (b_req_i[i].addr[WORD_SHIFT-1:0] == '0);
        end

        // Global address to physical word address
        assign a_relative_addr = a_req_i[i].addr - BASE_ADDR;
        assign b_relative_addr = b_req_i[i].addr - BASE_ADDR;
        assign a_phy_addr = a_relative_addr[A_ADDR_W+1:2];
        assign b_phy_addr = b_relative_addr[B_ADDR_W+1:2];

        // A response may be replaced by a new request only when it is consumed.
        assign a_rsp_o[i].busy = a_valid_q;
        assign b_rsp_o[i].busy = b_valid_q;

        assign a_rsp_o[i].req_ready = rst_ni && (!a_valid_q || a_req_i[i].rsp_ready);
        assign a_accept = a_req_i[i].valid && a_rsp_o[i].req_ready;

        // Port A priority on conflicting writes. b valid is deliberately not
        // part of the condition: b req_ready must not depend on b valid, so
        // a master may raise valid only when ready is high without forming a
        // combinational loop. The cost is a stalled B port while port A
        // writes the very word B points at, which only happens if software
        // touches operands during a run.
        logic same_addr;
        assign same_addr = (a_req_i[i].addr >> WORD_SHIFT) == (b_req_i[i].addr >> WORD_SHIFT);

        assign write_conflict = a_accept && a_addr_ok &&
                                b_addr_ok && same_addr && (a_req_i[i].we || b_req_i[i].we);

        assign b_rsp_o[i].req_ready = rst_ni &&
                                     (!b_valid_q || b_req_i[i].rsp_ready) &&
                                     !write_conflict;
        assign b_accept = b_req_i[i].valid && b_rsp_o[i].req_ready;

        assign bank_busy_o[i] = a_rsp_o[i].busy || b_rsp_o[i].busy;

        // SRAM bank
        sram_bank #(
            .DATA_WIDTH (DATA_WIDTH),
            .NUM_WORDS  (NW)
        ) u_bank (
            .clk_i (clk_i),
            .rst_ni(rst_ni),

            .a_en_i    (a_accept && a_addr_ok),
            .a_we_i    (a_req_i[i].we),
            .a_be_i    (a_req_i[i].be),
            .a_word_i  (1'b1),
            .a_addr_i  (a_phy_addr),
            .a_wdata_i ({{(DATA_WIDTH-32){1'b0}}, a_req_i[i].wdata}),
            .a_rdata_o (a_bank_rdata),

            .b_en_i    (b_accept && b_addr_ok),
            .b_we_i    (b_req_i[i].we),
            .b_word_i  (1'b0),
            .b_addr_i  (b_phy_addr),
            .b_wdata_i (b_req_i[i].wdata),
            .b_rdata_o (b_bank_rdata)
        );

        // Response tracking
        always_ff @(posedge clk_i or negedge rst_ni) begin
            if (!rst_ni) begin
                a_valid_q <= 1'b0;
                b_valid_q <= 1'b0;
                a_error_q <= 1'b0;
                b_error_q <= 1'b0;
                a_read_q  <= 1'b0;
                b_read_q  <= 1'b0;
                a_held_q  <= 1'b0;
                b_held_q  <= 1'b0;
                a_rdata_hold_q <= '0;
                b_rdata_hold_q <= '0;
            end else begin
                if (a_valid_q && !a_req_i[i].rsp_ready) begin
                    // The macro output can change on a later access, so save it
                    // when the response first becomes stalled.
                    if (!a_held_q && a_read_q)
                        a_rdata_hold_q <= a_bank_rdata[31:0];
                    a_held_q <= 1'b1;
                end else begin
                    a_valid_q <= a_accept;
                    a_held_q <= 1'b0;
                    if (a_accept) begin
                        a_error_q <= !a_addr_ok;
                        a_read_q  <= !a_req_i[i].we && a_addr_ok;
                    end
                end

                if (b_valid_q && !b_req_i[i].rsp_ready) begin
                    if (!b_held_q && b_read_q)
                        b_rdata_hold_q <= b_bank_rdata;
                    b_held_q <= 1'b1;
                end else begin
                    b_valid_q <= b_accept;
                    b_held_q <= 1'b0;
                    if (b_accept) begin
                        b_error_q <= !b_addr_ok;
                        b_read_q  <= !b_req_i[i].we && b_addr_ok;
                    end
                end
            end
        end

        assign a_rsp_o[i].rsp_valid = a_valid_q;
        assign b_rsp_o[i].rsp_valid = b_valid_q;

        assign a_rsp_o[i].error = a_valid_q && a_error_q;
        assign b_rsp_o[i].error = b_valid_q && b_error_q;

        // Only the in-bank word index of the relative addresses is used (the
        // range and alignment checks look at the full address), and in word
        // mode port A returns its word in the low lane.
        logic unused;
        assign unused = ^{a_relative_addr, b_relative_addr, a_bank_rdata[DATA_WIDTH-1:32]};

        assign a_rsp_o[i].rdata =
            (a_valid_q && a_read_q) ?
                (a_held_q ? a_rdata_hold_q : a_bank_rdata[31:0]) : '0;

        assign b_rsp_o[i].rdata =
            (b_valid_q && b_read_q) ?
                (b_held_q ? b_rdata_hold_q : b_bank_rdata) : '0;
    end

endmodule

`default_nettype wire
