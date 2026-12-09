//simulation-only model of the IS42S16320 SDRAM (64 MB, 4 banks, x16)
//stores data and checks that the controller obeys the datasheet:
//power-up wait, init order, tRP, tRCD, tRC, tRAS, tWR, tMRD, refresh interval,
//READ/WRITE only to an open row, no bus fights on DQ
//every broken rule prints "SDRAM ERROR" and adds 1 to Errors
//timings are in ns, CLK_NS is the clock period, so the same model checks 50 and 100 MHz
/* verilator lint_off BLKSEQ */
/* verilator lint_off UNUSED */
/* verilator lint_off WIDTH */   //sim-only model, int/longint maths
module sdram_model #(
    parameter int CLK_NS   = 20,
    parameter int INIT_NS  = 100000,    //100 us minimum power-up wait
    parameter int T_RP_NS  = 15,
    parameter int T_RCD_NS = 15,
    parameter int T_RC_NS  = 63,        //also tRFC (REFRESH to anything)
    parameter int T_RAS_NS = 42,
    parameter int T_WR_CK  = 2,         //write recovery, in clocks
    parameter int T_MRD_CK = 2,
    parameter int REF_MAX_NS = 7813     //64 ms / 8192 rows
)(
    input  logic        clk,
    input  logic        Cke,
    input  logic        CsN, RasN, CasN, WeN,
    input  logic [1:0]  Ba,
    input  logic [12:0] A,
    input  logic [1:0]  Dqm,
    input  logic [15:0] DqOut,
    input  logic        DqOe,
    output logic [15:0] DqIn,
    output int          Errors,
    output int          Refreshes,
    output logic        ModeSet
);
    localparam logic [3:0] C_NOP = 4'b0111, C_ACT = 4'b0011, C_RD = 4'b0101,
                           C_WR  = 4'b0100, C_PRE = 4'b0010, C_REF = 4'b0001,
                           C_MRS = 4'b0000;

    logic [15:0] mem [logic [24:0]];        //{bank, row, col} -> 16 bits, only what was written

    longint cyc;                             //edge counter
    int     cl, bl;                          //from the mode register
    logic   pre_done, init_ok;               //init order flags
    int     init_refs;
    longint last_cmd_mrs, last_ref, last_any_act, ref_mark, last_rd;   //ref_mark = start of the refresh interval

    logic        open   [0:3];               //row open in bank
    logic [12:0] row    [0:3];
    longint      t_act  [0:3];               //when ACTIVE happened
    longint      t_free [0:3];               //bank precharged and tRP done at this edge

    //write beat 1 comes on the edge after WRITE
    logic        wr_beat1;
    logic [24:0] wr_addr1;

    //read data scheduled by edge number (mod 16)
    logic [15:0] rd_data [0:15];
    logic        rd_val  [0:15];
    logic        driving;

