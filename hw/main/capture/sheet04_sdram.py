# ================================================================ 04_sdram
# U7 = Etron EM638325TS-6G (LCSC C5344834); the ISSI IS42S32200L-6TLI (LCSC C521294) has the IDENTICAL 86-pin TSOP-II pinout
# (Etron Rev 3.2 Figure 1 p.2 vs ISSI Rev C p.3, compared line by line by tools/check_parts.py) and the same package
# (Etron Fig 44 p.53: 400 x 875 mil), so either can be fitted on the footprint main:TSOP-II-86_22.22x10.16mm_P0.5mm.
# Single 3.3 V supply (Etron: 3.3 V +/- 0.3 V), LVTTL. Signals follow a1200hdmi_top.v: sd_a[10:0] -> A0..A10, sd_ba -> BA0/1,
# sd_dqm[3:0] -> DQM0..3, sd_dq[31:0] -> DQ0..31, sd_cs_n/ras_n/cas_n/we_n -> CS#/RAS#/CAS#/WE#.
import partdata
SH = '04_sdram'

nets = {}
for num, name in partdata.SDRAM_PINS.items():
    if name in ('VDD', 'VDDQ'):
        nets[num] = '+3V3'
    elif name in ('VSS', 'VSSQ'):
        nets[num] = 'GND'
    elif name == 'NC':
        nets[num] = None
    elif name.startswith('DQM'):
        nets[num] = 'SD_DQM' + name[3:]
    elif name.startswith('DQ'):
        nets[num] = 'SD_DQ' + name[2:]
    elif name == 'A10/AP':
        nets[num] = 'SD_A10'
    elif name[0] == 'A':
        nets[num] = 'SD_' + name
    elif name.startswith('BA'):
        nets[num] = 'SD_' + name
    elif name == 'CLK':
        nets[num] = 'SD_CLK_R'
    elif name == 'CKE':
        nets[num] = 'SD_CKE'
    else:
        nets[num] = 'SD_' + name.replace('#', '_N')       # CS# RAS# CAS# WE#
put(SH, 0, 0, Part('U7', 'main:SDRAM_86', 'EM638325TS-6G', 'main:TSOP-II-86_22.22x10.16mm_P0.5mm', nets, fields=dict(
    MPN('Etron', 'EM638325TS-6G'), LCSC='C5344834',
    Description='64 Mbit (512K x 32 x 4 bank) 3.3 V SDR SDRAM 166 MHz, 86-pin TSOP-II (LCSC C5344834). Alternative with the same pinout: '
                'ISSI IS42S32200L-6TLI (LCSC C521294)')))
# decoupling: one 100 nF per VDD (4) and VDDQ (8) pin, 2 x 10 uF bulk
vdd = [n for n, v in partdata.SDRAM_PINS.items() if v in ('VDD', 'VDDQ')]
assert len(vdd) == 12
for i, p in enumerate(sorted(vdd)):
    put(SH, 0, 0, cap('C%d' % (201 + i), '100n', '+3V3', 'GND', 'U7 %s pin %d decoupling' % (partdata.SDRAM_PINS[p], p)))
for i in range(2):
    put(SH, 0, 0, cap('C%d' % (220 + i), '10u25', '+3V3', 'GND', 'U7 bulk %d' % (i + 1)))
# series damping on the SDRAM clock (decision by the capture agent: 33 ohm at the FPGA end)
put(SH, 0, 0, res('R201', '33', 'SD_CLK', 'SD_CLK_R', 'SDRAM clock series damping (place at the FPGA)'))
put(SH, 0, 0, tp('TP201', 'SD_CLK_R', '(SDRAM clock at the chip)'))

S.note(SH, 25.4, 22.86,
       'SDRAM. U7 = Etron EM638325TS-6G or ISSI IS42S32200L-6TLI: same 86-pin TSOP-II pinout (compared against both data sheets), same package; footprint main:TSOP-II-86_22.22x10.16mm_P0.5mm (made from Etron Figure 44, KiCad has none).\n'
       'All 12 VDD/VDDQ pins on +3V3 with 100 nF each + 2 x 10 uF; no pull-ups: CKE, CS# and the data masks are held by the FPGA pins\' weak internal pull-ups until the user design drives them (UG290 section 7.1).\n'
       'SD_CLK from the FPGA ODDR through 33 ohm (R201). Address, control and data are LVCMOS33 at the FPGA, DRIVE 8 mA (fpga/gowin/a1200hdmi.cst).')
