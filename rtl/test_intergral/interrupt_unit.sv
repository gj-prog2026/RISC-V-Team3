module interrupt_unit (
    // current privilege mode
    input logic [1:0] Current_mode,
    // interrupt 
    input logic [31:0] mstatus,
    input logic [31:0] mie,
    input logic [31:0] mip,
    input logic [31:0] mideleg,
    output logic InterruptValid,
    output logic [4:0] InterruptCause,
    output logic InterruptToS

);
    localparam logic [1:0] MODE_U = 2'b00;
    localparam logic [1:0] MODE_S = 2'b01;
    localparam logic [1:0] MODE_M = 2'b11;
    localparam logic [31:0] IRQ_MASK = 32'h0000_0AAA;

    // interrupt causes
    localparam logic [4:0] INT_M_EXTERNAL = 5'd11;
    localparam logic [4:0] INT_M_SOFTWARE = 5'd3;
    localparam logic [4:0] INT_M_TIMER    = 5'd7;
    localparam logic [4:0] INT_S_EXTERNAL = 5'd9;
    localparam logic [4:0] INT_S_SOFTWARE = 5'd1;
    localparam logic [4:0] INT_S_TIMER    = 5'd5;

    logic [31:0] pending_enabled;
    logic [31:0] pending_m;
    logic [31:0] pending_s;
    logic [31:0] selected_interrupts;
    logic m_global_enable;
    logic s_global_enable;
    logic [31:0] eligible_m;
    logic [31:0] eligible_s;

    assign pending_enabled = mip & mie & IRQ_MASK;
    assign pending_m = pending_enabled & ~mideleg;
    assign pending_s = pending_enabled &  mideleg;

    // global interrupt enable
    assign m_global_enable = (Current_mode == MODE_M && mstatus[3]) || (Current_mode == MODE_S) || (Current_mode == MODE_U);
    assign s_global_enable = (Current_mode == MODE_S && mstatus[1]) || (Current_mode == MODE_U);

    // eligible interrupts
    assign eligible_m = m_global_enable ? pending_m : 32'b0;
    assign eligible_s = s_global_enable ? pending_s : 32'b0;

    always_comb begin
        InterruptValid = 1'b0;
        InterruptCause = 5'b0;
        InterruptToS   = 1'b0;
        selected_interrupts = 32'b0;
        if(|eligible_m) begin
            InterruptValid = 1'b1;
            InterruptToS = 1'b0;
            selected_interrupts = eligible_m;
        end
        else if(|eligible_s) begin
            InterruptValid = 1'b1;
            InterruptToS = 1'b1;
            selected_interrupts = eligible_s;
        end

        // interrupt cause selection
        if(selected_interrupts[INT_M_EXTERNAL])
            InterruptCause = INT_M_EXTERNAL;
        else if(selected_interrupts[INT_M_SOFTWARE])
            InterruptCause = INT_M_SOFTWARE;
        else if(selected_interrupts[INT_M_TIMER])
            InterruptCause = INT_M_TIMER;

        // Supervisor interrupt
        else if(selected_interrupts[INT_S_EXTERNAL])
            InterruptCause = INT_S_EXTERNAL;
        else if(selected_interrupts[INT_S_SOFTWARE])
            InterruptCause = INT_S_SOFTWARE;
        else if(selected_interrupts[INT_S_TIMER])
            InterruptCause = INT_S_TIMER;
    end

endmodule
