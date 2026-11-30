// tb_hdc_top.sv: full-system testbench for rtl/hdc_top.sv
//
//
// Loads the model files (im/cim/am) into the DUT once, then for each line of
// the golden dump: loads that sample's 617 levels, pulses go, waits for done,
// and checks class_out, distance_out and cycle_count against the C++ results.
//
// Structure:
//   1. clock and reset    2. DUT    3. reference data (files, arrays)
//   4. tasks: load_model / read_dump_line / load_levels / run_sample / check
//   5. assertions          6. test sequence and report    7. timeout
//
// Run from the repo root (file paths below are relative to it).
// See docs/interface.md for the load protocol and chunk mapping.

`timescale 1ns/1ps

module tb_hdc_top;
  import hdc_pkg::*;

  // 1. clock and reset
  logic clk = 0, rst = 1;
  always #5 clk = ~clk;

  // 2. DUT
  logic                         go;
  logic                         load_en;
  logic [1:0]                   load_sel;
  logic [FEATURE_W+CHUNK_W-1:0] load_addr;
  logic [W-1:0]                 load_data;
  logic                         done, busy;
  logic [CLASS_W-1:0]           class_out;
  logic [DISTANCE_W-1:0]        distance_out;
  logic [31:0]                  cycle_count;

  hdc_top dut (
      .clk          (clk),
      .rst          (rst),
      .go           (go),
      .load_en      (load_en),
      .load_sel     (load_sel),
      .load_addr    (load_addr),
      .load_data    (load_data),
      .done         (done),
      .busy         (busy),
      .class_out    (class_out),
      .distance_out (distance_out),
      .cycle_count  (cycle_count)
  );

  // 3. reference data
  // model files and the golden dump (paths relative to the repo root)
  localparam string IM_FILE   = "sw/results/d8192/im.txt";
  localparam string CIM_FILE  = "sw/results/d8192/cim.txt";
  localparam string AM_FILE   = "sw/results/d8192/am.txt";
  localparam string DUMP_FILE = "sw/results/d8192/golden_dump.txt";
  localparam int    CYCLES_PER_SAMPLE = 10384;   // from docs/interface.md

  // load_sel values (see docs/interface.md, memory map)
  localparam logic [1:0] SEL_FEATURE = 2'd0;   // feature buffer: this sample's level number (0-9) per feature
  localparam logic [1:0] SEL_ITEM    = 2'd1;   // Item Memory: feature ID vectors (im.txt)
  localparam logic [1:0] SEL_LEVEL   = 2'd2;   // Continuous Item Memory: level vectors (cim.txt)
  localparam logic [1:0] SEL_CLASS   = 2'd3;   // Associative Memory: class vectors (am.txt)

  localparam int MAX_SAMPLES = 1559;   // small while developing; 1559 for the full run


  // model arrays: one 8192-bit vector per line ($readmemh)
  logic [D-1:0] im_v  [FEATURES];
  logic [D-1:0] cim_v [LEVELS];
  logic [D-1:0] am_v  [CLASSES];

  // one line of the golden dump
  int dump_fd;                 // file handle from $fopen
  int sample, label, pred, hamming;
  int levels [FEATURES];

  int passes = 0, fails = 0;

  bit first_sample = 1;   // 1 for the first sample after reset (controller starts from IDLE)

  `ifdef COVERAGE
  // functional coverage: which situations did the 1,559 samples exercise?
  covergroup sample_cg;
    // did every class win at least once?
    cp_class: coverpoint class_out {
      bins cls[] = {[0:CLASSES-1]};
    }

    // samples the C++ got right vs. wrong (hardware must match both)
    cp_correct: coverpoint (pred == label) {
      bins right = {1};
      bins wrong = {0};
    }

    cp_start: coverpoint first_sample {       // controller started from IDLE vs DONE
      bins from_idle = {1};
      bins from_done = {0};
    }

    cp_label: coverpoint label {
      bins letter[] = {[0:CLASSES-1]};
    }



    // how close the winning class was
    cp_distance: coverpoint distance_out {
      ignore_bins low       = {[0:1099]};       // one wide bucket below the real range
      bins mid[14]          = {[1100:2499]};    // 14 buckets of 100 where real values fall
      ignore_bins high      = {[2500:4095]};    // wide bucket above the real range
      ignore_bins very_high = {[4096:8192]};    // half or more of the bits differ
    }
    // every class, both right and wrong
    class_x_correct: cross cp_class, cp_correct;
  endgroup

  // per feature: every level vector used by the encoder
  covergroup level_cg with function sample(int lvl);
    cp_level: coverpoint lvl { bins lv[] = {[0:LEVELS-1]}; }
  endgroup

  sample_cg cg = new();
  level_cg  lcg = new();

