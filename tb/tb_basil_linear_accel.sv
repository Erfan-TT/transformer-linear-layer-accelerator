/**************************************************************************************
*   File Name   : tb_basil_linear_accel.sv
*   Description : testbench using the python golden model CSR/OBI interfacing with DUT
*   Author      : Erfan Taheri
**************************************************************************************/

/**************************************************************************************
* Running this testbench
*
* Run commands from the project root, where Makefile and accel.core are located.
*
*
* Before running:
*   - Set A_BASE, B_BASE, BIAS_BASE and C_BASE using the SRAM address package.
*   - Configure accel.core with the required RTL files and simulation top: tb_basil_linear_accel
*
* Commands:
*   make vectors    Generate vectors.hex and copy it into vectors/.
*   make questa     Generate vectors, then run the testbench using QuestaSim.
*   make sim        Generate vectors, then run the testbench using Verilator.
*
* For each test case, the testbench:
*   1. Resets the DUT
*   2. Loads transposed A, normal B and bias through OBI
*   3. Initializes C with values different from the expected results
*   4. Programs the CSRs and pulses START
*   5. Reads CSR STATUS until DONE is asserted, with a timeout
*   6. Reads C through OBI and compares it against the Python golden results
**************************************************************************************/

`timescale 1ns/1ps
`default_nettype none

module tb_basil_linear_accel #(
    // Clock period in picoseconds. The gate-level power run overrides it
    // (vsim -g/tb_basil_linear_accel/ClkPeriodPs=...) with the period the
    // netlist was synthesised for, read from its SDC.
    parameter int ClkPeriodPs = 10000
);

    import basil_linear_accel_reg_pkg::*;

    // Operand regions, from the SRAM address package
    localparam logic [15:0] A_BASE    = 16'(basil_sram_pkg::A_BASE);
    localparam logic [15:0] B_BASE    = 16'(basil_sram_pkg::B_BASE);
    localparam logic [15:0] BIAS_BASE = 16'(basil_sram_pkg::BIAS_BASE);
    localparam logic [15:0] C_BASE    = 16'(basil_sram_pkg::C_BASE);

    localparam int MAX_K        = 252;
    localparam int BUS_TIMEOUT  = 1000;
    localparam int DONE_TIMEOUT = 1000;

    // CSR bus: the top module's default types (X-HEEP reg_pkg layout). The
    // testbench uses exactly the types the DUT is synthesised with, so the
    // same code drives the RTL and the gate-level netlist, whose ports are
    // these structs flattened to bit vectors.
    typedef basil_linear_accel_pkg::reg_req_t reg_req_t;
    typedef basil_linear_accel_pkg::reg_rsp_t reg_rsp_t;

    reg_req_t reg_req;
    reg_rsp_t reg_rsp;

    linear_obi_pkg::obi_req_t  obi_req;
    linear_obi_pkg::obi_resp_t obi_rsp;

    logic clk   = 0;
    logic rst_n = 0;

    // Half period in ns (the timescale unit), from ClkPeriodPs
    localparam realtime HalfPeriod = ClkPeriodPs / 2000.0;
    always #(HalfPeriod) clk = ~clk;

    // A gate-level netlist has no parameters left: under GATE_LEVEL
    // (gate_sim.do compiles with +define+GATE_LEVEL) the DUT is instantiated
    // without overrides. The RTL overrides are the defaults the netlist was
    // built with, so both instantiations describe the same hardware.
