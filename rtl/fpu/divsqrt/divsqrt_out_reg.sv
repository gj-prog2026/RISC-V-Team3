// out_reg: holds result / status / tag through DONE until out_ready_i
module divsqrt_out_reg
import fpu_pkg::*;
(
    input  logic                  clk,
    input  logic                  rst,
    input  logic                  en,

    input  logic [DATA_WIDTH-1:0] result_R,
    input  logic [4:0]            status_R,     // {NV, DZ, OF, UF, NX}
    input  logic [5:0]            tag_R,

    output logic [DATA_WIDTH-1:0] result_O,
    output logic [4:0]            status_O,
    output logic [5:0]            tag_O
);

always_ff @(posedge clk) begin
    if (rst) begin
        result_O <= '0;
        status_O <= '0;
        tag_O    <= '0;
    end
    else if (en) begin
        result_O <= result_R;
        status_O <= status_R;
        tag_O    <= tag_R;
    end
end

endmodule
