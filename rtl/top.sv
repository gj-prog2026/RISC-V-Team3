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

    //board C peripherals
    output logic             spi_cs_n,  // chip select (pulled to 0 to initiate comms)
    output logic             spi_sclk,  // seial clock

    output logic             spi_mosi,  // master out, slave in (bits from fpga to sensor)
    input  logic             spi_miso,  // bits back from sensor to fpga
    
    output logic [9:0]       ledr,      // the led lights (red)
    input  logic [9:0]       sw,        // the 10 switches
    input  logic [1:0]       key,       // the 2 push buttons
    output logic [7:0]       hex0, hex1, hex2, hex3, hex4, hex5,    // the 6 7-segment displays on DE10-Lite
    output logic             wdt_timeout,
    output logic             pwm_out,       // servo PWM signal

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

//privilege (Honglin's privilege_unit, rtl/privilege_mode): CSRs, traps, interrupts and PMP
//Memory is the commit point (as in Honglin's rtl/test_intergral): the instruction there commits or traps
logic [WIDTH-1:0] Instr_E, Instr_M, RS1Data_M, PC_M;
logic             Valid_M, Illegal_E, Illegal_M;
logic             FpInstr_E, FpInstr_M, FpDirty_E, FpDirty_M, FpuIssue_E;   //floating point at the commit point
logic [WIDTH-1:0] CSRResult_M, PrivilegePC;
logic             CSRRegWriteEn_M, PrivilegeFlush, PrivilegeRedirect, RedirectPending_M, TrapEnter_M;
logic             WFIStall, InterruptRequest, StopFetch, InterruptBoundary;
//SYSTEM instruction in Memory
logic             CsrValid_M, CsrImm_M, CsrRead_M, CsrWrite_M, CsrRd_M;
logic [11:0]      CsrAddr_M;
logic [1:0]       CsrOp_M;
logic             Ecall_M, Ebreak_M, Mret_M, Sret_M, Wfi_M, Sfence_M, IllegalSystem_M;
//loads/stores in Memory: a misaligned access is found before it starts
logic             LoadReq_M, StoreReq_M, DataMisaligned_M, MemKill_M;
logic             LoadM_M, AMOM_M, LRM_M, SCM_M;   //memory controls after MemKill_M
//clint (Honglin's, 0x02000000)
logic             IsClint_M, IsUart_M, Msip, Mtip;
logic [63:0]      MTime;
logic [WIDTH-1:0] ClintRData_M;
//plic (Honglin's, 0x0C000000): the uart's interrupt line to MEIP/SEIP
logic             IsPlic_M, UartIrq, Meip, Seip;
logic [WIDTH-1:0] PlicRData_M;
//what pipe_MW gets: a committing csr instruction writes its old csr value to rd
logic             RegWriteMW;
logic [1:0]       ResultSrcMW;
logic [WIDTH-1:0] ALUResultMW;

//mmu (Ginger's, rtl/mmu): Sv32 translation for fetch (PC_F) and loads/stores (ALUResult_M)
//with satp off or in M-mode it passes addresses straight through, so the pa equals the va
logic [33:0]      FetchPA34_F, DataPA34_M;
logic [WIDTH-1:0] FetchPA_F, DataPA_M;
logic             MmuFetchFault, MmuFetchStall, MmuDataFault, MmuDataStall;
logic [4:0]       MmuFetchCause, MmuDataCause;

// signals carrying outputs of PMP checker (i.e. whether the mem access is allowed or blocked -> raise access-fault trap)
// privilege_unit holds CSR (pmpcfg, pmpaddr, mseccfg) and 3 pmp_access_checker (fetches, load/store, page-table walks)
// the checker checks 16 entries at the same time. 1st entry whose range contains the target addr wins
// if no matches -> M-mode is allowed (if L bit clear) and S/U-mode denied
logic             FetchPMPFault_F;  // F stage: 1: PMP denies executing instr at the fetch addr
logic             DataPMPRaw_M;     // M stage: data checker's output (fault or ok) for load/store addr (can be wrong if mid travel in mmu)
logic             DataPMPFault_M;  // M stage: real data fault -> can block access this cycle or raise a trap

