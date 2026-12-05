module privilege_unit #(
    parameter bit HAS_M = 1'b0,
    parameter bit HAS_A = 1'b0,
    parameter bit HAS_F = 1'b0,
    parameter int PA_BITS = 32,
    parameter int ASID_BITS = 0,
    parameter logic [31:0] HART_ID = 32'b0
)(
    input logic clk,
    input logic rst,

    // Oldest valid instruction at the commit position
    input logic Valid,
    input logic [31:0] PC,
    input logic [31:0] Instr,
    input logic [31:0] RS1Data,

    // CSR instruction control from the decoder
    input logic CSRValid,
    input logic [11:0] CSRAddr,
    input logic [1:0] CSROp,
    input logic CSRImm,
    input logic [4:0] uimm,
    input logic CSRReadReq,
    input logic CSRWriteReq,
    input logic CSRRegWriteReq,

    // SYSTEM instructions
    input logic ECALL,
    input logic EBREAK,
    input logic MRET,
    input logic SRET,
    input logic WFI,
    input logic SFENCE_VMA,

    // Illegal instruction sources
    input logic IllegalInstruction,
    input logic IllegalSystem,

    // Instruction fetch exceptions
    input logic FetchFaultValid,
    input logic [4:0] FetchFaultCause,
    input logic [31:0] FetchFaultTval,

    // Branch and jump exceptions
    input logic InstrAddrMisaligned,
    input logic [31:0] TargetAddress,

    // Load / Store / AMO exceptions
    input logic DataFaultValid,
    input logic [4:0] DataFaultCause,
    input logic [31:0] DataFaultTval,

    // Hardware interrupt and timer inputs
    input logic MSIP,
    input logic MTIP,
    input logic MEIP,
    input logic SEIP,
    input logic [63:0] mtime,

    // Pipeline handshake: all controls describe the same oldest instruction.
    // TrapReady grants a one-cycle commit/trap/return and guarantees that
    // any corresponding redirect/flush is accepted on this clock edge.
    // InterruptBoundary means no in-flight instruction can commit at this
    // boundary; InterruptPC is the actual next architectural PC.
    input logic TrapReady,
    input logic InterruptBoundary,
    input logic [31:0] InterruptPC,

    // Floating-point retirement and result signals
    input logic FPInstruction,
    input logic FPUFlagsValid,  // A completed operation may return flags after commit
    input logic [4:0] FPUFlags,
    input logic FPUStateDirty,

    // CSR writeback (use CSRRegWriteEn to write rd)
    output logic [31:0] CSRResult,
    output logic CSRReadEn,
    output logic CSRRegWriteEn,

    // Pipeline control
    output logic NormalCommit,
    output logic Retire,
    output logic InterruptRequest,
    output logic TrapEnter,
    output logic TrapFlush,
    output logic PrivilegeFlush,
    output logic RedirectValid,
    output logic [31:0] RedirectPC,
    output logic WFIStall,

    // Architectural state for the MMU and PMP checker
    output logic [1:0] Current_mode,
    output logic [31:0] mstatus,
    output logic [31:0] satp,
    output logic SFENCE_VMACommit,
    output logic [7:0] pmpcfg [0:15],
    output logic [31:0] pmpaddr [0:15],
    output logic [31:0] mseccfg,

    // Floating-point CSR state
    output logic [2:0] frm,
    output logic [4:0] fflags,

    // Sv32 root page table for the MMU
    output logic SatpMode,
    output logic [21:0] SatpPPN,

    // Live physical access checks, before the memory request is issued
    input logic FetchRequest,
    input logic [33:0] FetchPA,
    output logic FetchPMPFault,

    input logic DataRead,
    input logic DataWrite,
    input logic [33:0] DataPA,
    input logic [1:0] DataSize,  // 0 = byte, 1 = halfword, 2 = word
    output logic DataPMPFault,

    input logic WalkRead,
    input logic WalkWrite,
    input logic [33:0] WalkPA,
    output logic WalkPMPFault,

    // The oldest instruction will redirect when TrapReady is granted
    output logic RedirectPending
);

    // Privilege modes
    localparam logic [1:0] MODE_U = 2'b00;
    localparam logic [1:0] MODE_S = 2'b01;
    localparam logic [1:0] MODE_M = 2'b11;

    // CSR access signals
    logic [31:0] CSRReadData;
    logic [31:0] CSRModifyBase;
    logic [31:0] CSRWriteData;
    logic CSRExists;
    logic CSRWriteEn;
    logic CSRIllegal;
    logic access_ok;

    // CSR state used by other privilege modules
    logic [31:0] mie, mip, medeleg, mideleg;
    logic [31:0] mtvec, stvec, mepc, sepc;
    logic [31:0] mcounteren, scounteren;

    // Privilege used for explicit loads and stores
    logic [1:0] data_mode;

    // Exception information
    logic IllegalPrivileged;
    logic ExceptionValid;
    logic [4:0] ExceptionCause;
    logic [31:0] ExceptionPC, ExceptionTval;

    // Interrupt information
    logic InterruptValid;
    logic [4:0] InterruptCause;
    logic InterruptToS;
    logic interrupt_accept_valid;
    logic [31:0] interrupt_resume_pc;

    // Trap and return information
    logic TrapToS;
    logic [31:0] TrapPC, TrapCause, TrapTval;
    logic MRETCommit, SRETCommit;
    logic trap_redirect_valid;
    logic [31:0] trap_redirect_pc;

    // Commit, WFI and FPU control
    logic head_valid;
    logic serialize_commit;
    logic WFICommit;
    logic [31:0] WFIResumePC;
    logic FPDirtyCommit;

    assign head_valid = Valid && !WFIStall && !rst;


    // Current privilege mode: csr_file reads this state, not writes it.
    always_ff @(posedge clk) begin
        if(rst)
            Current_mode <= MODE_M;
        else if(TrapEnter)
            Current_mode <= TrapToS ? MODE_S : MODE_M;
        else if(MRETCommit)
            Current_mode <= mstatus[12:11];
        else if(SRETCommit)
            Current_mode <= mstatus[8] ? MODE_S : MODE_U;
    end


    // Privileged instruction legality (CSR permissions are checked separately).
    // Reserved FP encodings/rounding modes must be checked by decode/FPU logic.
    assign IllegalPrivileged = head_valid && (
        (MRET && Current_mode != MODE_M) ||
        (SRET && Current_mode == MODE_U) ||
        (SRET && Current_mode == MODE_S && mstatus[22]) ||
        (WFI && Current_mode == MODE_U) ||
        (WFI && Current_mode == MODE_S && mstatus[21]) ||
        (SFENCE_VMA && Current_mode == MODE_U) ||
        (SFENCE_VMA && Current_mode == MODE_S && mstatus[20]) ||
        (FPInstruction && (!HAS_F || mstatus[14:13] == 2'b00))
    );


    // CSR access permissions and architectural access enables.
    csr_access_check csr_access_inst (
        .Valid           (head_valid),
        .CSRValid        (CSRValid),
        .CSRAddr         (CSRAddr),
        .CSROp           (CSROp),
        .CSRReadReq      (CSRReadReq),
        .CSRWriteReq     (CSRWriteReq),
        .CSRRegWriteReq  (CSRRegWriteReq),
        .CSRExists       (CSRExists),
        .Current_mode    (Current_mode),
        .mstatus         (mstatus),
        .mcounteren      (mcounteren),
        .scounteren      (scounteren),
        .Commit          (NormalCommit),
        .CSRReadEn       (CSRReadEn),
        .CSRWriteEn      (CSRWriteEn),
        .CSRRegWriteEn   (CSRRegWriteEn),
        .CSRIllegal      (CSRIllegal),
        .access_ok       (access_ok)
    );


    // CSR read-modify-write operation and old-value writeback.
    csr_alu csr_alu_inst (
        .CSROp           (CSROp),
        .CSRImm          (CSRImm),
        .CSRReadReq      (CSRReadReq),
        .RS1Data         (RS1Data),
        .uimm            (uimm),
        .CSRReadData     (CSRReadData),
        .CSRModifyBase   (CSRModifyBase),
        .access_ok       (access_ok),
        .CSRWriteData    (CSRWriteData),
        .CSRResult       (CSRResult)
    );


    // The current instruction changes floating-point state at commit
    assign FPDirtyCommit = NormalCommit && FPInstruction && FPUStateDirty;

    // CSR architectural state and hardware updates.
    csr_file #(
        .HAS_M          (HAS_M),
        .HAS_A          (HAS_A),
        .HAS_F          (HAS_F),
        .PA_BITS        (PA_BITS),
        .ASID_BITS      (ASID_BITS),
        .HART_ID        (HART_ID)
    ) csr_file_inst (
        .clk            (clk),
        .rst            (rst),
        .CSRAddr        (CSRAddr),
        .CSRWriteData   (CSRWriteData),
        .CSRWriteEn     (CSRWriteEn),
        .CSRReadData    (CSRReadData),
        .CSRModifyBase  (CSRModifyBase),
        .CSRExists      (CSRExists),
        .Current_mode   (Current_mode),
        .TrapEnter      (TrapEnter),
        .TrapToS        (TrapToS),
        .TrapPC         (TrapPC),
        .TrapCause      (TrapCause),
        .TrapTval       (TrapTval),
        .MRETCommit     (MRETCommit),
        .SRETCommit     (SRETCommit),
        .MSIP           (MSIP),
        .MTIP           (MTIP),
        .MEIP           (MEIP),
        .SEIP           (SEIP),
        .mtime          (mtime),
        .FPUFlagsValid  (FPUFlagsValid),
        .FPUFlags       (FPUFlags),
        .FPUStateDirty  (FPDirtyCommit),
        .Retire         (Retire),
        .mstatus        (mstatus),
        .mie            (mie),
        .mip            (mip),
        .mtvec          (mtvec),
        .mepc           (mepc),
        .mcause         (),
        .mtval          (),
        .medeleg        (medeleg),
        .mideleg        (mideleg),
        .mcounteren     (mcounteren),
        .scounteren     (scounteren),
        .stvec          (stvec),
        .sepc           (sepc),
        .scause         (),
        .stval          (),
        .satp           (satp),
        .pmpcfg         (pmpcfg),
        .pmpaddr        (pmpaddr),
        .mseccfg        (mseccfg),
        .frm            (frm),
        .fflags         (fflags)
    );


    // The MMU reads the masked satp CSR and flushes on SFENCE_VMACommit
    assign SatpMode = satp[31];
    assign SatpPPN  = satp[21:0];

    // MPRV selects MPP for data accesses in machine mode
    assign data_mode = (Current_mode == MODE_M && mstatus[17]) ? mstatus[12:11] : Current_mode;

    // The requester blocks a denied access and carries the fault with its instruction.
    // At commit, report cause 1 for fetch, 5 for load or 7 for store/AMO,
    // with the faulting virtual address on FetchFaultTval or DataFaultTval.
    pmp_access_check #(.PA_BITS(PA_BITS)) fetch_check (
        .pmpcfg     (pmpcfg),
        .pmpaddr    (pmpaddr),
        .mseccfg    (mseccfg),
        .Mode       (Current_mode),
        .Address    (FetchPA),
        .Size       (2'd2),
        .Access     ({FetchRequest, 2'b00}),
        .Fault      (FetchPMPFault)
    );

    pmp_access_check #(.PA_BITS(PA_BITS)) data_check (
        .pmpcfg     (pmpcfg),
        .pmpaddr    (pmpaddr),
        .mseccfg    (mseccfg),
        .Mode       (data_mode),
        .Address    (DataPA),
        .Size       (DataSize),
        .Access     ({1'b0, DataWrite, DataRead}),
        .Fault      (DataPMPFault)
    );

    // Sv32 page-table entries are words accessed with supervisor privilege.
    // On denial the walker reports an access fault for the original fetch/load/store.
    pmp_access_check #(.PA_BITS(PA_BITS)) walk_check (
        .pmpcfg     (pmpcfg),
        .pmpaddr    (pmpaddr),
        .mseccfg    (mseccfg),
        .Mode       (MODE_S),
        .Address    (WalkPA),
        .Size       (2'd2),
        .Access     ({1'b0, WalkWrite, WalkRead}),
        .Fault      (WalkPMPFault)
    );

    // Synchronous exception detection for the oldest instruction.
    exception_unit exception_inst (
        .Valid                  (head_valid),
        .PC                     (PC),
        .Instr                  (Instr),
        .Current_mode           (Current_mode),
        .IllegalInstruction     (IllegalInstruction),
        .IllegalSystem          (IllegalSystem),
        .CSRIllegal             (CSRIllegal),
        .IllegalPrivileged      (IllegalPrivileged),
        .ECALL                  (ECALL),
        .EBREAK                 (EBREAK),
        .FetchFaultValid        (FetchFaultValid),
        .FetchFaultCause        (FetchFaultCause),
        .FetchFaultTval         (FetchFaultTval),
        .InstrAddrMisaligned    (InstrAddrMisaligned),
        .TargetAddress          (TargetAddress),
        .DataFaultValid         (DataFaultValid),
        .DataFaultCause         (DataFaultCause),
        .DataFaultTval          (DataFaultTval),
        .ExceptionValid         (ExceptionValid),
        .ExceptionCause         (ExceptionCause),
        .ExceptionPC            (ExceptionPC),
        .ExceptionTval          (ExceptionTval)
    );


    // Interrupt eligibility, delegation and priority.
    interrupt_unit interrupt_inst (
        .Current_mode       (Current_mode),
        .mstatus            (mstatus),
        .mie                (mie),
        .mip                (mip),
        .mideleg            (mideleg),
        .InterruptValid     (InterruptValid),
        .InterruptCause     (InterruptCause),
        .InterruptToS       (InterruptToS)
    );

    // Drain the pipeline before accepting an interrupt. A retired WFI has
    // already established an empty boundary via its serialization flush.
    assign InterruptRequest = InterruptValid && !rst;
    assign interrupt_accept_valid = InterruptRequest && !head_valid && (InterruptBoundary || WFIStall);
    assign interrupt_resume_pc = WFIStall ? WFIResumePC : InterruptPC;


    // Trap arbitration, handler address and return control.
    trap_controller_unit trap_inst (
        .Current_mode       (Current_mode),
        .ExceptionValid     (ExceptionValid),
        .ExceptionCause     (ExceptionCause),
        .ExceptionPC        (ExceptionPC),
        .ExceptionTval      (ExceptionTval),
        .InterruptValid     (interrupt_accept_valid),
        .InterruptCause     (InterruptCause),
        .InterruptToS       (InterruptToS),
        .InterruptPC        (interrupt_resume_pc),
        .MRET               (MRET),
        .SRET               (SRET),
        .ReturnValid        (head_valid),
        .TrapReady          (TrapReady && !rst),
        .medeleg            (medeleg),
        .mtvec              (mtvec),
        .stvec              (stvec),
        .mepc               (mepc),
        .sepc               (sepc),
        .TrapEnter          (TrapEnter),
        .TrapToS            (TrapToS),
        .TrapPC             (TrapPC),
        .TrapCause          (TrapCause),
        .TrapTval           (TrapTval),
        .MRETCommit         (MRETCommit),
        .SRETCommit         (SRETCommit),
        .RedirectValid      (trap_redirect_valid),
        .RedirectPC         (trap_redirect_pc),
        .TrapFlush          (TrapFlush)
    );


    // Only a legal, valid instruction at the commit boundary may retire.
    // CSRIllegal is independent of Commit in csr_access_check.
    assign NormalCommit = head_valid && TrapReady && !ExceptionValid && !TrapEnter && !MRET && !SRET;
    assign Retire = NormalCommit || MRETCommit || SRETCommit;

    // The external pipeline/MMU must guarantee ordering and acceptance;
    // use an additional fence handshake if completion is multi-cycle.
    assign SFENCE_VMACommit = NormalCommit && SFENCE_VMA;


    // WFI commits only after legality and pipeline checks have passed.
    // The WFI unit owns the waiting state and the saved resume address.
    assign WFICommit = NormalCommit && WFI;

    wfi_unit wfi_inst (
        .clk            (clk),
        .rst            (rst),
        .WFICommit      (WFICommit),
        .PC             (PC),
        .mie            (mie),
        .mip            (mip),
        .InterruptValid (InterruptValid),
        .TrapEnter      (TrapEnter),
        .WFIStall       (WFIStall),
        .WFIResumePC    (WFIResumePC)
    );


    // Conservative serialization of CSR, SFENCE.VMA and WFI instructions.
    // The pipeline must prevent younger irreversible side effects BEFORE
    // this commit, accept the redirect even if the frontend is stalled,
    // and recheck interrupts at the newly established empty boundary.
    assign serialize_commit = NormalCommit && (CSRValid || SFENCE_VMA || WFI);
    assign RedirectPending = ExceptionValid ||
        (head_valid && (CSRValid || SFENCE_VMA || WFI || MRET || SRET));
    assign RedirectValid = trap_redirect_valid || serialize_commit;
    assign RedirectPC = trap_redirect_valid ? trap_redirect_pc : serialize_commit ? PC + 32'd4 : 32'b0;
    assign PrivilegeFlush = TrapFlush || serialize_commit;



endmodule
