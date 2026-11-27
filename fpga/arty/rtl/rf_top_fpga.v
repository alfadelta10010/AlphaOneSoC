// FPGA stand-in for the sky130 RF macro (src/rf_top.v): 32 x 32, one write port, two synchronous
// read ports, WRITE-FIRST as the macro's own model is (a read of the word written on the same edge
// returns the new data). No reset, no init. Same ports as src/rf_top.v without GL_TEST.
// Vivado is expected to infer distributed RAM (RAM32M) plus the bypass mux.
module rf_top (
    input  wire [31:0] w_data,
    input  wire [4:0]  w_addr,
    input  wire        w_ena,
    input  wire [4:0]  ra_addr,
    input  wire [4:0]  rb_addr,
    output reg  [31:0] ra_data,
    output reg  [31:0] rb_data,
    input  wire        clk
);
    (* ram_style = "distributed" *) reg [31:0] mem [0:31];
    always @(posedge clk) begin
        if (w_ena) mem[w_addr] <= w_data;
        ra_data <= (w_ena && w_addr == ra_addr) ? w_data : mem[ra_addr];
        rb_data <= (w_ena && w_addr == rb_addr) ? w_data : mem[rb_addr];
    end
endmodule