logic             FetchFault_D, FetchFault_E, FetchFault_M;   //a fetch page/access fault travels with its instruction
logic [4:0]       FetchCause_D, FetchCause_E, FetchCause_M;
logic             PtwReq, PtwReady, PtwRValid;
logic             NcPtwReady, PtwReadyCache;
logic [33:0]      PtwAddr34;
logic [WIDTH-1:0] PtwRData;
logic             SatpMode, SfenceCommit;
logic [21:0]      SatpPPN;
logic [WIDTH-1:0] Mstatus;
logic [1:0]       CurrentMode;
logic             MmuKill, MmuSfence;   //registered: a direct path would loop through the walker's fault outputs
assign FetchPA_F = FetchPA34_F[31:0];
assign DataPA_M  = DataPA34_M[31:0];

assign PC_M = PCPlus4_M - 32'd4;
//an interrupt drains the pipeline: stop fetching until D, E and M are empty, then trap at PC_F
assign StopFetch = WFIStall || InterruptRequest;
assign InterruptBoundary = !Valid_D && !Valid_E && !Valid_M;

assign MemStall = CacheStall | AmoStall;    //hazard unit stalls the pipeline for cache misses and AMOs

//Fetch
ifu ifu (
    .clk            (clk),
    .rst            (rst),
    .StallF         ((Stall_F || StopFetch) && !PrivilegeRedirect && !Redirect_E),
    .Redirect_E     (PrivilegeRedirect || Redirect_E),     //Memory (trap, return, csr) or Execute (wrong prediction)
    .PredNextPc_F   (PredNextPc_F),     //otherwise follow the predictor
    .ActualNextPc_E (PrivilegeRedirect ? PrivilegePC : ActualNextPc_E),   //Memory is older, so it wins
    .PC             (PC_F),
    .instr          (Instr_F),
    .PCPlus4        (PCPlus4_F),
    .RamInstr       (ICInstr_F),
    .FetchPA        (FetchPA_F)
);

//i-cache, fence.i invalidates it
assign ICacheFlush = FenceI_E;

