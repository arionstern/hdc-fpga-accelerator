// tb_uvm_hamming.sv: UVM testbench for rtl/hamming_unit.sv (Xcelium only)
`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;
import hdc_pkg::*;

// 1. interface: the DUT's ports except clk/rst
interface ham_if (input logic clk);
  logic               valid_in;
  logic [W-1:0]       sample_chunk;
  logic [W-1:0]       ____;            // blank 1: the other input chunk
  logic [CLASS_W-1:0] class_index_in;
  logic               ____;            // blank 2: last flag in
  logic               valid_out;
  logic [POP_W-1:0]   ____;            // blank 3: the result
  logic [CLASS_W-1:0] class_index_out;
  logic               last_out;
endinterface

// 2. sequence item: one input transaction
class ham_item extends uvm_sequence_item;
  rand logic [W-1:0]       a;          // -> sample_chunk
  rand logic [W-1:0]       b;          // -> class_chunk
  rand logic [CLASS_W-1:0] idx;        // -> class_index_in
  rand logic               last;       // -> last_in

  constraint c_idx { idx < ____; }     // blank 4: number of classes (hdc_pkg name)

  `uvm_object_utils(ham_item)          // registers the class with the UVM factory

  function new(string name = "ham_item");
    super.new(____);                   // blank 5: pass the name up
  endfunction
endclass
