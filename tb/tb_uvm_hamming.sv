// tb_uvm_hamming.sv: UVM testbench for rtl/hamming_unit.sv (Xcelium only)
`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;
import hdc_pkg::*;

// 1. interface: the DUT's ports except clk/rst
interface ham_if (input logic clk);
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
class ham_monitor extends uvm_monitor;
  `uvm_component_utils(ham_monitor)

  virtual ham_if vif;
  uvm_analysis_port #(ham_item)   in_ap;    // broadcasts input items
  uvm_analysis_port #(ham_result) out_ap;   // broadcasts result items

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    in_ap  = new("in_ap",  this);           // ports are created with new, not the factory
    out_ap = new("out_ap", this);
    if (!uvm_config_db#(virtual ham_if)::get(this, "", "vif", vif))
      `uvm_fatal("MON", "no virtual interface in config_db")
  endfunction

  task run_phase(uvm_phase phase);
    ham_item   in;
    ham_result out;
    forever begin
      @(posedge vif.clk);                   // sample what the DUT sees at this edge

      if (vif.valid_in === 1'b1) begin      // an input was accepted this cycle
        in = ham_item::type_id::create("in");
        in.tx_sample_chunk = vif.sample_chunk;
        in.tx_class_chunk  = vif.class_chunk;
        in.tx_class_index  = vif.class_index_in;
        in.tx_last         = vif.last_in;
        in_ap.write(in);                    // send to everyone connected (the scoreboard)
      end

      if (vif.valid_out === 1'b1) begin     // a result came out this cycle
        out = ham_result::type_id::create("out");
        out.rx_distance    = vif.distance;
        out.rx_class_index = vif.class_index_out;
        out.rx_last        = vif.last_out;
        out_ap.write(out);                  // send the result to the scoreboard
      end
    end
  endtask
endclass
