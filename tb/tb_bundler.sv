// tb_bundler.sv: unit testbench for rtl/bundler.sv
//
//
// The bundler builds one 512-bit chunk of the query vector: for each bit,
// it counts how many of the 617 (id XOR level) pairs are 1, and the output
// bit is 1 at 309 or more votes (counters preload to 203, output = top bit).
//
// Tests:
//   A. threshold edge (made-up inputs): 308 votes -> 0, 309 votes -> 1
//   B. clear: a new chunk after clear starts from zero votes
//   C. golden dump: real pairs from im.txt / cim.txt / the dump's levels,
//      checked against the matching 512 bits of the dump's query vector
//
// Structure:
//   1. clock and reset    2. DUT    3. reference data
//   4. tasks: start_chunk / send_pair / check_chunk / read_dump_line
//   5. test sequence and report    6. timeout
//
// Run from the repo root (file paths below are relative to it).

`timescale 1ns/1ps

module tb_bundler;
  import hdc_pkg::*;

  // 1. clock and reset
  logic clk = 0, rst = 1;
  always #5 clk = ~clk;

  // 2. DUT
  logic         clear, valid_in;
  logic [W-1:0] id_chunk, level_chunk;
  logic [W-1:0] sample_chunk;

  bundler dut (
      .clk          (clk),
      .rst          (rst),
      .clear        (clear),
      .valid_in     (valid_in),
      .id_chunk     (id_chunk),
      .level_chunk  (level_chunk),
      .sample_chunk (sample_chunk)
  );

  // 3. reference data
  localparam string IM_FILE   = "sw/results/d8192/im.txt";
  localparam string CIM_FILE  = "sw/results/d8192/cim.txt";
  localparam string DUMP_FILE = "sw/results/d8192/golden_dump.txt";
  localparam int    MAX_SAMPLES = 5;   // golden-dump samples to check (16 chunks each)

  // model arrays: one 8192-bit vector per line ($readmemh)
  logic [D-1:0] im_v  [FEATURES];
  logic [D-1:0] cim_v [LEVELS];

  // one line of the golden dump
  int           dump_fd;
  int           sample, label, pred, hamming;
  int           levels [FEATURES];
  logic [D-1:0] query_v;     // the C++'s query vector (expected bundler output)

  int passes = 0, fails = 0;

  // 4. tasks
  // start a new chunk: clear for one cycle (all counters back to 203)
  task start_chunk();
    clear <= 1;
    @(posedge clk);
    clear <= 0;
  endtask

  // count one pair (one feature's vote for every bit)
  task send_pair(input logic [W-1:0] id, input logic [W-1:0] lvl);
    valid_in    <= 1;
    id_chunk    <= id;
    level_chunk <= lvl;
    @(posedge clk);
    valid_in    <= 0;
  endtask

  // compare sample_chunk with the expected 512 bits
  task check_chunk(input logic [W-1:0] expected, input string what);
    @(negedge clk);   // let the last count settle before reading the output

    if (sample_chunk === expected) begin
      passes++;
    end else begin
      $error("%s: %0d of %0d bits differ", what, $countones(sample_chunk ^ expected), W);
      fails++;
    end
  endtask

  // read the next dump line: sample/label/pred/hamming/levels and query_v
  // returns 1 if a line was read, 0 at end of file
  function automatic bit read_dump_line();
    string query_hex;

    // 1. the first four numbers; at end of file nothing is read
    if ($fscanf(dump_fd, "%d %d %d %d", sample, label, pred, hamming) != 4)
      return 0;

    // 2. the 617 levels
    for (int f = 0; f < FEATURES; f++)
      void'($fscanf(dump_fd, "%d", levels[f]));

    // 3. the query vector: read the hex text, then convert it to 8192 bits
    void'($fscanf(dump_fd, "%s", query_hex));
    void'($sscanf(query_hex, "%h", query_v));

    return 1;
  endfunction

  // 5. test sequence + report
  initial begin
    // reset: inputs idle, rst held high, then released
    clear       <= 0;
    valid_in    <= 0;
    id_chunk    <= '0;
    level_chunk <= '0;

    repeat (3) @(posedge clk);
    rst <= 0;

    // test A: threshold edge (bit 0 gets 308 votes -> 0, bit 1 gets 309 -> 1)
    start_chunk();
    for (int f = 0; f < FEATURES; f++) begin
      if      (f < 308)  send_pair('b11, '0);
      else if (f == 308) send_pair('b10, '0);
      else               send_pair('0, '0);
    end
    check_chunk(W'(2'b10), "threshold: bit 0 = 308 votes, bit 1 = 309 votes");


    // test B: clear between chunks
    // chunk 1: every feature votes for every bit -> all 1s
    start_chunk();
    for (int f = 0; f < FEATURES; f++) send_pair('1, '0);
    check_chunk('1, "clear test, chunk 1: all bits 617 votes");

    // chunk 2: after clear, nobody votes -> must be all 0s
    start_chunk();
    for (int f = 0; f < FEATURES; f++) send_pair('0, '0);
    check_chunk('0, "clear test, chunk 2: after clear, 0 votes");

    // test C: golden dump, every chunk of every sample against the C++ query vector
    $readmemh(IM_FILE,  im_v);
    $readmemh(CIM_FILE, cim_v);

    dump_fd = $fopen(DUMP_FILE, "r");
    if (dump_fd == 0) begin
      $error("Could not open %s", DUMP_FILE);
      $finish;
    end

    for (int s = 0; s < MAX_SAMPLES && read_dump_line(); s++) begin
      for (int c = 0; c < CHUNKS; c++) begin
        start_chunk();
        for (int f = 0; f < FEATURES; f++)
          send_pair(im_v[f][c*W +: W], cim_v[levels[f]][c*W +: W]);
        check_chunk(query_v[c*W +: W], $sformatf("sample %0d chunk %0d", sample, c));
      end
    end
    $fclose(dump_fd);

    // final result
    if (fails == 0) $display("PASS: %0d of %0d chunks correct", passes, passes);
    else            $display("FAIL: %0d passed, %0d failed", passes, fails);

    $finish;
  end

  // 6. stop a hung simulation
  initial begin
    #300ms;
    $error("Timeout: simulation ran too long");
    $finish;
  end

endmodule
