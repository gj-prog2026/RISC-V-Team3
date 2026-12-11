# Stage 1 development log
Stage 1 involves coming up with the general structure of the FPU and the ports it requires to work. 
Current plan is to build the FPU in a standalone module before integrating to the pipelined cpu core.
This development log will include: the general structure of the FPU, the CPU core and FPU respective responsibilities, the port list, some design choices and reference.

## What is Floating Point Number

## General Structure
The FPU should include the following modules:
1. FMA (pipelined to increase clock frequency)
2. Div/Sqrt unit (multi-cycled but not pipelined)
3. Conversion + simple ops(single-cycled)
4. round-robin arbiter (handles which unit's value to output)

## Responsibilities: core vs FPU
| Lives in the core | Lives in the FPU |
|---|---|
| FP register file f0-f31 (3 read ports for fmadd rs3; f0 is not hardwired to zero) | Arithmetic units |
| fflags / frm / fcsr CSRs (Zicsr) | Dispatch by op |
| Decode of FP opcodes into op / op_mod / rnd_mode (substitute frm when funct3 = 111) | Structural hazards: in_ready, output arbiter, respecting out_ready |
| Single hazard unit for ALL data hazards across both register files: scoreboard busy bits, check sources (RAW) and destination (WAW) | No data-hazard checks needed inside the FPU |
| ORing status_o into fflags at writeback (sticky, order-independent) | |
| Writeback to int or FP regfile using tag_o; clears scoreboard bit | |

## Port List
| Port | Width | Dir | Function |
|---|---|---|---|
| clk_i | 1 | in | Clock |
| rst_i | 1 | in | Active-high reset (pipeline valid bits, div/sqrt FSM) |
| operands_i | 3 x 32 | in | Values of rs1, rs2, rs3 (rs3 is used only for FMA) |
| rnd_mode_i | 3 | in | RNE/RTZ/RDN/RUP/RMM, (5 modes only as 3'b111: DYN is resolved by core) |
| op_i | enum | in | ADD, MUL, FMADD, DIV, SQRT, CMP, MINMAX, SGNJ, CLASS, F2I, I2F, ... |
| op_mod_i | 1 | in | Variants: ADD->SUB, FMADD->FMSUB, F2I/I2F->unsigned |
| tag_i | e.g. 6 | in | Carried unchanged: rd (5) + int/FP regfile select (1) |
| in_valid_i | 1 | in | Inputs this cycle are a real instruction |
| flush_i | 1 | in | Discard in-flight ops (only if wrong-path FP ops can reach the FPU) |
| out_ready_i | 1 | in | Core can accept a result this cycle |
| in_ready_o | 1 | out | Target unit can accept the op; low -> core stalls |
| result_o | 32 | out | Result (to FP regfile, or int regfile for feq/flt/fle/fclass/fcvt.w.s) |
| status_o | 5 | out | NV, DZ, OF, UF, NX (fflags bit order) |
| tag_o | = tag_i | out | Identifies which register/scoreboard bit the result belongs to |
| out_valid_o | 1 | out | result_o / status_o / tag_o are valid this cycle |
| busy_o | 1 | out | Something still in flight (e.g. stall fflags CSR reads) |

## Design Choices
The decision to have different units in the FPU is to maximize clock frequency by reducing the longest operation time which is multiplication/addition.
Div/sqrt uses multi-cycled design as it is essentially implementing a loop so having multiple cycles instead of having the hardware in series keep the logic
per cycle short, maintaining or increasing clock frequency.
The conversion and other remaining operations do not require pipelined stages or multiple cycles which would actually increase the latency since these instructions
are easy to execute.
I compared the round-robin arbiter and the "ticket lock" hardware implementation (learnt in Software System lectures) and in the end chose to use round-robin arbiter as
the hazard unit in CPU core which handles data hazard would have handled the problem with dependent instructions so no need for FIFO order implementation in the FPU output.

## Reference
I read through the files in the following GitHub repo, from which I learnt about a lot of the structures of the FPU. The round-robin arbiter idea credit goes to this repo.
The port list naming method is also inspired by it.
[CVFPU on GitHub](https://github.com/openhwgroup/cvfpu)
