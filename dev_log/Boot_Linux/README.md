# Booting Linux

## What the boot requires
To boot Linux in DE10-Lite, we need to have the following: 
software: OpenSBI
additional hardware: uart_loader.sv 
FPGA configuration: device tree, FPGA wrapper for pin configuration

OpenSBI (Open Source Supervisor Binary Interface): a firmware which is loacted at machine level. Its task is to handle machine-level work and set up the OS (Linux). It is the `fw_jump.bin` and it is loaded in 0x80000000 (which as we will see with the pmp enabled, this address is not accessible)

`uart_loader.sv`: it is the hardware which allows communication between my laptop and the FPGA, from the set up, each time Linux is booted, a TX/RX wire must be connected to the Arduino header IO0 (RX) and IO1(TX) respectively. The configuration table of both the FTDI cable (TTL-234X-3V3) and the Arduino header pins are found from their respective datasheet.

![uart_load.py sending OpenSBI to the board](images/01a_hang1_loader_first_run.png)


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

![board boot stops after the IPI line](images/01c_hang1_board_stops_at_ipi.png)


![the simulation passes the same point](images/01d_hang1_sim_passes_ipi.png)

here's been how i have been debiugging it

hardware boot:
1. reduce size of image -> OpenSBI not shown
2. on top of 1., increase number of cycles -> OpenSBI still not shown

![Quartus timing summary: setup and hold slack positive, so timing is not the cause](images/01b_hang1_timing_met_not_the_cause.png)


Testing (fair) with simulation:
1. change the simulation to 64MB size (same as board) -> pass in simulation

![simulation with 64 MB still boots](images/01e_hang1_sim_64mb_still_boots.png)

2. change the method of loading mem -> hardware's images were preloaded by uart_load so do the same for sdram_model.sv
    => now fails in simulation (got stuck before even getting to IPI line)

![simulation with memory preloaded like the hardware](images/01f_hang1_sim_preloaded_like_hw.png)


![sdram_model preload testbench passes](images/01g_hang1_sdram_model_preload_tb_pass.png)

    but saw from surfer 8 cycles from asking for a instr to actually getting it. previously when increasing cycle number only increases by 5 times to 300M (ideal 60M), hypothesise should work at 540M cycles

![one instruction fetch round trip through the SDRAM path](images/01h_hang1_one_fetch_round_trip.png)


3. ideal run from /linux takes less than 10M cycles to print the banner so the "stuck issue is not from the cycle limits"
4. run linux_sdram run_sim.sh -> no memory requests made (see the pictures below)

![SDRAM simulation, 100M-cycle segment](images/01i_hang1_sdram_sim_100m_segment.png)


![no memory requests after the stall](images/01j_hang1_sdram_sim_no_mem_requests.png)

-> leading to that, looked at the code for mem_arbiter.sv, icache.sv
-> when there is Flush (fence.i is in Execute stage), it resets every signal so Memreq becomes 0 in the icache and the arbiter
-> the sdram therefore goes to idle state and remains stuck there

![the instruction the pipeline is stuck at (fence.i)](images/01k_hang1_instr_stuck_at.png)


![waveform confirming the deadlock](images/01l_hang1_deadlock_confirmed.png)


![i-cache testbench catches the bug on the old i-cache](images/01m_hang1_icache_tb_catches_old_bug.png)


![i-cache testbench passes after the fix](images/01n_hang1_icache_tb_pass_after_fix.png)



### 2nd hang

from the two pictures below,
it is confirmed the simulation now models the hardware correctly and after the first deadlock is fixed, the boot has progressed further than previously.

![second hang on the board](images/02a_hang2_board.png)


![second hang in the SDRAM simulation, same line](images/02b_hang2_sim_same_line.png)


1. analysed trace - no obvious deadlock as previously
2. hypothesised the ticks for RCU may be too expensive (ruled out as ticks do not occur near the failing range)
3. use python script (AI generated) to help me print out all instr names

![trace analysis with the Python script](images/02c_hang2_python_trace_analysis.png)

4. from the printed outputs, hypothesis: too many cycles required to fully complete all works within the tick period limit (in CONFIG)
5. but B (last part of tick period rules that out): if there is really a fixed number of cycles for tick period, B can't run at all but in the end, total cycles in tick period is around 107k which is approx. double of the limit assumed (50k)

![cycles spent per tick period](images/02d_hang2_tick_cycles.png)

=> this means CPU drops ticks it's too late for 
=> then the next timer interrupt comes in (hypothesised) 50k - cycles "borrowed". the borrowing concept refers to the cycles used after pushing the deadline for B to complete
=> decided to change the configuration of kernel

### Run 3
new issue - stuck earlier than before
-> ptw stuck

