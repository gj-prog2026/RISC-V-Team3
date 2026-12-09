
module top
import fpu_pkg::*;
#(
    parameter WIDTH      = 32,
    parameter DATA_CACHE = 1        //1 = tw4_cache_top in Memory, 0 = data_mem (no cache, never stalls)
)(
    input  logic             clk,
    input  logic             rst,
    input  logic             trigger,   //starts the F1 light sequence, required by the official testbench
    output logic [WIDTH-1:0] a0
);

//Fetch
logic [WIDTH-1:0] PC_F, Instr_F, PCPlus4_F;
//branch prediction (Honglin's gshare predictor + branch target buffer)
logic [WIDTH-1:0] PredNextPc_F, PredNextPc_D, PredNextPc_E, ActualNextPc_E;
logic [4:0]       PHT_Index_F, PHT_Index_D, PHT_Index_E;
logic             Valid_D, Valid_E, ResolveValid_E, Redirect_E;

//Decode
logic [WIDTH-1:0] PC_D, Instr_D, PCPlus4_D;
logic [WIDTH-1:0] RD1_D, RD2_D, ImmExt_D;
logic             RegWrite_D, MemWrite_D, Jump_D, Branch_D, Jalr_D, ALUSrcB_D;
logic [1:0]       ResultSrc_D, ALUSrcA_D;
logic [3:0]       ALUCtrl_D;
logic [2:0]       ImmSrc_D;
logic             MduOp_D;          //multiply/divide (RV32M)

// SYSTEM instructions
logic IsSystem_D, ECALL_D, EBREAK_D, MRET_D, SRET_D, WFI_D, SFENCE_VMA_D;
logic IllegalSystem_D, SystemUsesRs1_D, SystemUsesRs2_D;

// CSR control
logic CSRValid_D, CSRImm_D, CSRReadReq_D, CSRWriteReq_D, CSRRegWriteReq_D;
logic [11:0] CSRAddr_D;
logic [1:0] SystemCSROp_D;

//RV32F (floating point)
logic [6:0]       CtrlOp_D;         //opcode for control_unit (flw/fsw look like lw/sw)
logic             CuRegWrite_D;     //control_unit's RegWrite, before the FP changes
logic [WIDTH-1:0] FRD1_D, FRD2_D, FRD3_D;
logic             FpuOp_D, FpuMod_D, FpuIntA_D, FRegWrite_D, IntWrite_D, FLoad_D, FStore_D, FMvXW_D, FMvWX_D;
logic             FUsesRs1_D, FUsesRs2_D, FUsesRs3_D, IntUsesRs1_D;
fpu_op            FpuFunc_D;
logic             XDest_D, FRegWritePipe_D, FpuIntDest_D;

//Execute
logic [WIDTH-1:0] RD1_E, RD2_E, PC_E, ImmExt_E, PCPlus4_E, FwdA_E, FwdB_E, SrcA_E, SrcB_E, ALUResult_E, PCTarget_E;
logic [4:0]       Rd_E, Rs1_E, Rs2_E;
logic [2:0]       funct3_E;
logic             RegWrite_E, MemWrite_E, Jump_E, Branch_E, Jalr_E, ALUSrcB_E, Z, N, C, V;
logic [1:0]       ResultSrc_E, ALUSrcA_E, PCSrc_E;
logic [3:0]       ALUCtrl_E;
logic             MduOp_E, MduStall;
logic [WIDTH-1:0] MduResult_E, ExResult_E;
logic [WIDTH-1:0] FRD1_E, FRD2_E, FRD3_E, FwdFA_E, FwdFB_E, FwdFC_E, FpuOpA_E;
logic [4:0]       Rs3_E;
logic             FpuOp_E, FpuMod_E, FpuIntA_E, FRegWrite_E, FStore_E, FMvXW_E, FMvWX_E, FpuIntDest_E, FlagsValid;
//FPU results (non-blocking): written straight into the register files through a second write port
logic             FpuIssueStall, FpuWrInt, FpuWrFp, FpuBusy;
logic [4:0]       FpuWrAddr;
logic [WIDTH-1:0] FpuWrData;
logic [31:0]      FpPending, IntPending;
fpu_op            FpuFunc_E;
logic [4:0]       Flags;
logic [2:0]       frm;

//Memory
logic [WIDTH-1:0] ALUResult_M, WriteData_M, PCPlus4_M, ReadData_M;
logic [4:0]       Rd_M;
logic [2:0]       funct3_M;
logic             RegWrite_M, MemWrite_M, FRegWrite_M;
logic [1:0]       ResultSrc_M;

//Writeback
logic [WIDTH-1:0] ALUResult_W, ReadData_W, PCPlus4_W, Result_W;
logic [4:0]       Rd_W;
logic             RegWrite_W, FRegWrite_W;
logic [1:0]       ResultSrc_W;

