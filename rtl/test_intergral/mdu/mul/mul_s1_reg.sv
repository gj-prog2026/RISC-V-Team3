// this is actually apipeline register for multiplier in mdu
// but to prevent clashing with core's stage names 
// the name s1_reg is taken to reduce confusion
module mul_s1_reg
import mdu_pkg::*;
(
    input  logic                    clk_i,
    input  logic                    rst,
    input  logic                    flush_i,
    input  logic                    advance,

    input  logic                    in_valid_i,
    input  logic [TAG_WIDTH-1:0]    tag_i,
    input  logic                    take_high,
    input  logic [EXT_WIDTH-1:0]    a_ext,
    input  logic [EXT_WIDTH-1:0]    b_ext,

    output logic                    valid_s1,
    output logic [TAG_WIDTH-1:0]    tag_s1,
    output logic                    take_high_s1,
    output logic [EXT_WIDTH-1:0]    a_ext_s1,
    output logic [EXT_WIDTH-1:0]    b_ext_s1
);

always_ff @(posedge clk_i) begin
    if (rst | flush_i) begin
        valid_s1 <= 1'b0;
    end
    else if (advance) begin
        valid_s1     <= in_valid_i;
        tag_s1       <= tag_i;
        take_high_s1 <= take_high;
        a_ext_s1     <= a_ext;
        b_ext_s1     <= b_ext;
    end
end

endmodule
