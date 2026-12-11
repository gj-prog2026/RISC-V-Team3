# Privilege Mode — CSR Development

## Architecture and Data Path

For the CSR part, we split the design into three main units: `csr_access_check`, `csr_alu` and `csr_file`.

The idea is to keep permission checking, data processing and register storage separate. This is similar to how the normal ALU and register file work, but CSR operations need additional checks because they can change important CPU state.

In the Memory stage, `sysdec_M` decodes `Instr_M` and sends the 12-bit CSR address to the privilege unit. The CSR file returns the old register value and indicates whether the register exists.

At the same time, the CSR access checker checks the current privilege mode, read-only restrictions and special access rules. The CSR ALU selects either the forwarded register operand or the zero-extended immediate and performs one of three operations:

- WRITE: `Operand`
- SET: `CSRModifyBase | Operand`
- CLEAR: `CSRModifyBase & ~Operand`

At commit, `NormalCommit` drives the access checker's `Commit` input. A legal write updates the CSR file through `CSRWriteEn` in Memory. When a CSR instruction writes `rd`, `pipe_MW` carries the old value and its write enable into Writeback. The CPU gates the register file's write port with `RegWrite_W` and `NewWriteback_W` so a stalled instruction writes its destination only once.

The CSR file contains the machine and supervisor CSRs, PMP and Smepmp configuration, floating-point state, interrupt state, counters and the `satp` register. In `rtl/top.sv`, the Sv32 MMU receives the mode bit (`satp[31]`) through `SatpMode` and the root page table's physical page number (`satp[21:0]`) through `SatpPPN`. The full-width `satp` output on `privilege_inst` is left open. When SFENCE.VMA commits, `SfenceCommit` is registered as `MmuSfence`, which flushes the instruction and data TLBs one cycle later.

## Interfaces

The CSR file, access checker and ALU exchange the read value, modification base and write data inside `privilege_unit`. The CPU pipeline connects to the request and writeback ports on the enclosing unit.

| Interface | Purpose |
|---|---|
| `clk`, `rst` | Clock and reset the architectural state in `csr_file` |
| `Valid`, `CSRValid`, `Commit` | The checker receives `head_valid`, the Memory-stage CSR decode and `NormalCommit` from `privilege_unit` |
| `CSRAddr` | Select the CSR using the address from `sysdec_M` |
| `CSROp`, `CSRImm` | Select the operation and operand source |
| `RS1Data`, `uimm` | Use `RS1Data_M`, latched from `FwdA_E`, or zero-extend the five bits from `Instr_M[19:15]` |
| `CSRReadReq`, `CSRWriteReq`, `CSRRegWriteReq` | `CsrRead_M` and `CsrWrite_M` request a read or write. The decoder's `CSRRegWrite` output reaches the checker through `CsrRd_M` |
| `Current_mode`, `mstatus`, `mcounteren`, `scounteren` | Check minimum privilege, S-mode access to `satp` under TVM, floating-point CSR access under FS and counter permissions |
| `CSRReadData` | Return the old CSR value |
| `CSRModifyBase` | Provide the base value for read-modify-write operations |
| `CSRExists` | Indicate whether the CSR is implemented |
| `CSRIllegal`, `access_ok` | Indicate the permission-check result |
| `CSRReadEn` | Indicate an accepted architectural read. The exported port is open in `rtl/top.sv`. The read multiplexer responds to the address combinationally |
| `CSRWriteData`, `CSRWriteEn` | Update the CSR file at commit |
| `CSRResult`, `CSRRegWriteEn` | `CSRResult_M` supplies the old value to `ALUResultMW`. `CSRRegWriteEn_M` supplies the write enable to `RegWriteMW` |
| `TrapEnter`, `TrapToS`, `TrapPC`, `TrapCause`, `TrapTval` | On trap entry, save the PC, cause and trap value in the machine or supervisor CSRs and update `mstatus` |
| `mcause`, `mtval`, `scause`, `stval` | Software reads the saved cause and trap value by CSR address. The dedicated outputs on `csr_file_inst` are open |
| `MRETCommit`, `SRETCommit`, `Retire` | Restore the saved status on a legal return. `Retire` increments `minstret` for normal commits and legal returns when counting is enabled |
| `MSIP`, `MTIP`, `MEIP`, `SEIP`, `mtime` | CLINT supplies the software and timer interrupt inputs and the counter for `time` and `timeh`. The PLIC supplies the external interrupt inputs |
| `mie`, `mip`, `medeleg`, `mideleg`, `mtvec`, `stvec`, `mepc`, `sepc` | Supply interrupt enables and pending bits, delegation, handler vectors and return PCs to the interrupt and trap units |
| `satp`, `SatpMode`, `SatpPPN`, `SFENCE_VMACommit` | `privilege_unit` splits the stored `satp` value for the MMU's `satp_mode_i` and `satp_ppn_i`. A committed fence drives the registered TLB flush |
| `pmpcfg`, `pmpaddr`, `mseccfg` | Configure the fetch, data and page-table walk checkers inside `privilege_unit`. The unit's configuration outputs are open in the CPU top level |
| `FPUFlagsValid`, `FPUFlags`, `FPUStateDirty` | When `FlagsValid` is high, the CSR file accumulates `Flags`. Its dirty input receives `FPDirtyCommit` for a committed instruction that modifies floating-point state |
| `frm`, `fflags` | `frm` drives the FPU rounding mode. Software reads the accrued flags through `fflags` or `fcsr`, including flags arriving that cycle. The separate `fflags` output on `privilege_inst` is open |

