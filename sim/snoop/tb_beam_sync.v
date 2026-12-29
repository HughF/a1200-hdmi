// Self-checking testbench for beam_sync.
//
// Two copies of the same test core run one after the other inside one
// simulation: LINE = 80 (short lines, many frames) and LINE = 1816 (the true
// clk28 line length, one frame at a time to keep run time down).  The nominal
// line length is the DUT's LINE_NOM parameter; everything else (flywheel slack 8,
// MIN_SPACE = LINE/4, lock window 250..320, 16 missed strobes) is at its default.
//
// Method.  Each scenario is built first: a generator lays out lines (strobe
// address in the first slot of the line, STRLONG in the next slot of long
// lines, other random register writes - including addresses that alias the
// strobe addresses in their low bits, and a strobe address with reg_stb low -
// every few cycles) and an event model, written procedurally from the contract,
// turns the strobe list into the expected sequence of line_stb events with the
// expected value of every output at each one.  The scenario is then played into
// the DUT and compared: line_stb cycle, vcnt, vbl, frame_stb, frame_lines,
// interlaced, cur_long, pal, locked at each line; hcnt in the cycle after
// line_stb, in the cycle before the next line, and in between; stability of
// all outputs between lines.
//
// The event model only stands in for the DUT for the flywheel rules; for the
// ordinary scenarios its output is cross-checked against the *intended* structure
// the generator laid out (frame lengths, line numbers, line types), and the
// flywheel scenarios carry their own "anchor" assertions written directly from
// the contract (period prev+8, lock dropped by the 16th missing strobe, lock
// back after two good frames).
module tb_beam_sync_core #(parameter LINE = 80) (
    input  wire        clk,
    input  wire        go,
    output reg         done,
    output reg  [31:0] passes,
    output reg  [31:0] fails
);
    localparam FLY    = 8;
    localparam MINSP  = LINE / 4;
    localparam LENMAX = 2000;
    localparam OFF    = 3;                // strobe slot within the line
    localparam BIG    = 1 << 30;

    localparam T_EQU = 0, T_VBL = 1, T_HOR = 2;

    localparam NEV = 12000, NREC = 12000;

    // ---- DUT ---------------------------------------------------------
    reg         rst;
    reg         reg_stb;
    reg  [8:0]  reg_addr;
    wire        line_stb, vbl, frame_stb, interlaced, cur_long, pal, locked;
    wire [10:0] hcnt;
    wire [9:0]  vcnt, frame_lines;

    beam_sync #(.LINE_NOM(LINE)) dut (
        .clk28(clk), .rst(rst), .reg_stb(reg_stb), .reg_addr(reg_addr),
        .line_stb(line_stb), .hcnt(hcnt), .vcnt(vcnt), .vbl(vbl),
        .frame_stb(frame_stb), .frame_lines(frame_lines), .interlaced(interlaced),
        .cur_long(cur_long), .pal(pal), .locked(locked));

    // ---- scenario storage ----------------------------------------------
    integer ev_c [0:NEV-1];
    reg [8:0] ev_a [0:NEV-1];
    integer nev;

    integer r_c   [0:NREC-1];
    integer r_v   [0:NREC-1];
    reg     r_vbl [0:NREC-1];
    reg     r_fs  [0:NREC-1];
    integer r_fl  [0:NREC-1];
    reg     r_il  [0:NREC-1];
    reg     r_cl  [0:NREC-1];
    reg     r_pal [0:NREC-1];
    reg     r_lk  [0:NREC-1];
    reg     r_fly [0:NREC-1];
    integer nrec;

    // intended structure (one entry per generated line)
    integer i_fr  [0:NREC-1];
    integer i_idx [0:NREC-1];
    integer i_typ [0:NREC-1];
    integer ni;
    integer fN [0:255];
    integer nframes;

    // ---- event model state ---------------------------------------------
    integer m_last;          // cycle of last line_stb
    reg     m_armed, m_real_prev, m_prev_equ, m_started, m_have_prev, m_prev_good;
    integer m_exp, m_miss, m_vcnt, m_prev_len;
    integer m_fl; reg m_il, m_cl, m_pal, m_lk, m_vbl;

    task model_init;
        begin
            m_last = 0; m_armed = 0; m_real_prev = 0; m_prev_equ = 0; m_started = 0;
            m_have_prev = 0; m_prev_good = 0; m_exp = LINE; m_miss = 0; m_vcnt = 0;
            m_prev_len = 0; m_fl = 0; m_il = 0; m_cl = 0; m_pal = 0; m_lk = 0; m_vbl = 0;
            nrec = 0;
        end
    endtask

    task push_rec;
        input integer c;
        input fs;
        input fly;
        begin
            r_c[nrec] = c; r_v[nrec] = m_vcnt; r_vbl[nrec] = m_vbl; r_fs[nrec] = fs;
            r_fl[nrec] = m_fl; r_il[nrec] = m_il; r_cl[nrec] = m_cl; r_pal[nrec] = m_pal;
            r_lk[nrec] = m_lk; r_fly[nrec] = fly;
            nrec = nrec + 1;
        end
    endtask

    task emit_real;
        input integer c;
        input [8:0] a;
        integer p, len;
        reg fstart, good;
        begin
            p = c - m_last;
            if (m_armed && m_real_prev && p >= MINSP && p <= LENMAX) m_exp = p;
            m_last = c; m_armed = 1; m_real_prev = 1; m_miss = 0;
            fstart = (a == 9'h038) && !m_prev_equ;
            m_prev_equ = (a == 9'h038);
            m_vbl = (a == 9'h038) || (a == 9'h03A);
            if (fstart) begin
                if (m_started) begin
                    len = m_vcnt + 1; if (len > 1023) len = 1023;
                    m_fl = len; m_pal = (len > 288);
                    m_il = m_have_prev && (len != m_prev_len);
                    if (m_have_prev) begin
                        if (len > m_prev_len) m_cl = 0;
                        else if (len < m_prev_len) m_cl = 1;
                    end
                    m_prev_len = len; m_have_prev = 1;
                    good = (len >= 250 && len <= 320);
                    m_lk = good && m_prev_good;
                    m_prev_good = good;
                end
                m_started = 1;
                m_vcnt = 0;
            end else begin
                if (m_vcnt < 1023) m_vcnt = m_vcnt + 1;
            end
            push_rec(c, fstart, 0);
        end
    endtask

    task emit_fly;
        input integer c;
        begin
            m_last = c; m_real_prev = 0;
            if (m_miss < 16) m_miss = m_miss + 1;
            if (m_miss == 16) begin
                m_lk = 0; m_started = 0; m_have_prev = 0; m_prev_good = 0;
            end
            if (m_vcnt < 1023) m_vcnt = m_vcnt + 1;
            push_rec(c, 0, 1);
        end
    endtask

    // flywheel lines whose decision cycle is before cycle `ts`
    task flush_fly;
        input integer ts;
        begin
            while (m_armed && (m_last + m_exp + FLY - 1) < ts)
                emit_fly(m_last + m_exp + FLY);
        end
    endtask

    task model_strobe;
        input integer ts;
        input [8:0] a;
        begin
            if (a == 9'h038 || a == 9'h03A || a == 9'h03C) begin
                flush_fly(ts);
                if (!m_armed || (ts + 1 - m_last) >= MINSP)
                    emit_real(ts + 1, a);
            end
        end
    endtask

    // ---- generator ---------------------------------------------------
    integer gt;          // start cycle of the next line
    integer gline;       // global line counter (parity decides NTSC long lines)
    reg     dup_next;
    integer dup_off;     // distance of the duplicate strobe behind the real one

    task sched;
        input integer c;
        input [8:0] a;
        begin
            if (nev > 0 && c < ev_c[nev-1]) $display("  TB BUG: events out of order at %0d", c);
            ev_c[nev] = c; ev_a[nev] = a; nev = nev + 1;
            model_strobe(c, a);
        end
    endtask

    task gen_line;
        input integer typ;
        input present;
        input longl;
        input integer len;
        reg [8:0] a;
        begin
            a = (typ == T_EQU) ? 9'h038 : (typ == T_VBL) ? 9'h03A : 9'h03C;
            if (present) sched(gt + OFF, a);
            if (dup_next) begin
                sched(gt + OFF + dup_off, 9'h03C);     // a second strobe dup_off cycles behind
                dup_next = 1'b0;
            end
            if (longl)   sched(gt + OFF + 8, 9'h03E);
            gt = gt + len;
        end
    endtask

    // n_gen lines of a frame that has n_total lines: equ_n STREQU, vbl_n STRVBL,
    // rest STRHOR.  ntsc: odd global lines are long (LINE+8 cycles, STRLONG in
    // the slot after the strobe).
    task gen_frame;
        input integer n_total;
        input integer n_gen;
        input integer equ_n;
        input integer vbl_n;
        input ntsc;
        integer i, typ;
        reg longl;
        begin
            for (i = 0; i < n_gen; i = i + 1) begin
                typ = (i < equ_n) ? T_EQU : (i < equ_n + vbl_n) ? T_VBL : T_HOR;
                longl = ntsc && ((gline & 1) == 1);
                i_fr[ni] = nframes; i_idx[ni] = i; i_typ[ni] = typ;
                ni = ni + 1;
                gen_line(typ, 1'b1, longl, LINE + (longl ? 8 : 0));
                gline = gline + 1;
            end
            fN[nframes] = n_total;
            nframes = nframes + 1;
        end
    endtask

    // Leave a gap in which exactly nfly flywheel lines happen, then have the next
    // strobe arrive `extra` cycles after the last of them (call after a PAL line).
    task gen_gap;
        input integer nfly;
        input integer extra;
        begin
            gt = gt - LINE + 1 + nfly * (LINE + FLY) + extra;
        end
    endtask

    task scen_init;
        begin
            nev = 0; ni = 0; nframes = 0; gt = 20; gline = 0; dup_next = 0; dup_off = 5;
            model_init;
        end
    endtask

    // ---- player / monitor ------------------------------------------------
    integer errs, nerr_shown, ep;
    integer rd;
    integer last_obs;
    reg     have_last;
    reg [9:0] s_vcnt; reg s_vbl, s_il, s_cl, s_pal, s_lk; reg [9:0] s_fl;
    integer nline_obs;

    function [8:0] noise_addr;
        input integer c;
        integer h;
        reg [8:0] a;
        begin
            h = (c * 1103515245 + 12345) & 32'h7fffffff;
            h = h ^ (h >> 11);
            case (h % 12)
                0: a = 9'h138;  // aliases of $038 / $03A / $03C / $03E with other high bits
                1: a = 9'h0B8;
                2: a = 9'h13A;
                3: a = 9'h0BC;
                4: a = 9'h1BE;
                5: a = 9'h1FE;  // idle
                6: a = 9'h078;
                7: a = 9'h036;
                8: a = 9'h040;
                9: a = 9'h0AA;
                10: a = 9'h180;
                default: a = {h[16:9], 1'b0};
            endcase
            if (a == 9'h038 || a == 9'h03A || a == 9'h03C || a == 9'h03E) a = 9'h1FE;
            noise_addr = a;
        end
    endfunction

    task err;
        input [8*40-1:0] what;
        input integer c;
        begin
            errs = errs + 1;
            if (nerr_shown < 4) begin
                nerr_shown = nerr_shown + 1;
                $display("  [%0d] cycle %0d: %0s (rec %0d: exp c=%0d v=%0d vbl=%b fs=%b fl=%0d il=%b cl=%b pal=%b lk=%b | got v=%0d vbl=%b fs=%b fl=%0d il=%b cl=%b pal=%b lk=%b hcnt=%0d)",
                         LINE, c, what, rd, (rd < nrec) ? r_c[rd] : -1, (rd < nrec) ? r_v[rd] : -1,
                         (rd < nrec) ? r_vbl[rd] : 1'bx, (rd < nrec) ? r_fs[rd] : 1'bx,
                         (rd < nrec) ? r_fl[rd] : -1, (rd < nrec) ? r_il[rd] : 1'bx,
                         (rd < nrec) ? r_cl[rd] : 1'bx, (rd < nrec) ? r_pal[rd] : 1'bx,
                         (rd < nrec) ? r_lk[rd] : 1'bx,
                         vcnt, vbl, frame_stb, frame_lines, interlaced, cur_long, pal, locked, hcnt);
            end
        end
    endtask

    task play;
        input integer endc;
        integer e, nextc, next_ev, nz, mid;
        begin
            flush_fly(endc);
            errs = 0; nerr_shown = 0; ep = 0; rd = 0; have_last = 0; last_obs = -10; nline_obs = 0;
            rst = 1'b1; reg_stb = 1'b0; reg_addr = 9'h03C;
            nextc = (nrec > 0) ? r_c[0] : BIG;
            next_ev = (nev > 0) ? ev_c[0] : BIG;
            nz = 0; mid = BIG;
            for (e = 0; e < endc; e = e + 1) begin
                @(posedge clk);
                // ---- observe cycle e (outputs visible during cycle e) ----
                if (line_stb === 1'b1) begin
                    nline_obs = nline_obs + 1;
                    if (rd >= nrec) err("unexpected line_stb", e);
                    else begin
                        if (r_c[rd] != e) err("line_stb at wrong cycle", e);
                        else begin
                            if (vcnt !== r_v[rd]) err("vcnt", e);
                            if (vbl !== r_vbl[rd]) err("vbl", e);
                            if (frame_stb !== r_fs[rd]) err("frame_stb", e);
                            if (frame_lines !== r_fl[rd]) err("frame_lines", e);
                            if (interlaced !== r_il[rd]) err("interlaced", e);
                            if (cur_long !== r_cl[rd]) err("cur_long", e);
                            if (pal !== r_pal[rd]) err("pal", e);
                            if (locked !== r_lk[rd]) err("locked", e);
                        end
                        if (have_last && hcnt !== ((e - last_obs - 1 > 2047) ? 2047 : (e - last_obs - 1)))
                            err("hcnt at next line_stb", e);
                        rd = rd + 1;
                        nextc = (rd < nrec) ? r_c[rd] : BIG;
                    end
                    last_obs = e; have_last = 1;
                    s_vcnt = vcnt; s_vbl = vbl; s_il = interlaced; s_cl = cur_long;
                    s_pal = pal; s_lk = locked; s_fl = frame_lines;
                    mid = e + 1 + (LINE / 2);
                end else begin
                    if (frame_stb !== 1'b0) err("frame_stb without line_stb", e);
                    if (e == nextc) begin
                        err("missing line_stb", e);
                        rd = rd + 1;
                        nextc = (rd < nrec) ? r_c[rd] : BIG;
                    end
                    if (have_last && (e == last_obs + 1 || e == mid || e == nextc - 1)) begin
                        // hcnt: 0 in the cycle after line_stb, then +1 per cycle
                        if (hcnt !== ((e - last_obs - 1 > 2047) ? 2047 : (e - last_obs - 1)))
                            err("hcnt", e);
                        // all other outputs hold between lines
                        if (vcnt !== s_vcnt || vbl !== s_vbl || interlaced !== s_il ||
                            cur_long !== s_cl || pal !== s_pal || locked !== s_lk ||
                            frame_lines !== s_fl) err("output changed between lines", e);
                    end
                end
                // ---- drive cycle e+1 ----
                if (e < 7) rst <= (e + 1 < 6);
                if (e + 1 == next_ev) begin
                    reg_stb <= 1'b1; reg_addr <= ev_a[ep]; ep = ep + 1;
                    next_ev = (ep < nev) ? ev_c[ep] : BIG;
                    nz = nz - 1;
                end else if (nz <= 0 && e > 12) begin
                    reg_stb <= 1'b1; reg_addr <= noise_addr(e + 1); nz = 6;
                end else begin
                    reg_stb <= 1'b0; reg_addr <= 9'h03C;    // a strobe address, but reg_stb low
                    nz = nz - 1;
                end
            end
        end
    endtask

    task verdict;
        input [8*110-1:0] name;
        begin
            if (rd < nrec) begin
                errs = errs + 1;
                $display("  [%0d] %0d expected line_stb events never seen", LINE, nrec - rd);
            end
            if (errs == 0) begin
                $display("PASS [LINE=%0d] %0s (%0d lines)", LINE, name, nline_obs);
                passes = passes + 1;
            end else begin
                $display("FAIL [LINE=%0d] %0s (%0d errors)", LINE, name, errs);
                fails = fails + 1;
            end
        end
    endtask

    reg exp_cl_hold;

    // Cross-check the event model against the structure the generator intended
    // (valid only when no strobes were left out and no flywheel lines exist).
    task check_intended;
        input [8*110-1:0] name;
        integer j, f, bad, N1, N2;
        reg exp_cl, exp_lk, g1, g2;
        begin
            bad = 0;
            exp_cl_hold = 1'b0;
            if (nrec != ni) begin
                bad = bad + 1;
                $display("  [%0d] intended %0d lines but model emitted %0d", LINE, ni, nrec);
            end else begin
                for (j = 0; j < ni; j = j + 1) begin
                    f = i_fr[j];
                    if (r_v[j] != i_idx[j]) bad = bad + 1;
                    if (r_vbl[j] != (i_typ[j] != T_HOR)) bad = bad + 1;
                    if (r_fs[j] != (i_idx[j] == 0)) bad = bad + 1;
                    if (r_fly[j]) bad = bad + 1;
                    N1 = (f >= 1) ? fN[f-1] : 0;
                    N2 = (f >= 2) ? fN[f-2] : 0;
                    if (r_fl[j] != N1) bad = bad + 1;
                    if (r_il[j] != ((f >= 2) && (N1 != N2))) bad = bad + 1;
                    if (r_pal[j] != ((f >= 1) && (N1 > 288))) bad = bad + 1;
                    g1 = (N1 >= 250 && N1 <= 320);
                    g2 = (N2 >= 250 && N2 <= 320);
                    exp_lk = (f >= 2) && g1 && g2;
                    if (r_lk[j] != exp_lk) bad = bad + 1;
                    if (f >= 2 && N1 != N2) exp_cl = (N1 < N2);
                    else if (f >= 2)        exp_cl = exp_cl_hold;
                    else                    exp_cl = 1'b0;
                    if (r_cl[j] != exp_cl) bad = bad + 1;
                    if (i_idx[j] == 0) exp_cl_hold = exp_cl;
                end
            end
            if (bad == 0) begin
                $display("PASS [LINE=%0d] %0s: expected values agree with the intended structure", LINE, name);
                passes = passes + 1;
            end else begin
                $display("FAIL [LINE=%0d] %0s: expected values disagree with the intended structure (%0d)", LINE, name, bad);
                fails = fails + 1;
            end
        end
    endtask

    // first run of consecutive flywheel lines in the records
    integer run_j0, run_n;
    task find_run;
        integer j;
        begin
            run_j0 = -1; run_n = 0;
            for (j = 0; j < nrec; j = j + 1) begin
                if (r_fly[j] && run_j0 < 0) run_j0 = j;
                if (run_j0 >= 0 && r_fly[j] && j == run_j0 + run_n) run_n = run_n + 1;
            end
        end
    endtask

    // the first run of flywheel lines: its length, spacing LINE+FLY, lock state
    task anchor_fly;
        input integer expect_n;
        input integer lock_was_up;
        integer j, k, bad3;
        begin
            find_run;
            bad3 = 0;
            for (k = 0; k < run_n; k = k + 1) begin
                j = run_j0 + k;
                if ((r_c[j] - r_c[j-1]) != LINE + FLY) bad3 = bad3 + 1;
                if (lock_was_up) begin
                    if (k + 1 < 16 && r_lk[j] !== 1'b1) bad3 = bad3 + 1;    // still locked
                    if (k + 1 >= 16 && r_lk[j] !== 1'b0) bad3 = bad3 + 1;   // dropped on the 16th
                end
            end
            if (run_n != expect_n || bad3 != 0) begin
                $display("FAIL [LINE=%0d] anchor: %0d flywheel lines (want %0d), %0d violations of period LINE+8 / lock-drop-on-16th", LINE, run_n, expect_n, bad3);
                fails = fails + 1;
            end else begin
                $display("PASS [LINE=%0d] anchor: %0d flywheel lines, each %0d cycles after the previous%0s", LINE, run_n, LINE + FLY,
                         lock_was_up ? ", locked held through the 15th and dropped on the 16th" : "");
                passes = passes + 1;
            end
        end
    endtask

    // ---- scenarios -------------------------------------------------------
    integer f;

    task run_pal_interlaced;
        input integer frames;
        begin
            scen_init;
            for (f = 0; f < frames; f = f + 1)
                gen_frame((f & 1) ? 312 : 313, (f & 1) ? 312 : 313, 3, 22, 0);
            check_intended("PAL interlaced 313/312");
            play(gt + 4 * LINE);
            verdict("PAL interlaced 313/312");
        end
    endtask

    task run_ntsc;
        input integer frames;
        input il;
        input integer tail;
        begin
            scen_init;
            for (f = 0; f < frames; f = f + 1)
                gen_frame(il ? ((f & 1) ? 262 : 263) : 262, il ? ((f & 1) ? 262 : 263) : 262, 3, 15, 1);
            gen_frame(262, tail, 3, 15, 1);     // start of one more frame
            if (il) check_intended("NTSC interlaced 263/262, STRLONG on alternate lines");
            else    check_intended("NTSC non-interlaced 262, STRLONG on alternate lines");
            play(gt + 4 * LINE);
            if (il) verdict("NTSC interlaced 263/262, STRLONG on alternate lines");
            else    verdict("NTSC non-interlaced 262, STRLONG on alternate lines");
        end
    endtask

    integer mi;
    initial begin
        done = 0; passes = 0; fails = 0; rst = 1; reg_stb = 0; reg_addr = 9'h1FE;
        exp_cl_hold = 0;
        wait (go);
        @(posedge clk);

        // --- idle after reset: no strobes, no flywheel, hcnt counts and saturates
        begin : idle_test
            integer e, bad, nl, ex;
            bad = 0; nl = 0;
            rst = 1'b1; reg_stb = 1'b0;
            for (e = 0; e < 2400; e = e + 1) begin
                @(posedge clk);
                rst <= (e + 1 < 6);
                // noise, STRLONG and strobe addresses without reg_stb; never a real strobe
                reg_stb <= (((e + 1) % 8) == 5);
                reg_addr <= (((e + 1) % 64) == 5) ? 9'h03E : ((((e + 1) % 8) == 5) ? noise_addr(e + 1) : 9'h038);
                if (e > 8 && line_stb !== 1'b0) nl = nl + 1;
                if (e > 8 && frame_stb !== 1'b0) nl = nl + 1;
                ex = (e - 6 > 2047) ? 2047 : (e - 6);
                if (e >= 8 && hcnt !== ex) bad = bad + 1;
            end
            if (nl == 0 && bad == 0) begin
                $display("PASS [LINE=%0d] no line without a real strobe (noise, aliases, STRLONG, reg_stb low ignored); hcnt counts from 0 and saturates at 2047", LINE);
                passes = passes + 1;
            end else begin
                $display("FAIL [LINE=%0d] idle behaviour (%0d spurious, %0d hcnt errors)", LINE, nl, bad);
                fails = fails + 1;
            end
        end

        // --- a lone strobe after reset, then nothing: the flywheel starts from the
        // nominal line length, first line exactly LINE_NOM + 8 cycles after the
        // strobe's line_stb; strobes then return
        scen_init;
        gen_line(T_HOR, 1'b1, 1'b0, LINE);
        gen_gap(6, 3);
        begin : lone
            integer i;
            for (i = 0; i < 6; i = i + 1) gen_line(T_HOR, 1'b1, 1'b0, LINE);
        end
        flush_fly(gt + 4 * LINE);
        anchor_fly(6, 0);
        play(gt + 4 * LINE);
        verdict("lone strobe after reset, 6 flywheel lines at LINE_NOM + 8, strobes back");

        if (LINE > 500) begin
            // ---- true line length (1816 clk28 cycles = 227 CCK) ----
            // PAL: one 312-line frame and the start of the next, then 20 lines
            // with no strobes (flywheel at 1824), then strobes again.
            scen_init;
            gen_frame(312, 312, 3, 22, 0);
            gen_frame(312, 4, 3, 22, 0);                 // start of the next frame
            check_intended("PAL 312-line frame at 1816 cycles per line");
            gen_gap(20, LINE / 2);
            begin : back_long
                integer i;
                for (i = 0; i < 8; i = i + 1) gen_line(T_HOR, 1'b1, 1'b0, LINE);
            end
            flush_fly(gt + 4 * LINE);
            anchor_fly(20, 0);
            play(gt + 4 * LINE);
            verdict("PAL frame + 20 lines with no strobes at 1816 cycles per line");

            // NTSC: lines alternate 1816 / 1824 (227 / 228 CCK), STRLONG on the long ones
            run_ntsc(1, 0, 4);

            // A line period that creeps up 7 cycles per line (never enough to start a
            // flywheel line, so the expected length follows it) stops following at
            // LEN_MAX = 2000: once the lines are longer the flywheel runs in
            // between the strobes.  Then the strobes stop and the flywheel takes over
            // with the capped length.
            scen_init;
            begin : creep
                integer k;
                for (k = 0; k < 42; k = k + 1) gen_line(T_HOR, 1'b1, 1'b0, LINE + 7 * k);
                for (k = 0; k < 4; k = k + 1)  gen_line(T_HOR, 1'b1, 1'b0, 2100);
            end
            gt = gt + 6500;                              // about three flywheel lines
            begin : creep_back
                integer k;
                for (k = 0; k < 4; k = k + 1) gen_line(T_HOR, 1'b1, 1'b0, LINE);
            end
            flush_fly(gt + 4 * LINE);
            play(gt + 4 * LINE);
            verdict("line period creeping up past LEN_MAX = 2000, then no strobes");
        end else begin
            // ---- short lines ----
            // PAL, two frames then the start of a third: lock is up; then 20 lines
            // with no strobes; then three frames again
            scen_init;
            gen_frame(312, 312, 3, 22, 0);
            gen_frame(312, 312, 3, 22, 0);
            gen_frame(312, 30, 3, 22, 0);
            check_intended("PAL non-interlaced 312-line frames");
            gen_gap(20, LINE / 2);
            begin : back_short
                integer i, k;
                for (k = 0; k < 3; k = k + 1)
                    for (i = 0; i < 312; i = i + 1)
                        gen_line((i < 3) ? T_EQU : (i < 25) ? T_VBL : T_HOR, 1'b1, 1'b0, LINE);
                for (i = 0; i < 5; i = i + 1)
                    gen_line((i < 3) ? T_EQU : T_VBL, 1'b1, 1'b0, LINE);
            end
            flush_fly(gt + 4 * LINE);
            anchor_fly(20, 1);
            begin : relock
                // lock must stay low until the third frame start after the strobes returned
                integer j, nfs, bad6;
                nfs = 0; bad6 = 0;
                find_run;
                for (j = run_j0 + run_n; j < nrec && !r_fly[j]; j = j + 1) begin
                    if (r_fs[j]) nfs = nfs + 1;
                    if (nfs < 3 && r_lk[j] !== 1'b0) bad6 = bad6 + 1;
                    if (nfs >= 3 && r_lk[j] !== 1'b1) bad6 = bad6 + 1;
                end
                if (bad6 == 0 && nfs == 4) begin
                    $display("PASS [LINE=%0d] anchor: lock returns exactly at the third frame start after the strobes came back", LINE);
                    passes = passes + 1;
                end else begin
                    $display("FAIL [LINE=%0d] anchor: lock re-acquisition (%0d bad, %0d frame starts)", LINE, bad6, nfs);
                    fails = fails + 1;
                end
            end
            play(gt + 4 * LINE);
            verdict("PAL frames, signal removed for 20 lines, restored");

            run_pal_interlaced(6);
            run_ntsc(4, 0, 4);
            run_ntsc(5, 1, 4);

            // --- runs of missing strobes in one frame; lock must be kept
            scen_init;
            for (f = 0; f < 5; f = f + 1) begin : hand
                integer i, typ; reg present;
                for (i = 0; i < 312; i = i + 1) begin
                    typ = (i < 3) ? T_EQU : (i < 25) ? T_VBL : T_HOR;
                    present = 1'b1;
                    if (f == 3 && (i == 60 || i == 61 || (i >= 150 && i <= 154) || i == 10)) present = 1'b0;
                    gen_line(typ, present, 1'b0, LINE);
                end
                fN[f] = 312;
            end
            begin : chk_lock
                integer j, bad2, nfly;
                bad2 = 0; nfly = 0;
                for (j = 0; j < nrec; j = j + 1) if (r_fly[j]) nfly = nfly + 1;
                if (nrec != 5 * 312) bad2 = bad2 + 1;
                if (nfly != 1 + 2 + 5 + 0 + 0 - 0) bad2 = bad2 + 1;    // lines 10, 60, 61, 150-154 -> 8 flywheel lines
                for (j = 0; j < nrec && j < 5 * 312; j = j + 1) begin
                    if (r_v[j] != (j % 312)) bad2 = bad2 + 1;             // line numbers continue through the gaps
                    if (r_vbl[j] != ((j % 312) < 25)) bad2 = bad2 + 1;     // a missing STRVBL line still reads as VBL
                    if (j >= 2 * 312 && r_lk[j] !== 1'b1) bad2 = bad2 + 1;
                    if (j >= 312 && r_fl[j] != 312) bad2 = bad2 + 1;
                end
                if (bad2 != 0) begin
                    $display("FAIL [LINE=%0d] anchor: through missing strobes (%0d violations, %0d flywheel lines)", LINE, bad2, nfly);
                    fails = fails + 1;
                end else begin
                    $display("PASS [LINE=%0d] anchor: 8 flywheel lines, vcnt continues, frame length stays 312, lock kept through runs of 1, 2 and 5 missing strobes", LINE);
                    passes = passes + 1;
                end
            end
            play(gt + 4 * LINE);
            verdict("PAL, missing strobes at lines 10, 60-61, 150-154 of frame 3");

            // --- 15 missing lines only: lock is kept
            scen_init;
            gen_frame(312, 312, 3, 22, 0);
            gen_frame(312, 312, 3, 22, 0);
            gen_frame(312, 30, 3, 22, 0);
            gen_gap(15, LINE / 2);
            begin : keep
                integer i;
                for (i = 0; i < 40; i = i + 1)
                    gen_line(T_HOR, 1'b1, 1'b0, LINE);
            end
            flush_fly(gt + 4 * LINE);
            begin : keep_anchor
                integer j, nf, bad4;
                bad4 = 0;
                find_run;
                nf = run_n;
                for (j = 0; j < run_j0 + run_n + 5; j = j + 1)
                    if (j >= 2 * 312 && r_lk[j] !== 1'b1) bad4 = bad4 + 1;
                if (nf == 15 && bad4 == 0) begin
                    $display("PASS [LINE=%0d] anchor: 15 consecutive flywheel lines keep lock", LINE);
                    passes = passes + 1;
                end else begin
                    $display("FAIL [LINE=%0d] anchor: expected 15 flywheel lines (%0d) and lock kept (%0d bad)", LINE, nf, bad4);
                    fails = fails + 1;
                end
            end
            play(gt + 4 * LINE);
            verdict("15 missing strobes then restored: lock kept");

            // --- lock window edges: 249 no, 250 yes, 320 yes, 321 no
            scen_init;
            gen_frame(249, 249, 3, 10, 0);
            gen_frame(249, 249, 3, 10, 0);
            gen_frame(250, 250, 3, 10, 0);
            gen_frame(250, 250, 3, 10, 0);        // locked from the first line of the next frame
            gen_frame(320, 320, 3, 22, 0);
            gen_frame(321, 321, 3, 22, 0);        // 321 lines: lock drops at the next frame start
            gen_frame(250, 250, 3, 10, 0);
            gen_frame(250, 250, 3, 10, 0);
            gen_frame(250, 20, 3, 10, 0);
            check_intended("lock window edges 249/250/320/321");
            play(gt + 4 * LINE);
            verdict("lock window edges 249/250/320/321");

            // --- duplicate strobe close behind the real one is ignored
            scen_init;
            gen_frame(312, 312, 3, 22, 0);
            gen_frame(312, 4, 3, 22, 0);
            begin : dup
                integer i;
                for (i = 0; i < 30; i = i + 1) begin
                    if (i == 10 || i == 20) dup_next = 1'b1;     // second strobe 5 cycles behind the real one
                    if (i == 12) begin dup_next = 1'b1; dup_off = 1; end   // in the very cycle line_stb is high
                    if (i == 14) begin dup_next = 1'b1; dup_off = 2; end   // the cycle after
                    if (i == 16) begin dup_next = 1'b1; dup_off = 3; end
                    if (i == 11 || i == 13 || i == 15 || i == 17) dup_off = 5;
                    gen_line(T_HOR, 1'b1, 1'b0, LINE);
                end
            end
            flush_fly(gt + 4 * LINE);
            begin : dup_anchor
                integer j, bad5;
                bad5 = 0;
                for (j = 1; j < nrec; j = j + 1)
                    if (!r_fly[j] && r_c[j] - r_c[j-1] != LINE && j > 312 + 5) bad5 = bad5 + 1;
                if (bad5 == 0) begin
                    $display("PASS [LINE=%0d] anchor: duplicate strobes (1, 2, 3, 5 cycles behind) leave the line period at %0d", LINE, LINE);
                    passes = passes + 1;
                end else begin
                    $display("FAIL [LINE=%0d] anchor: duplicate strobes changed the line period (%0d)", LINE, bad5);
                    fails = fails + 1;
                end
            end
            play(gt + 4 * LINE);
            verdict("duplicate strobes 1, 2, 3 and 5 cycles after the real one");

            // --- strobes landing on the cycles around a flywheel decision: the
            // flywheel line (decision at C, line_stb at C+1) wins from C+1 on,
            // a real strobe in cycle C itself takes the line
            scen_init;
            gen_frame(312, 312, 3, 22, 0);
            gen_frame(312, 4, 3, 22, 0);
            begin : coinc
                integer e, i;
                for (e = -2; e <= 2; e = e + 1) begin
                    gen_gap(1, e);
                    for (i = 0; i < 3; i = i + 1) gen_line(T_HOR, 1'b1, 1'b0, LINE);
                end
            end
            flush_fly(gt + 4 * LINE);
            play(gt + 4 * LINE);
            verdict("strobes arriving 2 cycles before to 2 cycles after a flywheel decision");

            // --- PAL / NTSC threshold: pal = frame_lines > 288
            scen_init;
            gen_frame(288, 288, 3, 10, 0);
            gen_frame(289, 289, 3, 10, 0);
            gen_frame(287, 287, 3, 10, 0);
            gen_frame(290, 290, 3, 10, 0);
            gen_frame(288, 288, 3, 10, 0);
            gen_frame(288, 20, 3, 10, 0);
            check_intended("pal threshold: 288 lines is not PAL, 289 is");
            play(gt + 4 * LINE);
            verdict("pal threshold: 288 lines is not PAL, 289 is");
        end

        done = 1;
    end
endmodule

module tb_beam_sync;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg go_a = 1'b0, go_b = 1'b0;
    wire done_a, done_b;
    wire [31:0] pa, fa, pb, fb;

    tb_beam_sync_core #(.LINE(80))   short_lines (.clk(clk), .go(go_a), .done(done_a), .passes(pa), .fails(fa));
    tb_beam_sync_core #(.LINE(1816)) true_lines  (.clk(clk), .go(go_b), .done(done_b), .passes(pb), .fails(fb));

    initial begin
        go_a = 1'b1;
        wait (done_a);
        @(posedge clk);
        go_b = 1'b1;
        wait (done_b);
        $display("beam_sync: %0d checks passed, %0d failed", pa + pb, fa + fb);
        if (fa + fb == 0) $display("PASS tb_beam_sync all");
        else              $display("FAIL tb_beam_sync");
        $finish;
    end
endmodule
