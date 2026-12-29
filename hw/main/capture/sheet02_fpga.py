# ================================================================ 02_fpga
# U5 = Gowin GW2A-LV18PG256C8/I7 (LCSC C5799574), ONE part with ten units: BANK 0..7 (units 1-8), CONFIG / JTAG (unit 9),
# POWER (unit 10). KiCad cannot split one reference over several sheets, so the whole FPGA is on this sheet; its decoupling,
# filters, flash and JTAG are on sheet 03 and reach the FPGA through the global net labels below.
# Net of every ball: hw/main/balls.py (signals), the table below (configuration), power table below.
# Ball names and banks: Gowin PBGA256.json via partdata.py; power balls checked against UG111 Table 3-4 by tools/check_parts.py.
import balls
import partdata

SH = '02_fpga'

CFG_NETS = {'TDI': 'JTAG_TDI', 'TCK': 'JTAG_TCK', 'TMS': 'JTAG_TMS', 'TDO': 'JTAG_TDO', 'READY': 'FPGA_READY',
            'RECONFIG_N': 'FPGA_RECONFIG_N', 'DONE': 'FPGA_DONE', 'MODE0': 'FPGA_MODE0', 'MODE1': 'FPGA_MODE1',
            'MODE2': 'FPGA_MODE2', 'MCLK/D4': 'CFG_MCLK', 'MCS_N/D5': 'CFG_MCS_N', 'MI/D7': 'CFG_MI', 'MO/D6': 'CFG_MO'}
# SCLK, SO/D1, SSPI_CS_N/D0, DOUT/WE_N, FASTRD_N/D3, DIN/CLKHOLD_N, SI/D2 : left unconnected (weak pull-up inside)
POWER_NETS = {'VCC': 'VCC_CORE', 'VCCX': '+3V3', 'VCCPLLL': 'VCCPLL', 'VCCPLLR': 'VCCPLL', 'VSS': 'GND',
              'EXTR': 'FPGA_EXTR'}
for _n in range(8):
    POWER_NETS['VCCIO%d' % _n] = '+3V3'

nets = {}
for ball, p in partdata.FPGA_BALLS.items():
    if p['TYPE'] == 'I/O':
        if p.get('CFG') in partdata.CFG_PINS:
            nets[ball] = CFG_NETS.get(p['CFG'])
        else:
            nets[ball] = balls.NET_OF.get(ball)
    else:
        nets[ball] = POWER_NETS[p['NAME']]
assert len(nets) == 256

put(SH, 0, 0, Part('U5', 'main:GW2A18_PBGA256', 'GW2A-LV18PG256C8/I7', partdata.FPGA['fp'], nets, rest='NC', fields=dict(
    MPN('GOWIN', 'GW2A-LV18PG256C8/I7'), LCSC='C5799574',
    Description='Gowin GW2A-18 FPGA, PBGA256 17 x 17 mm 1.0 mm pitch, 207 I/O, 3.3 V on every bank (LCSC C5799574)')))

S.note(SH, 25.4, 22.86,
       'U5 GW2A-LV18PG256C8/I7: ball table = hw/main/balls.py (also writes fpga/gowin/a1200hdmi.cst). All eight banks VCCIO = 3.3 V (+3V3); VCCX = +3V3; VCC = VCC_CORE (1.0 V via bead FB1); VCCPLLL/R = VCCPLL (1.0 V via bead FB2).\n'
       'Unit CONFIG / JTAG: TDI/TCK/TMS/TDO -> J2 (sheet 03); MODE0-2 strapped to GND = MSPI; READY, RECONFIG_N, DONE with 4.7k pull-ups; MCLK/MCS_N/MI/MO -> SPI flash U6. The seven dual-purpose pins SCLK, SO, SSPI_CS_N, DOUT, FASTRD_N, DIN, SI are not connected.\n'
       'Unit POWER: EXTR (L7) -> 10k 1 % to GND (UG206). Clock inputs: C28OUT on C12 (LPLL1_T_IN, capture PLL), C28OUT_MEM on F7 (LPLL2_T_IN, memory PLL; same Lisa clock through a second buffer channel), CLK_PIX on H11 (GCLKT_0), CLK_AUX on K14 (GCLKT_1); the other GCLK and PLL-input balls carry only spare taps or nothing.\n'
       'Pins marked with a no-connect cross are unused I/O (186 usable I/O - 146 used by ports - reserved extras).')
