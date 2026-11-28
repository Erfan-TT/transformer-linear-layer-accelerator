/**************************************************************************************
*   File Name   : BASIL_linear_accel_pkg.sv
*   Description : Datapath dimensions of the BASIL linear accelerator
*   Author      : Erfan Taheri
**************************************************************************************/
/* verilator lint_off DECLFILENAME */
package basil_linear_accel_pkg;
/* verilator lint_on DECLFILENAME */

    // PE array: one ROW_PE x COL_PE output tile per START
    localparam int ROW_PE  = 4;
    localparam int COL_PE  = 4;

    // one PE: NUM_MUL int8 products per cycle into an ACC_W accumulator
    localparam int IN_W    = 8;
    localparam int NUM_MUL = 4;
    localparam int ACC_W   = 32;

    // largest inner dimension: a multiple of NUM_MUL that fits DIMENSION.K (8 bit)
    /* verilator lint_off UNUSEDPARAM */
    localparam int MAX_K   = 252;    // documents the limit, enforced by the controller's DIMENSION check
    /* verilator lint_on UNUSEDPARAM */

    // requant shift, RQ_SHIFT[4:0]
    localparam int SHIFT_W = 5;

    // Default register interface types of the top module, the same layout as
    // X-HEEP's reg_pkg. The testbench overrides them with its own; lint and
    // synthesis elaborate the top with these.
    typedef struct packed {
        logic [31:0] addr;
        logic        write;
        logic [31:0] wdata;
        logic [3:0]  wstrb;
        logic        valid;
    } reg_req_t;

    typedef struct packed {
        logic [31:0] rdata;
        logic        error;
        logic        ready;
    } reg_rsp_t;

endpackage
