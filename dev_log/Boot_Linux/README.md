# Booting Linux

## What the boot requires
To boot Linux in DE10-Lite, we need to have the following: 
software: OpenSBI
additional hardware: uart_loader.sv 
FPGA configuration: device tree, FPGA wrapper for pin configuration

OpenSBI (Open Source Supervisor Binary Interface): a firmware which is loacted at machine level. Its task is to handle machine-level work and set up the OS (Linux). It is the `fw_jump.bin` and it is loaded in 0x80000000 (which as we will see with the pmp enabled, this address is not accessible)


Loading Linux into FPGA
Because the DE10-Lite had no way of storing the images (25MB approx) due to having no SD card support and SDRAM (despite being large enough) was volatile and cleared everytime FPGA was disconnected from power, there had to be a way to load the Linux onto the board.

`uart_loader.s`: it is the assembly language program which allows the FPGA board to receive the Linux boot.
`uart_loader.py`: the program running on my laptop which sends the `fw_jump.bin`, `Image` and `board.dtb` over to board

To allow communication between my laptop and the FPGA, a TX/RX wire must be connected to the Arduino header IO0 (RX) and IO1(TX) respectively. The configuration table of both the FTDI cable (TTL-234X-3V3) and the Arduino header pins are found from their respective datasheet.

<img src="images/01a_hang1_loader_first_run.png" alt="uart_load.py sending OpenSBI to the board" width="480"><br><sub><i>uart_load.py sending OpenSBI to the board</i></sub>


device tree (`board.dts`): 
choosing the model:
```
chosen {
        bootargs = "console=ttyS0,115200 earlycon=sbi";
        stdout-path = "/soc/serial@10000000:115200n8";
    };
```

initialising the uart:
```
serial@10000000 {
            compatible = "ns16550";
            reg = <0x10000000 0x20>;
            reg-shift = <2>;
            reg-io-width = <4>;
            clock-frequency = <12500000>;   /* divisor 7 -> 111600 baud */
            current-speed = <115200>;
            interrupt-parent = <&plic>;
            interrupts = <1>;
        };
```
The device tree's main task is to allow OpenSBI know, what memroy address to configure for the boot. For instance, the serial@10000000 is the memory address for UART0 and the `compatible = "ns16550"` is the model for UART - in the debug log it will mention the version "ns16550a" which is UART with FIFO - a feature not implemented due to time constraints

## Debugging
### 1st hang
Problem: simulation's boot works but booting in hardware gets stuck at IPI line. 

<img src="images/01c_hang1_board_stops_at_ipi.png" alt="board boot stops after the IPI line" width="480"><br><sub><i>board boot stops after the IPI line</i></sub>


<img src="images/01d_hang1_sim_passes_ipi.png" alt="the simulation passes the same point" width="480"><br><sub><i>the simulation passes the same point</i></sub>

here's been how i have been debiugging it

First I observed the problem in hardware boot as mentioned:
1. Despite already reducing the size of image, OpenSBI banner was not shown which was the first step of loading the kernel
2. I also ruled out the potential cause of the CPU taking too many cycles, but after increaseing the number of cycles, OpenSBI banner was still not shown

<img src="images/01b_hang1_timing_met_not_the_cause.png" alt="Quartus timing summary: setup and hold slack positive, so timing is not the cause" width="480"><br><sub><i>Quartus timing summary: setup and hold slack positive, so timing is not the cause</i></sub>

Therefore, based on the observations above, I deduced the issue should lie in the hardware not software

Then I confirmed the issue with simulation which was modified from an initial version passed down by Nicky as that was the ideal simulation - unsuitable in modelling the FPGA build:
1. I first changed the simulation to 64MB size so that it had the same SDRAM size as the board and verified the memory change passed in ideal simulation

<img src="images/01e_hang1_sim_64mb_still_boots.png" alt="simulation with 64 MB still boots" width="480"><br><sub><i>simulation with 64 MB still boots</i></sub>

