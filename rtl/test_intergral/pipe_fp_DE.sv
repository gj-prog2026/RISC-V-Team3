//Decode to Execute pipeline register for the floating point signals
//Same en/clr as pipe_DE, so the two always move together
module pipe_fp_DE
import fpu_pkg::*;
#(
    parameter WIDTH = 32
)(
    input  logic             clk,
    input  logic             rst,
    input  logic             en,        //0 = hold (stall)
    input  logic             clr,       //1 = clear to no operation

    //data from Decode
    input  logic [WIDTH-1:0] FRD1_D,
    input  logic [WIDTH-1:0] FRD2_D,
    input  logic [WIDTH-1:0] FRD3_D,
    input  logic [4:0]       Rs3_D,

    //control from Decode
    input  logic             FpuOp_D,
    input  fpu_op            FpuFunc_D,
    input  logic             FpuMod_D,
    input  logic             FpuIntA_D,
    input  logic             FRegWrite_D,
    input  logic             FStore_D,
    input  logic             FMvXW_D,
    input  logic             FMvWX_D,
    input  logic             CsrOp_D,
    input  logic             FpuIntDest_D,  //FPU result goes to an x register

    //data to Execute
    output logic [WIDTH-1:0] FRD1_E,
    output logic [WIDTH-1:0] FRD2_E,
    output logic [WIDTH-1:0] FRD3_E,
    output logic [4:0]       Rs3_E,

    //control to Execute
    output logic             FpuOp_E,
    output fpu_op            FpuFunc_E,
    output logic             FpuMod_E,
    output logic             FpuIntA_E,
    output logic             FRegWrite_E,
    output logic             FStore_E,
    output logic             FMvXW_E,
    output logic             FMvWX_E,
    output logic             CsrOp_E,
    output logic             FpuIntDest_E
);

always_ff @(posedge clk) begin
    if (rst || clr) begin
        FRD1_E      <= '0;
        FRD2_E      <= '0;
        FRD3_E      <= '0;
        Rs3_E       <= '0;
        FpuOp_E     <= '0;
        FpuFunc_E   <= ADD;
        FpuMod_E    <= '0;
        FpuIntA_E   <= '0;
        FRegWrite_E <= '0;
        FStore_E    <= '0;
        FMvXW_E     <= '0;
        FMvWX_E     <= '0;
        CsrOp_E     <= '0;
        FpuIntDest_E <= '0;
    end
    else if (en) begin
        FRD1_E      <= FRD1_D;
        FRD2_E      <= FRD2_D;
        FRD3_E      <= FRD3_D;
        Rs3_E       <= Rs3_D;
        FpuOp_E     <= FpuOp_D;
        FpuFunc_E   <= FpuFunc_D;
        FpuMod_E    <= FpuMod_D;
        FpuIntA_E   <= FpuIntA_D;
        FRegWrite_E <= FRegWrite_D;
        FStore_E    <= FStore_D;
        FMvXW_E     <= FMvXW_D;
        FMvWX_E     <= FMvWX_D;
        CsrOp_E     <= CsrOp_D;
        FpuIntDest_E <= FpuIntDest_D;
    end
end

endmodule
