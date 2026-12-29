// tb_sys_top - system test of sys_top: the tb_sys_top picture test, but with the
// real settings and control blocks in the loop.
//   * The capture window is NOT a test-bench constant: it is written by the
//     "Amiga" as CPU writes to $1F0 on the simulated chip bus (cfg_regs).
//   * The pixel clock comes from the Si5351 model, programmed over I2C by ctrl;
//     the ADV7513 model receives its set-up over the same bus.
//   * After the 576p picture check, the Amiga writes mode 2 (720p50). The pixel
//     clock must change to 74.25 MHz, the VIC to 19, and the output raster to
//     1280 x 720 with valid picture data in it.
// Not covered here: frame lock (the reduced raster has a 1.8 kHz frame rate, so
// ctrl free-runs; lock is covered in sim/ctrl). Models are those of sim/ctrl.
`timescale 1ns/1fs
module tb_sys_top;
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
    reg aclk = 0, clk28 = 0, clk_mem = 0;
    wire clk_pix;
    always #(T28/2.0) aclk = ~aclk;
    initial begin #(PH); forever #(T28/2.0) clk28 = ~clk28; end
    always #(4.405)  clk_mem = ~clk_mem;       // 113.5 MHz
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
    reg         wr_pending = 0;
    reg  [15:0] wr_word = 0;
    wire        inj = wr_pending && slot == 7;
    reg  [8:0]  slot_addr;
    always @* begin
        if (inj)            slot_addr = 9'h1F0;
        else if (slot != 0) slot_addr = 9'h1FE;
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
        if (sub == 5)      drd_pin <= #20 (inj ? wr_word : {4'h5, slot[5:0], line[5:0]});
        else if (sub == 7) drd_pin <= #10 $random;
        // counters
        if (sub == 7) begin
            sub <= 0;
            if (inj) wr_pending <= 0;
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

    task amiga_write(input [15:0] w);
        begin
            @(posedge aclk); while (!(slot == 20 && sub == 0)) @(posedge aclk);
            wr_word = w; wr_pending = 1;
            while (wr_pending) @(posedge aclk);
        end
    endtask
    task cfg_wr(input [7:0] idx, input [7:0] val);
        begin amiga_write(16'hA1C0); amiga_write({idx, val}); end
    endtask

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

    tri1 scl, sda;
    wire scl_oe, sda_oe, adv_irq;
    assign scl = scl_oe ? 1'b0 : 1'bz;
    assign sda = sda_oe ? 1'b0 : 1'bz;
    wire st_hpd, st_ready, st_frame_locked, st_free_run, st_i2c_err, st_seq_err;

    sys_top dut (
        .clk28(clk28), .clk_mem(clk_mem), .clk_pix(clk_pix), .rst(rst),
        .rgb_pin(rgb_pin), .blank_pin(blank_pin), .cck_pin(cck_pin),
        .rga_pin(rga_pin), .drd_pin(drd_pin),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n),
        .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm),
        .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(sd_dq),
        .vid_rgb(vid_rgb), .vid_de(vid_de), .vid_hs(vid_hs), .vid_vs(vid_vs),
        .i2s_sclk(), .i2s_lrclk(), .i2s_sdata(),
        .scl_oe(scl_oe), .sda_oe(sda_oe), .scl_i(scl), .sda_i(sda),
        .hpd_i(1'b1), .int_i(adv_irq), .cfg_cap_phase(),
        .st_locked(st_locked), .st_pal(st_pal), .st_interlaced(st_interlaced),
        .st_sd_ready(st_sd_ready), .st_wr_overrun(st_wr_overrun), .st_err_late(st_err_late),
        .st_hpd(st_hpd), .st_ready(st_ready), .st_frame_locked(st_frame_locked),
        .st_free_run(st_free_run), .st_i2c_err(st_i2c_err), .st_seq_err(st_seq_err));
    defparam dut.u_core.u_beam.LINE_NOM = LINE_CYC;
    defparam dut.u_core.u_beam.LEN_MAX  = LINE_CYC + 100;
    defparam dut.u_core.u_beam.LOCK_MIN = 30;
    defparam dut.u_core.u_beam.LOCK_MAX = 60;
    // control block timers shortened: 1 "ms" = 10 us, I2C about 400 kHz
    defparam dut.u_ctrl.MS_DIV  = 284;
    defparam dut.u_ctrl.I2C_DIV = 18;
    defparam dut.u_ctrl.STRETCH_MAX = 5675;

    si5351_model  u_si  (.scl(scl), .sda(sda), .clk0(clk_pix));
    adv7513_model u_adv (.scl(scl), .sda(sda), .hpd(1'b1), .irq(adv_irq));

    sdram_model #(.VERBOSE(0)) mdl (
        .clk(clk_mem), .cke(sd_cke), .cs_n(sd_cs_n), .ras_n(sd_ras_n),
        .cas_n(sd_cas_n), .we_n(sd_we_n), .ba(sd_ba), .a(sd_a), .dqm(sd_dqm),
        .dq(sd_dq));

    // ------------------------------------------------------------ bus decode check
    // every decoded slot must carry the address and data driven for it
    integer n_slots = 0, n_bad_slot = 0;
    reg [8:0] exp_addr_q [0:3];
    wire [8:0] reg_addr = dut.reg_addr; wire [15:0] reg_data = dut.reg_data;
    always @(posedge clk28) if (dut.reg_stb && dut.reg_addr != 9'h1F0) begin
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
            if (check_en && oframe >= base + 2) begin check_frame; n_checked = n_checked + 1; end
            oframe = oframe + 1;
            oy = 0;
        end
    end

    reg check_en = 0; integer base = 0, n_checked = 0;

    // raster geometry, any sync polarity
    integer g_w = 0, g_wmax = 0, g_lines = 0, g_frames = 0, g_valid = 0, g_px = 0;
    integer m_wmax = 0, m_lines = 0, m_valid = 0, m_px = 0;
    reg vs_pos = 0, g_vs_q = 0, g_de_q = 0;
    always @(posedge clk_pix) begin
        g_vs_q <= vid_vs; g_de_q <= vid_de;
        if (vid_de) begin
            g_w = g_w + 1; g_px = g_px + 1;
            if (vid_rgb !== 24'd0 && vid_rgb[23:22] === 2'b10 && vid_rgb[20] === 1'b0) g_valid = g_valid + 1;
        end
        if (g_de_q && !vid_de) begin if (g_w > g_wmax) g_wmax = g_w; g_w = 0; g_lines = g_lines + 1; end
        if (vid_vs === vs_pos && g_vs_q === ~vs_pos) begin
            m_wmax = g_wmax; m_lines = g_lines; m_valid = g_valid; m_px = g_px;
            g_wmax = 0; g_lines = 0; g_valid = 0; g_px = 0; g_frames = g_frames + 1;
        end
    end

    task expect(input ok, input [511:0] what);
        begin if (!ok) begin errors = errors + 1; $display("FAIL %0s", what); end end
    endtask

    integer gf;
    initial begin
        wait (!rst);
        wait (st_locked);
        // capture window for the reduced raster, written from the "Amiga"
        cfg_wr(8'h02, H_START[7:0]); cfg_wr(8'h03, {5'd0, H_START[10:8]});
        cfg_wr(8'h04, H_WIDTH[7:0]); cfg_wr(8'h05, {5'd0, H_WIDTH[10:8]});
        cfg_wr(8'h06, V_START[7:0]); cfg_wr(8'h07, {6'd0, V_START[9:8]});
        cfg_wr(8'h08, V_ROWS[7:0]);  cfg_wr(8'h09, {6'd0, V_ROWS[9:8]});
        cfg_wr(8'hFF, 8'h5A);
        wait (st_ready);
        $display("ready at %0t, pixel clock %0.1f Hz, VIC %0d", $time, u_si.freq_hz, u_adv.u_s.mem[8'h3C]);
        expect(u_si.freq_hz > 26.99e6 && u_si.freq_hz < 27.01e6, "pixel clock not 27 MHz");
        expect(u_adv.u_s.mem[8'h3C] == 8'd17, "VIC not 17 for 576p 4:3");
        expect(u_adv.u_s.mem[8'h41][6] == 1'b0, "ADV7513 not powered up");
        #100000;
        base = oframe; check_en = 1;
        wait (n_checked == 2);
        check_en = 0;
        expect(n_bad_slot == 0, "bus slots decoded wrongly");
        expect(st_locked, "beam not locked");
        expect(st_interlaced === (INTERLACE ? 1'b1 : 1'b0), "interlace flag");
        expect(!st_wr_overrun, "write overrun");
        expect(!st_err_late, "line fetched late (576p)");
        expect(st_free_run && !st_frame_locked, "expected free run with the reduced raster");
        expect(!st_i2c_err && !st_seq_err, "control block error flag");
        $display("%0d bus slots decoded, %0d wrong", n_slots, n_bad_slot);

        // ---- mode change to 720p50 from the Amiga
        cfg_wr(8'h00, 8'h02); cfg_wr(8'hFF, 8'h5A);
        // ctrl notices at its next poll (POLL_MS)
        gf = 0; while (st_ready && gf < 20000) begin #1000; gf = gf + 1; end
        expect(!st_ready, "st_ready stayed high for 20 ms after a mode change");
        wait (st_ready);
        vs_pos = 1;
        $display("mode 2 ready at %0t, pixel clock %0.1f Hz, VIC %0d", $time, u_si.freq_hz, u_adv.u_s.mem[8'h3C]);
        expect(u_si.freq_hz > 74.24e6 && u_si.freq_hz < 74.26e6, "pixel clock not 74.25 MHz");
        expect(u_adv.u_s.mem[8'h3C] == 8'd19, "VIC not 19 for 720p50");
        gf = g_frames; wait (g_frames == gf + 3);
        $display("720p frame: widest line %0d, %0d lines, %0d of %0d pixels carry picture", m_wmax, m_lines, m_valid, m_px);
        expect(m_wmax == 1280 && m_lines == 720, "720p raster size");
        // window 128 source pixels wide; picture must be present and nothing else but black
        expect(m_valid > 10000, "no picture in the 720p frame");
        expect(u_si.viol == 0, "Si5351 model reported a violation");
        expect(mdl.err_total == 0, "SDRAM model violations");
        expect(!st_i2c_err && !st_seq_err, "control block error flag after mode change");
        if (errors == 0) $display("PASS tb_sys_top INTERLACE=%0d PH=%0.1f", INTERLACE, PH);
        else             $display("FAIL tb_sys_top INTERLACE=%0d PH=%0.1f: %0d errors", INTERLACE, PH, errors);
        $finish;
    end
    initial begin #600_000_000; $display("FAIL tb_sys_top timeout"); $finish; end
endmodule
