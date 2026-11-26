// used in fma/decode.sv, fma/unpack.sv, fma/special_case_logic.sv
package fpu_pkg;
  // operation unchanged if op_mod == 0
    typedef enum logic [1:0] {
        // if op_mod == 1, FMSUB
        FMADD = 2'b00,
        // if op_mod == 1, FNMADD
        FNMSUB = 2'b01, 
        // if op_mod == 1, SUB
        ADD = 2'b10,
        MUL = 2'b11
    } fma_op;

    typedef struct packed {
        logic is_zero;
        logic is_inf;
        logic is_nan;
        logic is_qnan;
        logic is_snan;
    } fp_class_t;

    localparam logic [31:0] CANON_NAN = 32'h7fc0_0000;

    // rounding modes
    typedef enum logic [2:0] {
        // round to nearest (ties to even)
        RNE = 3'b000,  
        // round towards zero
        RTZ = 3'b001,  
        // round down (towards -inf)
        RDN = 3'b010,  
        // round up (towards +inf)
        RUP = 3'b011,  
        // round to nearest (ties to max magnitude)
        RMM = 3'b100,  
        // dynamic: use frm (resolved by the core)
        DYN = 3'b111   
    } rnd_mode_e;

    localparam int DATA_WIDTH      = 32;
    localparam int EXP_WIDTH       = 8;
    localparam int MANT_WIDTH      = 23;

    // include the hidden bit
    localparam int FULL_MANT_WIDTH = MANT_WIDTH + 1;
    localparam int EXP_SIGN_WIDTH  = 10;
    localparam int PROD_WIDTH      = 2*FULL_MANT_WIDTH;

    // alignment window (bit 0 = sticky slot)
    localparam int WINDOW_WIDTH    = 3*FULL_MANT_WIDTH + 3;

    // add_sub output magnitude (bit 75 = carry)
    localparam int SUM_WIDTH       = WINDOW_WIDTH + 1;  

    // max shift is to shift 75 bits, so list of possible shifts:
    // shift 0 bits, 1 bit ... 75 bits i.e. 76 combinations (WINDOW_WIDTH + 1)

    localparam int SHAMT_WIDTH     = $clog2(WINDOW_WIDTH + 1);

    // number of 0 can be SUM_WIDTH max (after being output by add_sub.sv)
    // so number of 'possible' lead zero counts that can be found is 0, 1, ..., 76 -> SUM_WIDTH + 1 
    localparam int LZC_WIDTH     = $clog2(SUM_WIDTH + 1);

    // used in rounder.sv: exp field of largest finite normal value
    // go from 32'b1 to 32'h0000_0100 = 256 (automatically assigned 32-bit if not declared)
    // 8 bits so -1 to get 255 but this indicates NaN or infinite
    // hence, - 1 again
    localparam int EXP_MAX       = (1 << EXP_WIDTH) - 2;
endpackage
