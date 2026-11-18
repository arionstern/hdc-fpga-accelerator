module hamming_unit
    import hdc_pkg::*;    
(
    input logic                 clk,
    input logic                 rst,
    input logic                 valid_in,
    input logic [W-1:0]         sample_chunk,
    input logic [W-1:0]         class_chunk,
    input logic [CLASS_W-1:0]   class_index_in,
    input logic                 last_in,

    output logic                valid_out,
    output logic [POP_W-1:0]    distance,
    output logic [CLASS_W-1:0]  class_index_out,
    output logic                last_out
);

    // parameters
    localparam int NUM_SLICES   = W/64;
    localparam int NUM_PAIRS    = NUM_SLICES/2;
    localparam int LATENCY      = 3;


    logic [6:0] slice_count [NUM_SLICES];

    logic [7:0] pair_sum [NUM_PAIRS];

    // process 1: stages 1-3
    always_ff @(posedge clk) begin
        
        logic [POP_W-1:0] total;

        // stage 1: xor + popcount of each 64-bit slice (7 bits each)
        for (int i = 0; i < NUM_SLICES; i++) begin
            slice_count[i] <= $countones(sample_chunk[64*i +: 64] ^ class_chunk[64*i +: 64]);
        end

        // stage 2: sum slices 2 at a time (8 bits each)
        for (int i = 0; i < NUM_PAIRS; i++) begin
            pair_sum[i] <= slice_count[2*i] + slice_count[2*i + 1];
        end
    
        // stage 3: add pair sums together to get popcount of one chunk (POP_W bits)
        total = '0;
        for (int i = 0; i < NUM_PAIRS; i++) begin
            total += pair_sum[i];
        end
        
        distance <= total;
    end

    // process 2: delay valid, last and class index by LATENCY cycles
    logic [LATENCY-1:0] valid_int_r;
    logic [LATENCY-1:0] last_int_r;
    logic [CLASS_W-1:0] index_int_r [LATENCY];

    always_ff @(posedge clk) begin
        if (rst) begin
            valid_int_r <= '0;
            last_int_r <= '0;
        end
        else begin
            // shift registers for valid_out and last_out
            valid_int_r <= {valid_int_r[LATENCY-2:0], valid_in};
            last_int_r <= {last_int_r[LATENCY-2:0], valid_in & last_in};
        end
        // shift register for class_index_out
        index_int_r[0] <= class_index_in;
        for (int i = 1; i < LATENCY; i++) begin
            index_int_r[i] <= index_int_r[i-1];
        end
    end

    // outputs = inputs from LATENCY cycles ago, so they line up with distance
    assign valid_out        = valid_int_r[LATENCY-1];
    assign last_out         = last_int_r[LATENCY-1];
    assign class_index_out  = index_int_r[LATENCY-1];

endmodule
