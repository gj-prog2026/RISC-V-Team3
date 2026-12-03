module pmp #(
    parameter N = 16
)(
    input  logic        clk,
    input  logic        rst,
    //csr port, from the csr file
    input  logic        CsrWrite,
    input  logic [11:0] CsrAddr,
    input  logic [31:0] CsrWData,
    output logic [31:0] CsrRData,
    output logic        CsrHit,

    //privilege, from the csr file
    input  logic [1:0]  Priv,        //current mode, 3 M, 1 S, 0 U
    input  logic        Mprv,        //mstatus.MPRV
    input  logic [1:0]  Mpp,         //mstatus.MPP

    //fetch
    input  logic [31:0] IAddr,
    output logic        IFault,

    //LSU
    input  logic [31:0] DAddr,
    input  logic [1:0]  DSize,       //0 byte, 1 half, 2 word
    input  logic        DRead,       //load, lr, amo
    input  logic        DWrite,      //store, sc, amo
    output logic        DFault,
    
    //page-table walker, pte reads count as S-mode
    input  logic [33:0] PAddr,       //ptw_top mem_addr_o
    output logic        PFault
);
    logic [N-1:0][7:0]  pmpcfg;
    logic [N-1:0][31:0] pmpaddr;
    logic [1:0]         DPriv;

    //mprv: m-mode loads/stores use mpp
    assign DPriv = (Mprv && Priv == 2'd3) ? Mpp : Priv;

    pmp_regs #(.N(N)) regs (
        .clk      (clk),
        .rst      (rst),
        .CsrWrite (CsrWrite),
        .CsrAddr  (CsrAddr),
        .CsrWData (CsrWData),
        .CsrRData (CsrRData),
        .CsrHit   (CsrHit),
        .pmpcfg   (pmpcfg),
        .pmpaddr  (pmpaddr)
    );

    pmp_checker #(.N(N)) chk_i (
        .pmpcfg  (pmpcfg),
        .pmpaddr (pmpaddr),
        .Priv    (Priv),
        .Addr    ({2'b0, IAddr}),
        .Size    (2'd2),
        .NeedR   (1'b0),
        .NeedW   (1'b0),
        .NeedX   (1'b1),
        .Fault   (IFault)
    );

    pmp_checker #(.N(N)) chk_d (
        .pmpcfg  (pmpcfg),
        .pmpaddr (pmpaddr),
        .Priv    (DPriv),
        .Addr    ({2'b0, DAddr}),
        .Size    (DSize),
        .NeedR   (DRead),
        .NeedW   (DWrite),
        .NeedX   (1'b0),
        .Fault   (DFault)
    );

    pmp_checker #(.N(N)) chk_p (
        .pmpcfg  (pmpcfg),
        .pmpaddr (pmpaddr),
        .Priv    (2'd1),
        .Addr    (PAddr),
        .Size    (2'd2),
        .NeedR   (1'b1),
        .NeedW   (1'b0),
        .NeedX   (1'b0),
        .Fault   (PFault)
    );
endmodule
