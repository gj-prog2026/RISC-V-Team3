# Privilege Mode — Architecture and Integration

## Architecture and Data Path

We started by breaking the privilege architecture into several smaller units instead of putting everything into one large module. This makes the design easier to understand, debug and test separately.

The architecture is mainly divided into:

- `system_decoder.sv` — decodes CSR and privileged instructions.
- `csr_access_check.sv` — checks CSR access permissions.
- `csr_alu.sv` — performs CSR operations.
- `csr_file.sv` — stores and updates CSR state.
- `exception_unit.sv` — collects synchronous exceptions.
- `interrupt_unit.sv` — checks and selects eligible interrupts.
- `trap_controller_unit.sv` — handles trap entry, return and PC redirection.
- `wfi_unit.sv` — manages the CPU waiting state.
- `pmp_access_check.sv` — checks physical memory access permissions for instruction fetches, loads and stores.
- `privilege_unit.sv` — connects all the internal units and manages the current privilege mode.

In `rtl/test_intergral`, system instructions are decoded in the Decode stage, and their control signals and operands are passed through the pipeline. We decided to handle CSR accesses and traps at the commit boundary in the Memory stage.

The CSR file acts as the central storage unit, while the privilege unit coordinates instruction retirement, mode switching, pipeline flushing and PC redirection.

## Interfaces

| Interface | Purpose |
|---|---|
| `Valid`, `PC`, `Instr`, `RS1Data` | Instruction information at commit |
| `CSRValid`, `CSRAddr`, `CSROp`, `CSRImm` | CSR instruction control |
| `ECALL`, `EBREAK`, `MRET`, `SRET`, `WFI`, `SFENCE_VMA` | Privileged instruction control |
| `NormalCommit`, `Retire` | Control architectural updates and instruction retirement |
| `TrapReady`, `InterruptBoundary` | Identify safe commit and interrupt boundaries |
| `RedirectValid`, `RedirectPC` | Send the new PC to the IFU |
| `PrivilegeFlush`, `WFIStall` | Control pipeline flushing and waiting |
| `Current_mode`, `mstatus`, `satp` | Provide privilege and translation state |
| `pmpcfg`, `pmpaddr`, `mseccfg` | Provide configuration to the PMP checker |
| `frm`, `fflags`, `FPUFlagsValid`, `FPUFlags` | Supply the rounding mode, expose the accumulated exception flags and receive new flags from the FPU |

## Problems and Fixes

**1. Updating architectural state too early**

Updating CSRs directly in the Decode or Execute stage could allow instructions from a wrong branch prediction path to change CPU state. We moved software CSR writes to the commit boundary and added valid and commit checks.

**2. Instructions using outdated CSR state**

Back-to-back CSR instructions could read old values before the previous instruction had finished. Changes to `mstatus` could also affect instructions already in the pipeline. We chose a conservative serialization approach. When a CSR instruction, SFENCE.VMA or WFI commits normally, we flush younger instructions and redirect the PC to `PC + 4`. WFI also stops instruction fetching until the CPU wakes up.

**3. Unclear ownership of privilege state**

Both the CSR file and trap logic need access to the current privilege mode. To avoid maintaining conflicting copies, we made `privilege_unit` the single owner of `Current_mode`. The CSR file stores the previous privilege mode in MPP or SPP.

**4. Coordinating privilege operations with the pipeline**

A trap redirect could conflict with branch prediction or pipeline stalls. We added a `TrapReady` handshake and gave accepted privilege redirects priority over normal frontend execution. The CPU integration must also prevent younger instructions from producing irreversible side effects before a trap is handled.