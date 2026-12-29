`timescale 1ns/1ps
// sync2 - two-flop synchroniser into the clock domain of `clk`.
//
// Use for a single-bit level, or for a bus that changes one bit at a time
// (gray code).  Never use it for a multi-bit binary value.
//
// The input must come from a flop of another clock domain.  No logic between
// that flop and `d`, otherwise glitches can be captured.
//
// Simulation only: define SIM_META to model metastability.  If `d` changed less
// than META_NS before the capturing clock edge, the first flop resolves to a
// random value instead of the new one.  A crossing that is not built from
// sync2 (or from pulse_xing, which contains it) is not affected, which is why
// sim/video/cdc_lint.py exists as well.

module sync2 #(
    parameter W = 1
) (
    input  wire         clk,
    input  wire [W-1:0] d,
    output wire [W-1:0] q
);
    reg [W-1:0] s1;
    reg [W-1:0] s2;

`ifdef SIM_META
    localparam real META_NS = 0.4;
    real t_chg;
    initial t_chg = -1000.0;
    always @(d) t_chg = $realtime;
    always @(posedge clk) begin
        if (($realtime - t_chg) < META_NS)
            s1 <= $random;
        else
            s1 <= d;
        s2 <= s1;
    end
`else
    always @(posedge clk) begin
        s1 <= d;
        s2 <= s1;
    end
`endif

    assign q = s2;
endmodule
