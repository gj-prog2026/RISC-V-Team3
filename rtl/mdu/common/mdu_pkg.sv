package mdu_pkg;

//---- funct 3 for selecting op ------//
typedef enum logic [2:0] {  
//---- multiplier -----//
    MUL     = 3'b000,
    MULH    = 3'b001,
    MULHSU  = 3'b010,
    MULHU   = 3'b011,

//---- divider -----//
    DIV     = 3'b100,
    DIVU    = 3'b101,
    REM     = 3'b110,
    REMU   = 3'b111
}mdu_op;

// these constants are shared by divider and multiplier
// so when testing them as individual units, need to turn the warnings off
/* verilator lint_off UNUSED */
localparam int DATA_WIDTH = 32;

// add 1: provide room for shifting & is sign bit -> needed to determine add/sub divisor
localparam int REM_WIDTH = DATA_WIDTH + 1; 

// quotient bits: same as the data bits given
localparam int QUOT_WIDTH = DATA_WIDTH; 

// one quotient bit per iteration so need
// number of iterations to be same as QUOT_WIDTH to go through all of them
localparam int DIV_ITERS = QUOT_WIDTH;

// used in div_loop_reg and div_out_reg
localparam int TAG_WIDTH = 5;
/* verilator lint_on UNUSED */

//-------------- multiplier unit ------------------//
localparam int EXT_WIDTH = DATA_WIDTH + 1;

endpackage
