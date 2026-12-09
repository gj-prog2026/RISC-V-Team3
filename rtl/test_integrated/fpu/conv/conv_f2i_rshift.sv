// this module shifts the input mantissa by the same
// number of bits as derived in shamt to the right
module conv_f2i_rshift
import fpu_pkg::*;
(
    input logic [CONV_SHAMT_WIDTH-1:0]   shamt,     // number of right shifts required
    input logic [FULL_MANT_WIDTH-1:0]    mant,

    output logic [DATA_WIDTH-1:0]   int_a,
    output logic                    g,
    output logic                    sticky // r ORed with s
);

// number of 0s required at the bottom of integer field 
// so that the MSB of the mantissa (hidden bit incl.) is at MSB of integer
localparam int PAD_LOW = DATA_WIDTH - FULL_MANT_WIDTH;  

// this is the width of catch zone to catch any bits
// that fall off the 32-bit integer field during right shifts
// worst case scenario is the LSB need to undergo maximum shift
// but because there is padding underneath the mantissa first
// width of catch zone is just "max shift possible - padding pos"
localparam int BELOW   = CONV_SHAMT_MAX - PAD_LOW;      
localparam int WIN     = DATA_WIDTH + BELOW;        // width of the shift window (combining BELOW and integer field)

logic [WIN-1:0] window;
logic [WIN-1:0] shifted;

assign window  = {mant, {PAD_LOW{1'b0}}, {BELOW{1'b0}}};
assign shifted = window >> shamt;

// this is the convention used to select bits by counting down
// same as shifted[WIN-1: WIN-DATA_WIDTH] -> i.e. 2nd argument gives width of the binary
assign int_a  = shifted[WIN-1 -: DATA_WIDTH];
assign g      = shifted[BELOW-1];
assign sticky = |shifted[BELOW-2:0];

endmodule
