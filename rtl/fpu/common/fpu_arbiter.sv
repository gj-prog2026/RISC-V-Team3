// this module is the round-robin arbiter 
// which selects the unit whose result will be allowed to output
// by taking turns: check just past the previous winner to see if there is
// a valid output there, if not check the next closest possible unit
// only check the prev winner again if nothing else has an output
module fpu_arbiter
import fpu_pkg::*;
#(
    parameter N = 4     // cuz in this case there are 4 units (requesters) only
)(
    input  logic         clk,
    input  logic         rst,

    // from the units
    input  logic [N-1:0] valid_i,           // out_valid_o of each unit
    // from the core
    input  logic         out_ready_i,       // core can take a result this cycle

    // to fpu_top (selects the output mux)
    output logic [N-1:0] grant_o,           // one-hot: which unit wins this cycle (all 0 if none valid)
    // to the units
    output logic [N-1:0] ready_o,           // goes to each unit's out_ready_i
    // to the core
    output logic         out_valid_o        // some unit is granted
);
localparam int PTR_WIDTH = $clog2(N);
logic [PTR_WIDTH-1:0]  ptr;

//---------- search for first valid at or after ptr ----------//
logic [PTR_WIDTH-1:0] idx;       // unit being checked
logic [PTR_WIDTH-1:0] win_idx;   // index of the winner
logic                 found;    // indicate whether a winner has been picked this cycle

always_comb begin
    grant_o = '0;
    win_idx = ptr;
    found   = 1'b0;

    for (int k = 0; k < N; k++) begin
        idx = PTR_WIDTH'(DATA_WIDTH'(ptr) + k);
        if (~found && valid_i[idx]) begin
            grant_o[idx] = 1'b1;
            win_idx = idx;
            found = 1'b1;
        end
    end
end

//=---------- handshake outputs --------------//
assign out_valid_o = |grant_o;   // checks if anything is granted

// ANDed with 1111 when core is ready so the one-hot encoding is retained
assign ready_o     = grant_o & {N{out_ready_i}};       // only the winning unit sees the core is ready to accept its output

//---------------- pointer ------------------//
always_ff @(posedge clk) begin
    if (rst) ptr <= '0;

    // ptr only allowed to move after the signal can be output
    // otherwise cannot retain value if a second unit comes in 
    // with the first winning unit still waiting to output
    else if (out_valid_o && out_ready_i)   
        ptr <= PTR_WIDTH'(win_idx + PTR_WIDTH'(1));     // wrapping is done by the cast here so no need %N
    else if (out_valid_o)
        ptr <= win_idx;                   // stalled: next search starts at the winner, so the grant can't move
end

endmodule
