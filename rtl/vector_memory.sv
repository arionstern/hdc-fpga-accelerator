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
    (* ram_style = RAM_STYLE *) logic [WIDTH-1:0] memory [DEPTH];

    // process 1: write and read memory
    always_ff @(posedge clk) begin
        if (w_en) begin
            memory[w_addr] <= w_data;
        end
        r_data <= memory[r_addr];
    end
endmodule
