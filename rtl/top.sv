module top
import fpu_pkg::*;
#(
    parameter WIDTH      = 32,
    parameter DATA_CACHE = 1,       //1 = tw4_cache_top in Memory, 0 = data_mem (no cache, never stalls)
    parameter USE_SDRAM  = 0        //1 = sdram_ctrl (board), 0 = tw4_main_memory (sim)
)(
    input  logic             clk,
    input  logic             rst,
    input  logic             trigger,   //starts the F1 light sequence, required by the official testbench
    output logic [WIDTH-1:0] a0,
    //uart pins (16550 at 0x10000000)
    output logic             uart_tx,
    input  logic             uart_rx,
    //sdram pins, only used when USE_SDRAM = 1
    output logic             DRAM_CKE, DRAM_CS_N, DRAM_RAS_N, DRAM_CAS_N, DRAM_WE_N,
    output logic [1:0]       DRAM_BA,
    output logic [12:0]      DRAM_ADDR,
    output logic [1:0]       DRAM_DQM,
    output logic [15:0]      DRAM_DQ_OUT,
    output logic             DRAM_DQ_OE,
    input  logic [15:0]      DRAM_DQ_IN
);

//Fetch
logic [WIDTH-1:0] PC_F, Instr_F, PCPlus4_F;
//i-cache to memory
logic             IMemReq, IMemReady;
logic [WIDTH-1:0] IMemAddr, IMemRData;
logic [WIDTH-1:0] ICInstr_F;    //RAM word after the i-cache
//branch prediction (Honglin's gshare predictor + branch target buffer)
logic [WIDTH-1:0] PredNextPc_F, PredNextPc_D, PredNextPc_E, ActualNextPc_E;
logic [4:0]       PHT_Index_F, PHT_Index_D, PHT_Index_E;
logic             Valid_D, Valid_E, ResolveValid_E, Redirect_E, BpRedirect_E;

//Decode
logic [WIDTH-1:0] PC_D, Instr_D, PCPlus4_D;
logic [WIDTH-1:0] RD1_D, RD2_D, ImmExt_D;
logic             RegWrite_D, MemWrite_D, Jump_D, Branch_D, Jalr_D, ALUSrcB_D;
logic [1:0]       ResultSrc_D, ALUSrcA_D;
logic [3:0]       ALUCtrl_D;
logic [2:0]       ImmSrc_D;
logic             FenceI_D; //zifencei
logic             MduOp_D;          //multiply/divide (RV32M)
//RV32F (floating point)
logic [6:0]       CtrlOp_D;         //opcode for control_unit (flw/fsw look like lw/sw)
logic             CuRegWrite_D;     //control_unit's RegWrite, before the FP changes
logic [WIDTH-1:0] FRD1_D, FRD2_D, FRD3_D;
logic             FpuOp_D, FpuMod_D, FpuIntA_D, FRegWrite_D, IntWrite_D, FLoad_D, FStore_D, FMvXW_D, FMvWX_D, CsrOp_D;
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
logic             FenceI_E; //zifencei
logic             MduOp_E, MduStall;
logic [WIDTH-1:0] MduResult_E, ExResult_E;   //ExResult_E = ALU, MDU, FPU or CSR result, goes on to Memory
logic [WIDTH-1:0] FRD1_E, FRD2_E, FRD3_E, FwdFA_E, FwdFB_E, FwdFC_E, FpuOpA_E, CsrRData_E;
logic [4:0]       Rs3_E;
logic             FpuOp_E, FpuMod_E, FpuIntA_E, FRegWrite_E, FStore_E, FMvXW_E, FMvWX_E, CsrOp_E, FpuIntDest_E, FlagsValid;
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
logic             ICacheFlush, ICacheFlushDone, ICacheMiss;   //zifencei

