module branch_logic (
    input logic Branch,
    input logic Jump,
    input logic Jalr,
    input logic [2:0] funct3,
    input logic Z, N, C, V,
    output logic [1:0] PCsrc
);
    logic branch_taken;

    always_comb begin
        case(funct3)
            3'b000: branch_taken = Z;          // beq
            3'b001: branch_taken = ~Z;         // bne
            3'b100: branch_taken = N ^ V;      // blt (signed)
            3'b101: branch_taken = ~(N ^ V);   // bge (signed)
            3'b110: branch_taken = ~C;         // bltu (unsigned)
            3'b111: branch_taken = C;          // bgeu (unsigned)
            default: branch_taken = 1'b0;
        endcase
    end

    always_comb begin
        if(Jalr)
            PCsrc = 2'b10;
        else if(Jump || (Branch && branch_taken))
            PCsrc = 2'b01;
        else
            PCsrc = 2'b00;
    end
endmodule
