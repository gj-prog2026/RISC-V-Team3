create_clock -name clk50 -period 20.000 [get_ports MAX10_CLK1_50]
derive_pll_clocks
derive_clock_uncertainty
set_false_path -from [get_ports {KEY[*] SW[*] UART_RXD}]
set_false_path -to [get_ports {LEDR[*] HEX0[*] HEX1[*] HEX2[*] HEX3[*] HEX4[*] HEX5[*] UART_TXD}]

# ---- SDRAM (IS42S16320D-7, DRAM_CLK = PLL c1 at 180 degrees) ----
# clock as it leaves the DRAM_CLK pin, so the SDRAM pins are timed against the chip's edge
create_generated_clock -name sdram_clk -source [get_pins {pll|auto_generated|pll1|clk[1]}] [get_ports DRAM_CLK]

# chip input setup / hold (tIS 1.5 ns / tIH 0.8 ns) for everything the FPGA drives.
# DRAM_CS_N is left out: it is tied to 0 and has no register
set sdram_out [get_ports {DRAM_ADDR[*] DRAM_BA[*] DRAM_RAS_N DRAM_CAS_N DRAM_WE_N DRAM_CKE DRAM_LDQM DRAM_UDQM DRAM_DQ[*]}]
set_output_delay -clock sdram_clk -max  1.5 $sdram_out
set_output_delay -clock sdram_clk -min -0.8 $sdram_out

# read data: valid tAC (6.0 ns max at CL 2) after the chip's edge, held tOH (2.7 ns min)
# launched on a chip edge, captured by dq_in_q on the next controller edge 40 ns later
set_input_delay -clock sdram_clk -max 6.0 [get_ports {DRAM_DQ[*]}]
set_input_delay -clock sdram_clk -min 2.7 [get_ports {DRAM_DQ[*]}]
