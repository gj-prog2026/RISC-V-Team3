// contract: this fpu is not supposed to handle any unsupported op
// the core should resolve that before sending it over otherwise in_valid_i = 0
module fpu_top
import fpu_pkg::*;
(
    input  logic                  clk_i,
    input  logic                  rst_i,          // active-high, synchronous
    input  logic                  flush_i,        // drop every in-flight op (all four units) (like rst but not at boot)

    //---------- inputs from the core ----------//
    input  logic [DATA_WIDTH-1:0] operands_i [3], // [0] = rs1, [1] = rs2, [2] = rs3 (rs1 holds the integer for I2F)
    input  fpu_op                 op_i,           // picks the unit in dispatch and the operation
    input  logic                  op_mod_i,       
    input  rnd_mode_e             rnd_mode_i,     // resolved rounding mode; is also funct3 (raw bits) for noncomp ops
    input  logic [5:0]            tag_i,          // rd (5) + int/FP regfile select (1), returned on tag_o
    input  logic                  in_valid_i,     // a real FP instruction this cycle
    input  logic                  out_ready_i,    // core takes the result this cycle

    //---------- outputs to the core ----------//
    output logic [DATA_WIDTH-1:0] result_o,       // to FP or int regfile, chosen by tag_o
    output logic [4:0]            status_o,       // {NV, DZ, OF, UF, NX}, ORed into fflags on handshake
    output logic [5:0]            tag_o,          // which register / scoreboard bit the result belongs to
    output logic                  out_valid_o,    // result_o / status_o / tag_o hold a real result
    output logic                  in_ready_o,     // the selected unit can take it; low -> core stalls

    output logic                  busy_o
);

//----------- per-unit wires & control signals----------//
// the order chosen:
// 0: fma;
// 1: divsqrt
// 2: noncomp
// 3: conv

logic [3:0]    sel;                  // dispatch: which unit the op goes to (one-hot)

// in_valid_i, only to the selected unit
logic [3:0]    u_in_valid;           
// in_valid_i goes only to the unit sel picked
assign u_in_valid = {4{in_valid_i}} & sel;

// each unit's in_ready_o
logic [3:0]    u_in_ready;           

logic [3:0]    u_out_valid;          // each unit's out_valid_o  -> arbiter valid_i
logic [3:0]    u_out_ready;          // arbiter ready_o  -> each unit's out_ready_i
logic [3:0]    u_busy;               // each unit's busy_o


// arrays with 4 slots - one for each unit
logic [DATA_WIDTH-1:0] u_result [4];
logic [4:0]            u_status [4];
logic [5:0]            u_tag    [4];


always_comb begin
    sel = '0;
    case(op_i)
        FNMSUB, FMADD, ADD, MUL: sel[0] = 1'b1;
        DIV, SQRT: sel[1] = 1'b1;
        SGNJ, MINMAX, CMP, CLASSIFY: sel[2] = 1'b1;
        F2I, I2F: sel[3] = 1'b1;
        default: ;  // sel remains 0
    endcase
end

// Verilater will fire a warning if the contract (stated at the top of file) is not adhered to
always_comb assert (!(in_valid_i && sel == '0)) else $error("fpu_top: unknown op_i %0d", op_i);

fma_top u_fma(
    .clk            (clk_i),
    .rst            (rst_i),
    .flush_i        (flush_i),

    .operands_i     (operands_i),
    .op_i           (op_i),
    .op_mod_i       (op_mod_i),
    .rnd_mode_i     (rnd_mode_i),
    .tag_i          (tag_i),

    .in_valid_i     (u_in_valid[0]),
    .out_ready_i    (u_out_ready[0]),

// outputs
    .result_o       (u_result[0]),
    .status_o       (u_status[0]),
    .tag_o          (u_tag[0]),
    .out_valid_o    (u_out_valid[0]),
    .in_ready_o     (u_in_ready[0]),
    .busy_o         (u_busy[0])
);

divsqrt_top u_divsqrt(
    .clk        (clk_i),
    .rst        (rst_i),
    .flush_i    (flush_i),

    .operands_i (operands_i),
    .op_i       (op_i),
    .op_mod_i   (op_mod_i),
    .rnd_mode_i (rnd_mode_i),
    .tag_i      (tag_i),

    .in_valid_i (u_in_valid[1]),
    .out_ready_i(u_out_ready[1]),

// outputs
    .result_o   (u_result[1]),
    .status_o   (u_status[1]),
    .tag_o      (u_tag[1]),
    .out_valid_o(u_out_valid[1]),
    .in_ready_o (u_in_ready[1]),
    .busy_o     (u_busy[1])
);

noncomp_top u_noncomp (
    .clk        (clk_i),
    .rst        (rst_i),
    .flush_i    (flush_i),
    
    .operands_i (operands_i),
    .op_i       (op_i),
    .rnd_mode_i (rnd_mode_i),
    .tag_i      (tag_i),

    .in_valid_i (u_in_valid[2]),
    .out_ready_i(u_out_ready[2]),

// outputs
    .result_o   (u_result[2]),
    .status_o   (u_status[2]),
    .tag_o      (u_tag[2]),
    .out_valid_o(u_out_valid[2]),
    .in_ready_o (u_in_ready[2]),
    .busy_o     (u_busy[2])
);

conv_top u_conv (
    .clk        (clk_i),
    .rst        (rst_i),
    .flush_i    (flush_i),
    
    .operand_i (operands_i[0]),    // checks rs1 only i.e. a
    .op_i       (op_i),
    .op_mod_i   (op_mod_i),
    .rnd_mode_i (rnd_mode_i),
    .tag_i      (tag_i),

    .in_valid_i (u_in_valid[3]),
    .out_ready_i(u_out_ready[3]),

// outputs
    .result_o   (u_result[3]),
    .status_o   (u_status[3]),
    .tag_o      (u_tag[3]),
    .out_valid_o(u_out_valid[3]),
    .in_ready_o (u_in_ready[3]),
    .busy_o     (u_busy[3])
);


logic [3:0]    grant;        // arbiter grant_o  -> output mux
fpu_arbiter u_arbiter(
    .clk        (clk_i),
    .rst        (rst_i),

    .valid_i    (u_out_valid),      // out_ready_o of each unit
    .out_ready_i(out_ready_i),

    .grant_o    (grant),
    .ready_o    (u_out_ready),
    .out_valid_o(out_valid_o)
);

always_comb begin
    result_o = '0;
    status_o = '0;
    tag_o = '0;
    case(grant)
        4'b0001: begin
            result_o = u_result[0];
            status_o = u_status[0];
            tag_o = u_tag[0];
        end
        4'b0010: begin
            result_o = u_result[1];
            status_o = u_status[1];
            tag_o = u_tag[1];
        end
        4'b0100: begin
            result_o = u_result[2];
            status_o = u_status[2];
            tag_o = u_tag[2];
        end
        4'b1000: begin
            result_o = u_result[3];
            status_o = u_status[3];
            tag_o = u_tag[3];
        end
        default: ;
    endcase
end

assign busy_o = u_busy[0] | u_busy[1] | u_busy[2] | u_busy [3];
assign in_ready_o = |(u_in_ready & sel);

endmodule
