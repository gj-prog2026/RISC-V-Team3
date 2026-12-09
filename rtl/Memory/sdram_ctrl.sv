//SDRAM controller for the DE10-Lite (IS42S16320, 64 MB, 16-bit data bus)
//CPU side: same handshake as tw4_main_memory (MemReq held until MemReady,
//MemReady is a one-cycle pulse), one 32-bit word per request
//SDRAM side: every word is ACTIVE -> READ/WRITE with auto precharge,
//burst length 2 (two 16-bit beats = one 32-bit word), low half first
//
//address map (byte address, 26 bits = 64 MB)
//  bank = Addr[25:24]   row = Addr[23:11]   col = {Addr[10:2], 0}
//
//DQ is split into DqOut / DqOe / DqIn so Verilator can simulate it,
//the FPGA top does:  assign DRAM_DQ = DqOe ? DqOut : 16'bz;  DqIn = DRAM_DQ;
//
//clocking: the SDRAM chip's clock (DRAM_CLK) is the controller clock inverted (180 degrees).
//Everything the controller drives on a rising edge is taken by the chip half a cycle later,
//and read data the chip drives after its edge is sampled by the controller half a cycle
//after that, so every pin has about half a period of setup and hold whatever the board delays
//are. A command set on rising edge k reaches the chip at k + 1/2, so beat 0 of a READ is
//sampled on rising edge k + CL and beat 1 on k + CL + 1 (the sim model runs on negedge clk)
//
//timing parameters are in clock cycles (defaults are for 50 MHz, 20 ns)
module sdram_ctrl #(
    parameter INIT_CYCLES = 10000,  //200 us power-up wait (10000 x 20 ns)
    parameter REF_CYCLES  = 370,    //refresh every 7.4 us (limit 7.8 us, margin for an access)
    parameter CL          = 2,      //CAS latency (2 or 3)
    parameter T_RP        = 1,      //PRECHARGE to ACTIVE        15 ns
    parameter T_RCD       = 1,      //ACTIVE to READ/WRITE        15 ns
    parameter T_RC        = 4,      //ACTIVE to ACTIVE / REFRESH  60-63 ns
    parameter T_WR        = 2,      //last write data to precharge (2 clocks)
    parameter T_MRD       = 2,      //LOAD MODE to next command   (2 clocks)
    //---- board debug knobs (change one per build, the sims pass with the defaults) ----
    parameter RD_ADJ      = 0,      //read beat 0 sampled CL + RD_ADJ edges after READ (-1, 0 or +1)
    parameter DQM_MODE    = 0,      //0 = DQM low except write byte masks (old)
                                    //1 = DQM high except the two beats of each access
                                    //2 = like 0, but DQM high for 6 cycles after a write burst
    parameter EARLY_DQ    = 1,       //1 = drive write beat 0 on DQ already during ACTIVE
    parameter LINE_WORDS  = 4
)(
    input  logic        clk,
    input  logic        rst,
    //CPU side (from mem_arbiter)
    input  logic        MemReq,
    input  logic        MemWr,
    input  logic [31:0] MemAddr,
    input  logic [31:0] MemWData,
    input  logic [3:0]  MemByteEn,
    input  logic        MemBurst,   // if 1: indicate read request is a LINE_WORDS-line, with LINE_WORDS x 4bytes
    output logic        MemRValid,  // pulses once per word: inidcate a word is in MemRData
    output logic        MemReady,
    output logic [31:0] MemRData,
    output logic        InitDone,   //high once the init sequence has finished
    //SDRAM pins
    output logic        Cke,
    output logic        CsN, RasN, CasN, WeN,
    output logic [1:0]  Ba,
    output logic [12:0] A,
    output logic [1:0]  Dqm,        //{UDQM, LDQM}, 1 = mask that byte
    output logic [15:0] DqOut,
    output logic        DqOe,
    input  logic [15:0] DqIn
);
    //commands = {CS_N, RAS_N, CAS_N, WE_N}
    localparam logic [3:0] C_NOP = 4'b0111;
    localparam logic [3:0] C_ACT = 4'b0011;
    localparam logic [3:0] C_RD  = 4'b0101;
    localparam logic [3:0] C_WR  = 4'b0100;
    localparam logic [3:0] C_PRE = 4'b0010;
    localparam logic [3:0] C_REF = 4'b0001;
    localparam logic [3:0] C_MRS = 4'b0000;

    //mode register: write burst = programmed, CAS latency, sequential, burst length 2
    localparam logic [12:0] MODE = {3'b000, 1'b0, 2'b00, 3'(CL), 1'b0, 3'b001};

    //how long to wait after the last step of an access before the next ACTIVE
    //read:  auto precharge starts 2 clocks (burst length) after READ, then T_RP
    //       (the last beat is sampled CL + 1 edges after READ)
    //write: auto precharge starts T_WR after the 2nd beat, then T_RP
    //both:  ACTIVE to ACTIVE must be at least T_RC
    localparam int CLX     = CL + RD_ADJ;   //edges from READ to sampling beat 0
    localparam int RD_GAP0 = (T_RP - CLX + 1 > T_RC - T_RCD - CLX - 1) ? T_RP - CLX + 1 : T_RC - T_RCD - CLX - 1;
    localparam int RD_GAP  = (RD_GAP0 > 1) ? RD_GAP0 : 1;
    localparam int WR_GAP0 = (T_WR + T_RP > T_RC - T_RCD - 1) ? T_WR + T_RP : T_RC - T_RCD - 1;
    localparam int WR_GAP  = (WR_GAP0 > 1) ? WR_GAP0 : 1;
    localparam int WBITS = $clog2(LINE_WORDS);                  // bits to number the words: 4 -> 2, 8 -> 3
    localparam logic [WBITS-1:0] LAST_W = WBITS'(LINE_WORDS - 1);   // index of the last word: 4 -> 3
    
    typedef enum logic [3:0] {
        S_INIT_WAIT, S_INIT_PRE, S_INIT_REF, S_INIT_MRS,
        S_IDLE, S_RW, S_WR1, S_RDB, S_RDDONE, S_WAIT
    } state_t;

    state_t      state, ret;        //ret = where S_WAIT goes when it is done
    logic [15:0] cnt;               //S_WAIT / S_INIT_WAIT counter
    logic [3:0]  ref_n;             //init refreshes done
    logic [15:0] ref_timer;         //counts down to the next refresh
    logic        ref_due;
    logic [3:0]  cmd;
    logic [2:0]  wr_mask;           //DQM_MODE 2: cycles of DQM high left after a write

    //one capture register for DQ: its only input is DqIn and it has no enable, so Quartus
    //packs all 16 bits into the DQ pins' I/O input registers. Both beats are then taken
    //from it one edge later, so the low and high halves see exactly the same pin timing
    //(before, MemRData[31:16] was packed into the I/O cells and MemRData[15:0] sat in
    //the fabric on an unconstrained path, and only the low half read wrong on the board)
    logic [15:0] dq_in_q;
    always_ff @(posedge clk) dq_in_q <= DqIn;

    //latched request
    logic        wr_q;
    logic [31:0] addr_q, wdata_q;
    logic [3:0]  be_q;

    // burst-realted signals
    logic           burst_q;
    // 4 bits with each bit being a flag: 
    // [0]: READ issued just now; [1]: READ issued a cycle ago
    // [2]: a READ was issued 2 cycles ago; [3]: READ issued 3 cycles ago
    logic [CLX+1:0]    rd_pipe;    
    logic [CLX+1:0]    last_pipe;
    logic [WBITS-1:0]  rd_cnt;
    logic              toggle; // if 0: means NOP; if 1: means READ word rd_cnt is in S_RDB

    assign {CsN, RasN, CasN, WeN} = cmd;

    //"wait n cycles, then go to s": the state after this edge is s if n <= 1,
    //otherwise S_WAIT for n-1 cycles. A command set on this edge is seen by the
    //SDRAM on the next edge, and the next command n edges after that
    function automatic logic [15:0] wait_n(input int n);
        return 16'(n - 1);
    endfunction

    //refresh timer, runs from reset (init does its own 8 refreshes)
    always_ff @(posedge clk) begin
        if (rst) begin
            ref_timer <= 16'(REF_CYCLES);
            ref_due   <= 1'b0;
        end else begin
            if (state == S_IDLE && ref_due)      //refresh issued this edge
                ref_due <= 1'b0;
            else if (ref_timer == 0)
                ref_due <= 1'b1;
            ref_timer <= (ref_timer == 0) ? 16'(REF_CYCLES) : ref_timer - 1;
        end
    end

    always_ff @(posedge clk) begin
        //defaults: NOP, not driving DQ, no ready pulse, DQM high
        //DQM is high except for the two beats of each access, so if the chip's burst is
        //ever longer than 2 the extra write beats are masked and the extra read beats are
        //not driven (the board showed a write wrapping round an 8-column block)
        cmd      <= C_NOP;
        DqOe     <= 1'b0;
        Dqm      <= (DQM_MODE == 1 || (DQM_MODE == 2 && wr_mask != 0)) ? 2'b11 : 2'b00;
        MemReady <= 1'b0;
        MemRValid <= 1'b0;
        rd_pipe   <= {rd_pipe[CLX:0], 1'b0};    // shift the marker up by 1 bit for every cycle
        last_pipe <= {last_pipe[CLX:0], 1'b0};
        if (wr_mask != 0) wr_mask <= wr_mask - 1;

        if (rst) begin
            Cke      <= 1'b0;                //clock enable low until reset is released
            state    <= S_INIT_WAIT;
            cnt      <= 16'(INIT_CYCLES);
            ref_n    <= 4'd0;
            InitDone <= 1'b0;
            wr_mask  <= 3'd0;
            A        <= 13'd0;
            Ba       <= 2'd0;
            Dqm      <= 2'b11;
            rd_pipe  <= '0;
            last_pipe <= '0;
        end else begin
            Cke <= 1'b1;
            if(rd_pipe[CLX]) MemRData[15:0] <= dq_in_q;
            if(rd_pipe[CLX+1]) begin
                MemRData[31:16] <= dq_in_q;
                MemRValid       <= 1'b1;
                if(last_pipe[CLX+1]) MemReady <= 1'b1;
            end
            case (state)
                //power-up: NOPs for 200 us
                S_INIT_WAIT: begin
                    Dqm <= 2'b11;
                    if (cnt == 0) state <= S_INIT_PRE;
                    else          cnt   <= cnt - 1;
                end

                //PRECHARGE ALL (A10 = 1)
                S_INIT_PRE: begin
                    cmd <= C_PRE;
                    A   <= 13'b0_0100_0000_0000;
                    if (T_RP > 1) begin state <= S_WAIT; cnt <= wait_n(T_RP); ret <= S_INIT_REF; end
                    else state <= S_INIT_REF;
                end

                //8 x AUTO REFRESH
                S_INIT_REF: begin
                    cmd   <= C_REF;
                    ref_n <= ref_n + 1;
                    ret   <= (ref_n == 4'd7) ? S_INIT_MRS : S_INIT_REF;
                    state <= S_WAIT;
                    cnt   <= wait_n(T_RC);
                end

                //LOAD MODE REGISTER
                S_INIT_MRS: begin
                    cmd      <= C_MRS;
                    Ba       <= 2'b00;
                    A        <= MODE;
                    InitDone <= 1'b1;
                    if (T_MRD > 1) begin state <= S_WAIT; cnt <= wait_n(T_MRD); ret <= S_IDLE; end
                    else state <= S_IDLE;
                end

                //refresh first, then a new request
                //(!MemReady: a master still shows its old request in its Ready cycle)
                S_IDLE: begin
                    // refresh
                    if (ref_due) begin
                        cmd   <= C_REF;
                        state <= S_WAIT;
                        cnt   <= wait_n(T_RC);
                        ret   <= S_IDLE;
                    end 
                    // request branch
                    else if (MemReq && !MemReady) begin
                        wr_q    <= MemWr;
                        addr_q  <= MemAddr;
                        burst_q <= MemBurst;
                        wdata_q <= MemWData;
                        be_q    <= MemByteEn;
                        cmd     <= C_ACT;
                        Ba      <= MemAddr[25:24];
                        A       <= MemAddr[23:11];          //row
                        if (EARLY_DQ && MemWr) begin        //write: put beat 0 on DQ already with ACTIVE
                            DqOe  <= 1'b1;                  //(the chip ignores DQ for ACTIVE), so it has
                            DqOut <= MemWData[15:0];        //been stable a whole cycle when WRITE comes
                        end
                        if (T_RCD > 1) begin state <= S_WAIT; cnt <= wait_n(T_RCD); ret <= S_RW; end
                        else state <= S_RW;
                    end
                end

                //READ or WRITE with auto precharge (A10 = 1)
                S_RW: begin
                    // write //
                    if (wr_q) begin
                        A <= {2'b00, 1'b1, addr_q[10:2], 1'b0};  // SDRAM address pin
                        cmd   <= C_WR;
                        DqOe  <= 1'b1;
                        DqOut <= wdata_q[15:0];             //beat 0 goes with the command (same edge)
                        Dqm   <= ~be_q[1:0];
                        state <= S_WR1;
                    // read //
                    end else begin
                        A     <= {2'b00, !burst_q, addr_q[10:2], 1'b0};
                        cmd   <= C_RD;
                        Dqm   <= 2'b00;                     //read DQM latency is 2: unmask beats 0 and 1
                        //the chip sees READ half a cycle from now and drives beat 0 after its
                        //(CL-1)th edge after that. dq_in_q takes beat 0 from the pins CL edges
                        //from now, in the middle of its valid window, and S_RD0 copies it one
                        //edge later (beat 1 follows one edge behind)
                        wr_mask <= 3'd0;
                        rd_pipe[0] <= 1'b1;
                        last_pipe[0] <= !burst_q;   // if a single word read -> then that READ is the first and last one
                        if(burst_q) begin
                            rd_cnt <= WBITS'(1);
                            toggle <= 1'b0;     // 1st cycle in S_RDB must be NOP so 0
                            state  <= S_RDB;
                        end
                        else begin
                            state <= S_RDDONE;
                        end
                    end
                end

                //write beat 1, the word is in the SDRAM after this
                S_WR1: begin
                    if (DQM_MODE == 2) wr_mask <= 3'd6;
                    DqOe     <= 1'b1;
                    DqOut    <= wdata_q[31:16];
                    Dqm      <= ~be_q[3:2];
                    MemReady <= 1'b1;
                    if (WR_GAP > 1) begin state <= S_WAIT; cnt <= wait_n(WR_GAP); ret <= S_IDLE; end
                    else state <= S_IDLE;
                end
                // read burst state
                S_RDB: begin
                    if(!toggle) begin
                        toggle <= 1'b1;
                        Dqm    <= 2'b00;
                    end
                    else begin
                        A            <= {2'b00, (rd_cnt == LAST_W) , addr_q[10:WBITS+2], rd_cnt, 1'b0};
                        cmd          <= C_RD; // read command
                        Dqm          <= 2'b00;
                        toggle       <= 1'b0;
                        rd_cnt       <= rd_cnt + 1'b1; // adding 1'b1 should work with any width
                        rd_pipe[0]   <= 1'b1;
                        last_pipe[0] <= (rd_cnt == LAST_W);
                        if (rd_cnt == LAST_W) state <= S_RDDONE;
                    end
                end
                // wait until the data side has delivered the last word
                S_RDDONE: begin
                    Dqm <= 2'b00;
                    if(rd_pipe[CLX+1] && last_pipe[CLX+1])begin
                        if(RD_GAP > 1) begin
                            state <= S_WAIT;
                            cnt   <= wait_n(RD_GAP);
                            ret   <= S_IDLE;
                        end
                        else state <= S_IDLE;
                    end
                end

                S_WAIT: begin
                    if (EARLY_DQ && ret == S_RW && wr_q) DqOe <= 1'b1; //keep beat 0 on DQ until WRITE (T_RCD > 1)
                    if (cnt <= 1) state <= ret;
                    cnt <= cnt - 1;
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
