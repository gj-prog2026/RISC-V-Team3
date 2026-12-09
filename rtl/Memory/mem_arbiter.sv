//fixed-priority arbiter: 3 masters share one memory port (the SDRAM controller)
//priority: D-cache (D) > I-cache (I) > page-table walker (P)
//same handshake as tw4_main_memory: a master holds Req/Addr/WData steady
//until it sees its Ready pulse, Ready is high for exactly one cycle
//once a master is picked the grant is locked until its Ready, so a
//higher-priority master can't change the address in the middle of an access
module mem_arbiter (
    input  logic        clk,
    input  logic        rst,
    //master 0: D-cache (reads and writes)
    input  logic        DReq,
    input  logic        DWr,
    input  logic [31:0] DAddr,
    input  logic [31:0] DWData,
    input  logic [3:0]  DByteEn,
    output logic        DReady,
    //master 1: I-cache (reads only)
    input  logic        IReq,
    input  logic [31:0] IAddr,
    input  logic        IBurst,
    output logic        IRValid,
    output logic        IReady,
    //master 2: page-table walker (reads only)
    input  logic        PReq,
    input  logic [31:0] PAddr,
    output logic        PReady,
    //read data goes to everyone, each master only looks at it on its own Ready
    output logic [31:0] RData,
    //to the memory (sdram_ctrl)
    output logic        MemReq,
    output logic        MemBurst,
    output logic        MemWr,
    output logic [31:0] MemAddr,
    output logic [31:0] MemWData,
    output logic [3:0]  MemByteEn,
    input  logic        MemReady,
    input  logic        MemRValid,
    input  logic [31:0] MemRData
);
    typedef enum logic [1:0] {M_D = 2'd0, M_I = 2'd1, M_P = 2'd2} master_t;

    logic    busy;          //an access is in flight, grant is locked
    master_t owner;         //who the locked grant belongs to
    master_t pick;          //who would win if we picked now
    master_t grant;         //who drives the memory port this cycle

    //fixed priority
    always_comb begin
        if      (DReq) pick = M_D;
        else if (IReq) pick = M_I;
        else           pick = M_P;
    end

    assign grant = busy ? owner : pick;

    always_ff @(posedge clk) begin
        if (rst)
            busy <= 1'b0;
        else if (MemReady)                      //access finished, free next cycle
            busy <= 1'b0;
        else if (!busy && (DReq || IReq || PReq)) begin
            busy  <= 1'b1;                      //lock onto the winner
            owner <= pick;
        end
    end

    //memory port mux
    always_comb begin
        MemReq    = 1'b0;
        MemWr     = 1'b0;
        MemBurst  = 1'b0;
        MemAddr   = DAddr;
        MemWData  = DWData;
        MemByteEn = 4'b1111;
        case (grant)
            M_D: begin MemReq = DReq; MemWr = DWr; MemAddr = DAddr; MemByteEn = DByteEn; end
            M_I: begin MemReq = IReq; MemBurst = IBurst; MemAddr = IAddr;               end
            M_P: begin MemReq = PReq;              MemAddr = PAddr;                     end
            default: ;
        endcase
    end

    //Ready only goes back to the owner
    assign DReady = MemReady && (grant == M_D);
    assign IReady = MemReady && (grant == M_I);
    assign IRValid = MemRValid && (grant == M_I);
    assign PReady = MemReady && (grant == M_P);
    assign RData  = MemRData;
endmodule
