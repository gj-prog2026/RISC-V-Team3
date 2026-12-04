module csr_access_check(
    // Instruction control
    input logic Valid,
    input logic CSRValid,
    input logic [11:0] CSRAddr,
    input logic [1:0] CSROp,
    input logic CSRReadReq,
    input logic CSRWriteReq,
    input logic CSRRegWriteReq,

    // CSR file interface
    input logic CSRExists,

    // Privilege state
    input logic [1:0] Current_mode,
    input logic [31:0] mstatus,
    input logic [31:0] mcounteren,
    input logic [31:0] scounteren,

    // Commit control
    input logic Commit,

    // Outputs
    output logic CSRReadEn,
    output logic CSRWriteEn,
    output logic CSRRegWriteEn,
    output logic CSRIllegal,
    output logic access_ok
);

    // Privilege modes
    localparam logic [1:0] MODE_U = 2'b00;
    localparam logic [1:0] MODE_S = 2'b01;
    localparam logic [1:0] MODE_M = 2'b11;
    localparam logic [1:0] CSR_NONE  = 2'b00;

    // Internal signals
    logic [1:0] min_mode;
    logic read_only;

    logic privilege_error;
    logic readonly_error;
    logic nonexistent_error;
    logic tvm_error;
    logic fp_error;
    logic counter_error;

    logic fp_csr;
    logic counter_csr;
    logic [4:0] counter_index;

    // Access requirement check:
    // Minimum privilege requirement
    assign min_mode = CSRAddr[9:8];
    assign privilege_error = (Current_mode < min_mode) || (min_mode == 2'b10) || (Current_mode == 2'b10);

    // Read-only CSR check
    assign read_only = (CSRAddr[11:10] == 2'b11);
    assign readonly_error = read_only && CSRWriteReq;

    // CSR existence check
    assign nonexistent_error = !CSRExists;

    // Supervisor virtual memory permission
    assign tvm_error = (Current_mode == MODE_S) && mstatus[20] && (CSRAddr == 12'h180);

    // Floating-point CSR permission
    assign fp_csr = (CSRAddr == 12'h001) || (CSRAddr == 12'h002) || (CSRAddr == 12'h003);
    assign fp_error = fp_csr && (mstatus[14:13] == 2'b00);

    // Counter access permission
    assign counter_csr = ((CSRAddr >= 12'hC00) && (CSRAddr <= 12'hC1F)) || ((CSRAddr >= 12'hC80) && (CSRAddr <= 12'hC9F));
    assign counter_index = CSRAddr[4:0];
    assign counter_error = counter_csr && ( ((Current_mode != MODE_M) && !mcounteren[counter_index])|| ((Current_mode == MODE_U) && !scounteren[counter_index]));

    // Illegal CSR access
    assign CSRIllegal = Valid && CSRValid && (privilege_error || readonly_error || nonexistent_error || tvm_error || fp_error || counter_error || (CSROp == CSR_NONE));

    // Legal and valid CSR instruction
    assign access_ok = Valid && CSRValid && !CSRIllegal;


    // Architectural read and write enables
    assign CSRReadEn = access_ok && CSRReadReq && Commit;
    assign CSRWriteEn = access_ok && CSRWriteReq && Commit;
    assign CSRRegWriteEn = access_ok && CSRReadReq && CSRRegWriteReq && Commit;



endmodule