2. Then I changed the method of loading mem: hardware's images were preloaded by uart_load so I did the same for sdram_model.sv which led to an interesting observation: the simulation now failed and got stuck before even getting to IPI line which was exactly what I observed in hardware boot.

<img src="images/01f_hang1_sim_preloaded_like_hw.png" alt="simulation with memory preloaded like the hardware" width="480"><br><sub><i>simulation with memory preloaded like the hardware</i></sub>

The possibility of the fail being a result of a faulty preload was ruled out by the following tb:
<img src="images/01g_hang1_sdram_model_preload_tb_pass.png" alt="sdram_model preload testbench passes" width="480"><br><sub><i>sdram_model preload testbench passes</i></sub>

I also observed the waveform from Surfer to be sure it was not due to being limited by the number of cycles required to run the instruction by observing the number of cycles required to go from IMemReq to IMemReady - it took 8 cycles. If the ideal run took 60M cycles, I hypothesised it should work with 540M cycles at most (300M cycles test was used when I was not certain how many more cycles the hardware need to successfully fetch an instruction compared with ideal simulation)
<img src="images/01h_hang1_one_fetch_round_trip.png" alt="one instruction fetch round trip through the SDRAM path" width="480"><br><sub><i>one instruction fetch round trip through the SDRAM path</i></sub>


3. However, after considering the ideal run from /linux took less than 10M cycles to print the banner - a point that couldn't even be reached, the stuck issue was not from the cycle limits as shown in picture below

<img src="images/01i_hang1_sdram_sim_100m_segment.png" alt="SDRAM simulation, 100M-cycle segment" width="480"><br><sub><i>SDRAM simulation, 100M-cycle segment</i></sub>

4. I ran linux_sdram run_sim.sh and observed the waveform but no memory requests were made in later cycles (shown in picture below)
<img src="images/01j_hang1_sdram_sim_no_mem_requests.png" alt="no memory requests after the stall" width="480"><br><sub><i>no memory requests after the stall</i></sub>

Because of this observation, I looked at the code for mem_arbiter.sv, icache.sv and found the following:
- when there is Flush (fence.i is in Execute stage), it resets every signal so MemReq becomes 0 in the icache and the arbiter
- the sdram therefore goes to idle state and remains stuck there because there is no more MemReq so there wouldn't be a MemReady

<img src="images/01k_hang1_instr_stuck_at.png" alt="the instruction the pipeline is stuck at (fence.i)" width="480"><br><sub><i>the instruction the pipeline is stuck at (fence.i)</i></sub>


<img src="images/01l_hang1_deadlock_confirmed.png" alt="waveform confirming the deadlock" width="480"><br><sub><i>waveform confirming the deadlock</i></sub>


<img src="images/01m_hang1_icache_tb_catches_old_bug.png" alt="i-cache testbench catches the bug on the old i-cache" width="480"><br><sub><i>i-cache testbench catches the bug on the old i-cache</i></sub>


<img src="images/01n_hang1_icache_tb_pass_after_fix.png" alt="i-cache testbench passes after the fix" width="480"><br><sub><i>i-cache testbench passes after the fix</i></sub>



### 2nd hang

from the two pictures below,
it is confirmed the simulation now models the hardware correctly and after the first deadlock is fixed, the boot has progressed further than previously.

<img src="images/02a_hang2_board.png" alt="second hang on the board" width="480"><br><sub><i>second hang on the board</i></sub>


<img src="images/02b_hang2_sim_same_line.png" alt="second hang in the SDRAM simulation, same line" width="480"><br><sub><i>second hang in the SDRAM simulation, same line</i></sub>


1. analysed trace - no obvious deadlock as previously
2. hypothesised the ticks for RCU may be too expensive (ruled out as ticks do not occur near the failing range)
3. use python script (AI generated) to help me print out all instr names

<img src="images/02c_hang2_python_trace_analysis.png" alt="trace analysis with the Python script" width="480"><br><sub><i>trace analysis with the Python script</i></sub>

4. from the printed outputs, hypothesis: too many cycles required to fully complete all works within the tick period limit (in CONFIG)
5. but B (last part of tick period rules that out): if there is really a fixed number of cycles for tick period, B can't run at all but in the end, total cycles in tick period is around 107k which is approx. double of the limit assumed (50k)

