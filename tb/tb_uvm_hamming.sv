// tb_uvm_hamming.sv: UVM testbench for rtl/hamming_unit.sv (Xcelium only)
`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;
import hdc_pkg::*;

// 1. interface: the DUT's ports (clk comes in from the top module)
//    rst lives here so both the top module and a test can drive it
interface ham_if (input logic clk);
  logic               rst = 1;
  logic               valid_in;
  logic [W-1:0]       sample_chunk;
  logic [W-1:0]       class_chunk;            
  logic [CLASS_W-1:0] class_index_in;
  logic               last_in;            
  logic               valid_out;
  logic [POP_W-1:0]   distance;            
  logic [CLASS_W-1:0] class_index_out;
  logic               last_out;
endinterface

// 2. sequence item: one input transaction
class ham_item extends uvm_sequence_item;
  rand logic [W-1:0]       tx_sample_chunk;    // query vector chunk
  rand logic [W-1:0]       tx_class_chunk;     // class vector chunk
  rand logic [CLASS_W-1:0] tx_class_index;     // which class (0-25)
  rand logic               tx_last;          // last chunk of this class

  constraint c_class { tx_class_index < CLASSES; }  // only real classes

  `uvm_object_utils(ham_item)          // registers the class with the UVM factory

  function new(string name = "ham_item");
    super.new(name);
  endfunction
endclass

// 3. sequence: makes num_items random items, one at a time
class ham_seq extends uvm_sequence #(ham_item);
  `uvm_object_utils(ham_seq)

  int unsigned num_items = 1000;       // how many random items

  function new(string name = "ham_seq");
    super.new(name);
  endfunction

  // body() is the sequence's "main": runs when the test starts it
  task body();
    ham_item item;
    repeat (num_items) begin
      item = ham_item::type_id::create("item");
      start_item(item);                // wait until the driver asks for an item
      if (!item.randomize())           // fill the rand fields
        `uvm_error("SEQ", "randomize failed")
      finish_item(item);               // hand it over; returns when the driver is done
    end
  endtask
endclass

// 4. driver: turns each item into one cycle of DUT inputs
class ham_driver extends uvm_driver #(ham_item);
  `uvm_component_utils(ham_driver)

  virtual ham_if vif;                  // handle to the pins (set by the top module)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // build_phase: get the interface handle the top module stored in config_db
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual ham_if)::get(this, "", "vif", vif))
      `uvm_fatal("DRV", "no virtual interface in config_db")
  endfunction

  // run_phase: the driver's main loop (runs for the whole simulation)
  task run_phase(uvm_phase phase);
    vif.valid_in <= 0;
    forever begin
      seq_item_port.try_next_item(req);        // an item ready right now?
      if (req == null) begin                   // no: one idle cycle, then wait for one
        @(posedge vif.clk);
        vif.valid_in <= 0;
        seq_item_port.get_next_item(req);       // blocking: wait for the next item
      end
      @(posedge vif.clk);
      vif.valid_in       <= 1;
      vif.sample_chunk   <= req.tx_sample_chunk;
      vif.class_chunk    <= req.tx_class_chunk;
      vif.class_index_in <= req.tx_class_index;
      vif.last_in        <= req.tx_last;
      seq_item_port.item_done();               // tell the sequence this item is driven
    end
  endtask
endclass

