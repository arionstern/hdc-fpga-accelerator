package hdc_pkg;
  localparam int D          = 8192;              // hypervector bits
  localparam int W          = 512;               // bits per chunk
  localparam int CHUNKS     = D / W;             // 16
  localparam int CLASSES    = 26;                // classes
  localparam int POP_W      = $clog2(W + 1);     // 10: popcount of one chunk (0..512)
  localparam int DISTANCE_W = $clog2(D + 1);     // 14: full distance (0..8192)
  localparam int CLASS_W    = $clog2(CLASSES);   // 5:  class index
endpackage