//Hazards
logic [1:0]       ForwardA_E, ForwardB_E, FForwardA_E, FForwardB_E, FForwardC_E;
logic             FpDecodeStall;
logic             Stall_F, Stall_D, Stall_E, Stall_M, Stall_W, Flush_D, Flush_E, CacheStall;

// Privilege control carried with the instruction
typedef struct packed {
    logic csr_valid, csr_imm, csr_read, csr_write, csr_rd;
    logic [11:0] csr_addr;
    logic [1:0] csr_op;
    logic ecall, ebreak_instr, mret, sret, wfi, sfence, illegal_system;
    logic fp_instruction, fp_dirty;
    logic fetch_fault;
} privilege_control_t;
privilege_control_t Priv_D, Priv_E, Priv_M;

logic [31:0] Instr_E, Instr_M, RS1Data_M, TargetAddress_M;
logic Valid_M, Illegal_E, Illegal_M, Misaligned_E, Misaligned_M;
logic [31:0] CSRResult_M, WritebackData_M, ForwardData_M, mstatus, PrivilegePC;
logic [4:0] fflags;
logic CSRRegWriteEn_M, WritebackEn_M, NormalCommit_M, NewWriteback_W;
logic RedirectPending_M, PrivilegeFlush, PrivilegeRedirect, TrapReady_M;
logic WFIStall, InterruptRequest, StopFetch, InterruptBoundary;
logic IssueAllowed_E, FpuIssue_E, MemoryWait_D, WaitForFP_M;
logic [6:0] FpuOutstanding;

// Physical memory protection
logic FetchRequest_F, InstrRead_F, FetchPMPFault_F, FetchFault_D;
logic LoadReq_M, StoreReq_M, DataPMPFault_M;
logic MemReadAllowed_M, MemWriteAllowed_M;
logic [31:0] PC_M;

assign PC_M = PCPlus4_M - 32'd4;
assign StopFetch = WFIStall || InterruptRequest;
assign InterruptBoundary = !Valid_D && !Valid_E && !Valid_M;

// A denied fetch carries its PC and fault into Decode
assign FetchRequest_F = !rst && !StopFetch && !Stall_D && !Flush_D && !PrivilegeFlush;
assign InstrRead_F = FetchRequest_F && !FetchPMPFault_F;

ifu ifu (
    .clk            (clk),
    .rst            (rst),
    .StallF         ((Stall_F || StopFetch) && !PrivilegeRedirect && !Redirect_E),
    .InstrRead      (InstrRead_F),
    .Redirect_E     (PrivilegeRedirect || Redirect_E),
    .PredNextPc_F   (PredNextPc_F),     //otherwise follow the predictor
    .ActualNextPc_E (PrivilegeRedirect ? PrivilegePC : ActualNextPc_E),
    .PC             (PC_F),
    .instr          (Instr_F),
    .PCPlus4        (PCPlus4_F)
);

pipe_FD reg_FD (
    .clk       (clk),
    .rst       (rst),
    .en        (~Stall_D),
    .clr       (PrivilegeFlush || Flush_D || (StopFetch && !Stall_D)),
    .Instr_F   (Instr_F),
    .PC_F      (PC_F),
    .PCPlus4_F (PCPlus4_F),
    .PredNextPc_F (PredNextPc_F),
    .PHT_Index_F  (PHT_Index_F),
    .Valid_F      (FetchRequest_F),
    .FetchFault_F (FetchPMPFault_F),
    .Instr_D   (Instr_D),
    .PC_D      (PC_D),
    .PCPlus4_D (PCPlus4_D),
    .PredNextPc_D (PredNextPc_D),
    .PHT_Index_D  (PHT_Index_D),
    .Valid_D      (Valid_D),
    .FetchFault_D (FetchFault_D)
);

//Decode
control_unit cu (
    .instrc    (Instr_D),
    .op        (CtrlOp_D),
    .funct3    (Instr_D[14:12]),
    .funct7_5  (Instr_D[30]),
    .RegWrite  (CuRegWrite_D),
    .ResultSrc (ResultSrc_D),
    .MemWrite  (MemWrite_D),
    .Jump      (Jump_D),
    .Branch    (Branch_D),
    .Jalr      (Jalr_D),
    .ALUCtrl   (ALUCtrl_D),
    .ALUSrcA   (ALUSrcA_D),
    .ALUSrcB   (ALUSrcB_D),
    .ImmSrc    (ImmSrc_D),

    // CSR control
    .CSRValid      (CSRValid_D),
    .CSRAddr       (CSRAddr_D),
    .CSROp         (SystemCSROp_D),
    .CSRImm        (CSRImm_D),
    .CSRReadReq    (CSRReadReq_D),
    .CSRWriteReq   (CSRWriteReq_D),
    .CSRRegWrite   (CSRRegWriteReq_D),

    // SYSTEM instructions
    .IsSystem      (IsSystem_D),
    .ECALL         (ECALL_D),
    .EBREAK        (EBREAK_D),
    .MRET          (MRET_D),
    .SRET          (SRET_D),
    .WFI           (WFI_D),
    .SFENCE_VMA    (SFENCE_VMA_D),
    .IllegalSystem (IllegalSystem_D),

    // Register dependencies
    .SystemUsesRs1 (SystemUsesRs1_D),
    .SystemUsesRs2 (SystemUsesRs2_D)
);

