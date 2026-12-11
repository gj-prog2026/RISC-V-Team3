# UART (16550-compatible)

The UART is the serial port the CPU uses to talk to a terminal: software writes a byte into a register and the UART sends it out on `tx_o` one bit at a time, and bytes arriving on `rx_i` are put back together and handed to software. It follows the register layout of the **16550**, the standard PC UART, so existing drivers (OpenSBI, Linux `8250`/`ns16550a`) can use it without changes.

It's a stripped-down 16550: **no FIFOs, no parity, always 8N1** (8 data bits, no parity, 1 stop bit). That's all that is needed for a boot console.

> **Status:** done and verified. `uart_top` passes 15/15.

---

## 1. Background: a UART frame

When nothing is being sent the line sits at **1** (idle). Each byte is sent as a **frame**:

```
 idle ‾‾‾‾‾|_____|  d0 |  d1 |  d2 |  d3 |  d4 |  d5 |  d6 |  d7 |‾‾‾‾‾‾‾‾‾‾‾ idle
           start                                             stop
           (0)       data bits, LSB first                    (1)
```

- **start bit** (0): the falling edge tells the receiver a frame is starting.
- **8 data bits**, least significant bit first.
- **stop bit** (1): brings the line back to idle, so the next start bit has a falling edge again.

There is no clock wire. Both sides only agree on the **baud rate** (bits per second), so the receiver has to time the bits itself and sample each one in its middle, where it's most stable.

---

## 2. Structure

![UART top structure](images/uart_top_structure.jpeg)

| Module | Kind | Job |
|---|---|---|
| `uart_reg` | sequential + mux | the software-visible registers: decodes bus reads/writes, stores the config registers, makes the read/write side-effect pulses, read-data mux |
| `uart_baud` | sequential | produces a `tick` every `divisor` clock cycles (16 ticks per bit) |
| `uart_tx` | sequential | THR holding register + transmit FSM: turns a byte into a serial frame on `tx_o` |
| `uart_rx` | sequential | synchroniser + receive FSM: turns the serial frame on `rx_i` back into a byte, sets DR/OE/FE/BI |
| `uart_status` | sequential + comb | builds LSR and IIR, decides the interrupt and drives `irq_o` |
| `uart_top` | wrapper | connects the five, ties MSR to a constant, zero-extends read data to 32 bits |

```
 wr_en_i, rd_en_i,          ┌────────────┐
 addr_i[4:2], wdata_i[7:0] ►│  uart_reg  │──► rdata_o (zero-extended to 32 bits)
                            └────────────┘
                               │   ▲  ▲
       divisor ────────────────┘   │  └──── lsr, iir ◄─────────────── uart_status
       thr_we, wbyte, lcr_frame ──────────► uart_tx                   (+ ier, iir_rd, thr_we)
       rbr_pop, lsr_rd, loopback ─────────► uart_rx
                                   └─────── rbr ◄──────────────────── uart_rx

 uart_baud ── tick ──► uart_tx, uart_rx

 uart_tx ── tx ──┬──► tx_o                 uart_tx ── thre, temt ──────► uart_status
                 └──► uart_rx (loopback)   uart_rx ── dr, oe, fe, bi ──► uart_status
 rx_i ───────────────► uart_rx             uart_status ── irq_o ───────► interrupt controller
```

---

## 3. Interface (`uart_top`)

| Port | Width | Dir | Meaning |
|---|---|---|---|
| `clk_i` / `rst_i` | 1 / 1 | in | clock (assumed 50 MHz, the DE10-Lite oscillator) and synchronous reset |
| `wr_en_i` | 1 | in | bus write this cycle |
| `rd_en_i` | 1 | in | bus read this cycle (has side effects, see section 4.3) |
| `addr_i` | 5 | in | byte offset inside the UART's 32-byte window. Only `addr_i[4:2]` is used. |
| `wdata_i` | 32 | in | write data. Only `wdata_i[7:0]` is used. |
| `rdata_o` | 32 | out | read data, `{24'b0, register}`, combinational |
| `rx_i` | 1 | in | serial input pin (asynchronous) |
| `tx_o` | 1 | out | serial output pin (registered) |
| `irq_o` | 1 | out | interrupt request, level-triggered, to the interrupt controller (PLIC) |

---

## 4. Registers (`uart_reg`)

### 4.1 Register map

Each register is 8 bits, but they sit **4 bytes apart** (`offset = addr[4:2]`), so software accesses them with plain `lw`/`sw` (in a device tree this is `reg-shift = <2>`, `reg-io-width = <4>`).

