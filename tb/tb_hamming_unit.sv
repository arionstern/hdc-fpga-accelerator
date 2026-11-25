// tb_hamming_unit.sv: unit testbench for rtl/hamming_unit.sv (testbench 1)
//
// Skeleton only. Fill in the sections marked TODO.
//
// Structure:
//   1. clock and reset    2. DUT    3. send() stimulus task
//   4. checker            5. test sequence and report
//
// Run: ./tb/run.sh hamming_unit

`timescale 1ns/1ps

module tb_hamming_unit;
  import hdc_pkg::*;

  // 1. clock and reset
  logic clk = 0, rst = 1;
  always #5 clk = ~clk;

  // 2. DUT
  logic               valid_in, last_in, valid_out, last_out;
  logic [W-1:0]       sample_chunk, class_chunk;
  logic [CLASS_W-1:0] class_index_in, class_index_out;
  logic [POP_W-1:0]   distance;

  hamming_unit dut (
      .clk             (clk),
      .rst             (rst),
      .valid_in        (valid_in),
      .sample_chunk    (sample_chunk),
      .class_chunk     (class_chunk),
      .class_index_in  (class_index_in),
      .last_in         (last_in),
      .valid_out       (valid_out),
      .distance        (distance),
      .class_index_out (class_index_out),
      .last_out        (last_out)
  );

  // expected answers, oldest first
  // (a field can't be named "dist": it is a SystemVerilog keyword)
  typedef struct { int distance; int class_index; bit last; } exp_t;
  exp_t expected[$];
  int passes = 0, fails = 0;

  // 3. stimulus: drive one input, remember the right answer
  task send(input logic [W-1:0] s, c, input int cls, input bit last);
    // TODO: drive inputs, push '{$countones(s ^ c), cls, last}, wait 1 cycle
  endtask

  // 4. checker: compare every output against the oldest expected answer
  always @(posedge clk) if (valid_out) begin
    // TODO: pop expected, compare distance / class_index_out / last_out, count
  end

  // 5. test sequence + report
  initial begin
    // TODO: reset, then tests go here
    // TODO: wait for pipeline to drain, check queue empty, print summary
    $finish;
  end
endmodule