regfile rf (
    .clk   (clk),
    .addr1 (Instr_D[19:15]),
    .addr2 (Instr_D[24:20]),
    .addr3 (Rd_W),
    .WEN3  (RegWrite_W && NewWriteback_W),
    .WD3   (Result_W),
    .addr4 (FpuWrAddr),     //FPU results with an x destination
    .WEN4  (FpuWrInt),
    .WD4   (FpuWrData),
    .RD1   (RD1_D),
    .RD2   (RD2_D),
    .a0    (a0)
);

//RV32F decode, next to control_unit
fp_decode fpd (
    .Instr      (Instr_D),
    .CtrlOp     (CtrlOp_D),
    .FpuOp      (FpuOp_D),
    .FpuFunc    (FpuFunc_D),
    .FpuMod     (FpuMod_D),
    .FpuIntA    (FpuIntA_D),
    .FRegWrite  (FRegWrite_D),
    .IntWrite   (IntWrite_D),
    .FLoad      (FLoad_D),
    .FStore     (FStore_D),
    .FMvXW      (FMvXW_D),
    .FMvWX      (FMvWX_D),
    .CsrOp      (),
    .FUsesRs1   (FUsesRs1_D),
    .FUsesRs2   (FUsesRs2_D),
    .FUsesRs3   (FUsesRs3_D),
    .IntUsesRs1 (IntUsesRs1_D)
);

//which register file the result goes to: flw writes an f register, feq/fclass/fcvt.w.s/fmv.x.w/CSR write x[rd]
assign XDest_D = IsSystem_D ? CSRRegWriteReq_D :
                 ((CuRegWrite_D && !FLoad_D) || IntWrite_D);
assign FpuIntDest_D = FpuOp_D && IntWrite_D;
//FPU results don't go down the pipeline, the FPU writes them itself later, so the pipeline write enables are off for them
assign RegWrite_D      = XDest_D && !FpuOp_D;
assign FRegWritePipe_D = FRegWrite_D && !FpuOp_D;

fp_regfile frf (
    .clk   (clk),
    .addr1 (Instr_D[19:15]),
    .addr2 (Instr_D[24:20]),
    .addr3 (Instr_D[31:27]),
    .addr4 (Rd_W),
    .WEN4  (FRegWrite_W && NewWriteback_W),
    .WD4   (Result_W),
    .addr5 (FpuWrAddr),     //FPU results with an f destination
    .WEN5  (FpuWrFp),
    .WD5   (FpuWrData),
    .RD1   (FRD1_D),
    .RD2   (FRD2_D),
    .RD3   (FRD3_D),
    .fa0   ()
);

sign_extend se (
    .ImmSrc (ImmSrc_D),
    .Instr  (Instr_D[31:7]),
    .ImmExt (ImmExt_D)
);

//RV32M: same opcode as R-type, with funct7 = 0000001
assign MduOp_D = (Instr_D[6:0] == 7'b0110011) && (Instr_D[31:25] == 7'b0000001);

