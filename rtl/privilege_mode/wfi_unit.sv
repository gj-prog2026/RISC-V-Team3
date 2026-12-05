module wfi_unit (
    input logic clk,
    input logic rst,

    // A legal WFI instruction at the commit position
    input logic WFICommit,
    input logic [31:0] PC,

    // Interrupt CSRs
    input logic [31:0] mie,
    input logic [31:0] mip,

    // Interrupt eligibility and accepted trap
    input logic InterruptValid,
    input logic TrapEnter,

    // WFI state and architectural resume address
    output logic WFIStall,
    output logic [31:0] WFIResumePC
);

    // Supported interrupt bits (1, 3, 5, 7, 9, 11)
    localparam logic [31:0] IRQ_MASK = 32'h0000_0AAA;
    logic WFIWake;
    logic WFIWaiting;
    logic WFIWakeSeen;

    // Wake on individually enabled pending interrupts, regardless of global interrupt enables or delegation.
    assign WFIWake = |(mip & mie & IRQ_MASK);

    // WFI waiting state
    always_ff @(posedge clk) begin
        if(rst) begin
            WFIWaiting  <= 1'b0;
            WFIWakeSeen <= 1'b0;
            WFIResumePC <= 32'b0;
        end
        else if(WFIWaiting) begin
            // The trap controller accepted the interrupt
            if(TrapEnter) begin
                WFIWaiting  <= 1'b0;
                WFIWakeSeen <= 1'b0;
            end

            // Resume after WFI when no interrupt is eligible for a trap
            else if(!InterruptValid && (WFIWake || WFIWakeSeen)) begin
                WFIWaiting  <= 1'b0;
                WFIWakeSeen <= 1'b0;
            end

            // Remember the wake event while trap acceptance is delayed
            else if(WFIWake) begin
                WFIWakeSeen <= 1'b1;
            end
        end
        else if(WFICommit) begin
            // WFI is a 32-bit instruction. Save its successor only once.
            WFIResumePC <= PC + 32'd4;
            WFIWaiting  <= 1'b1;
            WFIWakeSeen <= WFIWake;
        end
    end
    assign WFIStall = WFIWaiting;



endmodule
