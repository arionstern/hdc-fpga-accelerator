module hdc_control
    import hdc_pkg::*;
(
    // inputs
    input logic                             clk,
    input logic                             rst,
    input logic                             go,
    input logic [LEVEL_W-1:0]               q_f,
    input logic                             result_valid,

    // outputs to memory modules
    output logic [FEATURE_W-1:0]            feat_raddr,
    output logic [FEATURE_W+CHUNK_W-1:0]    id_raddr,
    output logic [LEVEL_W+CHUNK_W-1:0]      level_raddr,
    output logic [CLASS_W+CHUNK_W-1:0]      class_raddr,

    // outputs to submodules
    output logic                            bundler_clear,
    output logic                            bundler_valid,
    output logic                            hold_en,

    // outputs to hamming_unit and distance_argmin
    output logic                            ham_valid,
    output logic [CLASS_W-1:0]              ham_class_idx,
    output logic                            ham_last, 
    output logic                            argmin_clear,

    // outputs to top-level
    output logic                            busy,
    output logic                            done,
    output logic [31:0]                     cycle_count
);

    // states
    typedef enum logic [2:0] {
        IDLE, CLEAR, ENCODE, DRAIN, CAPTURE, CLASSIFY, WAIT_RESULT, DONE
    } state_t;
    state_t state_r, next_state;

    // registers
    logic [CHUNK_W-1:0] c_r, next_c;
    logic [FEATURE_W-1:0] f_r, next_f;
    logic [CLASS_W-1:0] k_r, next_k;
    logic [1:0] drain_count_r, next_drain_count;
    logic [31:0] next_cycle_count;

    // pipeline delay registers
    logic [FEATURE_W-1:0] f_d1;
    logic enc_valid_d1, enc_valid_d2;
    logic cls_valid_d1, last_d1;
    logic [CLASS_W-1:0] k_d1;

    // process 1: registers
    always_ff @(posedge clk) begin
        if (rst) begin
            state_r       <= IDLE;
            c_r           <= '0;
            f_r           <= '0;
            k_r           <= '0;
            drain_count_r <= '0;
            cycle_count   <= '0;
        end
        else begin
            state_r       <= next_state;
            c_r           <= next_c;
            f_r           <= next_f;
            k_r           <= next_k;
            drain_count_r <= next_drain_count;
            cycle_count   <= next_cycle_count;
        end
    end

    // process 2: pipeline delay registers
    always_ff @(posedge clk) begin
        if (rst) begin
            f_d1         <= '0;
            enc_valid_d1 <= 1'b0;
            enc_valid_d2 <= 1'b0;
            cls_valid_d1 <= 1'b0;
            k_d1         <= '0;
            last_d1      <= 1'b0;
        end
        else begin
            f_d1         <= f_r;
            enc_valid_d1 <= (state_r == ENCODE);
            enc_valid_d2 <= enc_valid_d1;
            cls_valid_d1 <= (state_r == CLASSIFY);
            k_d1         <= k_r;
            last_d1      <= (state_r == CLASSIFY) &&
                            (k_r == CLASS_W'(CLASSES - 1)) &&
                            (c_r == CHUNK_W'(CHUNKS - 1));
        end
    end

    // process 3: next-state logic and outputs
    always_comb begin
        // defaults: hold current values (prevent latches)
        next_state = state_r;
        next_c = c_r;
        next_f = f_r;
        next_k = k_r;
        next_drain_count = drain_count_r;
        next_cycle_count = cycle_count;

        feat_raddr = f_r;
        id_raddr = {f_d1, c_r};
        level_raddr = {q_f, c_r};
        class_raddr = {k_r, c_r};

        bundler_clear = (state_r == CLEAR);
        bundler_valid = enc_valid_d2;
        hold_en = (state_r == CAPTURE);

        ham_valid = cls_valid_d1;
        ham_class_idx = k_d1;
        ham_last = last_d1;

        argmin_clear = go && ((state_r == IDLE) || (state_r == DONE));
        busy = ((state_r != IDLE) && (state_r != DONE)) ||
               (((state_r == IDLE) || (state_r == DONE)) && go);
        done = (state_r == DONE);

        case (state_r)
            IDLE: begin
                if (go) begin
                    next_c           = '0;
                    next_state       = CLEAR;
                    next_cycle_count = 32'd1;
                end
            end

            CLEAR: begin
                next_f = '0;
                next_state = ENCODE;
            end

            ENCODE: begin
                if (f_r == FEATURE_W'(FEATURES - 1)) begin
                    next_drain_count = '0;
                    next_state = DRAIN;
                end
                else begin
                    next_f = f_r + 1'b1;
                end
            end

            DRAIN: begin
                if (drain_count_r == 2'd1) begin
                    next_drain_count = '0;
                    next_state = CAPTURE;
                end
                else begin
                    next_drain_count = drain_count_r + 1'b1;
                end
            end

            CAPTURE: begin
                next_k = '0;
                next_state = CLASSIFY;
            end

            CLASSIFY: begin
                if (k_r == CLASS_W'(CLASSES - 1)) begin
                    if (c_r == CHUNK_W'(CHUNKS - 1)) begin
                        next_state = WAIT_RESULT;
                    end
                    else begin
                        next_c = c_r + 1'b1;
                        next_state = CLEAR;
                    end
                end
                else begin
                    next_k = k_r + 1'b1;
                end
            end

            WAIT_RESULT: begin
                if (result_valid) next_state = DONE;
            end

            DONE: begin
                if (go) begin
                    next_c           = '0;
                    next_state       = CLEAR;
                    next_cycle_count = 32'd1;
                end
            end

            default: next_state = IDLE;
        endcase

        if ((state_r != IDLE) && (state_r != DONE)) begin
            next_cycle_count = cycle_count + 1'b1;
        end
    end
endmodule
