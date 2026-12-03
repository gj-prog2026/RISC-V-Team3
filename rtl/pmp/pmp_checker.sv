module pmp_checker #(
    parameter N = 16
)(
    input  logic [N-1:0][7:0]  pmpcfg,
    input  logic [N-1:0][31:0] pmpaddr,
    input  logic [1:0]         Priv,     //privilege, 3 M, 1 S, 0 U
    input  logic [33:0]        Addr,     //physical byte address, sv32 pa 34 bits
    input  logic [1:0]         Size,     //0 byte, 1 half, 2 word
    input  logic               NeedR,    //load, lr, amo, pte read
    input  logic               NeedW,    //store, sc, amo
    input  logic               NeedX,    //fetch
    output logic               Fault     //access fault, cause 1 / 5 / 7
);
    localparam A_TOR = 2'd1, A_NA4 = 2'd2, A_NAPOT = 2'd3;

    logic [31:0] lo, hi;                 
    logic [N-1:0] m_lo, m_hi;            

    assign lo = Addr[33:2];
    assign hi = Addr[33:2] + {31'b0, (Size == 2'd2 && Addr[1:0] != 2'd0) ||
                                 (Size == 2'd1 && Addr[1:0] == 2'd3)};

    //match a word address against entry i
    function automatic logic match(input logic [1:0] a, input logic [31:0] base,
                                   input logic [31:0] prev, input logic [31:0] w);
        logic [31:0] mask;
        mask = base ^ (base + 32'd1);
        case (a)
            A_TOR:   match = (w >= prev) && (w < base);
            A_NA4:   match = (w == base);
            A_NAPOT: match = ((w ^ base) & ~mask) == 32'd0;
            default: match = 1'b0;
        endcase
    endfunction

    always_comb begin
        for (int i = 0; i < N; i++) begin
            m_lo[i] = match(pmpcfg[i][4:3], pmpaddr[i], (i == 0) ? 32'd0 : pmpaddr[(i == 0) ? 0 : i-1], lo);
            m_hi[i] = match(pmpcfg[i][4:3], pmpaddr[i], (i == 0) ? 32'd0 : pmpaddr[(i == 0) ? 0 : i-1], hi);
        end
    end

    //priority: first entry that matches any byte decides
    always_comb begin
        Fault = (Priv != 2'd3);          //no match: m-mode ok, s/u denied
        for (int i = N-1; i >= 0; i--) begin
            if (m_lo[i] || m_hi[i]) begin
                if (!(m_lo[i] && m_hi[i]))                       //only part of the access
                    Fault = 1'b1;
                else if (Priv == 2'd3 && !pmpcfg[i][7])          //m-mode ignores unlocked entries
                    Fault = 1'b0;
                else
                    Fault = (NeedR && !pmpcfg[i][0]) ||
                            (NeedW && !pmpcfg[i][1]) ||
                            (NeedX && !pmpcfg[i][2]);
            end
        end
    end
endmodule
