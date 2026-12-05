module pmp_checker #(
    parameter N = 16
)(
    input  logic [N-1:0][7:0]  pmpcfg,
    input  logic [N-1:0][31:0] pmpaddr,
    input  logic [1:0]         priv,     //priviledge mode
    input  logic [33:0]        addr,     //34-bit physical address
    input  logic [1:0]         size,     //0 byte, 1 half, 2 word
    input  logic               need_r,   //needs read
    input  logic               need_w,   //needs write
    input  logic               need_x,   //needs execute
    output logic               fault     //1 = access not allowed
);
    localparam A_TOR = 2'd1, A_NA4 = 2'd2, A_NAPOT = 2'd3;

    logic [31:0] lo, hi;                 //first and last word
    logic [N-1:0] m_lo, m_hi;

    assign lo = addr[33:2];
    assign hi = addr[33:2] + {31'b0, (size == 2'd2 && addr[1:0] != 2'd0) ||
                                 (size == 2'd1 && addr[1:0] == 2'd3)};

    logic [31:0] base, mask;             //tor start, napot ignored bits

    //does each entry cover lo and hi?
    always_comb begin
        for (int i = 0; i < N; i++) begin
            base = (i == 0) ? 32'd0 : pmpaddr[(i == 0) ? 0 : i-1];   //previous entry
            mask = pmpaddr[i] ^ (pmpaddr[i] + 32'd1);                //different low bits

            case (pmpcfg[i][4:3])
                A_TOR: begin                                         //base <= word < pmpaddr
                    m_lo[i] = (lo >= base) && (lo < pmpaddr[i]);
                    m_hi[i] = (hi >= base) && (hi < pmpaddr[i]);
                end
                A_NA4: begin                                         //one word
                    m_lo[i] = (lo == pmpaddr[i]);
                    m_hi[i] = (hi == pmpaddr[i]);
                end
                A_NAPOT: begin                                       //high bits equal
                    m_lo[i] = (lo & ~mask) == (pmpaddr[i] & ~mask);
                    m_hi[i] = (hi & ~mask) == (pmpaddr[i] & ~mask);
                end
                default: begin                                       //off
                    m_lo[i] = 1'b0;
                    m_hi[i] = 1'b0;
                end
            endcase
        end
    end

    //lowest matching entry decides
    always_comb begin
        fault = (priv != 2'd3);          //no match
        for (int i = N-1; i >= 0; i--) begin
            if (m_lo[i] || m_hi[i]) begin
                if (!(m_lo[i] && m_hi[i]))                       //fault
                    fault = 1'b1;
                else if (priv == 2'd3 && !pmpcfg[i][7])          //m-mode skips unlocked entries
                    fault = 1'b0;
                else
                    fault = (need_r && !pmpcfg[i][0]) ||
                            (need_w && !pmpcfg[i][1]) ||
                            (need_x && !pmpcfg[i][2]);
            end
        end
    end
endmodule