icache icache (
    .clk       (clk),
    .rst       (rst),
    .PC        (FetchPA_F),     //the i-cache works on physical addresses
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
    .clr       (PrivilegeFlush || Flush_D || (StopFetch && !Stall_D)),
    .Instr_F   ((MmuFetchFault || FetchPMPFault_F) ? 32'h00000013 : Instr_F),   //a faulting fetch becomes a nop that carries the fault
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

//privilege: the raw instruction travels to Memory (decoded again there, and used for mtval)
always_ff @(posedge clk) begin
    if (rst || PrivilegeFlush || Flush_E) begin
        Instr_E <= '0;  FpInstr_E <= 1'b0;  FpDirty_E <= 1'b0;
    end else if (!Stall_E) begin
        Instr_E <= Instr_D;
        FpInstr_E <= FpuOp_D || FLoad_D || FStore_D || FMvXW_D || FMvWX_D;   //needs mstatus.FS on
        FpDirty_E <= FRegWrite_D;                                             //sets mstatus.FS dirty
    end
end

//mmu: a fetch fault rides with its instruction (same enables and clears as pipe_FD / pipe_DE / Memory)
always_ff @(posedge clk) begin
    if (rst || PrivilegeFlush || Flush_D || (StopFetch && !Stall_D)) begin
        FetchFault_D <= 1'b0;  
        FetchCause_D <= '0;
    end else if (!Stall_D) begin
        FetchFault_D <= MmuFetchFault || FetchPMPFault_F;
        FetchCause_D <= MmuFetchFault ? MmuFetchCause : 5'd1;   //check MMU fault first, else output is 1 which means instruction access fault
    end
end
always_ff @(posedge clk) begin
    if (rst || PrivilegeFlush || Flush_E) begin
        FetchFault_E <= 1'b0;  FetchCause_E <= '0;
    end else if (!Stall_E) begin
        FetchFault_E <= FetchFault_D;  FetchCause_E <= FetchCause_D;
    end
end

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
    .clr         (Flush_E || PrivilegeFlush),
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
    .FpuOp_E       (FpuIssue_E),       //privilege: not behind a trap, not illegal, FP enabled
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

//fflags, frm and fcsr now live in the privilege unit's csr file (Honglin's), see below
assign CsrRData_E = '0;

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

//privilege: a non-blocking FPU op can't be undone once issued, so it waits until nothing older will trap
assign FpuIssue_E = FpuOp_E && Valid_E && !Illegal_E && !RedirectPending_M && (Mstatus[14:13] != 2'b00);

//privilege: checks done in Execute, carried to Memory
instruction_check #(.HAS_F(1'b1), .HAS_A(1'b1)) check_instr (
    .Instr              (Instr_E),
    .frm                (frm),
    .IllegalInstruction (Illegal_E)
);

always_ff @(posedge clk) begin
    if (rst || PrivilegeFlush) begin
        Valid_M         <= 1'b0;
        Instr_M         <= '0;
        RS1Data_M       <= '0;
        Illegal_M       <= 1'b0;
        FpInstr_M       <= 1'b0;
        FpDirty_M       <= 1'b0;
        FetchFault_M    <= 1'b0;
        FetchCause_M    <= '0;
    end else if (!Stall_M) begin
        Valid_M         <= Valid_E && !Stall_E;    //fence.i waiting in Execute must not be copied into Memory twice
        Instr_M         <= Instr_E;
        RS1Data_M       <= FwdA_E;
        Illegal_M       <= Illegal_E;
        FpInstr_M       <= FpInstr_E;
        FpDirty_M       <= FpDirty_E;
        FetchFault_M    <= FetchFault_E;
        FetchCause_M    <= FetchCause_E;
    end
end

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
    .clr (PrivilegeFlush),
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
            .ALUResult (DataPA_M),     //physical address from the mmu
            .WriteData (CacheWD_M),    //extension A (store, AMO new value or SC data)
            .funct3    (funct3_M),
            .MemRead   ((LoadM_M | AMOM_M | LRM_M) & !IsMmio_M),  //loads, AMO and LR read the cache
            .MemWrite  (CacheWE_M & !IsMmio_M & !MemKill_M),   //extension A (store, AMO write or SC pass)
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
            .PReq(PtwReq), .PAddr(PtwAddr34[31:0]), .PReady(PtwReadyCache),   //mmu page-table walker
            .RData(MemRData),
            .MemReq(MemReq), .MemWr(MemWr), .MemAddr(MemAddr), .MemWData(MemWData),
            .MemByteEn(MemByteEn), .MemReady(MemReady), .MemRData(MemRDataRaw)
        );

        if (USE_SDRAM) begin : g_sdram
            //board: 64 MB sdram
            sdram_ctrl #(.REF_CYCLES(90)) sdram (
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
            .ALUResult (DataPA_M),        //physical address from the mmu
            .WriteData (CacheWD_M),       //extension A (store, AMO new value or SC data)
            .funct3    (funct3_M),
            .MemRead   ((LoadM_M | AMOM_M | LRM_M) & !IsMmio_M),  //loads, AMO and LR read the cache
            .MemWrite  (CacheWE_M & !IsMmio_M & !MemKill_M),       //extension A (store, AMO write or SC pass)
            .LoadData  (CacheLoad_M),
            .Stall     (CacheStall),
            .IAddr     (PtwReq ? PtwAddr34[31:0] : IMemAddr),   //the walker borrows the fetch port
            .IData     (IMemRData)
        );

        //no d-cache: i-cache (or the page-table walker, first) reads data_mem, 1 cycle per word
        always_ff @(posedge clk) begin
            if (rst) begin
                IMemReady <= 1'b0;
                NcPtwReady <= 1'b0;
            end else begin
                NcPtwReady <= PtwReq && !NcPtwReady;
                IMemReady  <= IMemReq && !IMemReady && !PtwReq;
            end
        end
    end
endgenerate

//page-table walker port: the arbiter with the cache, data_mem's fetch port without it
assign PtwReady = DATA_CACHE ? PtwReadyCache : NcPtwReady;

