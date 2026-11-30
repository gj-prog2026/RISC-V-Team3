// this module is the floating point register file
module fp_regfile #(
    parameter ADDR_WIDTH = 5,
              DATA_WIDTH = 32
)(
    input  logic                  clk,

    input  logic [ADDR_WIDTH-1:0] addr1,
    input  logic [ADDR_WIDTH-1:0] addr2,
    input  logic [ADDR_WIDTH-1:0] addr3,
    input  logic [ADDR_WIDTH-1:0] addr4,

    input  logic                  WEN4,
    input  logic [DATA_WIDTH-1:0] WD4,

    output logic [DATA_WIDTH-1:0] RD1,
    output logic [DATA_WIDTH-1:0] RD2,
    output logic [DATA_WIDTH-1:0] RD3,
    output logic [DATA_WIDTH-1:0] fa0        //plus an fa0 (f10) output for the testbench and Vbuddy
);

logic [DATA_WIDTH-1:0] reg_array [2**ADDR_WIDTH-1:0];       //32 × 32-bit

assign fa0 = reg_array[10] ;

//read ports, instant
assign RD1 = reg_array[addr1];
assign RD2 = reg_array[addr2];
assign RD3 = reg_array[addr3];

//write on the falling edge (or bypass internally) so an instruction in Decode can read a value written back in the same cycle.
always_ff @(negedge clk)
    if (WEN4)
        reg_array[addr4] <= WD4;

endmodule
