//Runs floating point instructions (RV32F) on Ginger's FPU without blocking the pipeline.

//An FP instruction is sent to the FPU from the Execute stage and then carries on down the
//pipeline as a "no write" instruction. The pipeline doesn't wait for the answer: later,
//independent instructions keep running while the FPU works. When a result comes out,
//it's written straight into the register file through a second write port, chosen by the tag:
//     tag = {1 = x register / 0 = f register, rd}

//The scoreboard has one "pending" bit per register (f and x). A bit is set when an operation
//is accepted by the FPU and cleared when its result is written. fp_hazard uses it to stall an
//instruction in Decode that needs (RAW) or overwrites (WAW) a register that is still pending.
//Results from different FPU units can come back in any order, and the scoreboard is what makes
//that safe.

//The only time the pipeline is held here is when the FPU unit the instruction needs is busy
//(in_ready = 0). Then Execute waits until that unit can take it.
module fpu_execute
import fpu_pkg::*;
#(
    parameter WIDTH = 32
)(
    input  logic             clk,
    input  logic             rst,

    //instruction in Execute
    input  logic             FpuOp_E,       //runs on the FPU
    input  fpu_op            FpuFunc_E,
    input  logic             FpuMod_E,
    input  logic [2:0]       Rm_E,          //funct3: rounding mode, or the variant for sgnj/minmax/cmp/class
    input  logic [2:0]       frm,           //dynamic rounding mode from the fcsr
    input  logic [WIDTH-1:0] OpA_E,         //rs1 (f register, or x register for fcvt.s.w)
    input  logic [WIDTH-1:0] OpB_E,         //f[rs2]
    input  logic [WIDTH-1:0] OpC_E,         //f[rs3]
    input  logic [4:0]       Rd_E,
    input  logic             IntDest_E,     //result goes to an x register (feq/flt/fle, fclass, fcvt.w.s)
    input  logic             Stall_E,       //Execute is held this cycle

    output logic             FpuIssueStall, //the FPU unit needed is busy, hold Execute

    //result write port (into regfile or fp_regfile)
    output logic             WrInt,         //write x[WrAddr]
    output logic             WrFp,          //write f[WrAddr]
    output logic [4:0]       WrAddr,
    output logic [WIDTH-1:0] WrData,

    //exception flags, ORed into fflags by the privilege unit csr file
    output logic             FlagsValid,
    output logic [4:0]       Flags,

    //scoreboard
    output logic [31:0]      FpPending,     //f registers waiting for an FPU result
    output logic [31:0]      IntPending,    //x registers waiting for an FPU result
    output logic             FpuBusy        //something is still inside the FPU
);
    logic             issued;               //this instruction has already been accepted by the FPU
    logic             in_valid, in_ready, out_valid;
    logic             accept, finish;
    logic [WIDTH-1:0] result;
    logic [4:0]       status;
    logic [5:0]       tag_out;
    logic [2:0]       rm;
    logic [WIDTH-1:0] operands [3];
    /* verilator lint_off UNUSED */
    logic             busy_unused;
    /* verilator lint_on UNUSED */

    //funct3 = 111 means "use frm". The FPU must never see DYN (its contract with the core).
    //sgnj/minmax/cmp/class never use 111, so their funct3 passes through unchanged.
    assign rm = (Rm_E == 3'b111) ? frm : Rm_E;

    assign operands[0] = OpA_E;
    assign operands[1] = OpB_E;
    assign operands[2] = OpC_E;

    //send once; if Execute is held for another reason afterwards, don't send it again
    assign in_valid = FpuOp_E && !issued;
    assign accept   = in_valid && in_ready;     //input handshake
    assign finish   = out_valid;                //output handshake (out_ready is always 1)

    fpu_top u_fpu (
        .clk_i       (clk),
        .rst_i       (rst),
        .flush_i     (1'b0),                    //ops are only sent from Execute, which is never on a wrong path
        .operands_i  (operands),
        .op_i        (FpuFunc_E),
        .op_mod_i    (FpuMod_E),
        .rnd_mode_i  (rnd_mode_e'(rm)),
        .tag_i       ({IntDest_E, Rd_E}),
        .in_valid_i  (in_valid),
        .out_ready_i (1'b1),                    //the second write port is always free
        .result_o    (result),
        .status_o    (status),
        .tag_o       (tag_out),
        .out_valid_o (out_valid),
        .in_ready_o  (in_ready),
        .busy_o      (busy_unused)
    );

    always_ff @(posedge clk) begin
        if (rst)                      issued <= 1'b0;
        else if (!Stall_E)            issued <= 1'b0;     //the instruction leaves Execute
        else if (accept)              issued <= 1'b1;     //accepted while Execute is still held
    end

    //scoreboard: set on the input handshake, clear on the output handshake
    //(WAW stalls in fp_hazard make sure the same register is never set and cleared in one cycle)
    always_ff @(posedge clk) begin
        if (rst) begin
            FpPending  <= '0;
            IntPending <= '0;
        end
        else begin
            if (finish) begin
                if (tag_out[5]) IntPending[tag_out[4:0]] <= 1'b0;
                else            FpPending [tag_out[4:0]] <= 1'b0;
            end
            if (accept) begin
                if (IntDest_E) IntPending[Rd_E] <= (Rd_E != 5'd0);   //x0 is never pending
                else           FpPending [Rd_E] <= 1'b1;
            end
        end
    end

    assign FpuIssueStall = FpuOp_E && !issued && !in_ready;

    assign WrInt  = finish &&  tag_out[5];
    assign WrFp   = finish && !tag_out[5];
    assign WrAddr = tag_out[4:0];
    assign WrData = result;

    assign FlagsValid = finish;
    assign Flags      = status;

    assign FpuBusy = (|FpPending) || (|IntPending) || FpuOp_E;
endmodule
