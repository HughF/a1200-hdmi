`timescale 1ns/1fs
// tb_modes - modes, mode changes and hot plug, with a faster I2C (about 600 kHz) and
// shorter waits so that many runs fit in a short simulation (I2C timing is covered
// at the real speed by tb_seq; the bus monitor here uses scaled times).
//
//   M1  all mode / aspect combinations (0..7, 4:3 and 16:9): every register write of
//       both chips in order and value, pixel clock within 1 ppm, VIC and aspect
//   M2  mode change while running: pix_rst_req rises before the clock is touched and
//       falls only with the new clock running; both chips reprogrammed; a change in
//       the middle of programming; aspect change in a HD mode does nothing
//   M3  hot plug: drop and return (clock untouched, ADV7513 reprogrammed), a glitch
//       shorter than the poll interval, hot plug missing at power-up
//   M4  reset while running: pix_rst_req asserted at once
//   M5  an I2C failure while running: sticky error, whole sequence redone
//   M6  cfg_dvi and cfg_audio_adc at power-up, in every mode: every register write of both
//       chips in order and value (0xAF = 0x14 / 0x16; PLLB, multisynth 1, registers 17 and 3),
//       CLK1 = 12.288 MHz within 1 ppm as the Si5351 model computes it from the registers it
//       received (and off when cfg_audio_adc = 0), CLK0 unchanged
//   M7  a change of either flag while running, in every mode: pix_rst_req rises before any
//       Si5351 write, both chips are reprogrammed, ready again with the new values; both flags
//       at once; a second change in the middle of programming
//   (the frame-lock trim with the audio clock running is tested in tb_sys, S6)
module tb_modes;
    `include "tb_ctrl.vh"

    reg        rst = 1'b1;
    reg  [2:0] mode = 3'd0;
    reg        wide = 1'b0;
    reg        dvi  = 1'b0;           // cfg_dvi
    reg        adc  = 1'b0;           // cfg_audio_adc
    reg        hpd  = 1'b1;
    wire       clk28, clk_pix, pix_rst_req, st_hpd, st_ready, st_frame_locked, st_free_run, st_i2c_err, st_seq_err;
    wire signed [19:0] dbg_trim;

    localparam integer MSD = 300;
    ctrl_env #(.MS_DIV(MSD), .I2C_DIV(12), .STRETCH_MAX(20 * MSD), .VID_EN(0), .SCALE(12.0 / 71.0),
               .SYSINIT_NS(2.5e6), .LOCK_NS(30000.0), .POLL_MS(60)) env (
        .rst(rst), .mode(mode), .cfg_wide(wide), .cfg_dvi(dvi), .cfg_audio_adc(adc), .lock_phase(21'd0), .hpd(hpd),
        .en_in(1'b0), .in_hold(1'b0), .in_locked(1'b0), .lines_a(10'd313), .lines_b(10'd313), .line_ticks(12'd1816),
        .clk28(clk28), .clk_pix(clk_pix), .pix_rst_req(pix_rst_req), .st_hpd(st_hpd), .st_ready(st_ready),
        .st_frame_locked(st_frame_locked), .st_free_run(st_free_run), .st_i2c_err(st_i2c_err),
        .st_seq_err(st_seq_err), .dbg_trim(dbg_trim)
    );

    real t_ms;
    initial t_ms = MSD * 2.0 * (0.5e9 / 28375160.0);

    // reset in a quiet moment
    task reset_ctrl;
        begin
            while (!(env.scl === 1'b1 && env.sda === 1'b1)) @(posedge clk28);
            if (env.dut.u_i2c.busy) env.mon.resync;
            rst = 1'b1;
            repeat (8) @(posedge clk28);
            env.clear_logs;
            env.mark_t0;
            rst = 1'b0;
        end
    endtask

    // Si5351 register write while pix_rst_req is low is only allowed for the trim registers
    integer bad_si_write;
    initial bad_si_write = 0;
    always @(env.si.u_s.wr_ev) begin
        if (pix_rst_req === 1'b0 && !(env.si.u_s.wr_reg >= 8'd30 && env.si.u_s.wr_reg <= 8'd33)) begin
            bad_si_write = bad_si_write + 1;
            $display("FAIL Si5351 register %0d written while pix_rst_req is low", env.si.u_s.wr_reg);
        end
    end

    task common_checks;
        begin
            check(env.mon.errors == 0, "I2C bus: no protocol or timing violation");
            check(env.si.viol == 0, "Si5351 model: no violation");
            check(env.adv.viol == 0, "ADV7513 model: no violation");
            check(env.inv_fail == 0, "pixel clock valid whenever pix_rst_req is low");
            check(bad_si_write == 0, "no Si5351 write outside the trim registers while pix_rst_req is low");
            check(env.adv.u_s.n_mack == 0 && env.si.u_s.n_mack == 0, "the master NACKs the last (only) byte of every read");
        end
    endtask

    // the registers of both chips hold the tabulated final values
    integer n_bad_reg;
    task check_final_regs;
        integer i, j;
        reg last;
        begin
            n_bad_reg = 0;
            // last write to a register wins
            for (i = 0; i < env.na; i = i + 1) begin
                last = 1;
                for (j = i + 1; j < env.na; j = j + 1) if (env.ea_reg[j] === env.ea_reg[i]) last = 0;
                if (last && env.adv.u_s.mem[env.ea_reg[i]] !== env.ea_val[i]) n_bad_reg = n_bad_reg + 1;
            end
            for (i = 0; i < env.ns; i = i + 1) begin
                last = 1;
                for (j = i + 1; j < env.ns; j = j + 1) if (env.es_reg[j] === env.es_reg[i]) last = 0;
                if (last && env.si.u_s.mem[env.es_reg[i]] !== env.es_val[i]) n_bad_reg = n_bad_reg + 1;
            end
        end
    endtask

    real fe, f_exp;
    task check_clock;
        input [2:0] m;
        begin
            f_exp = env.f_nom(m);
            fe = (env.si.freq_hz - f_exp) / f_exp * 1.0e6;
            check(fe < 1.0 && fe > -1.0, "pixel clock within 1 ppm of nominal");
        end
    endtask

    // CLK1 as the Si5351 model computes it from the registers it received
    real f1e;
    task check_clk1;
        input want;                  // 1: 12.288 MHz expected, 0: off
        begin
            if (want) begin
                f1e = (env.si.freq1_hz - 12.288e6) / 12.288e6 * 1.0e6;
                check(env.si.freq1_hz > 0.0 && f1e < 1.0 && f1e > -1.0, "CLK1 within 1 ppm of 12.288 MHz");
            end else begin
                f1e = 0.0;
                check(env.si.freq1_hz == 0.0, "CLK1 is off (powered down and disabled)");
            end
        end
    endtask

    // the flags show in the registers: 0xAF, CLK1 control (17) and output enable (3)
    task check_flag_regs;
        begin
            check(env.adv.u_s.mem[8'hAF] == (dvi ? 8'h14 : 8'h16), "0xAF is 0x14 with cfg_dvi, else 0x16");
            check(env.si.u_s.mem[8'd17] == (adc ? 8'h6F : 8'h80), "register 17 is 0x6F with cfg_audio_adc, else 0x80");
            check(env.si.u_s.mem[8'd3] == (adc ? 8'hFC : 8'hFE), "register 3 is 0xFC with cfg_audio_adc, else 0xFE");
        end
    endtask

    // after the testbench changed dvi and / or adc while the block was ready (a0, s0 = log sizes
    // before the change): the sequence restarts, both chips are written again, ready again
    task flag_restart;
        input [2:0] m_now;
        input       w_now;
        begin
            env.wait_pix_rise(300000.0);
            check(!env.to_flag, "M7: a flag change restarts the sequence (pix_rst_req within 300 us)");
            check(env.si_log_at_rise == s0, "M7: pix_rst_req rises before any Si5351 write");
            check(!st_ready, "M7: st_ready drops with pix_rst_req");
            env.wait_ready(300.0e6);
            check(!env.to_flag && st_ready && !pix_rst_req, "M7: ready again, clock released");
            env.build_exp(m_now, w_now);
            env.compare_logs(a0, s0, "M7");
            check(env.cmp_err == 0, "M7: both chips reprogrammed in order with the new values");
            check_final_regs;
            check(n_bad_reg == 0, "M7: final register contents");
            check_clock(m_now);
            check_clk1(adc);
            check_flag_regs;
            common_checks;
        end
    endtask

    integer k, m, w, a0, s0, nl0;
    reg [2:0] me;
    reg       we;
    reg [31:0] seed;
    real    t_a, t_b;
    integer rd0, rd1;

    initial begin
        #(1000000000.0);                       // 1 s; the run ends at 0.44 s
        $display("FAIL tb_modes: watchdog");
        $finish;
    end

    initial begin
        repeat (20) @(posedge clk28);

        // ------------------------------------------------ M1
        for (k = 0; k < 10; k = k + 1) begin
            case (k)
            0: begin m = 0; w = 0; end   1: begin m = 0; w = 1; end
            2: begin m = 1; w = 0; end   3: begin m = 1; w = 1; end
            4: begin m = 2; w = 0; end   5: begin m = 3; w = 1; end
            6: begin m = 4; w = 0; end   7: begin m = 5; w = 1; end
            8: begin m = 6; w = 0; end   default: begin m = 7; w = 1; end
            endcase
            mode = m; wide = w;
            me = (m >= 6) ? 3'd0 : m;
            we = (me < 2) ? w : 1'b0;
            reset_ctrl;
            env.wait_ready(300.0e6);
            check(!env.to_flag && st_ready, "M1: ready");
            env.build_exp(me, we);
            env.compare_logs(0, 0, "M1");
            check(env.cmp_err == 0, "M1: register writes in order with tabulated values");
            check_final_regs;
            check(n_bad_reg == 0, "M1: final register contents");
            check_clock(me);
            check(env.adv.u_s.mem[8'h3C] == env.vic_e, "M1: VIC register");
            $display("M1 mode %0d wide %0d: VIC %0d, clock %0.6f MHz (%0.3f ppm), %0d ADV7513 + %0d Si5351 writes",
                     m, w, env.adv.u_s.mem[8'h3C], env.si.freq_hz / 1.0e6, fe, env.adv.u_s.n_log, env.si.u_s.n_log);
            common_checks;
        end

        // ------------------------------------------------ M2 mode changes
        $display("M2 at %0t", $time);
        mode = 3'd0; wide = 1'b0;
        reset_ctrl;
        env.wait_ready(300.0e6);
        check(st_ready, "M2: ready in mode 0");
        for (k = 0; k < 7; k = k + 1) begin
            case (k)
            0: m = 1; 1: m = 2; 2: m = 3; 3: m = 4; 4: m = 5; 5: m = 0; default: m = 4;
            endcase
            a0 = env.adv.u_s.n_log; s0 = env.si.u_s.n_log;
            mode = m;
            t_a = $realtime;
            @(posedge pix_rst_req);
            t_b = $realtime;
            check(!st_ready, "M2: st_ready drops with pix_rst_req");
            check(env.si.u_s.n_log == s0, "M2: pix_rst_req rises before any Si5351 write");
            check(t_b - t_a < 300000.0, "M2: the change is noticed within 300 us (one transaction)");
            env.wait_ready(300.0e6);
            check(!env.to_flag && st_ready && !pix_rst_req, "M2: ready again, clock released");
            env.build_exp(m, 1'b0);
            env.compare_logs(a0, s0, "M2");
            check(env.cmp_err == 0, "M2: both chips reprogrammed in order");
            check_final_regs;
            check(n_bad_reg == 0, "M2: final register contents");
            check_clock(m);
            check(env.adv.u_s.mem[8'h3C] == env.vic_e, "M2: VIC");
            common_checks;
        end
        // aspect ratio change in an HD mode does nothing
        mode = 3'd4; env.wait_ready(300.0e6);
        a0 = env.adv.u_s.n_log; s0 = env.si.u_s.n_log;
        wide = 1'b1;
        #(3.0 * 40.0 * t_ms);
        check(env.adv.u_s.n_log == a0 && env.si.u_s.n_log == s0 && st_ready && !pix_rst_req, "M2: cfg_wide ignored in HD modes");
        // change of aspect in a 27 MHz mode
        mode = 3'd0; wide = 1'b0;
        env.wait_ready(300.0e6);
        wide = 1'b1;
        a0 = env.adv.u_s.n_log; s0 = env.si.u_s.n_log;
        @(posedge pix_rst_req);
        env.wait_ready(300.0e6);
        env.build_exp(3'd0, 1'b1);
        env.compare_logs(a0, s0, "M2 wide");
        check(env.cmp_err == 0 && env.adv.u_s.mem[8'h3C] == 8'd18, "M2: aspect change in 576p reprograms with VIC 18");
        // modes 6 and 7 are mode 0: same clock, same registers, so no reprogramming
        a0 = env.adv.u_s.n_log; s0 = env.si.u_s.n_log;
        mode = 3'd6; #(3.0 * 40.0 * t_ms);
        mode = 3'd7; #(3.0 * 40.0 * t_ms);
        mode = 3'd0;
        #(3.0 * 40.0 * t_ms);
        check(env.adv.u_s.n_log == a0 && env.si.u_s.n_log == s0 && st_ready && !pix_rst_req,
              "M2: modes 6 and 7 are mode 0: no reprogramming");
        // a second change in the middle of programming
        mode = 3'd1; wide = 1'b0;
        @(posedge pix_rst_req);
        #(1.5 * 40.0 * t_ms);
        mode = 3'd2;
        env.wait_ready(300.0e6);
        check(!env.to_flag && st_ready, "M2: ready after a change in the middle of programming");
        env.build_exp(3'd2, 1'b0);
        check_final_regs;
        check(n_bad_reg == 0, "M2: final registers belong to the last mode");
        check_clock(3'd2);
        common_checks;

        // ------------------------------------------------ M3 hot plug
        $display("M3 at %0t", $time);
        mode = 3'd0; wide = 1'b0;
        reset_ctrl;
        env.wait_ready(300.0e6);
        a0 = env.adv.u_s.n_log; s0 = env.si.u_s.n_log; nl0 = env.adv.n_resets;
        hpd = 1'b0;
        #(80.0 * t_ms);
        check(!st_hpd && !st_ready, "M3: hot plug low: st_hpd and st_ready low");
        check(!pix_rst_req && env.si.freq_hz > 0.0, "M3: pixel clock keeps running");
        check(env.adv.u_s.mem[8'h41] == 8'h50, "M3: ADV7513 powered down");
        check(env.adv.n_resets == nl0 + 1, "M3: the model reset its registers");
        hpd = 1'b1;
        env.wait_ready(300.0e6);
        check(!env.to_flag && st_ready && st_hpd, "M3: ready after hot plug returns");
        env.build_exp(3'd0, 1'b0);
        check_final_regs;
        check(n_bad_reg == 0, "M3: ADV7513 reprogrammed");
        check(env.si.u_s.n_log == s0 && !pix_rst_req, "M3: Si5351 not touched");
        check(env.adv.u_s.n_log - a0 == env.na - 1, "M3: ADV7513 sequence repeated (power down, power up, registers)");
        common_checks;

        // glitch shorter than the poll interval
        a0 = env.adv.u_s.n_log; nl0 = env.adv.n_resets;
        hpd = 1'b0; #(3000.0); hpd = 1'b1;
        #(40.0 * t_ms);
        check(env.adv.n_resets == nl0 + 1, "M3: glitch reached the model");
        check(env.adv.u_s.n_log > a0, "M3: the glitch was noticed (ADV7513 written again)");
        env.wait_ready(300.0e6);
        check(!env.to_flag && st_ready, "M3: ready after the glitch");
        check_final_regs;
        check(n_bad_reg == 0, "M3: ADV7513 reprogrammed after a hot-plug glitch");
        common_checks;

        // idle polling interval (POLL_MS = 60 in this bench): register reads of the ADV7513 in 600 control ms
        env.wait_ready(300.0e6);
        #(5.0 * t_ms);
        rd0 = env.adv.u_s.n_rd;
        #(600.0 * t_ms);
        rd1 = env.adv.u_s.n_rd - rd0;
        $display("M3: %0d ADV7513 register reads in 600 control ms of idle polling", rd1);
        check(rd1 >= 18 && rd1 <= 22, "M3: idle polling interval is POLL_MS (60 control ms): two reads per poll");

        // the hot-plug pin is only a hint, but a drop must be seen long before the next poll
        env.wait_ready(300.0e6);
        while (!(env.dut.q == 4'd8 && env.dut.poll_cnt >= 8'd20)) @(posedge clk28);   // a poll is over, the next is 40 control ms away
        hpd = 1'b0;
        t_a = $realtime;
        while (st_hpd && ($realtime - t_a) < 200.0 * t_ms) @(posedge clk28);
        t_b = $realtime;
        check(!st_hpd && (t_b - t_a) < 25.0 * t_ms, "M3: a hot-plug drop is noticed within 25 control ms (the next poll is 40 away)");
        hpd = 1'b1;
        env.wait_ready(300.0e6);
        check(!env.to_flag && st_ready, "M3: ready again after the pin test");

        // hot plug missing at power-up
        hpd = 1'b0;
        reset_ctrl;
        #(900.0 * t_ms);
        check(!st_ready && !st_hpd, "M3: no hot plug: not ready");
        check(!pix_rst_req && env.si.freq_hz > 0.0, "M3: no hot plug: clock is running anyway");
        check(env.adv.u_s.n_log == 2 && env.adv.u_s.mem[8'h41] == 8'h50, "M3: no hot plug: only the two power-down writes");
        hpd = 1'b1;
        env.wait_ready(300.0e6);
        check(!env.to_flag && st_ready, "M3: ready when hot plug arrives");
        env.build_exp(3'd0, 1'b0);
        env.compare_logs(0, 0, "M3 late hpd");
        check(env.cmp_err == 0, "M3: complete sequence with late hot plug");
        common_checks;

        // ------------------------------------------------ M4 reset while running
        $display("M4 at %0t", $time);
        check(!pix_rst_req, "M4: pix_rst_req low before reset");
        if (env.dut.u_i2c.busy) env.mon.resync;
        rst = 1'b1;
        repeat (3) @(posedge clk28);
        check(pix_rst_req === 1'b1, "M4: pix_rst_req high right after reset");
        check(!st_ready, "M4: not ready in reset");
        rst = 1'b0;
        env.clear_logs;
        env.wait_ready(300.0e6);
        check(!env.to_flag && st_ready, "M4: ready again");
        env.build_exp(3'd0, 1'b0);
        env.compare_logs(0, 0, "M4");
        check(env.cmp_err == 0, "M4: sequence complete after reset while the clock was running");
        common_checks;

        // ------------------------------------------------ M5 I2C failure while running
        $display("M5 at %0t", $time);
        check(!st_i2c_err || 1'b1, "M5: (start)");
        reset_ctrl;
        env.wait_ready(300.0e6);
        check(!st_i2c_err, "M5: no error flag after a clean power-up");
        // take the ADV7513 away only while the bus is idle: a model that disappears in the middle of a
        // transaction can leave SDA held low for ever (st_ready rises at the start of a poll)
        while (env.dut.u_i2c.busy || !(env.scl === 1'b1 && env.sda === 1'b1)) @(posedge clk28);
        env.adv.u_s.absent = 1'b1;
        while (!st_i2c_err) #(20000.0);
        check(!st_ready, "M5: error: not ready");
        env.adv.u_s.absent = 1'b0;
        env.wait_ready(3000.0e6);
        check(!env.to_flag && st_ready && st_i2c_err, "M5: recovered, error flag stays set");
        check_final_regs;
        check(n_bad_reg == 0, "M5: registers rebuilt");
        check_clock(3'd0);
        check(env.mon.errors == 0 && env.si.viol == 0 && env.adv.viol == 0, "M5: no violations");

        // ------------------------------------------------ M6 cfg_dvi and cfg_audio_adc at power-up
        $display("M6 at %0t", $time);
        for (k = 0; k < 8; k = k + 1) begin
            case (k)
            0: begin m = 0; w = 0; dvi = 0; adc = 1; end
            1: begin m = 1; w = 1; dvi = 1; adc = 1; end
            2: begin m = 2; w = 0; dvi = 0; adc = 1; end
            3: begin m = 3; w = 0; dvi = 1; adc = 1; end
            4: begin m = 4; w = 0; dvi = 0; adc = 1; end
            5: begin m = 5; w = 0; dvi = 1; adc = 1; end
            6: begin m = 0; w = 1; dvi = 1; adc = 0; end
            default: begin m = 5; w = 0; dvi = 1; adc = 0; end
            endcase
            mode = m; wide = w;
            me = m;
            we = (me < 2) ? w : 1'b0;
            reset_ctrl;
            env.wait_ready(300.0e6);
            check(!env.to_flag && st_ready, "M6: ready");
            env.build_exp(me, we);
            if (k == 0) begin
                check(env.pb_a == 35 && env.pb_p1 == 4017 && env.pb_p2 == 2651 && env.pb_p3 == 3125,
                      "M6: PLLB numbers from the formulas: a 35, P1 4017, P2 2651, P3 3125");
                check(env.ms1_div == 72 && env.ms1_p1 == 8704, "M6: multisynth 1: divide 72, P1 8704");
            end
            env.compare_logs(0, 0, "M6");
            check(env.cmp_err == 0, "M6: register writes in order with tabulated values");
            check_final_regs;
            check(n_bad_reg == 0, "M6: final register contents");
            check_clock(me);
            check_clk1(adc);
            check_flag_regs;
            $display("M6 mode %0d wide %0d dvi %0d audio_adc %0d: 0xAF 0x%02h, CLK0 %0.6f MHz, CLK1 %0.6f MHz (%0.4f ppm), %0d Si5351 writes",
                     m, w, dvi, adc, env.adv.u_s.mem[8'hAF], env.si.freq_hz / 1.0e6, env.si.freq1_hz / 1.0e6, f1e, env.si.u_s.n_log);
            common_checks;
        end

        // ------------------------------------------------ M7 a flag changes while running
        $display("M7 at %0t", $time);
        dvi = 1'b0; adc = 1'b0;
        for (k = 0; k < 6; k = k + 1) begin
            m = k; w = (k == 1) ? 1 : 0;
            mode = m; wide = w;
            reset_ctrl;
            env.wait_ready(300.0e6);
            check(!env.to_flag && st_ready, "M7: ready");
            check_clk1(1'b0);
            check_flag_regs;
            // audio clock on
            a0 = env.adv.u_s.n_log; s0 = env.si.u_s.n_log; env.pix_rise_seen = 1'b0;
            adc = 1'b1;
            flag_restart(m, w);
            // DVI on
            a0 = env.adv.u_s.n_log; s0 = env.si.u_s.n_log; env.pix_rise_seen = 1'b0;
            dvi = 1'b1;
            flag_restart(m, w);
            // audio clock off again: CLK1 is switched off, DVI stays
            a0 = env.adv.u_s.n_log; s0 = env.si.u_s.n_log; env.pix_rise_seen = 1'b0;
            adc = 1'b0;
            flag_restart(m, w);
            // DVI off again: 0xAF goes back to HDMI
            a0 = env.adv.u_s.n_log; s0 = env.si.u_s.n_log; env.pix_rise_seen = 1'b0;
            dvi = 1'b0;
            flag_restart(m, w);
            $display("M7 mode %0d: audio clock on / DVI on / audio clock off / DVI off, each one restarted the sequence", m);
        end
        // both flags at once, in an HD mode
        mode = 3'd4; wide = 1'b0;
        reset_ctrl;
        env.wait_ready(300.0e6);
        a0 = env.adv.u_s.n_log; s0 = env.si.u_s.n_log; env.pix_rise_seen = 1'b0;
        dvi = 1'b1; adc = 1'b1;
        flag_restart(3'd4, 1'b0);
        // and back
        a0 = env.adv.u_s.n_log; s0 = env.si.u_s.n_log; env.pix_rise_seen = 1'b0;
        dvi = 1'b0; adc = 1'b0;
        flag_restart(3'd4, 1'b0);
        // a second change in the middle of programming
        a0 = env.adv.u_s.n_log; s0 = env.si.u_s.n_log; env.pix_rise_seen = 1'b0;
        adc = 1'b1;
        env.wait_pix_rise(300000.0);
        check(!env.to_flag, "M7: audio clock on: restart");
        #(1.5 * 40.0 * t_ms);
        dvi = 1'b1;
        env.wait_ready(300.0e6);
        check(!env.to_flag && st_ready, "M7: ready after a flag change in the middle of programming");
        env.build_exp(3'd4, 1'b0);
        check_final_regs;
        check(n_bad_reg == 0, "M7: final registers belong to the last flags");
        check_clock(3'd4);
        check_clk1(1'b1);
        check_flag_regs;
        common_checks;
        dvi = 1'b0; adc = 1'b0;

        finish_tb("tb_modes");
    end
endmodule
