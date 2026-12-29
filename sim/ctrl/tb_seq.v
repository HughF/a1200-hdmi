`timescale 1ns/1fs
// tb_seq - the programming sequence at the real I2C timing (about 98 kHz):
//   power-up of mode 0: 200 ms wait, every register write of both chips in order
//   and value against the tables, pixel clock within 1 ppm, pix_rst_req only
//   released with the clock running, I2C bus legality (standard-mode times)
//   NACK handling: transient NACKs are retried (up to 3 times), a device that is
//   absent gives a sticky st_i2c_err after exactly 4 attempts and the whole
//   sequence is retried every T_RETRY (1 s); recovery when the device comes back
//   clock stretching by both devices
// Times are real except that a "millisecond" of the control block is 2000 clocks
// (70.5 us) so that the 200 ms and 1 s waits do not dominate the run time.
module tb_seq;
    `include "tb_ctrl.vh"

    reg        rst = 1'b1;
    reg  [2:0] mode = 3'd0;
    reg        wide = 1'b0;
    reg        hpd  = 1'b1;
    wire       clk28, clk_pix, pix_rst_req, st_hpd, st_ready, st_frame_locked, st_free_run, st_i2c_err, st_seq_err;
    wire signed [19:0] dbg_trim;

    localparam integer MSD = 2000;
    ctrl_env #(.MS_DIV(MSD), .I2C_DIV(71), .STRETCH_MAX(20 * MSD), .VID_EN(0), .SCALE(1.0)) env (
        .rst(rst), .mode(mode), .cfg_wide(wide), .cfg_dvi(1'b0), .cfg_audio_adc(1'b0), .lock_phase(21'd0), .hpd(hpd),
        .en_in(1'b0), .in_hold(1'b0), .in_locked(1'b0), .lines_a(10'd313), .lines_b(10'd313), .line_ticks(12'd1816),
        .clk28(clk28), .clk_pix(clk_pix), .pix_rst_req(pix_rst_req), .st_hpd(st_hpd), .st_ready(st_ready),
        .st_frame_locked(st_frame_locked), .st_free_run(st_free_run), .st_i2c_err(st_i2c_err),
        .st_seq_err(st_seq_err), .dbg_trim(dbg_trim)
    );

    real    t_rel, t_first, t_pix_rel, t_err1, t_act2;
    reg     act_seen;
    initial begin act_seen = 1'b1; t_first = 0.0; end
    always @(negedge env.scl) if (!act_seen) begin act_seen = 1'b1; t_first = $realtime; end

    // reset in a quiet moment (a reset in the middle of a transaction is T5)
    task reset_ctrl;
        begin
            while (!(env.scl === 1'b1 && env.sda === 1'b1)) @(posedge clk28);
            if (env.dut.u_i2c.busy) env.mon.resync;
            rst = 1'b1;
            repeat (8) @(posedge clk28);
            env.clear_logs;
            env.mark_t0;
            act_seen = 1'b0;
            rst = 1'b0;
            t_rel = $realtime;
        end
    endtask

    always @(negedge pix_rst_req) t_pix_rel = $realtime;

    real    t_ms, t_si_en;
    initial t_ms = MSD * 2.0 * (0.5e9 / 28375160.0);      // one control-block millisecond in ns

    task common_checks;
        input [255:0] tag;
        begin
            check(env.mon.errors == 0, "I2C bus: no protocol or timing violation");
            check(env.si.viol == 0, "Si5351 model: no violation");
            check(env.adv.viol == 0, "ADV7513 model: no violation");
            check(env.inv_fail == 0, "pixel clock valid whenever pix_rst_req is low");
        end
    endtask

    integer i, n_s0, n_start_e;
    real    fe;

    initial begin
        #(2000000000.0);                       // 2 s; the run ends at 0.5 s
        $display("FAIL tb_seq: watchdog");
        $finish;
    end

    initial begin
        repeat (20) @(posedge clk28);

        // ------------------------------------------------ T1 power-up, mode 0, 4:3
        reset_ctrl;
        env.wait_ready(400.0e6);
        check(!env.to_flag && st_ready, "T1: ready after power-up");
        check(!st_i2c_err && !st_seq_err, "T1: no error flags");
        check(st_hpd, "T1: st_hpd");
        check(t_first - t_rel >= 200.0 * t_ms, "T1: no bus activity during the 200 ms wait");
        check(t_first - t_rel <= 201.0 * t_ms + 2000.0, "T1: the sequence starts when the 200 ms are over");
        $display("T1: first bus activity %0.3f ms after reset (200 control ms = %0.3f ms)", (t_first - t_rel) / 1.0e6, 200.0 * t_ms / 1.0e6);
        env.build_exp(3'd0, 1'b0);
        env.compare_logs(0, 0, "T1");
        check(env.cmp_err == 0, "T1: every register write of both chips, in order, with the tabulated value");
        fe = (env.si.freq_hz - 27.0e6) / 27.0e6 * 1.0e6;
        $display("T1: pixel clock %0.6f MHz (%0.3f ppm from 27 MHz), VIC 0x%02h", env.si.freq_hz / 1.0e6, fe, env.adv.u_s.mem[8'h3C]);
        check(fe < 1.0 && fe > -1.0, "T1: pixel clock within 1 ppm of 27 MHz");
        check(env.adv.u_s.mem[8'h3C] == 8'd17, "T1: VIC 17 (576p50 4:3)");
        t_si_en = env.si.u_s.log_t[env.si.u_s.n_log - 1];
        // the wait is 10 to 11 control ms from the moment the sequencer fetches its next entry; that is the
        // acknowledge clock and the STOP condition (about 0.3 control ms) after the logged write, and where
        // in the 1 ms tick the fetch falls depends on the length of the sequence
        check(t_pix_rel - t_si_en >= 10.0 * t_ms && t_pix_rel - t_si_en <= 11.5 * t_ms, "T1: pix_rst_req released T_CLK after the outputs were enabled");
        check(env.si.n_pll_resets == 1, "T1: exactly one PLL soft reset");
        common_checks("T1");
        env.mon.report;
        check(env.mon.per_min >= 10000.0, "T1: SCL period at least 10 us (<= 100 kHz)");
        check(env.mon.n_idle_clk >= 9, "T1: bus-clear clocks seen at the start");

        // ------------------------------------------------ T2 transient NACKs (<= 3 per transaction) are retried
        env.adv.u_s.nack_addr = 2;
        env.si.u_s.nack_data = 3;
        reset_ctrl;
        env.wait_ready(400.0e6);
        check(!env.to_flag && st_ready, "T2: ready despite NACKs");
        check(!st_i2c_err, "T2: no sticky error for NACKs within the retry limit");
        check(env.adv.u_s.n_addr_nack == 2 && env.si.u_s.n_data_nack == 3, "T2: the NACKs were really delivered");
        env.build_exp(3'd0, 1'b0);
        env.compare_logs(0, 0, "T2");
        check(env.cmp_err == 0, "T2: register writes complete and in order after retries");
        common_checks("T2");

        // ------------------------------------------------ T3 device absent: sticky error after 4 attempts, retry every second
        env.adv.u_s.absent = 1'b1;
        env.adv.u_s.nack_addr = 0; env.si.u_s.nack_data = 0;
        reset_ctrl;
        n_s0 = env.mon.n_start;
        while (!st_i2c_err) #(20000.0);
        t_err1 = $realtime;
        $display("T3: st_i2c_err after %0.3f ms, %0d START conditions", (t_err1 - t_rel) / 1.0e6, env.mon.n_start - n_s0);
        check(env.mon.n_start - n_s0 == 4, "T3: exactly 4 attempts (1 + 3 retries) before the error");
        check(!st_ready, "T3: not ready");
        check(pix_rst_req, "T3: pix_rst_req stays asserted");
        // the next try
        act_seen = 1'b0;
        #(200.0 * t_ms);
        check(act_seen == 1'b0 || (t_first - t_err1) > 900.0 * t_ms, "T3: nothing on the bus for the first 900 ms after the error");
        #(1100.0 * t_ms);
        $display("T3: bus activity again %0.3f ms (= %0.1f control ms) after the error", (t_first - t_err1) / 1.0e6, (t_first - t_err1) / t_ms);
        check((t_first - t_err1) >= 999.0 * t_ms && (t_first - t_err1) <= 1002.0 * t_ms, "T3: whole sequence retried 1000 ms after the error");
        check(st_i2c_err, "T3: error is sticky");
        // device comes back: the next retry brings the system up
        env.adv.u_s.absent = 1'b0;
        env.clear_logs;
        env.adv.u_s.n_log = 0;
        env.wait_ready(3000.0e6);
        check(!env.to_flag && st_ready, "T3: system comes up once the device is back");
        check(st_i2c_err, "T3: st_i2c_err stays set (sticky) until reset");
        env.adv.viol = 0;

        // ------------------------------------------------ T3b: Si5351 absent
        env.si.u_s.absent = 1'b1;
        reset_ctrl;
        n_s0 = env.mon.n_start;
        while (!st_i2c_err) #(20000.0);
        check(env.mon.n_start - n_s0 == 5, "T3b: Si5351 absent: one ADV7513 write, then 4 attempts at the Si5351, then error");
        check(pix_rst_req && !st_ready, "T3b: pix_rst_req asserted, not ready");
        env.si.u_s.absent = 1'b0;

        // ------------------------------------------------ T4 clock stretching by both devices
        env.adv.u_s.stretch_ns = 25000.0;
        env.si.u_s.stretch_ns = 25000.0;
        reset_ctrl;
        env.wait_ready(900.0e6);
        check(!env.to_flag && st_ready, "T4: ready with stretching devices");
        env.build_exp(3'd0, 1'b0);
        env.compare_logs(0, 0, "T4");
        check(env.cmp_err == 0, "T4: register writes unchanged with stretching");
        common_checks("T4");
        env.mon.report;
        env.adv.u_s.stretch_ns = 0.0; env.si.u_s.stretch_ns = 0.0;

        // ------------------------------------------------ T5 reset in the middle of an acknowledge
        // The slave is pulling SDA low for its ACK when the master is reset: SDA stays low
        // and SCL stops.  After the 200 ms wait the bus clear has to free it.
        rst = 1'b0;
        wait (env.adv.u_s.acking === 1'b1);
        env.mon.resync;                            // this reset is not a legal bus event
        rst = 1'b1;
        repeat (8) @(posedge clk28);
        check(env.sda === 1'b0, "T5: SDA is held low by the slave after the reset");
        env.clear_logs;
        env.mark_t0;
        rst = 1'b0;
        env.wait_ready(900.0e6);
        check(!env.to_flag && st_ready, "T5: ready after a reset that left SDA low");
        env.build_exp(3'd0, 1'b0);
        env.compare_logs(0, 0, "T5");
        check(env.cmp_err == 0, "T5: complete sequence after the bus was freed");
        common_checks("T5");

        // ------------------------------------------------ T6 Si5351 SYS_INIT never clears: sequence error after 100 polls
        // (forced high from here: the model's own SYSINIT_NS ran out long ago)
        force env.si.sys_init = 1'b1;
        env.si.status_update;
        reset_ctrl;
        n_s0 = env.si.u_s.n_rd;
        while (!st_seq_err) #(20000.0);
        t_err1 = $realtime;
        $display("T6: st_seq_err after %0.3f ms, %0d status reads", (t_err1 - t_rel) / 1.0e6, env.si.u_s.n_rd - n_s0);
        check(env.si.u_s.n_rd - n_s0 >= 100 && env.si.u_s.n_rd - n_s0 <= 102, "T6: the status bit is read 100 times (plus the last) before the error");
        check(!st_i2c_err && !st_ready && pix_rst_req, "T6: a status timeout is not an I2C error; not ready, pix_rst_req stays asserted");
        // the whole sequence is retried 1000 ms later, this time the bit clears
        release env.si.sys_init;
        env.si.sys_init = 1'b0;
        env.si.status_update;
        env.clear_logs;
        env.wait_ready(3000.0e6);
        check(!env.to_flag && st_ready, "T6: ready after the retry");
        check(st_seq_err && !st_i2c_err, "T6: st_seq_err is sticky");

        finish_tb("tb_seq");
    end
endmodule