pipe_DE reg_DE (
    .clk         (clk),
    .rst         (rst),
    .en          (~Stall_E),
    .clr         (PrivilegeFlush || Flush_E),
    .RD1_D       (RD1_D),
    .RD2_D       (RD2_D),
    .PC_D        (PC_D),
    .ImmExt_D    (ImmExt_D),
    .PCPlus4_D   (PCPlus4_D),
    .Rd_D        (Instr_D[11:7]),
    .Rs1_D       (Instr_D[19:15]),
    .Rs2_D       (Instr_D[24:20]),
    .funct3_D    (Instr_D[14:12]),
    .RegWrite_D  (RegWrite_D),
    .ResultSrc_D (ResultSrc_D),
    .MemWrite_D  (MemWrite_D),
    .Jump_D      (Jump_D),
    .Branch_D    (Branch_D),
    .Jalr_D      (Jalr_D),
    .ALUCtrl_D   (ALUCtrl_D),
    .ALUSrcA_D   (ALUSrcA_D),
    .ALUSrcB_D   (ALUSrcB_D),
    .MduOp_D     (MduOp_D),
    .PredNextPc_D (PredNextPc_D),
    .PHT_Index_D  (PHT_Index_D),
    .Valid_D      (Valid_D),
    .RD1_E       (RD1_E),
    .RD2_E       (RD2_E),
    .PC_E        (PC_E),
    .ImmExt_E    (ImmExt_E),
    .PCPlus4_E   (PCPlus4_E),
    .Rd_E        (Rd_E),
    .Rs1_E       (Rs1_E),
    .Rs2_E       (Rs2_E),
    .funct3_E    (funct3_E),
    .RegWrite_E  (RegWrite_E),
    .ResultSrc_E (ResultSrc_E),
    .MemWrite_E  (MemWrite_E),
    .Jump_E      (Jump_E),
    .Branch_E    (Branch_E),
    .Jalr_E      (Jalr_E),
    .ALUCtrl_E   (ALUCtrl_E),
    .ALUSrcA_E   (ALUSrcA_E),
    .ALUSrcB_E   (ALUSrcB_E),
    .MduOp_E     (MduOp_E),
    .PredNextPc_E (PredNextPc_E),
    .PHT_Index_E  (PHT_Index_E),
    .Valid_E      (Valid_E)
);

pipe_fp_DE reg_fp_DE (
    .clk         (clk),
    .rst         (rst),
    .en          (~Stall_E),
    .clr         (PrivilegeFlush || Flush_E),
    .FRD1_D      (FRD1_D),
    .FRD2_D      (FRD2_D),
    .FRD3_D      (FRD3_D),
    .Rs3_D       (Instr_D[31:27]),
    .FpuOp_D     (FpuOp_D),
    .FpuFunc_D   (FpuFunc_D),
    .FpuMod_D    (FpuMod_D),
    .FpuIntA_D   (FpuIntA_D),
    .FRegWrite_D (FRegWritePipe_D),
    .FStore_D    (FStore_D),
    .FMvXW_D     (FMvXW_D),
    .FMvWX_D     (FMvWX_D),
    .CsrOp_D     (CSRValid_D),
    .FpuIntDest_D (FpuIntDest_D),
    .FRD1_E      (FRD1_E),
    .FRD2_E      (FRD2_E),
    .FRD3_E      (FRD3_E),
    .Rs3_E       (Rs3_E),
    .FpuOp_E     (FpuOp_E),
    .FpuFunc_E   (FpuFunc_E),
    .FpuMod_E    (FpuMod_E),
    .FpuIntA_E   (FpuIntA_E),
    .FRegWrite_E (FRegWrite_E),
    .FStore_E    (FStore_E),
    .FMvXW_E     (FMvXW_E),
    .FMvWX_E     (FMvWX_E),
    .CsrOp_E     (),
    .FpuIntDest_E (FpuIntDest_E)
);

//Execute
fwdmux fwdA (
    .Forward     (ForwardA_E),
    .RD_E        (RD1_E),
    .Result_W    (Result_W),
    .ALUResult_M (ForwardData_M),
    .Out         (FwdA_E)
);

fwdmux fwdB (
    .Forward     (ForwardB_E),
    .RD_E        (RD2_E),
    .Result_W    (Result_W),
    .ALUResult_M (ForwardData_M),
    .Out         (FwdB_E) 
);

srcAmux srcA (
    .ALUSrcA (ALUSrcA_E),
    .RD1     (FwdA_E),
    .PC      (PC_E),
    .SrcA    (SrcA_E)
);

srcBmux srcB (
    .ALUSrcB (ALUSrcB_E),
    .RD2     (FwdB_E),
    .ImmExt  (ImmExt_E),
    .SrcB    (SrcB_E)
);

alu alu (
    .ALUop1  (SrcA_E),
    .ALUop2  (SrcB_E),
    .ALUctrl (ALUCtrl_E),
    .ALUout  (ALUResult_E),
    .Z       (Z),
    .N       (N),
    .C       (C),
    .V       (V)
);

mdu_execute mdu (
    .clk         (clk),
    .rst         (rst),
    .MduOp_E     (MduOp_E && IssueAllowed_E),
    .funct3_E    (funct3_E),
    .SrcA_E      (SrcA_E),
    .SrcB_E      (SrcB_E),
    .Stall_E     (Stall_E),
    .MduStall    (MduStall),
    .MduResult_E (MduResult_E)
);

//RV32F: f register forwarding (same fwdmux as the integer side)
fwdmux fwdFA (
    .Forward     (FForwardA_E),
    .RD_E        (FRD1_E),
    .Result_W    (Result_W),
    .ALUResult_M (ALUResult_M),
    .Out         (FwdFA_E)
);

