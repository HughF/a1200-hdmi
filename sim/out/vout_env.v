// vout_env - video_out + framestore read-side model + output monitor.
//
// The monitor works only from the module's output pins. It recovers the raster
// from vid_de / vid_vs (row 0 is the first DE row after reset or after a
// leading edge of vsync; x counts DE clocks) and compares EVERY pixel in DE
// with the value computed here from the formulas in docs/GATEWARE.md:
//
//   inside the window:  line = (src_line + floor(r * v_step)) mod 1024, bit 0
//                       cleared when progressive;
//                       x    = (src_x    + floor(c * h_step)) mod 2048;
//                       pixel = {3'b101, line, x}
//   outside the window: 0
//   outside DE:         0
//
// Counters are visible to the test benches by hierarchical reference.
module vout_env (
    input  wire        clk,
    input  wire        rst,

    input  wire [11:0] h_active, h_fp, h_sync, h_bp,
    input  wire [11:0] v_active, v_fp, v_sync, v_bp,
    input  wire        hs_pol, vs_pol,
    input  wire [11:0] win_x, win_y, win_w, win_h,
    input  wire [10:0] src_x,
    input  wire [9:0]  src_line,
    input  wire [15:0] h_step, v_step,
    input  wire        progressive,

    input  wire [31:0] dmode, dfix, dmax, dfirst, dfirst_line,
    input  wire        chk_pix,

    output wire [23:0] vid_rgb,
    output wire        vid_de, vid_hs, vid_vs, out_frame_stb,
    output wire        err_late
);
    wire        rd_req, rd_bank, rd_ack, rd_sel;
    wire [9:0]  rd_line;
    wire [10:0] rd_addr;
    wire [23:0] rd_data;

    video_out dut (
        .clk_pix(clk), .rst(rst),
        .cfg_h_active(h_active), .cfg_h_fp(h_fp), .cfg_h_sync(h_sync), .cfg_h_bp(h_bp),
        .cfg_v_active(v_active), .cfg_v_fp(v_fp), .cfg_v_sync(v_sync), .cfg_v_bp(v_bp),
        .cfg_hs_pol(hs_pol), .cfg_vs_pol(vs_pol),
        .cfg_win_x(win_x), .cfg_win_y(win_y), .cfg_win_w(win_w), .cfg_win_h(win_h),
        .cfg_src_x(src_x), .cfg_src_line(src_line),
        .cfg_h_step(h_step), .cfg_v_step(v_step), .cfg_progressive(progressive),
        .vid_rgb(vid_rgb), .vid_de(vid_de), .vid_hs(vid_hs), .vid_vs(vid_vs),
        .out_frame_stb(out_frame_stb),
        .rd_req(rd_req), .rd_line(rd_line), .rd_bank(rd_bank), .rd_ack(rd_ack),
        .rd_sel(rd_sel), .rd_addr(rd_addr), .rd_data(rd_data),
        .err_late(err_late)
    );

    wire [31:0] n_req, viol_req, viol_read, max_d;
    fs_model model (
        .clk(clk), .rst(rst),
        .rd_req(rd_req), .rd_line(rd_line), .rd_bank(rd_bank), .rd_ack(rd_ack),
        .rd_sel(rd_sel), .rd_addr(rd_addr), .rd_data(rd_data),
        .dmode(dmode), .dfix(dfix), .dmax(dmax), .dfirst(dfirst), .dfirst_line(dfirst_line),
        .n_req(n_req), .viol_req(viol_req), .viol_read(viol_read), .max_d(max_d)
    );

    // ---- expected pixel, from the spec formulas ---------------------------
    // Progressive flag used for the expected picture: the live input, or (when a
    // test bench sets exp_ovr by hierarchical reference) bit n of exp_seq for the
    // rows shown before the n-th vsync, i.e. the value that must apply to frame n.
    reg        exp_ovr = 1'b0;
    reg [63:0] exp_seq = 64'd0;
    integer    frames;        // leading edges of vsync seen (= complete frames checked)

    function [23:0] exp_pix;
        input integer xx;
        input integer yy;
        integer wx, wy, ww, wh, sxo, slo, hst, vst, pg;
        integer r, c, sl, sx;
        begin
            wx = win_x;  wy = win_y;  ww = win_w;  wh = win_h;
            sxo = src_x; slo = src_line;
            hst = h_step; vst = v_step;
            pg = exp_ovr ? exp_seq[frames & 63] : progressive;
            if (xx >= wx && xx < wx + ww && yy >= wy && yy < wy + wh) begin
                r  = yy - wy;
                c  = xx - wx;
                sl = (slo + (r * vst) / 4096) % 1024;
                if (pg != 0) sl = sl - (sl % 2);
                sx = (sxo + (c * hst) / 4096) % 2048;
                exp_pix = {3'b101, sl[9:0], sx[10:0]};
            end else begin
                exp_pix = 24'd0;
            end
        end
    endfunction

    // ---- monitor ----------------------------------------------------------
    integer x, y, rows;
    integer pix_err;       // pixel value mismatches
    integer px_cnt;        // pixels compared
    integer row_err;       // frames with the wrong number of DE rows
    integer w_err;         // DE rows with the wrong width
    integer blank_err;     // non-black pixel while DE low
    integer stb_cnt;
    integer stb_err;       // out_frame_stb not coincident with a vsync leading edge
    integer shown;
    reg     p_de, p_va;
    wire    va = (vid_vs === vs_pol);       // vsync active level

    always @(posedge clk) begin
        if (rst) begin
            x = 0; y = -1; rows = 0; frames = 0; pix_err = 0; px_cnt = 0;
            row_err = 0; w_err = 0; blank_err = 0; stb_cnt = 0; stb_err = 0; shown = 0;
            p_de = 1'b0; p_va = 1'b0;
        end else begin
            // out_frame_stb: exactly with each leading edge of vsync
            if (out_frame_stb === 1'b1) begin
                stb_cnt = stb_cnt + 1;
                if (!(va && !p_va)) stb_err = stb_err + 1;
            end else if (va && !p_va) begin
                stb_err = stb_err + 1;
            end

            if (va && !p_va) begin               // leading edge of vsync: frame ends
                if (rows != v_active) row_err = row_err + 1;
                frames = frames + 1;
                rows = 0;
                y = -1;
            end

            if (vid_de === 1'b1) begin
                if (!p_de) begin
                    y = y + 1;
                    x = 0;
                    rows = rows + 1;
                end
                if (chk_pix) begin
                    px_cnt = px_cnt + 1;
                    if (vid_rgb !== exp_pix(x, y)) begin
                        pix_err = pix_err + 1;
                        if (shown < 4) begin
                            shown = shown + 1;
                            $display("  mismatch frame %0d x=%0d y=%0d got %h expected %h",
                                     frames, x, y, vid_rgb, exp_pix(x, y));
                        end
                    end
                end
                x = x + 1;
            end else begin
                if (p_de && x != h_active) w_err = w_err + 1;
                if (vid_rgb !== 24'd0) blank_err = blank_err + 1;
            end
            p_de = (vid_de === 1'b1);
            p_va = va;
        end
    end
endmodule
