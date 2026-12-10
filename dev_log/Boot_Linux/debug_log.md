# 1st hang
Problem: simulation's boot works but booting in hardware gets stuck at IPI line. 
here's been how i have been debiugging it

hardware boot:
1. reduce size of image -> OpenSBI not shown
2. on top of 1., increase number of cycles -> OpenSBI still not shown

Testing (fair) with simulation:
1. change the simulation to 64MB size (same as board) -> pass in simulation
2. change the method of loading mem -> hardware's images were preloaded by uart_load so do the same for sdram_model.sv
    => now fails in simulation (got stuck before even getting to IPI line)
    but saw from surfer 8 cycles from asking for a instr to actually getting it. previously when increasing cycle number only increases by 5 times to 300M (ideal 60M), hypothesise should work at 540M cycles

3. ideal run from /linux takes less than 10M cycles to print the banner so the "stuck issue is not from the cycle limits"
4. run linux_sdram run_sim.sh -> no memory requests made (images/linux_sdram_sim_100M_cycle_surfer_pic.png)
-> leading to that, looked at the code for mem_arbiter.sv, icache.sv
-> when there is Flush (fence.i is in Execute stage), it resets every signal so Memreq becomes 0 in the icache and the arbiter
-> the sdram therefore goes to idle state and remains stuck there


# 2nd hang

from 2nd_hang_images/boot_linux_second_hang_hardware.png and 2nd_hang_images/boot_linux_second_hang_sim.png,
it is confirmed the simulation now models the hardware correctly and after the first deadlock is fixed, the boot has progressed further than previously.

1. analysed trace - no obvious deadlock as previously
2. hypothesised the ticks for RCU may be too expensive (ruled out as ticks do not occur near the failing range)
3. use python script (AI generated) to help me print out all instr names
4. from the printed outputs, hypothesis: too many cycles required to fully complete all works within the tick period limit (in CONFIG)
5. but B (last part of tick period rules that out): if there is really a fixed number of cycles for tick period, B can't run at all but in the end, total cycles in tick period is around 107k which is approx. double of the limit assumed (50k)
=> this means CPU drops ticks it's too late for 
=> then the next timer interrupt comes in (hypothesised) 50k - cycles "borrowed". the borrowing concept refers to the cycles used after pushing the deadline for B to complete
=> decided to change the configuration of kernel

# Run 3
new issue - stuck earlier than before
-> ptw stuck
because when in the REQ state, the next state becomes IDLE when there is a flush_i immediately, this throws away ptwMemReq but the MemReq remains high in top. hence, there is a deadlock
-> i therefore added an extra state called ABORT_REQ which basically means not to walk the page table when there is flush in REQ state with mem not ready to read. the ABORT_REQ then skips the staes of walking the page table, and go straight to DRAIN which is the state waiting for memory output. this prevents deadlock

# Run 4
combining fixes in Run 3 and Run 4, there is a cllean 400M cycles simulation. booting linux on hardware now.

=> successfully get pass the kernel stage but the userspace load failed
-> deduce the device tree compatibility issue for "serial" i.e. the uart
-> changes from; `compatible = "ns16550a"` to `compatible = "ns16550`

# Run 5 
the kernel boot was successful but the userspace cannot finish the 5 scripts in order to get to the login prompt,
hence changing the chosen mode in order to test if userspace program was broken (by skipping the 5 inits)

# Run 6
added the rdinit=/bin/sh to the bootrag line in the device tree, but did Ctrl + C by accident when copying the content of the load process so had to rerun

# Run 7
skipped the problematic initialisation so that the shell is immediately run after kernel is booted. Output can be found in a .txt file -> problem confirmed: the hardware is stuck at sysctl

looked through the file content on program run for sysctl: if no config file -> should skip the process. but there is no config file yet the boot is still stuck there for nearly 2 hours
=> deduce something wrong with pipeline
=> hypothesise after 7th run completes that the pipeline is stuck due to taking the same page fault over and over again until something happens to fush the TLB

# Run 8
tried running the long pipeline (echo hi | cat | cat | cat &) in background but an error was returned due to not having proper init
afterwards typing each letter becomes much slower (takes around 20s on average after pressing a key for 1 character to turn up in PuTTY)
-> potentially something big occupying the CPU (monopolizing it maybe)

# Run 9 
run simulation and hardware boot overnight to see if there is a page fault when there is a long pipeline
-> looking at the PuTTY terminal log - it took 2 hours to finish the long pipeline 
-> the simulation (done to imitate the hardware being unable to load the init was completed after 8500 M cycles) yet there is still no lines of PIPETEST printed (despite this process being just an echo)
-> decided to change the memory system as hypothesis the instruction fetch is too slow due to using too many cycles (as with the 2nd hang issue)
-> changed the icache (Bertha) and SDRAM (Ginger so that each instruction fetach from icache can be 4-word per line)

# Run 10
typing is much more responsive and got to "buildroot login"
the linux boot is successful after the SDRAM and icache design improvements