// extension A (atomic)
logic             LR_D, SC_D, AMO_D, LR_E, SC_E, AMO_E, LR_M, SC_M, AMO_M;
logic [4:0]       funct5_E, funct5_M;
logic [WIDTH-1:0] OldVal_M, NewVal_M, CacheWD_M, MemResult_M;
//memory-mapped devices: 0x1xxxxxxx goes to the uart, not the cache
logic             IsMmio_M;
logic [WIDTH-1:0] CacheLoad_M, UartRData_M;
logic             AmoWE_M, ScPass_M, CacheWE_M, AmoStall, MemStall;

assign MemStall = CacheStall | AmoStall;    //hazard unit stalls the pipeline for cache misses and AMOs

//Fetch
ifu ifu (
    .clk            (clk),
    .rst            (rst),
    .StallF         (Stall_F),
    .Redirect_E     (Redirect_E),       //Execute found a wrong prediction
    .PredNextPc_F   (PredNextPc_F),     //otherwise follow the predictor
    .ActualNextPc_E (ActualNextPc_E),
    .PC             (PC_F),
    .instr          (Instr_F),
    .PCPlus4        (PCPlus4_F),
    .RamInstr       (ICInstr_F)
);

//i-cache, fence.i invalidates it
assign ICacheFlush = FenceI_E;

icache icache (
    .clk       (clk),
    .rst       (rst),
    .PC        (PC_F),
    .MemReq    (IMemReq),
    .MemAddr   (IMemAddr),
    .MemReady  (IMemReady),
    .MemRData  (IMemRData),
    .Instr     (ICInstr_F),
    .Miss      (ICacheMiss),
    .Flush     (ICacheFlush),
    .FlushDone (ICacheFlushDone)
);

pipe_FD reg_FD (
    .clk       (clk),
    .rst       (rst),
    .en        (~Stall_D),
    .clr       (Flush_D),
    .Instr_F   (Instr_F),
    .PC_F      (PC_F),
    .PCPlus4_F (PCPlus4_F),
    .PredNextPc_F (PredNextPc_F),
    .PHT_Index_F  (PHT_Index_F),
    .Valid_F      (1'b1),          //anything fetched is real; a flush (clr) turns it into a bubble
    .Instr_D   (Instr_D),
    .PC_D      (PC_D),
    .PCPlus4_D (PCPlus4_D),
    .PredNextPc_D (PredNextPc_D),
    .PHT_Index_D  (PHT_Index_D),
    .Valid_D      (Valid_D)
);

//Decode
control_unit cu (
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
    .FenceI    (FenceI_D),
  
    // extension A (atomic)
    .funct5    (Instr_D[31:27]),
    .lr        (LR_D),
    .sc        (SC_D),
    .amo       (AMO_D)
);

regfile rf (
    .clk   (clk),
    .addr1 (Instr_D[19:15]),
    .addr2 (Instr_D[24:20]),
    .addr3 (Rd_W),
    .WEN3  (RegWrite_W),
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
    .CsrOp      (CsrOp_D),
    .FUsesRs1   (FUsesRs1_D),
    .FUsesRs2   (FUsesRs2_D),
    .FUsesRs3   (FUsesRs3_D),
    .IntUsesRs1 (IntUsesRs1_D)
);

//which register file the result goes to: flw writes an f register, feq/fclass/fcvt.w.s/fmv.x.w/CSR write x[rd]
assign XDest_D      = (CuRegWrite_D && !FLoad_D) || IntWrite_D;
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
    .WEN4  (FRegWrite_W),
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
    .clr         (Flush_E),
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
    .FenceI_D    (FenceI_D),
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
    .FenceI_E    (FenceI_E),
  
    //extension A (atomic)
    .funct5_D    (Instr_D[31:27]),
    .LR_D        (LR_D),
    .SC_D        (SC_D),
    .AMO_D       (AMO_D),
    .funct5_E    (funct5_E),
    .LR_E        (LR_E),
    .SC_E        (SC_E),
    .AMO_E       (AMO_E),
    .MduOp_E     (MduOp_E),
    .PredNextPc_E (PredNextPc_E),
    .PHT_Index_E  (PHT_Index_E),
    .Valid_E      (Valid_E)
);

