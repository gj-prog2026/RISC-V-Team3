module fma_top 
import fpu_pkg::*;
(
    input  logic                  clk,
    input  logic                  rst,

    // input (from FPU dispatch / CPU core)
    input  logic [DATA_WIDTH-1:0] operands_i [3], // [0] = rs1, [1] = rs2, [2] = rs3
    input  fpu_op                 op_i,           // FMADD, FNMSUB, ADD, MUL
    input  logic                  op_mod_i,       // to allow FMSUB / FNMADD / SUB variants
    input  rnd_mode_e             rnd_mode_i,     // CPU core: decide one of 5 rnd modes so fma never receive 111 (DYN)
    input  logic [5:0]            tag_i,          // 5 bits for rd (s.t. cpu knows where to write result) and 1 bit for regfile (fp or int)
    input  logic                  in_valid_i,     // checks if this is a real instr this cycle
    input  logic                  out_ready_i,    // arbiter telling FMA it can take the result
    
    // output (to FPU arbiter / CPU core)
    output logic [DATA_WIDTH-1:0] result_o,
    output logic [4:0]            status_o,       // the 5 flags: {NV, DZ, OF, UF, NX}
    output logic [5:0]            tag_o,          
    output logic                  out_valid_o,    // result_o/status_o/tag_o hold a real result this cycle
    output logic                  in_ready_o,     // tells CPU the FMA is ready to take another instr

    output logic                  busy_o          // any stage holds a valid instruction
);


logic       neg_c_U;
logic       neg_prod_U;
logic [1:0] op_sel_U;

fma_decode decode_U(
    .op(op_i),
    .op_mod(op_mod_i),

    // output
    .neg_prod(neg_prod_U),
    .neg_c(neg_c_U),
    .op_sel(op_sel_U)
);


logic [DATA_WIDTH-1:0] a_U, b_U, c_U;

fma_operand_sel operand_sel_U(
    .rs1(operands_i[0]),
    .rs2(operands_i[1]),
    .rs3(operands_i[2]),
    .op_sel(op_sel_U),

    // output
    .a(a_U),
    .b(b_U),
    .c(c_U)
);


logic [MANT_WIDTH:0]                mant_a_U, mant_b_U, mant_c_U;
logic signed [EXP_SIGN_WIDTH-1:0]   exp_a_U, exp_b_U, exp_c_U;
logic                               sign_a_U, sign_b_U, sign_c_U;
fp_class_t                          class_bits_a_U, class_bits_b_U, class_bits_c_U;

fpu_unpack unpack_a_U(
    .val(a_U),
    // output
    .mant(mant_a_U),
    .exp(exp_a_U),
    .sign(sign_a_U),
    .class_bits(class_bits_a_U)
);

fpu_unpack unpack_b_U(
    .val(b_U),
    // output
    .mant(mant_b_U),
    .exp(exp_b_U),
    .sign(sign_b_U),
    .class_bits(class_bits_b_U)
);

fpu_unpack unpack_c_U(
    .val(c_U),
    // output
    .mant(mant_c_U),
    .exp(exp_c_U),
    .sign(sign_c_U),
    .class_bits(class_bits_c_U)
);


logic sign_prod_U;
logic sign_c_eff_U;
logic eff_sub_U;

fma_sign_logic sign_logic_U(
    .sa(sign_a_U),
    .sb(sign_b_U),
    .sc(sign_c_U),
    .neg_prod(neg_prod_U),
    .neg_c(neg_c_U),

    // output
    .sign_prod(sign_prod_U),
    .sign_c_eff(sign_c_eff_U),
    .eff_sub(eff_sub_U)
);


logic [SHAMT_WIDTH-1:0]           shamt_U;
logic signed [EXP_SIGN_WIDTH-1:0] exp_base_U;

fma_exp_compare exp_compare_U(
    .ea(exp_a_U),
    .eb(exp_b_U),
    .ec(exp_c_U),
    .is_zero_c(class_bits_c_U.is_zero),
    // output
    .shamt(shamt_U),
    .exp_base(exp_base_U)
);

logic                  is_special_U;
logic                  nv_U;
logic [DATA_WIDTH-1:0] special_result_U;

fma_special_case special_case_logic_U(
    .class_bits_a(class_bits_a_U),
    .class_bits_b(class_bits_b_U),
    .class_bits_c(class_bits_c_U),
    .op_sel(op_sel_U),
    .eff_sub(eff_sub_U),
    .sign_prod(sign_prod_U),
    .sign_c_eff(sign_c_eff_U),
    .rnd_mode(rnd_mode_i),
    .c(c_U),

    .is_special(is_special_U),
    .nv(nv_U),
    .special_result(special_result_U)
);

// used in Rounding stage but declared first
logic valid_R;

// receiver ready to take the result this cycle
// or the rounding stage (stage 5) does not have
// a result to output yet
logic advance;
assign advance = out_ready_i | ~valid_R;
logic             valid_X;
logic [5:0]       tag_X;
rnd_mode_e        rnd_mode_X;
logic             eff_sub_X;
logic             sign_prod_X;

