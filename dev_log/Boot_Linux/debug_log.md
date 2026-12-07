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