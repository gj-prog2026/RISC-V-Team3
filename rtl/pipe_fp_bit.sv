//One-bit pipeline register, used to carry FRegWrite into Memory and Writeback
//next to pipe_EM and pipe_MW (same en/clr as them)
module pipe_fp_bit (
    input  logic clk,
    input  logic rst,
    input  logic en,        //0 = hold (stall)
    input  logic clr,       //1 = clear to no operation
    input  logic d,
    output logic q
);

always_ff @(posedge clk) begin
    if (rst || clr) q <= 1'b0;
    else if (en)    q <= d;
end

endmodule
