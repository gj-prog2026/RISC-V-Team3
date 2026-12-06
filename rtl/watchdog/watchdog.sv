// fixed watchdog: should not be disabled once enabled unless reset
// fires a short reset pulse when timeout
// software should not be able to turn it off anytime
module watchdog #(
    parameter logic [31:0] DEFAULT_TIMEOUT = 32'd25_000_000
)(
    input logic clk,
    input logic rst,
    // MMIO: memory-mapped inpu/output
    // peripherals are given addresses as if they are mem
    // and CPU communicate with them via load/store instructions
    input logic MMIO_valid,
    input logic MMIO_we,
    input logic [1:0]  MMIO_size,
    input logic [11:0] MMIO_addr,
    input logic [31:0] MMIO_wdata,

    output logic [31:0] MMIO_rdata,
    output logic MMIO_ready,
    output logic MMIO_error,
    output logic watchdog_timeout   // goes high when timeout
);
    // register addresses
    localparam logic [11:0] CONTROL_ADDR = 12'h000;
    localparam logic [11:0] TIMEOUT_ADDR = 12'h004;
    localparam logic [11:0] KICK_ADDR    = 12'h008;
    localparam logic [11:0] STATUS_ADDR  = 12'h00C;
    localparam logic [11:0] COUNTER_ADDR = 12'h010;
    localparam logic [31:0] KICK_VALUE   = 32'hA5A5_5A5A;

    logic watchdog_enable;
    logic [31:0] timeout_value;
    logic [31:0] counter;
    logic timeout_flag;
    logic write_en;
    logic kick_valid;
    logic disable_req;

    assign MMIO_ready = MMIO_valid && !rst;
    assign write_en = MMIO_valid && MMIO_ready && MMIO_we && !MMIO_error;
    assign kick_valid = write_en && (MMIO_addr == KICK_ADDR) && (MMIO_wdata == KICK_VALUE);
    assign disable_req = write_en && (MMIO_addr == CONTROL_ADDR) && !MMIO_wdata[0];

    // MMIO read and access check
    always_comb begin
        MMIO_rdata = 32'b0;
        MMIO_error = 1'b0;
        if (MMIO_ready) begin
            if (MMIO_size != 2'b10) begin
                MMIO_error = 1'b1;
            end
            else begin
                case (MMIO_addr)
                    CONTROL_ADDR: begin
                        MMIO_rdata =
                            {31'b0, watchdog_enable};
                    end
                    TIMEOUT_ADDR: begin
                        MMIO_rdata = timeout_value;
                        if (MMIO_we && (MMIO_wdata == 32'b0 || watchdog_enable))
                            MMIO_error = 1'b1;
                    end
                    KICK_ADDR: begin
                        if (!MMIO_we)
                            MMIO_error = 1'b1;
                    end
                    STATUS_ADDR: begin
                        MMIO_rdata = {31'b0, timeout_flag};
                        if (MMIO_we)
                            MMIO_error = 1'b1;
                    end
                    COUNTER_ADDR: begin
                        MMIO_rdata = counter;
                        if (MMIO_we)
                            MMIO_error = 1'b1;
                    end

                    default: begin
                        MMIO_error = 1'b1;
                    end
                endcase
            end
        end
    end


    // configuration register writes
    always_ff @(posedge clk) begin
        if (rst) begin
            watchdog_enable <= 1'b0;
            timeout_value <= (DEFAULT_TIMEOUT == 32'b0) ? 32'd1 : DEFAULT_TIMEOUT;
        end
        else if (write_en) begin
            case (MMIO_addr)
                CONTROL_ADDR:
                    watchdog_enable <= MMIO_wdata[0];
                TIMEOUT_ADDR:
                    timeout_value <= MMIO_wdata;
                default: begin
                end
            endcase
        end
    end

    // watchdog counter and timeout detection
    always_ff @(posedge clk) begin
        if (rst) begin
            counter      <= 32'b0;
            timeout_flag <= 1'b0;
        end
        else if (!timeout_flag) begin
            if (!watchdog_enable || disable_req) begin
                counter <= 32'b0;
            end
            else if (kick_valid) begin
                counter <= 32'b0;
            end
            else if (counter >= timeout_value - 32'd1) begin
                counter      <= timeout_value;
                timeout_flag <= 1'b1;
            end
            else begin
                counter <= counter + 32'd1;
            end
        end
    end
    assign watchdog_timeout = timeout_flag;


endmodule
