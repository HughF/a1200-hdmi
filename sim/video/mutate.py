#!/usr/bin/env python3
"""Mutation test of the video gateware and its testbenches.

For every mutant: copy rtl/ to a scratch directory, apply one small realistic bug
to a copy of the source, run the simulations against that copy (make RTL=...) and
check that the test-bench notices.  The real rtl/ is never touched.

  python3 -I mutate.py              run every mutant, print a table
  python3 -I mutate.py L04 C05      run only the named mutants
  python3 -I mutate.py --list       list the mutants

A mutant is CAUGHT when a run prints a FAIL line, does not print its
"ALL TESTS PASSED" line, hangs, or the CDC lint reports a violation.  Cheap runs
come first; the next one is only started when the previous did not notice.

Expected escapes are marked "equivalent": the change cannot be seen at the ports
at the clock rate used (the reason is given), so there is nothing to detect.

One simulation at a time, at nice 19.
"""
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
RTL = os.path.abspath(os.path.join(HERE, "..", "..", "rtl"))
SCRATCH = os.environ.get("MUT_DIR", "/tmp/mutation_work_a1200_video")   # only the mutant directories below it are ever removed

LISA = "video/lisa_capture.v"
FS = "video/framestore.v"
CTRL = "video/sdram_ctrl.v"
PX = "common/pulse_xing.v"
S2 = "common/sync2.v"
RS = "common/rst_sync.v"

# target sequences (make targets, cheap first)
T_LISA = ["lint", "capture"]
T_FS = ["lint", "fsq", "fsc", "fsb", "fs_d"]
T_LINT = ["lint", "fsq", "fsb"]


class Mut:
    def __init__(self, mid, path, edits, desc, targets, equivalent=None):
        self.mid, self.path, self.edits, self.desc = mid, path, edits, desc
        self.targets, self.equivalent = targets, equivalent


MUTS = []


def M(mid, path, old, new, desc, targets, equivalent=None):
    edits = [(old, new)] if isinstance(old, str) else old
    MUTS.append(Mut(mid, path, edits, desc, targets, equivalent))


# ---------------------------------------------------------------- lisa_capture
M("L01", LISA, "(hcnt == cfg_h_start) &", "(hcnt == cfg_h_start + 11'd1) &",
  "window starts one clock late", T_LISA)
M("L02", LISA, "cnt    <= cfg_h_width - 11'd1;", "cnt    <= cfg_h_width;",
  "window one pixel too wide", T_LISA)
M("L03", LISA, "s1_px   <= blank_i ? 24'd0 : rgb_i;", "s1_px   <= rgb_i;",
  "blanking not forced to black", T_LISA)
M("L04", LISA, "wire       fld_now = ~cur_long ^ cfg_field_swap;",
  "wire       fld_now = cur_long ^ cfg_field_swap;",
  "field order inverted", T_LISA)
M("L05", LISA, "wire       fld_now = ~cur_long ^ cfg_field_swap;",
  "wire       fld_now = ~cur_long;",
  "cfg_field_swap ignored", T_LISA)
M("L06", LISA, "wire       il_now  = interlaced & ~cfg_force_prog;",
  "wire       il_now  = interlaced;",
  "cfg_force_prog ignored", T_LISA)
M("L07", LISA, "locked & in_v & (cfg_h_width != 11'd0);",
  "in_v & (cfg_h_width != 11'd0);",
  "locked ignored", T_LISA)
M("L08", LISA, "(vdiff[9:0] < fr_vr)", "(vdiff[9:0] <= fr_vr)",
  "one row too many (<= instead of <)", T_LISA)
M("L09", LISA, "{vdiff[8:0], fr_il & fr_fld}", "{vdiff[8:0], fr_fld}",
  "field bit applied to progressive frames too", T_LISA)
M("L10", LISA, "if (frame_stb | relatch) begin", "if (frame_stb) begin",
  "no second latch one cycle after frame_stb", T_LISA)
M("L11", LISA, "st_interlaced <= il_now;", "st_interlaced <= interlaced;",
  "st_interlaced ignores cfg_force_prog", T_LISA)
M("L12", LISA, "{vdiff[8:0], fr_il & fr_fld}", "{vdiff[8:0], il_now & fr_fld}",
  "interlace taken live instead of latched at frame_stb", T_LISA)
M("L13", LISA, "{1'b0, vcnt} - {1'b0, fr_vs}", "{1'b0, vcnt} - {1'b0, cfg_v_start}",
  "cfg_v_start used live instead of latched", T_LISA)
M("L14", LISA, "{vdiff[8:0], fr_il & fr_fld}", "{vdiff[8:0] + 9'd1, fr_il & fr_fld}",
  "row number off by one", T_LISA)
