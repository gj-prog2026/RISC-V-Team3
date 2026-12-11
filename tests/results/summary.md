# Test results

Branch `cpu/rv32imaf-mcu`, commit `5e163b3`, run 2026-12-11 10:32

| Testbench | Result | Log |
|---|---|---|
| `tb/doit.sh` | PASS | [log](tb_doit.log) |
| `tests/boot/run_boot_tb.sh` | PASS | [log](tests_boot_run_boot_tb.log) |
| `tests/extensiona/run_amo_alu_tb.sh` | PASS | [log](tests_extensiona_run_amo_alu_tb.log) |
| `tests/extensiona/run_amo_fsm_tb.sh` | PASS | [log](tests_extensiona_run_amo_fsm_tb.log) |
| `tests/extensiona/run_amo_mux_tb.sh` | PASS | [log](tests_extensiona_run_amo_mux_tb.log) |
| `tests/extensiona/run_lrsc_tb.sh` | PASS | [log](tests_extensiona_run_lrsc_tb.log) |
| `tests/run_top_tb.sh` | PASS | [log](tests_run_top_tb.log) |
| `tests/tb/Cache_LSU/run_cache_top_tb.sh` | PASS | [log](tests_tb_Cache_LSU_run_cache_top_tb.log) |
| `tests/tb/Cache_LSU/run_dm_cache_tb.sh` | PASS | [log](tests_tb_Cache_LSU_run_dm_cache_tb.log) |
| `tests/tb/Cache_LSU/run_lsu_tb.sh` | PASS | [log](tests_tb_Cache_LSU_run_lsu_tb.log) |
| `tests/tb/Cache_LSU/run_tw4_cache_tb.sh` | PASS | [log](tests_tb_Cache_LSU_run_tw4_cache_tb.log) |
| `tests/tb/Cache_LSU/run_tw4_cache_top_tb.sh` | PASS | [log](tests_tb_Cache_LSU_run_tw4_cache_top_tb.log) |
| `tests/tb/Cache_LSU/run_tw_cache_tb.sh` | PASS | [log](tests_tb_Cache_LSU_run_tw_cache_tb.log) |
| `tests/tb/Cache_LSU/run_tw_cache_top_tb.sh` | PASS | [log](tests_tb_Cache_LSU_run_tw_cache_top_tb.log) |
| `tests/tb/fencei/run_fencei_tb.sh` | PASS | [log](tests_tb_fencei_run_fencei_tb.log) |
| `tests/tb/fpu/conv/verify_conv_top.sh` | PASS | [log](tests_tb_fpu_conv_verify_conv_top.log) |
| `tests/tb/fpu/divsqrt/verify_divsqrt_post.sh` | PASS | [log](tests_tb_fpu_divsqrt_verify_divsqrt_post.log) |
| `tests/tb/fpu/divsqrt/verify_divsqrt_special_case.sh` | PASS | [log](tests_tb_fpu_divsqrt_verify_divsqrt_special_case.log) |
| `tests/tb/fpu/divsqrt/verify_divsqrt_step.sh` | PASS | [log](tests_tb_fpu_divsqrt_verify_divsqrt_step.log) |
| `tests/tb/fpu/divsqrt/verify_divsqrt_top.sh` | PASS | [log](tests_tb_fpu_divsqrt_verify_divsqrt_top.log) |
| `tests/tb/fpu/fma/verify_add_sub.sh` | PASS | [log](tests_tb_fpu_fma_verify_add_sub.log) |
| `tests/tb/fpu/fma/verify_align_shifter.sh` | PASS | [log](tests_tb_fpu_fma_verify_align_shifter.log) |
| `tests/tb/fpu/fma/verify_exp_compare.sh` | PASS | [log](tests_tb_fpu_fma_verify_exp_compare.log) |
| `tests/tb/fpu/fma/verify_fma_top.sh` | PASS | [log](tests_tb_fpu_fma_verify_fma_top.log) |
| `tests/tb/fpu/fma/verify_lzc.sh` | PASS | [log](tests_tb_fpu_fma_verify_lzc.log) |
| `tests/tb/fpu/fma/verify_normaliser.sh` | PASS | [log](tests_tb_fpu_fma_verify_normaliser.log) |
| `tests/tb/fpu/fma/verify_rounder.sh` | PASS | [log](tests_tb_fpu_fma_verify_rounder.log) |
| `tests/tb/fpu/fma/verify_sign_logic.sh` | PASS | [log](tests_tb_fpu_fma_verify_sign_logic.log) |
| `tests/tb/fpu/fma/verify_unpack.sh` | PASS | [log](tests_tb_fpu_fma_verify_unpack.log) |
| `tests/tb/fpu/noncomp/verify_noncomp_top.sh` | PASS | [log](tests_tb_fpu_noncomp_verify_noncomp_top.log) |
| `tests/tb/fpu/verify_fpu_arbiter.sh` | PASS | [log](tests_tb_fpu_verify_fpu_arbiter.log) |
| `tests/tb/fpu/verify_fpu_top.sh` | PASS | [log](tests_tb_fpu_verify_fpu_top.log) |
| `tests/tb/gpio/run_gpio_tb.sh` | PASS | [log](tests_tb_gpio_run_gpio_tb.log) |
| `tests/tb/mdu/div/verify_div_top.sh` | PASS | [log](tests_tb_mdu_div_verify_div_top.log) |
| `tests/tb/mdu/mul/verify_mul_top.sh` | PASS | [log](tests_tb_mdu_mul_verify_mul_top.log) |
| `tests/tb/mdu/verify_mdu_top.sh` | PASS | [log](tests_tb_mdu_verify_mdu_top.log) |
| `tests/tb/memory/run_mem_arbiter_tb.sh` | PASS | [log](tests_tb_memory_run_mem_arbiter_tb.log) |
| `tests/tb/memory/run_sdram_tb.sh` | PASS | [log](tests_tb_memory_run_sdram_tb.log) |
| `tests/tb/memory/run_two_cache_tb.sh` | PASS | [log](tests_tb_memory_run_two_cache_tb.log) |
| `tests/tb/mmu/verify_mmu_tlb.sh` | PASS | [log](tests_tb_mmu_verify_mmu_tlb.log) |
| `tests/tb/mmu/verify_mmu_top.sh` | PASS | [log](tests_tb_mmu_verify_mmu_top.log) |
| `tests/tb/mmu/verify_ptw_top.sh` | PASS | [log](tests_tb_mmu_verify_ptw_top.log) |
| `tests/tb/pwm/run_pwm_tb.sh` | PASS | [log](tests_tb_pwm_run_pwm_tb.log) |
| `tests/tb/run_resultmux_tb.sh` | PASS | [log](tests_tb_run_resultmux_tb.log) |
| `tests/tb/sdram/run_top_sdram_tb.sh` | PASS | [log](tests_tb_sdram_run_top_sdram_tb.log) |
| `tests/tb/seg7/run_seg7_tb.sh` | PASS | [log](tests_tb_seg7_run_seg7_tb.log) |
| `tests/tb/spi/run_spi_tb.sh` | PASS | [log](tests_tb_spi_run_spi_tb.log) |
| `tests/tb/uart/run_uart_tb.sh` | PASS | [log](tests_tb_uart_run_uart_tb.log) |
| `tests/tb/uart/verify_uart_top.sh` | PASS | [log](tests_tb_uart_verify_uart_top.log) |
| `tests/tb/verify_fp_regfile.sh` | PASS | [log](tests_tb_verify_fp_regfile.log) |

**50 passed, 0 failed**
