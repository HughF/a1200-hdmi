`timescale 1ns/1ps
// lisa_capture - turns Lisa's digital video, the beam position and the capture
// window settings into line/pixel strobes for the frame store.
//
// Contract: docs/GATEWARE.md, section "lisa_capture".  Everything is clk28.
//
// Which pixel is which
//   Pixel i of a line is the value of rgb_i/blank_i in the clock cycle in which
//   hcnt == cfg_h_start + i, for i = 0 .. cfg_h_width-1 (one pixel per clk28
//   cycle, no gaps).  The inputs are used as they come, so any I/O delay is
//   absorbed by cfg_h_start.
//
// Which line is which
//   A line is captured when vcnt is in cfg_v_start .. cfg_v_start+cfg_v_rows-1
//   (checked at the cycle hcnt == cfg_h_start, so vcnt may change at line_stb or
//   up to that point).  row = vcnt - cfg_v_start.
//     non-interlaced : wr_line = 2*row
//     interlaced     : wr_line = 2*row + field
//   field = 0 for the long frame (cur_long = 1), field = 1 for the short frame,
//   inverted by cfg_field_swap.  (Assumption: the long frame carries the upper
//   field; cfg_field_swap exists because that has not been measured.)
//   The same cfg_v_start is used for both fields.  cfg_v_rows must be <= 512.
//
// What is latched when
//   interlaced, cur_long, cfg_force_prog, cfg_field_swap, cfg_v_start and
//   cfg_v_rows are taken at frame_stb and used for the whole frame.  They are
//   taken a second time one cycle later, so that it does not matter whether the
//   source updates them at frame_stb or one cycle after it.  Changes after that
//   are ignored until the next frame_stb.  cfg_h_start and cfg_h_width are read
//   when the line's window starts.  `locked` is checked when the window starts;
//   a line that has started is always completed.
//
// Output timing (cycle T0 = the cycle where hcnt == cfg_h_start)
//   T0+1   wr_line_stb, wr_line
//   T0+2   wr_px_stb, wr_px for pixel 0, then one pixel per cycle
//   last pixel +1   wr_line_end
// If line_stb arrives while a line is still open (window longer than the line),
// the line is closed early: the pixels already taken are delivered, then
// wr_line_end.  That case is a configuration error; this is how it degrades.
// The framestore needs 64 cycles between wr_line_end and the next wr_line_stb;
// that holds when the line is at least cfg_h_width + 64 cycles long.

module lisa_capture (
    input  wire        clk28,
    input  wire        rst,

    input  wire [23:0] rgb_i,
    input  wire        blank_i,

    input  wire        line_stb,
    input  wire [10:0] hcnt,
    input  wire [9:0]  vcnt,
    input  wire        frame_stb,
    input  wire        interlaced,
    input  wire        cur_long,
    input  wire        locked,

    input  wire [10:0] cfg_h_start,
    input  wire [10:0] cfg_h_width,
    input  wire [9:0]  cfg_v_start,
    input  wire [9:0]  cfg_v_rows,
    input  wire        cfg_field_swap,
    input  wire        cfg_force_prog,

    output reg         wr_line_stb,
    output reg  [9:0]  wr_line,
    output reg         wr_px_stb,
    output reg  [23:0] wr_px,
    output reg         wr_line_end,

    output reg         st_interlaced,
    output reg  [9:0]  st_rows
);

    // ---- per-frame latches ------------------------------------------------
    reg        fr_il;       // frame is treated as interlaced
    reg        fr_fld;      // field index of this frame
    reg  [9:0] fr_vs;       // first captured vcnt
    reg  [9:0] fr_vr;       // captured rows
    reg        relatch;     // one cycle after frame_stb

    wire       il_now  = interlaced & ~cfg_force_prog;
    wire       fld_now = ~cur_long ^ cfg_field_swap;

    // ---- window ------------------------------------------------------------
    reg        armed;       // line_stb seen, window not started yet
    reg        active;      // pixels still to sample after the current one
    reg [10:0] cnt;         // how many

    wire [10:0] vdiff = {1'b0, vcnt} - {1'b0, fr_vs};
    wire        in_v  = ~vdiff[10] & (vdiff[9:0] < fr_vr);
    wire        start = armed & ~line_stb & (hcnt == cfg_h_start) &
                        locked & in_v & (cfg_h_width != 11'd0);
    wire        abort = line_stb & active;
    wire        samp  = start | (active & ~line_stb);
    wire        one_w = (cfg_h_width == 11'd1);

    // ---- output pipeline ---------------------------------------------------
    reg        s1_v;
    reg        s1_last;
    reg [23:0] s1_px;
    reg        end_q;
    reg        ab1;
    reg        ab2;

    always @(posedge clk28) begin
        if (rst) begin
            fr_il         <= 1'b0;
            fr_fld        <= 1'b0;
            fr_vs         <= 10'd0;
            fr_vr         <= 10'd0;
            relatch       <= 1'b0;
            armed         <= 1'b0;
            active        <= 1'b0;
            cnt           <= 11'd0;
            s1_v          <= 1'b0;
            s1_last       <= 1'b0;
            s1_px         <= 24'd0;
            end_q         <= 1'b0;
            ab1           <= 1'b0;
            ab2           <= 1'b0;
            wr_line_stb   <= 1'b0;
            wr_line       <= 10'd0;
            wr_px_stb     <= 1'b0;
            wr_px         <= 24'd0;
            wr_line_end   <= 1'b0;
            st_interlaced <= 1'b0;
            st_rows       <= 10'd0;
        end else begin
            // frame latches (taken at frame_stb and again one cycle later)
            relatch <= frame_stb;
            if (frame_stb | relatch) begin
                fr_il         <= il_now;
                fr_fld        <= fld_now;
                fr_vs         <= cfg_v_start;
                fr_vr         <= cfg_v_rows;
                st_interlaced <= il_now;
                st_rows       <= cfg_v_rows;
            end

            // window control
            if (line_stb)
                armed <= 1'b1;
            if (start) begin
                armed  <= 1'b0;
                active <= ~one_w;
                cnt    <= cfg_h_width - 11'd1;
            end else if (active) begin
                if (line_stb || cnt == 11'd1)
                    active <= 1'b0;
                cnt <= cnt - 11'd1;
            end

            // sample stage
            s1_v    <= samp;
            s1_px   <= blank_i ? 24'd0 : rgb_i;
            s1_last <= start ? one_w : (cnt == 11'd1);

            // line start strobe
            wr_line_stb <= start;
            if (start)
                wr_line <= {vdiff[8:0], fr_il & fr_fld};

            // output stage
            wr_px_stb   <= s1_v;
            wr_px       <= s1_px;
            end_q       <= s1_v & s1_last;
            ab1         <= abort;
            ab2         <= ab1;
            wr_line_end <= end_q | ab2;
        end
    end
endmodule
