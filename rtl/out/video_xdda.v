// video_xdda - horizontal source-address generator for video_out.
//
// Produces rd_addr = cfg_src_x + floor(c * h_step) (11 bits, wrapping) for
// output column c = 0, 1, 2 ... of the picture window, one address per clock,
// with no multiplier: a 4.12 fixed-point accumulator stepped once per pixel.
//
// The accumulator is split into a 12-bit fraction and an 11-bit integer part.
// The carry out of the fraction is registered and added to the integer part one
// clock later, so no carry chain is longer than 12 bits. The integer register
// therefore lags the fraction by one pixel; it is initialised to
// (src_x - step_int) so that its first update lands on src_x.
//
// Timing (clocks):  init (stage-1 pulse at p = win_x) loads the registers; en
// (window flag, high for p = win_x .. ) steps them. rd_addr for the pixel at
// position p is valid in the clock p+3, i.e. one clock after the first clock in
// which en is high for that pixel.
module video_xdda (
    input  wire        clk,
    input  wire        rst,
    input  wire        cfg_ld,
    input  wire [10:0] cfg_src_x,
    input  wire [15:0] cfg_h_step,
    input  wire        init,
    input  wire        en,
    output wire [10:0] rd_addr
);
    reg [10:0] c_sx;
    reg [15:0] c_hs;
    reg [10:0] k_pre;                 // src_x - integer part of the step
    always @(posedge clk) if (cfg_ld) begin
        c_sx  <= cfg_src_x;
        c_hs  <= cfg_h_step;
        k_pre <= c_sx - {7'd0, c_hs[15:12]};
    end

    reg [11:0] lo;
    reg        cy;
    reg [10:0] hi;
    always @(posedge clk) begin
        if (rst) begin
            lo <= 12'd0;
            cy <= 1'b0;
            hi <= 11'd0;
        end else if (init) begin
            lo <= 12'd0;
            cy <= 1'b0;
            hi <= k_pre;
        end else if (en) begin
            {cy, lo} <= {1'b0, lo} + {1'b0, c_hs[11:0]};
            hi       <= hi + {7'd0, c_hs[15:12]} + {10'd0, cy};
        end
    end

    assign rd_addr = hi;

endmodule