pipe_fp_DE reg_fp_DE (
    .clk         (clk),
    .rst         (rst),
    .en          (~Stall_E),
    .clr         (Flush_E),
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
    .CsrOp_D     (CsrOp_D),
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
    .CsrOp_E     (CsrOp_E),
    .FpuIntDest_E (FpuIntDest_E)
);

//Execute
fwdmux fwdA (
    .Forward     (ForwardA_E),
    .RD_E        (RD1_E),
    .Result_W    (Result_W),
    .ALUResult_M (ALUResult_M),
    .Out         (FwdA_E)
);

fwdmux fwdB (
    .Forward     (ForwardB_E),
    .RD_E        (RD2_E),
    .Result_W    (Result_W),
    .ALUResult_M (ALUResult_M),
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
    .MduOp_E     (MduOp_E),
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
    .FpuOp_E       (FpuOp_E),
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

fp_csr csr (
    .clk        (clk),
    .rst        (rst),
    .CsrOp_E    (CsrOp_E),
    .funct3_E   (funct3_E),
    .Addr_E     (ImmExt_E[11:0]),
    .Rs1Val_E   (FwdA_E),
    .Zimm_E     (Rs1_E),
    .Stall_E    (Stall_E),
    .FlagsValid (FlagsValid),
    .Flags      (Flags),
    .CsrRData_E (CsrRData_E),
    .frm        (frm)
);

//result of the instruction in Execute (FPU results are written later by the FPU itself)
always_comb begin
    if      (CsrOp_E) ExResult_E = CsrRData_E;
    else if (FMvXW_E) ExResult_E = FwdFA_E;         //fmv.x.w: copy the bits of f[rs1]
    else if (FMvWX_E) ExResult_E = FwdA_E;          //fmv.w.x: copy the bits of x[rs1]
    else if (MduOp_E) ExResult_E = MduResult_E;
    else              ExResult_E = ALUResult_E;
end

branch_logic bl (
    .Branch (Branch_E),
    .Jump   (Jump_E || FenceI_E), //fence.i redirects like a jump
    .Jalr   (Jalr_E),
    .funct3 (funct3_E),
    .Z      (Z),
    .N      (N),
    .C      (C),
    .V      (V),
    .PCsrc  (PCSrc_E)
);

assign PCTarget_E = FenceI_E ? PCPlus4_E : PC_E + ImmExt_E;    //branch and jal target, fence.i refetches PC+4

//check the prediction once, in the cycle a real instruction leaves Execute
assign ResolveValid_E = Valid_E && !Stall_E;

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
    .Redirect_E     (BpRedirect_E)
);

//fence.i must always refetch what comes after it, even if the predictor guessed PC+4 correctly
assign Redirect_E = BpRedirect_E || (ResolveValid_E && FenceI_E);