//sdram pins idle when there is no sdram_ctrl
generate
    if (!(DATA_CACHE && USE_SDRAM)) begin : g_no_sdram
        assign {DRAM_CKE, DRAM_CS_N, DRAM_RAS_N, DRAM_CAS_N, DRAM_WE_N} = 5'b01111;
        assign DRAM_BA = '0;  assign DRAM_ADDR = '0;  assign DRAM_DQM = 2'b11;
        assign DRAM_DQ_OUT = '0;  assign DRAM_DQ_OE = 1'b0;
    end
endgenerate

logic MmioAccess_M;
assign MmioAccess_M = (LoadM_M || (MemWrite_M && !MemKill_M)) && !Stall_M;

//board C peripherals (memory-mapped, 4 KB slot each)
logic   IsSpi_M, IsGpio_M, IsSeg7_M, IsWdt_M, IsPwm_M;
logic [WIDTH-1:0] SpiRData_M, GpioRData_M, Seg7RData_M, WdtRData_M, PwmRData_M;

//uart (Ginger's 16550, rtl/uart) at 0x10000000, registers 4 bytes apart, use lw/sw
//the access happens on the cycle the instruction leaves Memory, so a stalled store
//isn't sent twice and a stalled load of RBR doesn't pop the byte early
assign IsUart_M  = (DataPA_M[31:12] == 20'h10000);
assign IsSpi_M   = (DataPA_M[31:12] == 20'h10001);
assign IsGpio_M  = (DataPA_M[31:12] == 20'h10002);
assign IsSeg7_M  = (DataPA_M[31:12] == 20'h10003);
assign IsPwm_M = (DataPA_M[31:12] == 20'h10005);
assign IsWdt_M   = (DataPA_M[31:12] == 20'h10004);
assign IsClint_M = (DataPA_M[31:16] == 16'h0200);
assign IsPlic_M  = (DataPA_M[31:26] == 6'b000011);
assign IsMmio_M  = IsUart_M || IsClint_M || IsPlic_M || IsSpi_M || IsGpio_M || IsSeg7_M || IsWdt_M || IsPwm_M;

//-------------------------------- Instantiate every peripheral -------------------------------------------//

uart_top uart0 (
    .clk_i   (clk),
    .rst_i   (rst),
    .wr_en_i (IsUart_M && MemWrite_M && !MemKill_M && !Stall_M),
    .rd_en_i (IsUart_M && LoadM_M && !Stall_M),
    .addr_i  (DataPA_M[4:0]),
    .wdata_i (WriteData_M),
    .rx_i    (uart_rx),
    .irq_o   (UartIrq),
    .tx_o    (uart_tx),
    .rdata_o (UartRData_M)
);

//clint (Honglin's) at 0x02000000: msip 0x0000, mtimecmp 0x4000/0x4004, mtime 0xBFF8/0xBFFC, lw/sw only
clint clint0 (
    .clk        (clk),
    .rst        (rst),
    .MMIO_valid (IsClint_M && (LoadM_M || (MemWrite_M && !MemKill_M)) && !Stall_M),
    .MMIO_we    (MemWrite_M),
    .MMIO_size  (funct3_M[1:0]),
    .MMIO_addr  (DataPA_M),
    .MMIO_wdata (WriteData_M),
    .MMIO_rdata (ClintRData_M),
    .MMIO_ready (),
    .MMIO_error (),                 //bad clint accesses are ignored, no access fault yet
    .MSIP       (Msip),
    .MTIP       (Mtip),
    .mtime      (MTime)
);

//plic at 0x0C000000, source 1 = uart: priority 0x4, pending 0x1000, enable 0x2000 (M) 0x2080 (S),
//threshold/claim 0x200000/0x200004 (M) 0x201000/0x201004 (S), lw/sw only
//like the uart, the access happens once, on the cycle the instruction leaves Memory (reading claim claims)
plic plic0 (
    .clk_i      (clk),
    .rst_i      (rst),
    .wr_en_i    (IsPlic_M && MemWrite_M && !MemKill_M && !Stall_M),
    .rd_en_i    (IsPlic_M && LoadM_M && !Stall_M),
    .addr_i     ({6'b0, DataPA_M[25:0]}),
    .wdata_i    (WriteData_M),
    .uart_irq_i (UartIrq),
    .rdata_o    (PlicRData_M),
    .meip_o     (Meip),
    .seip_o     (Seip)
);

//spi master at 0x10001000 (ADXL345 accelerometer, mode 3): +0x0 tx (w), +0x4 rx (r), +0x8 status (r, 1 = busy), +0xC cs (r/w, 1 = selected)
// DIV = 10: sclk = 12.5 MHz / (2 x 10) = 625 kHz (ADXL345 max 5 MHz)
spi_master #(.DIV(10)) spi0 (                 
    .clk        (clk),
    .rst        (rst),
    .mmio_valid (IsSpi_M && MmioAccess_M),   // a real load/store to SPI's 4 KB slot this cycle
    .mmio_we    (MemWrite_M),        // 1 = store (CPU sends a byte / sets cs), 0 = load (CPU reads rx / status / cs)
    .mmio_size  (funct3_M[1:0]),    // access width: 00 byte, 01 half, 10 word; spi only accepts 10 (lw/sw)
    .mmio_addr  (DataPA_M),     // spi uses addr[3:2] to pick the register
    .mmio_wdata (WriteData_M),   // value being stored (sw): the byte to send, or cs
    .mmio_rdata (SpiRData_M),                 
    .mmio_ready (),             // always answers in the same cycle: not needed
    .mmio_error (),                           
    .spi_cs_n   (spi_cs_n),    // top-level pins: chip select out (active low), serial clock out, data out to sensor, data in from sensor
    .spi_sclk   (spi_sclk),                   
    .spi_mosi   (spi_mosi),                       
    .spi_miso   (spi_miso)                    
);

//gpio at 0x10002000: +0x0 LEDs (r/w), +0x4 switches (r), +0x8 keys (r, pressed = 1)
gpio gpio0 (
    .clk        (clk),
    .rst        (rst),
    .mmio_valid (IsGpio_M && MmioAccess_M),  // check if it is accessing GPIO's slot
    .mmio_we    (MemWrite_M),                 // store or load: for GPIOs, store means CPU driving the output and load means CPU reading from peripheral
    .mmio_size  (funct3_M[1:0]),              // number of bytes of load/store: the 2 bits here select the size of the mem access (10: codes for word(32 bit) access)
    .mmio_addr  (DataPA_M),                   // pick the register
    .mmio_wdata (WriteData_M),                // value from sw (store write)
    .mmio_rdata (GpioRData_M),                // value for lw, goes to the read mux
    .mmio_ready (),                          
    .mmio_error (),                           // not wired to a trap yet (like the clint)
    .ledr       (ledr),                       // top-level output pins: led (out) / switches (in) / push buttons (in)
    .sw         (sw),
    .key        (key)
);

//7-segment at 0x10003000: +0x0 value (r/w), 6 hex digits, hex0 = value[3:0] ... hex5 = value[23:20]
seg7 seg0 (
    .clk        (clk),
    .rst        (rst),
    .mmio_valid (IsSeg7_M && MmioAccess_M),  // a real load/store to 7-seg's slot
    .mmio_we    (MemWrite_M),     // 1 = store, 0 = load
    .mmio_size  (funct3_M[1:0]),              
    .mmio_addr  (DataPA_M),      // seg7 has one register at +0x0 (checks addr[3:2] == 0)
    .mmio_wdata (WriteData_M),                
    .mmio_rdata (Seg7RData_M),                
    .mmio_ready (),                           
    .mmio_error (),                           
    .hex0       (hex0),    // top-level pins: active low, bit 7 = decimal point
    .hex1       (hex1),
    .hex2       (hex2),
    .hex3       (hex3),
    .hex4       (hex4),
    .hex5       (hex5)
);

//watchdog at 0x10004000: +0x0 control (r/w), +0x4 timeout (r/w while disabled), +0x8 kick (w, 0xA5A55A5A), +0xC status (r), +0x10 counter (r)
// DEFAULT_TIMEOUT = 25,000,000 cycles = 2 s at 12.5 MHz
watchdog wdt0 ( 
    .clk              (clk),
    .rst              (rst),
    .MMIO_valid       (IsWdt_M && MmioAccess_M),  
    .MMIO_we          (MemWrite_M),   // 1 = store (enable / set timeout / kick), 0 = load (read control / status / counter)
    .MMIO_size        (funct3_M[1:0]),           
    .MMIO_addr        (DataPA_M[11:0]),   // 12-bit port: only the offset inside the slot is passed
    .MMIO_wdata       (WriteData_M),              
    .MMIO_rdata       (WdtRData_M),               
    .MMIO_ready       (),                         
    .MMIO_error       (),                         
    .watchdog_timeout (wdt_timeout)   // top-level pin: goes high on timeout (stays high until rst)
);


//PWM
pwm pwm0 (
    .clk        (clk),
    .rst        (rst),
    .mmio_valid (IsPwm_M && MmioAccess_M),  
    .mmio_we    (MemWrite_M),               
    .mmio_size  (funct3_M[1:0]),     
    .mmio_addr  (DataPA_M),               
    .mmio_wdata (WriteData_M),       
    .mmio_rdata (PwmRData_M),       
    .mmio_ready (),                          
    .mmio_error (),         
    .pwm_out    (pwm_out)
);

assign ReadData_M = IsClint_M ? ClintRData_M :      // go through the check of each peripheral one by one and select i. if none of the peripherals, data read is from cache
                    IsPlic_M  ? PlicRData_M :
                    IsUart_M  ? UartRData_M :
                    IsSpi_M   ? SpiRData_M  :
                    IsGpio_M  ? GpioRData_M :
                    IsSeg7_M  ? Seg7RData_M :
                    IsWdt_M   ? WdtRData_M  :
                    IsPwm_M   ? PwmRData_M  :
                                CacheLoad_M;

//---------------- privilege ----------------
//the access in Memory, checked for alignment before it starts (AMO, LR and SC are word accesses)
assign LoadReq_M  = Valid_M && !rst && ((ResultSrc_M == 2'b01) || LR_M || AMO_M);
assign StoreReq_M = Valid_M && !rst && (MemWrite_M || SC_M || AMO_M);
assign DataMisaligned_M = (LoadReq_M || StoreReq_M) &&
                          ((funct3_M[1:0] == 2'b10 || AMO_M || LR_M || SC_M) ? (ALUResult_M[1:0] != 2'b00) :
                           (funct3_M[1:0] == 2'b01)                          ? ALUResult_M[0] : 1'b0);
//an older redirect (trap, return, csr) or a fault means the access must not happen
assign MemKill_M = RedirectPending_M || MmuDataStall || DataPMPFault_M;
assign LoadM_M   = (ResultSrc_M == 2'b01) && !MemKill_M;
assign AMOM_M    = AMO_M && !MemKill_M;
assign LRM_M     = LR_M && !MemKill_M;
assign SCM_M     = SC_M && !MemKill_M;

assign DataPMPFault_M = DataPMPRaw_M && !MmuDataStall;   // only once the address is real

system_decoder sysdec_M (
    .instr(Instr_M), .IsSystem(), .CSRValid(CsrValid_M), .CSRAddr(CsrAddr_M), .CSROp(CsrOp_M), .CSRImm(CsrImm_M),
    .CSRReadReq(CsrRead_M), .CSRWriteReq(CsrWrite_M), .CSRRegWrite(CsrRd_M),
    .ECALL(Ecall_M), .EBREAK(Ebreak_M), .MRET(Mret_M), .SRET(Sret_M), .WFI(Wfi_M), .SFENCE_VMA(Sfence_M),
    .UsesRs1(), .UsesRs2(), .IllegalSystem(IllegalSystem_M)
);

privilege_unit #(.HAS_M(1'b1), .HAS_F(1'b1), .HAS_A(1'b1)) privilege_inst (
    .clk                 (clk),
    .rst                 (rst),
    .Valid               (Valid_M),
    .PC                  (PC_M),
    .Instr               (Instr_M),
    .RS1Data             (RS1Data_M),
    .CSRValid            (CsrValid_M),
    .CSRAddr             (CsrAddr_M),
    .CSROp               (CsrOp_M),
    .CSRImm              (CsrImm_M),
    .uimm                (Instr_M[19:15]),
    .CSRReadReq          (CsrRead_M),
    .CSRWriteReq         (CsrWrite_M),
    .CSRRegWriteReq      (CsrRd_M),
    .ECALL               (Ecall_M),
    .EBREAK              (Ebreak_M),
    .MRET                (Mret_M),
    .SRET                (Sret_M),
    .WFI                 (Wfi_M),
    .SFENCE_VMA          (Sfence_M),
    .IllegalInstruction  (Illegal_M),
    .IllegalSystem       (IllegalSystem_M),
    .InstrAddrMisaligned (1'b0),            //no compressed instructions: jump targets are always word aligned
    .TargetAddress       (32'b0),
    .TrapReady           (!Stall_M),            //the instruction in Memory moves on this edge
    .InterruptBoundary   (InterruptBoundary),
    .InterruptPC         (PC_F),
    .FPInstruction       (FpInstr_M),
    .FPUStateDirty       (FpDirty_M),
    .FPUFlagsValid       (FlagsValid),       //flags come back from the FPU after the instruction commits
    .FPUFlags            (Flags),
    .frm                 (frm),
    .fflags              (),
    .CSRResult           (CSRResult_M),
    .CSRRegWriteEn       (CSRRegWriteEn_M),
    .CSRReadEn           (),
    .NormalCommit        (),
    .Retire              (),
    .InterruptRequest    (InterruptRequest),
    .RedirectPending     (RedirectPending_M),
    .TrapEnter           (TrapEnter_M),
    .TrapFlush           (),
    .PrivilegeFlush      (PrivilegeFlush),
    .RedirectValid       (PrivilegeRedirect),
    .RedirectPC          (PrivilegePC),
    .WFIStall            (WFIStall),
    //mmu fetch fault (12 page fault, 1 access fault), mtval = the pc
    .FetchFaultValid     (FetchFault_M),
    .FetchFaultCause     (FetchCause_M),
    .FetchFaultTval      (PC_M),
    .FetchRequest  (1'b1),
    .FetchPA       (FetchPA34_F),        // physical address after the MMU, not PC_F
    .FetchPMPFault (FetchPMPFault_F),
    //misaligned (4 load, 6 store/AMO) comes before an mmu fault (13/15 page fault, 5/7 access fault)
    .DataFaultValid (DataMisaligned_M || MmuDataFault || DataPMPFault_M),
    .DataFaultCause (DataMisaligned_M ? (StoreReq_M ? 5'd6 : 5'd4) :
                    MmuDataFault ? MmuDataCause : (StoreReq_M ? 5'd7 : 5'd5)),   // 5 load / 7 store access fault
    .DataFaultTval       (ALUResult_M),
    //added the PMP checks
    .DataRead     (LoadReq_M),
    .DataWrite    (StoreReq_M),
    .DataPA       (DataPA34_M),
    .DataSize     (funct3_M[1:0]),
    .DataPMPFault (DataPMPRaw_M),
    //clint and plic interrupts
    .MSIP(Msip), .MTIP(Mtip), .MEIP(Meip), .SEIP(Seip), .mtime(MTime),
    .WalkRead(1'b0), .WalkWrite(1'b0), .WalkPA(34'b0), .WalkPMPFault(),
    .Current_mode(CurrentMode), .mstatus(Mstatus), .satp(), .SatpMode(SatpMode), .SatpPPN(SatpPPN),
    .SFENCE_VMACommit(SfenceCommit),
    .pmpcfg(), .pmpaddr(), .mseccfg()
);

//---------------- mmu ----------------
mmu_top mmu (
    .clk            (clk),
    .rst            (rst),
    .satp_mode_i    (SatpMode),
    .satp_ppn_i     (SatpPPN),
    .priv_i         (CurrentMode),
    .mprv_i         (Mstatus[17]),
    .mpp_i          (Mstatus[12:11]),
    .sum_i          (Mstatus[18]),
    .mxr_i          (Mstatus[19]),
    .sfence_i       (MmuSfence),
    .kill_i         (MmuKill),                  //a pc redirect abandons a fetch walk for the old pc
    //fetch
    .if_req_i       (!rst && !StopFetch),
    .if_va_i        (PC_F),
    .if_pa_o        (FetchPA34_F),
    .if_fault_o     (MmuFetchFault),
    .if_cause_o     (MmuFetchCause),
    .if_tval_o      (),
    .if_stall_o     (MmuFetchStall),
    //loads and stores (not a misaligned one, that traps first)
    .mem_req_i      ((LoadReq_M || StoreReq_M) && !DataMisaligned_M),
    .mem_va_i       (ALUResult_M),
    .mem_is_store_i (StoreReq_M),
    .mem_pa_o       (DataPA34_M),
    .mem_fault_o    (MmuDataFault),
    .mem_cause_o    (MmuDataCause),
    .mem_tval_o     (),
    .mem_stall_o    (MmuDataStall),
    //walker reads go to memory through the arbiter's third port
    .ptw_mem_req_o    (PtwReq),
    .ptw_mem_addr_o   (PtwAddr34),
    .ptw_mem_ready_i  (PtwReady),
    .ptw_mem_rvalid_i (PtwRValid),
    .ptw_mem_rdata_i  (PtwRData),
    .ptw_mem_err_i    (1'b0)
);

//sfence.vma and redirects reach the mmu one cycle late (combinationally they would loop through the
//walker's fault outputs and the trap logic); the fetch in that cycle is turned into a bubble (hazard unit),
//so it can't use a stale tlb entry or pick up a fault from the walk being abandoned
always_ff @(posedge clk) begin
    if (rst) begin
        MmuKill   <= 1'b0;
        MmuSfence <= 1'b0;
    end else begin
        MmuKill   <= PrivilegeFlush || Redirect_E;
        MmuSfence <= SfenceCommit;
    end
end

//the arbiter gives the walker its word on the same cycle as PReady, the walker expects it one cycle later
always_ff @(posedge clk) begin
    if (rst) PtwRValid <= 1'b0;
    else     PtwRValid <= PtwReady;
    if (PtwReady) PtwRData <= DATA_CACHE ? MemRData : IMemRData;
end

//a committing csr instruction writes the old csr value to rd; a trapping one writes nothing
assign RegWriteMW  = CSRRegWriteEn_M ? 1'b1  : RegWrite_M;
assign ResultSrcMW = CSRRegWriteEn_M ? 2'b00 : ResultSrc_M;
assign ALUResultMW = CSRRegWriteEn_M ? CSRResult_M : ALUResult_M;

pipe_MW reg_MW (
    .clk         (clk),
    .rst         (rst),
    .en          (~Stall_W),
    .clr         (TrapEnter_M && !Stall_W),     //a trapping instruction never writes rd
    .ALUResult_M (ALUResultMW),
    .ReadData_M  (MemResult_M),     //extension A: load, AMO old value or SC result
    .PCPlus4_M   (PCPlus4_M),
    .Rd_M        (Rd_M),
    .RegWrite_M  (RegWriteMW),
    .ResultSrc_M (ResultSrcMW),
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
    .clr (TrapEnter_M && !Stall_W),     //a trapping flw never writes its f register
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
    .CacheStall  (CacheStall | MduStall | FpuIssueStall | MmuDataStall),  //busy MDU, FPU unit busy, or a data page walk: hold the whole pipeline
    .FpDecodeStall (FpDecodeStall),
    .FenceI_E    (FenceI_E),
    .ICacheFlushDone(ICacheFlushDone),
    .ICacheMiss  ((ICacheMiss && !MmuFetchFault && !FetchPMPFault_F) || MmuFetchStall ||   //a fetch page walk waits like an i-cache miss: a denied fetch never goes to memory
                  (MmuKill && SatpMode && CurrentMode != 2'b11)),                          //one bubble after a redirect, only when fetches are translated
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
    .amo         (AMOM_M),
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
    .lr      (LRM_M),
    .sc      (SCM_M),
    .we      ((MemWrite_M & !MemKill_M) | AmoWE_M),
    .addr    (DataPA_M),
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
    .amo       (AMOM_M),
    .sc        (SCM_M),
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