M("L15", LISA, "wr_line_end <= end_q | ab2;", "wr_line_end <= end_q;",
  "line not closed when the next line_stb comes early", T_LISA)
M("L16", LISA, "locked & in_v & (cfg_h_width != 11'd0);", "locked & in_v;",
  "zero width not handled", T_LISA)
M("L17", LISA, "active <= ~one_w;", "active <= 1'b1;",
  "one-pixel window runs on", T_LISA)
M("L18", LISA, "s1_last <= start ? one_w : (cnt == 11'd1);",
  "s1_last <= start ? one_w : (cnt == 11'd2);",
  "wr_line_end one pixel early", T_LISA)
M("L19", LISA, "{vdiff[8:0], fr_il & fr_fld}", "{vdiff[8:0], fr_il & fld_now}",
  "field taken live instead of latched at frame_stb", T_LISA)

# ------------------------------------------------------------------ framestore
M("F01", FS, "{buf_w, e_ptr_w} : e_ptr_w;", "{~buf_w, e_ptr_w} : e_ptr_w;",
  "write RAM buffer select inverted", T_FS)
M("F02", FS, "if (PP)     dbuf_w    <= ~dbuf_w;", "if (PP)     dbuf_w    <= dbuf_w;",
  "done pulse always clears the same buffer", T_FS)
M("F03", FS, "if (PP) buf_w <= ~buf_w;", "if (PP) buf_w <= buf_w;",
  "write side never switches buffer", T_FS)
M("F04", FS,
  "                    wr_overrun <= 1'b1;\n                    open_w     <= 1'b0;",
  "                    wr_overrun <= 1'b1;\n                    open_w     <= 1'b1;",
  "overrun line is not dropped (written into the full buffer)", T_FS)
M("F05", FS, "rq_bank_p <= rd_bank;", "rq_bank_p <= 1'b0;",
  "rd_bank ignored", T_FS)
M("F06", FS, ".waddr({rb_bank_m, rb_addr_m})", ".waddr({1'b0, rb_addr_m})",
  "read RAM: both banks go to bank 0", T_FS)
M("F07", FS,
  "if (buf_w) lq1_w <= wr_line;\n                    else       lq0_w <= wr_line;",
  "if (buf_w) lq0_w <= wr_line;\n                    else       lq1_w <= wr_line;",
  "line numbers of the two buffers swapped", T_FS)
M("F08", FS, "wire [10:0] e_ptr_w    = wr_line_stb ? 11'd0 : ptr_w;",
  "wire [10:0] e_ptr_w    = ptr_w;",
  "pixel in the same cycle as wr_line_stb goes to the old address", T_FS)
M("F09", FS,
  "            end_pulse_w <= 1'b0;\n\n            if (wr_done_w) begin",
  "            end_pulse_w <= 1'b0;\n            wr_overrun  <= 1'b0;\n\n            if (wr_done_w) begin",
  "wr_overrun not sticky", T_FS)
M("F10", FS, "wr_overrun <= 1'b1;", "wr_overrun <= 1'b0;",
  "wr_overrun never set", T_FS)
M("F11", FS, "if (wr_line_end && e_open_w) begin", "if (wr_line_end) begin",
  "wr_line_end of a dropped line still queues a write", T_FS)
M("F12", FS,
  "if (dbuf_w) full_w[1] <= 1'b0;\n                else        full_w[0] <= 1'b0;",
  "full_w <= 2'b00;",
  "done pulse frees both buffers", T_FS)
M("F13", FS, ".rd_line(rq_line_p), .rd_bank(rq_bank_p),", ".rd_line(rd_line), .rd_bank(rd_bank),",
  "rd_line/rd_bank go straight from clk_pix into clk_mem (no qualified latch)", T_FS)
M("F14", FS, ".rd_req(rd_req_m), .rd_line(rq_line_p)", ".rd_req(rd_req), .rd_line(rq_line_p)",
  "rd_req goes straight from clk_pix into clk_mem (no pulse_xing)", T_FS)
M("F15", FS, ".raddr({rd_sel, rd_addr})", ".raddr({1'b0, rd_addr})",
  "rd_sel ignored", T_FS)
M("F16", FS, ".clk(clk_mem), .rst(rst_m),", ".clk(clk_mem), .rst(rst),",
  "asynchronous reset into the controller (no rst_sync)", T_FS)
M("F17", FS, "parameter integer INIT_US  = 200\n) (", "parameter integer INIT_US  = 100\n) (",
  "power-up wait 100 us instead of 200 us", T_FS)