| Offset | Byte addr | DLAB = 0, read | DLAB = 0, write | DLAB = 1 |
|---|---|---|---|---|
| 0 | `0x00` | **RBR** receive buffer | **THR** transmit holding | **DLL** divisor low byte |
| 1 | `0x04` | **IER** interrupt enable | IER | **DLM** divisor high byte |
| 2 | `0x08` | **IIR** interrupt ID | **FCR** FIFO control | (same as DLAB = 0) |
| 3 | `0x0C` | **LCR** line control | LCR | |
| 4 | `0x10` | **MCR** modem control | MCR | |
| 5 | `0x14` | **LSR** line status | (ignored) | |
| 6 | `0x18` | **MSR** modem status | (ignored) | |
| 7 | `0x1C` | **SCR** scratch | SCR | |

**DLAB** (divisor latch access bit) is `LCR[7]`. Offsets 0 and 1 have two meanings each, and DLAB chooses between them: with DLAB = 1 they reach the baud-rate divisor, with DLAB = 0 the data and IER registers. This is why setting the baud rate is "write LCR = 0x80, write DLL, write DLM, write LCR = 0x03".

### 4.2 Stored registers

Only the registers with a write enable are stored here. RBR, IIR, LSR and MSR come from other modules and only pass through the read mux.

| Register | Reset | Stored bits | Used for |
|---|---|---|---|
| LCR | `0x00` | all 8 | `LCR[7]` = DLAB, `LCR[6]` = break (to `uart_tx`). The word length / stop / parity bits are stored so software reads back what it wrote, but the frame is always 8N1. |
| IER | `0x00` | `[3:0]` (upper bits forced to 0) | which interrupt causes are enabled (section 8) |
| MCR | `0x00` | `[4:0]` (upper bits forced to 0) | only `MCR[4]` = loopback is used |
| SCR | `0x00` | all 8 | scratch byte, no effect (drivers use it to check a UART is present) |
| DLL | `27` | all 8 | low byte of the baud divisor |
| DLM | `0` | all 8 | high byte of the baud divisor |

**Reset divisor.** The baud rate is `clk / (16 × divisor)`. With a 50 MHz clock and the reset divisor of 27:

```
50 000 000 / (16 × 27) = 115 741 baud     (target 115 200, error +0.47%)
```

so the UART already runs at 115200 after reset, without software touching DLL/DLM. A UART tolerates a few percent of mismatch, since the receiver re-aligns on every start bit.

FCR is not stored: there are no FIFOs, so a write to it only makes a pulse (`fcr_we_o`), which nothing uses yet.

### 4.3 Side-effect pulses

Some reads and writes do more than move data, so `uart_reg` makes one-cycle pulses for them:

| Pulse | When | Effect |
|---|---|---|
| `thr_we_o` | write to offset 0, DLAB = 0 | load THR in `uart_tx` (the byte is `wbyte_o`), clears the THRE interrupt |
| `fcr_we_o` | write to offset 2 | none (no FIFOs) |
| `rbr_pop_o` | read of offset 0, DLAB = 0 | byte taken by software: clears DR |
| `lsr_rd_o` | read of offset 5 | errors seen by software: clears OE, FE, BI |
| `iir_rd_o` | read of offset 2 | acknowledges the THRE interrupt if that is the one IIR shows |

Because reads have side effects, the bus must only raise `rd_en_i` for a load that really happens. A speculative or repeated read of RBR or LSR would lose a byte or an error flag.

The read mux itself is combinational: `rdata_byte_o` is valid in the same cycle as `rd_en_i`, and the side effects happen at the clock edge that ends the read.

---

## 5. Baud generator (`uart_baud`)

A counter that counts clock cycles up to `divisor - 1`, then wraps to 0 and outputs a one-cycle `tick`:

```
cnt:   0  1  2 ... 25 26  0  1 ...      (divisor = 27)
tick:  0  0  0 ...  0  1  0  0 ...
```

`tick` runs at **16× the baud rate**. TX and RX both count 16 ticks per bit instead of using the tick as the bit clock directly, because RX needs the finer steps to find the middle of a bit (section 7).

**Edge case.** If software makes the divisor smaller while `cnt` is already past the new `divisor - 1`, the `==` compare misses and `cnt` runs on to 65535 and wraps before the next tick, so one tick can take up to 65536 cycles. It only happens once, right after a divisor change, and only affects a frame sent during the change, which software doesn't do. `NewDivisor` in the testbench waits long enough for it.

