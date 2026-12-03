module tw4_data_cache #(
    parameter ADDR_WIDTH = 32
)(
    input  logic clk, rst,
    input  logic [ADDR_WIDTH-1:0] addr,
    input  logic rd_en, wr_en,
    input  logic [ADDR_WIDTH-1:0] wr_data,
    input  logic [3:0] byte_en,
    output logic [ADDR_WIDTH-1:0] rd_data,
    output logic stall,
    //to main_memory
    input  logic mem_ready,
    input  logic [ADDR_WIDTH-1:0] mem_rdata,
    output logic mem_req, mem_wr,
    output logic [ADDR_WIDTH-1:0] mem_wdata, mem_addr,
    output logic [3:0] mem_byte_en
);
    // address: tag [31:7] | set [6:4] | word [3:2] | byte [1:0]
    logic [24:0] addr_tag;
    logic [2:0]  set;
    logic [1:0]  word;
    assign addr_tag = addr[31:7];
    assign set      = addr[6:4];
    assign word     = addr[3:2];

    // 8 sets x 2 ways x 4 words = 64 words
    logic        valid0 [0:7], valid1 [0:7];
    logic [24:0] tag0   [0:7], tag1   [0:7];
    logic [31:0] data0  [0:7][0:3], data1 [0:7][0:3];
    logic        lru_q  [0:7];

    // hit logic
    logic hit0, hit1, hit, hit_way, victim;
    assign hit0    = valid0[set] && (tag0[set] == addr_tag);
    assign hit1    = valid1[set] && (tag1[set] == addr_tag);
    assign hit     = hit0 | hit1;
    assign hit_way = hit1;
    assign victim  = lru_q[set];

    // FSM
    typedef enum logic [1:0] {IDLE, READ_MISS, WRITE} state_t;
    state_t state, next_state;
    logic [1:0] cnt;              // which word of the block we are fetching
    logic fill_word, fill_done;
    assign fill_word = (state == READ_MISS) && mem_ready;     // one word arrived
    assign fill_done = fill_word && (cnt == 2'd3);            // last word arrived

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            cnt   <= 2'd0;
        end else begin
            state <= next_state;
            if (state == IDLE)  cnt <= 2'd0;
            else if (fill_word) cnt <= cnt + 2'd1;
        end
    end

    always_comb begin
        next_state = state;
        case (state)
            IDLE:      if (wr_en) next_state = WRITE;
                       else if (rd_en && !hit) next_state = READ_MISS;
            READ_MISS: if (fill_done) next_state = IDLE;
            WRITE:     if (mem_ready) next_state = IDLE;
            default:   next_state = IDLE;
        endcase
    end

    // arrays + LRU
    always_ff @(posedge clk) begin
        if (rst) begin
            for (int i = 0; i < 8; i++) begin
                valid0[i] <= 1'b0;
                valid1[i] <= 1'b0;
                lru_q[i]  <= 1'b0;
            end
        end
        else if (fill_word) begin
            // write each arriving word into the victim way
            if (victim == 1'b0) data0[set][cnt] <= mem_rdata;
            else                data1[set][cnt] <= mem_rdata;
            if (fill_done) begin
                if (victim == 1'b0) begin valid0[set] <= 1'b1; tag0[set] <= addr_tag; end
                else                begin valid1[set] <= 1'b1; tag1[set] <= addr_tag; end
                lru_q[set] <= ~victim;
            end
        end
        else if (wr_en && hit && state == IDLE) begin
            for (int i = 0; i < 4; i++)
                if (byte_en[i]) begin
                    if (hit_way) data1[set][word][i*8 +: 8] <= wr_data[i*8 +: 8];
                    else         data0[set][word][i*8 +: 8] <= wr_data[i*8 +: 8];
                end
            lru_q[set] <= ~hit_way;
        end
        else if (rd_en && hit && state == IDLE)
            lru_q[set] <= ~hit_way;
    end

    // output: on the last fill cycle the wanted word is either arriving now
    // (word 3) or was written into the victim way earlier
    always_comb begin
        if (fill_done)
            rd_data = (word == 2'd3) ? mem_rdata
                    : (victim ? data1[set][word] : data0[set][word]);
        else
            rd_data = hit_way ? data1[set][word] : data0[set][word];
    end

    always_comb begin
        mem_req     = (state == READ_MISS) || (state == WRITE);
        mem_wr      = (state == WRITE);
        mem_addr    = (state == READ_MISS) ? {addr[31:4], cnt, 2'b00} : addr;
        mem_wdata   = wr_data;
        mem_byte_en = byte_en;
        stall = (state == READ_MISS && !fill_done) ||
                (state == WRITE && !mem_ready) ||
                (state == IDLE && ((rd_en && !hit) || wr_en));
    end
endmodule
