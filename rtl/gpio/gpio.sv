module gpio (
    input  logic        clk,
    input  logic        rst,
    //mmio port from client.sv
    input  logic        mmio_valid,
    input  logic        mmio_we,
    input  logic [1:0]  mmio_size,
    input  logic [31:0] mmio_addr,
    input  logic [31:0] mmio_wdata,
    output logic [31:0] mmio_rdata,
    output logic        mmio_ready,
    output logic        mmio_error,
    //board pins
    output logic [9:0]  ledr,
    input  logic [9:0]  sw,
    input  logic [1:0]  key           //active-low
);
    logic [9:0] sw_m, sw_s;           //2-flop sync, inputs not on clk
    logic [1:0] key_m, key_s;
    logic [1:0] sel;                  //0 leds, 1 switches, 2 keys
    logic       ok;                   //word access, valid reg, only leds writable

    assign sel = mmio_addr[3:2];
    assign ok  = mmio_valid && mmio_size == 2'b10 && sel != 2'd3 && (!mmio_we || sel == 2'd0);

    always_ff @(posedge clk) begin
        sw_m  <= sw;  sw_s  <= sw_m;
        key_m <= key; key_s <= key_m;
        if (rst)                ledr <= '0;
        else if (ok && mmio_we) ledr <= mmio_wdata[9:0];
    end

    always_comb begin
        mmio_rdata = 32'd0;
        if (ok && !mmio_we)
            case (sel)
                2'd0:    mmio_rdata = {22'd0, ledr};
                2'd1:    mmio_rdata = {22'd0, sw_s};
                2'd2:    mmio_rdata = {30'd0, ~key_s};   //pressed = 1
                default: ;
            endcase
    end

    assign mmio_ready = mmio_valid;   //same cycle
    assign mmio_error = mmio_valid && !ok;
endmodule
