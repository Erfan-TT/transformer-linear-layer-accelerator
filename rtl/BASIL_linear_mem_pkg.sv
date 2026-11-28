/**************************************************************************************
*   File Name   : BASIL_linear_mem_pkg.sv
*   Description : Definition of SRAM wrapper request and response types 
*   Author      : Erfan Taheri
**************************************************************************************/
/* verilator lint_off DECLFILENAME */
package basil_sram_pkg;
/* verilator lint_on DECLFILENAME */

    parameter int AW         = 18;
    parameter int DATA_WIDTH = 128;
    localparam int NUM_BANKS = 3;

    // Depth of each SRAM bank
    parameter int BANK_WORDS [NUM_BANKS] = '{256, 256, 256};

    localparam int WORD_BYTES = DATA_WIDTH / 8;

    // Global byte address mapping
    function automatic int unsigned bank_base(input int bank);
        int unsigned base;
        base = 0;

        for (int i = 0; i < bank; i++)
            base += BANK_WORDS[i] * WORD_BYTES;

        return base;
    endfunction

    localparam int TOTAL_BYTES = bank_base(NUM_BANKS);

    // Bank indices are zero based. BASE3 is the exclusive end of bank 2.
    localparam int BASE0 = bank_base(0); // activations
    localparam int BASE1 = bank_base(1); // weights and bias
    localparam int BASE2 = bank_base(2); // outputs
    // The constants from here to lint_on are the address map for software and
    // the testbench; the RTL itself does not need them.
    /* verilator lint_off UNUSEDPARAM */
    localparam int BASE3 = TOTAL_BYTES;

    // Operand regions used by the testbench and the driver (global byte
    // addresses). Each is 16 byte aligned, as the 128 bit port B needs.
    //   A    : bank 0, transposed activations, up to MAX_K words of 4 bytes
    //   B    : bank 1, weights, up to MAX_K words of 4 bytes (1008 B)
    //   BIAS : bank 1, right after the largest B, 4 x int32
    //   C    : bank 2, outputs
    localparam int A_BASE    = BASE0;
    localparam int B_BASE    = BASE1;
    localparam int BIAS_BASE = BASE1 + 'h400;
    localparam int C_BASE    = BASE2;
    /* verilator lint_on UNUSEDPARAM */

    // 32 bit port request. be[i] = 1 writes byte i of the word.
    typedef struct packed {
        logic          valid;
        logic          we;
        logic [3:0]    be;
        logic [AW-1:0] addr;
        logic [31:0]   wdata;
        logic          rsp_ready;
    } sram_a_req_t;

    typedef struct packed {
        logic          req_ready;
        logic          rsp_valid;
        logic          busy;
        logic          error;
        logic [31:0]   rdata;
    } sram_a_rsp_t;

    // Full width port request
    typedef struct packed {
        logic                  valid;
        logic                  we;
        logic [AW-1:0]         addr;
        logic                  rsp_ready;
        logic [DATA_WIDTH-1:0] wdata;
    } sram_b_req_t;

    typedef struct packed {
        logic                  req_ready;
        logic                  rsp_valid;
        logic                  busy;
        logic                  error;
        logic [DATA_WIDTH-1:0] rdata;
    } sram_b_rsp_t;

endpackage
