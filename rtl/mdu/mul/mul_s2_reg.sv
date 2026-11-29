// this module is the pipeline register s2
// signal goes from stage 2 -> output here
// it gates the output meaning it prevents 
// advances from one stage to the other if the core is not ready to take the value
module mul_s2_reg
import mdu_pkg::*;
(
    input  logic                    clk_i,
    input  logic                    rst,
    input  logic                    flush_i,
    input  logic                    advance,

    input  logic                    valid_s1,
    input  logic [TAG_WIDTH-1:0]    tag_s1,
    input  logic [DATA_WIDTH-1:0]   result,

    output logic                    valid_s2,
    output logic [TAG_WIDTH-1:0]    tag_s2,
    output logic [DATA_WIDTH-1:0]   result_s2
);

always_ff @(posedge clk_i) begin
    if (rst | flush_i) begin
        valid_s2 <= 1'b0;
    end
    else if (advance) begin
        valid_s2  <= valid_s1;
        tag_s2    <= tag_s1;
        result_s2 <= result;
    end
end

endmodule
