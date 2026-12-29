#!/usr/bin/env python3
"""Mutation test of cfg_regs: each entry breaks one thing in a copy of the RTL;
the testbench must then fail. Run: python3 mutants.py (a few seconds)."""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
RTL = os.path.join(HERE, '../../rtl/cfg/cfg_regs.v')
TB = os.path.join(HERE, 'tb_cfg_regs.v')
BUILD = os.path.join(HERE, 'build')

M = [  # (name, old text, new text)
    ('addr_low_byte', 'reg_addr == CFG_ADDR', 'reg_addr[7:0] == CFG_ADDR[7:0]'),
    ('no_stb', 'reg_stb && reg_addr == CFG_ADDR', 'reg_addr == CFG_ADDR'),
    ('magic_low', "armed <= (reg_data == MAGIC);", "armed <= (reg_data[7:0] == MAGIC[7:0]);"),
    ('magic_high', "armed <= (reg_data == MAGIC);", "armed <= (reg_data[15:8] == MAGIC[15:8]);"),
    ('stay_armed', "end else if (hit) begin\n            armed <= 1'b0;", "end else if (hit) begin\n            armed <= 1'b1;"),
    ('commit_any', "8'hFF: if (val == 8'h5A)", "8'hFF: if (1'b1)"),
    ('commit_low_nibble', "8'hFF: if (val == 8'h5A)", "8'hFF: if (val[3:0] == 4'hA)"),
    ('commit_high_nibble', "8'hFF: if (val == 8'h5A)", "8'hFF: if (val[7:4] == 4'h5)"),
    ('defaults_any', "8'hFE: if (val == 8'hA5)", "8'hFE: if (1'b1)"),
    ('no_commit_stb', "commit_stb <= 1'b1;", "commit_stb <= 1'b0;"),
    ('mode_live', "8'h00: s_mode <= val[2:0];", "8'h00: begin s_mode <= val[2:0]; mode <= val[2:0]; end"),
    ('taps_swapped', "s_rga_tap <= val[3:0]; s_dat_tap <= val[7:4];", "s_rga_tap <= val[7:4]; s_dat_tap <= val[3:0];"),
    ('h_start_hi', "8'h03: s_h_start[10:8] <= val[2:0];", "8'h03: s_h_start[10:8] <= val[3:1];"),
    ('h_width_lo', "8'h04: s_h_width[7:0]  <= val;", "8'h04: s_h_start[7:0]  <= val;"),
    ('v_start_hi', "8'h07: s_v_start[9:8]  <= val[1:0];", "8'h07: s_v_rows[9:8]  <= val[1:0];"),
    ('v_rows_lo', "8'h08: s_v_rows[7:0]   <= val;", "8'h08: s_v_rows[7:0]   <= ~val;"),
    ('flag_swap', "cfg_field_swap <= s_flags[0]; cfg_force_prog <= s_flags[1];", "cfg_field_swap <= s_flags[1]; cfg_force_prog <= s_flags[0];"),
    ('flag_wide', "cfg_wide <= s_flags[2];", "cfg_wide <= s_flags[3];"),
    ('flag_dvi', "cfg_dvi <= s_flags[3];", "cfg_dvi <= s_flags[4];"),
    ('flag_adc', "cfg_audio_adc <= s_flags[4];", "cfg_audio_adc <= s_flags[3];"),
    ('flags_narrow', "s_flags         <= val[5:0];", "s_flags         <= {3'b000, val[2:0]};"),
    ('flag_binv', "cfg_blank_inv <= s_flags[5];", "cfg_blank_inv <= s_flags[4];"),
    ('lock_phase_hi', "8'h0C: s_lock_phase[15:8] <= val;", "8'h0C: s_lock_phase[7:0] <= val;"),
    ('cap_phase_idx', "8'h0D: s_cap_phase        <= val[3:0];", "8'h0E: s_cap_phase        <= val[3:0];"),
    ('cap_phase_commit', "cfg_cap_phase <= s_cap_phase;\n                    commit_stb", "commit_stb"),
    ('cap_phase_default', "cfg_cap_phase <= D_CAP_PHASE;", "cfg_cap_phase <= 4'd0;"),
]


def run(rtl):
    exe = os.path.join(BUILD, 'mut')
    c = subprocess.run(['iverilog', '-g2005', '-o', exe, TB, rtl], capture_output=True, text=True, cwd=HERE)
    if c.returncode:
        return 'NOCOMPILE'
    try:
        r = subprocess.run(['vvp', '-n', exe], capture_output=True, text=True, cwd=HERE, timeout=120)
    except subprocess.TimeoutExpired:
        return 'CAUGHT'
    return 'CAUGHT' if ('FAIL' in r.stdout or 'PASS' not in r.stdout) else 'ESCAPED'


def main():
    os.makedirs(BUILD, exist_ok=True)
    src = open(RTL).read()
    if run(RTL) != 'ESCAPED':
        sys.exit('the unmodified design does not pass')
    bad = 0
    for name, old, new in M:
        if src.count(old) != 1:
            print('%-20s NOT APPLIED (text found %d times)' % (name, src.count(old)))
            bad += 1
            continue
        p = os.path.join(BUILD, 'mut.v')
        open(p, 'w').write(src.replace(old, new))
        v = run(p)
        print('%-20s %s' % (name, v))
        bad += v != 'CAUGHT'
    print('%d mutants, %d not caught' % (len(M), bad))
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
