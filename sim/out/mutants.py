#!/usr/bin/env python3
"""Mutation test for rtl/out.

Each mutant is one small, realistic bug applied to a scratch COPY of rtl/out (the
real files are never touched). For each one the full `make test` is run with
+failfast against the copy; the mutant is CAUGHT if make exits non-zero because a
test printed FAIL, ESCAPED if make passes, INVALID if the mutant does not compile
or lint cleanly (so the failure proves nothing).

    python3 mutants.py              # all mutants, one at a time
    python3 mutants.py m03 m07      # selected mutants
    python3 mutants.py --list
    python3 mutants.py --check      # only verify that every pattern still matches once

Set TMPDIR to choose where the scratch copies go.
"""
import os
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
RTL = os.path.normpath(os.path.join(HERE, "..", "..", "rtl", "out"))

# name, file, old text (must occur exactly once), new text, description
MUTANTS = [
    ("m01", "video_timing.v",
     "e_hss   <= run & (hcx == k_hss);",
     "e_hss   <= run & (hcx == k_hss + 13'd1);",
     "hsync starts one pixel late (front porch +1, back porch -1)"),
    ("m02", "video_timing.v",
     "e_hse   <= run & (hcx == k_hse);",
     "e_hse   <= run & (hcx == k_hse + 13'd1);",
     "hsync one pixel too wide"),
    ("m03", "video_out.v",
     "vid_de        <= p5[4];",
     "vid_de        <= p4[4];",
     "DE one clock early relative to the RGB data"),
    ("m04", "video_xdda.v",
     "end else if (init) begin\n            lo <= 12'd0;",
     "end else if (init) begin\n            lo <= lo;",
     "horizontal accumulator fraction not reset per line"),
    ("m05", "video_fetch.v",
     "ay_lo <= 12'd0;",
     "ay_lo <= ay_lo;",
     "vertical accumulator fraction not reset per frame"),
    ("m06", "video_fetch.v",
     "rd_sel    <= new_sel;",
     "rd_sel    <= ~new_sel;",
     "wrong bank displayed (the one being filled)"),
    ("m07", "video_fetch.v",
     "fetch_bank  <= ~new_sel;",
     "fetch_bank  <= new_sel;",
     "bank switched to after a fill is the wrong one"),
    ("m08", "video_fetch.v",
     "wire [9:0] m_line = {ay_hi[9:1], ay_hi[0] & ~c_prog};",
     "wire [9:0] m_line = ay_hi;",
     "progressive bit 0 not cleared"),
    ("m09", "video_timing.v",
     "if (e_hss) vs2 <= vs_line;",
     "if (e_hse) vs2 <= vs_line;",
     "vsync edges aligned to the hsync trailing edge instead of the leading edge"),
    ("m10", "video_out.v",
     "vid_hs        <= p5[3] ~^ hs_pol_q;",
     "vid_hs        <= p5[3] ^ hs_pol_q;",
     "hsync polarity inverted"),
    ("m11", "video_fetch.v",
     "if (a_need & ~a_ok) err_late <= 1'b1;",
     "if (1'b0) err_late <= 1'b1;",
     "err_late never set"),
    ("m12", "video_fetch.v",
     "wire issue     = ~rq_pending & (early_go | req_late | req_early);",
     "wire issue     = (early_go | req_late | req_early);",
     "request issued while the previous one is still outstanding"),
    ("m13", "video_fetch.v",
     "wire req_early = a_ok & v_lt1;",
     "wire req_early = 1'b0;",
     "no look-ahead fetch when v_step < 1"),
    ("m14", "video_fetch.v",
     "wire req_late  = nx_in & nx_N & ~nx_first & ~v_lt1;\n    wire req_early = a_ok & v_lt1;",
     "wire req_late  = nx_in & nx_N & ~nx_first;\n    wire req_early = 1'b0;",
     "v_step < 1 fetches only one row ahead (look-ahead margin lost)"),
    ("m15", "video_xdda.v",
     "hi       <= hi + {7'd0, c_hs[15:12]} + {10'd0, cy};",
     "hi       <= hi + {7'd0, c_hs[15:12]};",
     "horizontal accumulator carry dropped"),
    ("m16", "video_timing.v",
     "e_wxe   <= run & (hcx == k_wxe);",
     "e_wxe   <= run & (hcx == k_wxe + 13'd1);",
     "window one pixel too wide"),
    ("m17", "video_out.v",
     "p4     <= {de3, hs3, vs3, fs3, win3 & row_in};",
     "p4     <= {de3, hs3, vs3, fs3, win3};",
     "picture shown on rows outside the window"),
    ("m18", "video_timing.v",
     "fs2  <= e_hss & vs_line & ~vs2;",
     "fs2  <= e_hss & ~vs_line & vs2;",
     "out_frame_stb at the end of vsync instead of the start"),
    ("m19", "video_fetch.v",
     "always @(posedge clk) pf_line <= pend_line + (c_prog ? 10'd2 : 10'd1);",
     "always @(posedge clk) pf_line <= pend_line + 10'd1;",
     "look-ahead line is +1 even when progressive (should be +2)"),
    ("m20", "video_fetch.v",
     "wire a_ok      = a_need & fetch_valid & ~rq_pending;",
     "wire a_ok      = a_need & fetch_valid;",
     "bank switched before rd_ack has arrived"),
    ("m21", "video_timing.v",
     "reg [11:0] hc;",
     "reg [10:0] hc;",
     "horizontal counter one bit too narrow (htotal > 2048 breaks)"),
    ("m22", "video_fetch.v",
     "reg [11:0] vq;",
     "reg [9:0] vq;",
     "line look-ahead counter one bit too narrow (frames > 1024 lines break)"),
    ("m23", "video_timing.v",
     "xinit   <= run & (hcx == {1'b0, c_wx});",
     "xinit   <= run & (hcx == {1'b0, c_wx} + 13'd1);",
     "picture starts one pixel late inside the window"),
    ("m24", "video_fetch.v",
     "nx_N     <= q_in & (q_first | (m_line != prev_m));",
     "nx_N     <= q_in & (q_first | (ay_hi != prev_m));",
     "new-line detection compares the unmasked line (progressive)"),
    ("m25", "video_timing.v",
     "e_dee   <= run & (hcx == {1'b0, c_hact});",
     "e_dee   <= run & (hcx == {1'b0, c_hact} - 13'd1);",
     "DE one pixel too short"),
    ("m26", "video_xdda.v",
     "k_pre <= c_sx - {7'd0, c_hs[15:12]};",
     "k_pre <= c_sx;",
     "horizontal accumulator not pre-biased by the integer step (first pixel wrong for steps >= 1)"),
    ("m27", "video_fetch.v",
     "rd_bank     <= ~new_sel;",
     "rd_bank     <= ~rd_sel;",
     "request targets the bank that is about to be displayed"),
    ("m28", "video_timing.v",
     "win3 <= wx2 & hde2 & vde_q;",
     "win3 <= wx2;",
     "window pixels shown outside DE"),
    ("m29", "video_timing.v",
     "vde_q   <= (vcx < {1'b0, c_vact});",
     "vde_q   <= (vcx <= {1'b0, c_vact});",
     "one DE row too many"),
    ("m30", "video_timing.v",
     "vs_lt   <= (vcx <  k_vse);",
     "vs_lt   <= (vcx <= k_vse);",
     "vsync one line too long"),
    ("m31", "video_fetch.v",
     "if (a_need & ~a_ok) err_late <= 1'b1;",
     "err_late <= a_need & ~a_ok;",
     "err_late not sticky"),
    ("m32", "video_fetch.v",
     "if (win_end) early_todo <= 1'b1;",
     "if (1'b0) early_todo <= 1'b1;",
     "first-row request only at start-up, never re-armed for later frames"),
    ("m33", "video_fetch.v",
     "q_first <= (vq == c_wy);",
     "q_first <= (vq == c_wy + 12'd1);",
     "vertical accumulator initialised one row late"),
    ("m34", "video_timing.v",
     "v_last <= k_vtot[11:0] - 12'd1;",
     "v_last <= k_vtot[11:0] - 12'd2;",
     "frame one line short"),
    ("m35", "video_fetch.v",
     ["wire early_go  = early_todo & ~pend_in;",
      "wire req_late  = nx_in & nx_N & ~nx_first & ~v_lt1;"],
     ["wire early_go  = 1'b0;",
      "wire req_late  = nx_in & nx_N & (~v_lt1 | nx_first);"],
     "first window row requested one line ahead again (no early request)"),
    ("m36", "video_fetch.v",
     "rd_bank     <= ~new_sel;",
     "rd_bank     <= early_go ? new_sel : ~new_sel;",
     "early first-row request targets the bank that was displayed"),
    ("m37", "video_fetch.v",
     "wire issue     = ~rq_pending & (early_go | req_late | req_early);",
     "wire issue     = (~rq_pending & (req_late | req_early)) | early_go;",
     "early request issued while the previous request is still outstanding"),
    ("m38", "video_fetch.v",
     "if (cfg_ld || (tick && win_end)) c_prog <= cfg_progressive;",
     "if (cfg_ld || (line_adv && vq_last)) c_prog <= cfg_progressive;",
     "progressive sampled when the line counter wraps (after the early request)"),
    ("m39", "video_fetch.v",
     "wire [9:0] m_line = {ay_hi[9:1], ay_hi[0] & ~c_prog};",
     "wire [9:0] m_line = {ay_hi[9:1], ay_hi[0] & ~cfg_progressive};",
     "progressive taken live in the middle of a frame (row line numbers)"),
    ("m40", "video_fetch.v",
     "wire [9:0] first_line = {c_sl[9:1], c_sl[0] & ~c_prog};",
     "wire [9:0] first_line = {c_sl[9:1], c_sl[0] & ~cfg_progressive};",
     "first-row request uses the live progressive input, not the frame's flag"),
    ("m41", "video_fetch.v",
     "wire [9:0] first_line = {c_sl[9:1], c_sl[0] & ~c_prog};",
     "wire [9:0] first_line = c_sl;",
     "first-row request ignores progressive"),
    ("m42", "video_fetch.v",
     "if (cfg_ld || (tick && win_end)) c_prog <= cfg_progressive;",
     "if (cfg_ld || (tick && early_go)) c_prog <= cfg_progressive;",
     "progressive sampled one line late (at the early request)"),
    ("m43", "video_fetch.v",
     "always @(posedge clk) pf_line <= pend_line + (c_prog ? 10'd2 : 10'd1);",
     "always @(posedge clk) pf_line <= pend_line + (cfg_progressive ? 10'd2 : 10'd1);",
     "look-ahead line step takes the live progressive input"),
    ("m44", "video_fetch.v",
     "if (cfg_ld || (tick && win_end)) c_prog <= cfg_progressive;",
     "if (cfg_ld) c_prog <= cfg_progressive;",
     "progressive never re-sampled after start-up"),
    ("m45", "video_fetch.v",
     "wire win_end   = pend_in & ~nx_in;",
     "wire win_end   = nx_in & ~pend_in;",
     "frame-end event taken at the window start instead of its end"),
    ("m46", "video_fetch.v",
     "early_todo  <= 1'b1;\n        end else begin",
     "early_todo  <= 1'b0;\n        end else begin",
     "no first-row request at start-up"),
    ("m47", "video_fetch.v",
     "wire win_end   = pend_in & ~nx_in;",
     "wire win_end_r = pend_in & ~nx_in;\n    reg  win_end_d;\n    always @(posedge clk) if (tick) win_end_d <= win_end_r;\n    wire win_end   = win_end_d;",
     "progressive sampled one line late together with the early request"),
]