<img src="images/02d_hang2_tick_cycles.png" alt="cycles spent per tick period" width="480"><br><sub><i>cycles spent per tick period</i></sub>

=> this means CPU drops ticks it's too late for 
=> then the next timer interrupt comes in (hypothesised) 50k - cycles "borrowed". the borrowing concept refers to the cycles used after pushing the deadline for B to complete
=> decided to change the configuration of kernel

### Run 3
new issue - stuck earlier than before the second run, after looking at the waveform in Sufer, the new problem was found: the page table walker was stuck

<img src="images/03a_run3_ptw_stall.png" alt="run 3: new stall in the page-table walker" width="480"><br><sub><i>run 3: new stall in the page-table walker</i></sub>

because when in the REQ state, the next state becomes IDLE when there is a flush_i immediately, this throws away ptwMemReq but the MemReq remains high in top. hence, there is a deadlock

Therefore, I added an extra state called ABORT_REQ which basically means not to walk the page table when there is flush in REQ state with mem not ready to read. the ABORT_REQ then skips the staes of walking the page table, and go straight to DRAIN which is the state waiting for memory output. this prevents deadlock

<img src="images/03b_run3_mmu_tb_pass.png" alt="MMU testbench passes" width="480"><br><sub><i>MMU testbench passes</i></sub>


<img src="images/03c_run3_ptw_tb_pass_after_fix.png" alt="page-table walker testbench passes with ABORT_REQ" width="480"><br><sub><i>page-table walker testbench passes with ABORT_REQ</i></sub>


### Run 4
This run combined the fixes in Run 2 and Run 3, and there is a clean 400M cycles simulation. 
Then I proceeded to booting linux on the board.

This time, the boot had successfully got pass the kernel stage but the userspace load failed

<img src="images/04a_run4_garbled_userspace.png" alt="run 4: garbled output once userspace starts" width="480"><br><sub><i>run 4: garbled output once userspace starts</i></sub>

I hypothesised there were issues in the software side, and after going through the software files handed to me by Nicky, I found the device tree compatibility issue for "serial" i.e. the uart (a feature required to load the userspace)
I changed from `compatible = "ns16550a"` to `compatible = "ns16550` where `ns16550a` meant FIFO supported which was not true for the UART I designed as I deduced the workload would not be significant enough to required FIFO and there was no need to guarantee complete fairness in the boot as I just wanted to get Linux running on the board successfully without considering performance at that stage:

<img src="images/04b_run4_dts_uart_fifo_hint.png" alt="boot log: ns16550a means a UART with FIFO" width="480"><br><sub><i>boot log: ns16550a means a UART with FIFO</i></sub>


### Run 5
After the fix in run 4, I booted Linux again: the kernel boot was successful as before and more userspace program was run but it cannot finish the 5 scripts in order to get to the login prompt. 

Because there was no way to tell what was the issue (most likely software side problem at this point), I decided to run a different simulation to test if it really were broken or if it was just the CPU taking too long by skipping the 5 init scripts aby changing the `chosen` bootargs. First though I fixed the problem of having garbled output (shown in last few lines of 2026-12-08_hz100_ptwfix_run1.txt)
<img src="images/05_run5_garble_fixed.png" alt="run 5: output no longer garbled" width="480"><br><sub><i>run 5: output no longer garbled</i></sub>


### Run 6
This run was invalid despite adding the rdinit=/bin/sh to the bootrag line in the device tree. I did Ctrl + C by accident when copying the content of the load process so had to rerun.

### Run 7
After skipping the problematic initialisation, the shell is immediately run after kernel is booted. Output can be found in a .txt file so the problem was confirmed: the hardware is stuck at sysctl

<img src="images/07_run7_shell_works.png" alt="run 7: the shell works with rdinit=/bin/sh" width="480"><br><sub><i>run 7: the shell works with rdinit=/bin/sh</i></sub>


