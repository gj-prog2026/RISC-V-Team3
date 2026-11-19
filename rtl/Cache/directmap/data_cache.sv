module data_cache #(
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

    logic [23:0] addr_tag;
    logic [5:0] set;
    assign addr_tag = addr[31:8];
    assign set = addr[7:2];
    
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
            IDLE:   if (wr_en) next_state = WRITE;
                    else if (rd_en && !hit) next_state = READ_MISS;
            READ_MISS: if (mem_ready) next_state = IDLE;
            WRITE: if (mem_ready) next_state = IDLE;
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
            data[set] <= mem_rdata;
        end
        else if (wr_en && hit) begin
            if (byte_en[0]) data[set][7:0] <= wr_data[7:0];
            if (byte_en[1]) data[set][15:8] <= wr_data[15:8];
            if (byte_en[2]) data[set][23:16] <= wr_data[23:16];
            if (byte_en[3]) data[set][31:24] <= wr_data[31:24];
        end
    end

    //output logic
    assign rd_data = fill ? mem_rdata : data[set];  //if fill, then mem_rdata, else data[set]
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
