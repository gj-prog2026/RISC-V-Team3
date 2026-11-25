// this module rounds the result fed by normaliser
// and outputs the final rounded result and 3 flags: OF, UF, NX
// as only these 3 flags are directly linked to rounding
module rounder
import fpu_pkg::*;
#(
    parameter DATA_WIDTH = 32
)(
    input logic signed [9:0] exp_result,
    input rnd_mode_e rnd_mode,

    // from add_sub.sv
    input logic result_sign,
    input logic result_zero,

    // from normaliser.sv
    input logic [23:0] mant_result,
    input logic g,
    input logic r,
    input logic s,

    output logic [DATA_WIDTH-1:0] result,
    // specifically the OF[2], UF[1] and NX[0]
    output logic [2:0] flags
);

// one extra bit of carry
// as the mant_result output from normaliser.sv has no carry
logic [24:0] mant_rnd;
logic signed [9:0] exp_field;
logic [7:0] exp_final;
logic [23:0] mant_final;
logic of;
logic uf;
logic nx;
logic to_inf;

always_comb begin
    // set OF, UF, NX to 0
    flags = 3'b000;

    case(rnd_mode)
        // round to nearest (tie to even)
        RNE: begin
            // exactly 1/2 ulp
            // round down if lower bound is even; up if otherwise
            if(g & ~(r | s)) mant_rnd = mant_result[0] ? {1'b0, mant_result} + 25'd1 : {1'b0, mant_result};
        
            // > 1/2 ulp so round up
            else if(g & (r | s)) mant_rnd = {1'b0, mant_result} + 25'd1;

            // < 1/2 ulp so round down (i.e. mant_result unchanged)
            else if(~g & (r | s)) mant_rnd = {1'b0, mant_result};

            // exact
            else mant_rnd = {1'b0, mant_result};
        end

        // round to 0: drop the underflowing bits (g, r, s)
        RTZ: mant_rnd = {1'b0, mant_result};

        // round down to -inf e.g. -1.26 round to -1.3
        RDN: begin
            // if -ve and with trailing bits: round down
            // add 1 to rnd as mant_result is just magnitude
            if(result_sign & (g | r | s)) mant_rnd = ({1'b0, mant_result} + 25'd1);
            else mant_rnd = {1'b0, mant_result};
        end

        // round up to +inf
        RUP: begin
            if(~result_sign & (g | r | s)) mant_rnd = ({1'b0, mant_result} + 25'd1);
            else mant_rnd = {1'b0, mant_result};
        end

        // round to nearest (tie to max): mag +1 if >= 1/2 ulp (e.g -0.35 round to -0.4)
        // if g = 1, then >= 1/2 ulp so no need to check r/s
        RMM: mant_rnd = g ? {1'b0, mant_result} + 25'd1 : {1'b0, mant_result};

        // DYN doesn't actually occur: 
        // the cpu core sends signal for one of the 5 prev rnd mode
        default: mant_rnd = {1'b0, mant_result}; 
    endcase

    if(mant_rnd[24]) begin
        mant_final = mant_rnd[24:1];
        exp_field = exp_result + 10'sd1;
    end
    else begin
        mant_final = mant_rnd[23:0];
        exp_field = exp_result;
    end
    of = exp_field > 10'sd254;
    uf = ~mant_final[23] & (g|r|s);
    // no need to include uf in this expression
    // as uf is described by the g/r/s bits already
    nx = g|r|s|of;
    flags = {of, uf, nx};

    case(rnd_mode)
        // definitely infinity if overflow
        // but no need to check of as to_inf only used if of
        RNE: to_inf = 1'b1;
        // rnd to -inf so if result is -ve, it's infinite
        RDN: to_inf = result_sign;
        // rnd to +inf so if result is +ve, it's infinite
        RUP: to_inf = ~result_sign;
        // definitely infinite if overflow
        RMM: to_inf = 1'b1;
        default: to_inf = 1'b0;
    endcase

    // check if it's a subnormal
    if(mant_final[23] == 1'b0) exp_final = 8'b0;
    else exp_final = exp_field[7:0];

    // drop the hidden bit
    if(result_zero) result = (rnd_mode == RDN) ? {1'b1, 31'b0} : {32'b0};
    else if(of) begin
        if(to_inf) begin
            exp_final = 8'hff;
            mant_final = 24'b0;
        end
        else begin
            // largest finite value exp always 8'hfe
            exp_final = 8'hfe;
            mant_final = 24'h7f_ffff;
        end
        result = {result_sign, exp_final, mant_final[22:0]};
    end
    else result = {result_sign, exp_final, mant_final[22:0]};
end

endmodule
