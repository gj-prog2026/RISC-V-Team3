module fpu_unpack 
import fpu_pkg::*;
(
    input logic [DATA_WIDTH-1:0] val,
    // the mantissa has the hidden bit
    // attached as the MSB
    output logic [MANT_WIDTH:0] mant,
    output logic signed [EXP_SIGN_WIDTH-1:0] exp,
    output logic sign,
    output fp_class_t class_bits
);

logic signed [EXP_SIGN_WIDTH-1:0] prenorm_shamt;

always_comb begin
    sign = val[DATA_WIDTH-1];
    exp  = val[DATA_WIDTH-2:DATA_WIDTH - EXP_WIDTH - 1] == '0 ? {{(EXP_SIGN_WIDTH-1){1'b0}}, 1'b1} : 
                                                                  EXP_SIGN_WIDTH'(val[DATA_WIDTH-2:DATA_WIDTH - EXP_WIDTH - 1]);
    // if exp is all 0, number is either subnormal or 0
    // either case the hidden bit is 1'b0 when exp is all 0 and 1 otherwise
    // use raw exponent field here as exp has obtained a value
    mant = {(val[DATA_WIDTH-2:DATA_WIDTH - EXP_WIDTH - 1] != '0), val[MANT_WIDTH-1:0]};

    class_bits.is_zero = (val[DATA_WIDTH-2:DATA_WIDTH - EXP_WIDTH - 1] == '0) & (val[MANT_WIDTH-1:0] == '0);
    class_bits.is_inf  = (val[DATA_WIDTH-2:DATA_WIDTH - EXP_WIDTH - 1] == '1) & (val[MANT_WIDTH-1:0] == '0);
    class_bits.is_nan  = (val[DATA_WIDTH-2:DATA_WIDTH - EXP_WIDTH - 1] == '1) & (val[MANT_WIDTH-1:0] != '0);
    class_bits.is_qnan = class_bits.is_nan & (val[MANT_WIDTH-1] == 1'b1); 
    class_bits.is_snan = class_bits.is_nan & (val[MANT_WIDTH-1] == 1'b0);
    class_bits.is_subnormal = (val[DATA_WIDTH-2:DATA_WIDTH-EXP_WIDTH-1] == '0) & (val[MANT_WIDTH-1:0] != '0);
    class_bits.is_normal = ~(class_bits.is_nan | class_bits.is_inf | class_bits.is_subnormal | class_bits.is_zero);

    prenorm_shamt = '0;
    if(mant[FULL_MANT_WIDTH-1] == 1'b0) begin
        for (int i = FULL_MANT_WIDTH - 1 ; i >= 0; i--) begin
            if(mant[i]) break;
            else begin
                prenorm_shamt = prenorm_shamt + (EXP_SIGN_WIDTH)'(1);     // (___)'(_) achieves size cast
            end
        end
        exp = exp - prenorm_shamt;
        mant = mant << prenorm_shamt;
    end
    

end

endmodule
