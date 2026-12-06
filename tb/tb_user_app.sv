// tb_user_app.sv: testbench for rtl/user_app.sv (the software memory map)
//
// Drives user_app's mmap ports exactly as the board driver does: loads the
// model through STAGE/LOAD_SEL/LOAD_ADDR/COMMIT, then for each golden-dump
// line writes the sample's levels, writes GO, polls STATUS until done, and
// checks class, distance, CYCLE_COUNT = 10,384 and overrun = 0.
//
// Samples alternate between the two level paths:
//   even samples: PACKED window, 78 writes PACK_GAP cycles apart, GO on the
//                 very next cycle after the last word (deferred by hardware)
//   odd samples:  FEATURE window, 617 back-to-back writes, then GO
// After the run, a directed check writes two PACKED words too close together
// and expects the sticky overrun bit to set.
//
// Structure:
//   1. clock and reset    2. DUT    3. reference data
//   4. mmap tasks (write / read)    5. model load, level writes, sample run
//   6. assertions         7. test sequence and report    8. timeout
//
// Run from the repo root (file paths below are relative to it).
// See docs/interface.md, "Software memory map (user_app)".

`timescale 1ns/1ps

module tb_user_app;
  import hdc_pkg::*;

  // 1. clock and reset
  logic clk = 0, rst = 1;
  always #5 clk = ~clk;

  // 2. DUT
  logic        mmap_wr_en = 0;
  logic [17:0] mmap_wr_addr = '0;
  logic [31:0] mmap_wr_data = '0;
  logic        mmap_rd_en = 0;
  logic [17:0] mmap_rd_addr = '0;
  logic [31:0] mmap_rd_data;

  user_app dut (
      .clk          (clk),
      .rst          (rst),
      .mmap_wr_en   (mmap_wr_en),
      .mmap_wr_addr (mmap_wr_addr),
      .mmap_wr_data (mmap_wr_data),
      .mmap_rd_en   (mmap_rd_en),
      .mmap_rd_addr (mmap_rd_addr),
      .mmap_rd_data (mmap_rd_data)
  );

  // 3. reference data
  localparam string IM_FILE   = "sw/results/d8192/im.txt";
  localparam string CIM_FILE  = "sw/results/d8192/cim.txt";
  localparam string AM_FILE   = "sw/results/d8192/am.txt";
  localparam string DUMP_FILE = "sw/results/d8192/golden_dump.txt";
  localparam int    CYCLES_PER_SAMPLE = 10384;
  localparam int    MAX_SAMPLES = 1559;   // override with +N=<count> for a short run
  int max_samples = MAX_SAMPLES;

  // register map (word addresses, docs/interface.md)
  localparam logic [17:0] FEATURE_BASE = 18'h00000;
  localparam logic [17:0] PACKED_BASE  = 18'h00400;
  localparam logic [17:0] STAGE_BASE   = 18'h01000;
  localparam logic [17:0] LOAD_SEL     = 18'h02000;
  localparam logic [17:0] LOAD_ADDR    = 18'h02001;
  localparam logic [17:0] LOAD_COMMIT  = 18'h02002;
  localparam logic [17:0] GO           = 18'h3FFFD;
  localparam logic [17:0] CYCLE_COUNT  = 18'h3FFFE;
  localparam logic [17:0] STATUS       = 18'h3FFFF;

  localparam int PACKED_WORDS = (FEATURES + 7) / 8;  // 78
  localparam int PACK_GAP     = 8;                   // cycles between PACKED writes (minimum allowed)
  localparam int LANES        = W / 32;              // 16

  logic [D-1:0] im_v  [FEATURES];
  logic [D-1:0] cim_v [LEVELS];
  logic [D-1:0] am_v  [CLASSES];

  int dump_fd;
  int sample, label, pred, hamming;
  int levels [FEATURES];

  int passes = 0, fails = 0;
  int packed_runs = 0, unpacked_runs = 0;

  // 4. mmap tasks
  // one write; the next write may start `gap` cycles later
  task automatic mmap_write(input logic [17:0] addr, input logic [31:0] data, input int gap = 1);
    mmap_wr_en   <= 1;
    mmap_wr_addr <= addr;
    mmap_wr_data <= data;
    @(posedge clk);
    mmap_wr_en   <= 0;
    repeat (gap - 1) @(posedge clk);
  endtask

  // one read: rd_en for one edge, data is registered on that edge
  task automatic mmap_read(input logic [17:0] addr, output logic [31:0] data);
    mmap_rd_en   <= 1;
    mmap_rd_addr <= addr;
    @(posedge clk);          // user_app registers the read here
    mmap_rd_en   <= 0;
    @(posedge clk);
    data = mmap_rd_data;     // stable: rd_en was low at this edge
  endtask

  // 5. model load, level writes, sample run
  // load the three memories: lane j of chunk c of vector i -> STAGE[j], then
  // COMMIT; LOAD_ADDR auto-increments, so chunk c of vector i lands at {i, c}
  task automatic load_model();
    $readmemh(IM_FILE,  im_v);
    $readmemh(CIM_FILE, cim_v);
    $readmemh(AM_FILE,  am_v);

    mmap_write(LOAD_SEL, 1);   // Item Memory
    mmap_write(LOAD_ADDR, 0);
    for (int i = 0; i < FEATURES; i++)
      for (int c = 0; c < CHUNKS; c++) begin
        for (int j = 0; j < LANES; j++) mmap_write(STAGE_BASE + j, im_v[i][c*W + 32*j +: 32]);
        mmap_write(LOAD_COMMIT, 1);
      end

    mmap_write(LOAD_SEL, 2);   // Continuous Item Memory
    mmap_write(LOAD_ADDR, 0);
    for (int i = 0; i < LEVELS; i++)
      for (int c = 0; c < CHUNKS; c++) begin
        for (int j = 0; j < LANES; j++) mmap_write(STAGE_BASE + j, cim_v[i][c*W + 32*j +: 32]);
        mmap_write(LOAD_COMMIT, 1);
      end

    mmap_write(LOAD_SEL, 3);   // Associative Memory
    mmap_write(LOAD_ADDR, 0);
    for (int i = 0; i < CLASSES; i++)
      for (int c = 0; c < CHUNKS; c++) begin
        for (int j = 0; j < LANES; j++) mmap_write(STAGE_BASE + j, am_v[i][c*W + 32*j +: 32]);
        mmap_write(LOAD_COMMIT, 1);
      end
  endtask

  // read the next dump line; 0 at end of file
  function automatic bit read_dump_line();
    string query_hex;
    if ($fscanf(dump_fd, "%d %d %d %d", sample, label, pred, hamming) != 4) return 0;
    for (int f = 0; f < FEATURES; f++) void'($fscanf(dump_fd, "%d", levels[f]));
    void'($fscanf(dump_fd, "%s", query_hex));
    return 1;
  endfunction

  // packed path: word w holds level[8w+i] in bits [4i +: 4], lowest nibble first
  task automatic write_levels_packed();
    logic [31:0] word;
    for (int w = 0; w < PACKED_WORDS; w++) begin
      word = '0;
      for (int i = 0; i < 8; i++)
        if (8*w + i < FEATURES) word[4*i +: 4] = levels[8*w + i];
      // last word: no gap, so GO lands while it is still unpacking
      mmap_write(PACKED_BASE + w, word, (w == PACKED_WORDS - 1) ? 1 : PACK_GAP);
    end
  endtask

  // unpacked path: one level per write, back to back
  task automatic write_levels_unpacked();
    for (int f = 0; f < FEATURES; f++) mmap_write(FEATURE_BASE + f, levels[f]);
  endtask

  // GO, poll STATUS until done, check the result
  task automatic run_and_check(input bit use_packed);
    logic [31:0] status, cycles;
    logic [CLASS_W-1:0] cls;
    logic [DISTANCE_W-1:0] distance;
    bit first = 1;

    mmap_write(GO, 1);
    do begin
      mmap_read(STATUS, status);
      // the previous sample left done = 1: it must be masked until this run finishes
      if (first && status[0]) begin
        $error("Sample %0d: STATUS done read as 1 right after GO (stale result)", sample);
        fails++;
      end
      first = 0;
    end while (!status[0]);

    mmap_read(CYCLE_COUNT, cycles);
    cls  = status[12:8];
    distance = status[29:16];

    if (cls === pred && distance === hamming && cycles === CYCLES_PER_SAMPLE && status[2] === 1'b0) begin
      passes++;
    end else begin
      $error("Sample %0d (%s): got class %0d distance %0d cycles %0d overrun %0b, expected class %0d distance %0d cycles %0d overrun 0",
             sample, use_packed ? "packed" : "unpacked", cls, distance, cycles, status[2],
             pred, hamming, CYCLES_PER_SAMPLE);
      fails++;
    end
  endtask

  // 6. assertions
  // the feature buffer must never be written while a sample is running
  // (a deferred GO must wait for the last unpacked level)
  assert property (@(posedge clk) disable iff (rst) !(dut.load_en_r && dut.busy))
    else begin $error("feature/model write while busy"); fails++; end

  // go to hdc_top is a one-cycle pulse
  assert property (@(posedge clk) disable iff (rst) dut.go_r |=> !dut.go_r)
    else begin $error("go held high for more than one cycle"); fails++; end

  `ifdef COVERAGE
    cover property (@(posedge clk) disable iff (rst) dut.go_pending);              // GO deferred
    cover property (@(posedge clk) disable iff (rst) dut.go_pending && !dut.unpack_count);  // ...and released
  `endif

  // 7. test sequence and report
  initial begin
    logic [31:0] status;

    void'($value$plusargs("N=%d", max_samples));
    repeat (3) @(posedge clk);
    rst <= 0;
    @(posedge clk);

    load_model();
    $display("Model loaded at %0t", $time);

    dump_fd = $fopen(DUMP_FILE, "r");
    if (dump_fd == 0) begin
      $error("Could not open %s", DUMP_FILE);
      $finish;
    end

    while ((passes + fails) < max_samples && read_dump_line()) begin
      if (sample % 2 == 0) begin
        write_levels_packed();
        packed_runs++;
      end else begin
        write_levels_unpacked();
        unpacked_runs++;
      end
      run_and_check(sample % 2 == 0);
      if ((passes + fails) % 100 == 0)
        $display("%0d of %0d samples done (%0d failed so far)", passes + fails, max_samples, fails);
    end
    $fclose(dump_fd);

    // directed check: two PACKED writes 2 cycles apart must set the sticky overrun bit
    mmap_write(PACKED_BASE, 32'h0, 2);
    mmap_write(PACKED_BASE + 1, 32'h0, 1);
    repeat (10) @(posedge clk);
    mmap_read(STATUS, status);
    if (status[2] !== 1'b1) begin
      $error("overrun not set after PACKED writes 2 cycles apart");
      fails++;
    end else
      $display("Overrun check: PACKED writes 2 cycles apart set STATUS[2] as expected");

    if (fails == 0)
      $display("PASS: %0d of %0d samples correct (%0d packed, %0d unpacked), overrun check passed",
               passes, passes, packed_runs, unpacked_runs);
    else
      $display("FAIL: %0d passed, %0d failed", passes, fails);
    $finish;
  end

  // 8. stop a hung simulation
  initial begin
    #400ms;
    $error("Timeout: simulation ran too long");
    $finish;
  end

endmodule
