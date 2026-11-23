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
endpackage
