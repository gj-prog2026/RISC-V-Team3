// decided to add this register at the output
// to break a long path of operation
module noncomp_out_reg
import fpu_pkg::*;
(
    input  logic                   clk_i,
    input  logic                   rst,
    input  logic                   flush_i,

    input  logic                   in_valid_i,
    output logic                   in_ready_o,
    input  logic [DATA_WIDTH-1:0]  result_i,
    input  logic [4:0]             status_i,
    input  logic [5:0]   tag_i,

    output logic                   out_valid_o,
    input  logic                   out_ready_i,
    output logic [DATA_WIDTH-1:0]  result_o,
    output logic [4:0]             status_o,
    output logic [5:0]   tag_o,

    output logic                   busy_o
);

logic valid_q;
logic load;

// accept when empty, or when the held result leaves this cycle
assign in_ready_o = ~valid_q | out_ready_i;
assign load       = in_valid_i & in_ready_o;

always_ff @(posedge clk_i) begin
    // data needs no reset: it is only read while valid_q = 1
    // so put it at the top
    if (load) begin
        result_o <= result_i;
        status_o <= status_i;
        tag_o    <= tag_i;
    end

    // the status control bits can be reset
    if (rst)        valid_q <= 1'b0;
    else if (flush_i)   valid_q <= 1'b0;
    else if (load)      valid_q <= 1'b1;
    else if (out_ready_i) valid_q <= 1'b0;
end

assign out_valid_o = valid_q;
assign busy_o      = valid_q;

endmodule
