# Privilege Mode — Trap and Interrupt Handling

## Architecture and Data Path

We divided trap handling into four main units: `exception_unit`, `interrupt_unit`, `trap_controller_unit` and `wfi_unit`.

The exception unit handles synchronous exceptions, including illegal instructions, ECALL, EBREAK, misaligned branch or jump targets and access faults from the PMP checks. It collects the exception information and passes the cause, faulting PC and trap value to the trap controller. This version does not report page faults or misaligned data accesses.

The interrupt unit reads `mie`, `mip`, `mstatus` and `mideleg` from the CSR file. It checks which interrupts are pending, enabled and allowed under the current privilege mode, then selects an eligible interrupt according to priority. The hardware interrupt inputs are tied to zero in `top.sv`, but software can still set the supervisor interrupt pending bits in `mip`.

The trap controller uses the current privilege mode and `medeleg` to decide whether an exception should enter M-mode or S-mode. For interrupts, it uses `InterruptToS` from the interrupt unit. It calculates the handler address using `mtvec` or `stvec` and generates the CSR update and pipeline redirect signals.

During trap entry, the CSR file saves the PC, cause, trap value, previous privilege mode and interrupt-enable state. The privilege unit updates the current mode on the same clock edge.

For MRET and SRET, the process is reversed. The CPU restores the saved privilege and interrupt state and redirects the PC to `mepc` or `sepc`.

We also implemented WFI in a separate sequential module to keep the waiting state independent of the trap controller.

## Interfaces

| Interface | Purpose |
|---|---|
| `ExceptionValid`, `ExceptionCause` | Indicate a synchronous exception and its cause |
| `ExceptionPC`, `ExceptionTval` | Identify the faulting instruction and additional fault information |
| `InterruptValid`, `InterruptCause` | Identify an eligible interrupt |
| `InterruptToS` | Indicate a delegated supervisor interrupt |
| `InterruptBoundary`, `InterruptPC` | Provide a safe interrupt boundary and resume address |
| `medeleg`, `mideleg` | Control trap delegation |
| `mtvec`, `stvec` | Provide trap handler addresses |
| `mepc`, `sepc` | Provide trap return addresses |
| `TrapEnter`, `TrapToS` | Trigger trap entry and select the target mode |
| `TrapPC`, `TrapCause`, `TrapTval` | Update the trap-related CSRs |
| `MRETCommit`, `SRETCommit` | Trigger a legal trap return |
| `RedirectValid`, `RedirectPC`, `TrapFlush` | Redirect the frontend and flush the pipeline |
| `WFICommit`, `WFIStall`, `WFIResumePC` | Manage waiting and resuming execution |

## Problems and Fixes

**1. Exceptions from incorrect prediction paths**

An instruction can generate an exception before the CPU knows whether it belongs to the correct execution path. We pass fetch faults and the results of checks in the Execute stage along with the instruction. We check data accesses in the Memory stage. Only a valid instruction at the commit boundary can raise a synchronous exception.

**2. Incorrect interrupt eligibility**

Checking only the global interrupt-enable bit is not enough because interrupt eligibility also depends on the current privilege mode and delegation. We separated pending, enable, delegation and privilege checks inside the interrupt-selection logic.

**3. Interrupts arriving during instruction execution**

Immediately accepting an interrupt could leave the pipeline in an inconsistent state. We separated the interrupt request from interrupt acceptance. The pipeline must reach a safe boundary before the trap controller accepts the interrupt.

**4. Saving the wrong return address**

Exceptions and interrupts require different return addresses. An exception normally saves the faulting instruction's PC, while an interrupt saves the next architectural PC. We added separate exception and interrupt PC paths to avoid returning to the wrong instruction.

**5. WFI wake-up and interrupt handling**

When WFI commits, `wfi_unit` saves `PC + 4` and stalls instruction fetching. A pending interrupt can wake the CPU if its individual enable bit in `mie` is set.

We also separated waking the CPU from taking a trap, since an interrupt may wake WFI without being eligible for immediate trap entry.