M("F18", FS, "wire        cur_full_w = buf_w ? full_w[1] : full_w[0];",
  "wire        cur_full_w = buf_w ? full_w[0] : full_w[1];",
  "full flag of the wrong buffer", T_FS)
M("F19", FS, "wire        wbuf_we_w  = wr_px_stb & e_open_w;", "wire        wbuf_we_w  = wr_px_stb;",
  "pixels of a dropped line are written anyway", T_FS)

# --------------------------------------------------------------- common cells
M("K01", PX, "sync2 #(.W(1)) u_sync (.clk(clk_d), .d(tgl_s), .q(tgl_d));", "assign tgl_d = tgl_s;",
  "pulse_xing without synchroniser", T_LINT)
M("K02", S2, "assign q = s2;", "assign q = s1;",
  "sync2 with one flop", T_LINT)
M("K03", PX, "pulse_d <= tgl_d ^ tgl_prev_d;", "pulse_d <= tgl_d;",
  "pulse_xing without edge detector (level)", T_FS)
M("K04", PX,
  "        else if (pulse_s)\n            tgl_s <= ~tgl_s;",
  "        else\n            tgl_s <= pulse_s;",
  "pulse_xing passes the level, not a toggle (short pulses get lost)", T_FS)
M("K05", RS, "q <= {q[0], rst_in};", "q <= {q[0], 1'b0};",
  "rst_sync never asserts", T_LINT)

# --------------------------------------------------------------- sdram_ctrl
M("C01", CTRL,
  "pg_row  <= {rq_line, rj_pg[2]};\n                    pg_n    <= (|rj_rem[10:8]) ? 9'd256 :",
  "pg_row  <= {rq_line, rj_pg[2]};\n                    pg_n    <= (|rj_rem[10:8]) ? 9'd255 :",
  "read page of 255 words", T_FS)
M("C02", CTRL,
  "pg_row  <= {wj_line, wj_pg[2]};\n                    pg_n    <= (|wj_rem[10:8]) ? 9'd256 :",
  "pg_row  <= {wj_line, wj_pg[2]};\n                    pg_n    <= (|wj_rem[10:8]) ? 9'd255 :",
  "write page of 255 words", T_FS)
M("C03", CTRL,
  "wb_addr  <= wb_addr + 12'd1;\n                        bc       <= pg_n - 9'd1;",
  "wb_addr  <= wb_addr + 12'd1;\n                        bc       <= pg_n;",
  "write burst one word too long", T_FS)
M("C04", CTRL,
  "cap_n    <= pg_n;\n                        bc       <= pg_n - 9'd1;",
  "cap_n    <= pg_n;\n                        bc       <= pg_n - 9'd2;",
  "read burst terminated one clock early (last word lost)", T_FS)
M("C05", CTRL, "localparam integer RD_LAT = 5 + RD_EXTRA;", "localparam integer RD_LAT = 4 + RD_EXTRA;",
  "read capture one clock early", T_FS)
M("C06", CTRL, "localparam integer RD_LAT = 5 + RD_EXTRA;", "localparam integer RD_LAT = 6 + RD_EXTRA;",
  "read capture one clock late", T_FS)
M("C07", CTRL, "pg_bank <= rj_pg[1:0];", "pg_bank <= rj_pg[2:1];",
  "read bank sequence wrong", T_FS)
M("C08", CTRL, "pg_bank <= wj_pg[1:0];", "pg_bank <= wj_pg[2:1];",
  "write bank sequence wrong", T_FS)
M("C09", CTRL, "pg_row  <= {rq_line, rj_pg[2]};", "pg_row  <= {rq_line, 1'b0};",
  "read: pages 4,5 taken from the row of pages 0,1", T_FS)
M("C10", CTRL, "pg_row  <= {wj_line, wj_pg[2]};", "pg_row  <= {wj_line, 1'b0};",
  "write: pages 4,5 stored in the row of pages 0,1", T_FS)
M("C11", CTRL, "(N_RCD < 2) ? 2 : N_RCD;", "(N_RCD < 2) ? 2 : N_RCD - 1;",
  "tRCD one clock short", T_FS)
M("C12", CTRL, "(N_RP  < 2) ? 2 : N_RP;", "(N_RP  < 2) ? 2 : N_RP - 1;",
  "tRP one clock short", T_FS)
M("C13", CTRL, "(N_RAS < 1) ? 1 : N_RAS;", "(N_RAS < 1) ? 1 : N_RAS - 1;",
  "tRAS one clock short", T_FS)
