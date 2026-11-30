// Unit test of rtl/rf_top_fpga.v: write-first, two independent read ports, no write when w_ena=0.
`timescale 1ns/1ps
module tb_rf;
    reg clk = 0; always #5 clk = ~clk;
    reg [31:0] w_data; reg [4:0] w_addr, ra_addr, rb_addr; reg w_ena;
    wire [31:0] ra_data, rb_data;
    rf_top dut (.w_data(w_data), .w_addr(w_addr), .w_ena(w_ena), .ra_addr(ra_addr), .rb_addr(rb_addr),
                .ra_data(ra_data), .rb_data(rb_data), .clk(clk));
    integer errs = 0;
    task chk(input [31:0] a, input [31:0] b, input [8*24-1:0] what);
        begin
            if (ra_data !== a || rb_data !== b) begin
                errs = errs + 1;
                $display("FAIL %0s: ra=%h (want %h) rb=%h (want %h)", what, ra_data, a, rb_data, b);
            end
        end
    endtask
    task step(input [31:0] d, input [4:0] wa, input we, input [4:0] ra, input [4:0] rb);
        begin
            w_data = d; w_addr = wa; w_ena = we; ra_addr = ra; rb_addr = rb;
            @(posedge clk); #1;
        end
    endtask
    integer i;
    initial begin
        // fill 32 words with distinct values
        for (i = 0; i < 32; i = i + 1) step(32'hA5000000 + i * 32'h101, i, 1, 0, 0);
        // two independent read ports
        step(0, 0, 0, 5, 9);   chk(32'hA5000000 + 5 * 32'h101, 32'hA5000000 + 9 * 32'h101, "two ports");
        step(0, 0, 0, 31, 0);  chk(32'hA5000000 + 31 * 32'h101, 32'hA5000000, "two ports b");
        // write-first on port a only, on port b only, on both
        step(32'h11111111, 7, 1, 7, 8);   chk(32'h11111111, 32'hA5000000 + 8 * 32'h101, "write-first A");
        step(32'h22222222, 7, 1, 8, 7);   chk(32'hA5000000 + 8 * 32'h101, 32'h22222222, "write-first B");
        step(32'h33333333, 7, 1, 7, 7);   chk(32'h33333333, 32'h33333333, "write-first both");
        // the read of the old word on a non-colliding address is not disturbed
        step(32'h44444444, 12, 1, 7, 13); chk(32'h33333333, 32'hA5000000 + 13 * 32'h101, "no collision");
        // w_ena = 0: the address matches but nothing is written, old data returned
        step(32'hDEADBEEF, 7, 0, 7, 7);   chk(32'h33333333, 32'h33333333, "no write when !w_ena");
        step(0, 0, 0, 12, 7);             chk(32'h44444444, 32'h33333333, "write did not land");
        // a held read address sees later writes (sync read: new value after the next edge)
        step(32'h55555555, 3, 1, 3, 3);   chk(32'h55555555, 32'h55555555, "same edge");
        step(32'h66666666, 3, 1, 3, 3);   chk(32'h66666666, 32'h66666666, "rewrite");
        if (errs == 0) $display("tb_rf PASS"); else $display("tb_rf FAIL errs=%0d", errs);
        $finish;
    end
endmodule
