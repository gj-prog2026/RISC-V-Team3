module noncomp_cmp
import fpu_pkg::*;
(
    input logic         lt,
    input logic         eq,
    input logic         any_nan,    // is 1 for both qNaN and sNaN
    input logic         any_snan,
    input logic [1:0]   funct3,

    output logic                  nv,
    output logic [DATA_WIDTH-1:0] cmp_result
);

always_comb begin
    // standard approach to "reset" the outputs at the top of always_comb
    // otherwise if it's not assigned, it'll hold previous value
    nv = any_nan;
    cmp_result = 0;
    // in any of the cases, an integer of 32 bits is returned
    case(funct3)
        // fle: less than or equal
        2'b00: if((lt | eq) & ~any_nan) cmp_result = 1; 
        // flt: less than
        2'b01: if(lt & ~any_nan) cmp_result = 1;
        // feq: equal 
        2'b10: begin
            nv = any_snan;
            if(eq & ~any_nan) cmp_result = 1;
        end
        default: cmp_result = 0;
    endcase
end

endmodule
