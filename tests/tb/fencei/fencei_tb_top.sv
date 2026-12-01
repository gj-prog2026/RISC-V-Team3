//wraps control_unit, hazard_unit and icache_stub to test the fence.i handshake
//FenceI_E and CacheStall are driven by the tb, fence.i redirects like a jump
module fencei_tb_top (
    input  logic        clk,
    input  logic        rst,
    input  logic [31:0] Instr_D,
    input  logic        FenceI_E,
    input  logic        CacheStall,
    output logic        FenceI_D,
    output logic        ICacheFlush, ICacheFlushDone,
    output logic        Stall_F, Stall_D, Stall_E, Stall_M, Stall_W,
    output logic        Flush_D, Flush_E,
    output logic [1:0]  PcSrc_E
);
    logic        RegWrite, MemWrite, Jump, Branch, Jalr, ALUSrcB;
    logic [1:0]  ResultSrc, ALUSrcA, ForwardA_E, ForwardB_E;
    logic [3:0]  ALUCtrl;
    logic [2:0]  ImmSrc;

    control_unit cu (
        .op        (Instr_D[6:0]),
        .funct3    (Instr_D[14:12]),
        .funct7_5  (Instr_D[30]),
        .RegWrite  (RegWrite),
        .ResultSrc (ResultSrc),
        .MemWrite  (MemWrite),
        .Jump      (Jump),
        .Branch    (Branch),
        .Jalr      (Jalr),
        .ALUCtrl   (ALUCtrl),
        .ALUSrcA   (ALUSrcA),
        .ALUSrcB   (ALUSrcB),
        .ImmSrc    (ImmSrc),
        .FenceI    (FenceI_D),
        .funct5    (Instr_D[31:27]),   //extension A outputs unused here
        .lr        (),
        .sc        (),
        .amo       ()
    );

    assign ICacheFlush = FenceI_E;
    assign PcSrc_E = FenceI_E ? 2'b01 : 2'b00;    //same as branch_logic with Jump || FenceI_E

    icache_stub #(.FLUSH_CYCLES(2)) icache (
        .clk       (clk),
        .rst       (rst),
        .PC        (32'b0),
        .MemInstr  (32'b0),
        .Instr     (),
        .Flush     (ICacheFlush),
        .FlushDone (ICacheFlushDone)
    );

    hazard_unit hu (
        .opcode_d    (Instr_D[6:0]),
        .rs1_d       (Instr_D[19:15]),
        .rs2_d       (Instr_D[24:20]),
        .rs1_e       (5'd0),
        .rs2_e       (5'd0),
        .rd_e        (5'd0),
        .rd_m        (5'd0),
        .rd_w        (5'd0),
        .RegWrite_M  (1'b0),
        .RegWrite_W  (1'b0),
        .ResultSrc_E (2'b00),
        .Redirect_E  (FenceI_E && ICacheFlushDone && !CacheStall),   //same as top: fence.i redirects when it leaves Execute
        .CacheStall  (CacheStall),
        .AmoStall    (1'b0),
        .FpDecodeStall (1'b0),
        .FenceI_E    (FenceI_E),
        .ICacheFlushDone (ICacheFlushDone),
        .ICacheMiss  (1'b0),
        .ForwardA_E  (ForwardA_E),
        .ForwardB_E  (ForwardB_E),
        .Stall_F     (Stall_F),
        .Stall_D     (Stall_D),
        .Stall_E     (Stall_E),
        .Stall_M     (Stall_M),
        .Stall_W     (Stall_W),
        .Flush_D     (Flush_D),
        .Flush_E     (Flush_E)
    );
endmodule
