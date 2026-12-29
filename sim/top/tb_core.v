// tb_core - end-to-end test of core_top: Lisa socket pins in, video pixels out.
//
// Written independently of the module testbenches. The bus stimulus follows the
// Lisa specification's timing, not the modules' own assumptions:
//   * CCK = 28 MHz / 8. RGA is valid only from 35 ns before to 35 ns after the
//     CCK falling edge (spec: 30 ns set-up, 30 ns hold) and is garbage otherwise.
//   * Register data is valid only from 90 ns after the CCK fall until 10 ns after
//     the following rise (spec 3.4.29 / 3.4.30) and is garbage otherwise.
//   * Slot 0 of each line carries STREQU / STRVBL / STRHOR.
//   * RGB changes on the falling edge of the 28 MHz clock.
// A reduced raster keeps the run short: 50 CCK per line, 40 lines per frame
// (41 / 40 alternating when INTERLACE = 1).
//
// Each RGB value encodes where it was driven: {2'b10, long_frame, 1'b0, line[7:0],
// h[11:0]}. The check decodes every output pixel of the picture area and requires
//   line  = V_START + (output row >> 1)
//   field = long frame on even rows, short on odd (interlaced only)
//   h     = 2 x output column + K, with one constant K for the whole frame
//   black exactly where the BLANK pin was driven low (blanked).
// Output format is 720x576p50 (mode 0): 2:1 horizontal, rows 1:1.
`timescale 1ns/1ps
module tb_core;
    parameter INTERLACE = 1;
    parameter real PH = 5.0;          // phase of the FPGA capture clock against the Amiga clock, ns

    localparam real T28 = 35.24;
    localparam LINE_CCK = 50;
    localparam LINE_CYC = LINE_CCK * 8;
    localparam [10:0] H_START = 40;
    localparam [10:0] H_WIDTH = 256;
    localparam [9:0]  V_START = 8;
    localparam [9:0]  V_ROWS  = 30;
    localparam BLANK_A = 100, BLANK_B = 110;   // blanked (BLANK pin low) for h in [A, B) and for h < 30

    // ------------------------------------------------------------ clocks
    reg aclk = 0, clk28 = 0, clk_mem = 0, clk_pix = 0;
    always #(T28/2.0) aclk = ~aclk;
    initial begin #(PH); forever #(T28/2.0) clk28 = ~clk28; end
    always #(4.405)  clk_mem = ~clk_mem;       // 113.5 MHz
    always #(18.5185) clk_pix = ~clk_pix;      // 27 MHz
    reg rst = 1;
    initial #2000 rst = 0;

    // ------------------------------------------------------------ Amiga side
    reg  [23:0] rgb_pin = 0;
    reg         blank_pin = 0, cck_pin = 1;
    reg  [8:1]  rga_pin = 8'hFF;
    reg  [15:0] drd_pin = 0;

    integer sub = 0, slot = 0, line = 0, frame = 0;
    reg     long_frame = 0;
    wire [9:0] lines_now = (INTERLACE && long_frame) ? 10'd41 : 10'd40;
    wire [11:0] h_now = slot * 8 + sub;
    reg  [8:0]  slot_addr;
    always @* begin
        if (slot != 0)      slot_addr = 9'h1FE;
        else if (line < 3)  slot_addr = 9'h038;
        else if (line < 6)  slot_addr = 9'h03A;
        else                slot_addr = 9'h03C;
    end

    always @(posedge aclk) begin
        // CCK: high for sub 0..3, low for 4..7
        cck_pin <= (sub == 7 || sub < 3);
        // RGA valid during sub 3 and 4 (35 ns each side of the fall at the sub 3->4 edge)
        if (sub == 2 || sub == 3) rga_pin <= slot_addr[8:1];
        else                      rga_pin <= $random;
        // data: valid from fall + 90 ns to rise + 10 ns
        if (sub == 5)      drd_pin <= #20 {4'h5, slot[5:0], line[5:0]};
        else if (sub == 7) drd_pin <= #10 $random;
        // counters
        if (sub == 7) begin
            sub <= 0;
            if (slot == LINE_CCK - 1) begin
                slot <= 0;
                if (line == lines_now - 1) begin
                    line <= 0;
                    frame <= frame + 1;
                    long_frame <= ~long_frame;
                end else line <= line + 1;
            end else slot <= slot + 1;
        end else sub <= sub + 1;
    end
    // In the block above `sub` is the value before the edge, so after an edge with
    // sub == 3 the bus shows sub 4: CCK falls there. RGA is therefore valid in the
    // cycles shown as sub 3 and 4, data from sub 6 + 20 ns to the next sub 0 + 10 ns.

    always @(negedge aclk) begin
        blank_pin <= !((h_now < 30) || (h_now >= BLANK_A && h_now < BLANK_B));  // the pin is low while blanked
        rgb_pin   <= {2'b10, (INTERLACE ? long_frame : 1'b0), 1'b0, line[7:0], h_now};
    end

    // ------------------------------------------------------------ DUT
    wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_dq_oe;
    wire [1:0]  sd_ba;
    wire [10:0] sd_a;
    wire [3:0]  sd_dqm;
    wire [31:0] sd_dq_o, sd_dq;
    assign sd_dq = sd_dq_oe ? sd_dq_o : 32'bz;
    wire [23:0] vid_rgb;
    wire        vid_de, vid_hs, vid_vs, out_frame_stb;
    wire        st_locked, st_pal, st_interlaced, st_frame_stb, st_sd_ready, st_wr_overrun, st_err_late;

    core_top dut (
        .clk28(clk28), .clk_mem(clk_mem), .clk_pix(clk_pix), .rst(rst),
        .rgb_pin(rgb_pin), .blank_pin(blank_pin), .cck_pin(cck_pin),
        .rga_pin(rga_pin), .drd_pin(drd_pin),
        .mode(3'd0), .cfg_rga_tap(4'd0), .cfg_dat_tap(4'd4),
        .cfg_h_start(H_START), .cfg_h_width(H_WIDTH),
        .cfg_v_start(V_START), .cfg_v_rows(V_ROWS),
        .cfg_field_swap(1'b0), .cfg_force_prog(1'b0), .cfg_blank_inv(1'b0), .pix_hold(1'b0),
        .reg_stb(), .reg_addr(), .reg_data(),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n),
        .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm),
        .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq),
        .vid_rgb(vid_rgb), .vid_de(vid_de), .vid_hs(vid_hs), .vid_vs(vid_vs),
        .out_frame_stb(out_frame_stb),
        .i2s_sclk(), .i2s_lrclk(), .i2s_sdata(),
        .st_locked(st_locked), .st_pal(st_pal), .st_interlaced(st_interlaced),
        .st_frame_stb(st_frame_stb), .st_sd_ready(st_sd_ready),
        .st_wr_overrun(st_wr_overrun), .st_err_late(st_err_late));
    defparam dut.u_beam.LINE_NOM = LINE_CYC;
    defparam dut.u_beam.LEN_MAX  = LINE_CYC + 100;
    defparam dut.u_beam.LOCK_MIN = 30;
    defparam dut.u_beam.LOCK_MAX = 60;

    sdram_model #(.VERBOSE(0)) mdl (
        .clk(clk_mem), .cke(sd_cke), .cs_n(sd_cs_n), .ras_n(sd_ras_n),
        .cas_n(sd_cas_n), .we_n(sd_we_n), .ba(sd_ba), .a(sd_a), .dqm(sd_dqm),
        .dq(sd_dq));

    // ------------------------------------------------------------ bus decode check
    // every decoded slot must carry the address and data driven for it
    integer n_slots = 0, n_bad_slot = 0;
    reg [8:0] exp_addr_q [0:3];
    always @(posedge clk28) if (dut.reg_stb) begin
        n_slots = n_slots + 1;
        if (dut.reg_data[15:12] !== 4'h5) n_bad_slot = n_bad_slot + 1;
        else begin
            // the data word names its own slot and line; the address must match that slot
            if ((dut.reg_data[11:6] == 0) !== (dut.reg_addr != 9'h1FE)) n_bad_slot = n_bad_slot + 1;
            if (dut.reg_data[11:6] != 0 && dut.reg_addr !== 9'h1FE) n_bad_slot = n_bad_slot + 1;
        end
    end

    // ------------------------------------------------------------ output capture
    localparam OW = 128, OH = 2 * V_ROWS;
    reg [23:0] img [0:OW*OH-1];
    integer ox = 0, oy = 0, oframe = 0;
    reg de_q = 0, vs_q = 1;
    integer errors = 0, checked = 0, blacks = 0, k_val, k_set, i, r, c, h, v, f;
    reg [23:0] px;

    task check_frame;
        begin
            k_set = 0; checked = 0; blacks = 0;
            // pass 1: find K from the first non-black pixel
            for (i = 0; i < OW*OH && !k_set; i = i + 1)
                if (img[i] !== 24'd0 && img[i][23:22] === 2'b10) begin
                    k_val = img[i][11:0] - 2 * (i % OW);
                    k_set = 1;
                end
            if (!k_set) begin
                errors = errors + 1;
                $display("FAIL frame %0d: no valid pixel found", oframe);
            end else for (r = 0; r < OH; r = r + 1) for (c = 0; c < OW; c = c + 1) begin
                px = img[r*OW + c];
                h  = 2 * c + k_val;
                v  = V_START + (INTERLACE ? (r >> 1) : (r >> 1));
                f  = (r & 1) ? 0 : 1;                 // even rows from the long frame
                checked = checked + 1;
                if (h >= BLANK_A && h < BLANK_B) begin
                    blacks = blacks + 1;
                    if (px !== 24'd0) begin
                        errors = errors + 1;
                        if (errors < 12) $display("FAIL frame %0d row %0d col %0d: %h, expected black", oframe, r, c, px);
                    end
                end else if (px[23:22] !== 2'b10 || px[20] !== 1'b0 || px[19:12] !== v[7:0] || px[11:0] !== h[11:0]
                             || (INTERLACE && px[21] !== f[0])) begin
                    errors = errors + 1;
                    if (errors < 12) $display("FAIL frame %0d row %0d col %0d: %h, expected line %0d h %0d long %0d",
                                              oframe, r, c, px, v, h, f);
                end
            end
            $display("frame %0d: %0d pixels checked, %0d black, K = %0d, errors so far %0d",
                     oframe, checked, blacks, k_val, errors);
        end
    endtask

    always @(posedge clk_pix) begin
        de_q <= vid_de;
        vs_q <= vid_vs;
        if (vid_de) begin
            if (ox < OW && oy < OH) img[oy*OW + ox] = vid_rgb;
            ox = ox + 1;
        end
        if (de_q && !vid_de) begin ox = 0; oy = oy + 1; end
        if (vs_q && !vid_vs) begin          // start of vertical sync (negative polarity)
            if (oframe >= 2) check_frame;
            oframe = oframe + 1;
            oy = 0;
        end
    end

    initial begin
        wait (oframe == 3);
        #1000;
        if (n_bad_slot != 0) begin errors = errors + 1; $display("FAIL %0d of %0d bus slots decoded wrongly", n_bad_slot, n_slots); end
        if (!st_locked)      begin errors = errors + 1; $display("FAIL beam not locked"); end
        if (st_interlaced !== (INTERLACE ? 1'b1 : 1'b0)) begin errors = errors + 1; $display("FAIL interlace flag %b", st_interlaced); end
        if (st_wr_overrun)   begin errors = errors + 1; $display("FAIL write overrun"); end
        if (st_err_late)     begin errors = errors + 1; $display("FAIL line fetched late"); end
        if (mdl.err_total != 0) begin errors = errors + 1; $display("FAIL SDRAM model saw %0d violations", mdl.err_total); end
        $display("%0d bus slots decoded, %0d wrong", n_slots, n_bad_slot);
        if (errors == 0) $display("PASS tb_core INTERLACE=%0d PH=%0.1f", INTERLACE, PH);
        else             $display("FAIL tb_core INTERLACE=%0d PH=%0.1f: %0d errors", INTERLACE, PH, errors);
        $finish;
    end
    initial begin #200_000_000; $display("FAIL tb_core timeout"); $finish; end
endmodule
