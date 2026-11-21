module hazard_unit (
    input logic [6:0] op, //the opcode from 32bit instruction
    input logic [4:0] DecodeRs1, DecodeRs2,
    input logic [4:0] ExecuteRs1, ExecuteRs2, ExecuteRd,
    input logic [4:0] MemoryRd, WritebackRd,
    input logic MemoryRegWrite, WritebackRegWrite,
    input logic [1:0] ResultSrc, PCsrc,
    output logic [1:0] ForwardA, ForwardB,
    output logic StallFetch, StallDecode, FlushDecode, FlushExecute
);
    logic memory_writes, writeback_writes;
    logic uses_rs1, uses_rs2;
    logic load_use, redirect;

    assign memory_writes = MemoryRegWrite && (MemoryRd != 5'd0);
    assign writeback_writes = WritebackRegWrite && (WritebackRd != 5'd0);

    always_comb begin
        ForwardA = 2'b00;
        if (memory_writes && (MemoryRd == ExecuteRs1))
            ForwardA = 2'b10;
        else if (writeback_writes && (WritebackRd == ExecuteRs1))
            ForwardA = 2'b01;

        ForwardB = 2'b00;
        if (memory_writes && (MemoryRd == ExecuteRs2))
            ForwardB = 2'b10;
        else if (writeback_writes && (WritebackRd == ExecuteRs2))
            ForwardB = 2'b01;
    end

    always_comb begin
        uses_rs1 = 1'b0;
        uses_rs2 = 1'b0;
        case (op)
            7'b0110011, 7'b0100011, 7'b1100011: begin
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
            end
            7'b0010011, 7'b0000011, 7'b1100111:
                uses_rs1 = 1'b1;
            default: ;
        endcase
    end

    assign load_use = (ResultSrc == 2'b01) && (ExecuteRd != 5'd0) &&
                      ((uses_rs1 && (DecodeRs1 == ExecuteRd)) ||
                       (uses_rs2 && (DecodeRs2 == ExecuteRd)));
    assign redirect = (PCsrc == 2'b01) || (PCsrc == 2'b10);

    assign StallFetch = load_use && !redirect;
    assign StallDecode = StallFetch;
    assign FlushDecode = redirect;
    assign FlushExecute = load_use || redirect;
endmodule