## Problems and Fixes

**1. Handling CSR read and write conditions**

Not every CSR instruction performs both a read and a write. For example, CSRRS with `rs1 = x0` only reads the CSR, while CSRRW with `rd = x0` does not need to read the old value. We added separate read and write request signals instead of treating every CSR instruction in the same way.

**2. Keeping machine and supervisor CSRs consistent**

Registers such as `sstatus`, `sie` and `sip` share state with their machine-mode counterparts. Storing them separately could cause inconsistent values. We used masked views of `mstatus`, `mie` and `mip` instead of duplicating the registers.

**3. Hardware interrupt bits affecting CSR operations**

The SEIP bit in `mip` is set when either `mip_sw[9]` or the PLIC's `SEIP` input is high. Using the normal read value for CSRRS or CSRRC could accidentally copy a PLIC interrupt into the software-controlled bit. For `mip`, we take bit 9 of `CSRModifyBase` from `mip_sw[9]` so a read-modify-write updates only the software bit at that position.

**4. Avoiding combinational loops**

The CSR permission checker needs `CSRExists` from the CSR read multiplexer before it can generate the final access enables. Making the CSR read logic depend on these enables would create a circular dependency. We kept the CSR read multiplexer independent of the commit and write-enable signals.

**5. Handling special CSR write restrictions**

A normal register write is not enough for CSRs containing reserved fields, locked PMP entries or sticky security bits. We added writable masks, WARL logic, PMP and TOR locking checks, and special write rules for `mseccfg`.

## Testing and Current Status

We ran three Verilator testbenches against the final CPU RTL to check CSR permissions, operand handling and register updates. We tested `csr_file` first with its standalone parameters and then with `HAS_M`, `HAS_A` and `HAS_F` enabled as in the integrated CPU.

| Development testbench | Result with the final RTL |
|---|---|
| `csr_access_check` | Passed 410 checks covering privilege levels, read-only CSRs, counter permissions and commit enables. |
| `csr_alu` | Passed 66 checks covering register and immediate operands, WRITE, SET and CLEAR, and the old CSR value returned to `rd`. |
| `csr_file` | Passed 177 standalone checks and 191 with the integrated parameters. The bench covered supervisor CSR aliases, interrupt bits, trap entry and PMP write restrictions. |

We used the read-only `mhartid` CSR to check access in M-mode. A write request raised `CSRIllegal` even with `Commit` low. With only a read requested, the access was legal.

![Standalone csr_access_check testbench passing all 410 checks](images/csr-access-check-test.png)

For `csr_alu`, we set `CSRModifyBase` to `0x80000015` and the immediate to `0x1F`. SET produced `0x8000001F` and CLEAR produced `0x80000000`. With a zero immediate, both operations preserved the original base.

![Standalone csr_alu testbench passing all 66 checks](images/csr-alu-test.png)

In the `csr_file` test, we wrote `0x22` to `mip` with all four hardware interrupt inputs high. A read returned `0xAAA`, and `CSRModifyBase` was `0x8AA`. The values differed at bit 9, where the read included the external `SEIP` input.

![csr_file testbench passing 177 standalone checks and 191 integrated checks](images/csr-file-test.png)