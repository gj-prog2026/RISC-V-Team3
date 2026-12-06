//DE10-Lite board wrapper for the pipelined CPU, SDRAM version (USE_SDRAM = 1)
// this wrapper is for board c microcontroller specifically
//KEY0 = reset (the CPU also resets itself at power-up), KEY1 = trigger (also readable through GPIO)
//LEDR, SW, KEY: GPIO at 0x10002000; HEX5..HEX0: 7-segment at 0x10003000
//UART on the Arduino header, 115200 8N1: D1 = TX out of the FPGA, D0 = RX into the FPGA
//SDRAM: 64 MB IS42S16320 on the board, driven by rtl/Memory/sdram_ctrl.sv

//Clocks come from a PLL (altpll, 50 MHz in):
//  c0 = 50 MHz, 0 degrees   -> the CPU and the SDRAM controller
//  c1 = 50 MHz, -3 ns       -> DRAM_CLK pin. The SDRAM chip's clock edge comes slightly
//                              before the FPGA's, which gives the commands time to settle
//                              and keeps read data in the same cycle as in simulation
module de10_top (
    input  logic        MAX10_CLK1_50,
    input  logic [1:0]  KEY,             //active low
    input  logic [9:0]  SW,              //read through GPIO
    output logic [9:0]  LEDR,
    output logic [7:0]  HEX0, HEX1, HEX2, HEX3, HEX4, HEX5,  //active low, bit 7 = DP
    output logic        UART_TXD,        //Arduino D1, to the adapter's RX
    input  logic        UART_RXD,        //Arduino D0, from the adapter's TX
    //G-sensor (ADXL345) on the board
    output logic        GSENSOR_CS_N,    //chip select, active low
    output logic        GSENSOR_SCLK,    //spi clock
    output logic        GSENSOR_SDI,     //data to the sensor (MOSI)
    input  logic        GSENSOR_SDO,     //data from the sensor (MISO)

    // PWM
    output logic        PWM_OUT, 

    //SDRAM
    output logic        DRAM_CLK,
    output logic        DRAM_CKE,
    output logic        DRAM_CS_N, DRAM_RAS_N, DRAM_CAS_N, DRAM_WE_N,
    output logic [1:0]  DRAM_BA,
    output logic [12:0] DRAM_ADDR,
    output logic        DRAM_LDQM, DRAM_UDQM,
    inout  wire  [15:0] DRAM_DQ
);
    //---------------- clocks ----------------
    logic [4:0] pll_clk;
    logic       pll_locked, clk;

    altpll #(
        .operation_mode         ("NORMAL"),
        .intended_device_family ("MAX 10"),
        .lpm_type               ("altpll"),
        .pll_type               ("AUTO"),
        .inclk0_input_frequency (20000),         //ps, 50 MHz
        .compensate_clock       ("CLK0"),
        .width_clock            (5),
        .clk0_multiply_by       (1),
        .clk0_divide_by         (4),
        .clk0_duty_cycle        (50),
        .clk0_phase_shift       ("0"),
        .clk1_multiply_by       (1),
        .clk1_divide_by         (4),
        .clk1_duty_cycle        (50),
        .clk1_phase_shift ("-20000"),       //ps, sdram clock ahead
        .port_inclk0            ("PORT_USED"),
        .port_clk0              ("PORT_USED"),
        .port_clk1              ("PORT_USED"),
        .port_locked            ("PORT_USED")
    ) pll (
        .inclk  ({1'b0, MAX10_CLK1_50}),
        .clk    (pll_clk),
        .locked (pll_locked)
    );

    assign clk      = pll_clk[0];
    assign DRAM_CLK = pll_clk[1];

    //---------------- reset ----------------
    //sync the keys to clk (2 flops each)
    logic [1:0] key_s1, key_s2;
    always_ff @(posedge clk) begin
        key_s1 <= KEY;
        key_s2 <= key_s1;
    end

    //reset held until the PLL has locked, then for 16 more cycles, and while KEY0 is pressed
    logic [3:0] por = 4'd0;
    logic       rst;
    always_ff @(posedge clk)
        if (!key_s2[0] || !pll_locked) por <= 4'd0;
        else if (!(&por))              por <= por + 4'd1;
    assign rst = !(&por);

    //---------------- cpu ----------------
    logic [31:0] a0;
    logic [1:0]  dqm;
    logic [15:0] dq_out;
    logic        dq_oe;

    top #(.DATA_CACHE(1), .USE_SDRAM(1)) cpu (
        .clk         (clk),
        .rst         (rst),
        .trigger     (!key_s2[1]),
        .a0          (a0),
        .uart_tx     (UART_TXD),
        .uart_rx     (UART_RXD),
        .DRAM_CKE    (DRAM_CKE),
        .DRAM_CS_N   (DRAM_CS_N),
        .DRAM_RAS_N  (DRAM_RAS_N),
        .DRAM_CAS_N  (DRAM_CAS_N),
        .DRAM_WE_N   (DRAM_WE_N),
        .DRAM_BA     (DRAM_BA),
        .DRAM_ADDR   (DRAM_ADDR),
        .DRAM_DQM    (dqm),
        .DRAM_DQ_OUT (dq_out),
        .DRAM_DQ_OE  (dq_oe),
        .DRAM_DQ_IN  (DRAM_DQ),
        //board C peripherals
        .spi_cs_n    (GSENSOR_CS_N),
        .spi_sclk    (GSENSOR_SCLK),
        .spi_mosi    (GSENSOR_SDI),
        .spi_miso    (GSENSOR_SDO),
        .ledr        (LEDR),
        .sw          (SW),
        .key         (KEY),
        .hex0        (HEX0),
        .hex1        (HEX1),
        .hex2        (HEX2),
        .hex3        (HEX3),
        .hex4        (HEX4),
        .hex5        (HEX5),
        .wdt_timeout (),     // watchdog timer
        .pwm_out     (PWM_OUT)
    );

    //the controller splits DQ into out / output-enable / in (so Verilator can simulate it),
    //the real pins are one bidirectional bus
    assign DRAM_DQ   = dq_oe ? dq_out : 16'bz;
    assign DRAM_UDQM = dqm[1];
    assign DRAM_LDQM = dqm[0];

endmodule
