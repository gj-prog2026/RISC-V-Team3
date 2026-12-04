# RISC-V Privilege Modes — Development Plan (P3)

## 1. Objective

Implement RV32 Machine (M), Supervisor (S) and User (U) modes, including CSR access, exceptions, interrupts, trap handling and interfaces to memory protection and virtual memory.

- Mode encoding: `M = 2'b11`, `S = 2'b01`, `U = 2'b00`.
- Reset into M-mode.
- Define constants locally in each module using `localparam`; no separate package.

## 2. Module Architecture

| Module | Responsibility |
|---|---|
| `system_decoder.sv` | Decode SYSTEM instructions and generate control signals. |
| `csr_access_check.sv, csr_alu.sv` | Check CSR access permissions and calculate new CSR values. |
| `csr_file.sv` | Store architectural CSRs and manage their updates. |
| `exception_unit.sv` | Collect, prioritise and report synchronous exceptions. |
| `interrupt_unit.sv` | Determine eligible interrupts, priority and target mode. |
| `trap_controller.sv` | Manage trap entry, return, privilege transitions and WFI. |
| `privilege_unit.sv` | Integrate all privilege modules and connect to the CPU. |

## 3. Module Implementation

### 3.1 `system_decoder.sv`

- Decode SYSTEM opcode `7'b1110011`.
- Support `CSRRW`, `CSRRS`, `CSRRC`, `CSRRWI`, `CSRRSI`, `CSRRCI`, `ECALL`, `EBREAK`, `MRET`, `SRET`, `WFI` and `SFENCE.VMA`.
- Extract CSR address, register/immediate selection and operation type.
- Flag unsupported or invalid encodings as illegal instructions.
- Integrate as a sub-decoder of the existing `control_unit.sv`; avoid duplicate decoding.

### 3.2 `csr_access_check.sv, csr_alu.sv`

- Implement CSR write, bit-set and bit-clear operations using register values or zero-extended immediates.
- Return the old CSR value for register write-back when required.
- Check CSR existence, required privilege, read-only restrictions and applicable control bits (e.g. TVM for `satp`).
- Implement the `rs1/uimm = 0` no-write rules for CSRRS/CSRRC variants and the `rd = x0` no-read rule for CSRRW variants.
- Generate CSR write data, read/write enables and an illegal-instruction flag. Do not store CSR state here.

### 3.3 `csr_file.sv`

