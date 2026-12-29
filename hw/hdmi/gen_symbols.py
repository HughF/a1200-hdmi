#!/usr/bin/env python3
"""Assemble lib/hdmi.kicad_sym (the HDMI board's own symbols). Run from this directory:  python3 gen_symbols.py

  TPD12S016   TI TPD12S016 PW (24-pin TSSOP): the pin table of hw/main/partdata.py (one table for both boards, typed
              from TI SLLSE96F section 5; tools/check_parts.py compares it with the saved data sheet text).
  FFC24_HDMI  Hirose FH12-24S-0.5SH(55), pin names = cable signal of the HDMI board's side (hw/main/ffc.py, REVERSED).
  CMC_DLW21S  Murata DLW21SN900SQ2L chip common-mode choke, 4 terminals: winding 1-2 and winding 4-3 (Murata
              JEFL243C-0003T-01 section 5 "Equivalent Circuits", no polarity).
The stock Connector:HDMI_A symbol (pins 1-19 + SH, HDMI 1.3 Table 4-1) is used for the socket.
"""
import importlib.util
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MAIN = os.path.join(HERE, '..', 'main')
sys.path.insert(0, MAIN)
import partdata   # noqa: E402
import symgen     # noqa: E402
from symgen import box_symbol   # noqa: E402

spec = importlib.util.spec_from_file_location('main_gen_symbols', os.path.join(MAIN, 'gen_symbols.py'))
mgs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mgs)

OUT = os.path.join(HERE, 'lib', 'hdmi.kicad_sym')

CMC = dict(name='DLW21SN900SQ2L', ref='L', fp='hdmi:CMC_Murata_DLW21S_2.0x1.2mm',
           desc='Murata DLW21SN900SQ2L chip common-mode choke, 90 ohm @ 100 MHz, 330 mA, 0805 (2.0 x 1.2 mm); winding 1-2 and winding 4-3, no polarity',
           ds='https://www.murata.com/en-us/products/productdetail?partno=DLW21SN900SQ2L',
           pins=[(1, 'IN_A', 'passive', 'L'), (4, 'IN_B', 'passive', 'L'), (2, 'OUT_A', 'passive', 'R'), (3, 'OUT_B', 'passive', 'R')])


def main():
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    body = [box_symbol('TPD12S016', partdata.TPD12S016), mgs.ffc_symbol('hdmi'), box_symbol('CMC_DLW21S', CMC)]
    with open(OUT, 'w') as f:
        f.write('(kicad_symbol_lib (version 20211014) (generator gen_symbols)\n')
        f.write('\n'.join(body) + '\n)\n')
    subprocess.run(['kicad-cli', 'sym', 'upgrade', '--force', OUT], check=True, stdout=subprocess.DEVNULL)
    n = len(re.findall(r'^\t\(symbol "[^"]+"$', open(OUT).read(), re.M))
    print('wrote %s (%d symbols)' % (OUT, n))


if __name__ == '__main__':
    main()
