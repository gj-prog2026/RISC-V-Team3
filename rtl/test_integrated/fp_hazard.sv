//Floating point hazards: forwarding for the f registers, and the reasons to stall the
//instruction in Decode that the integer hazard unit can't see.

//Decode stalls (stall F and D, bubble into Execute, same as a load-use) when:
//  1. load-use: flw (or an integer load feeding an FP-family instruction) is in Execute
//  2. RAW: the instruction reads a register the FPU is still computing
//  3. WAW: the instruction writes a register the FPU is still computing
//     (otherwise the late FPU result would overwrite the newer value, and tags must stay unique)
//  4. a CSR instruction while anything is still in the FPU, because fflags isn't final yet
//  5. an FPU instruction whose destination an OLDER instruction (in Execute, Memory or Writeback)
//     is still going to write through the normal pipeline. The FPU writes through its own port and
//     can finish first (for example while a cache miss freezes Writeback), and then the older write
//     would overwrite the newer FPU result. So the FPU instruction waits until those have written.
//"Still computing" = its scoreboard bit is set, or it's the FPU instruction in Execute right now
//(its bit is only set once the FPU accepts it).

//Unlike x0, f0 is a normal register, so there is no "!= 0" check for f registers.
module fp_hazard (
    //forwarding (Execute)
    input  logic [4:0]  Rs1_E, Rs2_E, Rs3_E,
    input  logic [4:0]  Rd_M, Rd_W,
    input  logic        FRegWrite_M, FRegWrite_W,     //pipeline f register writes (flw, fmv.w.x)
    output logic [1:0]  FForwardA_E, FForwardB_E, FForwardC_E,   //10 = from Memory, 01 = from Writeback

    //instruction in Execute
    input  logic [4:0]  Rd_E,
    input  logic [1:0]  ResultSrc_E,
    input  logic        RegWrite_E,                   //pipeline x write
    input  logic        FRegWrite_E,                  //pipeline f write
    input  logic        FpuOp_E,
    input  logic        FpuIntDest_E,

    //---------- older pipeline writes (Memory / Writeback) ----------
    input  logic        RegWrite_M, RegWrite_W,       //pipeline x writes further down
    input  logic        FpuOp_D,                      //the Decode instruction will run on the FPU
    input  logic        FpuIntDest_D,                 //... and its result goes to an x register

    //instruction in Decode
    input  logic [6:0]  Op_D,                         //opcode as control_unit sees it (flw/fsw -> lw/sw)
    input  logic [4:0]  Rs1_D, Rs2_D, Rs3_D, Rd_D,
    input  logic        FUsesRs1_D, FUsesRs2_D, FUsesRs3_D, IntUsesRs1_D,
    input  logic        WritesX_D,                    //writes x[rd] (pipeline or FPU)
    input  logic        WritesF_D,                    //writes f[rd] (pipeline or FPU)
    input  logic        CsrOp_D,

    //scoreboard
    input  logic [31:0] FpPending, IntPending,
    input  logic        FpuBusy,

    output logic        FpDecodeStall
);

    //forwarding
    function automatic logic [1:0] fwd_sel(input logic [4:0] rs);
        if (FRegWrite_M && (Rd_M == rs))      fwd_sel = 2'b10;   //newest value wins
        else if (FRegWrite_W && (Rd_W == rs)) fwd_sel = 2'b01;
        else                                  fwd_sel = 2'b00;
    endfunction

    assign FForwardA_E = fwd_sel(Rs1_E);
    assign FForwardB_E = fwd_sel(Rs2_E);
    assign FForwardC_E = fwd_sel(Rs3_E);

    //which x registers the Decode instruction reads
    logic xr1, xr2;
    always_comb begin
        xr1 = IntUsesRs1_D;              //FP-family instructions that read x[rs1]
        xr2 = 1'b0;
        case (Op_D)
            7'b0110011, 7'b0100011, 7'b1100011: begin xr1 = 1'b1; xr2 = 1'b1; end   //R-type, stores, branches
            7'b0010011, 7'b0000011, 7'b1100111: xr1 = 1'b1;                         //I-type, loads, jalr
            default: ;
        endcase
    end

    //"is this register still being computed by the FPU?"
    function automatic logic f_busy(input logic [4:0] r);
        f_busy = FpPending[r] || (FpuOp_E && !FpuIntDest_E && Rd_E == r);
    endfunction
    function automatic logic x_busy(input logic [4:0] r);
        x_busy = (r != 5'd0) && (IntPending[r] || (FpuOp_E && FpuIntDest_E && Rd_E == r));
    endfunction

    logic raw, waw, csr_wait, load_use;

    assign raw = (FUsesRs1_D && f_busy(Rs1_D)) || (FUsesRs2_D && f_busy(Rs2_D)) || (FUsesRs3_D && f_busy(Rs3_D))
              || (xr1 && x_busy(Rs1_D)) || (xr2 && x_busy(Rs2_D));

    assign waw = (WritesF_D && f_busy(Rd_D)) || (WritesX_D && x_busy(Rd_D));

    assign csr_wait = CsrOp_D && FpuBusy;

    logic older_write;
    assign older_write = FpuOp_D && (FpuIntDest_D
        ? (Rd_D != 5'd0) && ((RegWrite_E && Rd_E == Rd_D) || (RegWrite_M && Rd_M == Rd_D) || (RegWrite_W && Rd_W == Rd_D))
        : ((FRegWrite_E && Rd_E == Rd_D) || (FRegWrite_M && Rd_M == Rd_D) || (FRegWrite_W && Rd_W == Rd_D)));

    //load-use the integer hazard unit can't see
    logic fload_e, iload_e;
    assign fload_e = (ResultSrc_E == 2'b01) && FRegWrite_E;                      //flw in Execute
    assign iload_e = (ResultSrc_E == 2'b01) && RegWrite_E && (Rd_E != 5'd0);     //lw/lh/lb... in Execute

    assign load_use = (fload_e && ((FUsesRs1_D && Rs1_D == Rd_E) ||
                                   (FUsesRs2_D && Rs2_D == Rd_E) ||
                                   (FUsesRs3_D && Rs3_D == Rd_E)))
                   || (iload_e && IntUsesRs1_D && (Rs1_D == Rd_E));

    assign FpDecodeStall = load_use || raw || waw || csr_wait || older_write;

endmodule
