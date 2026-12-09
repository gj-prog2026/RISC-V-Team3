module regfile #(
    parameter ADDR_WIDTH = 5,
              DATA_WIDTH = 32
)(
    input  logic                  clk,
    input  logic [ADDR_WIDTH-1:0] addr1,
    input  logic [ADDR_WIDTH-1:0] addr2,
    input  logic [ADDR_WIDTH-1:0] addr3,
    input  logic                  WEN3,
    input  logic [DATA_WIDTH-1:0] WD3,
    input  logic [ADDR_WIDTH-1:0] addr4,    //second write port, used by the FPU (feq/flt/fle, fclass, fcvt.w.s results)
    input  logic                  WEN4,
    input  logic [DATA_WIDTH-1:0] WD4,
    output logic [DATA_WIDTH-1:0] RD1,
    output logic [DATA_WIDTH-1:0] RD2,
    output logic [DATA_WIDTH-1:0] a0        //plus an a0 (x10) output for the testbench and Vbuddy
);

logic [DATA_WIDTH-1:0] reg_array [2**ADDR_WIDTH-1:0];       //32 × 32-bit

//read ports, instant
assign RD1 = (addr1 == 0) ? '0 : reg_array[addr1];
assign RD2 = (addr2 == 0) ? '0 : reg_array[addr2];
//x0 always 0
assign a0  = reg_array[10];

//write on the falling edge (or bypass internally) so an instruction in Decode can read a value written back in the same cycle.
//the two ports never write the same register in the same cycle: the FPU scoreboard stops a newer
//instruction from writing a register an FPU operation is still computing
always_ff @(negedge clk) begin
    if (WEN3 && addr3 != 0)
        reg_array[addr3] <= WD3;
    if (WEN4 && addr4 != 0)
        reg_array[addr4] <= WD4;
end

endmodule
