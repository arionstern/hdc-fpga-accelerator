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