def run_one(name, fname, old, new, desc, tmproot):
    work = tempfile.mkdtemp(prefix="mut_" + name + "_", dir=tmproot)
    rtl = os.path.join(work, "rtl")
    os.makedirs(rtl)
    for f in os.listdir(RTL):
        if f.endswith(".v"):
            shutil.copy(os.path.join(RTL, f), rtl)
    path = os.path.join(rtl, fname)
    text = open(path).read()
    olds = old if isinstance(old, list) else [old]
    news = new if isinstance(new, list) else [new]
    for o, n in zip(olds, news):
        if text.count(o) != 1:
            return "BAD-PATTERN", "pattern occurs %d times: %s" % (text.count(o), o[:60]), 0.0
        text = text.replace(o, n)
    open(path, "w").write(text)
    t0 = time.time()
    p = subprocess.run(
        ["make", "-C", HERE, "test", "RTLDIR=" + rtl, "BUILD=" + os.path.join(work, "build"),
         "VVPARGS=+failfast", "STOP=1"],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    dt = time.time() - t0
    out = p.stdout
    open(os.path.join(work, "make.log"), "w").write(out)
    if p.returncode == 0:
        return "ESCAPED", "", dt
    if "FAIL lint" in out or "compile error" in out:
        first = [l for l in out.splitlines() if "error" in l or "warning" in l]
        return "INVALID", first[0] if first else "does not compile", dt
    fails = [l for l in out.splitlines() if l.startswith("FAIL")]
    return "CAUGHT", (fails[0] if fails else "(simulator error)")[:150], dt


def main(argv):
    if "--list" in argv:
        for m in MUTANTS:
            print("%s  %-16s %s" % (m[0], m[1], m[4]))
        return 0
    if "--check" in argv:                  # every pattern must occur exactly once
        bad = 0
        for (name, fname, old, new, desc) in MUTANTS:
            text = open(os.path.join(RTL, fname)).read()
            for o in (old if isinstance(old, list) else [old]):
                if text.count(o) != 1:
                    print("%s: pattern occurs %d times: %s" % (name, text.count(o), o[:70]))
                    bad = 1
        print("patterns OK" if not bad else "patterns BROKEN")
        return bad
    names = [a for a in argv if not a.startswith("-")]
    tmproot = os.environ.get("TMPDIR") or tempfile.gettempdir()
    results = []
    for (name, fname, old, new, desc) in MUTANTS:
        if names and name not in names:
            continue
        status, info, dt = run_one(name, fname, old, new, desc, tmproot)
        results.append((name, desc, status))
        print("%s %-8s %5.0fs  %s" % (name, status, dt, desc), flush=True)
        if info:
            print("      %s" % info, flush=True)
    print()
    for status in ("CAUGHT", "ESCAPED", "INVALID", "BAD-PATTERN"):
        n = sum(1 for r in results if r[2] == status)
        if n:
            print("%-12s %d" % (status, n))
    return 1 if any(r[2] in ("ESCAPED", "INVALID", "BAD-PATTERN") for r in results) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
