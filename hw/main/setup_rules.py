#!/usr/bin/env python3
"""Design rules and net classes of the main board (board rules and net classes in main.kicad_pro only).

JLCPCB 4-layer standard process: 0.15 mm track and space, 0.5 mm via with a 0.3 mm hole (no small-hole charge).
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.environ.get('PCBTOOLS', os.path.join(HERE, '..', '..', '..', 'kicad-scripted-pcb', 'tools')))
import project_rules as pr

pr.write(os.path.join(HERE, 'main.kicad_pro'),
         rules={'min_via_annular_width': 0.1, 'min_through_hole_diameter': 0.3, 'min_copper_edge_clearance': 0.3},
         classes=[pr.netclass('Default', 0.15, 0.5, 0.3, clearance=0.15),
                  pr.netclass('PWR', 0.4, 0.5, 0.3, clearance=0.15)],
         patterns=[('PWR', n) for n in ('GND', '+5V', '+5V_LISA', '+5V_AUX', '+3V3', '+1V0', 'VCC_CORE', '+1V8', '*SW_3V3', '*SW_1V0')])
print('rules written: main.kicad_pro')