fwdmux fwdFB (
    .Forward     (FForwardB_E),
    .RD_E        (FRD2_E),
    .Result_W    (Result_W),
    .ALUResult_M (ALUResult_M),
    .Out         (FwdFB_E)
);

fwdmux fwdFC (
    .Forward     (FForwardC_E),
    .RD_E        (FRD3_E),
    .Result_W    (Result_W),
    .ALUResult_M (ALUResult_M),
    .Out         (FwdFC_E)
);

assign FpuOpA_E = FpuIntA_E ? FwdA_E : FwdFA_E;    //fcvt.s.w(u) converts an x register

fpu_execute fpu (
    .clk           (clk),
    .rst           (rst),
    .FpuOp_E       (FpuIssue_E),
    .FpuFunc_E     (FpuFunc_E),
    .FpuMod_E      (FpuMod_E),
    .Rm_E          (funct3_E),
    .frm           (frm),
    .OpA_E         (FpuOpA_E),
    .OpB_E         (FwdFB_E),
    .OpC_E         (FwdFC_E),
    .Rd_E          (Rd_E),
    .IntDest_E     (FpuIntDest_E),
    .Stall_E       (Stall_E),
    .FpuIssueStall (FpuIssueStall),
    .WrInt         (FpuWrInt),
    .WrFp          (FpuWrFp),
    .WrAddr        (FpuWrAddr),
    .WrData        (FpuWrData),
    .FlagsValid    (FlagsValid),
    .Flags         (Flags),
    .FpPending     (FpPending),
    .IntPending    (IntPending),
    .FpuBusy       (FpuBusy)
);

// Privilege control and fetch faults follow the instruction through E and M
assign Priv_D.csr_valid      = CSRValid_D;
assign Priv_D.csr_imm        = CSRImm_D;
assign Priv_D.csr_read       = CSRReadReq_D;
assign Priv_D.csr_write      = CSRWriteReq_D;
assign Priv_D.csr_rd         = CSRRegWriteReq_D;
assign Priv_D.csr_addr       = CSRAddr_D;
assign Priv_D.csr_op         = SystemCSROp_D;
assign Priv_D.ecall          = ECALL_D;
assign Priv_D.ebreak_instr   = EBREAK_D;
assign Priv_D.mret           = MRET_D;
assign Priv_D.sret           = SRET_D;
assign Priv_D.wfi            = WFI_D;
assign Priv_D.sfence         = SFENCE_VMA_D;
assign Priv_D.illegal_system = IllegalSystem_D;
assign Priv_D.fp_instruction = FpuOp_D || FLoad_D || FStore_D || FMvXW_D || FMvWX_D;
assign Priv_D.fp_dirty       = FRegWrite_D;
assign Priv_D.fetch_fault    = FetchFault_D;

always_ff @(posedge clk) begin
    if(rst || PrivilegeFlush || Flush_E) begin
        Priv_E  <= '0;
        Instr_E <= '0;
    end
    else if(!Stall_E) begin
        Priv_E  <= Priv_D;
        Instr_E <= Instr_D;
    end
end

always_ff @(posedge clk) begin
    if(rst || PrivilegeFlush) begin
        Valid_M         <= 1'b0;
        Priv_M          <= '0;
        Instr_M         <= '0;
        RS1Data_M       <= '0;
        Illegal_M       <= 1'b0;
        Misaligned_M    <= 1'b0;
        TargetAddress_M <= '0;
    end
    else if(!Stall_M) begin
        Valid_M         <= Valid_E;
        Priv_M          <= Priv_E;
        Instr_M         <= Instr_E;
        RS1Data_M       <= FwdA_E;
        Illegal_M       <= Illegal_E;
        Misaligned_M    <= Misaligned_E;
        TargetAddress_M <= ActualNextPc_E;
    end
end

instruction_check check_instr (
    .Instr              (Instr_E),
    .frm                (frm),
    .IllegalInstruction (Illegal_E)
);

// A younger unit must not accept an instruction ahead of a redirect or cache miss
assign IssueAllowed_E = Valid_E && !rst && !Illegal_E && !WFIStall &&
                        !RedirectPending_M && !CacheStall;
assign FpuIssue_E = IssueAllowed_E && FpuOp_E && (mstatus[14:13] != 0);
assign Misaligned_E = (Branch_E || Jump_E || Jalr_E) && (ActualNextPc_E[1:0] != 0);

