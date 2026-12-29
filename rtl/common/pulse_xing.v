`timescale 1ns/1ps
// pulse_xing - carries a one-clock pulse from clk_s to clk_d.
//
// Source: the pulse toggles a flop.  Destination: the toggle goes through
// sync2, and an edge detector turns each toggle back into one pulse.
// Latency: 3 to 4 clk_d cycles after the source edge.  pulse_d is a flop output.
//
// Rules for the user:
//  * Pulses at the source must be at least 4 clk_d cycles apart (counted in
//    destination time), or toggles are lost.  In framestore every pulse is
//    followed by a transfer that takes thousands of cycles.
//  * Any data that goes with the pulse must be stable in the source domain
//    before the pulse and until the destination has used it.  It is then safe
//    to read in the destination domain when pulse_d is high.
//  * No pulses during reset, or in the first 4 cycles of either clock after
//    reset ends.  While rst_d is high the edge detector follows the toggle, so
//    a toggle left over from before the reset cannot make a pulse.

module pulse_xing (
    input  wire clk_s,
    input  wire rst_s,
    input  wire pulse_s,
    input  wire clk_d,
    input  wire rst_d,
    output reg  pulse_d
);
    reg  tgl_s;
    wire tgl_d;
    reg  tgl_prev_d;

    always @(posedge clk_s) begin
        if (rst_s)
            tgl_s <= 1'b0;
        else if (pulse_s)
            tgl_s <= ~tgl_s;
    end

    sync2 #(.W(1)) u_sync (.clk(clk_d), .d(tgl_s), .q(tgl_d));

    always @(posedge clk_d) begin
        tgl_prev_d <= tgl_d;
        if (rst_d)
            pulse_d <= 1'b0;
        else
            pulse_d <= tgl_d ^ tgl_prev_d;
    end
endmodule
