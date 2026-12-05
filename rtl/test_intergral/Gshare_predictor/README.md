# Gshare branch predictor (Honglin)

## Used by the CPU
- `gshare_unit.sv` combines the predictor and the BTB, predicts in Fetch and checks in Execute
- `gshare_logic.sv` is the gshare direction predictor (5-bit history, 32 two-bit counters)
- `branch_target_buffer.sv` is a 32-entry branch target buffer

These are instantiated in `rtl/top.sv` (`gshare_unit bp`).

## Not used any more
`ifu.sv`, `pc_counter.sv`, `hazard_unit.sv` and `instr_mem.sv` in this folder are the
original copies written for the predictor, based on an older version of the core.
Their changes were merged into the real files in `rtl/`, which are the ones the CPU builds from.
They are kept for reference only and are not in any build script.
