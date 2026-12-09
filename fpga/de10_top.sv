//DE10-Lite board wrapper for the pipelined CPU, SDRAM version (USE_SDRAM = 1)
//KEY0 = reset (the CPU also resets itself at power-up), KEY1 = trigger
//LEDR[9:0] = a0[9:0], HEX5..HEX0 = a0[23:0] in hex
//UART on the Arduino header, 115200 8N1: D1 = TX out of the FPGA, D0 = RX into the FPGA
//SDRAM: 64 MB IS42S16320 on the board, driven by rtl/Memory/sdram_ctrl.sv
//
//Clocks come from a PLL (altpll, 50 MHz in):
//  c0 = 12.5 MHz, 0 degrees   -> the CPU and the SDRAM controller
//  c1 = 12.5 MHz, 180 degrees -> DRAM_CLK pin. The chip clocks in the controller's outputs
//                                half a cycle (40 ns) after they change, and the controller
//                                samples read data half a cycle after the chip drives it,
//                                so every SDRAM pin has ~40 ns setup and hold. sdram_ctrl
//                                counts its read latency for this (the sim model runs on negedge)
module de10_top (
    input  logic        MAX10_CLK1_50,
    input  logic [1:0]  KEY,             //active low
    input  logic [9:0]  SW,              //not used yet
    output logic [9:0]  LEDR,
    output logic [7:0]  HEX0, HEX1, HEX2, HEX3, HEX4, HEX5,  //active low, bit 7 = DP
    output logic        UART0_TXD,        //Arduino D1, to the adapter's RX
    input  logic        UART0_RXD,        //Arduino D0, from the adapter's TX
    output logic        UART1_TXD,
    input  logic        UART1_RXD,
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
        .clk1_phase_shift       ("40000"),       //ps, half of the 80 ns period = 180 degrees (sdram_ctrl relies on this)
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
        .uart0_tx    (UART0_TXD),
        .uart0_rx    (UART0_RXD),
        .uart1_tx    (UART1_TXD),
        .uart1_rx    (UART1_RXD),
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
        .DRAM_DQ_IN  (DRAM_DQ)
    );

    //the controller splits DQ into out / output-enable / in (so Verilator can simulate it),
    //the real pins are one bidirectional bus
    assign DRAM_DQ   = dq_oe ? dq_out : 16'bz;
    assign DRAM_UDQM = dqm[1];
    assign DRAM_LDQM = dqm[0];

    //---------------- displays ----------------
    assign LEDR = a0[9:0];

    //hex digit to 7-segment, active low, segments g..a
    function automatic logic [6:0] seg7 (input logic [3:0] d);
        case (d)
            4'h0: seg7 = 7'b1000000;  4'h1: seg7 = 7'b1111001;
            4'h2: seg7 = 7'b0100100;  4'h3: seg7 = 7'b0110000;
            4'h4: seg7 = 7'b0011001;  4'h5: seg7 = 7'b0010010;
            4'h6: seg7 = 7'b0000010;  4'h7: seg7 = 7'b1111000;
            4'h8: seg7 = 7'b0000000;  4'h9: seg7 = 7'b0010000;
            4'hA: seg7 = 7'b0001000;  4'hB: seg7 = 7'b0000011;
            4'hC: seg7 = 7'b1000110;  4'hD: seg7 = 7'b0100001;
            4'hE: seg7 = 7'b0000110;  default: seg7 = 7'b0001110;
        endcase
    endfunction

    assign HEX0 = {1'b1, seg7(a0[3:0])};
    assign HEX1 = {1'b1, seg7(a0[7:4])};
    assign HEX2 = {1'b1, seg7(a0[11:8])};
    assign HEX3 = {1'b1, seg7(a0[15:12])};
    assign HEX4 = {1'b1, seg7(a0[19:16])};
    assign HEX5 = {1'b1, seg7(a0[23:20])};
endmodule
