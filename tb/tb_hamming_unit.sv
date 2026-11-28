// tb_hamming_unit.sv: unit testbench for rtl/hamming_unit.sv (testbench 1)
//
// Self-checking testbench: expected distance = $countones(sample ^ class).
// Tests: all-zero, all-different, every single bit, 1000 random,
// last flag, and random gaps between inputs.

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

  // make a random W-bit chunk, 32 bits at a time
  function automatic logic [W-1:0] rand_chunk();
    logic [W-1:0] r;
    for (int i = 0; i < W / 32; i++) r[32*i +: 32] = $urandom;
    return r;
  endfunction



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
          $error("Mismatch: got %0d / %0d / %0b, expected %0d / %0d / %0b",
                distance, class_index_out, last_out,
                e.distance, e.class_index, e.last);
          fails++;
        end
      end
    end

  end

  // latency: every input produces valid_out exactly 3 cycles later
  assert property (@(posedge clk) disable iff (rst)
    valid_in |-> ##3 valid_out)
    else begin $error("valid_out not 3 cycles after valid_in"); fails++; end

  // and every valid_out had an input exactly 3 cycles earlier
  assert property (@(posedge clk) disable iff (rst)
    valid_out |-> $past(valid_in, 3))
    else begin $error("valid_out without valid_in 3 cycles earlier"); fails++; end

  // ---------------------------------------------------------------------------
  // Reference only: the same latency check without assertions (counter version).
  // Not used, because it would report the same bug twice alongside the
  // assertions above. It does report the actual latency in the message.
  // To use it instead: delete the two assertions, uncomment the block below,
  // and add the three marked lines inside the checker.
  // ---------------------------------------------------------------------------
  // int cycle = 0;
  // always @(posedge clk) cycle <= cycle + 1;   // <= so every block reads the
  //                                             // same (old) value on an edge
  // int in_cycle[$];                            // cycle each input entered
  // always @(posedge clk)
  //   if (!rst && valid_in) in_cycle.push_back(cycle);
  //
  // Inside the checker:
  //   int latency;                              // top of the always block
  //   ...
  //   latency = cycle - in_cycle.pop_front();   // right after e = pop_front()
  //   if (latency != 3) begin
  //     $error("Latency %0d cycles, expected 3", latency);
  //     fails++;
  //   end

  // last_out must never be 1 without a result
  always @(posedge clk) begin
    if (!rst && last_out && !valid_out) begin
      $error("last_out is 1 but valid_out is 0");
      fails++;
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
    send('1, '0, 1, 0);   // every bit differs --> expect 512

    // one differing bit at every position 0..511 --> expect distance 1 each time
    for (int b = 0; b < W; b++) begin
      logic [W-1:0] one_bit;
      one_bit    = '0;
      one_bit[b] = 1;
      send(one_bit, '0, b % CLASSES, 0);
    end

    // random chunks, back to back --> realistic distances (~256)
    repeat (1000) begin
      send(rand_chunk(), rand_chunk(), $urandom_range(0, CLASSES - 1), 0);
    end

    // a short "sample": last = 1 only on the final input
    for (int k = 0; k < 5; k++) begin
      send(rand_chunk(), rand_chunk(), k, (k == 4));
    end


    // inputs with gaps of random length in between
    repeat (50) begin
      send(rand_chunk(), rand_chunk(), $urandom_range(0, CLASSES - 1), 0);
      repeat ($urandom_range(1, 5)) @(posedge clk);   // idle for a few cycles
    end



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
