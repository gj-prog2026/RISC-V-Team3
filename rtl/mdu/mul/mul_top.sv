module mul_top
import mdu_pkg::*;
(
    input  logic                    clk_i,
    input  logic                    rst,

    input  logic                    flush_i,

    input  logic                    in_valid_i,
    output logic                    in_ready_o,
    input  logic                    a_signed,
    input  logic                    b_signed,
    input  logic                    take_high,
    input  logic [DATA_WIDTH-1:0]   a_i,
    input  logic [DATA_WIDTH-1:0]   b_i,
    input  logic [TAG_WIDTH-1:0]    tag_i,

    output logic                    out_valid_o,
    input  logic                    out_ready_i,
    output logic [DATA_WIDTH-1:0]   result_o,
    output logic [TAG_WIDTH-1:0]    tag_o,

    output logic                    busy_o
);

/*nput logic [DATA_WIDTH-1:0]     in,
    input logic                      in_signed,
    output logic [EXT_WIDTH-1:0]     out*/

logic [EXT_WIDTH-1:0]   ext_a;
logic [EXT_WIDTH-1:0]   ext_b;

mul_widen u_widen_a(
    .in(a_i),
    .in_signed(a_signed),
    .out(ext_a)
);

mul_widen u_widen_b (
    .in        (b_i),
    .in_signed (b_signed),
    .out       (ext_b)
);



logic                   valid_s2;
logic                   valid_s1;
logic [TAG_WIDTH-1:0]   tag_s1;
logic                   take_high_s1;
logic [EXT_WIDTH-1:0]   a_ext_s1;
logic [EXT_WIDTH-1:0]   b_ext_s1;
logic  advance;
assign advance     = ~valid_s2 | out_ready_i;

mul_s1_reg u_s1_reg (
    .clk_i        (clk_i),
    .rst          (rst),
    .flush_i      (flush_i),
    .advance      (advance),
    .in_valid_i   (in_valid_i),
    .tag_i        (tag_i),
    .take_high    (take_high),
    .a_ext        (ext_a),
    .b_ext        (ext_b),
    .valid_s1     (valid_s1),
    .tag_s1       (tag_s1),
    .take_high_s1 (take_high_s1),
    .a_ext_s1     (a_ext_s1),
    .b_ext_s1     (b_ext_s1)
);



/* verilator lint_off UNUSED */
logic [2*EXT_WIDTH-1:0] product;
/* verilator lint_on UNUSED */


mul_signed_multiply u_mul(
    .a_ext_signed(a_ext_s1),
    .b_ext_signed(b_ext_s1),
    .prod(product)
);


logic [DATA_WIDTH-1:0]  result;
// result mux -> select the result
always_comb begin
    // remove the upper two bits (sign bits)
    if(take_high_s1) result = product[EXT_WIDTH*2-3:DATA_WIDTH];
    else result = product [DATA_WIDTH-1:0];
end

assign in_ready_o  = advance;
assign out_valid_o = valid_s2;
assign busy_o      = valid_s1 | valid_s2;

mul_s2_reg u_s2_reg (
    .clk_i     (clk_i),
    .rst       (rst),
    .flush_i   (flush_i),
    .advance   (advance),
    .valid_s1  (valid_s1),
    .tag_s1    (tag_s1),
    .result    (result),
    .valid_s2  (valid_s2),
    .tag_s2    (tag_o),
    .result_s2 (result_o)
);

endmodule
