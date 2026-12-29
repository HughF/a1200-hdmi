// beam_sync - line / frame timing recovered from Alice's strobe addresses.
//
// Contract: docs/GATEWARE.md, section "beam_sync".
//
// Strobe addresses on the register bus (reg_stb/reg_addr from bus_snoop):
//   $038 STREQU  equalisation line      $03A STRVBL  other vertical-blank line
//   $03C STRHOR  every other line       $03E STRLONG long-line marker (ignored)
//
// Timing, in clk28 cycles ("cycle n" = interval after clock edge n):
//   cycle D     reg_stb && reg_addr is a line strobe (or the flywheel decides)
//   cycle D+1   line_stb == 1; vcnt, vbl, frame_stb, frame_lines, interlaced,
//               cur_long, pal and locked already hold their values for the line
//               that starts here (they change at the same clock edge as
//               line_stb rises and then stay until the next line)
//   cycle D+2   hcnt == 0, then +1 per cycle, saturating at 2047
//
// Line period P = cycles between two line_stb pulses.  hcnt in the cycle where
// a strobe is decoded equals P-2, so P = hcnt + 2 at that moment.
//
// Strobe acceptance: a strobe is taken if it is at least MIN_SPACE cycles after
// the previous line_stb (P >= MIN_SPACE), or if no line has started since
// reset.  Closer strobes are treated as duplicates and ignored, as is any strobe
// decoded in the cycle where line_stb itself is high.
//
// Flywheel (only after the first real strobe since reset or since a loss of
// signal): if no strobe has produced a line_stb when P would reach
// exp_len + FLY_SLACK, a line_stb is generated anyway, exactly at
// P = exp_len + FLY_SLACK.  exp_len is the last line period measured between
// two lines that both started on real strobes (so flywheel lines never
// compound).  The +8 lets an NTSC long line (1824) follow a short one (1816).
// A real strobe in the same cycle as the flywheel decision wins.
//
// A flywheel line inherits the vbl/STREQU type of the line before it and never
// starts a frame (only a real STREQU strobe after a non-STREQU line does).
// A flywheel line starts FLY_SLACK cycles late; the next real strobe puts the
// timing back on the real grid.
//
// After MAX_MISS consecutive flywheel lines, locked drops and the frame
// measurement restarts; the flywheel keeps running.
//
// Frame measurement: a frame starts at a real STREQU strobe on a line whose
// predecessor was not a STREQU line (vcnt <= 0, frame_stb).  frame_lines is the
// number of line_stb pulses since the previous frame start, saturating at 1023.
// The first frame start after reset / loss only starts the measurement.
//   interlaced : length of the ended frame differs from the one before it
//   cur_long   : ended frame longer than the one before -> next is short (0);
//                shorter -> next is long (1); equal -> unchanged.
//                Valid from the third frame after reset / loss.
//   pal        : frame_lines > 288
//   locked     : this and the previous frame both had LOCK_MIN..LOCK_MAX lines

