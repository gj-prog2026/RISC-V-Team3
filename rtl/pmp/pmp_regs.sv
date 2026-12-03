module pmp_regs #(
    parameter N = 16
)(
    input  logic               clk,
    input  logic               rst,
    input  logic               CsrWrite,
    input  logic [11:0]        CsrAddr,
    input  logic [31:0]        CsrWData,
    output logic [31:0]        CsrRData,
    output logic               CsrHit,   //CsrAddr is a pmp csr
    output logic [N-1:0][7:0]  pmpcfg,
    output logic [N-1:0][31:0] pmpaddr
);
    logic       cfg_sel, addr_sel;
    logic [3:0] idx;

    assign cfg_sel  = (CsrAddr[11:2] == 10'b0011_1010_00);   //0x3a0-0x3a3
    assign addr_sel = (CsrAddr[11:4] == 8'h3b);              //0x3b0-0x3bf
    assign CsrHit   = cfg_sel || addr_sel;
    assign idx      = CsrAddr[3:0];

    always_comb begin
        if (cfg_sel)       CsrRData = {pmpcfg[{idx[1:0], 2'd3}], pmpcfg[{idx[1:0], 2'd2}],
                                       pmpcfg[{idx[1:0], 2'd1}], pmpcfg[{idx[1:0], 2'd0}]};
        else if (addr_sel) CsrRData = pmpaddr[idx];
        else               CsrRData = 32'd0;
    end

    //is pmpaddr[i] locked
    function automatic logic addr_locked(input logic [N-1:0][7:0] cfg, input int i);
        addr_locked = cfg[i][7] || (i < N-1 && cfg[(i < N-1) ? i+1 : i][7] &&
                                   cfg[(i < N-1) ? i+1 : i][4:3] == 2'd1);
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            pmpcfg  <= '0;
            pmpaddr <= '0;
        end else if (CsrWrite && cfg_sel) begin
            for (int b = 0; b < 4; b++) begin
                if (!pmpcfg[{idx[1:0], 2'(b)}][7])
                    pmpcfg[{idx[1:0], 2'(b)}] <= {CsrWData[8*b+7], 2'b00, CsrWData[8*b+2 +: 3],
                                                  CsrWData[8*b+1] & CsrWData[8*b], CsrWData[8*b]};
            end
        end else if (CsrWrite && addr_sel) begin
            if (!addr_locked(pmpcfg, int'(idx)))
                pmpaddr[idx] <= CsrWData;
        end
    end
endmodule
