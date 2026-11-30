module noncomp_top
import fpu_pkg::*;
(
    input  logic                              clk,
    input  logic                              rst,
    input  logic                              flush_i,

    // has 3 elements in the array still in order to remain
    // consistent with fma input port
    input  logic [DATA_WIDTH-1:0]             operands_i[3],
    input  rnd_mode_e                         rnd_mode_i,
    input  fpu_op                             op_i,
    input  logic [5:0]                        tag_i,
    input  logic                              in_valid_i,
    output logic                              in_ready_o,

    output logic [DATA_WIDTH-1:0]             result_o,
    output logic [4:0]                        status_o,
    output logic [5:0]                        tag_o,
    output logic                              out_valid_o,
    input  logic                              out_ready_i,

    output logic                              busy_o
);

//----------------------- decode -------------------------//

noncomp_sel_e     op_sel;
logic [2:0]       funct3;

noncomp_decode decode(
    .op(op_i),
    .rnd_mode(rnd_mode_i),
    .op_sel(op_sel),
    .funct3(funct3)
);

//----------------------- unpack -------------------------//

logic [DATA_WIDTH-1:0] a, b;
assign a = operands_i[0];
assign b = operands_i[1]; 

logic      sa, sb;
fp_class_t class_a, class_b;

fpu_unpack unpack_a(
    .val(a),
    .mant(),    // not needed so left open
    .exp(),
    .sign(sa),
    .class_bits(class_a)
);

fpu_unpack unpack_b(
    .val(b),
    .mant(),
    .exp(),
    .sign(sb),
    .class_bits(class_b)
);

//------------------------- flags ---------------------------//
logic any_nan, any_snan, both_zero;
assign any_nan   = class_a.is_nan  | class_b.is_nan;
assign any_snan  = class_a.is_snan | class_b.is_snan;
assign both_zero = class_a.is_zero & class_b.is_zero;

//---------------------- sign injection ----------------------//
logic                  sign_eff;
logic [DATA_WIDTH-1:0] sgnj_result;

noncomp_sign_logic u_sign_logic (
    .funct3   (funct3[1:0]),
    .sa       (sa),
    .sb       (sb),
    .sign_eff (sign_eff)
);

assign sgnj_result = {sign_eff, a[DATA_WIDTH-2:0]};

//----------------- magnitude compare --------------------//
logic mag_lt, mag_eq;
logic lt, eq;

noncomp_mag_cmp u_mag_cmp (
    .mag_a  (a[DATA_WIDTH-2:0]),
    .mag_b  (b[DATA_WIDTH-2:0]),
    .mag_lt (mag_lt),
    .mag_eq (mag_eq)
);


//----------------- less than / equal --------------------//
noncomp_lt_eq u_lt_eq (
    .sa        (sa),
    .sb        (sb),
    .mag_lt    (mag_lt),
    .mag_eq    (mag_eq),
    .both_zero (both_zero),
    .lt        (lt),
    .eq        (eq)
);

//---------------------- CMP ---------------------------//
logic                  cmp_nv;
logic [DATA_WIDTH-1:0] cmp_result;

noncomp_cmp u_cmp (
    .lt         (lt),
    .eq         (eq),
    .any_nan    (any_nan),
    .any_snan   (any_snan),
    .funct3     (funct3[1:0]),
    .nv         (cmp_nv),
    .cmp_result (cmp_result)
);

//----------------- MIN / MAX --------------------------//
logic                  minmax_nv;
logic [DATA_WIDTH-1:0] minmax_result;

noncomp_minmax u_minmax (
    .lt            (lt),
    .any_snan      (any_snan),
    .nan_a         (class_a.is_nan),
    .nan_b         (class_b.is_nan),
    .both_zero     (both_zero),
    .is_max        (funct3[0]),
    .a             (a),
    .b             (b),
    .nv            (minmax_nv),
    .minmax_result (minmax_result)
);

//----------------- classify -----------------------//
logic [9:0]            mask;
logic [DATA_WIDTH-1:0] class_result;

noncomp_classify u_classify (
    .a_class (class_a),
    .sa      (sa),
    .mask    (mask)
);

assign class_result = DATA_WIDTH'(mask);

//----------------- result mux ---------------------//
logic                  nv;
logic [DATA_WIDTH-1:0] result_sel;

noncomp_resultmux u_resultmux (
    .minmax_nv     (minmax_nv),
    .cmp_nv        (cmp_nv),
    .sel           (op_sel),
    .sgnj_result   (sgnj_result),
    .cmp_result    (cmp_result),
    .minmax_result (minmax_result),
    .class_result  (class_result),
    .nv            (nv),
    .result        (result_sel)
);

//---------------- output register ----------------//
noncomp_out_reg u_out_reg (
    .clk       (clk),
    .rst         (rst),
    .flush_i     (flush_i),
    .in_valid_i  (in_valid_i),
    .in_ready_o  (in_ready_o),
    .result_i    (result_sel),
    .status_i    ({nv, 4'b0}),
    .tag_i       (tag_i),
    .out_valid_o (out_valid_o),
    .out_ready_i (out_ready_i),
    .result_o    (result_o),
    .status_o    (status_o),
    .tag_o       (tag_o),
    .busy_o      (busy_o)
);

endmodule
