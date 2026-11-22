module tw4_lsu(
    input logic [31:0] alu_result, rs2data, rd_data,
    input logic [2:0] funct3,
    output logic [31:0] addr, wr_data, load_data,
    output logic [3:0] byte_en
);
    logic [1:0] off;
    assign addr = alu_result;
    assign off = alu_result[1:0];

    //For storing
    always_comb begin
        case (funct3[1:0])
            2'b00: 
                begin byte_en = 4'b0001 << off;
                      wr_data = {4{rs2data[7:0]}};
                end
            2'b01: 
                begin byte_en = 4'b0011 << off;
                      wr_data = {2{rs2data[15:0]}};
                end
            2'b10:
                begin byte_en = 4'b1111;
                      wr_data = rs2data;
                end
            default: 
                begin byte_en = 4'b0000;
                      wr_data = rs2data;
                end
        endcase
    end

    //For loading
    logic [7:0] b;
    logic [15:0] h;
    assign b = rd_data[off*8 +: 8];
    assign h = off[1] ? rd_data[31:16] : rd_data[15:0];
    always_comb begin
        case (funct3)
            3'b000: load_data = {{24{b[7]}}, b};
            3'b001: load_data = {{16{h[15]}}, h};
            3'b010: load_data = rd_data;
            3'b100: load_data = {24'b0, b};
            3'b101: load_data = {16'b0, h};
            default: load_data = rd_data;
        endcase
    end
endmodule