M("C14", CTRL, "(N_RC  < 1) ? 1 : N_RC;", "(N_RC  < 1) ? 1 : N_RC - 2;",
  "tRC two clocks short", T_FS,
  equivalent="tRC = tRAS + tRP in the datasheet (42 + 18 = 60 ns) and the page FSM always waits "
             "tRAS before PRECHARGE and tRP before ACTIVATE, so ceil(tRAS) + ceil(tRP) >= ceil(tRC) "
             "at every clock; the tRC timer can never be the limiting one")
M("C15", CTRL, "(N_RFC < 1) ? 1 : N_RFC;", "(N_RFC < 1) ? 1 : N_RFC - 2;",
  "tRFC two clocks short", T_FS)
M("C16", CTRL,
  "sd_dqm <= 4'hF;\n                        tm_wr  <= C_WR - 2;\n                        st     <= S_WTAIL;",
  "sd_dqm <= 4'hF;\n                        sd_ras_n <= 1'b0; sd_cas_n <= 1'b1; sd_we_n <= 1'b0;\n"
  "                        sd_ba <= pg_bank; sd_a <= 11'h000; tm_blk <= C_RP - 1;\n"
  "                        wj_rem <= wj_rem - {2'b00, pg_n}; wj_pg <= wj_pg + 3'd1;\n"
  "                        st <= S_IDLE;",
  "tWR violated: PRECHARGE one clock after the last write word", T_FS)
M("C17", CTRL, "S_WTAIL: begin\n                sd_dqm <= 4'hF;", "S_WTAIL: begin\n                sd_dqm <= 4'h0;",
  "DQM low on the PRECHARGE edge of a write page", T_FS)
M("C18", CTRL, "sd_dqm <= 4'hF;\n                        tm_wr  <= C_WR - 2;",
  "sd_dqm <= 4'h0;\n                        tm_wr  <= C_WR - 2;",
  "DQM not raised after the last write word (junk written)", T_FS)
M("C19", CTRL, "ref_inc = 1'b1;", "ref_inc = 1'b0;",
  "refresh never requested", T_FS)
M("C20", CTRL, "(15625 * 1000) / PERIOD_PS;", "(31250 * 1000) / PERIOD_PS;",
  "refresh interval doubled", T_FS)
M("C21", CTRL, "localparam [10:0] MODE_REG = 11'h037;", "localparam [10:0] MODE_REG = 11'h027;",
  "mode register says CAS latency 2", T_FS)
M("C22", CTRL, "if (rd_fin && !cap_busy) begin", "if (rd_fin) begin",
  "rd_done does not wait for the last word to be written to the read RAM", T_FS)
M("C23", CTRL, "if (tm_rcd == 8'd1)\n                        wb_addr <= wb_addr + 12'd1;",
  "if (1'b0)\n                        wb_addr <= wb_addr + 12'd1;",
  "write buffer address not stepped ahead of the WRITE command (word 0 repeated)", T_FS)
M("C24", CTRL, "if (WR_BUFS == 2)\n                        wr_buf <= ~wr_buf;",
  "if (WR_BUFS == 2)\n                        wr_buf <= wr_buf;",
  "controller always reads write buffer 0", T_FS)
M("C25", CTRL, "wj_line <= wr_line_in;", "wj_line <= wr_line_in + 10'd1;",
  "write job stored one line too far", T_FS)
M("C26", CTRL, "pg_n    <= (|rj_rem[10:8]) ? 9'd256 : {1'b0, rj_rem[7:0]};",
  "pg_n    <= (rj_rem > 11'd256) ? 9'd256 : {1'b0, rj_rem[7:0]};",
  "read: remaining count of exactly 256 gives an empty page", T_FS)
M("C27", CTRL, "pg_n    <= (|wj_rem[10:8]) ? 9'd256 : {1'b0, wj_rem[7:0]};",
  "pg_n    <= (wj_rem > 11'd256) ? 9'd256 : {1'b0, wj_rem[7:0]};",
  "write: remaining count of exactly 256 gives an empty page", T_FS)
M("C28", CTRL, "end else if (tm_ras == 8'd0) begin\n                        // PRECHARGE ends the read burst",
  "end else begin\n                        // PRECHARGE ends the read burst",
  "read PRECHARGE not held back for tRAS (one-word reads)", T_FS)
M("C29", CTRL, "if (tm_wr == 8'd0 && tm_ras == 8'd0) begin", "if (tm_wr == 8'd0) begin",
  "write PRECHARGE not held back for tRAS", T_FS)      # only visible above ~120 MHz (fs_d)
M("C30", CTRL, "wire gate_act = (tm_blk == 8'd0) && (tm_rc == 8'd0);", "wire gate_act = 1'b1;",
  "no tRP / tRFC / tRC gate before ACTIVATE or REFRESH", T_FS)
