# Privilege Mode — CSR Development

## Architecture and Data Path

For the CSR part, we split the design into three main units: `csr_access_check`, `csr_alu` and `csr_file`.

The idea is to keep permission checking, data processing and register storage separate. This is similar to how the normal ALU and register file work, but CSR operations need additional checks because they can change important CPU state.

The CSR address is sent to the CSR file, which returns the old register value and indicates whether the register exists.

At the same time, the CSR access checker checks the current privilege mode, read-only restrictions and special access rules. The CSR ALU selects either the forwarded register operand or the zero-extended immediate and performs one of three operations:

- WRITE: `Operand`
- SET: `CSRModifyBase | Operand`
- CLEAR: `CSRModifyBase & ~Operand`

At commit, `CSRWriteEn` controls whether the new value is written to the CSR file, while `CSRRegWriteEn` controls whether the old value is written back to `rd`.

The CSR file contains the machine and supervisor CSRs, PMP and Smepmp configuration, floating-point state, interrupt state, counters and the `satp` register. In this version, `satp` is not connected to an MMU.

## Interfaces

| Interface | Purpose |
|---|---|
| `CSRAddr` | Select the CSR being accessed |
| `CSROp`, `CSRImm` | Select the operation and operand source |
| `RS1Data`, `uimm` | Register and immediate operands |
| `CSRReadReq`, `CSRWriteReq` | Requested CSR operations |
| `CSRReadData` | Return the old CSR value |
| `CSRModifyBase` | Provide the base value for read-modify-write operations |
| `CSRExists` | Indicate whether the CSR is implemented |
| `CSRIllegal`, `access_ok` | Indicate the permission-check result |
| `CSRWriteData`, `CSRWriteEn` | Update the CSR file at commit |
| `CSRResult`, `CSRRegWriteEn` | Write the old CSR value back to `rd` |
| `TrapEnter`, `MRETCommit`, `SRETCommit` | Update CSRs during trap entry and return |

## Problems and Fixes

**1. Handling CSR read and write conditions**

Not every CSR instruction performs both a read and a write. For example, CSRRS with `rs1 = x0` only reads the CSR, while CSRRW with `rd = x0` does not need to read the old value. We added separate read and write request signals instead of treating every CSR instruction in the same way.

**2. Keeping machine and supervisor CSRs consistent**

Registers such as `sstatus`, `sie` and `sip` share state with their machine-mode counterparts. Storing them separately could cause inconsistent values. We used masked views of `mstatus`, `mie` and `mip` instead of duplicating the registers.

**3. Hardware interrupt bits affecting CSR operations**

The SEIP bit in `mip` contains both software-controlled and external interrupt state. Using the normal read value for CSRRS or CSRRC could accidentally copy an external interrupt into the software-controlled bit. We introduced `CSRModifyBase` to separate the modification value from the software-visible read value.

**4. Avoiding combinational loops**

The CSR permission checker needs `CSRExists` from the CSR read multiplexer before it can generate the final access enables. Making the CSR read logic depend on these enables would create a circular dependency. We kept the CSR read multiplexer independent of the commit and write-enable signals.

**5. Handling special CSR write restrictions**

A normal register write is not enough for CSRs containing reserved fields, locked PMP entries or sticky security bits. We added writable masks, WARL logic, PMP and TOR locking checks, and special write rules for `mseccfg`.