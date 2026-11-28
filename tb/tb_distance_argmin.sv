// tb_distance_argmin.sv: unit testbench for rtl/distance_argmin.sv (testbench 2)
//
// Skeleton only. Fill in the sections marked TODO.
//
// Structure:
//   1. clock and reset    2. DUT    3. expected answer (running totals)
//   4. tasks: clear / send / check    5. test sequence and report
//
// Run: ./tb/run.sh distance_argmin

`timescale 1ns/1ps

module tb_distance_argmin;
  import hdc_pkg::*;

  // 1. clock and reset
  logic clk = 0, rst = 1;
  always #5 clk = ~clk;

  // 2. DUT
  logic                  clear, valid_in, last;
  logic [POP_W-1:0]      distance_in;
  logic [CLASS_W-1:0]    class_index;
  logic [CLASS_W-1:0]    class_out;
  logic [DISTANCE_W-1:0] distance_out;
  logic                  result_valid;

  distance_argmin dut (
      .clk          (clk),
      .rst          (rst),
      .clear        (clear),
      .valid_in     (valid_in),
      .distance_in  (distance_in),
      .class_index  (class_index),
      .last         (last),
      .class_out    (class_out),
      .distance_out (distance_out),
      .result_valid (result_valid)
  );

  // 3. expected answer: the testbench keeps its own 26 running totals
  int totals [CLASSES];
  int passes = 0, fails = 0;

  // 4. tasks
  // start a new sample: zero the DUT's totals (and ours)
  task start_sample();
    // zero the DUT's totals: clear high for one clock edge
    clear <= 1;
    @(posedge clk);
    clear <= 0;

    // zero our own totals too
    foreach (totals[k]) totals[k] = '0;

  endtask

  // send one chunk distance for one class
  // (argument can't be named "dist": SystemVerilog keyword)
  task send(input int distance, input int cls, input bit is_last);
    // drive the DUT inputs for one cycle
    valid_in    <= 1;
    distance_in <= distance;
    class_index <= cls;
    last        <= is_last;

    // remember it: add to our own total for this class
    totals[cls] += distance;

    @(posedge clk);
    valid_in <= 0;
    last     <= 0;
  endtask

  // wait for the result and compare it with the smallest total
  task check_result();
    int best_class;
    int best_total;

    // find the expected winner: smallest total, tie -> lowest class
    best_class = 0;
    best_total = totals[0];
    for (int k = 1; k < CLASSES; k++) begin
      if (totals[k] < best_total) begin
        best_total = totals[k];
        best_class = k;
      end
    end

    // wait for the DUT's answer (searches for 26 cycles after last)
    wait (result_valid == 1);
    @(posedge clk);   // let class_out / distance_out settle

    // compare
    if (class_out === best_class && distance_out === best_total) begin
      passes++;
    end else begin
      $error("Mismatch: got class %0d distance %0d, expected class %0d distance %0d",
            class_out, distance_out, best_class, best_total);
      fails++;
    end

  endtask

  // 5. test sequence + report
  initial begin
    int edge_winners[2];   // test 3's winners (declarations go first in the block)

    // reset: inputs idle, rst held high, then released
    clear       <= 0;
    valid_in    <= 0;
    distance_in <= '0;
    class_index <= 0;
    last        <= 0;

    repeat (3) @(posedge clk);
    rst <= 0;

    // test 1: class 7 is clearly closest (100 per chunk vs 300 for the rest)
    start_sample();
    for (int c = 0; c < CHUNKS; c++) begin
      for (int k = 0; k < CLASSES; k++) begin
        send((k == 7) ? 100 : 300,          // distance
            k,                             // class
            (c == CHUNKS-1 && k == CLASSES-1));     // last: final chunk AND final class
      end
    end
    check_result();

    // test 2: tie between class 3 and class 12 -> lower class (3) must win
    start_sample();
    for (int c = 0; c < CHUNKS; c++) begin
      for (int k = 0; k < CLASSES; k++) begin
        send((k == 3 || k == 12) ? 100 : 300,
            k,
            (c == CHUNKS - 1 && k == CLASSES - 1));
      end
    end
    check_result();


    // test 3: winner is the first class (0), then the last class (25)
    edge_winners = '{0, CLASSES-1};
    foreach (edge_winners[i]) begin
      start_sample();
      for (int c = 0; c < CHUNKS; c++) begin
        for (int k = 0; k < CLASSES; k++) begin
          send((k == edge_winners[i]) ? 100 : 300,
              k,
              (c == CHUNKS - 1 && k == CLASSES - 1));
        end
      end
      check_result();
    end


    // test 4: random samples, every chunk distance random 0..512
    repeat (2000) begin
      start_sample();
      for (int c = 0; c < CHUNKS; c++) begin
        for (int k = 0; k < CLASSES; k++) begin
          send($urandom_range(0, W),
              k,
              (c == CHUNKS - 1 && k == CLASSES - 1));
        end
      end
      check_result();
    end


    // test 5: random samples with idle gaps between inputs
    repeat (20) begin
      start_sample();
      for (int c = 0; c < CHUNKS; c++) begin
        for (int k = 0; k < CLASSES; k++) begin
          send($urandom_range(0, W), k, (c == CHUNKS - 1 && k == CLASSES - 1));
          repeat ($urandom_range(0, 5)) @(posedge clk);   // 0..N idle cycles
        end
      end
      check_result();
    end


    // test 6: abort half a sample, then a full new sample must ignore it
    start_sample();
    for (int c = 0; c < CHUNKS / 2; c++) begin          // only half the chunks
      for (int k = 0; k < CLASSES; k++) begin
        send((k == 5) ? W : 0, k, 0);                 // no last: sample is abandoned
      end
    end

    // new sample: class 5 should win
    start_sample();
    for (int c = 0; c < CHUNKS; c++) begin
      for (int k = 0; k < CLASSES; k++) begin
        send((k == 5) ? 100 : 300, k, (c == CHUNKS - 1 && k == CLASSES - 1));
      end
    end
    check_result();





    // final result
    if (fails == 0) $display("PASS: %0d of %0d samples correct", passes, passes);
    else            $display("FAIL: %0d passed, %0d failed", passes, fails);


    $finish;
  end

  // latency: result_valid rises exactly 27 cycles after the last input is taken
  assert property (@(posedge clk) disable iff (rst)
    (valid_in && last) |-> ##27 $rose(result_valid))
    else begin $error("result_valid not 27 cycles after last"); fails++; end

  // and every rise of result_valid had a last input exactly 27 cycles earlier
  assert property (@(posedge clk) disable iff (rst)
    $rose(result_valid) |-> $past(valid_in && last, 27))
    else begin $error("result_valid rose without last 27 cycles earlier"); fails++; end



  // stop a hung simulation (e.g. result_valid never comes)
  initial begin
    #10ms;
    $error("Timeout: no result");
    $finish;
  end


endmodule