logic [FULL_MANT_WIDTH-1:0]       mant_a_X, mant_b_X, mant_c_X;
logic [SHAMT_WIDTH-1:0]           shamt_X;
logic signed [EXP_SIGN_WIDTH-1:0] exp_base_X;

logic                  nv_X;
logic                  is_special_X;
logic [DATA_WIDTH-1:0] special_result_X;

// u_ prefix stands for `unit` 
// -> to differentiate from module name
fma_pipe_UX u_pipe_UX(
    .clk(clk),
    .rst(rst),
    .en(advance),

    // inputs //
    .valid_U(in_valid_i),
    .tag_U(tag_i),           
    .rnd_mode_U(rnd_mode_i),
    .eff_sub_U(eff_sub_U),       
    .sign_prod_U(sign_prod_U),
    .mant_a_U(mant_a_U),
    .mant_b_U(mant_b_U),
    .mant_c_U(mant_c_U),
    .shamt_U(shamt_U),
    .exp_base_U(exp_base_U),
    .is_special_U(is_special_U),
    .special_result_U(special_result_U),
    .nv_U(nv_U),

    // outputs //
    .valid_X(valid_X),
    .tag_X(tag_X),
    .rnd_mode_X(rnd_mode_X),
    .eff_sub_X(eff_sub_X),
    .sign_prod_X(sign_prod_X),
    .mant_a_X(mant_a_X),
    .mant_b_X(mant_b_X),
    .mant_c_X(mant_c_X),
    .shamt_X(shamt_X),
    .exp_base_X(exp_base_X),
    .is_special_X(is_special_X),
    .special_result_X(special_result_X),
    .nv_X(nv_X)
);


// stage 2: Multiply stage //
// _X stands for multiplication

logic [WINDOW_WIDTH-1:0] c_al_X;

fma_align_shifter align_shifter_X(
    .shamt(shamt_X),
    .mant_c(mant_c_X),
    .c_al(c_al_X)
);

logic [PROD_WIDTH-1:0] prod_X;
fma_multiply multiply_X(
    .mant_a(mant_a_X),
    .mant_b(mant_b_X),
    .prod(prod_X)
);

logic                             valid_A;
logic [5:0]                       tag_A;
rnd_mode_e                        rnd_mode_A;
logic                             eff_sub_A;
logic                             sign_prod_A;
logic [PROD_WIDTH-1:0]            prod_A;
logic [WINDOW_WIDTH-1:0]          c_al_A;
logic signed [EXP_SIGN_WIDTH-1:0] exp_base_A;
logic                             is_special_A;
logic [DATA_WIDTH-1:0]            special_result_A;
logic                             nv_A;

fma_pipe_XA u_pipe_XA(
    .clk(clk),
    .rst(rst),
    .en(advance),

    // control that travels with the instruction
    .valid_X(valid_X),
    .tag_X(tag_X),
    .rnd_mode_X(rnd_mode_X),

    // signs (used in stage 3, add_sub)
    .eff_sub_X(eff_sub_X),
    .sign_prod_X(sign_prod_X),

    // data
    .prod_X(prod_X),
    .c_al_X(c_al_X),
    .exp_base_X(exp_base_X),

    // special-case path
    .is_special_X(is_special_X),
    .special_result_X(special_result_X),
    .nv_X(nv_X),

    // outputs
    .valid_A(valid_A),
    .tag_A(tag_A),
    .rnd_mode_A(rnd_mode_A),

    .eff_sub_A(eff_sub_A),
    .sign_prod_A(sign_prod_A),

    .prod_A(prod_A),
    .c_al_A(c_al_A),
    .exp_base_A(exp_base_A),

    .is_special_A(is_special_A),
    .special_result_A(special_result_A),
    .nv_A(nv_A)
);


logic [SUM_WIDTH-1:0] result_A;
logic result_sign_A;
logic result_zero_A;

fma_add_sub add_sub_A(
    .prod(prod_A),
    .c_al(c_al_A),
    .eff_sub(eff_sub_A),
    .sign_prod(sign_prod_A),

    .result(result_A),
    .result_sign(result_sign_A),
    .result_zero(result_zero_A)
);

logic                             valid_N;
logic [5:0]                       tag_N;
rnd_mode_e                        rnd_mode_N;
logic [SUM_WIDTH-1:0]             result_N;
logic                             result_sign_N;
logic                             result_zero_N;
logic signed [EXP_SIGN_WIDTH-1:0] exp_base_N;
logic                             is_special_N;
logic [DATA_WIDTH-1:0]            special_result_N;
logic                             nv_N;

