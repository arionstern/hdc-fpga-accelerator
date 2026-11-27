module bundler
    import hdc_pkg::*;

(
    input logic                     clk,
    input logic                     rst,
    input logic                     clear,
    input logic                     valid_in,
    input logic [W-1:0]             id_chunk,
    input logic [W-1:0]             level_chunk,

    output logic [W-1:0]            sample_chunk
);

    // 512 counters, one for each bit in the chunk
    logic [COUNTER_W-1:0] bit_count [W];

    // process 1: counters
    always_ff @(posedge clk) begin
        if (rst || clear) begin
            for (int i = 0; i < W; i++) begin
                bit_count[i] <= COUNTER_W'(PRELOAD);    // preload to 203, so that the majority bit is bit 9
            end
        end
        else if (valid_in) begin
            for (int i = 0; i < W; i++) begin
                // increment the counter if the bits differ
                if (id_chunk[i] ^ level_chunk[i]) begin
                    bit_count[i] <= bit_count[i] + 1'b1;
                end
            end
        end
    end

    // process 2: sample chunk
    always_comb begin
        for (int i = 0; i < W; i++) begin
            sample_chunk[i] = bit_count[i][COUNTER_W-1];    // the majority bit is the MSB of the counter
        end
    end

endmodule
