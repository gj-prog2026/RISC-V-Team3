module amo_mux (
    input  logic        mem_write,  
    input  logic        mem_read,  
    input  logic        amo, 
    input  logic        sc, 
    input  logic        sc_pass, 
    input  logic        amo_we,
    input  logic [31:0] rs2, 
    input  logic [31:0] new_val, 
    input  logic [31:0] old_val,
    input  logic [31:0] rd_data,
    output logic        wr_en, 
    output logic [31:0] wr_data,
    output logic [31:0] result
);

    // write enable
    assign wr_en = mem_write || amo_we|| (sc && sc_pass);

    // write data
    assign wr_data = amo_we ? new_val : rs2;

    // value written back to rd
    always_comb
        if (amo)         result = old_val;
        else if (sc)     result = {31'b0, ~sc_pass};
        else             result = rd_data;
endmodule
