# Privilege Mode — Trap and Interrupt Handling

## Architecture and Data Path

We divided trap handling into four main units: `exception_unit`, `interrupt_unit`, `trap_controller_unit` and `wfi_unit`.

The exception unit handles illegal instructions, ECALL, EBREAK and taken branches or jumps with a misaligned target. It also receives fetch and data faults from `rtl/top.sv`. For instruction fetches, loads and stores/AMOs, Sv32 page faults have causes 12, 13 and 15 respectively. Access faults have causes 1, 5 and 7 for the same three access types. If PMP denies a page-table read, the MMU reports an access fault using the original request's access type and virtual address.

We check data alignment in Memory before requesting translation. A misaligned load or LR raises cause 4. A misaligned store, SC or read-modify-write AMO raises cause 6. The trap controller receives the faulting instruction's PC and the effective address for these faults.

The interrupt unit reads `mie`, `mip`, `mstatus` and `mideleg` from the CSR file. It checks which interrupts are pending, enabled and allowed under the current privilege mode, then selects an eligible interrupt according to priority.

In `rtl/top.sv`, CLINT supplies `MSIP`, `MTIP` and the 64-bit `mtime` counter. The UART interrupt drives PLIC source 1, and the PLIC drives `MEIP` and `SEIP` for its machine and supervisor contexts. Software can also set the supervisor pending bits in `mip`. The SEIP bit reads as set when either the software bit or the PLIC input is high.

The trap controller uses the current privilege mode and `medeleg` to decide whether an exception should enter M-mode or S-mode. For interrupts, it uses `InterruptToS` from the interrupt unit. It takes the handler base from `mtvec` or `stvec`. In vectored mode it adds four times the cause number for an interrupt. Synchronous exceptions enter at the base.

During trap entry, the CSR file saves the PC, cause, trap value, previous privilege mode and interrupt-enable state. The privilege unit updates the current mode on the same clock edge.

For MRET and SRET, the process is reversed. The CPU restores the saved privilege and interrupt state and redirects the PC to `mepc` or `sepc`.

We also implemented WFI in a separate sequential module to keep the waiting state independent of the trap controller.

## Interfaces

The fault inputs enter `privilege_unit` from the pipeline. Inside it, the exception and interrupt units pass their results to the trap controller, which drives the CSR file and the redirect logic.

| Interface | Purpose |
|---|---|
| `Valid`, `PC`, `Instr`, `Current_mode` | Identify the instruction at the head of the pipeline and its privilege mode. Its validity gates synchronous exception detection |
| `IllegalInstruction`, `IllegalSystem`, `CSRIllegal`, `IllegalPrivileged` | Collect failures from instruction decoding, CSR access checks and privileged instruction checks |
| `ECALL`, `EBREAK`, `InstrAddrMisaligned`, `TargetAddress` | Identify environment calls, breakpoints and misaligned control-flow targets |
| `FetchFaultValid`, `FetchFaultCause`, `FetchFaultTval` | Carry the fetch fault, cause and virtual address from Fetch to the instruction in Memory |
| `DataFaultValid`, `DataFaultCause`, `DataFaultTval` | Carry the Memory-stage fault and virtual address. Sources include alignment, the MMU, PMP, invalid CLINT accesses and atomic accesses to peripherals |
| `ExceptionValid`, `ExceptionCause` | Indicate a synchronous exception and its cause |
| `ExceptionPC`, `ExceptionTval` | Identify the faulting instruction and additional fault information |
| `MSIP`, `MTIP`, `mtime`, `MEIP`, `SEIP` | `Msip`, `Mtip` and `MTime` come from CLINT. `Meip` and `Seip` come from the PLIC |
| `mie`, `mip`, `mstatus` | Supply the per-source enables, pending bits and global interrupt-enable state |
| `InterruptValid`, `InterruptCause` | The interrupt unit identifies an eligible interrupt and its cause. Its `InterruptValid` goes directly to WFI. The trap controller receives `interrupt_accept_valid` after the boundary check |
| `InterruptToS` | Indicate a delegated supervisor interrupt |
| `InterruptRequest`, `InterruptBoundary`, `InterruptPC` | Stop fetching, identify when Decode, Execute and Memory are empty, and supply `PC_F` as the normal interrupt resume address |
| `TrapReady`, `ReturnValid`, `MRET`, `SRET` | The pipeline supplies `!Stall_M` as the grant. The controller uses `ReturnValid` with the decoded return instruction |
| `medeleg`, `mideleg` | Control trap delegation |
| `mtvec`, `stvec` | Provide trap handler addresses |
| `mepc`, `sepc` | Provide trap return addresses |
| `TrapEnter`, `TrapToS` | Trigger trap entry and select the target mode |
| `TrapPC`, `TrapCause`, `TrapTval` | Update the trap-related CSRs |
| `MRETCommit`, `SRETCommit` | Trigger a legal trap return |
| `RedirectValid`, `RedirectPC`, `TrapFlush`, `PrivilegeFlush` | The controller produces a redirect and `TrapFlush` on trap entry or return. The pipeline consumes the combined `PrivilegeFlush` from `privilege_unit` |
| `clk`, `rst`, `WFICommit`, `WFIStall`, `WFIResumePC` | The clock and reset control the WFI state. A committed WFI saves its successor PC and stalls fetch |

