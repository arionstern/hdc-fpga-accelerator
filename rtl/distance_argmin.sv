module distance_argmin
    import hdc_pkg::*;    
(
    input logic                     clk,
    input logic                     rst,
    input logic                     clear,
    input logic                     valid_in,
    input logic [POP_W-1:0]         distance_in,
    input logic [CLASS_W-1:0]       class_index,
    input logic                     last,

    output logic [CLASS_W-1:0]      class_out,
    output logic [DISTANCE_W-1:0]   distance_out,
    output logic                    result_valid
);

    // states
    typedef enum logic [1:0] {ACCUMULATE, SEARCH, DONE} state_t;
    state_t state_r, next_state;

    // registers
    logic [DISTANCE_W-1:0] dist_r [CLASSES], next_dist [CLASSES];
    logic [CLASS_W-1:0]    class_r, next_class;
    logic [DISTANCE_W-1:0] best_dist_r, next_best_dist;
    logic [CLASS_W-1:0]    best_index_r, next_best_index;
    logic                  result_valid_r, next_result_valid;

    // process 1: registers
    always_ff @(posedge clk) begin
        if (rst) begin
            for (int i = 0; i < CLASSES; i++) dist_r[i] <= '0;
            class_r        <= '0;
            best_dist_r    <= '0;
            best_index_r   <= '0;
            result_valid_r <= '0;
            state_r        <= ACCUMULATE;
        end else begin
            dist_r         <= next_dist;
            class_r        <= next_class;
            best_dist_r    <= next_best_dist;
            best_index_r   <= next_best_index;
            result_valid_r <= next_result_valid;
            state_r        <= next_state;
        end
    end

    // process 2: next-state logic
    always_comb begin
        // defaults: keep current values (prevent latches)
        next_state        = state_r;
        next_dist         = dist_r;
        next_class        = class_r;
        next_best_dist    = best_dist_r;
        next_best_index   = best_index_r;
        next_result_valid = result_valid_r;

        if (clear) begin
            // new sample: zero the accumulators and start over
            for (int i = 0; i < CLASSES; i++) next_dist[i] = '0;
            next_state = ACCUMULATE;
            next_result_valid = 1'b0;
        end
        else begin
            case (state_r)
                ACCUMULATE: begin
                    // add each chunk's distance to its class until the last one arrives
                    if (valid_in) begin
                        next_dist[class_index] = dist_r[class_index] + distance_in;
                        if (last) begin
                            next_class = '0;
                            next_best_dist = '1;
                            next_state = SEARCH;
                        end
                    end
                end

                SEARCH: begin
                    // compare one class per cycle (<)
                    if (dist_r[class_r] < best_dist_r) begin
                        next_best_dist = dist_r[class_r];
                        next_best_index = class_r;
                    end

                    if (class_r == CLASS_W'(CLASSES-1)) begin
                        next_result_valid = 1'b1;
                        next_state = DONE;
                    end
                    else begin
                        next_class = class_r + 1'b1;
                    end
                end

                DONE: begin
                    // hold the result until the next clear
                    next_result_valid = 1'b1;
                end

                // default to accumulate state
                default: next_state = ACCUMULATE;

            endcase
        end
    end

    assign class_out = best_index_r;
    assign distance_out = best_dist_r;
    assign result_valid = result_valid_r;

endmodule
