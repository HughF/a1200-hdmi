`timescale 1ns/1ps
// dp_ram_dc - simple dual-port RAM, one write clock and one read clock.
//
// Plain inferred template: synchronous write on clk_w, synchronous read on
// clk_r, output register is the RAM's own.  rdata is valid one clk_r cycle after
// raddr.  Reading the address being written in the same cycle is undefined.
// Maps to block RAM on Gowin and other FPGAs.

module dp_ram_dc #(
    parameter AW = 11,
    parameter DW = 24
) (
    input  wire          clk_w,
    input  wire          we,
    input  wire [AW-1:0] waddr,
    input  wire [DW-1:0] wdata,
    input  wire          clk_r,
    input  wire [AW-1:0] raddr,
    output reg  [DW-1:0] rdata
);
    reg [DW-1:0] mem [0:(1<<AW)-1];

    always @(posedge clk_w)
        if (we)
            mem[waddr] <= wdata;

    always @(posedge clk_r)
        rdata <= mem[raddr];
endmodule
