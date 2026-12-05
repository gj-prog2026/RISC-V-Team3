module trap_controller_unit (
    // current privilege mode
    input logic [1:0] Current_mode,
    // pipeline control
    input logic TrapReady,

    input logic ExceptionValid,
    input logic [4:0] ExceptionCause,
    input logic [31:0] ExceptionPC,
    input logic [31:0] ExceptionTval,
    input logic InterruptValid,
    input logic [4:0] InterruptCause,
    input logic InterruptToS,
    input logic [31:0] InterruptPC,
    input logic MRET,
    input logic SRET,
    input logic ReturnValid,
    input logic [31:0] medeleg,
    input logic [31:0] mtvec,
    input logic [31:0] stvec,
    input logic [31:0] mepc,
    input logic [31:0] sepc,

    // CSR trap update
    output logic TrapEnter,
    output logic TrapToS,
    output logic [31:0] TrapPC,
    output logic [31:0] TrapCause,
    output logic [31:0] TrapTval,

    // trap return
    output logic MRETCommit,
    output logic SRETCommit,

    // pipeline control
    output logic RedirectValid,
    output logic [31:0] RedirectPC,
    output logic TrapFlush

);
    localparam logic [1:0] MODE_U = 2'b00;
    localparam logic [1:0] MODE_S = 2'b01;
    localparam logic [1:0] VECTORED = 2'b01;

    logic exception_to_s;
    logic [31:0] trap_vector;

    // exception delegation
    assign exception_to_s = ((Current_mode == MODE_U) || (Current_mode == MODE_S)) && medeleg[ExceptionCause];

    // trap selection and control
    always_comb begin
        TrapEnter = 1'b0;
        TrapToS   = 1'b0;
        TrapPC    = 32'b0;
        TrapCause = 32'b0;
        TrapTval  = 32'b0;
        MRETCommit = 1'b0;
        SRETCommit = 1'b0;
        RedirectValid = 1'b0;
        RedirectPC    = 32'b0;
        trap_vector = 32'b0;

        // only accept events at a safe pipeline boundary
        if(TrapReady) begin
            if(ExceptionValid) begin
                TrapEnter = 1'b1;
                TrapToS   = exception_to_s;
                TrapPC    = ExceptionPC;
                TrapCause = {1'b0, 26'b0, ExceptionCause};
                TrapTval  = ExceptionTval;
            end
            else if(ReturnValid && MRET) begin
                MRETCommit = 1'b1;
                RedirectValid = 1'b1;
                RedirectPC = mepc;
            end
            else if(ReturnValid && SRET) begin
                SRETCommit = 1'b1;
                RedirectValid = 1'b1;
                RedirectPC = sepc;
            end
            else if(InterruptValid) begin
                TrapEnter = 1'b1;
                TrapToS   = InterruptToS;
                TrapPC    = InterruptPC;
                TrapCause = {1'b1, 26'b0, InterruptCause};
                TrapTval  = 32'b0;
            end
        end

        // trap handler address selection
        if(TrapEnter) begin
            RedirectValid = 1'b1;
            // select machine or supervisor trap vector
            trap_vector = TrapToS ? stvec : mtvec;
            RedirectPC = {trap_vector[31:2], 2'b00};
            if((trap_vector[1:0] == VECTORED) && TrapCause[31]) begin
                RedirectPC = RedirectPC + {25'b0, TrapCause[4:0], 2'b00};
            end
        end
    end

    // flush the affected pipeline stages on a trap or return
    assign TrapFlush = RedirectValid;



endmodule
