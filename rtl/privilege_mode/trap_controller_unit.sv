module trap_controller_unit (
    // Current privilege mode
    input logic [1:0] Current_mode,

    // Exception information
    input logic ExceptionValid,
    input logic [4:0] ExceptionCause,
    input logic [31:0] ExceptionPC,
    input logic [31:0] ExceptionTval,

    // Interrupt information
    input logic InterruptValid,
    input logic [4:0] InterruptCause,
    input logic InterruptToS,
    input logic [31:0] InterruptPC,

    // SYSTEM instructions
    input logic MRET,
    input logic SRET,
    input logic ReturnValid,

    // Pipeline control
    input logic TrapReady,

    // CSR information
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

    // Trap return
    output logic MRETCommit,
    output logic SRETCommit,

    // Pipeline control
    output logic RedirectValid,
    output logic [31:0] RedirectPC,
    output logic TrapFlush

);

    // Privilege modes
    localparam logic [1:0] MODE_U = 2'b00;
    localparam logic [1:0] MODE_S = 2'b01;

    // Trap vector modes
    localparam logic [1:0] VECTORED = 2'b01;

    // Exception delegation
    logic exception_to_s;
    assign exception_to_s = ((Current_mode == MODE_U) || (Current_mode == MODE_S)) && medeleg[ExceptionCause];

    // Selected trap vector
    logic [31:0] trap_vector;



    // Trap selection and control
    always_comb begin
        // Default CSR outputs
        TrapEnter = 1'b0;
        TrapToS   = 1'b0;
        TrapPC    = 32'b0;
        TrapCause = 32'b0;
        TrapTval  = 32'b0;

        // Default return outputs
        MRETCommit = 1'b0;
        SRETCommit = 1'b0;

        // Default pipeline outputs
        RedirectValid = 1'b0;
        RedirectPC    = 32'b0;
        trap_vector = 32'b0;

        // Only accept events at a safe pipeline boundary
        if(TrapReady) begin
            // Synchronous exception
            if(ExceptionValid) begin
                TrapEnter = 1'b1;
                TrapToS   = exception_to_s;
                TrapPC    = ExceptionPC;
                TrapCause = {1'b0, 26'b0, ExceptionCause};
                TrapTval  = ExceptionTval;
            end

            // Machine trap return
            else if(ReturnValid && MRET) begin
                MRETCommit = 1'b1;
                RedirectValid = 1'b1;
                RedirectPC = mepc;
            end

            // Supervisor trap return
            else if(ReturnValid && SRET) begin
                SRETCommit = 1'b1;
                RedirectValid = 1'b1;
                RedirectPC = sepc;
            end

            // Asynchronous interrupt
            else if(InterruptValid) begin
                TrapEnter = 1'b1;
                TrapToS   = InterruptToS;
                TrapPC    = InterruptPC;
                TrapCause = {1'b1, 26'b0, InterruptCause};
                TrapTval  = 32'b0;
            end
        end


        // Trap handler address selection
        if(TrapEnter) begin
            RedirectValid = 1'b1;

            // Select machine or supervisor trap vector
            trap_vector = TrapToS ? stvec : mtvec;

            // Direct mode and exception base address
            RedirectPC = {trap_vector[31:2], 2'b00};

            // Vectored interrupt
            if((trap_vector[1:0] == VECTORED) && TrapCause[31]) begin
                RedirectPC = RedirectPC + {25'b0, TrapCause[4:0], 2'b00};
            end
        end
    end


    // Flush the affected pipeline stages on a trap or return
    assign TrapFlush = RedirectValid;



endmodule
