# Stage 1 development log

[FPU dev log index](../README.md)
Stage 1 involves coming up with the general structure of the FPU and the ports it requires to work.

Current plan is to build the FPU in a standalone module before integrating to the pipelined cpu core.

This development log will include: the general structure of the FPU, the CPU core and FPU respective responsibilities, the port list, some design choices and reference.

## What is floating point number
It is equivalent to the way of how computers represent exponential numbers so that they can undergo more complicated arithematic operations and reach results of a larger scale.

Below is how IEEE define floating point numbers:

![IEEE 754 definition of a floating-point number](images/IEEE754_2019_fp_def.png)

This is essentially giving the following formula:

![FP32 bits to decimal value formula](images/fp_number_32_bit_to_dec_value_formula.jpeg)

In RISC-V, 32-bit binary number is interpreted in the following structure for floating point operations:

![FP32 bit layout: sign, exponent, mantissa](images/fp_number_32bit_struct.jpeg)

The two extreme exponent values are reserved for the following cases:

| Exponent field | Mantissa | Meaning |
|---|---|---|
| 0   | 0     | ±0 |
| 0   | ≠ 0   | **subnormal**: 0.mantissa × 2^−126 (no hidden 1; fills the gap near zero) |
| 1–254 | any | normal number |
| 255 | 0     | ±∞ |
| 255 | ≠ 0   | **NaN** (not a number). Bit 22 = 1 means *quiet* NaN (qNaN). Bit 22 = 0 means *signalling* NaN (sNaN), which raises the invalid flag when used. |

RISC-V says any NaN result is the **canonical NaN `0x7FC00000`**, no matter which NaN came in.

> Note: the meaning of subnormal value will be touched on the following section

## Classification of numbers in FPU
As previous section mentioned, floating point numbers have different classes which need to be determined by the FPU for operations:
1. +/- 0
2. +/- inf
3. sybnormal (as we have seen in previous section)
4. NaN (variants: sNaN and qNaN which will be worked on in class unit)

## General Structure within FPU

The FPU should include the following modules:

### 1. FMA (pipelined to increase clock frequency)
This was inspired by the pipeline learnt in lectures. Computations need to be fast and to achieve that, clock frequency must be high. For my FPU, I decided to prioritize performance over size as the course has focused more on techniques that improve performance such as pipeline, so I think it will be quicker to implement with this consideration in mind.

The internal pipeline of the FMA however would not have a hazard unit like in the CPU core because the conflicts and hazards would have been resolved by the core's hazard unit through the use of signals: flush and stall. Hence, I can break the operation in FMA into 5 stages by just adding a register between each pair of adjacent stages.

### 2. Div/Sqrt unit (multi-cycled but not pipelined)
It is decided pipeline is unnecessary here because the number of occasions that require division or square root operation is less than fused multiply and addition instructions. Besides, division and sqrt root operations rely mostly on shifting not addition so the cost of running div/sqrt instruction is less than that of fma.
However, a lot of cycles are still required to run division or square root so to maintain a lower clock frequency, a multicycle structure is implemented

### 3. Conversion
Conversion operations (from integer to floating point and the other way round) are simpler than div/sqrt or the fma instructions. Hence, it was decided to have a single-cycled structure. However after considering the time taken for a long combinational logic path and the fact two stages can be well defined (convert then round), it was, in the end, a two-cycled structure.

### 4. simple ops(single-cycled)
Simple operations (i.e. MAX/MIN which are non-computational operations) do not take as much time nor number of cycles as div/sqrt nor fma instructions. Hence, it was decided to be single-cycled (which adhered to the plan)

### 5. round-robin arbiter (handles which unit's value to output)
Because there are several units in the FPU, the CPU needs a way to decide which value to output without starving one of the operations. The solution round-robin arbiter implementation was chosen which must be credited to CVFPU for inspiration. I believed ordering did not matter as it would add unnecessary logic to it and overcomplicate the hardware. Besides not every instruction would run FPU and even if that is the case, waiting 5 cycles is the worst case scenario, which if clock frequency is fast enough, is acceptable

I compared the round-robin arbiter and the "ticket lock" hardware implementation (learnt in Software System lectures) and in the end chose to use round-robin arbiter as the hazard unit in CPU core which handles data hazard would have handled the problem with dependent instructions so no need for FIFO order implementation in the FPU output.

## Units in the Core related to FPU

### Floating-point register

The core has a separate FP register file f0-f31 as specified in the spec:

![FP register file from the spec](images/fpu_fp_regfile_spec.png)

![Spec on split integer and FP register files](images/fpu_regfile_spec_split_registers.png)

For our team, aside from adhering to the spec, the integration complexity of FPU into the core is greatly reduced and it is easier to debug, which is critical to this project as we want to spend more time learning the hardware architecture over debugging.

### fflags/frm/fcsr CSRs (Zicsr)

fflags refer to the exception flags: NV, DZ, OF, UF, NX.

![fflags bits from the spec](images/fpu_fflags_spec.png)

frm refers to the rounding modes:

![Rounding mode encodings from the spec](images/fpu_rounding_mode.png)

The control unit in the cores needs to decide the rounding mode if `frm == 3'b111` and the core cannot send the invalid frm to FPU. My design assumed these are resolved in the core.

The fields mentioned above are stored in control state register of floating point number, with the structure from spec as below:

![fcsr layout from the spec](images/floating_point_csr.png)

### Hazard Unit
The hazard unit handles all data hazard (including ones related to FPU operations). It uses the scoreboard to manage data flow in the FPU. It checks sources and destination.

## Port List

```systemverilog
module fpu_top
  import fpu_pkg::*;
(
    input  logic                  clk_i,
    input  logic                  rst_i,          // active-high, synchronous
    input  logic                  flush_i,        // drop every in-flight op (all four units) (like rst but not at boot)

    //---------- inputs from the core ----------//
    input  logic [DATA_WIDTH-1:0] operands_i [3], // [0] = rs1, [1] = rs2, [2] = rs3 (rs1 holds the integer for I2F)
    input  fpu_op                 op_i,           // picks the unit in dispatch and the operation
    input  logic                  op_mod_i,
    input  rnd_mode_e             rnd_mode_i,     // resolved rounding mode; is also funct3 (raw bits) for noncomp ops
    input  logic [5:0]            tag_i,          // rd (5) + int/FP regfile select (1), returned on tag_o
    input  logic                  in_valid_i,     // a real FP instruction this cycle
    input  logic                  out_ready_i,    // core takes the result this cycle

    //---------- outputs to the core ----------//
    output logic [DATA_WIDTH-1:0] result_o,       // to FP or int regfile, chosen by tag_o
    output logic [4:0]            status_o,       // {NV, DZ, OF, UF, NX}, ORed into fflags on handshake
    output logic [5:0]            tag_o,          // which register / scoreboard bit the result belongs to
    output logic                  out_valid_o,    // result_o / status_o / tag_o hold a real result
    output logic                  in_ready_o,     // the selected unit can take it; low -> core stalls
    output logic                  busy_o
);
endmodule
```

## Reference

I read through the files in the following GitHub repo, from which I learnt about a lot of the structures of the FPU. The round-robin arbiter idea credit goes to this repo.

The port list naming method is also inspired by it.

[CVFPU on GitHub](https://github.com/openhwgroup/cvfpu)

---

[Next: stage 2, FMA →](../stage2_fma/README.md)
