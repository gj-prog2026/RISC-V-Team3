module pwm(
    input  logic        clk,
    input  logic        rst,
    //mmio port same as gpio
    input  logic        mmio_valid,
    input  logic        mmio_we,
    input  logic [1:0]  mmio_size,
    /* verilator lint_off UNUSED */
    input  logic [31:0] mmio_addr,
    /* verilator lint_on UNUSED */
    input  logic [31:0] mmio_wdata,

    output logic [31:0] mmio_rdata,
    output logic        mmio_ready,
    output logic        mmio_error,

    // 1 bit only as it just stays high for clk_cycle count < DUTY (a value stored in DUTY register which is pulse length)
    output logic        pwm_out
);

// register numbers that pwm.sv access (using mmio_addr)
typedef enum logic [1:0] {PERIOD, DUTY, ENABLE} pwm_reg;

logic [31:0] period, duty;   // 32 bits to match the bus size - prevent truncation
logic        enable;
logic [31:0] count;
logic [1:0] sel;            // = mmio_addr[3:2]
logic       ok;             // legal access?

assign sel = mmio_addr[3:2];
assign ok = mmio_valid && mmio_size == 2'b10 && sel != 2'd3;

// this combinational logic block loads whatever value saved in
// the selected register into mmio_rdata
always_comb begin
    mmio_rdata = '0;
    if (ok && !mmio_we) begin
        case(sel)
            PERIOD: mmio_rdata = period;
            DUTY: mmio_rdata = duty;
            ENABLE: mmio_rdata = {31'b0, enable};
            default: mmio_rdata = '0;
        endcase
    end
end

// cycles = clk freq * time
always_ff @(posedge clk) begin
    // if reset happens, load the default setting in cycle num (from SG90 datasheet)
    // but there may be some discrepancies
    if(rst) begin
        period <= 32'd250_000;       // 12.5MHz (from PLL: a dedicated clock generating unit built into fpga) * 20ms = 250000
        duty <= 32'd18_750;          // 1.5ms * 12.5 MHz = 18750 
        enable <= 1'b0;
    end
    else if(ok && mmio_we) begin
        case (sel)
            PERIOD: period <= mmio_wdata;     // from sw
            DUTY:   duty   <= mmio_wdata;   
            ENABLE: enable <= mmio_wdata[0];     // only bit 0 of the bus matters
            default: ;
        endcase
    end
end

// counter
// period counts the total number of cycles in 1 full pwm cycle
// whereas duty counts the number of cycles in the period when pwm_out is high
always_ff @(posedge clk) begin
    if(rst || !enable) count <= '0;
    // max. value
    else if(count >= period - 1) count <= '0;
    else count <= count + 32'd1;
end

assign pwm_out = enable && (count < duty);

// always answers in the same cycle so no need specific logic to monitor when output is ready
assign mmio_ready = mmio_valid;            
assign mmio_error = mmio_valid && !ok;      // bad size or offset 0xC
endmodule