//---------- preload memory into array to simulate SDRAM fault -------------------//
    string       flash_file;
    // size of array: 64MB = 2^26 bytes; but each entry is 32-bit so total words can be stored = 2^26 / 4 = 2^24
    logic [31:0] test_array [0:(1 << 24) - 1];    // needed as cannot read file directly into mem
    logic [24:0] key;
    initial begin
        if ($value$plusargs("flash=%s", flash_file)) begin
            $readmemh(flash_file, test_array);
            // i is A[25:2] so need 2 bits lower
            for(int i = 0; i < (1 << 24); i++) begin
                key = {i[23:0], 1'b0};
                if(test_array[i] != 0) begin
                    mem[key] = test_array[i][15:0];
                    // key is always even so ORed with 0000..01 -> increases bit [0] from 0 to 1
                    mem[key|25'd1] = test_array[i][31:16];
                end
            end
            $display("sdram_model: preloaded %0d cells from %s", mem.num(), flash_file);
            $display("sdram_model: first word 0x%04h%04h", mem[25'd1], mem[25'd0]);
            $fflush();
        end
    end

    function automatic bit later_than(longint t0, int ns);
        return (cyc - t0) * CLK_NS >= ns;
    endfunction

    task automatic err(string msg);
        $display("SDRAM ERROR @edge %0d: %s", cyc, msg);
        Errors++;
    endtask

    task automatic write_half(logic [24:0] ad, logic [15:0] d, logic [1:0] m);
        logic [15:0] old;
        old = mem.exists(ad) ? mem[ad] : 16'h0000;
        if (!m[0]) old[7:0]  = d[7:0];
        if (!m[1]) old[15:8] = d[15:8];
        mem[ad] = old;
    endtask

    initial begin
        cyc = 0; Errors = 0; Refreshes = 0; ModeSet = 0;
        pre_done = 0; init_ok = 0; init_refs = 0; last_rd = -100;
        last_cmd_mrs = -100; last_ref = -100; ref_mark = 0; last_any_act = -100;
        cl = 2; bl = 2; wr_beat1 = 0; driving = 0;
        for (int b = 0; b < 4; b++) begin open[b] = 0; t_act[b] = -100; t_free[b] = 0; end
        for (int i = 0; i < 16; i++) rd_val[i] = 0;
    end

    logic [3:0] cmd, cmd_q;
    assign cmd = {CsN, RasN, CasN, WeN};

    always @(posedge clk) begin
        cyc++;
        if (!Cke) cmd_q = C_NOP;     //CKE low: SDRAM ignores the command pins
        else      cmd_q = cmd;

        //anything other than NOP before the MRS has settled
        if (cmd_q != C_NOP && cmd_q != C_MRS && init_ok && !later_than(last_cmd_mrs, T_MRD_CK * CLK_NS))
            err("command too soon after LOAD MODE (tMRD)");
        if (cmd_q != C_NOP && !later_than(last_ref, T_RC_NS))
            err("command too soon after REFRESH (tRFC)");

        //DQ fight: we drove read data this cycle and so did the controller
        if (driving && DqOe) err("DQ bus fight (controller drives while SDRAM outputs read data)");

        //write beat 1
        if (wr_beat1) begin
            if (!DqOe) err("write beat 1: controller not driving DQ");
            write_half(wr_addr1, DqOut, Dqm);
            wr_beat1 = 0;
        end

        case (cmd_q)
            C_NOP: ;
            C_PRE: begin
                if (cyc * CLK_NS < INIT_NS) err("PRECHARGE before the 100 us power-up wait");
                if (A[10]) begin
                    for (int b = 0; b < 4; b++) begin
                        if (open[b] && !later_than(t_act[b], T_RAS_NS)) err("PRECHARGE too soon after ACTIVE (tRAS)");
                        open[b] = 0; t_free[b] = cyc;
                    end
                end else begin
                    open[Ba] = 0; t_free[Ba] = cyc;
                end
                pre_done = 1;
            end
            C_REF: begin
                if (!pre_done) err("REFRESH before the init PRECHARGE");
                for (int b = 0; b < 4; b++) begin
                    if (open[b]) err("REFRESH with a row open");
                    if (!later_than(t_free[b], T_RP_NS)) err("REFRESH too soon after precharge (tRP)");
                end
                if (!later_than(last_any_act, T_RC_NS)) err("REFRESH too soon after ACTIVE (tRC)");
                if (!init_ok) init_refs++;
                last_ref = cyc; ref_mark = cyc;
                Refreshes++;
            end
            C_MRS: begin
                if (init_refs < 2) err("LOAD MODE before 2 init refreshes");
                for (int b = 0; b < 4; b++) if (open[b]) err("LOAD MODE with a row open");
                bl = 1 << A[2:0];
                cl = int'(A[6:4]);
                if (A[2:0] != 3'b001) err("expected burst length 2");
                if (A[3]) err("expected sequential burst");
                if (A[9]) err("expected programmed write burst");
                last_cmd_mrs = cyc;
                init_ok = 1; ModeSet = 1;
                ref_mark = cyc;      //refresh interval counts from here
            end
            C_ACT: begin
                if (!init_ok) err("ACTIVE before LOAD MODE");
                if (open[Ba]) err("ACTIVE to a bank with a row already open");
                if (!later_than(t_free[Ba], T_RP_NS)) err("ACTIVE too soon after precharge (tRP)");
                if (!later_than(t_act[Ba], T_RC_NS)) err("ACTIVE too soon after ACTIVE (tRC)");
                open[Ba] = 1; row[Ba] = A; t_act[Ba] = cyc; last_any_act = cyc;
            end
            C_RD, C_WR: begin
                logic [24:0] ad;
                ad = {Ba, row[Ba], A[9:1], 1'b0};
                if (!open[Ba]) err("READ/WRITE to a bank with no open row");
                if (!later_than(t_act[Ba], T_RCD_NS)) err("READ/WRITE too soon after ACTIVE (tRCD)");
                if (A[0]) err("column should be even (one 32-bit word = 2 beats)");
                // CHANGED: only WRITEs must auto-precharge; a READ in a burst keeps the row open
                if (cmd_q == C_WR && !A[10]) err("expected auto precharge on WRITE (A10 = 1)");
                // NEW: a READ must not cut the previous READ's burst short
                if (cmd_q == C_RD && cyc - last_rd < bl) err("READ less than BL cycles after the previous READ");
                if (cmd_q == C_WR) begin
                    if (!DqOe) err("write beat 0: controller not driving DQ");
                    write_half(ad, DqOut, Dqm);
                    wr_beat1 = 1; wr_addr1 = ad | 25'd1;
                    //auto precharge starts tWR after the last beat
                    t_free[Ba] = cyc + 1 + T_WR_CK;
                end else begin
                    rd_data[4'(cyc + cl - 1)] <= mem.exists(ad)          ? mem[ad]          : 16'h0000;
                    rd_val [4'(cyc + cl - 1)] <= 1;
                    rd_data[4'(cyc + cl)]     <= mem.exists(ad | 25'd1) ? mem[ad | 25'd1] : 16'h0000;
                    rd_val [4'(cyc + cl)]     <= 1;
                    last_rd = cyc;                                  // NEW
                    if (A[10]) t_free[Ba] = cyc + bl;               // CHANGED: only if this READ closes the row
                end
                // CHANGED: the row only closes when A10 = 1 (auto precharge)
                if (A[10]) begin
                    //tRAS: auto precharge never starts before ACTIVE + tRAS
                    if ((t_free[Ba] - t_act[Ba]) * CLK_NS < T_RAS_NS) t_free[Ba] = t_act[Ba] + (T_RAS_NS + CLK_NS - 1) / CLK_NS;
                    open[Ba] = 0;
                end
            end
            default: err($sformatf("unknown command %b", cmd_q));
        endcase

        //drive read data for the next cycle
        if (rd_val[4'(cyc)]) begin
            DqIn    <= rd_data[4'(cyc)];
            driving  = 1;
            rd_val[4'(cyc)] <= 0;
        end else begin
            DqIn    <= 16'hDEAD;    //garbage, so reading at the wrong time fails the test
            driving  = 0;
        end

        //refresh check while idle too
        if (init_ok && (cyc - ref_mark) * CLK_NS > REF_MAX_NS) begin
            err($sformatf("no REFRESH for over %0d ns", REF_MAX_NS));
            ref_mark = cyc;      //report once per gap
        end
    end
endmodule