---

## 6. Transmitter (`uart_tx`)

### 6.1 THR and THRE / TEMT

Software writes the byte to send into **THR** (transmit holding register). `thr_full` records that THR holds a byte that hasn't gone out yet.

When the FSM is idle, THR holds a byte and a tick arrives (`load`), the byte is copied into the **shift register** and `thr_full` is cleared. THR is then free again while the frame is still being shifted out, so software can write the next byte straight away. Together, THR and the shift register give **double buffering** and the line can send frames back to back.

| Flag | Equation | Meaning to software |
|---|---|---|
| THRE (`LSR[5]`) | `~thr_full` | THR is empty: you may write the next byte |
| TEMT (`LSR[6]`) | `~thr_full & (state == IDLE)` | THR **and** the shift register are empty: everything has been sent |

Writing THR while THRE = 0 overwrites the waiting byte, so software must check THRE (or wait for the THRE interrupt) first.

### 6.2 TX FSM

Parity was removed (not needed for booting Linux), so the FSM has 4 states. Each bit lasts 16 ticks; `bit_done = tick & (cnt == 15)` marks the end of a bit.

| State | `tx` | Next state |
|---|---|---|
| `IDLE` | 1 | `START` on `load` |
| `START` | 0 | `DATA` on `bit_done` |
| `DATA` | `shift[0]` (shift right on every `bit_done`, so the LSB goes first) | `STOP` on `bit_done` with `bit_idx == 7` |
| `STOP` | 1 | `IDLE` on `bit_done` |

`load` only happens on a tick, so the start bit begins on a tick boundary and every bit is exactly `16 × divisor` cycles long (`TxBitTiming` checks this).

### 6.3 Registered output

`tx_o` comes from a flip-flop, not straight from the `case` on the state. It leaves the chip, so it must not show the glitches that combinational logic makes while the state and shift register change. Registering it delays the whole frame by one cycle, which doesn't matter.

The flip-flop also handles **break** (`LCR[6]`): while it is set, `tx_o` is held at 0, which the other end sees as a break.

---

## 7. Receiver (`uart_rx`)

### 7.1 Input mux and synchroniser

```
rx_src = loopback ? tx : rx_i        // MCR[4] = 1: listen to our own transmitter
```

`rx_i` comes from outside and isn't synchronised to `clk`, so it can change right at a clock edge and send a flip-flop metastable. It goes through **two flip-flops** (`rx_meta` → `rx_sync`) before any logic uses it. Both reset to 1, since the idle line is 1; resetting to 0 would look like a start bit.

### 7.2 Sampling in the middle of the bit

`cnt` counts ticks within a bit. A bit is **sampled** when `sample = tick & (cnt == 7)`:

```
falling edge seen
   │
   ▼  tick: 0  1  2  3  4  5  6  7  8 ... 15  0  1 ... 7  ...
      │◄──────── start bit ──────────────►│◄──── d0 ────...
                              ▲                      ▲
                       sample (mid start)      sample (mid d0), 16 ticks later
```

- The falling edge is seen in `IDLE`, where `cnt` is held at 0.
- The **8th** tick after that is the middle of the start bit.
- `cnt` is 4 bits, so it wraps 15 → 0 by itself and the next `cnt == 7` is exactly 16 ticks (one bit) later: the middle of the next bit.

The edge is only seen to within one tick (1/16 of a bit), so the sample point is at 7/16–8/16 of the bit: close enough to the middle.

### 7.3 RX FSM

All state changes happen on `sample`, in the middle of a bit:

| State | What happens | Next state |
|---|---|---|
| `IDLE` | wait for `rx_sync = 0` | `START` |
| `START` | check the start bit in its middle | `IDLE` if the line is 1 again (a **false start**, i.e. a glitch), else `DATA` |
| `DATA` | shift `rx_sync` into the MSB of `shift` (so after 8 bits the first, LSB, bit is in `shift[0]`), `bit_idx++` | `STOP` after the 8th bit |
| `STOP` | sample the stop bit, `frame_received` | `IDLE` |

The FSM leaves `STOP` in the **middle** of the stop bit instead of at its end. That leaves half a bit to get back to `IDLE` and catch the next start bit, even if the transmitter's clock is a little faster than ours.

### 7.4 Status flags

`frame_received = (state == STOP) & sample` means a whole frame has arrived. At that moment:

| Flag | Set when | Cleared by | Meaning |
|---|---|---|---|
| DR (data ready) | every frame | RBR read (`rbr_pop`) | a byte is waiting in RBR |
| OE (overrun error) | a frame arrives while DR = 1 | LSR read | a byte was lost because software didn't read the previous one in time |
| FE (framing error) | stop bit = 0 | LSR read | the frame doesn't end correctly, usually a baud-rate mismatch |
| BI (break interrupt) | stop bit = 0 **and** all 8 data bits = 0 | LSR read | the line was held low for a whole frame (break) |

These are flip-flops, not combinational outputs: `frame_received` is one clock cycle long, but software may read LSR thousands of cycles later, so the flags have to stay set until software has seen them.

On an overrun the **old byte is kept** in RBR and the new one is thrown away (`if (~dr) rbr <= shift`). The 16550 overwrites RBR with the new byte instead. Either way one byte is lost and OE tells software so.

If a clear and a new frame happen in the same cycle, the new frame wins (its assignments come later in the `always_ff`), so a flag is never lost.

After a framing error the line is still low, so the receiver sees that as the next start bit and receives another (garbage) frame. This is what a real 16550 does too.

---

## 8. Status and interrupts (`uart_status`)

### 8.1 LSR (line status register)

```
LSR = {0, TEMT, THRE, BI, FE, 0, OE, DR}
bit    7    6     5    4   3  2   1   0
```

Bit 2 (parity error) is 0 because there is no parity, and bit 7 (FIFO error) is 0 because there are no FIFOs. After reset LSR = `0x60` (THR and transmitter empty).

### 8.2 Interrupts instead of polling

Without interrupts, software has to **poll** LSR in a loop until THRE (or DR) is set. With interrupts the CPU can do other work: the UART raises `irq_o` when it needs attention, and software only gives it the next byte when it is interrupted.

IER chooses which causes may interrupt. IIR tells software the most important pending one. The IDs come from the 16550 datasheet:

| Priority | Cause | Condition | IIR[3:0] | Cleared by |
|---|---|---|---|---|
| 1 (highest) | receiver line status | `(OE \| FE \| BI) & IER[2]` | `0110` | LSR read |
| 2 | received data available | `DR & IER[0]` | `0100` | RBR read |
| 3 | THR empty | `thre_int & IER[1]` | `0010` | THR write, or IIR read while IIR shows `0010` |
| | none pending | | `0001` | |

```
IIR   = {4'b0000, id}       // IIR[7:4] = 0: no FIFOs
irq_o = ~id[0]              // id[0] = 1 only when nothing is pending
```

The modem status interrupt (`IER[3]`, ID `0000`) is never raised, since MSR is a constant.

### 8.3 The THRE interrupt

DR and the error flags are **levels**: they stay set until software deals with them, so the interrupt can just be "flag & enable". THRE is different: THR stays empty for as long as there is nothing to send, so a plain `THRE & IER[1]` would keep interrupting forever once software has nothing more to send.

So the 16550 latches the THRE interrupt (`thre_int`) on an **event** and clears it once software has seen it:

- **set** when THRE goes 0 → 1 (`thre_rise`: the byte has moved into the shift register, THR can take the next one), or when `IER[1]` goes 0 → 1 while THRE is already 1 (`ier1_rise`: software just enabled the interrupt and THR is already empty).
- **cleared** when software writes THR (it has given the next byte), or reads IIR **while IIR is showing THRE** (`id == 0010`) as the cause.

The edges come from comparing the signal with its value one cycle earlier (`thre_prev`, `ier1_prev`). `thre_prev` resets to 1, because THR is empty after reset and that is not a new event.

The clear checks `id`, so reading IIR while a higher-priority cause is showing does **not** acknowledge a THRE interrupt that software hasn't been told about yet. `IrqPriority` in the testbench checks this order.

---

## 9. Modem status (`uart_top`)

The DE10-Lite has no modem lines, so MSR is a constant:

```
MSR = 8'b1011_0000
         │ ││
         │ │└── [4] CTS: clear to send (allowed to send)
         │ └─── [5] DSR: data set ready (other end switched on)
         └───── [7] DCD: carrier detect (connected to the other end)
```

In theory nothing reads it. But if a driver turns on hardware flow control by accident, it waits for CTS = 1 before sending. Tying MSR as if a modem is always there, switched on and ready means it never gets stuck in that wait.

---

## 10. Verification

Verilator + GoogleTest, built with `-Wall --assert`.

