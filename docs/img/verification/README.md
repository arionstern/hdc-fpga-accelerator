# Verification screenshots (Xcelium / IMC / SimVision)

Candidates for the slides. Cropped report figures: `../coverage_imc.png`, `../waveform.png`.

| File | Shows |
|---|---|
| imc_hdc_top_overview.png | IMC summary for tb_hdc_top: code 98.5%, FSM 100%, assertions 18/18, covergroup bins 126/132 |
| imc_sample_cg_covergroups.png | sample_cg coverpoints: all 100% except cp_distance (12/14) and class_x_correct (48/52) |
| imc_cp_distance_bins.png | the two empty distance buckets (2,200-2,399) |
| imc_class_x_correct_bins.png | the four missed cross bins: H, S, Y, Z never wrongly predicted |
| imc_hdc_control_metrics.png | hdc_control: block, expression, FSM 100%; toggle 79% |
| imc_hdc_control_toggle_cycle_count.png | the toggle misses: unused upper bits of the 32-bit cycle counter |
| wave_sample0_done.png | sample 0 (A, correct): outputs match the dump at done, cycle_count 10,384 |
| wave_back_to_back_samples.png | samples 0-2 back to back: done, reload, go |
| wave_sample2_misclassified.png | sample 2 (B classified as E): hardware matches the C++ mistake |
| uvm_pass.png | UVM bench for hamming_unit (tb_uvm_hamming): 1,000 random inputs, PASS, 0 UVM errors |
| uvm_fail_demo.png | same bench with a deliberate +1 bug in the reference model: scoreboard flags all 1,000 (FAIL), proving it checks |
| uvm_simvision_tree_wave.png | SimVision: UVM component tree (uvm_test_top/env/agt/drv/mon/sqr/sb) + hamming_unit waveform: one random input per clock, results 3 clocks later (class_index 24 in, 24 out, distance 240) |
| uvm_architecture.png (.svg source) | UVM bench block diagram: phases, each component's job, and exactly what passes between them (items, ports, pins, vif) |
| uvm_reset_test_pass.png | ham_reset_test: 2,000 items with 10 random mid-stream resets; 20 in-flight inputs correctly dropped, 1,964/1,964 PASS |
| uvm_reset_waveform.png | ham_reset_test waveform: 3-clk rst pulse at 8,375 ns mid-stream; valid_out drops (2 in-flight inputs wiped), driver keeps sending, results resume ~5 clk later |
| tb_user_app_architecture.png (.svg source) | tb_user_app block diagram: test flow, register map decode, packed vs unpacked paths, deferred GO timeline, checks |
