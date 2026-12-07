Problem: simulation's boot works but booting in hardware gets stuck at IPI line. 
here's been how i have been debiugging it

hardware boot:
1. reduce size of image -> OpenSBI not shown
2. on top of 1., increase number of cycles -> OpenSBI still not shown

Testing (fair) with simulation:
1. change the simulation to 64MB size (same as board) -> pass in simulation
2. change the method of loading mem -> hardware's images were preloaded by uart_load so do the same for sdram_model.sv
    => now fails in simulation (got stuck before even getting to IPI line)