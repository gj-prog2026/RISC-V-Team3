# Development Log – PLIC

## Architecture and Data Path

We designed a minimal Platform-Level Interrupt Controller (PLIC) to handle external interrupts from the UART. Since our CPU has one external interrupt source and a single hart, we kept the gateway and both interrupt contexts in one module.

We instantiated the `plic` module from `rtl/privilege_mode/plic.sv` as `plic0` in `rtl/top.sv`. Its MMIO registers connect to the Memory (M) stage, and its interrupt notifications pass through `privilege_inst` to the CSR file.

We organised the internal logic around the path of a UART interrupt.

- Interrupt gateway
- Register storage
- Interrupt notification
- Interrupt claim
- Interrupt completion

The gateway uses a three-state FSM with `IDLE`, `PENDING` and `IN_SERVICE` states.

When the gateway samples a high UART IRQ on a rising edge in `IDLE`, it moves to `PENDING` and holds the request until the CPU claims it. After a successful claim, the gateway moves into `IN_SERVICE` and waits for the CPU to complete the interrupt.

We also implemented separate Machine and Supervisor contexts. Each context has its own enable bit and 3-bit threshold. Both share the same pending state and 3-bit UART priority. Reset clears the enables, thresholds and priority and returns the gateway to `IDLE`.

The PLIC generates MEIP and SEIP by checking the pending state, interrupt enable and whether the interrupt priority is higher than the corresponding threshold. The CPU interrupt unit then decides whether the interrupt should actually be taken.

## Interfaces

| Interface | Description |
|---|---|
| `clk_i`, `rst_i` | Connected to `clk` and `rst`. The reset is synchronous and active high. |
| `uart_irq_i` | Level-sensitive interrupt request from `uart0.irq_o`, connected through `UartIrq`. |
| `wr_en_i` | Driven by `IsPlic_M && MemWrite_M && !MemKill_M && !Stall_M`. A register write takes effect on the rising edge when the store leaves the M stage. |
| `rd_en_i` | Driven by `IsPlic_M && LoadM_M && !Stall_M`. `LoadM_M` already excludes killed loads. A read of a claim register uses this enable to advance the gateway. |
| `addr_i` | 32-bit register offset from base `0x0C000000`, formed by zero-extending `DataPA_M[25:0]`. |
| `wdata_i` | 32-bit store data from `WriteData_M`. |
| `rdata_o` | Combinational register data or claim ID returned to `ReadData_M` through `PlicRData_M`. |
| `meip_o` | Machine external interrupt notification, routed through `Meip` to `mip[11]`. |
| `seip_o` | Supervisor external interrupt notification, routed through `Seip`. The CSR file ORs it with `mip_sw[9]` to form `mip[9]`. |

The final CPU uses the default `UART_IRQ_ID` of `1`. The shared UART priority register is at offset `0x0004`, and the pending register is at `0x1000`. Bit 1 represents the UART in the pending register and in both enable registers. The context registers use the following offsets from the PLIC base.

| Register | Machine context | Supervisor context |
|---|---|---|
| Enable | `0x2000` | `0x2080` |
| Threshold | `0x200000` | `0x201000` |
| Claim / complete | `0x200004` | `0x201004` |

Unmapped offsets read as zero, and the register decoder ignores writes to them.

## Problems and Fixes

**Repeated interrupt requests**

The UART interrupt is level-sensitive, meaning that its IRQ signal can remain high while the CPU is handling the interrupt. Directly connecting this signal to the pending bit could cause the same interrupt to be repeatedly reported.

We handled this using the gateway FSM. Once an interrupt is claimed, the gateway stays in `IN_SERVICE` until a valid completion is received.

**Losing pending interrupts**

The UART IRQ might go low before the CPU claims the interrupt. If the pending bit simply followed the UART signal, the request could be lost.

We made the pending state independent of the current UART IRQ level. Once a request is recorded, it remains pending until a successful claim.

**Separating claim and completion**

The claim register can already show the eligible interrupt ID while a load is stalled. The gateway moves from `PENDING` to `IN_SERVICE` on the rising edge when `rd_en_i` is high, `addr_i` selects the context's claim register and the UART is eligible for that context.

While the gateway is in `IN_SERVICE`, a completion takes effect on a rising edge when `wr_en_i` is high, `addr_i` selects the claim/complete register of a context that has the UART enabled, and the full 32-bit value on `wdata_i` equals `UART_IRQ_ID`. If the UART IRQ is still high at that edge, the gateway goes straight back to `PENDING`. If it is low, the gateway returns to `IDLE`.

**Priority threshold and claim logic**

A context can claim the UART interrupt when it is pending, that context has enabled it and `priority_uart` is nonzero. Its claim register reads as `UART_IRQ_ID` when all three conditions hold and returns zero otherwise.

We apply the threshold only when generating MEIP or SEIP. For example, with priority and threshold both set to 3, an enabled context can claim a pending UART interrupt even though its notification stays low.

**Duplicate claims between M-mode and S-mode**

Since both contexts can access the same interrupt source, using separate pending bits could allow the same request to be claimed twice.

We used one shared pending state, so a successful claim from either context also removes the request from the other context. The gateway records only the shared `IN_SERVICE` state, so either context that currently has the UART enabled can complete the request.

## Testing and Current Status

We ran the `plic` Verilator testbench with the UART on source 1. We drove `uart_irq_i` directly and used the Machine and Supervisor MMIO registers to check how both contexts handle the same request.

| Development testbench | Result with the final RTL |
|---|---|
| `plic` | Passed 38 checks covering reset, pending requests, per-context enables and thresholds, interrupt claims and completion. |

We enabled source 1 in both contexts at priority 3. With the Machine threshold set to 3 and the Supervisor threshold to 4, `meip_o` and `seip_o` were both low. The Machine claim still returned `1` and cleared the shared pending bit. The next Supervisor claim returned `0`.

![Standalone plic testbench passing all 38 checks](images/plic-test.png)