| CSR group | Initial registers |
|---|---|
| Machine | `mstatus`, `misa`, `medeleg`, `mideleg`, `mie`, `mip`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval` |
| Supervisor | `sstatus`, `sie`, `sip`, `stvec`, `sscratch`, `sepc`, `scause`, `stval`, `satp` |
| Protection | `pmpcfg*`, `pmpaddr*`, `mseccfg`, `mseccfgh` (RV32) |

- Implement reset values, read multiplexing, write masks, legal field values (WARL) and read-only fields.
- Implement `sstatus`, `sie` and `sip` as restricted views of machine CSRs, not independent copies.
- Support committed CSR writes, hardware interrupt-pending updates and atomic trap/return state updates.
- Enforce PMP locking and Smepmp CSR restrictions; export configuration to the PMP unit.
- Export `satp`, `SUM`, `MXR`, `MPRV` and `MPP`; add identification/counter CSRs and access controls required by the agreed ISA profile.

### 3.4 `exception_unit.sv`

- Collect illegal instructions, ECALL (mode-specific cause), EBREAK, address misalignment, access faults and page faults from the pipeline.
- Select the oldest valid faulting instruction; resolve multiple causes for that instruction according to architectural priority.
- Output `Exception_valid`, `Exception_cause`, `Exception_pc` and `Exception_tval`.
- Discard exceptions from flushed or invalid instructions.

### 3.5 `interrupt_unit.sv`

- Handle machine/supervisor software, timer and external interrupts from the platform.
- Evaluate pending bits, individual enables, global enables, current mode and `mideleg`.
- Apply architectural interrupt priority and select M/S target mode; never take an interrupt into a lower privilege mode.
- Output `Interrupt_valid`, `Interrupt_cause`, `Interrupt_target_mode` and a WFI wake-up condition.

### 3.6 `trap_controller.sv`

- Own the current privilege mode and arbitrate traps at a precise instruction boundary.
- Route exceptions using `medeleg` and interrupts using `mideleg`; traps originating in M-mode cannot be delegated to S-mode.
- On trap entry, save the faulting PC (exception) or next unexecuted PC (interrupt) in `xepc`; update `xcause`, `xtval`, `xPP`, `xPIE` and `xIE`; redirect via `mtvec`/`stvec` (direct or vectored for interrupts).
- On `MRET`/`SRET`, check legality, restore mode and interrupt state, reset the previous-mode field and clear MPRV when returning below M-mode; redirect to `mepc`/`sepc`.
- Enforce TVM for `SFENCE.VMA`, TSR for `SRET` and TW for `WFI` where applicable.
- Implement WFI sleep/wake behaviour; wake on locally enabled pending interrupts even if global interrupt delivery is disabled. Resume at the next instruction; take an interrupt trap if eligible. Initially treat U-mode WFI as illegal (optional U-mode support).
- Generate pipeline flush, stall and redirect requests; prevent faulting or younger instructions from committing side effects.

### 3.7 `privilege_unit.sv`

- Instantiate and connect the privilege back-end modules; receive decoded SYSTEM controls from `system_decoder` through the pipeline.
- Expose `Current_mode` and `Effective_data_mode` (`MPP` when MPRV applies; otherwise current mode). Instruction fetch always uses the current mode.
- Export CSR write-back data, trap/return redirects, memory configuration and pipeline control signals.
- Issue a committed `SFENCE.VMA` request to the MMU; initially use a full TLB flush with completion acknowledgement and required ordering before resuming execution.

## 4. Integration with Existing CPU

| Existing unit | Required changes / interface |
|---|---|
| `control_unit.sv` | Connect SYSTEM decoding; select CSR write-back and propagate control signals. |
| Pipeline registers / commit | Carry valid, PC, CSR operands and fault metadata; serialise CSR/privilege operations initially to avoid stale state. |
| `hazard_unit.sv` | Handle privilege redirects, flushes, WFI stalls and fence completion; precise trap/return redirects override younger branch predictions. |
| IFU / PC mux | Add privilege redirect target; report fetch faults; receive current mode. |
| LSU / write-back | Report load/store faults; select old CSR data; suppress invalid register/memory writes. |
| MMU / TLB | Receive mode, `satp`, `SUM`, `MXR` and fence requests; return page/access faults and fence completion. |
| PMP / Smepmp | Receive effective access mode and protection CSRs; return access faults. |
| Interrupt sources | Supply hardware pending signals from the timer, software and external interrupt logic. |

## 5. Development Order

| Phase | Task | Verification |
|---|---|---|
| 1 | SYSTEM decoder | All supported and illegal encodings |
| 2 | CSR access unit + CSR file | CSR operations, masks, aliases and permission checks |
| 3 | Exception unit + trap controller | M-mode traps, `MRET`, then S/U transitions and delegation |
| 4 | Interrupt unit + WFI | Enable/disable, priority, delegation and wake-up |
| 5 | PMP/Smepmp and MMU interfaces | Access/page faults, MPRV, `satp`, `SFENCE.VMA` |
| 6 | Privilege unit + full CPU integration | End-to-end assembly tests and pipeline precision |

References: [RISC-V Machine-Level ISA](https://docs.riscv.org/reference/isa/priv/machine.html), [Supervisor-Level ISA](https://docs.riscv.org/reference/isa/priv/supervisor.html), [Zicsr](https://docs.riscv.org/reference/isa/unpriv/zicsr.html), [Smepmp](https://docs.riscv.org/reference/isa/v20260120/priv/smepmp.html).
