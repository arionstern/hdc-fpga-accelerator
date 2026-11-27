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

    // 1. drive the DUT inputs
    valid_in       <= 1;
    sample_chunk   <= s;
    class_chunk    <= c;
    class_index_in <= cls;
    last_in        <= last;

    // 2. remember the correct answer
    expected.push_back('{$countones(s ^ c), cls, last});

    // 3. hold the inputs for one clock edge
    @(posedge clk);

    // 4. stop driving
    valid_in <= 0;
    last_in <= 0;

  endtask

  // 4. checker: compare every output against the oldest expected answer
  always @(posedge clk) begin
    exp_t e;          // one expected answer (distance, class_index, last)
   
    if (!rst && valid_out) begin
      if(expected.size() == 0) begin
        $error("Extra output: distance=%0d, nothing was expected", distance);
      
        fails++;
      end else begin
        //take the oldest expected answer
        e = expected.pop_front();

        if (distance === e.distance && 
            class_index_out === e.class_index &&
           last_out === e.last) begin
          passes++;
        end else begin
          $error("Mismatch: gshouot %0d / %0d / %0b, expected %0d / %0d / %0b",
                distance, class_index_out, last_out,
                e.distance, e.class_index, e.last);
          fails++;
        end
      end
    end

  end

  // 5. test sequence + report
  initial begin
    // reset: inputs idle, rst held high, then released
    valid_in        <= 0;
    last_in         <= 0;
    sample_chunk    <= '0;
    class_chunk     <= '0;
    class_index_in  <= 0;

    repeat (3) @(posedge clk);   // wait 3 clock edges
    rst <= 0;


    send('0, '0, 0, 0);         // two all-zero chunks, class 0, not last

    // wait until every expected answer has been checked (max 100 cycles)
    repeat (100) begin
      if (expected.size() == 0) break;
      @(posedge clk);
    end

    // anything still in the queue never came out of the DUT
    if (expected.size() != 0) begin
      $error("%0d expected outputs never came out", expected.size());
      fails += expected.size();
    end

    // final result
    if (fails == 0) $display("PASS: %0d of %0d outputs correct", passes, passes);
    else            $display("FAIL: %0d passed, %0d failed", passes, fails);

    $finish;
  end
endmodule
