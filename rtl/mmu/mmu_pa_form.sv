// this module forms the translated physical address to be passed to mem/cache
module mmu_pa_form(
    input  logic        en_i,
    input  logic [31:0] va_i,
    input  logic [21:0] ppn_i,
    input  logic        mega_i,
    output logic [33:0] pa_o,
    output logic        pa_fault_o
);

logic [33:0] pa_translated;
assign pa_translated =  mega_i ? {ppn_i[21:10], va_i[21:0]} : {ppn_i, va_i[11:0]};

assign pa_o = ~en_i ? {2'b00, va_i} : pa_translated;

assign pa_fault_o = en_i & (pa_o[33:32] != 2'b00);
endmodule
