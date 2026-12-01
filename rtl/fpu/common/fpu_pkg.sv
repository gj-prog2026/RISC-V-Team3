// used in fma/decode.sv, fma/unpack.sv, fma/special_case_logic.sv
package fpu_pkg;
  // operation unchanged if op_mod == 0
    typedef enum logic [3:0] {
        FMADD    = 4'b0000,     // if op_mod == 1, FMSUB
        FNMSUB   = 4'b0001,     // if op_mod == 1, FNMADD
        ADD      = 4'b0010,     // if op_mod == 1, SUB
        MUL      = 4'b0011,

        DIV      = 4'b0100,
        SQRT     = 4'b0101,
        
        SGNJ     = 4'b0110,
        MINMAX   = 4'b0111,
        CMP      = 4'b1000,
        CLASSIFY = 4'b1001,
        F2I      = 4'b1010,     // op_mod: 0 fcvt.w.s, 1 fcvt.wu.s
        I2F      = 4'b1011
    } fpu_op;

// ---------------------------- class bits -----------------------------------------//
    typedef struct packed {
        logic is_zero;
        logic is_inf;
        logic is_nan;
        logic is_qnan;
        logic is_snan;
        logic is_subnormal;
        logic is_normal;
    } fp_class_t;

    
// ------------------------------ rounding modes ----------------------------------//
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

    localparam logic [31:0] CANON_NAN = 32'h7fc0_0000;

    localparam int DATA_WIDTH      = 32;
    localparam int MANT_WIDTH      = 23;
    localparam int FULL_MANT_WIDTH = MANT_WIDTH + 1;   // include the hidden bit


    // used in rounder.sv: exp field of largest finite normal value
    // go from 32'b1 to 32'h0000_0100 = 256 (automatically assigned 32-bit if not declared)
    // 8 bits so -1 to get 255 but this indicates NaN or infinite
    // hence, - 1 again
    localparam int EXP_WIDTH       = 8;
    localparam int EXP_MAX         = (1 << EXP_WIDTH) - 2;
    localparam int EXP_BIAS        = (1 << (EXP_WIDTH - 1)) - 1;
    localparam int EXP_SIGN_WIDTH  = 10;
    localparam int PROD_WIDTH      = 2*FULL_MANT_WIDTH;

    
    localparam int WINDOW_WIDTH    = 3*FULL_MANT_WIDTH + 3;     // alignment window (bit 0 = sticky slot)
    localparam int SUM_WIDTH       = WINDOW_WIDTH + 1;          // add_sub output magnitude (bit 75 = carry)

    // max shift is to shift 75 bits, so list of possible shifts:
    // shift 0 bits, 1 bit ... 75 bits i.e. 76 combinations (WINDOW_WIDTH + 1)
    localparam int SHAMT_WIDTH     = $clog2(WINDOW_WIDTH + 1);

    // number of 0 can be SUM_WIDTH max (after being output by add_sub.sv)
    // so number of 'possible' lead zero counts that can be found is 0, 1, ..., 76 -> SUM_WIDTH + 1 
    localparam int LZC_WIDTH     = $clog2(SUM_WIDTH + 1);

//----------------------------------------------- div/sqrt datapath param ------------------------------------------------------------//
    // width of partial remainder and divisor: sign + 3 int bits + 25 fraction bits     
    // 3 int bits: 2 if just div but we're doing sqrt too so 3
    // 25 frac bits: last sqrt trial bit has weight 2^-25 (if just div alone needs 24)
    localparam int DIVSQRT_WIDTH = FULL_MANT_WIDTH + 5;     // need 3 not 1 int bit as sqrt can get remainder almost 8 -> 3 bits

    // quotient bits: 24 bits full mant + g + r
    localparam int QUOT_WIDTH = FULL_MANT_WIDTH + 2;    // for 32 bits -> 26

    // one quotient bit per iteration so need
    // number of iterations to be same as QUOT_WIDTH to go through all of them
    localparam int DIVSQRT_ITERS = QUOT_WIDTH;


//-------------------------------------- noncomp param ---------------------------------//
    // NC_ stands for noncomp
    typedef enum logic [1:0] { 
        NC_SGNJ   = 2'b00,
        NC_MINMAX = 2'b01,
        NC_CMP    = 2'b10,
        NC_CLASS  = 2'b11
    } noncomp_sel_e;


//----------------------------------- conv param ---------------------------------------------//
    localparam int CONV_LZC_WIDTH = $clog2(DATA_WIDTH + 1);

    // bias + position of the leading 1
    localparam logic [EXP_WIDTH-1:0] CONV_EXP_OFFSET = EXP_WIDTH'(EXP_BIAS + DATA_WIDTH - 1);  

    // used in conv_f2i_shamt
    localparam int CONV_SHAMT_MAX   = DATA_WIDTH + 1;
    localparam int CONV_SHAMT_WIDTH = $clog2(CONV_SHAMT_MAX + 1);
    
endpackage
