// this module is the final step in converting fp to int
// it covers all saturated cases but can also output the int_rnd
module conv_f2i_sat
import fpu_pkg::*;
(
    input logic                     early_nv,
    input logic                     sat_low,
    input logic                     is_signed,
    input logic                     sa, g,      // sa is the sign bit of the fp input
    input logic                     sticky,
    input logic  [DATA_WIDTH:0]     int_rnd,

    output logic [DATA_WIDTH-1:0]   result,
    output logic                    nv, nx
);

logic is_sat;
logic late_of;  // number passed early check but there is overflow after rounding

// for signed number, it is an overflow if MSB and MSB -1 bits are not the same
// dues to sign extend theory
// int_rnd[DATA_WIDTH] checks if the carry bit gets to [32]
assign late_of = is_signed ? int_rnd[DATA_WIDTH] ^ int_rnd[DATA_WIDTH-1] : 
                            ((~sa & int_rnd[DATA_WIDTH]) | (sa & (int_rnd != '0)));
assign is_sat = late_of | early_nv;

always_comb begin
    nv = 1'b0;
    nx = 1'b0;
    result = '0;

    if(~is_sat) begin
        result = int_rnd[DATA_WIDTH-1:0];
        nx = g | sticky;
    end
    else if(is_signed & ~sat_low) begin
        result = {1'b0, {(DATA_WIDTH-1){1'b1}}};      // 0x7FFF_FFFF for RV32
        nv = 1'b1;
    end
    else if(is_signed & sat_low) begin
        result = {1'b1, {(DATA_WIDTH-1){1'b0}}};      // 0x8000_0000 for RV32
        nv = 1'b1;
    end
    else if(~is_signed & ~sat_low) begin
        result = '1;
        nv = 1'b1;
    end
    else if(~is_signed & sat_low) begin
        result = '0;
        nv = 1'b1;
    end
end

endmodule