// Finish a memory request before a younger multi-cycle unit can hold M
assign MemoryWait_D = Valid_E && (MemWrite_E || ResultSrc_E == 2'b01) &&
                      (MduOp_D || FpuOp_D);

// Include results destined for x0, which can still update fflags
always_ff @(posedge clk) begin
    if(rst)
        FpuOutstanding <= '0;
    else begin
        case({FpuIssue_E && !Stall_E, FlagsValid})
            2'b10: FpuOutstanding <= FpuOutstanding + 1'b1;
            2'b01: FpuOutstanding <= FpuOutstanding - 1'b1;
            default: ;
        endcase
    end
end

assign WaitForFP_M = (FpuOutstanding != 0) &&
                     (RedirectPending_M || (InterruptRequest && InterruptBoundary));
// M/W takes the commit on this edge and a privilege redirect overrides the frontend stall
assign TrapReady_M = !Stall_M;

// Machine, supervisor and user state at the M-stage commit boundary
privilege_unit #(.HAS_M(1'b1), .HAS_F(1'b1), .HAS_A(1'b0)) privilege_inst (
    .clk                 (clk),
    .rst                 (rst),
    .Valid               (Valid_M),
    .PC                  (PC_M),
    .Instr               (Instr_M),
    .RS1Data             (RS1Data_M),
    .CSRValid            (Priv_M.csr_valid),
    .CSRAddr             (Priv_M.csr_addr),
    .CSROp               (Priv_M.csr_op),
    .CSRImm              (Priv_M.csr_imm),
    .uimm                (Instr_M[19:15]),
    .CSRReadReq          (Priv_M.csr_read),
    .CSRWriteReq         (Priv_M.csr_write),
    .CSRRegWriteReq      (Priv_M.csr_rd),
    .ECALL               (Priv_M.ecall),
    .EBREAK              (Priv_M.ebreak_instr),
    .MRET                (Priv_M.mret),
    .SRET                (Priv_M.sret),
    .WFI                 (Priv_M.wfi),
    .SFENCE_VMA          (Priv_M.sfence),
    .IllegalInstruction  (Illegal_M),
    .IllegalSystem       (Priv_M.illegal_system),
    .InstrAddrMisaligned (Misaligned_M),
    .TargetAddress       (TargetAddress_M),
    .TrapReady           (TrapReady_M),
    .InterruptBoundary   (InterruptBoundary),
    .InterruptPC         (PC_F),
    .FPInstruction       (Priv_M.fp_instruction),
    .FPUStateDirty       (Priv_M.fp_dirty),
    .FPUFlagsValid       (FlagsValid),
    .FPUFlags            (Flags),
    .frm                 (frm),
    .fflags              (fflags),
    .CSRResult           (CSRResult_M),
    .CSRRegWriteEn       (CSRRegWriteEn_M),
    .NormalCommit        (NormalCommit_M),
    .mstatus             (mstatus),
    .InterruptRequest    (InterruptRequest),
    .RedirectPending     (RedirectPending_M),
    .PrivilegeFlush      (PrivilegeFlush),
    .RedirectValid       (PrivilegeRedirect),
    .RedirectPC          (PrivilegePC),
    .WFIStall            (WFIStall),

    // Access faults at the M-stage commit boundary
    .FetchFaultValid      (Priv_M.fetch_fault),
    .FetchFaultCause      (5'd1),
    .FetchFaultTval       (PC_M),
    .DataFaultValid       (DataPMPFault_M),
    .DataFaultCause       (StoreReq_M ? 5'd7 : 5'd5),
    .DataFaultTval        (ALUResult_M),

    // Physical addresses before ROM or data memory indexing
    .FetchRequest         (FetchRequest_F),
    .FetchPA              ({2'b00, PC_F}),
    .FetchPMPFault        (FetchPMPFault_F),
    .DataRead             (LoadReq_M),
    .DataWrite            (StoreReq_M),
    .DataPA               ({2'b00, ALUResult_M}),
    .DataSize             (funct3_M[1:0]),
    .DataPMPFault         (DataPMPFault_M),

    // External interrupts, timer and page-table walker
    .MSIP(1'b0), .MTIP(1'b0), .MEIP(1'b0), .SEIP(1'b0), .mtime(64'b0),
    .WalkRead(1'b0), .WalkWrite(1'b0), .WalkPA(34'b0), .WalkPMPFault(),
    .CSRReadEn(), .Retire(), .TrapEnter(), .TrapFlush(), .Current_mode(),
    .satp(), .SatpMode(), .SatpPPN(), .SFENCE_VMACommit(), .pmpcfg(), .pmpaddr(), .mseccfg()
);

//result of the instruction in Execute (FPU results are written later by the FPU itself)
always_comb begin
    if      (FMvXW_E) ExResult_E = FwdFA_E;         //fmv.x.w: copy the bits of f[rs1]
    else if (FMvWX_E) ExResult_E = FwdA_E;          //fmv.w.x: copy the bits of x[rs1]
    else if (MduOp_E) ExResult_E = MduResult_E;
    else              ExResult_E = ALUResult_E;
end

branch_logic bl (
    .Branch (Branch_E),
    .Jump   (Jump_E),
    .Jalr   (Jalr_E),
    .funct3 (funct3_E),
    .Z      (Z),
    .N      (N),
    .C      (C),
    .V      (V),
    .PCsrc  (PCSrc_E)
);

assign PCTarget_E = PC_E + ImmExt_E;    //branch and jal target

//check the prediction once, in the cycle a real instruction leaves Execute
assign ResolveValid_E = Valid_E && !Stall_E && !RedirectPending_M &&
                        !Priv_E.fetch_fault && !Misaligned_E && !Illegal_E;

gshare_unit bp (
    .clk            (clk),
    .rst            (rst),
    .Pc_F           (PC_F),
    .ResolveValid_E (ResolveValid_E),
    .Branch_E       (Branch_E),
    .Jump_E         (Jump_E),
    .Jalr_E         (Jalr_E),
    .PcSrc_E        (PCSrc_E),
    .Pc_E           (PC_E),
    .PcTarget_E     (PCTarget_E),
    .AluResult_E    (ALUResult_E),      //jalr target
    .PHT_Index_E    (PHT_Index_E),
    .PredNextPc_E   (PredNextPc_E),
    .PHT_Index_F    (PHT_Index_F),
    .GshareTaken_F  (),
    .BTBHit_F       (),
    .BTBTarget_F    (),
    .PredTaken_F    (),
    .PredNextPc_F   (PredNextPc_F),
    .ActualTaken_E  (),
    .ActualNextPc_E (ActualNextPc_E),
    .Redirect_E     (Redirect_E)
);

pipe_EM reg_EM (
    .clk         (clk),
    .rst         (rst),
    .en          (~Stall_M),
    .clr         (PrivilegeFlush),
    .ALUResult_E (ExResult_E),
    .WriteData_E (FStore_E ? FwdFB_E : FwdB_E),     //fsw stores an f register
    .PCPlus4_E   (PCPlus4_E),
    .Rd_E        (Rd_E),
    .funct3_E    (funct3_E),
    .RegWrite_E  (RegWrite_E),
    .ResultSrc_E (ResultSrc_E),
    .MemWrite_E  (MemWrite_E),
    .ALUResult_M (ALUResult_M),
    .WriteData_M (WriteData_M),
    .PCPlus4_M   (PCPlus4_M),
    .Rd_M        (Rd_M),
    .funct3_M    (funct3_M),
    .RegWrite_M  (RegWrite_M),
    .ResultSrc_M (ResultSrc_M),
    .MemWrite_M  (MemWrite_M)
);

pipe_fp_bit reg_fp_EM (
    .clk (clk),
    .rst (rst),
    .en  (~Stall_M),
    .clr (PrivilegeFlush),
    .d   (FRegWrite_E),
    .q   (FRegWrite_M)
);

// Check the original load or store before enabling either memory path
assign LoadReq_M  = Valid_M && !rst && (ResultSrc_M == 2'b01);
assign StoreReq_M = Valid_M && !rst && MemWrite_M;
assign MemReadAllowed_M  = LoadReq_M  && !DataPMPFault_M && !RedirectPending_M;
assign MemWriteAllowed_M = StoreReq_M && !DataPMPFault_M && !RedirectPending_M;

generate
    if (DATA_CACHE) begin : g_cache
        tw4_cache_top dcache (
            .clk       (clk),
            .rst       (rst),
            .ALUResult (ALUResult_M),
            .WriteData (WriteData_M),
            .funct3    (funct3_M),
            .MemRead   (MemReadAllowed_M),
            .MemWrite  (MemWriteAllowed_M),
            .LoadData  (ReadData_M),
            .Stall     (CacheStall)
        );
    end else begin : g_no_cache
        data_mem dmem (
            .clk       (clk),
            .rst       (rst),
            .ALUResult (ALUResult_M),
            .WriteData (WriteData_M),
            .funct3    (funct3_M),
            .MemRead   (MemReadAllowed_M),
            .MemWrite  (MemWriteAllowed_M),
            .LoadData  (ReadData_M),
            .Stall     (CacheStall)
        );
    end
endgenerate

// Capture the old CSR and its write enable on the same edge as the CSR update
assign WritebackData_M = Priv_M.csr_valid ? CSRResult_M : ALUResult_M;
assign WritebackEn_M = Priv_M.csr_valid ? CSRRegWriteEn_M : (NormalCommit_M && RegWrite_M);
// A CSR flushes younger consumers. They read its registered W result after refetch.
assign ForwardData_M = (ResultSrc_M == 2'b10) ? PCPlus4_M : ALUResult_M;

// Keep W available for forwarding while a stall holds its register
always_ff @(posedge clk)
    NewWriteback_W <= !rst && !Stall_W;

pipe_MW reg_MW (
    .clk         (clk),
    .rst         (rst),
    .en          (~Stall_W),
    .clr         (1'b0),
    .ALUResult_M (WritebackData_M),
    .ReadData_M  (ReadData_M),
    .PCPlus4_M   (PCPlus4_M),
    .Rd_M        (Rd_M),
    .RegWrite_M  (WritebackEn_M),
    .ResultSrc_M (ResultSrc_M),
    .ALUResult_W (ALUResult_W),
    .ReadData_W  (ReadData_W),
    .PCPlus4_W   (PCPlus4_W),
    .Rd_W        (Rd_W),
    .RegWrite_W  (RegWrite_W),
    .ResultSrc_W (ResultSrc_W)
);

pipe_fp_bit reg_fp_MW (
    .clk (clk),
    .rst (rst),
    .en  (~Stall_W),
    .clr (1'b0),
    .d   (FRegWrite_M && NormalCommit_M),
    .q   (FRegWrite_W)
);

//Writeback
resultmux rmux (
    .ResultSrc (ResultSrc_W),
    .ALUResult (ALUResult_W),
    .LoadData  (ReadData_W),
    .PCPlus4   (PCPlus4_W),
    .result    (Result_W)
);

//Hazard unit
hazard_unit hu (
    .opcode_d    (CtrlOp_D),          //flw/fsw use x[rs1] like lw/sw
    .rs1_d       (Instr_D[19:15]),
    .rs2_d       (Instr_D[24:20]),
    .rs1_e       (Rs1_E),
    .rs2_e       (Rs2_E),
    .rd_e        (Rd_E),
    .rd_m        (Rd_M),
    .rd_w        (Rd_W),
    .RegWrite_M  (RegWrite_M),
    .RegWrite_W  (RegWrite_W),
    .ResultSrc_E (ResultSrc_E),
    .Redirect_E  (Redirect_E),         //wrong prediction: flush Fetch and Decode
    .CacheStall  (CacheStall || MduStall || FpuIssueStall || WaitForFP_M),
    .FpDecodeStall (FpDecodeStall || MemoryWait_D),
    .SystemUsesRs1_D (SystemUsesRs1_D),
    .SystemUsesRs2_D (SystemUsesRs2_D),
    .ForwardA_E  (ForwardA_E),
    .ForwardB_E  (ForwardB_E),
    .Stall_F     (Stall_F),
    .Stall_D     (Stall_D),
    .Stall_E     (Stall_E),
    .Stall_M     (Stall_M),
    .Stall_W     (Stall_W),
    .Flush_D     (Flush_D),
    .Flush_E     (Flush_E)
);

fp_hazard fphu (
    .Rs1_E         (Rs1_E),
    .Rs2_E         (Rs2_E),
    .Rs3_E         (Rs3_E),
    .Rd_M          (Rd_M),
    .Rd_W          (Rd_W),
    .FRegWrite_M   (FRegWrite_M),
    .FRegWrite_W   (FRegWrite_W),
    .FForwardA_E   (FForwardA_E),
    .FForwardB_E   (FForwardB_E),
    .FForwardC_E   (FForwardC_E),
    .Rd_E          (Rd_E),
    .ResultSrc_E   (ResultSrc_E),
    .RegWrite_E    (RegWrite_E),
    .FRegWrite_E   (FRegWrite_E),
    .FpuOp_E       (FpuOp_E),
    .FpuIntDest_E  (FpuIntDest_E),
    .RegWrite_M    (RegWrite_M),
    .RegWrite_W    (RegWrite_W),
    .FpuOp_D       (FpuOp_D),
    .FpuIntDest_D  (FpuIntDest_D),
    .Op_D          (CtrlOp_D),
    .Rs1_D         (Instr_D[19:15]),
    .Rs2_D         (Instr_D[24:20]),
    .Rs3_D         (Instr_D[31:27]),
    .Rd_D          (Instr_D[11:7]),
    .FUsesRs1_D    (FUsesRs1_D),
    .FUsesRs2_D    (FUsesRs2_D),
    .FUsesRs3_D    (FUsesRs3_D),
    .IntUsesRs1_D  (IntUsesRs1_D),
    .WritesX_D     (XDest_D),
    .WritesF_D     (FRegWrite_D),
    .CsrOp_D       (CSRValid_D),
    .FpPending     (FpPending),
    .IntPending    (IntPending),
    .FpuBusy       (FpuBusy),
    .FpDecodeStall (FpDecodeStall)
);

endmodule
