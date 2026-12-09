module noncomp_sign_logic
import fpu_pkg::*;
(
    // funct3 from nc's decode block is 3-bit but the sign_logic needs 2 only
    input logic [1:0]   funct3,     
    input logic         sa,
    input logic         sb,

    output logic        sign_eff
);

always_comb begin
    // the logic is specified in the risc-v 2.2 spec
    // the screenshot of the section can be found in dev_log
    case(funct3)
        2'b00: sign_eff = sb;
        2'b01: sign_eff = ~sb;
        2'b10: sign_eff = sa ^ sb;
        default: sign_eff = 1'b0;
    endcase

end

endmodule
