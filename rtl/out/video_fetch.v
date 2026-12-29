// video_fetch - source-line sequencer and bank handover for video_out.
//
// Once per output line (at `tick`) this block
//   1. decides which frame-store bank the line about to be displayed reads
//      (rd_sel), switching to the freshly filled bank only if its rd_ack has
//      arrived, otherwise setting err_late and keeping the old bank;
//   2. asks the frame store to fill the idle bank with the next different
//      source line (rd_req / rd_line / rd_bank).
//
// Vertical scaling uses a 4.12 DDA stepped once per output row. It runs one
// line ahead of the request (`prep`, a short pipeline started by `tick`), so at
// tick time the next line's number and "is it a new source line" flag are
// already in the nx_* registers.
//
// Bank rules (why a bank is never read while it is being filled):
//   * rd_sel only changes at a tick and only to the bank whose fill has been
//     acknowledged;
//   * a request always targets ~rd_sel as it will be after that same tick;
//   * at most one request is outstanding (no rd_req while rq_pending), so a
//     request that cannot be issued is dropped and shows up as err_late.
//
// Three request policies. All put the request out in the clock after a tick (rd_req
// is high in the second clock of a line). "Legal latency" is counted from the clock
// holding rd_req to the clock holding rd_ack; the next tick that needs the line
// looks at rd_ack, so a fill that has N output lines may take N*htotal-2 clocks.
//
//   first window row of every frame (early request). Its source line is
//                  cfg_src_line with bit 0 cleared when progressive; it is requested
//                  into the idle bank in vertical blanking, at the tick of the line
//                  after the last window row of the previous frame (at start-up the
//                  first tick of the raster), or later if the frame store is still
//                  busy with the previous request, which can only be the look-ahead
//                  below. The fill has the rest of the frame up to the first row:
//                    (vtotal - win_h) lines  ->  legal latency (vtotal-win_h)*htotal-2
//                  with win_h <= v_active that is at least the vertical blanking, 20
//                  lines or more in every mode (1080p60: 45 lines = 667 us). Only the
//                  very first frame after reset is shorter: the request goes out at the
//                  first tick, (win_y+1) lines before the first row, latency
//                  (win_y+1)*htotal-2 (htotal-2 when the window starts at line 0).
//   v_step >= 1.0  later rows: at tick L the line for row L+1 is requested, so the
//                  fill has one whole output line: rd_ack must arrive within htotal-2
//                  clocks of the clock holding rd_req.
//   v_step <  1.0  later rows: a source line is shown for n >= 1 rows and the next
//                  distinct line is always the current one + 1 (+ 2 when progressive
//                  clears bit 0). It is requested when the current line is FIRST
//                  displayed, so the fill has n output lines: n*htotal-2 clocks. For
//                  0.5 < v_step < 1 some lines are shown for one row only, so the
//                  worst case is again htotal-2.
// The look-ahead also issues one unneeded request after the last source line of
// the window (the line after it); that is harmless but costs frame-store bandwidth,
// and it may take as long as it likes: the next first-row request just waits for it.
//
// Bank use of the early request: the last window row of the previous frame is on
// display from the tick that starts it to the end of that line, from the next tick on
// no window row is shown and rd_sel is not read; the request goes to ~rd_sel, which
// is idle from the last window row on anyway. rd_sel changes at the tick of the first
// row of the new frame, and only if the request has been acknowledged.
//
// cfg_progressive is the one setting that follows its input while the raster runs
// (interlace can start and stop). The value present in the clock of the tick that
// starts the last window row of a frame (cfg_progressive must be synchronous to clk)
// is used for the whole of the NEXT frame: its first-row request, the line
// numbers of all its rows, the look-ahead. That tick is after the last row of the
// frame that is on display has been prepared and before the first row of the next
// frame is prepared (the preparation runs 2 lines ahead), so no row sees a value
// that changes under it. A change after that tick takes effect one frame later.
// For the first frame the value at the end of the 32-clock warm-up is used; like the
// other settings it must be stable from reset to the end of the warm-up. Needs the window
// to be shorter than the frame (win_h < vtotal) and to lie inside the raster
// (win_y + win_h <= vtotal); inside the active area both always hold.
//
// A late rd_ack (see err_late) never stops the raster: the late row is displayed
// with the old bank and a request that cannot be issued is dropped. The picture is
// damaged for a few rows and then recovers by itself (simulated: a fill of 300
// clocks on 128-clock lines damages 3 to 4 rows around it, a 700-clock fill with
// each source line shown 4 times damages 8). One exception, far outside the legal
// latencies: if the first-row request cannot be issued before the first row because
// the previous request is still outstanding (more than the whole vertical blanking),
// err_late is set and with v_step < 1 the look-ahead chain cannot start, so that
// frame is not updated; the request for the next frame is issued after its last row
// (rules still kept; the recovery at the next frame is expected, not tested).
module video_fetch (
    input  wire        clk,
    input  wire        rst,
    input  wire [11:0] cfg_win_y,
    input  wire [11:0] cfg_win_h,
    input  wire [9:0]  cfg_src_line,
    input  wire [15:0] cfg_v_step,
    input  wire        cfg_progressive,
    input  wire [11:0] v_last,        // vtotal - 1
    input  wire        cfg_ld,        // sample cfg_* (high until the counters start)
    input  wire        prep_go,       // start-up: prepare line 0
    input  wire        line_adv,      // vq steps to the next line
    input  wire        tick,          // first clock of a line
    output reg         rd_req,
    output reg  [9:0]  rd_line,
    output reg         rd_bank,
    input  wire        rd_ack,
    output reg         rd_sel,
    output reg         row_in,        // the current line is a window row
    output reg         err_late
);

    // ---- configuration, registered once -----------------------------------
    reg [11:0] c_wy, c_wh;
    reg [9:0]  c_sl;
    reg [15:0] c_vs;
    reg        c_prog;
    reg [12:0] k_wye;
    reg        v_lt1;                 // v_step < 1.0
    always @(posedge clk) if (cfg_ld) begin
        c_wy   <= cfg_win_y;
        c_wh   <= cfg_win_h;
        c_sl   <= cfg_src_line;
        c_vs   <= cfg_v_step;
        k_wye  <= {1'b0, c_wy} + {1'b0, c_wh};
        v_lt1  <= (c_vs[15:12] == 4'd0);
    end

    // ---- lookahead line counter: vq = (line being displayed) + 2 ----------
    reg [11:0] vq;
    reg        vq_last;
    always @(posedge clk) vq_last <= (vq == v_last);
    always @(posedge clk) begin
        if (rst)           vq <= 12'd0;
        else if (line_adv) vq <= vq_last ? 12'd0 : vq + 12'd1;
    end

    reg q_first, q_ge, q_lt, q_in;
    always @(posedge clk) begin
        q_first <= (vq == c_wy);
        q_ge    <= (vq >= c_wy);
        q_lt    <= ({1'b0, vq} < k_wye);
        q_in    <= q_ge & q_lt;
    end

    // ---- prep pipeline: vertical DDA for line vq ---------------------------
    // pg[k] is high k+1 clocks after the start pulse.
    reg [4:0] pg;
    always @(posedge clk) begin
        if (rst) pg <= 5'd0;
        else     pg <= {pg[3:0], prep_go | tick};
    end

    reg [11:0] ay_lo;
    reg        ay_cy;
    reg [9:0]  ay_hi;
    reg [9:0]  prev_m;
    reg [9:0]  nx_line;
    reg        nx_N;                  // line needs a new source line
    reg        nx_in;                 // line is a window row
    reg        nx_first;              // line is the first window row
    wire [9:0] m_line = {ay_hi[9:1], ay_hi[0] & ~c_prog};

    always @(posedge clk) begin
        if (rst) begin
            ay_lo    <= 12'd0;
            ay_cy    <= 1'b0;
            ay_hi    <= 10'd0;
            prev_m   <= 10'd0;
            nx_line  <= 10'd0;
            nx_N     <= 1'b0;
            nx_in    <= 1'b0;
            nx_first <= 1'b0;
        end else begin
            if (pg[2]) begin          // fraction add
                if (q_first) begin
                    ay_lo <= 12'd0;
                    ay_cy <= 1'b0;
                end else if (q_in) begin
                    {ay_cy, ay_lo} <= {1'b0, ay_lo} + {1'b0, c_vs[11:0]};
                end
            end
            if (pg[3]) begin          // integer add, using the registered carry
                if (q_first)   ay_hi <= c_sl;
                else if (q_in) ay_hi <= ay_hi + {6'd0, c_vs[15:12]} + {9'd0, ay_cy};
            end
            if (pg[4]) begin          // masked line number and change flag
                nx_line  <= m_line;
                nx_in    <= q_in;
                nx_first <= q_first & q_in;
                nx_N     <= q_in & (q_first | (m_line != prev_m));
                if (q_in) prev_m <= m_line;
            end
        end
    end

    // next distinct source line when v_step < 1 (current + 1, or + 2 progressive)
    reg [9:0] pend_line;
    reg [9:0] pf_line;
    always @(posedge clk) pf_line <= pend_line + (c_prog ? 10'd2 : 10'd1);

    // ---- tick: bank handover and request -----------------------------------
    reg pend_in;        // the line now starting is a window row ...
    reg pend_N;         // ... that needs a new source line
    reg fetch_valid;    // a request for the next switch has been issued
    reg fetch_bank;     // bank of the most recent request
    reg rq_pending;     // request issued, rd_ack not yet seen
    reg early_todo;     // the first-row request of the next frame is still to be issued

    wire a_need    = pend_in & pend_N;
    wire a_ok      = a_need & fetch_valid & ~rq_pending;
    wire new_sel   = a_ok ? fetch_bank : rd_sel;
    wire win_end   = pend_in & ~nx_in;       // the line now starting is the last window row
    wire early_go  = early_todo & ~pend_in;  // no window row on display: first-row request
    wire req_late  = nx_in & nx_N & ~nx_first & ~v_lt1;
    wire req_early = a_ok & v_lt1;
    wire issue     = ~rq_pending & (early_go | req_late | req_early);

    // Progressive flag for the next frame: the value in the clock of the tick that
    // starts the last window row (see the header). Also taken until the raster runs.
    wire [9:0] first_line = {c_sl[9:1], c_sl[0] & ~c_prog};
    always @(posedge clk)
        if (cfg_ld || (tick && win_end)) c_prog <= cfg_progressive;

    always @(posedge clk) begin
        if (rst) begin
            rd_req      <= 1'b0;
            rd_line     <= 10'd0;
            rd_bank     <= 1'b0;
            rd_sel      <= 1'b0;
            row_in      <= 1'b0;
            err_late    <= 1'b0;
            pend_in     <= 1'b0;
            pend_N      <= 1'b0;
            pend_line   <= 10'd0;
            fetch_valid <= 1'b0;
            fetch_bank  <= 1'b0;
            rq_pending  <= 1'b0;
            early_todo  <= 1'b1;
        end else begin
            rd_req <= 1'b0;
            if (rd_ack) rq_pending <= 1'b0;
            if (tick) begin
                if (a_need & ~a_ok) err_late <= 1'b1;
                rd_sel    <= new_sel;
                row_in    <= pend_in;
                pend_in   <= nx_in;
                pend_N    <= nx_N;
                pend_line <= nx_line;
                if (a_ok) fetch_valid <= 1'b0;
                if (issue) begin
                    rd_req      <= 1'b1;
                    rd_line     <= early_go ? first_line : req_late ? nx_line : pf_line;
                    rd_bank     <= ~new_sel;
                    fetch_bank  <= ~new_sel;
                    rq_pending  <= 1'b1;
                    fetch_valid <= 1'b1;
                    if (early_go) early_todo <= 1'b0;
                end
                if (win_end) early_todo <= 1'b1;
            end
        end
    end

endmodule
