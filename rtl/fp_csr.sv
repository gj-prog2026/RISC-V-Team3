//The floating point control and status registers, read and written by the CSR
//instructions in the Execute stage:
//  0x001 fflags  {NV, DZ, OF, UF, NX}  exception flags, sticky (only cleared by software)
//  0x002 frm     rounding mode used when an FP instruction has rm = 111
//  0x003 fcsr    {frm, fflags}
//Any other CSR address reads as 0 and ignores writes (the core has no other CSRs yet).
module fp_csr (
    input  logic        clk,
    input  logic        rst,

    //CSR instruction in Execute
    input  logic        CsrOp_E,
    input  logic [2:0]  funct3_E,     //001 rw, 010 rs, 011 rc, 101/110/111 = immediate forms
    input  logic [11:0] Addr_E,       //CSR address (I-type immediate)
    input  logic [31:0] Rs1Val_E,     //x[rs1] after forwarding
    input  logic [4:0]  Zimm_E,       //rs1 field, used as the value by the immediate forms
    input  logic        Stall_E,      //only write once, in the cycle the instruction leaves Execute

    //flags from the FPU
    input  logic        FlagsValid,
    input  logic [4:0]  Flags,

    output logic [31:0] CsrRData_E,   //old value, written to x[rd]
    output logic [2:0]  frm
);
    logic [4:0]  fflags;
    logic [31:0] src, old, new_val;
    logic        do_write;

    always_comb begin
        case (Addr_E)
            12'h001: old = {27'b0, fflags};
            12'h002: old = {29'b0, frm};
            12'h003: old = {24'b0, frm, fflags};
            default: old = '0;
        endcase
    end

    assign src = funct3_E[2] ? {27'b0, Zimm_E} : Rs1Val_E;

    always_comb begin
        case (funct3_E[1:0])
            2'b01:   new_val = src;              //csrrw(i)
            2'b10:   new_val = old | src;        //csrrs(i): set bits
            2'b11:   new_val = old & ~src;       //csrrc(i): clear bits
            default: new_val = old;
        endcase
    end

    //csrrs/csrrc with rs1 = x0 (or zimm = 0) only read, they don't write
    assign do_write = CsrOp_E && !Stall_E && ((funct3_E[1:0] == 2'b01) || (Zimm_E != 5'd0));

    always_ff @(posedge clk) begin
        if (rst) begin
            fflags <= '0;
            frm    <= '0;
        end
        else if (do_write) begin
            case (Addr_E)
                12'h001: fflags <= new_val[4:0];
                12'h002: frm    <= new_val[2:0];
                12'h003: {frm, fflags} <= new_val[7:0];
                default: ;
            endcase
        end
        else if (FlagsValid)
            fflags <= fflags | Flags;              //an FP instruction finished, add its flags
    end

    assign CsrRData_E = old;
endmodule