M("C31", CTRL, "wire ref_force = (ref_debt >= 3'd2);", "wire ref_force = 1'b0;",
  "forced refresh removed (reads can starve refresh)", T_FS)
M("C32", CTRL, "if (ref_debt != 3'd7) ref_debt <= ref_debt + 3'd1;", "if (ref_debt != 3'd1) ref_debt <= ref_debt + 3'd1;",
  "owed refreshes beyond one are forgotten", T_FS)


# ------------------------------------------------------------------ machinery
def run(cmd, timeout):
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                         text=True, cwd=HERE)
    try:
        out, _ = p.communicate(timeout=timeout)
        return p.returncode, out
    except subprocess.TimeoutExpired:
        p.kill()
        out, _ = p.communicate()
        return -999, out


def verdict(target, rc, out):
    if rc == -999:
        return "caught", "hang / timeout"
    if re.search(r"^(FAIL|TESTS FAILED)", out, re.M):
        first = re.search(r"^FAIL.*$", out, re.M)
        return "caught", first.group(0) if first else "TESTS FAILED"
    if target == "lint":
        return ("ok", "") if re.search(r"^PASS: cdc_lint", out, re.M) else ("caught", "lint")
    if rc != 0:
        return "error", "build error: " + out.strip().splitlines()[-1][:120] if out.strip() else "build error"
    if "ALL TESTS PASSED" not in out:
        return "caught", "simulation did not reach ALL TESTS PASSED"
    return "ok", ""


def make_target(mrtl, mbuild, target):
    cmd = ["make", "-s", "RTL=" + mrtl, "BUILD=" + mbuild, "VVPARGS=+abort +maxms=30", target]
    return run(["nice", "-n", "19"] + cmd, 600)


def apply(m, rtl_copy):
    path = os.path.join(rtl_copy, m.path)
    src = open(path).read()
    for old, new in m.edits:
        n = src.count(old)
        if n != 1:
            raise RuntimeError("%s: pattern occurs %d times: %r" % (m.mid, n, old[:60]))
        src = src.replace(old, new)
    open(path, "w").write(src)


def run_one(m):
    work = os.path.join(SCRATCH, m.mid)
    if os.path.isdir(work):
        shutil.rmtree(work)
    os.makedirs(work)
    mrtl = os.path.join(work, "rtl")
    shutil.copytree(RTL, mrtl)
    apply(m, mrtl)
    mbuild = os.path.join(work, "build")
    t0 = time.time()
    used = []
    try:
        for tgt in m.targets:
            rc, out = make_target(mrtl, mbuild, tgt)
            v, why = verdict(tgt, rc, out)
            used.append(tgt)
            if v == "caught":
                return "caught", tgt, why, time.time() - t0
            if v == "error":
                return "error", tgt, why, time.time() - t0
        return "ESCAPED", "+".join(used), "", time.time() - t0
    finally:
        shutil.rmtree(work, ignore_errors=True)


def main():
    args = sys.argv[1:]
    if "--list" in args:
        for m in MUTS:
            print("%s  %-14s %s%s" % (m.mid, m.path, m.desc,
                                      "   [equivalent]" if m.equivalent else ""))
        return 0
    sel = [a for a in args if not a.startswith("-")]
    todo = [m for m in MUTS if not sel or m.mid in sel]
    os.makedirs(SCRATCH, exist_ok=True)
    results = []
    for m in todo:
        r = run_one(m)
        results.append((m, r))
        status, tgt, why, dt = r
        note = ""
        if status == "ESCAPED" and m.equivalent:
            note = "  (equivalent: %s)" % m.equivalent
        print("%-4s %-8s %-9s %-6.0fs %s | %s%s" %
              (m.mid, status, tgt, dt, m.desc, why[:70], note), flush=True)
    caught = sum(1 for _, r in results if r[0] == "caught")
    esc = [(m, r) for m, r in results if r[0] == "ESCAPED"]
    real = [m.mid for m, r in esc if not m.equivalent]
    err = [m.mid for m, r in results if r[0] == "error"]
    print("\n%d mutants: %d caught, %d escaped (%d equivalent, %d real), %d build errors" %
          (len(results), caught, len(esc), len(esc) - len(real), len(real), len(err)))
    if real:
        print("REAL ESCAPES: " + " ".join(real))
    if err:
        print("BUILD ERRORS: " + " ".join(err))
    try:
        os.rmdir(SCRATCH)           # only succeeds when empty
    except OSError:
        pass
    return 1 if (real or err) else 0


if __name__ == "__main__":
    sys.exit(main())
