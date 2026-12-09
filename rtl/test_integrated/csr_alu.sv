module csr_alu (
    input logic [1:0] CSROp,
    input logic CSRImm,
    input logic CSRReadReq,
    input logic [31:0] RS1Data,
    input logic [4:0] uimm,
    input logic [31:0] CSRReadData,
    input logic [31:0] CSRModifyBase,
    input logic access_ok,

    output logic [31:0] CSRWriteData,
    output logic [31:0] CSRResult
);
    // CSR operations
    localparam logic [1:0] CSR_WRITE = 2'b01;
    localparam logic [1:0] CSR_SET   = 2'b10;
    localparam logic [1:0] CSR_CLEAR = 2'b11;

    // select imm or reg
    logic [31:0] Operand;
    assign Operand = CSRImm ? {27'b0, uimm} : RS1Data;

    always_comb begin
        CSRWriteData = 32'b0;
        case(CSROp)
            CSR_WRITE: begin
                CSRWriteData = Operand;
            end
            CSR_SET: begin
                CSRWriteData = CSRModifyBase | Operand;
            end
            CSR_CLEAR: begin
                CSRWriteData = CSRModifyBase & ~Operand;
            end
            default: begin
                CSRWriteData = 32'b0;
            end
        endcase
    end

    // Return the old CSR value to rd
    assign CSRResult = (access_ok && CSRReadReq) ? CSRReadData : 32'b0;

endmodule