module beam_sync #(
    parameter LINE_NOM  = 1816,            // line length before any measurement
    parameter FLY_SLACK = 8,
    parameter MIN_SPACE = LINE_NOM / 4,
    parameter LEN_MAX   = 2000,            // longer measured periods are not used
    parameter MAX_MISS  = 16,
    parameter LOCK_MIN  = 250,
    parameter LOCK_MAX  = 320
) (
    input  wire        clk28,
    input  wire        rst,

    input  wire        reg_stb,
    input  wire [8:0]  reg_addr,

    output reg         line_stb,
    output reg  [10:0] hcnt,
    output reg  [9:0]  vcnt,
    output reg         vbl,
    output reg         frame_stb,
    output reg  [9:0]  frame_lines,
    output reg         interlaced,
    output reg         cur_long,
    output reg         pal,
    output reg         locked
);

    localparam [8:0] A_STREQU = 9'h038;
    localparam [8:0] A_STRVBL = 9'h03A;
    localparam [8:0] A_STRHOR = 9'h03C;

    wire stb_equ = reg_stb && (reg_addr == A_STREQU);
    wire stb_vbl = reg_stb && (reg_addr == A_STRVBL);
    wire stb_hor = reg_stb && (reg_addr == A_STRHOR);
    wire stb_any = stb_equ | stb_vbl | stb_hor;

    reg         armed;      // a real strobe has been seen
    reg         real_prev;  // the line in progress started on a real strobe
    reg         prev_equ;   // the line in progress is a STREQU line
    reg  [10:0] exp_len;    // expected line period
    reg  [7:0]  miss;       // consecutive flywheel lines (saturates at MAX_MISS)
    reg         started;    // a frame start has been seen
    reg         have_prev;  // prev_len valid
    reg         prev_good;  // previous frame was LOCK_MIN..LOCK_MAX lines
    reg  [9:0]  prev_len;

    wire [11:0] period_now = {1'b0, hcnt} + 12'd2;
    wire [11:0] fly_period = {1'b0, exp_len} + FLY_SLACK;

    // No decision in the cycle where line_stb itself is high: hcnt has not
    // restarted yet, so the age of the line would be wrong.
    wire spaced    = !armed || (period_now >= MIN_SPACE);
    wire real_line = !line_stb && stb_any && spaced;
    wire fly_line  = !line_stb && armed && !real_line && (period_now >= fly_period);
    wire any_line  = real_line | fly_line;

    wire frame_start = real_line && stb_equ && !prev_equ;

    wire [10:0] len_raw = {1'b0, vcnt} + 11'd1;
    wire [9:0]  len_new = (len_raw > 11'd1023) ? 10'd1023 : len_raw[9:0];
    wire [9:0]  vnext   = (vcnt == 10'd1023) ? 10'd1023 : vcnt + 10'd1;
    wire        good    = (len_new >= LOCK_MIN) && (len_new <= LOCK_MAX);

    always @(posedge clk28) begin
        if (rst) begin
            line_stb    <= 1'b0;
            hcnt        <= 11'd0;
            vcnt        <= 10'd0;
            vbl         <= 1'b0;
            frame_stb   <= 1'b0;
            frame_lines <= 10'd0;
            interlaced  <= 1'b0;
            cur_long    <= 1'b0;
            pal         <= 1'b0;
            locked      <= 1'b0;
            armed       <= 1'b0;
            real_prev   <= 1'b0;
            prev_equ    <= 1'b0;
            exp_len     <= LINE_NOM;
            miss        <= 8'd0;
            started     <= 1'b0;
            have_prev   <= 1'b0;
            prev_good   <= 1'b0;
            prev_len    <= 10'd0;
        end else begin
            line_stb  <= any_line;
            frame_stb <= frame_start;

            if (line_stb)
                hcnt <= 11'd0;
            else if (hcnt != 11'h7FF)
                hcnt <= hcnt + 11'd1;

            if (any_line) begin
                if (frame_start) begin
                    vcnt <= 10'd0;
                end else begin
                    vcnt <= vnext;
                end
            end

            if (real_line) begin
                armed     <= 1'b1;
                real_prev <= 1'b1;
                miss      <= 8'd0;
                prev_equ  <= stb_equ;
                vbl       <= stb_equ | stb_vbl;
                if (armed && real_prev && period_now >= MIN_SPACE && period_now <= LEN_MAX)
                    exp_len <= period_now[10:0];
            end

            if (fly_line) begin
                real_prev <= 1'b0;
                if (miss != MAX_MISS)
                    miss <= miss + 8'd1;
                if (miss == MAX_MISS - 1) begin
                    locked    <= 1'b0;
                    started   <= 1'b0;
                    have_prev <= 1'b0;
                    prev_good <= 1'b0;
                end
            end

            if (frame_start) begin
                started <= 1'b1;
                if (started) begin
                    frame_lines <= len_new;
                    pal         <= (len_new > 10'd288);
                    prev_len    <= len_new;
                    have_prev   <= 1'b1;
                    interlaced  <= have_prev && (len_new != prev_len);
                    if (have_prev) begin
                        if (len_new > prev_len)      cur_long <= 1'b0;
                        else if (len_new < prev_len) cur_long <= 1'b1;
                    end
                    prev_good <= good;
                    locked    <= good && prev_good;
                end
            end
        end
    end

endmodule