looked through the file content on program run for sysctl: if no config file -> should skip the process. but there is no config file yet the boot is still stuck there for nearly 2 hours
=> deduce something wrong with pipeline
=> hypothesise after 7th run completes that the pipeline is stuck due to taking the same page fault over and over again until something happens to fush the TLB

### Run 8
tried running the long pipeline (echo hi | cat | cat | cat &) in background but an error was returned due to not having proper init
With the long pipeline running in foreground (since background not set up), typing each letter becomes much slower (takes around 20s on average after pressing a key for 1 character to turn up in PuTTY)
I hypothesised there was potentially something big occupying the CPU (monopolizing it even)

### Run 9
run simulation and hardware boot overnight to see if there is a page fault when there is a long pipeline
-> looking at the PuTTY terminal log - it took 2 hours to finish the long pipeline 
-> the simulation (done to imitate the hardware being unable to load the init was completed after 8500 M cycles) yet there is still no lines of PIPETEST printed (despite this process being just an echo)
-> decided to change the memory system as hypothesis the instruction fetch is too slow due to using too many cycles (as with the 2nd hang issue)
-> changed the icache (Bertha) and SDRAM (Ginger so that each instruction fetach from icache can be 4-word per line)

<img src="images/09_run9_tick_livelock_profile.png" alt="run 9: profile of the timer interrupt in the simulation" width="480"><br><sub><i>run 9: profile of the timer interrupt in the simulation</i></sub>


### Run 10
typing is much more responsive and got to "buildroot login"
the linux boot is successful after the SDRAM and icache design improvements

<img src="images/10a_run10_sdram_burst_tb.png" alt="SDRAM testbench: a 4-word burst takes 12 cycles instead of about 24" width="480"><br><sub><i>SDRAM testbench: a 4-word burst takes 12 cycles instead of about 24</i></sub>


<img src="images/10b_run10_icache_tb_pass.png" alt="4-word i-cache testbench passes" width="480"><br><sub><i>4-word i-cache testbench passes</i></sub>


<img src="images/10c_run10_boot_speedup.png" alt="boot timestamps before and after the burst change" width="480"><br><sub><i>boot timestamps before and after the burst change</i></sub>


### Run 11
This is a run which i timed the total time required from starting the command to finishing the boot with the login prompt seen - it was around 26 minutes. Many features can be improved to make it faster - for instance, I can enlarde the UART to handle more than 1 byte at a time (which will also allow copy and pasting commands or using arrows to navigate commands history - not available at the moment as they exceed 1 byte)

### Final run (with PMP)
This run was to test Linux can be booted with PMP enabled and used. Tested memory address that hold OpenSBI - confirmed access to them blocked

<img src="images/12_pmp_run_top_tb_pass.png" alt="run_top_tb passes with PMP enabled" width="480"><br><sub><i>run_top_tb passes with PMP enabled</i></sub>


## Linking two FPGAs
This is an extension out of my own curiosity: it evolved from an idea of having to split oour design into several boards in case our design used up the logical elements to considering applications where two devices need to connect to one another for communication purposes. This has several runs:

<img src="images/13a_link_uart1_did_not_break_board_b.png" alt="existing tests still pass after adding UART1" width="480"><br><sub><i>existing tests still pass after adding UART1</i></sub>


<img src="images/13b_link_uart1_loopback_test_pass.png" alt="UART1 loopback test (uart1.s) passes" width="480"><br><sub><i>UART1 loopback test (uart1.s) passes</i></sub>


1. first time the UART's delay of 1ms was too short and CPU handling the request too slow so before a byte acan be interpreted, another came in causing garbled messages. Fixed by increasing the dealy to 10ms:
```
    li      t3, 41600            # chosen such that the total cycles taken by loop is approx 12500 -> around 1ms in time
2:  addi    t3, t3, -1
    bne     t3, zero, 2b        # the 2"b" means "the nearest 2: going `b`ackwards"
    ret
```
I just had to times the original value by 10 to get `41600` in the code `li   t3, 41600`

2. successful but pmp not enabled

3. same output at 2. but good to show it works with PMP enabled