```bash
cd tests/tb/uart && ./verify_uart_top.sh
```

### 10.1 Testbench helpers

The testbench (`uart_top_tb.cpp`) talks to the UART only through its ports, the way the CPU and the outside world would:

| Helper | Does |
|---|---|
| `write(off, data)` / `read(off)` | a one-cycle bus write/read at `off × 4`. `read` samples `rdata_o` before the clock edge, then lets the side effects happen at the edge. |
| `set_divisor(d)` | DLAB = 1, write DLL/DLM, DLAB = 0 with LCR = `0x03` |
| `poll_lsr(mask, n)` | reads LSR up to `n` times until a bit in `mask` is set (like a polling driver) |
| `drive_frame(b, stop)` | acts as an external transmitter on `rx_i`: start, 8 bits LSB first, stop bit (0 to force a framing error) |
| `capture_tx(max)` | acts as an external receiver on `tx_o`: waits for the start bit, samples every bit in its middle |

### 10.2 Tests

| Test | Checks |
|---|---|
| `ResetState` | LSR = `0x60`, IIR = `0x01`, MSR = `0xB0`, LCR = IER = 0, `tx_o` = 1, no IRQ |
| `ReadDataUpperBitsZero` | `rdata_o` is the register zero-extended to 32 bits |
| `TxSendsFrame` | writing `0x41` to THR puts a correct frame (data `0x41`, stop = 1) on `tx_o` |
| `TxBitTiming` | the start bit lasts exactly `16 × 27` cycles |
| `ThreBeforeTemt` | THRE rises when the byte moves to the shift register, TEMT only after the whole frame (> 9 bit times later) |
| `LoopbackRoundTrip` | MCR[4] = 1: `0x41, 0x00, 0xFF, 0x55, 0xA5` each come back through RX with no errors, and reading RBR clears DR |
| `RxReceivesFrame` | a frame driven on `rx_i` arrives in RBR with DR set and no errors; reading RBR clears DR |
| `RxIgnoresGlitch` | a 50-cycle low pulse (much shorter than half a bit) is rejected as a false start, and a real frame after it is still received |
| `RxFramingError` | stop bit = 0 sets FE (not BI), the byte is still in RBR, and reading LSR clears FE |
| `RxBreak` | all zeros with stop bit = 0 sets BI, FE and DR |
| `RxOverrunKeepsOldByte` | a second frame before RBR is read sets OE and keeps the first byte; RBR + LSR reads clear DR and OE |
| `IrqRxData` | with IER[0], a received byte raises `irq_o` with IIR = `0x04`; reading RBR drops it |
| `IrqThre` | enabling IER[1] while THR is already empty raises the THRE interrupt; reading IIR acknowledges it; a THR write raises it again when the byte moves out |
| `IrqPriority` | with errors + data + THRE enabled: IIR shows line status (`0x06`) first, then received data (`0x04`), then none (`0x01`) |
| `NewDivisor` | divisor 13: a bit lasts `16 × 13` cycles (allowing for the counter wrap in section 5), and loopback still works at the new rate |

![uart_top testbench passing (15 tests)](images/verify_uart_top_pass.png)

---

## 11. Differences from a real 16550

| Feature | Here |
|---|---|
| FIFOs (16-byte TX/RX) | none, a single byte each way (16450 behaviour). FCR writes are ignored and `IIR[7:6] = 0`, so drivers see that there are no FIFOs. |
| Word length, stop bits, parity (`LCR[5:0]`) | stored but ignored, always 8N1 |
| Overrun | keeps the old byte instead of overwriting it |
| Loopback | RX listens to TX inside the UART, but `tx_o` still drives the pin (the 16550 holds its output at 1 in loopback) |
| Modem lines / modem status interrupt | not implemented, MSR is a constant `0xB0` |
| Character timeout interrupt | not needed without an RX FIFO |

---

## 12. Next steps

- **Memory map:** give the UART a base address in the SoC address map, decode `wr_en_i`/`rd_en_i` from the LSU's uncached accesses, and make sure loads to it are never speculative (section 4.3).
- **Interrupt:** connect `irq_o` to the PLIC so the S-mode console driver can use interrupts instead of polling.
- **Device tree:** describe it as `ns16550a` with `reg-shift = <2>`, `reg-io-width = <4>` and `clock-frequency = <50000000>`.
- **FPGA:** connect `tx_o`/`rx_i` to the DE10-Lite GPIO pins and a USB-serial adapter, and check the output on a terminal at 115200 baud.