`endif

  // 4. tasks
  // write every chunk of the three model memories (once, after reset)
  task load_model();

    // read each file: line 1 -> slot 0, line 2 -> slot 1, ...
    $readmemh(IM_FILE,  im_v);
    $readmemh(CIM_FILE,     cim_v);
    $readmemh(AM_FILE,     am_v);

    $display("im_v[0] top bits = %h", im_v[0][8191 -: 32]);

    // write every chunk into the DUT

    // Item Memory: 617 vectors x 16 chunks
    for (int idx = 0; idx < FEATURES; idx++)
      for (int c = 0; c < CHUNKS; c++)
        write_mem(SEL_ITEM, idx*CHUNKS + c, im_v[idx][c*W +: W]);

    // Continuous Item Memory: 10 vectors x 16 chunks
    for (int idx = 0; idx < LEVELS; idx++)
      for (int c = 0; c < CHUNKS; c++)
        write_mem(SEL_LEVEL, idx*CHUNKS + c, cim_v[idx][c*W +: W]);

    // Associative Memory: 26 vectors x 16 chunks
    for (int idx = 0; idx < CLASSES; idx++)
      for (int c = 0; c < CHUNKS; c++)
        write_mem(SEL_CLASS, idx*CHUNKS + c, am_v[idx][c*W +: W]);
  
  endtask


  // write one value into one DUT memory (one clock edge)
  task write_mem(input logic [1:0] sel, input int addr, input logic [W-1:0] data);
    load_en   <= 1;
    load_sel  <= sel;
    load_addr <= addr;
    load_data <= data;
    @(posedge clk);
    load_en   <= 0;
  endtask




  // read the next line of the dump into sample/label/pred/hamming/levels
  // returns 1 if a line was read, 0 at end of file
  function automatic bit read_dump_line();
    string query_hex;   // read and thrown away (not checked here)

    // 1. the first four numbers; at end of file nothing is read
    if ($fscanf(dump_fd, "%d %d %d %d", sample, label, pred, hamming) != 4)
      return 0;

    // 2. the 617 levels
    for (int f = 0; f < FEATURES; f++)
      void'($fscanf(dump_fd, "%d", levels[f]));

    // 3. the query vector at the end of the line
    void'($fscanf(dump_fd, "%s", query_hex));

    return 1;
  endfunction

  // write this sample's 617 level indices into the feature buffer
  task load_levels();
    for (int f = 0; f < FEATURES; f++) begin
      write_mem(SEL_FEATURE, f, levels[f]);
      `ifdef COVERAGE
        lcg.sample(levels[f]);
      `endif
    end
  endtask

  // start one sample and wait until it is done
task run_sample();
  // start: go high for exactly one clock edge
  go <= 1;
  @(posedge clk);
  go <= 0;

  // wait for the DUT to finish this sample
  @(posedge done);
  @(posedge clk);   // read the outputs one edge later, so they're settled
endtask

  // compare the DUT's result with this dump line
task check_result();

  `ifdef COVERAGE
    cg.sample();
  `endif

  if (class_out === pred && distance_out === hamming && cycle_count === CYCLES_PER_SAMPLE) begin
    passes++;
  end else begin
    $error("Sample %0d: got class %0d distance %0d cycles %0d, expected class %0d distance %0d cycles %0d",
           sample, class_out, distance_out, cycle_count,
           pred, hamming, CYCLES_PER_SAMPLE);
    fails++;
  end
endtask

  // 5. assertions (protocol rules from docs/interface.md)

  // go must be a one-cycle pulse (holding it high restarts the DUT after DONE)
  assert property (@(posedge clk) disable iff (rst) go |=> !go)
    else begin $error("go held high for more than one cycle"); fails++; end

  // never load a memory while a sample is running (it would corrupt the sample)
  assert property (@(posedge clk) disable iff (rst) !(load_en && busy))
    else begin $error("load_en while busy"); fails++; end

  // go only when the DUT is idle (it silently ignores go mid-sample)
  assert property (@(posedge clk) disable iff (rst)
    go |-> !$past(busy))
    else begin $error("go while busy"); fails++; end

  // outputs hold steady while done, until the next go
  assert property (@(posedge clk) disable iff (rst)
    (done && !go) |=> $stable(class_out) && $stable(distance_out) && $stable(cycle_count))
    else begin $error("outputs changed while done"); fails++; end

  // no unknown (X/Z) bits on the outputs when done
  assert property (@(posedge clk) disable iff (rst)
    done |-> !$isunknown({class_out, distance_out, cycle_count}))
    else begin $error("X on outputs while done"); fails++; end

  // done arrives within 10,394 cycles of go (expected 10,384; catches a hang early)
  assert property (@(posedge clk) disable iff (rst)
    go |-> ##[1:CYCLES_PER_SAMPLE + 10] done)
    else begin $error("done did not arrive in time"); fails++; end

      
  `ifdef COVERAGE
    // the feature buffer was reloaded while the DUT sat in DONE (between samples)
    cover property (@(posedge clk) disable iff (rst) done && load_en);

    // go arrived while in DONE: a back-to-back sample start
    cover property (@(posedge clk) disable iff (rst) done && go);

    cover property (@(posedge clk) disable iff (rst) go && !done);     // start from IDLE (first sample)


  `endif



  // 6. test sequence + report
  initial begin
  // reset: inputs idle, rst held high, then released
  go        <= 0;
  load_en   <= 0;
  load_addr <= '0;
  load_data <= '0;
  load_sel  <= '0;
  

  repeat (3) @(posedge clk);
    rst <= 0;
  
  load_model();

  // open the golden dump for reading
  dump_fd = $fopen(DUMP_FILE, "r");
  if (dump_fd == 0) begin
    $error("Could not open %s", DUMP_FILE);
    $finish;
  end

  // run each dump line through the DUT
  while (read_dump_line() && (passes + fails) < MAX_SAMPLES) begin
    load_levels();      // put this sample's 617 levels into the feature buffer
    run_sample();      // pulse go, wait for done
    check_result();      // compare class_out, distance_out, cycle_count

    first_sample = 0;   // every later sample starts from DONE
    
    // progress: print every 10 samples
    if ((passes + fails) % 10 == 0)
      $display("%0d of %0d samples done (%0d failed so far)", passes + fails, MAX_SAMPLES, fails);

  end
  $fclose(dump_fd);

  // final result
  if (fails == 0) $display("PASS: %0d of %0d samples correct", passes, passes);
  else            $display("FAIL: %0d passed, %0d failed", passes, fails);

  `ifdef COVERAGE
    $display("Coverage: per-sample %0.1f%%, levels %0.1f%%",
            cg.get_inst_coverage(), lcg.get_inst_coverage());
  `endif

    $finish;
  end


  // 7. stop a hung simulation
  initial begin
    #300ms;
    $error("Timeout: simulation ran too long");
    $finish;
  end


endmodule
