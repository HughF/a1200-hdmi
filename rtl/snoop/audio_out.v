// audio_out - 48 kHz stereo PCM from the per-CCK Paula mix, with I2S output.
//
// Contract: docs/GATEWARE.md, section "audio_out".
//
// 48 kHz timebase: a 32-bit phase accumulator on clk28 adds INC_PAL or INC_NTSC
// (chosen by `pal`) every cycle.  Each wrap is a period boundary: INC = round(
// 2^32 * 48000 / f_clk28), f = 28 375 160 Hz (PAL) / 28 636 360 Hz (NTSC).  The
// rounding error is 0.05 / 0.03 ppm; the measured error is in the testbench.
//
// Box average: on every cck_tick the current left/right inputs are added to a
// running sum and counted.  At a boundary the sum and count are latched, and a
// serial divider computes sum / count, rounded to nearest, halves away from
// zero (so the result is symmetric for positive and negative signals).  A tick
// in the same cycle as the boundary belongs to the new period.  The inputs are
// sampled as they are when the tick arrives, i.e. before paula_audio's own
// update at that same tick.  If a period had no ticks (CCK stopped) pcm_l/pcm_r
// keep their previous values and pcm_stb still pulses.
//
// Timing: calling the last cycle of a period D (the cycle in which the
// accumulator carries), pcm_l changes in cycle D+28, pcm_r in cycle D+54 and
// pcm_stb is high in cycle D+55 (D+3 if the period had no ticks).
//
// I2S: see i2s_tx.  The I2S frame starting at the boundary carries the previous
// period's average (one frame, about 20.8 us, of added latency).

module audio_out #(
    parameter [31:0] INC_PAL  = 32'd7265454,   // 2^32 * 48000 / 28375160
    parameter [31:0] INC_NTSC = 32'd7199184    // 2^32 * 48000 / 28636360
) (
    input  wire        clk28,
    input  wire        rst,

    input  wire        cck_tick,
    input  wire signed [15:0] left,
    input  wire signed [15:0] right,
    input  wire        pal,

    output reg  signed [15:0] pcm_l,
    output reg  signed [15:0] pcm_r,
    output reg         pcm_stb,

    output wire        i2s_sclk,
    output wire        i2s_lrclk,
    output wire        i2s_sdata
);

    // ---- 48 kHz phase accumulator -------------------------------------
    reg  [31:0] acc;
    wire [32:0] acc_next = {1'b0, acc} + {1'b0, (pal ? INC_PAL : INC_NTSC)};
    wire        period_end = acc_next[32];
    reg         frame_start;

    // ---- box sums -------------------------------------------------------
    reg signed [23:0] sum_l, sum_r;
    reg [6:0]         cnt;
    reg signed [23:0] snap_l, snap_r;
    reg [6:0]         snap_n;
    reg               start;

    wire signed [23:0] l_x = {{8{left[15]}},  left};
    wire signed [23:0] r_x = {{8{right[15]}}, right};

    // ---- serial divider -------------------------------------------------
    localparam [2:0] D_IDLE = 3'd0, D_LOAD = 3'd1, D_ITER = 3'd2,
                     D_ROUND = 3'd3, D_FIN = 3'd4;

    reg  [2:0]  dstate;
    reg         dch;        // 0 = left, 1 = right
    reg  [23:0] dq;
    reg  [6:0]  drem;
    reg  [6:0]  dden;
    reg         dneg;
    reg  [4:0]  dcnt;

    wire signed [23:0] dsrc = dch ? snap_r : snap_l;
    wire        dsrc_neg = dsrc[23];
    wire [23:0] dsrc_abs = dsrc_neg ? (~dsrc + 24'd1) : dsrc;

    wire [7:0]  t      = {drem, dq[23]};
    wire        t_ge   = (t >= {1'b0, dden});
    wire [7:0]  t_sub  = t - {1'b0, dden};

    wire        rnd    = ({drem, 1'b0} >= {1'b0, dden});
    wire [16:0] q_r    = dq[16:0] + {16'd0, rnd};
    wire [16:0] res    = dneg ? (17'd0 - q_r) : q_r;

    always @(posedge clk28) begin
        if (rst) begin
            acc         <= 32'd0;
            frame_start <= 1'b0;
            sum_l       <= 24'sd0;
            sum_r       <= 24'sd0;
            cnt         <= 7'd0;
            snap_l      <= 24'sd0;
            snap_r      <= 24'sd0;
            snap_n      <= 7'd0;
            start       <= 1'b0;
            dstate      <= D_IDLE;
            dch         <= 1'b0;
            dq          <= 24'd0;
            drem        <= 7'd0;
            dden        <= 7'd1;
            dneg        <= 1'b0;
            dcnt        <= 5'd0;
            pcm_l       <= 16'sd0;
            pcm_r       <= 16'sd0;
            pcm_stb     <= 1'b0;
        end else begin
            acc         <= acc_next[31:0];
            frame_start <= period_end;
            start       <= period_end;
            pcm_stb     <= 1'b0;

            if (period_end) begin
                snap_l <= sum_l;
                snap_r <= sum_r;
                snap_n <= cnt;
                sum_l  <= cck_tick ? l_x : 24'sd0;
                sum_r  <= cck_tick ? r_x : 24'sd0;
                cnt    <= cck_tick ? 7'd1 : 7'd0;
            end else if (cck_tick) begin
                sum_l <= sum_l + l_x;
                sum_r <= sum_r + r_x;
                if (cnt != 7'd127) cnt <= cnt + 7'd1;
            end

            case (dstate)
                D_IDLE: begin
                    if (start) begin
                        if (snap_n == 7'd0) begin
                            dstate <= D_FIN;
                        end else begin
                            dden   <= snap_n;
                            dch    <= 1'b0;
                            dstate <= D_LOAD;
                        end
                    end
                end
                D_LOAD: begin
                    dq     <= dsrc_abs;
                    dneg   <= dsrc_neg;
                    drem   <= 7'd0;
                    dcnt   <= 5'd0;
                    dstate <= D_ITER;
                end
                D_ITER: begin
                    if (t_ge) begin
                        drem <= t_sub[6:0];
                        dq   <= {dq[22:0], 1'b1};
                    end else begin
                        drem <= t[6:0];
                        dq   <= {dq[22:0], 1'b0};
                    end
                    dcnt <= dcnt + 5'd1;
                    if (dcnt == 5'd23) dstate <= D_ROUND;
                end
                D_ROUND: begin
                    if (dch) pcm_r <= res[15:0];
                    else     pcm_l <= res[15:0];
                    if (dch) begin
                        dstate <= D_FIN;
                    end else begin
                        dch    <= 1'b1;
                        dstate <= D_LOAD;
                    end
                end
                D_FIN: begin
                    pcm_stb <= 1'b1;
                    dstate  <= D_IDLE;
                end
                default: dstate <= D_IDLE;
            endcase
        end
    end

    i2s_tx u_i2s (
        .clk28(clk28), .rst(rst),
        .frame_start(frame_start), .phase(acc[31:25]),
        .pcm_l(pcm_l), .pcm_r(pcm_r),
        .sclk(i2s_sclk), .lrclk(i2s_lrclk), .sdata(i2s_sdata));

endmodule
