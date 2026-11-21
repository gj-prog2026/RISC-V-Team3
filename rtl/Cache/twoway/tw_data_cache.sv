module tw_data_cache #(
    parameter ADDR_WIDTH = 32
)(
    input logic clk, rst,
    input logic [ADDR_WIDTH-1:0] addr,
    input logic rd_en, wr_en,
    input logic [ADDR_WIDTH-1:0] wr_data,
    input logic [3:0] byte_en,
    output logic [ADDR_WIDTH-1:0] rd_data,
    output logic stall,
    //to main_memory 
    input logic mem_ready,
    input logic [ADDR_WIDTH-1:0] mem_rdata,
    output logic mem_req, mem_wr,
    output logic [ADDR_WIDTH-1:0] mem_wdata, mem_addr,
    output logic [3:0] mem_byte_en  
);

    logic [24:0] addr_tag;
    logic [4:0] set;
    assign addr_tag = addr[31:7];
    assign set = addr[6:2];
    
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
            IDLE:   if (wr_en) next_state = WRITE;
                    else if (rd_en && !hit) next_state = READ_MISS;
            READ_MISS: if (mem_ready) next_state = IDLE;
            WRITE: if (mem_ready) next_state = IDLE;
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
                data0[set] <= mem_rdata;
            end else begin
                valid1[set] <= 1'b1;
                tag1[set] <= addr_tag;
                data1[set] <= mem_rdata;
            end
            lru_q[set] <= ~victim;
        end
        else if (wr_en && hit && state == IDLE) begin
            for (int i = 0; i < 4; i++)
                if (byte_en[i]) begin
                    if (hit_way)
                        data1[set][i*8 +: 8] <= wr_data[i*8 +: 8];
                    else
                        data0[set][i*8 +: 8] <= wr_data[i*8 +: 8];
                end
                lru_q[set] <= ~hit_way;
        end
        else if (rd_en && hit && state == IDLE)
        lru_q[set] <= ~hit_way;
    end

    //output logic
    assign rd_data = fill ? mem_rdata : (hit_way ? data1[set] : data0[set]);  //if fill, then mem_rdata, else data0 or 1[set]
    assign fill = (state == READ_MISS) && mem_ready;

    always_comb begin
        mem_req = (state == READ_MISS) || (state == WRITE);
        mem_wr = (state == WRITE);
        mem_addr = addr;
        mem_wdata = wr_data;
        mem_byte_en = byte_en;
        stall = ((state != IDLE) && !mem_ready) || (state == IDLE && ((rd_en && !hit) || wr_en));
    end
endmodule
