// Unit test of sram_wrapper with the activation / weight+bias readers and the
// output writer, for the 3 x 256 x 128 bit map of basil_sram_pkg:
//   bank 0 0x0000-0x0FFF, bank 1 0x1000-0x1FFF, bank 2 0x2000-0x2FFF.
// Not part of accel.core: run it with `make sram-test`.
module tb_sram_wrapper;
    import basil_sram_pkg::*;

    localparam int OFFSET_W = $clog2(BANK_WORDS[0]);

    logic clk = 1'b0;
    logic rst_ni = 1'b0;
    always #5 clk = ~clk;

    sram_a_req_t a_req [NUM_BANKS];
    sram_a_rsp_t a_rsp [NUM_BANKS];
    sram_b_req_t b_req [NUM_BANKS];
    sram_b_rsp_t b_rsp [NUM_BANKS];
    logic [NUM_BANKS-1:0] bank_busy;

    logic read_activation, activation_ready, activation_valid, activation_error;
    logic [OFFSET_W-1:0] activation_offset;
    logic [31:0] activation_array [0:3];
    sram_b_req_t activation_req;

    logic read_bias, read_weight, weight_ready, weight_valid, weight_error;
    logic [OFFSET_W-1:0] bias_offset, weight_offset;
    logic [31:0] weight_array [0:3];
    sram_b_req_t weight_req;

    logic write, write_ready, write_done, write_error;
    logic [OFFSET_W-1:0] output_offset;
    logic [31:0] output_array [0:3];
    sram_b_req_t output_req;

    localparam logic [15:0] A_BASE_ADDR    = 16'(BASE0);
    localparam logic [15:0] B_BASE_ADDR    = 16'(BASE1);
    localparam logic [15:0] BIAS_BASE_ADDR = 16'(BIAS_BASE);
    localparam logic [15:0] C_BASE_ADDR    = 16'(BASE2);

    assign b_req[0] = activation_req;
    assign b_req[1] = weight_req;
    assign b_req[2] = output_req;

    sram_wrapper dut (
        .clk_i(clk), .rst_ni(rst_ni),
        .a_req_i(a_req), .a_rsp_o(a_rsp),
        .b_req_i(b_req), .b_rsp_o(b_rsp),
        .bank_busy_o(bank_busy)
    );

    activation_reader activation_reader_i (
        .read_activation, .activation_offset,
        .base_addr_i(A_BASE_ADDR),
        .b_req_o(activation_req), .b_rsp_i(b_rsp[0]),
        .read_ready(activation_ready), .read_valid(activation_valid),
        .read_error(activation_error), .activation_array
    );

    weight_and_bias_reader weight_reader_i (
        .clk_i(clk), .rst_ni(rst_ni),
        .read_bias, .read_weight,
        .weight_base_i(B_BASE_ADDR), .bias_base_i(BIAS_BASE_ADDR),
        .bias_offset, .weight_offset,
        .b_req_o(weight_req), .b_rsp_i(b_rsp[1]),
        .read_ready(weight_ready), .read_valid(weight_valid),
        .read_error(weight_error), .weight_array
    );

    output_writer output_writer_i (
        .write, .output_array, .output_offset,
        .base_addr_i(C_BASE_ADDR),
        .b_req_o(output_req), .b_rsp_i(b_rsp[2]),
        .write_ready, .write_done, .write_error
    );

    task automatic a_write(input int bank, input logic [AW-1:0] addr,
                           input logic [31:0] data, input logic [3:0] be = 4'hF);
        @(negedge clk);
        a_req[bank].valid = 1'b1;
        a_req[bank].we = 1'b1;
        a_req[bank].be = be;
        a_req[bank].addr = addr;
        a_req[bank].wdata = data;
        @(posedge clk);
        #1;
        if (!a_rsp[bank].rsp_valid || a_rsp[bank].error)
            $fatal(1, "A write failed at bank %0d address %h", bank, addr);
        @(negedge clk);
        a_req[bank].valid = 1'b0;
    endtask

    task automatic a_check(input int bank, input logic [AW-1:0] addr,
                           input logic [31:0] expected);
        @(negedge clk);
        a_req[bank].valid = 1'b1;
        a_req[bank].we = 1'b0;
        a_req[bank].addr = addr;
        @(posedge clk);
        #1;
        if (!a_rsp[bank].rsp_valid || a_rsp[bank].error ||
            a_rsp[bank].rdata !== expected)
            $fatal(1, "A read at bank %0d address %h: got %h, expected %h",
                   bank, addr, a_rsp[bank].rdata, expected);
        @(negedge clk);
        a_req[bank].valid = 1'b0;
    endtask

    initial begin
        for (int i = 0; i < NUM_BANKS; i++) begin
            a_req[i] = '0;
            a_req[i].rsp_ready = 1'b1;
        end
        read_activation = 1'b0;
        activation_offset = '0;
        read_bias = 1'b0;
        read_weight = 1'b0;
        bias_offset = '0;
        weight_offset = '0;
        write = 1'b0;
        output_offset = '0;
        for (int i = 0; i < 4; i++) output_array[i] = '0;

        repeat (2) @(negedge clk);
        rst_ni = 1'b1;

        // The writer packs output_array[0] into the lowest 32-bit lane.
        // Word 200 of bank 2 is 0x2000 + 200*16 = 0x2c80.
        @(negedge clk);
        output_offset = 8'd200;
        output_array[0] = 32'h11111111;
        output_array[1] = 32'h22222222;
        output_array[2] = 32'h33333333;
        output_array[3] = 32'h44444444;
        write = 1'b1;
        #1;
        if (!write_ready || output_req.addr != 18'h02c80 ||
            output_req.wdata !== 128'h44444444_33333333_22222222_11111111)
            $fatal(1, "output writer address or packed data is wrong");
        @(posedge clk);
        #1;
        if (!write_done || write_error) $fatal(1, "output write failed");
        @(negedge clk);
        write = 1'b0;

        a_check(2, 18'h02c80, 32'h11111111);
        a_check(2, 18'h02c84, 32'h22222222);
        a_check(2, 18'h02c88, 32'h33333333);
        a_check(2, 18'h02c8c, 32'h44444444);

        // Byte enables on port A: only byte 1 of the word changes.
        a_write(2, 18'h02c84, 32'hAABBCCDD, 4'b0010);
        a_check(2, 18'h02c84, 32'h2222CC22);

        // A-port writes of transposed activations (word p, byte i = A[i][p])
        // come out of the reader as rows: row i lane l = byte i of word l.
        a_write(0, 18'h00fa0, 32'h03020100);
        a_write(0, 18'h00fa4, 32'h07060504);
        a_write(0, 18'h00fa8, 32'h0b0a0908);
        a_write(0, 18'h00fac, 32'h0f0e0d0c);
        @(negedge clk);
        activation_offset = 8'd250;
        read_activation = 1'b1;
        #1;
        if (!activation_ready) $fatal(1, "activation request was not ready");
        @(posedge clk);
        #1;
        if (!activation_valid || activation_error ||
            activation_array[0] !== 32'h0c080400 ||
            activation_array[1] !== 32'h0d090501 ||
            activation_array[2] !== 32'h0e0a0602 ||
            activation_array[3] !== 32'h0f0b0703)
            $fatal(1, "activation transpose failed: %h %h %h %h", activation_array[0],
                   activation_array[1], activation_array[2], activation_array[3]);
        @(negedge clk);
        read_activation = 1'b0;
        // the response retires at the next edge, then the rows must be zero
        @(posedge clk);
        #1;
        if (activation_valid || activation_array[0] !== '0 || activation_array[3] !== '0)
            $fatal(1, "activation output not zero without a response");

        // A wins a same-word write/read conflict. B must wait and retry.
        a_write(0, 18'h00000, 32'h01010101);
        a_write(0, 18'h00004, 32'h02020202);
        a_write(0, 18'h00008, 32'h03030303);
        a_write(0, 18'h0000c, 32'h04040404);
        @(negedge clk);
        a_req[0].valid = 1'b1;
        a_req[0].we = 1'b1;
        a_req[0].be = 4'hF;
        a_req[0].addr = 18'h00000;
        a_req[0].wdata = 32'hfeedbeef;
        activation_offset = '0;
        read_activation = 1'b1;
        #1;
        if (activation_ready) $fatal(1, "B was not stalled by A write conflict");
        @(posedge clk);
        #1;
        if (!a_rsp[0].rsp_valid || a_rsp[0].error || activation_valid)
            $fatal(1, "conflicting access response was wrong");
        @(negedge clk);
        a_req[0].valid = 1'b0;
        #1;
        if (!activation_ready) $fatal(1, "B did not become ready after conflict");
        @(posedge clk);
        #1;
        if (!activation_valid || activation_error ||
            activation_array[0] !== 32'h040302ef ||
            activation_array[1] !== 32'h040302be)
            $fatal(1, "B retry did not read the updated word");
        @(negedge clk);
        read_activation = 1'b0;

        // The last wide word in bank 1 must be addressable. Weights
        // (word p, byte j = B[p][j]) come out as columns: col j lane l =
        // byte j of word l.
        a_write(1, 18'h01ff0, 32'h12345678);
        a_write(1, 18'h01ff4, 32'h23456789);
        a_write(1, 18'h01ff8, 32'h3456789a);
        a_write(1, 18'h01ffc, 32'h456789ab);
        @(negedge clk);
        weight_offset = 8'd255;
        read_weight = 1'b1;
        @(posedge clk);
        #1;
        if (!weight_valid || weight_error ||
            weight_array[0] !== 32'hab9a8978 ||
            weight_array[1] !== 32'h89786756 ||
            weight_array[2] !== 32'h67564534 ||
            weight_array[3] !== 32'h45342312)
            $fatal(1, "weight transpose failed: %h %h %h %h", weight_array[0],
                   weight_array[1], weight_array[2], weight_array[3]);
        @(negedge clk);
        read_weight = 1'b0;

        // The bias word is passed through: lane j = bias[j].
        a_write(1, 18'(BIAS_BASE) + 18'h0, 32'h80000000);
        a_write(1, 18'(BIAS_BASE) + 18'h4, 32'h7fffffff);
        a_write(1, 18'(BIAS_BASE) + 18'h8, 32'hfffffffd);
        a_write(1, 18'(BIAS_BASE) + 18'hc, 32'h00000003);
        @(negedge clk);
        bias_offset = '0;
        read_bias = 1'b1;
        read_weight = 1'b1;          // bias has priority
        @(posedge clk);
        #1;
        if (!weight_valid || weight_error ||
            weight_array[0] !== 32'h80000000 ||
            weight_array[1] !== 32'h7fffffff ||
            weight_array[2] !== 32'hfffffffd ||
            weight_array[3] !== 32'h00000003)
            $fatal(1, "bias read failed");
        @(negedge clk);
        read_bias = 1'b0;
        read_weight = 1'b0;

        // A stalled read response retains its data and blocks a new A request.
        @(negedge clk);
        a_req[2].valid = 1'b1;
        a_req[2].we = 1'b0;
        a_req[2].addr = 18'h02c88;
        a_req[2].rsp_ready = 1'b0;
        @(posedge clk);
        #1;
        if (!a_rsp[2].rsp_valid || a_rsp[2].rdata !== 32'h33333333)
            $fatal(1, "initial stalled response is wrong");
        @(negedge clk);
        a_req[2].valid = 1'b0;
        @(posedge clk);
        #1;
        if (!a_rsp[2].rsp_valid || a_rsp[2].req_ready ||
            a_rsp[2].rdata !== 32'h33333333)
            $fatal(1, "stalled response was not held");
        @(negedge clk);
        a_req[2].rsp_ready = 1'b1;
        @(posedge clk);
        #1;
        if (a_rsp[2].rsp_valid) $fatal(1, "stalled response did not retire");

        // A misaligned request gets a response with error set.
        @(negedge clk);
        a_req[2].valid = 1'b1;
        a_req[2].addr = 18'h02c81;
        @(posedge clk);
        #1;
        if (!a_rsp[2].rsp_valid || !a_rsp[2].error)
            $fatal(1, "misaligned request did not report an error");

        // Bank 2 does not answer for an address of bank 1.
        @(negedge clk);
        a_req[2].addr = 18'h01000;
        @(posedge clk);
        #1;
        if (!a_rsp[2].rsp_valid || !a_rsp[2].error)
            $fatal(1, "out-of-bank request did not report an error");
        @(negedge clk);
        a_req[2].valid = 1'b0;

        $display("tb_sram_wrapper PASS");
        $display("TEST PASSED");
        $finish;
    end
endmodule
