module conv_i2f_rounder
import fpu_pkg::*;
(
    input logic                    g,
    input logic                    sticky,
    input logic                    is_zero,
    input logic                    sa,
    input rnd_mode_e               rnd_mod,
    input logic [EXP_WIDTH-1:0]    exp,
    input logic [MANT_WIDTH-1:0]   mant,

    output logic                   nx,
    output logic [DATA_WIDTH-1:0]  result
);

// helper signal
logic round_up;

always_comb begin
    round_up = 1'b0;
    case(rnd_mod)
        // round to nearest (tie to even)
        RNE: round_up = (sticky & g) | (g & mant[0]);

        // RTZ never rounds up so dropped -> go to default case

        // round down to -inf 
        RDN: round_up = sa & (sticky | g);

        // round up to +inf
        RUP: round_up = ~sa & (sticky | g);

        // round to nearest (tie to max): mag +1 if >= 1/2 ulp (e.g -0.35 round to -0.4)
        // if g = 1, then >= 1/2 ulp so no need to check r/s
        RMM: round_up = g;
        default: ; 
    endcase

    result = {sa, exp, mant} + (DATA_WIDTH)'(round_up);     // largest exp 158 so exp = 1001_1110 maximum -> no overflow
    if(is_zero) result = '0;
end

assign nx = g | sticky;

endmodule
