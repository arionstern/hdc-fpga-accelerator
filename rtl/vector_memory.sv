module vector_memory
    import hdc_pkg::*;
#(
    parameter int DEPTH = 256,
    parameter int WIDTH = W,
    parameter int ADDR_W = $clog2(DEPTH),
    parameter string RAM_STYLE = "block"
)(
    input logic                     clk,
    input logic                     w_en,
    input logic [ADDR_W-1:0]        w_addr,
    input logic [WIDTH-1:0]         w_data,
    input logic [ADDR_W-1:0]        r_addr,

    output logic [WIDTH-1:0]        r_data
);

    // memory array 
        // ram_style must be a literal string in Vivado, so select it with generate-if
    generate
        if (RAM_STYLE == "ultra") begin : g_uram
            (* ram_style = "ultra" *) logic [WIDTH-1:0] memory [0:DEPTH-1];
            always_ff @(posedge clk) begin
                if (w_en) memory[w_addr] <= w_data;
                r_data <= memory[r_addr];
            end
        end else if (RAM_STYLE == "distributed") begin : g_lutram
            (* ram_style = "distributed" *) logic [WIDTH-1:0] memory [0:DEPTH-1];
            always_ff @(posedge clk) begin
                if (w_en) memory[w_addr] <= w_data;
                r_data <= memory[r_addr];
            end
        end else begin : g_bram
            (* ram_style = "block" *) logic [WIDTH-1:0] memory [0:DEPTH-1];
            always_ff @(posedge clk) begin
                if (w_en) memory[w_addr] <= w_data;
                r_data <= memory[r_addr];
            end
        end
    endgenerate
endmodule
