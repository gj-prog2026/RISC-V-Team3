module data_cache #(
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

    logic [23:0] addr_tag;
    logic [5:0] set;
    assign addr_tag = Addr[31:8];
    assign set = Addr[7:2];
    
    //array
    logic valid [0:63];
    logic [23:0] tag [0:63];
    logic [31:0] data [0:63];

    //hit logic
    logic fill;
    logic hit;
    assign hit = valid[set] && (tag[set] == addr_tag);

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
            for (int i = 0; i < 64; i++) valid[i] <= 1'b0;
        end
        else if (fill) begin
            valid[set] <= 1'b1;
            tag[set] <= addr_tag;
            data[set] <= MemRData;
        end
        else if (MemWrite && hit) begin
            if (ByteEn[0]) data[set][7:0] <= WriteData[7:0];
            if (ByteEn[1]) data[set][15:8] <= WriteData[15:8];
            if (ByteEn[2]) data[set][23:16] <= WriteData[23:16];
            if (ByteEn[3]) data[set][31:24] <= WriteData[31:24];
        end
    end

    //output logic
    assign ReadData = fill ? MemRData : data[set];  //if fill, then MemRData, else data[set]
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
