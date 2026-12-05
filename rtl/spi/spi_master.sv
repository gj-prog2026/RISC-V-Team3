module spi_master #(
    parameter DIV = 10
)(
    input  logic        clk,
    input  logic        rst,
    //mmio port, same as gpio
    input  logic        mmio_valid,
    input  logic        mmio_we,
    input  logic [1:0]  mmio_size,
    input  logic [31:0] mmio_addr,
    input  logic [31:0] mmio_wdata,
    output logic [31:0] mmio_rdata,
    output logic        mmio_ready,
    output logic        mmio_error,
    //spi pins, mode 3
    output logic        spi_cs_n,
    output logic        spi_sclk,
    output logic        spi_mosi,
    input  logic        spi_miso
);
    logic [1:0]  sel;                 //0 tx, 1 rx, 2 status, 3 cs
    logic        ok;                  //word access, write tx (not busy) or cs, read rx/status/cs
    logic        busy, cs;
    logic [7:0]  tx, rx, rx_sh;
    logic [3:0]  edges;               //16 edges per byte
    logic [$clog2(DIV)-1:0] div;

    assign sel = mmio_addr[3:2];
    assign ok  = mmio_valid && mmio_size == 2'b10 &&
                 (mmio_we ? (sel == 2'd0 && !busy) || sel == 2'd3 : sel != 2'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            busy <= 0; cs <= 0; spi_sclk <= 1;
            tx <= '0; rx <= '0; rx_sh <= '0; edges <= '0; div <= '0;
        end else begin
            if (ok && mmio_we && sel == 2'd3) cs <= mmio_wdata[0];

            if (ok && mmio_we && sel == 2'd0) begin           //start a byte
                busy <= 1; tx <= mmio_wdata[7:0]; edges <= '0; div <= '0;
            end else if (busy) begin
                if (div == DIV-1) begin                       //next edge
                    div      <= '0;
                    spi_sclk <= ~spi_sclk;
                    edges    <= edges + 1;
                    if (spi_sclk) begin                       //falling
                        if (edges != 0) tx <= tx << 1;
                    end else begin                            //rising
                        rx_sh <= {rx_sh[6:0], spi_miso};
                        if (edges == 4'd15) begin             //8th bit
                            busy <= 0;
                            rx   <= {rx_sh[6:0], spi_miso};
                        end
                    end
                end else
                    div <= div + 1;
            end
        end
    end

    always_comb begin
        mmio_rdata = 32'd0;
        if (ok && !mmio_we)
            case (sel)
                2'd1:    mmio_rdata = {24'd0, rx};
                2'd2:    mmio_rdata = {31'd0, busy};
                2'd3:    mmio_rdata = {31'd0, cs};
                default: ;
            endcase
    end

    assign mmio_ready = mmio_valid;   //same cycle
    assign mmio_error = mmio_valid && !ok;
    assign spi_cs_n   = ~cs;
    assign spi_mosi   = tx[7];        //msb first
endmodule
