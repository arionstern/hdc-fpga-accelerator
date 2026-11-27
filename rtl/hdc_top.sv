module hdc_top
    import hdc_pkg::*;
(
    input logic                         clk,
    input logic                         rst,
    input logic                         go,
    input logic                         load_en,
    input logic [1:0]                   load_sel,
    input logic [FEATURE_W+CHUNK_W-1:0] load_addr,
    input logic [W-1:0]                 load_data,

    output logic                        done,
    output logic                        busy,
    output logic [CLASS_W-1:0]          class_out,
    output logic [DISTANCE_W-1:0]       distance_out,
    output logic [31:0]                 cycle_count
);

    // local parameters
    localparam int ID_ADDR_W = FEATURE_W + CHUNK_W;
    localparam int LEVEL_ADDR_W = LEVEL_W + CHUNK_W;
    localparam int CLASS_ADDR_W = CLASS_W + CHUNK_W;

    // internal signals
    logic [LEVEL_W-1:0] q_f;
    logic [W-1:0] id_chunk, level_chunk, class_chunk;
    logic [W-1:0] sample_chunk, hold_r;

    // control signals
    logic [FEATURE_W-1:0] feat_raddr;
    logic [ID_ADDR_W-1:0] id_raddr;
    logic [LEVEL_ADDR_W-1:0] level_raddr;
    logic [CLASS_ADDR_W-1:0] class_raddr;

    logic bundler_clear, bundler_valid, hold_en;
    logic ham_valid, ham_last, argmin_clear;
    logic [CLASS_W-1:0] ham_class_idx;
    logic hamming_valid_out, hamming_last_out;
    logic [CLASS_W-1:0] hamming_class_idx_out;
    logic [POP_W-1:0] hamming_distance;
    logic result_valid;

    // vector memory 1: feature buffer
    vector_memory #(
        .DEPTH(FEATURES),
        .WIDTH(LEVEL_W),
        .ADDR_W(FEATURE_W),
        .RAM_STYLE("distributed")
    ) feature_buf (
        .clk(clk),
        .w_en(load_en && (load_sel == 2'd0)),
        .w_addr(load_addr[FEATURE_W-1:0]),
        .w_data(load_data[LEVEL_W-1:0]),
        .r_addr(feat_raddr),
        .r_data(q_f)
    );

    // vector memory 2: id buffer
    vector_memory #(
        .DEPTH(FEATURES * CHUNKS),
        .WIDTH(W),
        .ADDR_W(ID_ADDR_W),
        .RAM_STYLE("ultra")
    ) id_mem (
        .clk(clk),
        .w_en(load_en && (load_sel == 2'd1)),
        .w_addr(load_addr[ID_ADDR_W-1:0]),
        .w_data(load_data),
        .r_addr(id_raddr),
        .r_data(id_chunk)
    );

    // vector memory 3: level buffer
    vector_memory #(
        .DEPTH(LEVELS * CHUNKS),
        .WIDTH(W),
        .ADDR_W(LEVEL_ADDR_W),
        .RAM_STYLE("block")
    ) level_mem (
        .clk(clk),
        .w_en(load_en && (load_sel == 2'd2)),
        .w_addr(load_addr[LEVEL_ADDR_W-1:0]),
        .w_data(load_data),
        .r_addr(level_raddr),
        .r_data(level_chunk)
    );

    // vector memory 4: class buffer
    vector_memory #(
        .DEPTH(CLASSES * CHUNKS),
        .WIDTH(W),
        .ADDR_W(CLASS_ADDR_W),
        .RAM_STYLE("block")
    ) class_mem (
        .clk(clk),
        .w_en(load_en && (load_sel == 2'd3)),
        .w_addr(load_addr[CLASS_ADDR_W-1:0]),
        .w_data(load_data),
        .r_addr(class_raddr),
        .r_data(class_chunk)
    );

    // bundler
    bundler bundler_inst (
        .clk(clk),
        .rst(rst),
        .clear(bundler_clear),
        .valid_in(bundler_valid),
        .id_chunk(id_chunk),
        .level_chunk(level_chunk),
        .sample_chunk(sample_chunk)
    );

    // hold register
    always_ff @(posedge clk) begin
        if (hold_en) hold_r <= sample_chunk;
    end

    // hamming unit
    hamming_unit hamming_unit_inst (
        .clk(clk),
        .rst(rst),
        .valid_in(ham_valid),
        .sample_chunk(hold_r),
        .class_chunk(class_chunk),
        .class_index_in(ham_class_idx),
        .last_in(ham_last),
        .valid_out(hamming_valid_out),
        .distance(hamming_distance),
        .class_index_out(hamming_class_idx_out),
        .last_out(hamming_last_out)
    );

    // distance argmin unit
    distance_argmin distance_argmin_inst (
        .clk(clk),
        .rst(rst),
        .clear(argmin_clear),
        .valid_in(hamming_valid_out),
        .distance_in(hamming_distance),
        .class_index(hamming_class_idx_out),
        .last(hamming_last_out),
        .class_out(class_out),
        .distance_out(distance_out),
        .result_valid(result_valid)
    );

    // control FSM
    hdc_control hdc_control_inst (
        .clk(clk),
        .rst(rst),
        .go(go),
        .q_f(q_f),
        .result_valid(result_valid),
        .feat_raddr(feat_raddr),
        .id_raddr(id_raddr),
        .level_raddr(level_raddr),
        .class_raddr(class_raddr),
        .bundler_clear(bundler_clear),
        .bundler_valid(bundler_valid),
        .hold_en(hold_en),
        .ham_valid(ham_valid),
        .ham_class_idx(ham_class_idx),
        .ham_last(ham_last),
        .argmin_clear(argmin_clear),
        .busy(busy),
        .done(done),
        .cycle_count(cycle_count)
    );

endmodule
