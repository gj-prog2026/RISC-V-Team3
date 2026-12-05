// Physical address matching follows the team's pmp_checker.
module pmp_access_check #(
    parameter int PA_BITS = 32
)(
    // Architectural PMP state from csr_file
    input logic [7:0] pmpcfg [0:15],
    input logic [31:0] pmpaddr [0:15],
    input logic [31:0] mseccfg,

    // One physical access. Access bits are execute, write and read.
    input logic [1:0] Mode,
    input logic [33:0] Address,
    input logic [1:0] Size,
    input logic [2:0] Access,
    output logic Fault
);
    localparam logic [1:0] MODE_M = 2'b11;
    localparam logic [1:0] TOR = 2'b01, NA4 = 2'b10, NAPOT = 2'b11;

    // PMP address registers hold physical word addresses
    function automatic logic matches_word(
        input logic [1:0] kind,
        input logic [31:0] base, previous, word_addr
    );
        logic [31:0] mask;
        mask = base ^ (base + 32'd1);
        case(kind)
            TOR:   matches_word = (word_addr >= previous) && (word_addr < base);
            NA4:   matches_word = (word_addr == base);
            NAPOT: matches_word = ((word_addr ^ base) & ~mask) == 0;
            default: matches_word = 1'b0;
        endcase
    endfunction

    // MML shared regions use the L, R, W, X encodings below
    function automatic logic [2:0] permissions(
        input logic [7:0] cfg,
        input logic machine, mml
    );
        if(!mml)
            permissions = (machine && !cfg[7]) ? 3'b111 : cfg[2:0];
        else begin
            case({cfg[7], cfg[0], cfg[1], cfg[2]})
                4'b0010: permissions = machine ? 3'b011 : 3'b001;
                4'b0011: permissions = 3'b011;
                4'b1010: permissions = 3'b100;
                4'b1011: permissions = machine ? 3'b101 : 3'b100;
                4'b1111: permissions = 3'b001;
                default: permissions = (machine == cfg[7]) ? cfg[2:0] : 3'b000;
            endcase
        end
    endfunction

    logic [34:0] last_byte;
    logic [31:0] previous, first_word, last_word;
    logic first_hit, last_hit;
    logic [2:0] allowed;

    // Keep the carry to detect an access beyond the physical address width
    always_comb begin
        case(Size)
            2'd0: last_byte = {1'b0, Address};
            2'd1: last_byte = {1'b0, Address} + 35'd1;
            default: last_byte = {1'b0, Address} + 35'd3;
        endcase
    end
    assign first_word = Address[33:2];
    assign last_word  = last_byte[33:2];

    always_comb begin
        // Unmatched M-mode data is allowed when MMWP is clear.
        // Unmatched M-mode fetch also requires MML to be clear.
        allowed = 3'b000;
        if(Mode == MODE_M && !mseccfg[1])
            allowed = {!mseccfg[0], 2'b11};

        // The lowest entry matching any byte decides the entire access
        for(int i = 15; i >= 0; i = i - 1) begin
            previous = 32'b0;
            if(i > 0)
                previous = pmpaddr[i-1];
            first_hit = matches_word(pmpcfg[i][4:3], pmpaddr[i], previous, first_word);
            last_hit  = matches_word(pmpcfg[i][4:3], pmpaddr[i], previous, last_word);

            if(first_hit || last_hit) begin
                if(first_hit && last_hit)
                    allowed = permissions(pmpcfg[i], Mode == MODE_M, mseccfg[0]);
                else
                    allowed = 3'b000;
            end
        end

        Fault = (Access != 0) && ((Size == 2'b11) || (|last_byte[34:PA_BITS]) ||
                                  ((allowed & Access) != Access));
    end
endmodule