![run 3: new stall in the page-table walker](images/03a_run3_ptw_stall.png)

because when in the REQ state, the next state becomes IDLE when there is a flush_i immediately, this throws away ptwMemReq but the MemReq remains high in top. hence, there is a deadlock
-> i therefore added an extra state called ABORT_REQ which basically means not to walk the page table when there is flush in REQ state with mem not ready to read. the ABORT_REQ then skips the staes of walking the page table, and go straight to DRAIN which is the state waiting for memory output. this prevents deadlock

![MMU testbench passes](images/03b_run3_mmu_tb_pass.png)


![page-table walker testbench passes with ABORT_REQ](images/03c_run3_ptw_tb_pass_after_fix.png)


### Run 4
combining fixes in Run 3 and Run 4, there is a cllean 400M cycles simulation. booting linux on hardware now.

=> successfully get pass the kernel stage but the userspace load failed

![run 4: garbled output once userspace starts](images/04a_run4_garbled_userspace.png)

-> deduce the device tree compatibility issue for "serial" i.e. the uart
-> changes from; `compatible = "ns16550a"` to `compatible = "ns16550`

![boot log: ns16550a means a UART with FIFO](images/04b_run4_dts_uart_fifo_hint.png)


### Run 5
the kernel boot was successful but the userspace cannot finish the 5 scripts in order to get to the login prompt,
hence changing the chosen mode in order to test if userspace program was broken (by skipping the 5 inits)

![run 5: output no longer garbled](images/05_run5_garble_fixed.png)


### Run 6
added the rdinit=/bin/sh to the bootrag line in the device tree, but did Ctrl + C by accident when copying the content of the load process so had to rerun

### Run 7
skipped the problematic initialisation so that the shell is immediately run after kernel is booted. Output can be found in a .txt file -> problem confirmed: the hardware is stuck at sysctl

![run 7: the shell works with rdinit=/bin/sh](images/07_run7_shell_works.png)


looked through the file content on program run for sysctl: if no config file -> should skip the process. but there is no config file yet the boot is still stuck there for nearly 2 hours
=> deduce something wrong with pipeline
=> hypothesise after 7th run completes that the pipeline is stuck due to taking the same page fault over and over again until something happens to fush the TLB

### Run 8
tried running the long pipeline (echo hi | cat | cat | cat &) in background but an error was returned due to not having proper init
afterwards typing each letter becomes much slower (takes around 20s on average after pressing a key for 1 character to turn up in PuTTY)
-> potentially something big occupying the CPU (monopolizing it maybe)

### Run 9
run simulation and hardware boot overnight to see if there is a page fault when there is a long pipeline
-> looking at the PuTTY terminal log - it took 2 hours to finish the long pipeline 
-> the simulation (done to imitate the hardware being unable to load the init was completed after 8500 M cycles) yet there is still no lines of PIPETEST printed (despite this process being just an echo)
-> decided to change the memory system as hypothesis the instruction fetch is too slow due to using too many cycles (as with the 2nd hang issue)
-> changed the icache (Bertha) and SDRAM (Ginger so that each instruction fetach from icache can be 4-word per line)

![run 9: profile of the timer interrupt in the simulation](images/09_run9_tick_livelock_profile.png)


### Run 10
typing is much more responsive and got to "buildroot login"
the linux boot is successful after the SDRAM and icache design improvements

![SDRAM testbench: a 4-word burst takes 12 cycles instead of about 24](images/10a_run10_sdram_burst_tb.png)


![4-word i-cache testbench passes](images/10b_run10_icache_tb_pass.png)


![boot timestamps before and after the burst change](images/10c_run10_boot_speedup.png)


### Run 11
This is a run which i timed the total time required from starting the command to finishing the boot with the login prompt seen - it was around 26 minutes. Many features can be improved to make it faster - for instance, I can enlarde the UART to handle more than 1 byte at a time (which will also allow copy and pasting commands or using arrows to navigate commands history - not available at the moment as they exceed 1 byte)

### Final run (with PMP)
This run was to test Linux can be booted with PMP enabled and used. Tested memory address that hold OpenSBI - confirmed access to them blocked

![run_top_tb passes with PMP enabled](images/12_pmp_run_top_tb_pass.png)


## Linking two FPGAs
This is an extension out of my own curiosity: it evolved from an idea of having to split oour design into several boards in case our design used up the logical elements to considering applications where two devices need to connect to one another for communication purposes. This has several runs:

![existing tests still pass after adding UART1](images/13a_link_uart1_did_not_break_board_b.png)


![UART1 loopback test (uart1.s) passes](images/13b_link_uart1_loopback_test_pass.png)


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