pipe_EM reg_EM (
    .clk         (clk),
    .rst         (rst),
    .en          (~Stall_M),
    .clr         (1'b0),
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
    .MemWrite_M  (MemWrite_M),

    //extension A (atomic)
    .funct5_E    (funct5_E),
    .LR_E        (LR_E),
    .SC_E        (SC_E),
    .AMO_E       (AMO_E),
    .funct5_M    (funct5_M),
    .LR_M        (LR_M),
    .SC_M        (SC_M),
    .AMO_M       (AMO_M)
);

pipe_fp_bit reg_fp_EM (
    .clk (clk),
    .rst (rst),
    .en  (~Stall_M),
    .clr (1'b0),
    .d   (FRegWrite_E),
    .q   (FRegWrite_M)
);

//Memory

//d-cache -> arbiter -> memory
logic             DMemReq, DMemWr, DMemReady, MemReq, MemWr, MemReady;
logic [WIDTH-1:0] DMemAddr, DMemWData, MemAddr, MemWData, MemRData, MemRDataRaw;
logic [3:0]       DMemByteEn, MemByteEn;

generate
    if (DATA_CACHE) begin : g_cache
        tw4_cache_top dcache (
            .clk       (clk),
            .rst       (rst),
            .ALUResult (ALUResult_M),
            .WriteData (CacheWD_M),    //extension A (store, AMO new value or SC data)
            .funct3    (funct3_M),
            .MemRead   (((ResultSrc_M == 2'b01) | AMO_M | LR_M) & !IsMmio_M),  //loads, AMO and LR read the cache
            .MemWrite  (CacheWE_M & !IsMmio_M),   //extension A (store, AMO write or SC pass)
            .LoadData  (CacheLoad_M),
            .Stall     (CacheStall),
            .MemReq    (DMemReq),
            .MemWr     (DMemWr),
            .MemAddr   (DMemAddr),
            .MemWData  (DMemWData),
            .MemByteEn (DMemByteEn),
            .MemReady  (DMemReady),
            .MemRData  (MemRData)
        );

        //d and i share one memory, d first
        mem_arbiter arb (
            .clk(clk), .rst(rst),
            .DReq(DMemReq), .DWr(DMemWr), .DAddr(DMemAddr), .DWData(DMemWData),
            .DByteEn(DMemByteEn), .DReady(DMemReady),
            .IReq(IMemReq), .IAddr(IMemAddr), .IReady(IMemReady),
            .PReq(1'b0), .PAddr('0), .PReady(),     //walker later
            .RData(MemRData),
            .MemReq(MemReq), .MemWr(MemWr), .MemAddr(MemAddr), .MemWData(MemWData),
            .MemByteEn(MemByteEn), .MemReady(MemReady), .MemRData(MemRDataRaw)
        );

        if (USE_SDRAM) begin : g_sdram
            //board: 64 MB sdram
            sdram_ctrl sdram (
                .clk(clk), .rst(rst),
                .MemReq(MemReq), .MemWr(MemWr), .MemAddr(MemAddr), .MemWData(MemWData),
                .MemByteEn(MemByteEn), .MemReady(MemReady), .MemRData(MemRDataRaw),
                .InitDone(),
                .Cke(DRAM_CKE), .CsN(DRAM_CS_N), .RasN(DRAM_RAS_N), .CasN(DRAM_CAS_N), .WeN(DRAM_WE_N),
                .Ba(DRAM_BA), .A(DRAM_ADDR), .Dqm(DRAM_DQM),
                .DqOut(DRAM_DQ_OUT), .DqOe(DRAM_DQ_OE), .DqIn(DRAM_DQ_IN)
            );
        end else begin : g_sim_mem
            //sim memory
            tw4_main_memory mem (
                .clk(clk), .MemReq(MemReq), .MemWr(MemWr), .MemWData(MemWData),
                .MemByteEn(MemByteEn), .MemAddr(MemAddr), .MemReady(MemReady),
                .MemRData(MemRDataRaw), .IAddr('0), .IData()
            );
        end
        assign IMemRData = MemRData;

    end else begin : g_no_cache
        data_mem dmem (
            .clk       (clk),
            .rst       (rst),
            .ALUResult (ALUResult_M),
            .WriteData (CacheWD_M),       //extension A (store, AMO new value or SC data)
            .funct3    (funct3_M),
            .MemRead   (((ResultSrc_M == 2'b01) | AMO_M | LR_M) & !IsMmio_M),  //loads, AMO and LR read the cache
            .MemWrite  (CacheWE_M & !IsMmio_M),       //extension A (store, AMO write or SC pass)
            .LoadData  (CacheLoad_M),
            .Stall     (CacheStall),
            .IAddr     (IMemAddr),
            .IData     (IMemRData)
        );

        //no d-cache: i-cache reads data_mem, 1 cycle per word
        always_ff @(posedge clk) begin
            if (rst) IMemReady <= 1'b0;
            else     IMemReady <= IMemReq && !IMemReady;
        end
    end
endgenerate

//sdram pins idle when there is no sdram_ctrl
generate
    if (!(DATA_CACHE && USE_SDRAM)) begin : g_no_sdram
        assign {DRAM_CKE, DRAM_CS_N, DRAM_RAS_N, DRAM_CAS_N, DRAM_WE_N} = 5'b01111;
        assign DRAM_BA = '0;  assign DRAM_ADDR = '0;  assign DRAM_DQM = 2'b11;
        assign DRAM_DQ_OUT = '0;  assign DRAM_DQ_OE = 1'b0;
    end
endgenerate

//uart (Ginger's 16550, rtl/uart) at 0x10000000, registers 4 bytes apart, use lw/sw
//the access happens on the cycle the instruction leaves Memory, so a stalled store
//isn't sent twice and a stalled load of RBR doesn't pop the byte early
assign IsMmio_M = (ALUResult_M[31:28] == 4'h1);

uart_top uart0 (
    .clk_i   (clk),
    .rst_i   (rst),
    .wr_en_i (IsMmio_M && MemWrite_M && !Stall_M),
    .rd_en_i (IsMmio_M && (ResultSrc_M == 2'b01) && !Stall_M),
    .addr_i  (ALUResult_M[4:0]),
    .wdata_i (WriteData_M),
    .rx_i    (uart_rx),
    .irq_o   (),                    //no interrupt controller yet
    .tx_o    (uart_tx),
    .rdata_o (UartRData_M)
);

assign ReadData_M = IsMmio_M ? UartRData_M : CacheLoad_M;

pipe_MW reg_MW (
    .clk         (clk),
    .rst         (rst),
    .en          (~Stall_W),
    .clr         (1'b0),
    .ALUResult_M (ALUResult_M),
    .ReadData_M  (MemResult_M),     //extension A: load, AMO old value or SC result
    .PCPlus4_M   (PCPlus4_M),
    .Rd_M        (Rd_M),
    .RegWrite_M  (RegWrite_M),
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
    .d   (FRegWrite_M),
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
    .AmoStall    (AmoStall),
    .CacheStall  (CacheStall | MduStall | FpuIssueStall),     //busy MDU, or the FPU unit needed is busy: hold the whole pipeline
    .FpDecodeStall (FpDecodeStall),
    .FenceI_E    (FenceI_E),
    .ICacheFlushDone(ICacheFlushDone),
    .ICacheMiss  (ICacheMiss),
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

//extension A (atomic)
amo_fsm fsm (
    .clk         (clk),
    .rst         (rst),
    .amo         (AMO_M),
    .rd_data     (ReadData_M),
    .stall       (AmoStall),
    .amo_we      (AmoWE_M),
    .old_val     (OldVal_M),
    .cache_stall (CacheStall)
);

lrsc resv (
    .clk     (clk),
    .rst     (rst),
    .stall   (MemStall),
    .lr      (LR_M),
    .sc      (SC_M),
    .we      (MemWrite_M | AmoWE_M),
    .addr    (ALUResult_M),
    .sc_pass (ScPass_M)
);

amo_alu aalu (
    .old_val (OldVal_M),
    .rs2     (WriteData_M),
    .funct5  (funct5_M),
    .new_val (NewVal_M)
);

amo_mux amux (
    .mem_write (MemWrite_M),
    .amo       (AMO_M),
    .sc        (SC_M),
    .sc_pass   (ScPass_M),
    .amo_we    (AmoWE_M),
    .rs2       (WriteData_M),
    .new_val   (NewVal_M),
    .old_val   (OldVal_M),
    .rd_data   (ReadData_M),
    .wr_en     (CacheWE_M),
    .wr_data   (CacheWD_M),
    .result    (MemResult_M)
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
    .CsrOp_D       (CsrOp_D),
    .FpPending     (FpPending),
    .IntPending    (IntPending),
    .FpuBusy       (FpuBusy),
    .FpDecodeStall (FpDecodeStall)
);

endmodule
