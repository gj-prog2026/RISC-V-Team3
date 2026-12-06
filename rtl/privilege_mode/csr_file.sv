module csr_file #(
    parameter bit HAS_M = 1'b0,
    parameter bit HAS_A = 1'b0,
    parameter bit HAS_F = 1'b0,
    parameter int PA_BITS = 32,    // 32..34; match the MMU and PMP checker
    parameter int ASID_BITS = 0,   // 0..9; match the TLB
    parameter logic [31:0] HART_ID = 32'b0
)(
    input logic clk,
    input logic rst,

    // Software CSR access
    input logic [11:0] CSRAddr,
    input logic [31:0] CSRWriteData,
    input logic CSRWriteEn,
    output logic [31:0] CSRReadData,
    output logic [31:0] CSRModifyBase,
    output logic CSRExists,

    // Trap controller
    input logic [1:0] Current_mode,
    input logic TrapEnter,
    input logic TrapToS,
    input logic [31:0] TrapPC,
    input logic [31:0] TrapCause,
    input logic [31:0] TrapTval,
    input logic MRETCommit,
    input logic SRETCommit,

    // Interrupt and timer inputs
    input logic MSIP,
    input logic MTIP,
    input logic MEIP,
    input logic SEIP,
    input logic [63:0] mtime,

    // FPU and retirement events
    input logic FPUFlagsValid,
    input logic [4:0] FPUFlags,
    input logic FPUStateDirty,
    input logic Retire,

    // Architectural state for privilege, interrupt, MMU and PMP logic
    output logic [31:0] mstatus,
    output logic [31:0] mie,
    output logic [31:0] mip,
    output logic [31:0] mtvec,
    output logic [31:0] mepc,
    output logic [31:0] mcause,
    output logic [31:0] mtval,
    output logic [31:0] medeleg,
    output logic [31:0] mideleg,
    output logic [31:0] mcounteren,
    output logic [31:0] scounteren,
    output logic [31:0] stvec,
    output logic [31:0] sepc,
    output logic [31:0] scause,
    output logic [31:0] stval,
    output logic [31:0] satp,
    output logic [7:0] pmpcfg [0:15],
    output logic [31:0] pmpaddr [0:15],
    output logic [31:0] mseccfg,
    output logic [2:0] frm,
    output logic [4:0] fflags
);
    // Fixed RV32I instruction alignment
    localparam logic [1:0] MODE_U = 2'b00;
    localparam logic [1:0] MODE_M = 2'b11;
    localparam logic [31:0] MSTATUS_MASK = HAS_F ? 32'h007E79AA : 32'h007E19AA;
    localparam logic [31:0] SSTATUS_MASK = HAS_F ? 32'h000C6122 : 32'h000C0122;
    localparam logic [31:0] IRQ_MASK = 32'h00000AAA;  // 1,3,5,7,9,11
    localparam logic [31:0] SIRQ_MASK = 32'h00000222; // 1,5,9
    localparam logic [31:0] EXC_DELEG_MASK = 32'h0000B3FF;
    localparam logic [31:0] EPC_MASK = 32'hFFFFFFFC;
    localparam logic [31:0] PMPADDR_MASK = 32'hFFFFFFFF >> (34-PA_BITS);
    localparam logic [31:0] SATP_MASK = 32'h80000000 | (((32'h1 << ASID_BITS)-32'h1) << 22) | ((32'h1 << (PA_BITS-12))-32'h1);
    localparam logic [31:0] MISA_VALUE = 32'h40140100 | (HAS_M ? 32'h00001000 : 32'b0) | (HAS_A ? 32'h00000001 : 32'b0) | (HAS_F ? 32'h00000020 : 32'b0);


    logic [31:0] mstatus_reg;
    logic [31:0] mscratch, sscratch;
    logic [31:0] mip_sw;
    logic [31:0] mcountinhibit;
    logic [63:0] mcycle, minstret;
    logic [31:0] sstatus, sie, sip;
    logic any_pmp_locked, pmp_addr_locked;
    int unsigned cfg_base, addr_index;

    // Combinational values used when writing a CSR.
    logic [31:0] status_write_data;
    logic [31:0] tvec_write_data;
    logic [7:0] new_cfg [0:3];
    logic [3:0] locked_exec_encoding;
    logic [3:0] cfg_write_en;

    // Accrued flags including a result returning this cycle
    logic [4:0] flags_with_result;
    assign flags_with_result = FPUFlagsValid ? (fflags | FPUFlags) : fflags;

    // Prepare a legal value for mstatus or sstatus and it only changes the supervisor fields of mstatus_reg.
    always_comb begin
        if (CSRAddr == 12'h100) begin
            status_write_data = (mstatus_reg & ~SSTATUS_MASK) | (CSRWriteData & SSTATUS_MASK);
        end
        else begin
            status_write_data = CSRWriteData;
        end

        // Unsupported fields are zero.
        status_write_data = status_write_data & MSTATUS_MASK;

        // MPP = 2'b10 is reserved. Map it to U-mode.
        if (status_write_data[12:11] == 2'b10)
            status_write_data[12:11] = MODE_U;
    end

    // Prepare a legal value for mtvec or stvec, support only Direct (00) and Vectored (01) modes
    assign tvec_write_data = {CSRWriteData[31:2], (CSRWriteData[1:0] == 2'b01 ? 2'b01 : 2'b00)};

    // Prepare the four PMP configuration bytes before writing them.
    always_comb begin
        for (int i = 0; i < 4; i = i + 1) begin
            // One configuration byte per PMP entry. Bits 6:5 are reserved.
            new_cfg[i] = CSRWriteData[8*i +: 8] & 8'h9F;

            // Without MML, R=0 and W=1 is reserved. Clear W.
            if (!mseccfg[0] && !new_cfg[i][0] && new_cfg[i][1])
                new_cfg[i][1] = 1'b0;

            // MML: detect locked shared-code or locked M-only execute. LRWX=1111 is shared read-only data, not executable.
            locked_exec_encoding[i] = new_cfg[i][7] && ((!new_cfg[i][0] && new_cfg[i][1]) || (new_cfg[i][2] && !(new_cfg[i][0] && new_cfg[i][1])));

            // RLB bypasses the restrictions. Otherwise the old entry must be unlocked and MML must not forbid the new configuration.
            cfg_write_en[i] = mseccfg[2] || (!pmpcfg[cfg_base+i][7] && !(mseccfg[0] && locked_exec_encoding[i]));
        end
    end

    // Shared CSR views, not independent registers.
    assign mstatus = mstatus_reg | ((HAS_F && mstatus_reg[14:13] == 2'b11) ? 32'h80000000 : 32'b0);
    assign sstatus = mstatus & (SSTATUS_MASK | 32'h80000000);
    assign sie = mie & mideleg;
    assign sip = mip & mideleg;

    // Software-owned supervisor pending bits + hardware-owned machine bits.
    always_comb begin
        mip = mip_sw & SIRQ_MASK;
        mip[3] = MSIP;
        mip[7] = MTIP;
        mip[11] = MEIP;
        mip[9] = mip_sw[9] | SEIP; // SEIP is an OR of its software bit and the external interrupt input.
    end

    assign cfg_base = 4 * int'(CSRAddr[1:0]);
    assign addr_index = int'(CSRAddr[3:0]);

    always_comb begin
        any_pmp_locked = 1'b0;
        for (int i = 0; i < 16; i = i + 1)
            any_pmp_locked = any_pmp_locked | pmpcfg[i][7];

        pmp_addr_locked = pmpcfg[addr_index][7];
        if (addr_index < 15) begin
            if (pmpcfg[addr_index+1][7] && pmpcfg[addr_index+1][4:3] == 2'b01)
                pmp_addr_locked = 1'b1;
        end
    end

    always_comb begin
        CSRExists = 1'b1;
        CSRReadData = 32'b0;

        case (CSRAddr)
            // Machine information
            12'hF11, 12'hF12, 12'hF13, 12'hF15: CSRReadData = 32'b0;
            12'hF14: CSRReadData = HART_ID;

            // Machine configuration and traps
            12'h300: CSRReadData = mstatus;
            12'h301: CSRReadData = MISA_VALUE;
            12'h302: CSRReadData = medeleg;
            12'h303: CSRReadData = mideleg;
            12'h304: CSRReadData = mie;
            12'h305: CSRReadData = mtvec;
            12'h306: CSRReadData = mcounteren;
            12'h310: CSRReadData = 32'b0;  // RV32, little endian only
            12'h30A, 12'h31A: CSRReadData = 32'b0; // no optional envcfg features
            12'h340: CSRReadData = mscratch;
            12'h341: CSRReadData = mepc;
            12'h342: CSRReadData = mcause;
            12'h343: CSRReadData = mtval;
            12'h344: CSRReadData = mip;

            // Supervisor aliases and trap registers
            12'h100: CSRReadData = sstatus;
            12'h104: CSRReadData = sie;
            12'h105: CSRReadData = stvec;
            12'h106: CSRReadData = scounteren;
            12'h10A: CSRReadData = 32'b0; // no optional senvcfg features
            12'h140: CSRReadData = sscratch;
            12'h141: CSRReadData = sepc;
            12'h142: CSRReadData = scause;
            12'h143: CSRReadData = stval;
            12'h144: CSRReadData = sip;
            12'h180: CSRReadData = satp;

            // PMP (16 entries)
            12'h3A0: CSRReadData = {pmpcfg[3],pmpcfg[2],pmpcfg[1],pmpcfg[0]};
            12'h3A1: CSRReadData = {pmpcfg[7],pmpcfg[6],pmpcfg[5],pmpcfg[4]};
            12'h3A2: CSRReadData = {pmpcfg[11],pmpcfg[10],pmpcfg[9],pmpcfg[8]};
            12'h3A3: CSRReadData = {pmpcfg[15],pmpcfg[14],pmpcfg[13],pmpcfg[12]};
            12'h747: CSRReadData = mseccfg;
            12'h757: CSRReadData = 32'b0;

            // Floating-point CSR views
            12'h001: begin
                CSRExists = HAS_F;
                CSRReadData = {27'b0, flags_with_result};
            end
            12'h002: begin
                CSRExists = HAS_F;
                CSRReadData = {29'b0,frm};
            end
            12'h003: begin
                CSRExists = HAS_F;
                CSRReadData = {24'b0, frm, flags_with_result};
            end

            // Machine counters and read-only user views
            12'h320: CSRReadData = mcountinhibit;
            12'hB00, 12'hC00: CSRReadData = mcycle[31:0];
            12'hB80, 12'hC80: CSRReadData = mcycle[63:32];
            12'hB02, 12'hC02: CSRReadData = minstret[31:0];
            12'hB82, 12'hC82: CSRReadData = minstret[63:32];
            12'hC01: CSRReadData = mtime[31:0];
            12'hC81: CSRReadData = mtime[63:32];

            default: begin
                if (CSRAddr >= 12'h3B0 && CSRAddr <= 12'h3BF)
                    CSRReadData = pmpaddr[addr_index];
                else
                    CSRExists = 1'b0;
            end
        endcase

        CSRModifyBase = CSRReadData;
        if (CSRAddr == 12'h344)
            CSRModifyBase[9] = mip_sw[9];
    end

    // Single writer for architectural CSR state.
    always_ff @(posedge clk) begin
        if (rst) begin
            mstatus_reg <= 32'b0;
            mie <= 32'b0;
            mip_sw <= 32'b0;
            mtvec <= 32'b0;
            mepc <= 32'b0;
            mcause <= 32'b0;
            mtval <= 32'b0;
            mscratch <= 32'b0;
            medeleg <= 32'b0;
            mideleg <= 32'b0;
            mcounteren <= 32'b0;
            scounteren <= 32'b0;
            stvec <= 32'b0;
            sepc <= 32'b0;
            scause <= 32'b0;
            stval <= 32'b0;
            sscratch <= 32'b0;
            satp <= 32'b0;
            mseccfg <= 32'b0;
            frm <= 3'b0;
            fflags <= 5'b0;
            mcountinhibit <= 32'b0;
            mcycle <= 64'b0;
            minstret <= 64'b0;
            for (int i = 0; i < 16; i = i + 1) begin
                pmpcfg[i] <= 8'b0;
                pmpaddr[i] <= 32'b0;
            end
        end
        else begin
            // Counters count independently of the frontend stall.
            if (!mcountinhibit[0])
                mcycle <= mcycle + 64'd1;
            if (Retire && !mcountinhibit[2])
                minstret <= minstret + 64'd1;

            // Accumulate flags from a completed floating-point operation
            if(HAS_F && FPUFlagsValid)
                fflags <= flags_with_result;

            // Mark floating-point state dirty
            if(HAS_F && (FPUStateDirty || (FPUFlagsValid && (|FPUFlags))))
                mstatus_reg[14:13] <= 2'b11;

            // The trap controller changes Current_mode and redirects PC.
            if (TrapEnter) begin
                if (TrapToS) begin
                    sepc <= TrapPC & EPC_MASK;
                    scause <= TrapCause;
                    stval <= TrapTval;
                    mstatus_reg[8] <= Current_mode[0];
                    mstatus_reg[5] <= mstatus_reg[1];
                    mstatus_reg[1] <= 1'b0;
                end
                else begin
                    mepc <= TrapPC & EPC_MASK;
                    mcause <= TrapCause;
                    mtval <= TrapTval;
                    mstatus_reg[12:11] <= Current_mode;
                    mstatus_reg[7] <= mstatus_reg[3];
                    mstatus_reg[3] <= 1'b0;
                end
            end
            else if (MRETCommit) begin
                mstatus_reg[3] <= mstatus_reg[7];
                mstatus_reg[7] <= 1'b1;
                mstatus_reg[12:11] <= MODE_U;
                if (mstatus_reg[12:11] != MODE_M)
                    mstatus_reg[17] <= 1'b0;
            end
            else if (SRETCommit) begin
                mstatus_reg[1] <= mstatus_reg[5];
                mstatus_reg[5] <= 1'b1;
                mstatus_reg[8] <= 1'b0;
                mstatus_reg[17] <= 1'b0;
            end
            else if (CSRWriteEn && CSRExists) begin
                case (CSRAddr)
                    12'h300: mstatus_reg <= status_write_data;
                    12'h302: medeleg <= CSRWriteData & EXC_DELEG_MASK;
                    12'h303: mideleg <= CSRWriteData & SIRQ_MASK;
                    12'h304: mie <= CSRWriteData & IRQ_MASK;
                    12'h305: mtvec <= tvec_write_data;
                    12'h306: mcounteren <= CSRWriteData & 32'h7;
                    12'h340: mscratch <= CSRWriteData;
                    12'h341: mepc <= CSRWriteData & EPC_MASK;
                    12'h342: mcause <= CSRWriteData;
                    12'h343: mtval <= CSRWriteData;
                    12'h344: mip_sw <= CSRWriteData & SIRQ_MASK;

                    // sstatus, sie, sip only change their permitted fields.
                    12'h100: mstatus_reg <= status_write_data;
                    12'h104: mie <= (mie & ~mideleg) |
                        (CSRWriteData & mideleg & SIRQ_MASK);
                    12'h105: stvec <= tvec_write_data;
                    12'h106: scounteren <= CSRWriteData & 32'h7;
                    12'h140: sscratch <= CSRWriteData;
                    12'h141: sepc <= CSRWriteData & EPC_MASK;
                    12'h142: scause <= CSRWriteData;
                    12'h143: stval <= CSRWriteData;
                    12'h144: if (mideleg[1]) mip_sw[1] <= CSRWriteData[1];
                    12'h180: satp <= CSRWriteData[31] ? (CSRWriteData & SATP_MASK) : 32'b0;

                    // PMP configuration: each byte belongs to one entry.
                    12'h3A0, 12'h3A1, 12'h3A2, 12'h3A3: begin
                        for (int i = 0; i < 4; i = i + 1) begin
                            if (cfg_write_en[i])
                                pmpcfg[cfg_base+i] <= new_cfg[i];
                        end
                    end

                    // Smepmp MML/MMWP sticky, RLB cannot be re-enabled when locked.
                    12'h747: begin
                        mseccfg[0] <= mseccfg[0] | CSRWriteData[0];
                        mseccfg[1] <= mseccfg[1] | CSRWriteData[1];
                        if (mseccfg[2] || !any_pmp_locked)
                            mseccfg[2] <= CSRWriteData[2];
                    end

                    // Floating-point aliases (access unit checks FS != Off).
                    12'h001: if (HAS_F) begin
                        fflags <= CSRWriteData[4:0];
                        mstatus_reg[14:13] <= 2'b11;
                    end
                    12'h002: if (HAS_F) begin
                        frm <= CSRWriteData[2:0];
                        mstatus_reg[14:13] <= 2'b11;
                    end
                    12'h003: if (HAS_F) begin
                        fflags <= CSRWriteData[4:0];
                        frm <= CSRWriteData[7:5];
                        mstatus_reg[14:13] <= 2'b11;
                    end

                    // A software counter write overrides that cycle's increment.
                    12'h320: mcountinhibit <= CSRWriteData & 32'h5;
                    12'hB00: mcycle <= {mcycle[63:32], CSRWriteData};
                    12'hB80: mcycle <= {CSRWriteData, mcycle[31:0]};
                    12'hB02: minstret <= {minstret[63:32], CSRWriteData};
                    12'hB82: minstret <= {CSRWriteData, minstret[31:0]};

                    // Other supported constant CSRs ignore writes.
                    default: begin
                        if (CSRAddr >= 12'h3B0 && CSRAddr <= 12'h3BF) begin
                            if (mseccfg[2] || !pmp_addr_locked)
                                pmpaddr[addr_index] <= CSRWriteData & PMPADDR_MASK;
                        end
                    end
                endcase
            end
        end
    end



endmodule
