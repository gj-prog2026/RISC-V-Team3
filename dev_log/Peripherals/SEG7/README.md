# SEG7 Development Log (Bertha)

Lets the CPU show a 6-digit hex number on the DE10-Lite's six 7-segment displays with one store. It sits at `0x10003000` and uses the same MMIO port as the GPIO. 

| Stage | Summary |
|-------|---------|
| [1](#stage-1-register) | One register holds the 24-bit value |
| [2](#stage-2-design-decisions) | Hardware turns each digit into segments |
| [3](#stage-3-testing) | Directed testbench; 21/21 pass |

## Stage 1: Register

| Offset | Register | Access |
|--------|----------|--------|
| `0x0` | Value `[23:0]`: `hex0` = `[3:0]` ... `hex5` = `[23:20]` | read / write |

## Stage 2: Design decisions

- **Decode in hardware.** Software only writes the number. The hardware turns each 4-bit digit into segments, so programs don't need their own lookup table.
- **Active-low.** The board lights a segment on 0, so I wrote the table with 1 = lit (easy to check against a diagram) and invert it once at the output. The dot stays off.
- **Errors.** Same `ok` signal as the GPIO: only a full-word access to `0x0` is allowed. Anything else raises `mmio_error` and leaves the value alone.

## Stage 3: Testing

```bash
bash tests/tb/seg7/run_seg7_tb.sh
```

![run_seg7_tb.sh: all 21 checks passed](images/seg7_tb_pass.png)

**Test summary:**

- Reset shows `000000`.
- A write reads back, keeps only 24 bits, and each display shows the right digit.
- All 16 digits `0`-`f` match the DE10-Lite table. The testbench has its own table, so a wrong segment in the RTL would be caught.
- The dots stay off.
- Every bad access raises an error and doesn't change the value.