`ifdef GATE_LEVEL
    basil_linear_accel i_dut (
`else
    basil_linear_accel #(
        .reg_req_t (reg_req_t),
        .reg_rsp_t (reg_rsp_t),
        .AW        (BlockAw),
        .MEM_DELAY (1)
    ) i_dut (
`endif
        .clk_i     (clk),
        .rst_ni    (rst_n),
        .reg_req_i (reg_req),
        .reg_rsp_o (reg_rsp),
        .obi_req_i (obi_req),
        .obi_rsp_o (obi_rsp),
        .devmode_i (1'b1)
    );

    // matrices before SRAM packing
    byte signed a [4][MAX_K];
    byte signed b [MAX_K][4];

    logic [31:0] bias     [4];
    logic [31:0] expected [16];

    int k;
    int mode;
    int shift;

    // Cycle counter for the performance numbers (docs/DESIGN_REPORT.md 3.4). Updated
    // with a nonblocking assignment, so a task that reads it right after
    // @(posedge clk) sees the number of edges before that one, in every
    // simulator. Nothing in the DUT is probed: it works on the netlist too.
    longint unsigned cycle = 0;
    always @(posedge clk) cycle <= cycle + 1;

    // start_and_wait_done(): edge on which the START write is sampled by the
    // CSR block, and edge on which STATUS first reads back DONE = 1
    longint unsigned t_start, t_done;

    // RTL only: cycles the controller spends out of IDLE (BIAS .. WRESP), the
    // accelerator's own latency without the CSR handshakes and the polling.
    // The netlist has no hierarchy to probe, so this is off under GATE_LEVEL.
    longint unsigned busy_cycles = 0;
`ifndef GATE_LEVEL
    always @(posedge clk) if (i_dut.busy) busy_cycles <= busy_cycles + 1;
`endif

    // Read one 32 bit hexadecimal entry from the vector file
    function automatic logic [31:0] read_hex(input int fd);
        logic [31:0] value;

        if ($fscanf(fd, "%h", value) != 1)
            $fatal(1, "Missing or invalid vector data");

        return value;
    endfunction

    task automatic reset_dut();
        @(negedge clk);
        rst_n   = 0;
        reg_req = '0;
        obi_req = '0;

        repeat (4) @(negedge clk);
        rst_n = 1;

        repeat (2) @(negedge clk);
    endtask

    task automatic csr_write(
        input logic [BlockAw-1:0] addr,
        input logic [31:0] data
    );
        @(negedge clk);
        reg_req       = '0;
        reg_req.valid = 1;
        reg_req.write = 1;
        reg_req.wstrb = 4'hf;
        reg_req.addr  = addr;
        reg_req.wdata = data;

        @(posedge clk);
        if (reg_rsp.error !== 1'b0)
            $fatal(1, "CSR write failed at address %h", addr);

        @(negedge clk);
        reg_req = '0;
    endtask

    task automatic csr_read(
        input  logic [BlockAw-1:0] addr,
        output logic [31:0] data
    );
        @(negedge clk);
        reg_req       = '0;
        reg_req.valid = 1;
        reg_req.addr  = addr;

        @(posedge clk);
        if (reg_rsp.error !== 1'b0)
            $fatal(1, "CSR read failed at address %h", addr);

        data = reg_rsp.rdata;

        @(negedge clk);
        reg_req = '0;
    endtask

    // Hold request until grant then wait for response
    task automatic obi_access(
        input  bit wr,
        input  logic [31:0] addr,
        input  logic [31:0] wdata,
        output logic [31:0] rdata
    );
        bit accepted;

        accepted = 0;

        @(negedge clk);
        obi_req       = '0;
        obi_req.req   = 1;
        obi_req.we    = wr;
        obi_req.be    = 4'hf;
        obi_req.addr  = addr;
        obi_req.wdata = wdata;

        for (int t = 0; t < BUS_TIMEOUT; t++) begin
            @(posedge clk);

            if (!accepted && obi_rsp.gnt === 1'b1)
                accepted = 1;

            // handle a response on the grant edge
            if (accepted && obi_rsp.rvalid === 1'b1) begin
                rdata = obi_rsp.rdata;

                @(negedge clk);
                obi_req = '0;
                return;
            end

            @(negedge clk);
            if (accepted)
                obi_req.req = 0;
        end

        $fatal(1, "OBI timeout: address=%h write=%0b", addr, wr);
    endtask

    task automatic obi_write32(
        input logic [31:0] addr,
        input logic [31:0] data
    );
        logic [31:0] unused;
        obi_access(1, addr, data, unused);
    endtask

    task automatic obi_read32(
        input  logic [31:0] addr,
        output logic [31:0] data
    );
        obi_access(0, addr, '0, data);
    endtask

    task automatic load_inputs();
        logic [31:0] word_data;

        for (int p = 0; p < k; p++) begin
            // Transposed A A[i][p] is at byte offset 4*p+i
            for (int i = 0; i < 4; i++)
                word_data[8*i +: 8] = a[i][p];

            obi_write32(A_BASE + 4*p, word_data);

            // Normal B B[p][j] is at byte offset 4*p+j
            for (int j = 0; j < 4; j++)
                word_data[8*j +: 8] = b[p][j];

            obi_write32(B_BASE + 4*p, word_data);
        end

        for (int j = 0; j < 4; j++)
            obi_write32(BIAS_BASE + 4*j, bias[j]);

        // Initialize C differently from the expected result
        // This makes missing output writes detectable, and avoids false positives
        if (mode & 1) begin
            for (int i = 0; i < 4; i++) begin
                for (int j = 0; j < 4; j++)
                    word_data[8*j +: 8] = ~expected[4*i+j][7:0];

                obi_write32(C_BASE + 4*i, word_data);
            end
        end else begin
            for (int n = 0; n < 16; n++)
                obi_write32(C_BASE + 4*n, ~expected[n]);
        end
    endtask

    task automatic configure_dut();
        logic [31:0] dimensions;

        dimensions        = '0;
        dimensions[7:0]   = 8'd4;    // R
        dimensions[15:8]  = 8'd4;    // C
        dimensions[23:16] = k[7:0];  // K

        // CONFIG: bit 0 requant, bit 1 bias, bit 2 transpose. Transpose stays disabled
        csr_write(BASIL_LINEAR_ACCEL_CFG_OFFSET, mode);
        csr_write(BASIL_LINEAR_ACCEL_DIMENSION_OFFSET, dimensions);

        // Address occupies bits [15:0]
        // unused SRAM ID bits [17:16] are written zero
        csr_write(BASIL_LINEAR_ACCEL_SRC_A_OFFSET_OFFSET, {16'b0, A_BASE});
        csr_write(BASIL_LINEAR_ACCEL_SRC_B_OFFSET_OFFSET, {16'b0, B_BASE});

        csr_write(BASIL_LINEAR_ACCEL_SRC_BIAS_OFFSET_OFFSET,{16'b0, BIAS_BASE});

        csr_write(BASIL_LINEAR_ACCEL_DST_C_OFFSET_OFFSET,{16'b0, C_BASE});

        csr_write(BASIL_LINEAR_ACCEL_RQ_SHIFT_OFFSET, shift);
    endtask

    task automatic start_and_wait_done();
        logic [31:0] status;

        // CTRL.start is stored by prim_subreg
        // Write 1 then 0 on next edges to make q a 1 cycle pulse
        for (int command = 0; command < 2; command++) begin
            @(negedge clk);
            reg_req       = '0;
            reg_req.valid = 1;
            reg_req.write = 1;
            reg_req.wstrb = 4'hf;
            reg_req.addr  = BASIL_LINEAR_ACCEL_CTRL_OFFSET;
            reg_req.wdata = (command == 0) ? 32'h1 : 32'h0;

            @(posedge clk);
            if (reg_rsp.ready !== 1'b1 || reg_rsp.error !== 1'b0)
                $fatal(1, "CSR START write failed");
            if (command == 0)
                t_start = cycle;
        end

        // Read STATUS every cycle, Holding valid high performs a new
        @(negedge clk);
        reg_req       = '0;
        reg_req.valid = 1;
        reg_req.addr  = BASIL_LINEAR_ACCEL_STATUS_OFFSET;

        for (int t = 0; t < DONE_TIMEOUT; t++) begin
            @(posedge clk);

            if (reg_rsp.ready !== 1'b1 || reg_rsp.error !== 1'b0)
                $fatal(1, "CSR STATUS read failed");

            status = reg_rsp.rdata;

            // STATUS: busy=0, done=1, ready=2, error=3
            if ($isunknown(status[3:0]))
                $fatal(1, "Unknown CSR status");

            if (status[3])
                $fatal(1, "Accelerator asserted STATUS.error");

            if (status[1]) begin
                t_done = cycle;
                @(negedge clk);
                reg_req = '0;
                return;
            end
        end

        $fatal(1, "DONE timeout: K=%0d mode=%0d", k, mode);
    endtask

    task automatic check_output(input int case_id);
        logic [31:0] word_data;
        logic [31:0] actual;

        for (int i = 0; i < 4; i++) begin
            // Four int8 outputs fit in one OBI word
            if (mode & 1)
                obi_read32(C_BASE + 4*i, word_data);

            for (int j = 0; j < 4; j++) begin
                if (mode & 1) begin
                    // Sign extend the selected int8 output
                    actual = {{24{word_data[8*j+7]}}, word_data[8*j +: 8]};
                end else begin
                    obi_read32(C_BASE + 4*(4*i+j), actual);
                end

                if (actual !== expected[4*i+j]) begin
                    $fatal(1,   "Case %0d C[%0d][%0d]: expected %0d (%h), got %0d (%h)",
                                case_id, i, j, $signed(expected[4*i+j]), expected[4*i+j], $signed(actual), actual);
                end
            end
        end
    endtask

    initial begin : run_tests
        int fd;
        int count;
        logic [31:0] status;
        string vector_path;
        longint unsigned c0, c1, c2, c3, c4, b0;
        static longint unsigned sum_compute = 0, sum_case = 0;

        reg_req = '0;
        obi_req = '0;

        if ($isunknown({A_BASE, B_BASE, BIAS_BASE, C_BASE}))
            $fatal(1, "Set the four SRAM base constants");

        // 16 byte aligned: the datapath reads and writes 128 bit words
        if ((A_BASE | B_BASE | BIAS_BASE | C_BASE) & 16'hF)
            $fatal(1, "SRAM region bases must be 16 byte aligned");

        if (!$value$plusargs("VECTORS=%s", vector_path))
            vector_path = "vectors.hex";

        fd = $fopen(vector_path, "r");
        if (!fd)
            $fatal(1, "Cannot open %s", vector_path);

        count = int'(read_hex(fd));
        if (count <= 0)
            $fatal(1, "Empty vector suite");

        for (int case_id = 0; case_id < count; case_id++) begin
            k     = int'(read_hex(fd));
            mode  = int'(read_hex(fd));
            shift = int'(read_hex(fd));

            if (k < 4 || k > MAX_K || k % 4 != 0)
                $fatal(1, "K must be a multiple of 4 in [4,252]");

            if (mode < 0 || mode > 3 || shift < 0 || shift > 255 || ((mode & 1) && shift > 31))
                $fatal(1, "Invalid mode or shift");

            // File stores logical A and B in row major order
            for (int i = 0; i < 4; i++)
                for (int p = 0; p < k; p++)
                    a[i][p] = byte'(read_hex(fd));

            for (int p = 0; p < k; p++)
                for (int j = 0; j < 4; j++)
                    b[p][j] = byte'(read_hex(fd));

            for (int j = 0; j < 4; j++)
                bias[j] = read_hex(fd);

            for (int n = 0; n < 16; n++)
                expected[n] = read_hex(fd);

            reset_dut();

            csr_read(BASIL_LINEAR_ACCEL_STATUS_OFFSET, status);
            if (status[1] !== 1'b0)
                $fatal(1, "DONE is not clear after reset");

            c0 = cycle;
            load_inputs();
            c1 = cycle;
            configure_dut();
            c2 = cycle;
            b0 = busy_cycles;
            start_and_wait_done();
            c3 = cycle;
            check_output(case_id);
            c4 = cycle;

            $display("PASS case %0d: K=%0d bias=%0d requant=%0d shift=%0d", case_id, k, (mode >> 1) & 1, mode & 1, shift);
            // start->done: edge sampling START to edge reading DONE = 1.
            // The other three are what this testbench spends moving data and
            // programming CSRs around it (one OBI / CSR access at a time).
            $display("  cycles: start->done %0d (busy %0d) | OBI load %0d (%0d words) | CSR setup %0d | OBI readback %0d",
                     t_done - t_start, busy_cycles - b0, c1 - c0, 2*k + 4 + ((mode & 1) ? 4 : 16), c2 - c1, c4 - c3);
            sum_compute += t_done - t_start;
            sum_case    += c4 - c0;
        end

        $fclose(fd);
        $display("cycles: %0d start->done in total, %0d for the %0d cases including data movement, %0d simulated",
                 sum_compute, sum_case, count, cycle);
        $display("PASS: all %0d cases", count);
        $display("TEST PASSED");
        $finish;
    end

    // Counted in cycles, so it scales with ClkPeriodPs
    initial begin
        repeat (1_000_000) @(posedge clk);
        $fatal(1, "simulation timeout");
    end

endmodule

`default_nettype wire