// this module compares the exponent of the two values:
// (a*b) and c and calculate the number of bits to shift
// either shift the exact difference d or capped to max
module exp_compare #(
    parameter EXP_WIDTH = 8
)(
    // exponents
    input logic [EXP_WIDTH-1:0] ea,
    input logic [EXP_WIDTH-1:0] eb,
    input logic [EXP_WIDTH-1:0] ec,
    // c is zero
    input logic is_zero_c,

    // shift amount
    output logic [6:0]shamt,
    // the base needed after shift
    output logic signed [9:0] exp_base
);

// exponents (signed) as any computation with unsigned number
// result will be unsigned which is not what we want
logic signed [9:0] ea_s;
assign ea_s = {{2{1'b0}}, ea};

logic signed [9:0] eb_s;
assign eb_s = {{2{1'b0}}, eb};

logic signed [9:0] ec_s;
assign ec_s = {{2{1'b0}}, ec};

// exponent after multiplication
logic signed [9:0] exp_prod;
assign exp_prod = ea_s + eb_s - 9'sd127;

// number of bits (distance) to shift
logic signed [9:0] d;
assign d = exp_prod - ec_s + 9'sd27;

always_comb begin
    if(d <= 10'sd0) begin
        shamt = 7'b0;
        exp_base = (is_zero_c == 1'b1) ? exp_prod + 9'sd27: ec_s;
    end
    else if(d < 10'sd75) begin
        shamt = d[6:0];
        exp_base = exp_prod + 9'sd27;
    end
    else begin
        shamt = 7'd75;
        exp_base = exp_prod + 9'sd27;
    end

end

endmodule
