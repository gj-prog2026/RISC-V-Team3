module client (
    input logic clk,
    input logic rst,

    // MMIO interface
    input logic MMIO_valid,
    input logic MMIO_we,
    input logic [1:0] MMIO_size,
    input logic [31:0] MMIO_addr,
    input logic [31:0] MMIO_wdata,

    output logic [31:0] MMIO_rdata,
    output logic MMIO_ready,
    output logic MMIO_error,

    // Interrupt signals
    output logic MSIP,
    output logic MTIP,

    // Timer value
    output logic [63:0] mtime
);

    // Register addresses
    localparam logic [31:0] MSIP_ADDR = 32'h0200_0000;
    localparam logic [31:0] MTIMECMP_LO_ADDR = 32'h0200_4000;
    localparam logic [31:0] MTIMECMP_HI_ADDR = 32'h0200_4004;
    localparam logic [31:0] MTIME_LO_ADDR = 32'h0200_BFF8;
    localparam logic [31:0] MTIME_HI_ADDR = 32'h0200_BFFC;

    // Internal registers
    logic [63:0] mtimecmp;
    logic msip_reg;
    logic addr_valid;
    logic write_valid;

    // Address decoder
    always_comb begin
        case (MMIO_addr)
            MSIP_ADDR,
            MTIMECMP_LO_ADDR,
            MTIMECMP_HI_ADDR,
            MTIME_LO_ADDR,
            MTIME_HI_ADDR:
                addr_valid = 1'b1;

            default:
                addr_valid = 1'b0;
        endcase
    end

    // MMIO control
    assign MMIO_ready = MMIO_valid;
    assign MMIO_error = MMIO_valid && (!addr_valid || MMIO_size != 2'b10);
    assign write_valid = MMIO_valid && MMIO_we && MMIO_ready && !MMIO_error;

    // Machine timer counter
    always_ff @(posedge clk) begin
        if (rst)
            mtime <= 64'd0;
        else if (write_valid &&
                 MMIO_addr == MTIME_LO_ADDR)
            mtime <= {mtime[63:32], MMIO_wdata};
        else if (write_valid &&
                 MMIO_addr == MTIME_HI_ADDR)
            mtime <= {MMIO_wdata, mtime[31:0]};
        else
            mtime <= mtime + 64'd1;
    end

    // Register write logic
    always_ff @(posedge clk) begin
        if (rst) begin
            mtimecmp <= 64'hFFFF_FFFF_FFFF_FFFF;
            msip_reg <= 1'b0;
        end

        else if (write_valid) begin
            case (MMIO_addr)
                MSIP_ADDR:
                    msip_reg <= MMIO_wdata[0];

                MTIMECMP_LO_ADDR:
                    mtimecmp[31:0] <= MMIO_wdata;

                MTIMECMP_HI_ADDR:
                    mtimecmp[63:32] <= MMIO_wdata;

                default: begin
                end
            endcase
        end
    end

    // Register read logic
    always_comb begin
        MMIO_rdata = 32'd0;
        if (MMIO_valid && !MMIO_we && !MMIO_error) begin
            case (MMIO_addr)
                MSIP_ADDR:
                    MMIO_rdata = {31'd0, msip_reg};

                MTIMECMP_LO_ADDR:
                    MMIO_rdata = mtimecmp[31:0];

                MTIMECMP_HI_ADDR:
                    MMIO_rdata = mtimecmp[63:32];

                MTIME_LO_ADDR:
                    MMIO_rdata = mtime[31:0];

                MTIME_HI_ADDR:
                    MMIO_rdata = mtime[63:32];

                default:
                    MMIO_rdata = 32'd0;
            endcase
        end
    end

    // Interrupt generation
    assign MSIP = msip_reg;
    assign MTIP = (mtime >= mtimecmp);



endmodule
