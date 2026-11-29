module div_post
import mdu_pkg::*;
(
    input logic                     neg_rem,
    input logic                     neg_quot,
    input logic                     is_rem,
    input logic [DATA_WIDTH-1:0]    divisor,
    input logic [QUOT_WIDTH-1:0]    quot_final,
    input logic [REM_WIDTH-1:0]     part_rem_final,

    output logic [DATA_WIDTH-1:0]   result
);

/* verilator lint_off UNUSED */
logic [REM_WIDTH-1:0]   corr_rem;
/* verilator lint_on UNUSED */
logic [DATA_WIDTH-1:0]  rem_result;
logic [DATA_WIDTH-1:0]  quot_result;

//----------- fix-up block ------------//
assign corr_rem = part_rem_final[REM_WIDTH-1] ? part_rem_final + REM_WIDTH'(divisor) : part_rem_final;

div_negate u_neg_rem(
    // will get unused signal warning for corr_rem[32]
    // as bit 32 not used being 0 with corr_rem always +ve after the fix-up
    .in(corr_rem[DATA_WIDTH-1:0]),
    .neg(neg_rem),
    .out(rem_result)
);

div_negate u_neg_quot(
    .in(quot_final),
    .neg(neg_quot),
    .out(quot_result)
);

assign result = is_rem ? rem_result : quot_result;

endmodule
