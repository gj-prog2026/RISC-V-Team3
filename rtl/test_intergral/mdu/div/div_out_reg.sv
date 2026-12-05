module div_out_reg
import mdu_pkg::*;
(   
    input logic clk_i,

    input  logic                    out_load,        // POST | special_take (from div_fsm)
    input  logic                    special_take,    // in_valid_i & in_ready_o & is_special: pick the bypass
    
    //---- normal path (POST) ----//
    input logic [TAG_WIDTH-1:0]     tag_L,
    input logic [DATA_WIDTH-1:0]    result,

    //---- special path (bypass ITER, R1 not loaded) ----//
    input logic [DATA_WIDTH-1:0]    special_result,
    input logic [TAG_WIDTH-1:0]     tag_i,      // in the case of special logic where loop reg doesn't load

    //---- register outputs (_O), held at state DONE until out_ready_i ----//
    output logic [TAG_WIDTH-1:0]    tag_O,
    output logic [DATA_WIDTH-1:0]   result_O
);

always_ff @ (posedge clk_i) begin
    if(out_load) begin
        result_O <= special_take ? special_result : result;
        tag_O <= special_take ? tag_i : tag_L;
    end
    // otherwise continue holding the result at DONE until allowed to load: OUT_LOAD
end

endmodule
