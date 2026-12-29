`timescale 1ns/1ps
// rst_sync - brings a reset that is not synchronous to `clk` into that domain.
//
// rst_out goes high as soon as rst_in does, with or without a clock, and goes
// low two clock edges of `clk` after rst_in goes low.

module rst_sync (
    input  wire clk,
    input  wire rst_in,
    output wire rst_out
);
    reg [1:0] q;
    // Asserts at once, without a clock: the pixel clock does not run until the
    // Si5351 has been programmed, and its domain must still come up reset.
    // Releases two clock edges after rst_in goes low.
    always @(posedge clk or posedge rst_in)
        if (rst_in) q <= 2'b11;
        else        q <= {q[0], 1'b0};
    assign rst_out = q[1];
endmodule
