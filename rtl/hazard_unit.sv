module hazard_unit (
    input logic [6:0] opcode_d, //the opcode from 32bit instruction
    input logic [4:0] rs1_d, rs2_d,
    input logic [4:0] rs1_e, rs2_e, rd_e,
    input logic [4:0] rd_m, rd_w,
    input logic RegWrite_M, RegWrite_W,
    input logic [1:0] ResultSrc_E,
    input logic Redirect_E,     //from the branch predictor: the prediction in Execute was wrong
    input logic CacheStall,
    input logic AmoStall,
    input logic FenceI_E, ICacheFlushDone,  //zifencei
    input logic ICacheMiss,
    input logic FpDecodeStall,  //from fp_hazard: f register load-use, or waiting for a result the FPU is still computing
    output logic [1:0] ForwardA_E, ForwardB_E,
    output logic Stall_F, Stall_D, Stall_E, Stall_M, Stall_W,
    output logic Flush_D, Flush_E
);
    logic memory_writes, writeback_writes;
    logic uses_rs1, uses_rs2;
    logic load_use, redirect;
    logic fencei_wait;  //zifencei

    //Extension A (atomic)
    logic mem_stall;
    assign mem_stall = CacheStall || AmoStall;

    assign memory_writes = RegWrite_M && (rd_m != 5'd0);
    assign writeback_writes = RegWrite_W && (rd_w != 5'd0);

    always_comb begin
        ForwardA_E = 2'b00;
        if (memory_writes && (rd_m == rs1_e))
            ForwardA_E = 2'b10;
        else if (writeback_writes && (rd_w == rs1_e))
            ForwardA_E = 2'b01;

        ForwardB_E = 2'b00;
        if (memory_writes && (rd_m == rs2_e))
            ForwardB_E = 2'b10;
        else if (writeback_writes && (rd_w == rs2_e))
            ForwardB_E = 2'b01;
    end

    always_comb begin
        uses_rs1 = 1'b0;
        uses_rs2 = 1'b0;
        case (opcode_d)
            7'b0110011, 7'b0100011, 7'b1100011, 7'b0101111: begin
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
            end
            7'b0010011, 7'b0000011, 7'b1100111, 7'b1110011:   //SYSTEM: csr instructions read rs1
                uses_rs1 = 1'b1;
            default: ;
        endcase
    end

    assign load_use = ((ResultSrc_E == 2'b01) && (rd_e != 5'd0) && ((uses_rs1 && (rs1_d == rd_e)) || (uses_rs2 && (rs2_d == rd_e))))
                  || FpDecodeStall;
    assign redirect = Redirect_E;      //a correctly predicted branch/jump no longer needs a flush

    //fence.i waits in execute until the i-cache says it is invalidated
    //redirects to PC+4 like a jump, which flushes D and E
    assign fencei_wait = FenceI_E && !ICacheFlushDone;

    assign Stall_D = mem_stall || fencei_wait || (load_use && !redirect); //F/D pipeline register keeps the original value
    assign Stall_F = Stall_D || (ICacheMiss && !redirect); //PC stops update, also on an i-cache miss
    assign Stall_E = mem_stall || fencei_wait; //hold the execute stage
    assign Stall_M = mem_stall; //hold the memory stage
    assign Stall_W = mem_stall; //hold the writeback stage

    assign Flush_D = (!mem_stall && !fencei_wait && redirect) || (ICacheMiss && !Stall_D); //clean the F/D register, bubble on an i-cache miss
    assign Flush_E = !mem_stall && !fencei_wait && (redirect || load_use); //insert a bubble into Execute
endmodule
