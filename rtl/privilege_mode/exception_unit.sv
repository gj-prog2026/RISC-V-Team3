module exception_unit (
    // Instruction information
    input logic Valid,
    input logic [31:0] PC,
    input logic [31:0] Instr,
    input logic [1:0] Current_mode,

    // Illegal instruction sources
    input logic IllegalInstruction,
    input logic IllegalSystem,
    input logic CSRIllegal,
    input logic IllegalPrivileged,

    // SYSTEM instructions
    input logic ECALL,
    input logic EBREAK,

    // Instruction fetch exceptions
    input logic FetchFaultValid,
    input logic [4:0] FetchFaultCause,
    input logic [31:0] FetchFaultTval,

    // Branch and jump exceptions
    input logic InstrAddrMisaligned,
    input logic [31:0] TargetAddress,

    // Load, Store, AMO exceptions
    input logic DataFaultValid,
    input logic [4:0] DataFaultCause,
    input logic [31:0] DataFaultTval,

    // Exception outputs
    output logic ExceptionValid,
    output logic [4:0] ExceptionCause,
    output logic [31:0] ExceptionPC,
    output logic [31:0] ExceptionTval

);


    // Privilege modes
    localparam logic [1:0] MODE_U = 2'b00;
    localparam logic [1:0] MODE_S = 2'b01;
    localparam logic [1:0] MODE_M = 2'b11;

    // Exception causes
    localparam logic [4:0] EXC_INSTR_MISALIGNED = 5'd0;
    localparam logic [4:0] EXC_ILLEGAL_INSTR    = 5'd2;
    localparam logic [4:0] EXC_BREAKPOINT       = 5'd3;
    localparam logic [4:0] EXC_ECALL_U = 5'd8;
    localparam logic [4:0] EXC_ECALL_S = 5'd9;
    localparam logic [4:0] EXC_ECALL_M = 5'd11;

    // Illegal instruction detection
    logic illegal_instr;
    assign illegal_instr = IllegalInstruction || IllegalSystem || CSRIllegal || IllegalPrivileged;


    // Exception  selection
    always_comb begin
        ExceptionValid = 1'b0;
        ExceptionCause = 5'b0;
        ExceptionPC    = 32'b0;
        ExceptionTval  = 32'b0;

        // Only valid instructions can generate exceptions.
        if(Valid) begin
            // Instruction fetch fault
            if(FetchFaultValid) begin
                ExceptionValid = 1'b1;
                ExceptionCause = FetchFaultCause;
                ExceptionPC = PC;
                ExceptionTval = FetchFaultTval;
            end

            // Illegal instruction
            else if(illegal_instr) begin
                ExceptionValid = 1'b1;
                ExceptionCause = EXC_ILLEGAL_INSTR;
                ExceptionPC = PC;
                ExceptionTval = Instr;
            end

            // Misaligned branch or jump target
            else if(InstrAddrMisaligned) begin
                ExceptionValid = 1'b1;
                ExceptionCause = EXC_INSTR_MISALIGNED;
                ExceptionPC = PC;
                ExceptionTval = TargetAddress;
            end

            // Environment call
            else if(ECALL) begin
                ExceptionValid = 1'b1;
                ExceptionPC = PC;
                ExceptionTval = 32'b0;

                case(Current_mode)
                    MODE_U:
                        ExceptionCause = EXC_ECALL_U;
                    MODE_S:
                        ExceptionCause = EXC_ECALL_S;
                    MODE_M:
                        ExceptionCause = EXC_ECALL_M;

                    default: begin
                        ExceptionCause = EXC_ILLEGAL_INSTR;
                        ExceptionTval = Instr;
                    end
                endcase
            end

            // Breakpoint
            else if(EBREAK) begin
                ExceptionValid = 1'b1;
                ExceptionCause = EXC_BREAKPOINT;
                ExceptionPC = PC;
                ExceptionTval = PC;
            end

            // Load / Store / AMO exceptions
            else if(DataFaultValid) begin
                ExceptionValid = 1'b1;
                ExceptionCause = DataFaultCause;
                ExceptionPC = PC;
                ExceptionTval = DataFaultTval;

            end
        end
    end



endmodule
