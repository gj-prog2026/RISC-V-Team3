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
    exp  = val[DATA_WIDTH-2:DATA_WIDTH - EXP_WIDTH - 1] == 8'b0 ? {{(EXP_SIGN_WIDTH-1){1'b0}}, 1'b1} : 
                                                                  {2'b0, val[DATA_WIDTH-2:DATA_WIDTH - EXP_WIDTH - 1]};
    // if exp is all 0, number is either subnormal or 0
    // either case the hidden bit is 1'b0 when exp is all 0 and 1 otherwise
    // use raw field val[30:23] here as exp has obtained a value
    mant = {(val[DATA_WIDTH-2:DATA_WIDTH - EXP_WIDTH - 1] != 8'b0), val[22:0]};

    class_bits.is_zero = (val[DATA_WIDTH-2:DATA_WIDTH - EXP_WIDTH - 1] == 8'b0) & (val[MANT_WIDTH-1:0] == 23'b0);
    class_bits.is_inf  = (val[DATA_WIDTH-2:DATA_WIDTH - EXP_WIDTH - 1] == 8'hff) & (val[MANT_WIDTH-1:0] == 23'b0);
    class_bits.is_nan  = (val[DATA_WIDTH-2:DATA_WIDTH - EXP_WIDTH - 1] == 8'hff) & (val[MANT_WIDTH-1:0] != 23'b0);
    class_bits.is_qnan = class_bits.is_nan & (val[22] == 1'b1); 
    class_bits.is_snan = class_bits.is_nan & (val[22] == 1'b0);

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
