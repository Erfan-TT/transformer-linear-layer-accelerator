/********************************************************************************
*   File Name   : tb_hyb_adder.sv
*   Description : Self-checking unit test of hyb_adder (NBITS = 32) against the
*                 behavioural A + B + C_i, for both RCA_SET configurations.
*                 Corner cases first, then random vectors.
*                 Not part of accel.core: run it with `make adder-test`.
*   Author      : Erfan Taheri
********************************************************************************/
module tb_hyb_adder;

    localparam int NBITS    = 32;
    localparam int N_RANDOM = 200000;

    logic [NBITS-1:0] a, b;
    logic             cin;
    logic [NBITS-1:0] s_two, s_one;
    logic             co_two, co_one;

    int errors = 0;
    int checks = 0;

    hyb_adder #(.NBITS(NBITS), .RCA_SET(0)) u_two_rca (
        .A_i(a), .B_i(b), .C_i(cin), .S_o(s_two), .C_o(co_two)
    );

    hyb_adder #(.NBITS(NBITS), .RCA_SET(1)) u_one_rca (
        .A_i(a), .B_i(b), .C_i(cin), .S_o(s_one), .C_o(co_one)
    );

    task automatic check(input logic [NBITS-1:0] ta, input logic [NBITS-1:0] tb, input logic tc);
        logic [NBITS:0] ref_sum;

        a   = ta;
        b   = tb;
        cin = tc;
        #1;

        ref_sum = {1'b0, ta} + {1'b0, tb} + {{NBITS{1'b0}}, tc};
        checks++;

        if ({co_two, s_two} !== ref_sum) begin
            errors++;
            if (errors <= 10)
                $display("FAIL RCA_SET=0: %h + %h + %b = %h, got %b_%h", ta, tb, tc, ref_sum, co_two, s_two);
        end

        if ({co_one, s_one} !== ref_sum) begin
            errors++;
            if (errors <= 10)
                $display("FAIL RCA_SET=1: %h + %h + %b = %h, got %b_%h", ta, tb, tc, ref_sum, co_one, s_one);
        end
    endtask

    initial begin
        logic [NBITS-1:0] corners [8];

        corners = '{32'h0000_0000, 32'hFFFF_FFFF, 32'h0000_0001, 32'h8000_0000,
                    32'h7FFF_FFFF, 32'h5555_5555, 32'hAAAA_AAAA, 32'h0F0F_0F0F};

        // every pair of corners, both carry-in values
        foreach (corners[i])
            foreach (corners[j])
                for (int c = 0; c < 2; c++)
                    check(corners[i], corners[j], c[0]);

        // one-hot propagate chains: A = all ones below bit n, B = 1, so a
        // carry has to travel exactly n positions (crosses every group border)
        for (int n = 0; n <= NBITS; n++) begin
            logic [NBITS-1:0] mask;
            mask = (n == NBITS) ? '1 : ((NBITS'(1) << n) - 1);
            check(mask, 32'h1, 1'b0);
            check(mask, 32'h0, 1'b1);
            check(~mask, mask, 1'b1);
        end

        for (int t = 0; t < N_RANDOM; t++)
            check($urandom(), $urandom(), 1'($urandom()));

        if (errors == 0) begin
            $display("hyb_adder: %0d vectors x 2 configurations", checks);
            $display("TEST PASSED");
        end else begin
            $display("hyb_adder: %0d errors in %0d vectors", errors, checks);
            $fatal(1, "TEST FAILED");
        end
        $finish;
    end

endmodule