## Problems and Fixes

**1. Exceptions from incorrect prediction paths**

An instruction can generate an exception before the CPU knows whether it belongs to the correct execution path. We pass fetch faults and the results of checks in the Execute stage along with the instruction. We check data accesses in the Memory stage. Only a valid instruction at the commit boundary can raise a synchronous exception.

**2. Incorrect interrupt eligibility**

Checking only the global interrupt-enable bit is not enough because interrupt eligibility also depends on the current privilege mode and delegation. We separated pending, enable, delegation and privilege checks inside the interrupt-selection logic.

**3. Interrupts arriving during instruction execution**

Immediately accepting an interrupt could leave the pipeline in an inconsistent state. We use `InterruptRequest` to stop fetching and let older instructions drain. Once there is no valid head instruction, either `InterruptBoundary` or a waiting WFI allows the request through to the trap controller. The controller accepts it when `TrapReady` is high. Outstanding FPU results can delay that grant.

**4. Saving the wrong return address**

Exceptions and interrupts require different return addresses. An exception saves `ExceptionPC`, the faulting instruction's PC. After the pipeline drains, an interrupt saves `PC_F`, the next architectural PC. During WFI, `WFIResumePC` supplies the saved address.

**5. WFI wake-up and interrupt handling**

When WFI commits, `wfi_unit` saves `PC + 4` and stalls instruction fetching. A pending interrupt can wake the CPU if its individual enable bit in `mie` is set.

We kept wake-up separate from trap entry. If the interrupt is eligible, WFI holds the saved PC while it waits for `TrapEnter`. If only the individual enable is set and the global enable prevents trap entry, the CPU resumes at the saved successor PC.

## Testing and Current Status

We ran six standalone Verilator testbenches against the final CPU RTL. We tested the CLINT and PLIC interrupt sources, then checked how the privilege logic selects a trap, saves the return PC and wakes the CPU from WFI.

| Development testbench | Result with the final RTL |
|---|---|
| `exception_unit` | Passed 76 checks covering fault priority, instruction validity, cause, exception PC and trap value. |
| `clint` | Passed 149 checks covering software interrupts, timer comparison, counter rollover and stores held before commit. |
| `plic` | Passed 38 checks covering UART pending state, thresholds in both contexts, interrupt claims and completion. |
| `interrupt_unit` | Passed 9,228 checks covering pending and enabled sources, delegation, priority and the current privilege mode. |
| `trap_controller_unit` | Passed 140 checks covering trap acceptance, exception and interrupt PCs, vector selection, MRET and SRET. |
| `wfi_unit` | Passed 30 checks covering WFI entry, wake-up, delayed trap acceptance and the saved resume PC. |

In `exception_unit`, we asserted a fetch page fault and an illegal instruction together. With `Valid` high, the unit reported cause 12 and the fetch fault address. Clearing `Valid` dropped `ExceptionValid` while the fault inputs were still asserted.

![Standalone exception_unit testbench passing all 76 checks](images/exception-unit-test.png)

We set `mtimecmp` to 100 and wrote 99 to `mtime`. `MTIP` stayed low at 99 and went high on the next tick when the counter reached 100.

![Standalone clint testbench passing all 149 checks](images/clint-test.png)

For the PLIC, we enabled UART source 1 in both contexts and set its priority to 3. Raising the machine threshold to 3 cleared `MEIP` while `SEIP` stayed high.

![Standalone plic testbench passing all 38 checks](images/plic-test.png)

We tried all 64 combinations of the six supported pending bits in U-, S- and M-mode. In one U-mode case, all sources were pending. With `mie = 0x200` and `mideleg = 0x222`, the unit selected cause 9 and asserted `InterruptToS`.

![Standalone interrupt_unit testbench passing all 9228 checks](images/interrupt-unit-test.png)

We set `mtvec` to `0x101` to check both the saved PC and the handler address. An exception at `0x800` put `0x800` on `TrapPC` and redirected to `0x100`. A machine timer interrupt with `InterruptPC = 0x904` put `0x904` on `TrapPC` and redirected to `0x11C`.

![Standalone trap_controller_unit testbench passing all 140 checks](images/trap-controller-unit-test.png)

We committed WFI at `0x400`, then delayed `TrapEnter` for two cycles with an eligible timer interrupt pending. `WFIResumePC` held `0x404` throughout the wait, and `WFIStall` dropped on trap entry.

![Standalone wfi_unit testbench passing all 30 checks](images/wfi-unit-test.png)