module conv_f2i_round
import fpu_pkg::*;
(
    input rnd_mode_e                rnd_mod,
    input logic                     sa,
    input logic                     g,
    input logic                     sticky,
    input logic [DATA_WIDTH-1:0]    int_a,

    output logic                    round_up,   // indicate whether there had been a round up
    output logic [DATA_WIDTH:0]     int_rnd     // the rounded signed result
);


always_comb begin
    round_up = 1'b0;
    case(rnd_mod)
        // RTZ never rounds up so dropped -> go to default case
        RNE: round_up = (sticky & g) | (g & int_a[0]);      // round to nearest (tie to even)
        RDN: round_up = sa & (sticky | g);                  // round down to -inf 
        RUP: round_up = ~sa & (sticky | g);                 // round up to +inf
        RMM: round_up = g;                                  // round to nearest (tie to max)
        default: ; 
    endcase
end

// if sa = 1: get two's complement; otherwise just do int_a + round_up
// let r = round_up, res = int_rnd and a = int_a in this derivation
// sa = 1: res = -(a + r) 
//             = -a - r 
//             = ~a + 1 -r 
//             = ~a + (1 - r) 
//             = ~a + ~r        because r = 1, (1-r) = 0;  r = 0, (1-r) = 1
// sa = 0: res = a + r
// hence value of sa determines if we are XORing int_a and round_up
assign int_rnd = {sa, int_a ^ {DATA_WIDTH{sa}}} + {{DATA_WIDTH{1'b0}}, round_up ^ sa};

endmodule