fma_pipe_AN u_pipe_AN(
    .clk(clk),
    .rst(rst),
    .en(advance),

    // control that travels with the instruction
    .valid_A(valid_A),
    .tag_A(tag_A),
    .rnd_mode_A(rnd_mode_A),

    // data (from add_sub)
    .result_A(result_A),
    .result_sign_A(result_sign_A),
    .result_zero_A(result_zero_A),
    // passed through from exp_compare (used in stage 4)
    .exp_base_A(exp_base_A),

    // special-case path
    .is_special_A(is_special_A),
    .special_result_A(special_result_A),
    .nv_A(nv_A),

    // outputs
    .valid_N(valid_N),
    .tag_N(tag_N),
    .rnd_mode_N(rnd_mode_N),

    .result_N(result_N),
    .result_sign_N(result_sign_N),
    .result_zero_N(result_zero_N),
    .exp_base_N(exp_base_N),

    .is_special_N(is_special_N),
    .special_result_N(special_result_N),
    .nv_N(nv_N)
);


logic [LZC_WIDTH-1:0] lead_zero_N;

fpu_lzc lzc_N(
    .result(result_N),
    .lead_zero(lead_zero_N)
);


logic signed [EXP_SIGN_WIDTH-1:0] allowed_shift_N;
logic signed [EXP_SIGN_WIDTH-1:0] exp_result_N;

fma_shift_exp shift_exp_N(
    .exp_base(exp_base_N),
    .leading_zero(lead_zero_N),
    .allowed_shift(allowed_shift_N),
    .exp_result(exp_result_N)
);


logic [FULL_MANT_WIDTH-1:0] mant_result_N;
logic   g_N;
logic   r_N;
logic   s_N;

fma_normaliser normaliser_N(
    .allowed_shift(allowed_shift_N),
    .result(result_N),

    .mant_result(mant_result_N),
    .g(g_N),
    .r(r_N),
    .s(s_N)
);


logic [5:0]                       tag_R;
rnd_mode_e                        rnd_mode_R;

logic [FULL_MANT_WIDTH-1:0]       mant_result_R;
logic                             g_R;
logic                             r_R;
logic                             s_R;
logic signed [EXP_SIGN_WIDTH-1:0] exp_result_R;
logic                             result_sign_R;
logic                             result_zero_R;

logic                             is_special_R;
logic [DATA_WIDTH-1:0]            special_result_R;
logic                             nv_R;

fma_pipe_NR u_pipe_NR(
    .clk(clk),
    .rst(rst),
    .en(advance),

    // control that travels with the instruction
    .valid_N(valid_N),
    .tag_N(tag_N),
    .rnd_mode_N(rnd_mode_N),

    // data
    // from normaliser
    .mant_result_N(mant_result_N),
    .g_N(g_N),
    .r_N(r_N),
    .s_N(s_N),
    // from shift_exp
    .exp_result_N(exp_result_N),
    // passed through from add_sub (used by rounder)
    .result_sign_N(result_sign_N),
    .result_zero_N(result_zero_N),

    // special-case path
    .is_special_N(is_special_N),
    .special_result_N(special_result_N),
    .nv_N(nv_N),

    // outputs
    .valid_R(valid_R),
    .tag_R(tag_R),
    .rnd_mode_R(rnd_mode_R),

    .mant_result_R(mant_result_R),
    .g_R(g_R),
    .r_R(r_R),
    .s_R(s_R),
    .exp_result_R(exp_result_R),
    .result_sign_R(result_sign_R),
    .result_zero_R(result_zero_R),

    .is_special_R(is_special_R),
    .special_result_R(special_result_R),
    .nv_R(nv_R)
);


logic [DATA_WIDTH-1:0]   rnd_result_R;      // 32-bit actual result that can be stored in regfile
logic [2:0]              rnd_flags_R;

fpu_rounder rounder_R(
    .exp_result(exp_result_R),
    .rnd_mode(rnd_mode_R),
    .result_sign(result_sign_R),
    .result_zero(result_zero_R),
    .mant_result(mant_result_R),
    .g(g_R),
    .r(r_R),
    .s(s_R),

    // outputs
    .result(rnd_result_R),
    .flags(rnd_flags_R)         // specifically the OF[2], UF[1] and NX[0]
);

/*output logic                  in_ready_o,     // if FMA can accept it => advance

    // output (to FPU arbiter / CPU core)
    output logic [DATA_WIDTH-1:0] result_o,
    output logic [4:0]            status_o,       // the 5 flags: {NV, DZ, OF, UF, NX}
    output logic [5:0]            tag_o,
    output logic                  out_valid_o,    // = valid_R
    output logic                  in_ready_o,     // tells CPU the FMA is ready to take another instr

    output logic                  busy_o          // any stage holds a valid instruction*/

always_comb begin
    if(is_special_R) begin
        result_o = special_result_R;
        status_o = {nv_R, 4'b0};
    end
    else begin
        result_o = rnd_result_R;
        status_o = {2'b0, rnd_flags_R};
    end
end

assign tag_o = tag_R;
assign out_valid_o = valid_R;

// the fma is ready to take new instr
// when the pipeline is running (i.e. advance = 1'b1)
assign in_ready_o = advance;

// indicates if there is an instr in fma
// i.e. the fma is busy if the valid flag != 0 at any stage after pipeline reg
assign busy_o = valid_X | valid_A | valid_N | valid_R;


endmodule