// 5. result item: one DUT output, built by the monitor
class ham_result extends uvm_sequence_item;
  logic [POP_W-1:0]   rx_distance;       // DUT distance
  logic [CLASS_W-1:0] rx_class_index;    // DUT class_index_out
  logic               rx_last;           // DUT last_out

  `uvm_object_utils(ham_result)

  function new(string name = "ham_result");
    super.new(name);
  endfunction
endclass

// 6. monitor: watches the pins, never drives them
//    every clock: inputs seen  -> in_ap  (to the scoreboard's prediction)
//                 outputs seen -> out_ap (to the scoreboard's comparison)
//                 reset seen   -> rst_ap (scoreboard drops its predictions)
class ham_monitor extends uvm_monitor;
  `uvm_component_utils(ham_monitor)

  virtual ham_if vif;
  uvm_analysis_port #(ham_item)   in_ap;    // broadcasts input items
  uvm_analysis_port #(ham_result) out_ap;   // broadcasts result items
  uvm_analysis_port #(bit)        rst_ap;   // broadcasts "reset this cycle"

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    in_ap  = new("in_ap",  this);           // ports are created with new, not the factory
    out_ap = new("out_ap", this);
    rst_ap = new("rst_ap", this);
    if (!uvm_config_db#(virtual ham_if)::get(this, "", "vif", vif))
      `uvm_fatal("MON", "no virtual interface in config_db")
  endfunction

  task run_phase(uvm_phase phase);
    ham_item   in;
    ham_result out;
    forever begin
      @(posedge vif.clk);                   // sample what the DUT sees at this edge

      // output first: a result already on the pins is real even if reset hits at this edge
      if (vif.valid_out === 1'b1) begin     // a result came out this cycle
        out = ham_result::type_id::create("out");
        out.rx_distance    = vif.distance;
        out.rx_class_index = vif.class_index_out;
        out.rx_last        = vif.last_out;
        out_ap.write(out);                  // send the result to the scoreboard
      end

      if (vif.rst === 1'b1)                 // reset: the DUT drops this input and everything in flight
        rst_ap.write(1);
      else if (vif.valid_in === 1'b1) begin // an input was accepted this cycle
        in = ham_item::type_id::create("in");
        in.tx_sample_chunk = vif.sample_chunk;
        in.tx_class_chunk  = vif.class_chunk;
        in.tx_class_index  = vif.class_index_in;
        in.tx_last         = vif.last_in;
        in_ap.write(in);                    // send to everyone connected (the scoreboard)
      end
    end
  endtask
endclass

// 7. scoreboard: reference model + in-order comparison
//    input item  -> predict {popcount(a ^ b), class_index, last}, push on a queue
//    result item -> pop the oldest prediction and compare
//    The DUT is an in-order pipeline, so a queue lines results up with their
//    inputs without knowing the latency.

// two write() functions in one class need different names: these macros
// make port types that call write_in() and write_out()
`uvm_analysis_imp_decl(_in)
`uvm_analysis_imp_decl(_out)
`uvm_analysis_imp_decl(_rst)

class ham_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(ham_scoreboard)

  uvm_analysis_imp_in  #(ham_item,   ham_scoreboard) in_imp;    // receives in_ap
  uvm_analysis_imp_out #(ham_result, ham_scoreboard) out_imp;   // receives out_ap
  uvm_analysis_imp_rst #(bit,        ham_scoreboard) rst_imp;   // receives rst_ap

  ham_result   expected_q[$];          // predictions waiting for their result
  int unsigned passes  = 0;
  int unsigned fails   = 0;
  int unsigned resets  = 0;            // reset cycles seen
  int unsigned dropped = 0;            // predictions thrown away by a reset

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    in_imp  = new("in_imp",  this);
    out_imp = new("out_imp", this);
    rst_imp = new("rst_imp", this);
  endfunction

  // called by the monitor's rst_ap.write(): the DUT clears its pipeline, so
  // results still in flight must never come out; any that do hit an empty
  // queue (or the wrong prediction) and are reported as errors
  function void write_rst(bit b);
    resets++;
    dropped += expected_q.size();
    expected_q.delete();
  endfunction

  // called by the monitor's in_ap.write(): predict the result
  function void write_in(ham_item t);
    ham_result exp;
    exp = ham_result::type_id::create("exp");
    exp.rx_distance    = $countones(t.tx_sample_chunk ^ t.tx_class_chunk);
    exp.rx_class_index = t.tx_class_index;
    exp.rx_last        = t.tx_last;
    expected_q.push_back(exp);
  endfunction

  // called by the monitor's out_ap.write(): compare with the oldest prediction
  function void write_out(ham_result t);
    ham_result exp;
    if (expected_q.size() == 0) begin
      `uvm_error("SB", "result with no matching input")
      fails++;
      return;
    end
    exp = expected_q.pop_front();
    if (t.rx_distance    === exp.rx_distance &&
        t.rx_class_index === exp.rx_class_index &&
        t.rx_last        === exp.rx_last)
      passes++;
    else begin
      `uvm_error("SB", $sformatf("got distance %0d class %0d last %0b, expected %0d %0d %0b",
                 t.rx_distance, t.rx_class_index, t.rx_last,
                 exp.rx_distance, exp.rx_class_index, exp.rx_last))
      fails++;
    end
  endfunction

  // end of the run: leftovers are inputs that never produced a result
  function void report_phase(uvm_phase phase);
    if (expected_q.size() != 0) begin
      `uvm_error("SB", $sformatf("%0d inputs never produced a result", expected_q.size()))
      fails += expected_q.size();
    end
    `uvm_info("SB", $sformatf("%0d reset cycles, %0d in-flight inputs dropped by reset",
              resets, dropped), UVM_NONE)
    if (fails == 0 && passes > 0)
      `uvm_info("SB", $sformatf("PASS: %0d of %0d results correct", passes, passes), UVM_NONE)
    else
      `uvm_error("SB", $sformatf("FAIL: %0d passed, %0d failed", passes, fails))
  endfunction
endclass

// 8. agent: sequencer + driver + monitor for one interface
class ham_agent extends uvm_agent;
  `uvm_component_utils(ham_agent)

  uvm_sequencer #(ham_item) sqr;       // queues items from the sequence for the driver
  ham_driver                drv;
  ham_monitor               mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    sqr = uvm_sequencer#(ham_item)::type_id::create("sqr", this);
    drv = ham_driver::type_id::create("drv", this);
    mon = ham_monitor::type_id::create("mon", this);
  endfunction

  // driver pulls items from the sequencer
  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass

// 9. env: agent + scoreboard, monitor outboxes -> scoreboard inboxes
class ham_env extends uvm_env;
  `uvm_component_utils(ham_env)

  ham_agent      agt;
  ham_scoreboard sb;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    agt = ham_agent::type_id::create("agt", this);
    sb  = ham_scoreboard::type_id::create("sb", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    agt.mon.in_ap.connect(sb.in_imp);     // inputs  -> prediction
    agt.mon.out_ap.connect(sb.out_imp);   // results -> comparison
    agt.mon.rst_ap.connect(sb.rst_imp);   // reset   -> drop predictions
  endfunction
endclass

// 10. test: builds the env and runs the sequence
class ham_test extends uvm_test;
  `uvm_component_utils(ham_test)

  ham_env        env;
  virtual ham_if vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    env = ham_env::type_id::create("env", this);
    if (!uvm_config_db#(virtual ham_if)::get(this, "", "vif", vif))
      `uvm_fatal("TEST", "no virtual interface in config_db")
  endfunction

  task run_phase(uvm_phase phase);
    ham_seq seq;
    phase.raise_objection(this);           // keep the simulation running
    seq = ham_seq::type_id::create("seq");
    wait (vif.rst === 1'b0);               // inputs during reset would be lost
    @(posedge vif.clk);
    seq.start(env.agt.sqr);                // returns after the last item is driven
    repeat (10) @(posedge vif.clk);        // let the last results leave the pipeline (latency 3)
    phase.drop_objection(this);            // no objections left: run_phase ends
  endtask
endclass

// 11. reset test: same env and sequence, plus reset pulses at random times
//     while items keep streaming in. Run with +UVM_TESTNAME=ham_reset_test
class ham_reset_test extends ham_test;
  `uvm_component_utils(ham_reset_test)

  int unsigned num_resets = 10;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    ham_seq seq;
    phase.raise_objection(this);
    seq = ham_seq::type_id::create("seq");
    seq.num_items = 2000;
    wait (vif.rst === 1'b0);
    @(posedge vif.clk);
    fork
      seq.start(env.agt.sqr);              // stream items, as in ham_test
      repeat (num_resets) begin            // meanwhile: reset at random times
        repeat ($urandom_range(20, 150)) @(posedge vif.clk);
        vif.rst <= 1;
        repeat ($urandom_range(1, 3)) @(posedge vif.clk);
        vif.rst <= 0;
      end
    join                                   // wait for both to finish
    repeat (10) @(posedge vif.clk);
    phase.drop_objection(this);
  endtask
endclass

// 12. top module: clock, reset, interface, DUT, start UVM
module tb_uvm_hamming;
  logic clk = 0;
  always #5 clk = ~clk;

  ham_if hif (clk);

  hamming_unit dut (
      .clk             (clk),
      .rst             (hif.rst),
      .valid_in        (hif.valid_in),
      .sample_chunk    (hif.sample_chunk),
      .class_chunk     (hif.class_chunk),
      .class_index_in  (hif.class_index_in),
      .last_in         (hif.last_in),
      .valid_out       (hif.valid_out),
      .distance        (hif.distance),
      .class_index_out (hif.class_index_out),
      .last_out        (hif.last_out)
  );

  initial begin
    repeat (3) @(posedge clk);             // hif.rst starts at 1
    hif.rst <= 0;
  end

  initial begin
    uvm_config_db#(virtual ham_if)::set(null, "*", "vif", hif);  // every component can get it
    run_test("ham_test");
  end
endmodule
