package hdc_pkg;
  localparam int D          = 8192;                               // hypervector bits
  localparam int W          = 512;                                // bits per chunk
  localparam int CHUNKS     = D / W;                              // 16
  localparam int CLASSES    = 26;                                 // classes
  localparam int POP_W      = $clog2(W + 1);                      // 10: popcount of one chunk (0..512)
  localparam int DISTANCE_W = $clog2(D + 1);                      // 14: full distance (0..8192)
  localparam int CLASS_W    = $clog2(CLASSES);                    // 5:  class index
  localparam int FEATURES   = 617;                                // number of features in ISOLET
  localparam int LEVELS     = 10;                                 // number of levels to characterize features
  localparam int LEVEL_W    = $clog2(LEVELS);                     // 4: level index q_f
  localparam int FEATURE_W  = $clog2(FEATURES);                   // 10: feature index f
  localparam int CHUNK_W    = $clog2(CHUNKS);                     // 4: chunk index c
  localparam int MAJORITY   = FEATURES/2 + 1;                     // 309: majority of FEATURES
  localparam int COUNTER_W  = $clog2(MAJORITY) + 1;               // 10: bundler counter width
  localparam int PRELOAD    = (1 << (COUNTER_W - 1)) - MAJORITY;  // 203: 203 + 309 = 512 -> majority = bit 9
endpackage
