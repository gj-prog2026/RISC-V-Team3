module multiply(
    input logic [23:0] mant_a,
    input logic [23:0] mant_b,
    output logic [47:0] prod
);

assign prod = mant_a * mant_b;

endmodule
