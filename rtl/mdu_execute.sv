// Runs multiply and divide instructions (RV32M) on the MDU from the Execute stage.
//
// The MDU takes several cycles (a divide takes about 16), so while a multiply or
// divide is in Execute the whole pipeline is held, the same way as for a cache miss.
// The operation is sent to the MDU once, the result is kept in result_q when it
// arrives, and the instruction then moves on with result_q as its "ALU result".
module mdu_execute
import mdu_pkg::*;
#(
    parameter WIDTH = 32
)(
    input  logic             clk,
    input  logic             rst,
    input  logic             MduOp_E,       // the instruction in Execute is mul/mulh/mulhsu/mulhu/div/divu/rem/remu
    input  logic [2:0]       funct3_E,      // which of the 8 operations
    input  logic [WIDTH-1:0] SrcA_E,        // rs1, after forwarding
    input  logic [WIDTH-1:0] SrcB_E,        // rs2, after forwarding
    input  logic             Stall_E,       // Execute is held this cycle
    output logic             MduStall,      // 1 = hold the pipeline, the result isn't ready yet
    output logic [WIDTH-1:0] MduResult_E
);
    logic             issued;               // this instruction has been sent to the MDU
    logic             done;                 // its result is in result_q
    logic [WIDTH-1:0] result_q;

    logic             in_valid, in_ready, out_valid;
    logic [WIDTH-1:0] result;
    /* verilator lint_off UNUSED */
    logic [TAG_WIDTH-1:0] tag_unused;
    logic                 busy_unused;
    /* verilator lint_on UNUSED */

    assign in_valid = MduOp_E && !issued && !done;

    mdu_top u_mdu (
        .clk_i       (clk),
        .rst         (rst),
        .flush_i     (1'b0),                // a mul/div in Execute is never flushed
        .in_valid_i  (in_valid),
        .in_ready_o  (in_ready),
        .op_i        (mdu_op'(funct3_E)),   // funct3 is the MDU operation code
        .a_i         (SrcA_E),
        .b_i         (SrcB_E),
        .tag_i       ('0),
        .out_valid_o (out_valid),
        .out_ready_i (1'b1),                // always ready, the pipeline is waiting for it
        .result_o    (result),
        .tag_o       (tag_unused),
        .busy_o      (busy_unused)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            issued   <= 1'b0;
            done     <= 1'b0;
            result_q <= '0;
        end
        else if (MduOp_E && done && !Stall_E) begin
            issued <= 1'b0;                 // the instruction leaves Execute this cycle
            done   <= 1'b0;
        end
        else begin
            if (in_valid && in_ready) issued <= 1'b1;
            if (out_valid) begin
                done     <= 1'b1;
                result_q <= result;
            end
        end
    end

    assign MduStall    = MduOp_E && !done;
    assign MduResult_E = result_q;
endmodule
