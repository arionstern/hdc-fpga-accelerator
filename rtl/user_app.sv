module user_app
    import hdc_pkg::*;
(
    input  logic        clk,
    input  logic        rst,
    input  logic        mmap_wr_en,
    input  logic [17:0] mmap_wr_addr,
    input  logic [31:0] mmap_wr_data,
    input  logic        mmap_rd_en,
    input  logic [17:0] mmap_rd_addr,
    output logic [31:0] mmap_rd_data
);

    // register map (word addresses)
    localparam logic [17:0] FEAT_BASE   = 18'h00000;  // + f, f < 617
    localparam logic [17:0] STAGE_BASE  = 18'h01000;  // + j, j < 16
    localparam logic [17:0] LOAD_SEL_A  = 18'h02000;
    localparam logic [17:0] LOAD_ADDR_A = 18'h02001;
    localparam logic [17:0] COMMIT_A    = 18'h02002;
    localparam logic [17:0] GO_A        = 18'h3FFFD;
    localparam logic [17:0] CYCLES_A    = 18'h3FFFE;
    localparam logic [17:0] STATUS_A    = 18'h3FFFF;
    localparam int ADDR_W = FEATURE_W + CHUNK_W;
    localparam int LANES  = W / 32;
    localparam logic [17:0] PACK_BASE = 18'h00400;    // PACK_BASE = 0x400 and the last address is 0x44D
    localparam int PACK_WORDS = (FEATURES + 7) / 8;   // 617 / 8 = 78 writes of 8 features each, 78 = 0x4D

    // registers
    logic go_r;
    logic [1:0] load_sel_r;
    logic [FEATURE_W+CHUNK_W-1:0] load_addr_r;
    logic [W-1:0] stage_r;
    logic load_en_r;
    logic [1:0] load_sel_out_r;
    logic [FEATURE_W+CHUNK_W-1:0] load_addr_out_r;
    logic [W-1:0] load_data_out_r;
    logic [31:0] rd_data_r;
    logic [31:0] unpack_word;
    logic [FEATURE_W-1:0] unpack_addr;
    logic [3:0] unpack_count;
    logic go_pending;
    logic [17:0] pack_off;
    assign pack_off = mmap_wr_addr - PACK_BASE;
    logic overrun;

    // hdc_top outputs
    logic done, busy;
    logic [CLASS_W-1:0] class_out;
    logic [DISTANCE_W-1:0] distance_out;
    logic [31:0] cycle_count;

    // process 1: writes
    always_ff @(posedge clk) begin
        if (rst) begin
            go_r <= 1'b0;
            load_en_r <= 1'b0;
            load_sel_r <= 2'b0;
            load_addr_r <= {ADDR_W{1'b0}};
            unpack_count <= 4'b0;
            go_pending <= 1'b0;
            overrun <= 1'b0;
        end
        else begin
            go_r <= 1'b0;
            load_en_r <= 1'b0;
            if (unpack_count != 0) begin              
                // write one unpacked level per cycle into the feature buffer
                load_en_r       <= 1'b1;
                load_sel_out_r  <= 2'd0;
                load_addr_out_r <= ADDR_W'(unpack_addr);
                load_data_out_r <= W'(unpack_word[LEVEL_W-1:0]);
                unpack_word     <= unpack_word >> LEVEL_W;
                unpack_addr     <= unpack_addr + 1'b1;
                // stop after the last feature (word 77 holds only one level)
                unpack_count    <= (unpack_addr == FEATURE_W'(FEATURES-1)) ? 4'd0
                                                                           : unpack_count - 1'b1;
            end
            else if (go_pending) begin
                // GO arrived mid-unpack: launch now that the feature buffer is complete
                go_r       <= 1'b1;
                go_pending <= 1'b0;
            end
            if (mmap_wr_en) begin
                if (mmap_wr_addr < 18'(FEATURES)) begin
                    // feature window: level index straight into the feature buffer
                    load_en_r       <= 1'b1;
                    load_sel_out_r  <= 2'd0;
                    load_addr_out_r <= ADDR_W'(mmap_wr_addr);
                    load_data_out_r <= W'(mmap_wr_data[LEVEL_W-1:0]);
                end
                else if (mmap_wr_addr >= STAGE_BASE &&
                         mmap_wr_addr <  STAGE_BASE + 18'(LANES)) begin
                    // one 32-bit lane of the 512-bit staging word
                    stage_r[32*mmap_wr_addr[3:0] +: 32] <= mmap_wr_data;
                end
                else if (mmap_wr_addr == LOAD_SEL_A) begin
                    load_sel_r <= mmap_wr_data[1:0];
                end
                else if (mmap_wr_addr == LOAD_ADDR_A) begin
                    load_addr_r <= mmap_wr_data[ADDR_W-1:0];
                end
                else if (mmap_wr_addr == COMMIT_A) begin
                    // write the staging word, then advance to the next chunk
                    load_en_r       <= 1'b1;
                    load_sel_out_r  <= load_sel_r;
                    load_addr_out_r <= load_addr_r;
                    load_data_out_r <= stage_r;
                    load_addr_r     <= load_addr_r + 1'b1;
                end
                else if (mmap_wr_addr == GO_A) begin
                    if (unpack_count == 0) begin
                        go_r <= mmap_wr_data[0];
                    end
                    else begin
                        go_pending <= mmap_wr_data[0];
                    end
                end
                else if (mmap_wr_addr >= PACK_BASE && mmap_wr_addr < PACK_BASE + 18'(PACK_WORDS)) begin
                    // previous word not finished
                    if (unpack_count > 4'd1) begin
                        overrun <= 1'b1;
                    end  
                    // unpack 8 features from the 32-bit word and write them to the feature buffer
                    unpack_word <= mmap_wr_data;
                    unpack_addr <= {pack_off[6:0], 3'b000};
                    unpack_count <= 4'd8;
                end
            end
        end
    end

    // process 2: reads
    always_ff @(posedge clk) begin
        if (rst) begin
            rd_data_r <= 32'b0;
        end
        else begin
            if (mmap_rd_en) begin
                case (mmap_rd_addr)
                    STATUS_A: begin
                        rd_data_r <= {2'b0, distance_out, 3'b0, class_out, 5'b0, overrun, busy, done & ~go_r & ~go_pending};
                    end
                    CYCLES_A: begin
                        rd_data_r <= cycle_count;
                    end
                    default: begin
                        rd_data_r <= 32'b0;
                    end
                endcase
            end
        end
    end

    assign mmap_rd_data = rd_data_r;

    // hdc_top instance: go = go_r, load_* = the *_out_r registers
    hdc_top u_hdc_top (
        .clk (clk),
        .rst (rst),
        .go (go_r),
        .load_en (load_en_r),
        .load_sel (load_sel_out_r),
        .load_addr (load_addr_out_r),
        .load_data (load_data_out_r),
        .done (done),
        .busy (busy),
        .class_out (class_out),
        .distance_out (distance_out),
        .cycle_count (cycle_count)
    );

endmodule
