module interrupt_unit (
    // Current privilege mode
    input logic [1:0] Current_mode,

    // Interrupt CSRs
    input logic [31:0] mstatus,
    input logic [31:0] mie,
    input logic [31:0] mip,
    input logic [31:0] mideleg,

    // Interrupt outputs
    output logic InterruptValid,
    output logic [4:0] InterruptCause,
    output logic InterruptToS

);

    // Privilege modes
    localparam logic [1:0] MODE_U = 2'b00;
    localparam logic [1:0] MODE_S = 2'b01;
    localparam logic [1:0] MODE_M = 2'b11;

    // Interrupt causes
    localparam logic [4:0] INT_M_EXTERNAL = 5'd11;
    localparam logic [4:0] INT_M_SOFTWARE = 5'd3;
    localparam logic [4:0] INT_M_TIMER    = 5'd7;

    localparam logic [4:0] INT_S_EXTERNAL = 5'd9;
    localparam logic [4:0] INT_S_SOFTWARE = 5'd1;
    localparam logic [4:0] INT_S_TIMER    = 5'd5;

    // Supported interrupt mask
    localparam logic [31:0] IRQ_MASK = 32'h0000_0AAA;

    // Pending interrupt detection
    logic [31:0] pending_enabled;
    assign pending_enabled = mip & mie & IRQ_MASK;


    // Interrupt delegation
    logic [31:0] pending_m;
    logic [31:0] pending_s;
    assign pending_m = pending_enabled & ~mideleg;
    assign pending_s = pending_enabled &  mideleg;


    // Global interrupt enable
    logic m_global_enable;
    logic s_global_enable;
    assign m_global_enable = (Current_mode == MODE_M && mstatus[3]) || (Current_mode == MODE_S) || (Current_mode == MODE_U);
    assign s_global_enable = (Current_mode == MODE_S && mstatus[1]) || (Current_mode == MODE_U);


    // Eligible interrupts
    logic [31:0] eligible_m;
    logic [31:0] eligible_s;
    assign eligible_m = m_global_enable ? pending_m : 32'b0;
    assign eligible_s = s_global_enable ? pending_s : 32'b0;


    // Interrupt selection
    logic [31:0] selected_interrupts;

    always_comb begin
        InterruptValid = 1'b0;
        InterruptCause = 5'b0;
        InterruptToS   = 1'b0;
        selected_interrupts = 32'b0;

        // Machine-mode interrupts have higher priority
        if(|eligible_m) begin
            InterruptValid = 1'b1;
            InterruptToS = 1'b0;
            selected_interrupts = eligible_m;
        end

        // Supervisor-mode interrupts
        else if(|eligible_s) begin
            InterruptValid = 1'b1;
            InterruptToS = 1'b1;
            selected_interrupts = eligible_s;
        end


        // Interrupt cause selection
        // Machine external interrupt
        if(selected_interrupts[INT_M_EXTERNAL])
            InterruptCause = INT_M_EXTERNAL;

        // Machine software interrupt
        else if(selected_interrupts[INT_M_SOFTWARE])
            InterruptCause = INT_M_SOFTWARE;

        // Machine timer interrupt
        else if(selected_interrupts[INT_M_TIMER])
            InterruptCause = INT_M_TIMER;

        // Supervisor external interrupt
        else if(selected_interrupts[INT_S_EXTERNAL])
            InterruptCause = INT_S_EXTERNAL;

        // Supervisor software interrupt
        else if(selected_interrupts[INT_S_SOFTWARE])
            InterruptCause = INT_S_SOFTWARE;

        // Supervisor timer interrupt
        else if(selected_interrupts[INT_S_TIMER])
            InterruptCause = INT_S_TIMER;
    end



endmodule
