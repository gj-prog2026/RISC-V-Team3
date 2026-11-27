module tw_data_cache #(
    parameter WIDTH = 32
)(
    input logic clk, rst,
    input logic [WIDTH-1:0] Addr,
    input logic MemRead, MemWrite,
    input logic [WIDTH-1:0] WriteData,
    input logic [3:0] ByteEn,
    output logic [WIDTH-1:0] ReadData,
    output logic Stall,
    //to main_memory 
    input logic MemReady,
    input logic [WIDTH-1:0] MemRData,
    output logic MemReq, MemWr,
    output logic [WIDTH-1:0] MemWData, MemAddr,
    output logic [3:0] MemByteEn  
);

    logic [24:0] addr_tag;
    logic [4:0] set;
    assign addr_tag = Addr[31:7];
    assign set = Addr[6:2];
    
    //32 x 2 ways
    logic valid0 [0:31], valid1 [0:31];
    logic [24:0] tag0 [0:31], tag1 [0:31];
    logic [31:0] data0 [0:31], data1 [0:31];
    logic lru_q [31:0];

    //hit logic
    logic hit0, hit1, hit, hit_way, victim, fill;
    assign hit0 = valid0[set] && (tag0[set] == addr_tag);
    assign hit1 = valid1[set] && (tag1[set] == addr_tag);
    assign hit = hit0 | hit1;
    assign hit_way = hit1;
    assign victim = lru_q[set];

    //FSM 
    typedef enum logic[1:0] {IDLE, READ_MISS, WRITE} state_t;
    state_t state, next_state;

    //state register
    always_ff @(posedge clk) begin
        if (rst) state <= IDLE;
        else state <= next_state;
    end

    // FSM next state
    always_comb begin
        next_state = state;
        case (state)
            IDLE:   if (MemWrite) next_state = WRITE;
                    else if (MemRead && !hit) next_state = READ_MISS;
            READ_MISS: if (MemReady) next_state = IDLE;
            WRITE: if (MemReady) next_state = IDLE;
            default: next_state = IDLE;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            for (int i = 0; i < 32; i++) begin 
                valid0[i] <= 1'b0; 
                valid1[i] <= 1'b0;
                lru_q[i] <= 1'b0;
            end 
        end
        else if (fill) begin
            if (victim == 1'b0) begin
                valid0[set] <= 1'b1;
                tag0[set] <= addr_tag;
                data0[set] <= MemRData;
            end else begin
                valid1[set] <= 1'b1;
                tag1[set] <= addr_tag;
                data1[set] <= MemRData;
            end
            lru_q[set] <= ~victim;
        end
        else if (MemWrite && hit && state == IDLE) begin
            for (int i = 0; i < 4; i++)
                if (ByteEn[i]) begin
                    if (hit_way)
                        data1[set][i*8 +: 8] <= WriteData[i*8 +: 8];
                    else
                        data0[set][i*8 +: 8] <= WriteData[i*8 +: 8];
                end
                lru_q[set] <= ~hit_way;
        end
        else if (MemRead && hit && state == IDLE)
        lru_q[set] <= ~hit_way;
    end

    //output logic
    assign ReadData = fill ? MemRData : (hit_way ? data1[set] : data0[set]);  //if fill, then MemRData, else data0 or 1[set]
    assign fill = (state == READ_MISS) && MemReady;

    always_comb begin
        MemReq = (state == READ_MISS) || (state == WRITE);
        MemWr = (state == WRITE);
        MemAddr = Addr;
        MemWData = WriteData;
        MemByteEn = ByteEn;
        Stall = ((state != IDLE) && !MemReady) || (state == IDLE && ((MemRead && !hit) || MemWrite));
    end
endmodule
