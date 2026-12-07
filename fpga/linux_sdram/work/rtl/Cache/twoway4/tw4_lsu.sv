module tw4_lsu(
    input logic [31:0] ALUResult, WriteData, ReadData,
    input logic [2:0] funct3,
    output logic [31:0] Addr, StoreData, LoadData,
    output logic [3:0] ByteEn
);
    logic [1:0] off;
    assign Addr = ALUResult;
    assign off = ALUResult[1:0];

    //For storing
    always_comb begin
        case (funct3[1:0])
            2'b00: 
                begin ByteEn = 4'b0001 << off;
                      StoreData = {4{WriteData[7:0]}};
                end
            2'b01: 
                begin ByteEn = 4'b0011 << off;
                      StoreData = {2{WriteData[15:0]}};
                end
            2'b10:
                begin ByteEn = 4'b1111;
                      StoreData = WriteData;
                end
            default: 
                begin ByteEn = 4'b0000;
                      StoreData = WriteData;
                end
        endcase
    end

    //For loading
    logic [7:0] b;
    logic [15:0] h;
    assign b = ReadData[off*8 +: 8];
    assign h = off[1] ? ReadData[31:16] : ReadData[15:0];
    always_comb begin
        case (funct3)
            3'b000: LoadData = {{24{b[7]}}, b};
            3'b001: LoadData = {{16{h[15]}}, h};
            3'b010: LoadData = ReadData;
            3'b100: LoadData = {24'b0, b};
            3'b101: LoadData = {16'b0, h};
            default: LoadData = ReadData;
        endcase
    end
endmodule
