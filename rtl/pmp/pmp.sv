module pmp #(
    parameter N = 16
)(
    input  logic        clk,
    input  logic        rst,
    //csr file
    input  logic        csr_write,
    input  logic [11:0] csr_addr,
    input  logic [31:0] csr_wdata,
    output logic [31:0] csr_rdata,
    output logic        csr_hit,

    input  logic [1:0]  priv,        //current mode
    input  logic        mprv,        //when 1 and CPU in m-mode, loads and stored are checked
    input  logic [1:0]  mpp,         //when trap enters m-mode, CPU saves mode, mret uses it to return to that mode

    //fetch
    input  logic [31:0] i_addr,
    output logic        i_fault,

    //LSU
    input  logic [31:0] d_addr,
    input  logic [1:0]  d_size,       //0 byte, 1 half, 2 word
    input  logic        d_read,       //load, lr, amo
    input  logic        d_write,      //store, sc, amo
    output logic        d_fault,
    
    //page-table walker, pte reads count as S-mode
    input  logic [33:0] p_addr,       //ptw_top mem_addr_o
    output logic        p_fault
);
    logic [N-1:0][7:0]  pmpcfg;
    logic [N-1:0][31:0] pmpaddr;
    logic [1:0]         d_priv;

    //m-mode loads/stores use mpp
    assign d_priv = (mprv && priv == 2'd3) ? mpp : priv;

    pmp_regs #(.N(N)) regs (
        .clk      (clk),
        .rst      (rst),
        .csr_write (csr_write),
        .csr_addr  (csr_addr),
        .csr_wdata (csr_wdata),
        .csr_rdata (csr_rdata),
        .csr_hit   (csr_hit),
        .pmpcfg   (pmpcfg),
        .pmpaddr  (pmpaddr)
    );

    pmp_checker #(.N(N)) chk_i (
        .pmpcfg  (pmpcfg),
        .pmpaddr (pmpaddr),
        .priv    (priv),
        .addr    ({2'b0, i_addr}),
        .size    (2'd2),
        .need_r  (1'b0),
        .need_w  (1'b0),
        .need_x  (1'b1),
        .fault   (i_fault)
    );

    pmp_checker #(.N(N)) chk_d (
        .pmpcfg  (pmpcfg),
        .pmpaddr (pmpaddr),
        .priv    (d_priv),
        .addr    ({2'b0, d_addr}),
        .size    (d_size),
        .need_r  (d_read),
        .need_w  (d_write),
        .need_x  (1'b0),
        .fault   (d_fault)
    );

    pmp_checker #(.N(N)) chk_p (
        .pmpcfg  (pmpcfg),
        .pmpaddr (pmpaddr),
        .priv    (2'd1),
        .addr    (p_addr),
        .size    (2'd2),
        .need_r  (1'b1),
        .need_w  (1'b0),
        .need_x  (1'b0),
        .fault   (p_fault)
    );
endmodule
