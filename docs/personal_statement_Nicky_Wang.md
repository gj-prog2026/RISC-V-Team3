# Nicky Wang's Personal Statement

**Team:** RISC-V Team 3 (Ginger Jiang, Bertha Sheung, Honglin Zheng, Nicky Wang)
**GitHub:** `nicky7seven`

## Overview

On the main task I was mainly in charge of **integration**. I also built parts of the **core CPU**, wrote its **top level** and the **tests** that show it works. On the extensions I connected the units my teammates designed to the pipeline, kept the branches in sync and then worked on getting the CPU onto the **DE10-Lite FPGA** and **booting Linux**.

---

# Part A — Main task

## ALU and its input muxes

Commits: [18086a4](https://github.com/gj-prog2026/RISC-V-Team3/commit/18086a4), [6a260af](https://github.com/gj-prog2026/RISC-V-Team3/commit/6a260af), [d11cd75](https://github.com/gj-prog2026/RISC-V-Team3/commit/d11cd75)

The Lab 4 ALU could only add, subtract and check for equality. I extended it to **all the RV32I operations** (`ALUctrl` went from 1 bit to 4) and gave it the **zero, negative, overflow and carry flags** that the branch logic uses for `beq`, `bne`, `blt`, `bge`, `bltu` and `bgeu`.

All four flags come from one shared adder rather than a separate comparator for each branch. For subtraction the second operand is inverted and `ALUctrl[0]` is used as the carry-in, so the adder computes `a + ~b + 1 = a - b`. Making the adder one bit wider than the data gives the carry out for free.

```systemverilog
assign InvALUop2 = ALUctrl[0] ? ~ALUop2 : ALUop2;
assign sum = {1'b0, ALUop1} + {1'b0, InvALUop2} + {{WIDTH{1'b0}}, ALUctrl[0]};

assign Carry    = sum[WIDTH];
assign Overflow = (~(ALUctrl[0] ^ ALUop1[WIDTH-1] ^ ALUop2[WIDTH-1])) & (ALUop1[WIDTH-1] ^ sum[WIDTH-1]);
```

Signed less-than is then `Neg ^ Overflow` and unsigned less-than is `~Carry`, so every branch condition is a simple combination of flags.

The input muxes (`srcAmux.sv`, `srcBmux.sv`, `fwdmux.sv`) choose what goes into the ALU. That is either a register value, a value forwarded from a later stage, the PC (for `auipc` and jumps) or the immediate.

## Register file and pipeline registers

Commits: [339e435](https://github.com/gj-prog2026/RISC-V-Team3/commit/339e435), [e68d14b](https://github.com/gj-prog2026/RISC-V-Team3/commit/e68d14b)

The pipeline registers (`pipe_FD`, `pipe_DE`, `pipe_EM`, `pipe_MW`) hold each instruction's values between the five stages. Each one has an enable, which the hazard unit drops to stall a stage, and a clear, which turns the stage into a bubble when it needs to be flushed (for example after a taken branch).

```systemverilog
if (rst || clr) begin
    Valid_D <= 1'b0;       // a flushed slot is not a real instruction
    ...
end
else if (en) begin
    ...                    // en = 0 holds the stage (stall)
end
```

## Pipeline top level (`top.sv`)

Commits: [d278b19](https://github.com/gj-prog2026/RISC-V-Team3/commit/d278b19), [f29dcb7](https://github.com/gj-prog2026/RISC-V-Team3/commit/f29dcb7), [c89293b](https://github.com/gj-prog2026/RISC-V-Team3/commit/c89293b)

<p align="center">
  <img src="https://github.com/gj-prog2026/RISC-V-Team3/blob/6ed5ea62e63432ef5e6392eef3a749f7ebe3a010/dev_log/CPU_core/images/full_pipelined_processor_without_hazard_unit.JPG?raw=true" alt="Five-stage pipeline" width="800">
</p>

<p align="center"><i>The five-stage pipeline that top.sv implements (diagram drawn by Ginger)</i></p>

I wrote the top level that connects all five stages. Signals are grouped by stage and keep their `_F`, `_D`, `_E`, `_M` and `_W` suffix, so it is always clear which stage a wire belongs to.

When the data cache was added, the cache's stall was first handled separately inside `top.sv`. I rewrote the top level so the cache stall goes into the hazard unit, which now produces every stall and flush in one place, for data hazards, control hazards and cache misses alike. This paid off on the extensions, where several new units needed to add their own stall conditions and there was a single obvious place to put them.

## Testing

Commits: [3c64aeb](https://github.com/gj-prog2026/RISC-V-Team3/commit/3c64aeb), [79e6a7c](https://github.com/gj-prog2026/RISC-V-Team3/commit/79e6a7c), [c497fa8](https://github.com/gj-prog2026/RISC-V-Team3/commit/c497fa8), [f7a80f9](https://github.com/gj-prog2026/RISC-V-Team3/commit/f7a80f9), [63759a4](https://github.com/gj-prog2026/RISC-V-Team3/commit/63759a4)

I used two levels of testing.

1. **Unit tests.** For the Lab 4 CPU I wrote register file tests (8), datapath tests (7) and a whole-CPU test, in the lecturer's GoogleTest style, plus a `doit.sh` that runs them all and prints a pass/fail summary.
2. **Whole-CPU regression (`run_top_tb.sh`).** This assembles every test program, runs each one on the pipelined CPU **both with and without the cache**, and compares the final `a0` with the expected value. Because both versions run every time, a change that only breaks one of them is caught straight away. Every change after this, including all of the extension integrations, went through it before being merged.

<p align="center">
  <img src="https://github.com/gj-prog2026/RISC-V-Team3/blob/6ed5ea62e63432ef5e6392eef3a749f7ebe3a010/dev_log/CPU_core/pipelined_cpu_with_cache/images/run_top_tb.png?raw=true" alt="run_top_tb.sh results" width="600">
</p>

<p align="center"><i>run_top_tb.sh running every program on the CPU without and with the cache</i></p>


## F1 program and `pdf.s`

Commits: [62cc93a](https://github.com/gj-prog2026/RISC-V-Team3/commit/62cc93a), [804e3e9](https://github.com/gj-prog2026/RISC-V-Team3/commit/804e3e9), [7bca132](https://github.com/gj-prog2026/RISC-V-Team3/commit/7bca132)

* **F1 starting lights.** I wrote the F1 program in RISC-V assembly with its Vbuddy testbench. The lights come on one at a time, and once all of them are on they go out after a random delay. The delay comes from a 7-bit LFSR written in assembly, using the same taps (`x^7 + x^3 + 1`) as `lfsr_7.sv` from Lab 3.
* **`pdf.s`.** I added the reference signal data and a Vbuddy testbench in the Lab 2 style, which plots the probability distribution once the program has built it.
* **Evidence.** I recorded the F1 lights and the gaussian, noisy and triangle distributions running on Vbuddy, and added the videos to the repo and the README ([F1](https://github.com/gj-prog2026/RISC-V-Team3/blob/6ed5ea62e63432ef5e6392eef3a749f7ebe3a010/tests/Video_Evidence/f1_lights.mp4), [gaussian](https://github.com/gj-prog2026/RISC-V-Team3/blob/6ed5ea62e63432ef5e6392eef3a749f7ebe3a010/tests/Video_Evidence/gaussian.mp4), [noisy](https://github.com/gj-prog2026/RISC-V-Team3/blob/6ed5ea62e63432ef5e6392eef3a749f7ebe3a010/tests/Video_Evidence/noisy.mp4), [triangle](https://github.com/gj-prog2026/RISC-V-Team3/blob/6ed5ea62e63432ef5e6392eef3a749f7ebe3a010/tests/Video_Evidence/triangle.mp4)).

## Documentation

Commits: [d897754](https://github.com/gj-prog2026/RISC-V-Team3/commit/d897754), [e962398](https://github.com/gj-prog2026/RISC-V-Team3/commit/e962398)

Contributed to the dev logs for the pipelined CPU and the pipelined CPU with cache, including the design choices and test results.

---

# Part B — Extensions

Each teammate designed and verified their own units. My part was connecting them to the pipeline, and then taking the CPU through the Linux boot.

## Connecting extensions to the CPU (on `main`)

Commits: [7cc24fa](https://github.com/gj-prog2026/RISC-V-Team3/commit/7cc24fa), [728132f](https://github.com/gj-prog2026/RISC-V-Team3/commit/728132f)

* **M extension (multiply/divide).** I connected Ginger's MDU to the pipeline through `mdu_execute.sv` and added an MDU test program. The divider takes several cycles, so while it is busy the whole pipeline is held, using the same hazard-unit stall input as a cache miss.

```systemverilog
.CacheStall (CacheStall | MduStall),   // a busy MDU holds the whole pipeline, like a cache miss
```

* **F extension (floating point).** I connected Ginger's FPU with its own decoder, hazard checks, pipeline registers and floating-point CSRs (`fpu_execute.sv`, `fp_decode.sv`, `fp_hazard.sv`, `pipe_fp_*.sv`). The FPU's units take different numbers of cycles, so results can come back out of order. That is why it needs its own hazard checks, to stop an instruction reading an FP register that is still being computed or overwriting one too early.
* **Branch prediction.** I connected Honglin's gshare predictor and branch target buffer to the pipeline. The predictor guesses the next PC in Fetch, and Execute redirects the PC and flushes the wrong-path instructions if the guess was wrong.

## Building the Linux CPU (on the Linux branches)

Commits: [99842ad](https://github.com/gj-prog2026/RISC-V-Team3/commit/99842ad), [a3bc643](https://github.com/gj-prog2026/RISC-V-Team3/commit/a3bc643), [b6d6902](https://github.com/gj-prog2026/RISC-V-Team3/commit/b6d6902), [fc1c44a](https://github.com/gj-prog2026/RISC-V-Team3/commit/fc1c44a), [77afb59](https://github.com/gj-prog2026/RISC-V-Team3/commit/77afb59), [0165f0a](https://github.com/gj-prog2026/RISC-V-Team3/commit/0165f0a)

* **Integration.** Linux needs much more than a CPU core. I brought into the Linux-boot branches Bertha's **SDRAM controller and memory arbiter**, Ginger's **UART** and **MMU**, and Honglin's **privilege unit**, **CLINT** (timer) and **PLIC** (interrupt controller). This included replacing our first floating-point CSR file with the privilege unit's full CSR file, so there is a single set of CSRs.
* **Keeping branches in sync.** I merged `main` into the `cpu/boot-linux-with-fpu` and `cpu/boot-linux-without-fpu` branches as new work landed.
* **Quartus compatibility.** Quartus 20.1 rejects some SystemVerilog that Verilator accepts, such as declaring a `genvar` inside a `for` loop, `inside`, `localparam` in port headers, and `$display` in code that gets synthesised. I changed that syntax across the design so the **same code builds in both tools**. For example:

```systemverilog
// Verilator accepts this, Quartus 20.1 doesn't
for (genvar i = 0; i < UNROLL; i++) begin : g_step ... end

// accepted by both
genvar i;
generate
    for (i = 0; i < UNROLL; i++) begin : g_step ... end
endgenerate

// simulation-only code hidden from synthesis
// synthesis translate_off
$display("Loading rom.");
// synthesis translate_on
```

## Linux

Commits: [4315ecc](https://github.com/gj-prog2026/RISC-V-Team3/commit/4315ecc), [97b9a8c](https://github.com/gj-prog2026/RISC-V-Team3/commit/97b9a8c)

* **In simulation.** I set up OpenSBI and the Linux kernel booting on a Verilator simulation of our RTL. OpenSBI starts in machine mode, the kernel runs in supervisor mode with Sv32 virtual memory, and BusyBox runs in user mode, reaching the login prompt after about 4.5 billion cycles. On the board a failed boot is just a frozen terminal, but in simulation we could see exactly where it stopped. This let us find boot bugs much faster than on the board, for example a deadlock in the memory arbiter.

Ginger also helped with this.

## Documentation

Commits: [eee2edd](https://github.com/gj-prog2026/RISC-V-Team3/commit/eee2edd), [728132f](https://github.com/gj-prog2026/RISC-V-Team3/commit/728132f)

* Dev logs for the MDU and FPU integration.
* Some of the block diagrams of the extensions, which I checked against the RTL before drawing them.

---

## Reflection

**What I learned.**

* **Integration is its own job.** Units that pass their own tests can still fail when connected, because of stalls or a signal one side doesn't expect. I learned to add a test for each extension as I connected it and to rerun the full regression every time. This allowed me to catch errors as soon as possible, while the change that caused them was still small.
* **Working from shared branches.** I got much more comfortable with git, pull requests and reviewing other people's code.
* **I couldn't have done this alone, and I wouldn't have wanted to.** At the start I thought splitting the work up just meant dividing the files. As the integrator I learned it means trusting your teammates' parts before you've seen them, and accepting that your own progress depends on theirs. Splitting the work was a struggle at times, but it was what made a project this big possible, and I enjoyed doing it with this team.

**Mistakes and what I would do differently.**

* **Two parallel Linux branches.** Keeping a with-FPU and a without-FPU branch meant doing many integrations twice and resolving the same conflicts more than once. Next time I would keep one integration branch and turn features on and off with a parameter, the same way a single `top.sv` already covers the CPU with and without the cache.
* **Synthesising late.** We only found the Quartus syntax problems when we started building for the FPGA, by which point they were spread across the whole design. I would run a Quartus build early and regularly, not just Verilator.
* **Not always checking what was running.** While debugging the SDRAM I spent time reading results from the wrong test program on the board. I learned to confirm exactly what is loaded before reading anything into the output.