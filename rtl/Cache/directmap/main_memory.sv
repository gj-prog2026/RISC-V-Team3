module main_memory #(
    parameter WIDTH = 32
)(
    input  logic             clk,
    input logic              rst,
    input  logic             mem_req,
    input  logic             mem_wr,
    input  logic [WIDTH-1:0] mem_wdata,
    input  logic [3:0]       mem_byte_en,
    input  logic [WIDTH-1:0] mem_addr,
    output logic             mem_ready,
    output logic [WIDTH-1:0] mem_rdata
);
    logic [WIDTH-1:0] ram [0:32767];

    // hold mem_req, mem_addr and mem_wdata steady until mem_ready
    always_ff @(posedge clk) begin
        if (rst) begin
            mem_ready <= 1'b0;
        end else begin
            mem_ready <= 1'b0;
            if (mem_req && !mem_ready) begin
                if (mem_wr) begin
                    for (int i = 0; i < 4; i++)
                        if (mem_byte_en[i])
                            ram[mem_addr[16:2]][i*8 +: 8] <= mem_wdata[i*8 +: 8];
                end else begin
                    mem_rdata <= ram[mem_addr[16:2]];
                end
                mem_ready <= 1'b1;   // for both reads and writes
            end
        end
    end
endmodule
