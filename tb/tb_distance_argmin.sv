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
    // TODO: pulse clear for one cycle, zero totals[]
  endtask

  // send one chunk distance for one class
  // (argument can't be named "dist": SystemVerilog keyword)
  task send(input int distance, input int cls, input bit is_last);
    // TODO: drive valid_in / distance_in / class_index / last for one cycle,
    //       add distance to totals[cls]
  endtask

  // wait for the result and compare it with the smallest total
  task check_result();
    // TODO: wait for result_valid, find the expected winner in totals[]
    //       (smallest, tie -> lowest class), compare class_out / distance_out
  endtask

  // 5. test sequence + report
  initial begin
    // reset: inputs idle, rst held high, then released
    clear       <= 0;
    valid_in    <= 0;
    distance_in <= '0;
    class_index <= 0;
    last        <= 0;



    repeat (3) @(posedge clk);
    rst <= 0;

    // tests go here later
    // TODO: print summary
    $finish;
  end
endmodule
