"""FPGA ball assignment: THE single source of truth. hw/main/capture/sheet02_fpga.py draws the FPGA symbol's net labels
from it and gen_cst.py writes fpga/gowin/a1200hdmi.cst from it. Change a ball here and run `make` (and
`python3 gen_cst.py`); nothing else holds a ball number.

Package data: /opt/gowin/IDE/data/device/GW2A-18C/PBGA256.json (via partdata.FPGA_BALLS): ball -> bank, I/O name,
configuration function, clock function.

How the balls are chosen (decided by Claude at layout, 2026-12-28): assign_balls.py gives every signal the ball that lets the
tracks arrive in order from the placement, and writes ball_table.py. All eight banks run at 3.3 V, so a bank is no restriction.
  * Lisa's C28OUT reaches the FPGA twice (two channels of buffer U1): C28OUT on C12 = LPLL1_T_IN (capture PLL) and
    C28OUT_MEM on F7 = LPLL2_T_IN (memory PLL), each on the dedicated input pad of a different PLL; clk_pix_in on
    H11 = GCLKT_0, the Si5351 auxiliary clock on K14 = GCLKT_1.
  * The other clock-capable balls may carry ordinary signals (slightly avoided).
  * The configuration pins (JTAG, MODE, READY, RECONFIG_N, DONE, MSPI) are not used as GPIO. The seven dual-purpose
    configuration pins (SCLK, SO, SSPI_CS_N, DOUT, FASTRD_N, DIN, SI) are left unconnected.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import partdata   # noqa: E402

B = partdata.FPGA_BALLS

# ---------------------------------------------------------------- the signals
# each entry: dict(net=schematic net name, port=top.v port bit name or None, dir='in'|'out'|'io', drive=mA or None,
#                  note=...). `port` None = no port in a1200hdmi_top.v yet: the ball is reserved and listed as a comment
#                  in the .cst.
SIG = []


def sig(net, port, d, drive=None, note='', grp=''):
    SIG.append(dict(net=net, port=port, dir=d, drive=drive, note=note, grp=grp))


# --- Lisa taps, video (rgb[23:0] = {R,G,B}: R7 = [23] ... R0 = [16], G7 = [15] ... B0 = [0])
for k in range(8):
    sig('R%d' % k, 'lisa_rgb[%d]' % (16 + k), 'in', grp='video')
for k in range(8):
    sig('G%d' % k, 'lisa_rgb[%d]' % (8 + k), 'in', grp='video')
for k in range(8):
    sig('B%d' % k, 'lisa_rgb[%d]' % k, 'in', grp='video')
sig('BLANK', 'lisa_blank', 'in', grp='video')
# --- Lisa taps, bus: lisa_drd[15:0] = D31..D16, lisa_rga[8:1] = RGA8..RGA1, lisa_cck
for k in range(16):
    sig('D%d' % (16 + k), 'lisa_drd[%d]' % k, 'in', grp='bus')
for k in range(1, 9):
    sig('RGA%d' % k, 'lisa_rga[%d]' % k, 'in', grp='bus')
sig('CCK', 'lisa_cck', 'in', grp='bus')
# --- clocks
sig('C28OUT', 'c28out', 'in', note='LPLL1_T_IN, the capture PLL (u_pll_cap)', grp='clk28')
sig('C28OUT_MEM', 'c28out_mem', 'in', note='LPLL2_T_IN, the memory PLL (u_pll_mem); same Lisa C28OUT through a second buffer channel',
    grp='clk28')
sig('CLK_PIX', 'clk_pix_in', 'in', note='Si5351 CLK0, GCLKT_0', grp='clkpix')
sig('CLK_AUX', None, 'in', note='Si5351 CLK2 spare clock to the FPGA, GCLKT_1 (no port yet)', grp='clkaux')
# --- extras: buffered Lisa taps with no top.v port yet
for n in ('ZD', 'CAS_', 'RST_'):
    sig(n, None, 'in', note='buffered Lisa tap, no port in a1200hdmi_top.v yet', grp='extra')
# --- SDRAM
for k in range(11):
    sig('SD_A%d' % k, 'sd_a[%d]' % k, 'out', 8, grp='sd_addr')
for k in range(2):
    sig('SD_BA%d' % k, 'sd_ba[%d]' % k, 'out', 8, grp='sd_addr')
for p, n in (('sd_cs_n', 'SD_CS_N'), ('sd_ras_n', 'SD_RAS_N'), ('sd_cas_n', 'SD_CAS_N'), ('sd_we_n', 'SD_WE_N')):
    sig(n, p, 'out', 8, grp='sd_addr')
for k in range(16):
    sig('SD_DQ%d' % k, 'sd_dq[%d]' % k, 'io', 8, grp='sd_dq_lo')
for k in range(16, 32):
    sig('SD_DQ%d' % k, 'sd_dq[%d]' % k, 'io', 8, grp='sd_dq_hi')
for k in range(4):
    sig('SD_DQM%d' % k, 'sd_dqm[%d]' % k, 'out', 8, grp='sd_dqm')
sig('SD_CKE', 'sd_cke', 'out', 8, grp='sd_dqm')
sig('SD_CLK', 'sd_clk', 'out', 8, grp='sd_dqm')
# --- ADV7513
sig('VID_CLK', 'vid_clk', 'out', 8, grp='adv')
for k in range(24):
    sig('VID_D%d' % k, 'vid_d[%d]' % k, 'out', 8, grp='adv')
sig('VID_DE', 'vid_de', 'out', 8, grp='adv')
sig('VID_HS', 'vid_hs', 'out', 8, grp='adv')
sig('VID_VS', 'vid_vs', 'out', 8, grp='adv')
sig('I2S_SCLK', 'i2s_sclk', 'out', 8, grp='adv')
sig('I2S_LRCLK', 'i2s_lrclk', 'out', 8, grp='adv')
sig('I2S_SDATA', 'i2s_sdata', 'out', 8, grp='adv')
sig('ADV_MCLK', 'adv_mclk', 'out', 8, note='ADV7513 MCLK (audio reference clock), held low', grp='adv')
sig('ADV_PD', 'adv_pd', 'out', 8, note='ADV7513 PD (power down), 10k pull-down on the board, held low', grp='adv')
sig('I2C_SCL', 'i2c_scl', 'io', 8, grp='adv')
sig('I2C_SDA', 'i2c_sda', 'io', 8, grp='adv')
sig('FFC_HPD', 'adv_hpd', 'in', grp='adv')
sig('ADV_INT', 'adv_int', 'in', grp='adv')
# --- PCM1808 fallback audio (master mode: BCK and LRCK are ADC outputs)
sig('ADC_BCK', 'adc_bck', 'in', note='PCM1808 BCK (output of the ADC in master mode)', grp='adc')
sig('ADC_LRCK', 'adc_lrck', 'in', note='PCM1808 LRCK (output of the ADC in master mode)', grp='adc')
sig('ADC_DOUT', 'adc_dout', 'in', note='PCM1808 DOUT', grp='adc')
# --- LEDs
for k in range(4):
    sig('LED%d' % k, 'led[%d]' % k, 'out', 8, grp='led')

NETS = [s['net'] for s in SIG]
assert len(NETS) == len(set(NETS)), 'duplicate net'
PORTS = [s['port'] for s in SIG if s['port']]
assert len(PORTS) == len(set(PORTS)), 'duplicate port'
S_BY_NET = {s['net']: s for s in SIG}

# ---------------------------------------------------------------- clock-capable balls (kept free for clocks)
GCLK = {b for b, p in B.items() if p['TYPE'] == 'I/O' and str(p.get('CFG', '')).startswith('GCLK')}
PLL_IN = {b for b, p in B.items() if p['TYPE'] == 'I/O' and '_IN' in str(p.get('CFG', ''))}
assert len(GCLK) == 16, GCLK
CLOCKISH = GCLK | PLL_IN
FIXED = {'C28OUT': 'C12', 'C28OUT_MEM': 'F7', 'CLK_PIX': 'H11', 'CLK_AUX': 'K14'}
assert FIXED['C28OUT'] in PLL_IN and FIXED['C28OUT_MEM'] in PLL_IN and FIXED['CLK_PIX'] in GCLK and FIXED['CLK_AUX'] in GCLK


def pll_of(ball):
    """'LPLL1' for a ball whose function is LPLL1_T_IN (the PLL whose own input pad the ball is)"""
    return B[ball]['CFG'].rsplit('_', 2)[0]


# the two C28OUT copies must sit on the true-polarity input pads of two DIFFERENT PLLs
assert B[FIXED['C28OUT']]['CFG'].endswith('_T_IN') and B[FIXED['C28OUT_MEM']]['CFG'].endswith('_T_IN')
assert pll_of(FIXED['C28OUT']) != pll_of(FIXED['C28OUT_MEM']), (FIXED['C28OUT'], FIXED['C28OUT_MEM'])


def rowkey(b):
    return ('ABCDEFGHJKLMNPRT'.index(b[0]), int(b[1:]))


# the table: chosen from the placement by assign_balls.py, so that tracks reach the FPGA in order
from ball_table import BALL   # noqa: E402
assert set(BALL) == set(NETS), set(BALL) ^ set(NETS)
assert all(BALL[n] == b for n, b in FIXED.items())
assert len(set(BALL.values())) == len(BALL) == len(SIG)
assert all(B[b]['TYPE'] == 'I/O' and B[b].get('CFG') not in partdata.CFG_PINS for b in BALL.values())
NET_OF = {b: n for n, b in BALL.items()}


def bank(ball):
    return B[ball]['BANK']


def summary():
    lines = []
    for bk in range(8):
        allio = [b for b, p in B.items() if p['TYPE'] == 'I/O' and p['BANK'] == bk]
        cfg = [b for b in allio if B[b].get('CFG') in partdata.CFG_PINS]
        used = [b for b in allio if b in NET_OF]
        free = [b for b in allio if b not in NET_OF and b not in cfg]
        lines.append('bank %d: %2d balls, used %2d, configuration function %2d (not used as GPIO), free %2d: %s' % (
            bk, len(allio), len(used), len(cfg), len(free), ' '.join(sorted(free, key=rowkey))))
    return lines


if __name__ == '__main__':
    for l in summary():
        print(l)
    for n, b in sorted(BALL.items(), key=lambda kv: rowkey(kv[1])):
        print('%-4s bank %d %-10s %s' % (b, bank(b), B[b].get('CFG', ''), n))
