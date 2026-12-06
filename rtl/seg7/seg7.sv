module seg7 (
    input  logic        clk,
    input  logic        rst,
    //mmio port same as gpio
    input  logic        mmio_valid,
    input  logic        mmio_we,
    input  logic [1:0]  mmio_size,
    input  logic [31:0] mmio_addr,
    input  logic [31:0] mmio_wdata,
    output logic [31:0] mmio_rdata,
    output logic        mmio_ready,
    output logic        mmio_error,
    //board pins, active-low, bit 7 is the dot
    output logic [7:0]  hex0, hex1, hex2, hex3, hex4, hex5
);
    logic [23:0] value;               //hex0 = value[3:0]
    logic        ok;                  //word access to 0x0

    assign ok = mmio_valid && mmio_size == 2'b10 && mmio_addr[3:2] == 2'd0;

    always_ff @(posedge clk) begin
        if (rst)                value <= '0;
        else if (ok && mmio_we) value <= mmio_wdata[23:0];
    end

    assign mmio_rdata = (ok && !mmio_we) ? {8'd0, value} : 32'd0;
    assign mmio_ready = mmio_valid;   //same cycle
    assign mmio_error = mmio_valid && !ok;

    //segments, 1 = on (invert at output)
    function automatic logic [6:0] digit(input logic [3:0] d);
        case (d)
            4'h0: digit = 7'b0111111;
            4'h1: digit = 7'b0000110;
            4'h2: digit = 7'b1011011;
            4'h3: digit = 7'b1001111;
            4'h4: digit = 7'b1100110;
            4'h5: digit = 7'b1101101;
            4'h6: digit = 7'b1111101;
            4'h7: digit = 7'b0000111;
            4'h8: digit = 7'b1111111;
            4'h9: digit = 7'b1101111;
            4'ha: digit = 7'b1110111;
            4'hb: digit = 7'b1111100;
            4'hc: digit = 7'b0111001;
            4'hd: digit = 7'b1011110;
            4'he: digit = 7'b1111001;
            4'hf: digit = 7'b1110001;
        endcase
    endfunction

    //invert for active-low
    assign hex0 = ~{1'b0, digit(value[3:0])};
    assign hex1 = ~{1'b0, digit(value[7:4])};
    assign hex2 = ~{1'b0, digit(value[11:8])};
    assign hex3 = ~{1'b0, digit(value[15:12])};
    assign hex4 = ~{1'b0, digit(value[19:16])};
    assign hex5 = ~{1'b0, digit(value[23:20])};
endmodule
