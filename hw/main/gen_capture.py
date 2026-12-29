#!/usr/bin/env python3
"""Generate the main board schematic (root + 7 sheets) from capture/sheet*.py.

The sheet file is the netlist: every part, value and pin->net assignment, with the datasheet each block came
from. tools/schgen.py turns it into KiCad 10 sheets (one wire stub + label / power symbol / no-connect per pin).
(Same flow as hw/clip/gen_capture.py; the tools are copies with the project
name made a variable.)

The coordinates in the sheet files are ignored: parts are packed onto the page by their real extent, labels
included, so no stub or label can land on another part's pin.

  ** It OVERWRITES main.kicad_sch and the NN_*.kicad_sch sheets. Close KiCad first, and do not
  ** re-run once the schematic has been edited by hand in Eeschema.
  ** main.kicad_pro is only written when it does not exist yet.

Run from this directory:  python3 gen_capture.py && make check
"""
import json
import os
import sys
import uuid
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, 'tools'))
import schgen
from schgen import Schematic, Part, UnitView, snap, pin_geom, is_power, STUB

PROJECT = 'main'
ROOT_FILE = PROJECT + '.kicad_sch'
NS = uuid.UUID('7d0a3b5e-2c41-4f86-9e17-b53a60c8d125')
schgen.PROJECT = PROJECT
schgen.NS = uuid.UUID('a1200c11-9d3e-4b7a-8c52-6e0f1d4a7b35')
schgen.COMPANY = 'A1200 HDMI - main board rev A'
SHEETS = [
    ('01_lisa', 'Lisa socket, 4 x 74LVC16244A buffers, series resistors'),
    ('02_fpga', 'FPGA GW2A-LV18PG256 (all units): banks, configuration, power balls'),
    ('03_fpga_support', 'FPGA filters, MSPI flash, JTAG, MODE straps, DONE LED'),
    ('04_sdram', 'SDRAM EM638325TS-6G (IS42S32200L-6TLI footprint-compatible)'),
    ('05_adv7513', 'ADV7513 HDMI transmitter, 1.8 V filters, FFC to the HDMI board'),
    ('06_clock_audio', 'Si5351A clock generator, PCM1808 fallback audio ADC'),
    ('07_power', 'Power: 5 V in, 3.3 V and 1.0 V bucks, 1.8 V LDO, LEDs'),
]
SHEET_DEFS = [(n, n + '.kicad_sch', str(uuid.uuid5(NS, n)), t, str(i + 2)) for i, (n, t) in enumerate(SHEETS)]
S = Schematic(str(uuid.uuid5(NS, 'root')), SHEET_DEFS)

# ---------------------------------------------------------------- helpers used by the sheet files
import parts as PT
from parts import R0402, R0603, C0402, C0603, C0805
R0805, R1206, R2512, C1206, C1210 = ('Resistor_SMD:R_0805_2012Metric', 'Resistor_SMD:R_1206_3216Metric',
                                     'Resistor_SMD:R_2512_6332Metric', 'Capacitor_SMD:C_1206_3216Metric',
                                     'Capacitor_SMD:C_1210_3225Metric')
MPN = lambda m, p: dict(Manufacturer=m, MPN=p)


def res(ref, val, a, b, what, dnp=False, fp=R0402):
    """0402 1 % resistor from parts.RES: pin 1 on net a, pin 2 on net b"""
    m, p, l = PT.RES[val]
    return Part(ref, 'Device:R', val, fp, {1: a, 2: b}, rot=90, dnp=dnp, fields=dict(
        MPN(m, p), LCSC=l, Description='%s (%s ohm, 1 %%, 0402, LCSC %s)%s' % (what, val, l, ', not fitted' if dnp else '')))


def cap(ref, key, a, b, what, dnp=False):
    m, p, l, fp, txt = PT.CAP[key]
    return Part(ref, 'Device:C', key.replace('n50', 'n').replace('u25', 'u').replace('u10', 'u'), fp, {1: a, 2: b}, rot=90,
                dnp=dnp, fields=dict(MPN(m, p), LCSC=l, Description='%s (%s, LCSC %s)' % (what, txt, l)))


def ind(ref, spec, a, b, what):
    m, p, l, fp, txt = spec
    return Part(ref, 'Device:L', txt.split(' ')[0] + 'u', fp, {1: a, 2: b}, rot=90,
                fields=dict(MPN(m, p), LCSC=l, Description='%s (%s, LCSC %s)' % (what, txt, l)))


def bead(ref, a, b, what, dnp=False):
    m, p, l, fp, txt = PT.FB_220
    return Part(ref, 'Device:FerriteBead', '220R', fp, {1: a, 2: b}, rot=90, dnp=dnp,
                fields=dict(MPN(m, p), LCSC=l, Description='%s (ferrite bead %s, LCSC %s)%s' % (what, txt, l, ', not fitted' if dnp else '')))


def led(ref, colour, anode, cathode, what, fp='LED_SMD:LED_0603_1608Metric'):
    """0603 Lite-On LTST-C190 family LED (pin 1 = K, pin 2 = A)"""
    m, p, l = PT.LED[colour]
    return Part(ref, 'Device:LED', colour, fp, {1: cathode, 2: anode}, rot=90,
                fields=dict(MPN(m, p), LCSC=l, Description='%s, %s LED (LCSC %s)' % (what, colour, l)))


def tp(ref, net, text=''):
    return Part(ref, 'Connector:TestPoint', net, 'TestPoint:TestPoint_Pad_D1.5mm', {1: net}, fields=dict(
        Manufacturer='-', MPN='-', Description='Test point %s %s' % (net, text)))


def put(sheet, x, y, part, rot=None):
    if rot is not None:
        part.rot = rot
    S.add(sheet, part)
    return part


def column(sheet, x, y, parts, pitch=7.62):
    for p in parts:
        S.add(sheet, p)


class Notes:
    """S.note() from the sheet files: text is kept, its position is assigned by the packer"""
    def note(self, sheet, x, y, text, size=1.27):
        NOTES.setdefault(sheet, []).append(text)


NOTES = {}
NS_SHEET = dict(R0402=R0402, R0603=R0603, C0402=C0402, C0603=C0603, C0805=C0805, MPN=MPN, res=res, cap=cap, ind=ind,
                bead=bead, led=led, tp=tp, put=put, column=column, Part=Part, S=Notes(), snap=snap, PT=PT, HERE=HERE)

# ---------------------------------------------------------------- packing
LABEL_CHAR = 1.0      # mm per character of a 1.27 mm label
PAPERS = [('A3', 420, 297), ('A2', 594, 420), ('A1', 841, 594), ('A0', 1189, 841)]


def extent(view):
    """(x0, y0, x1, y1) of a part/unit at its current position: pins, stubs, labels and fields"""
    xs, ys = [], []
    for p in view.pins:
        (x, y), (ox, oy) = pin_geom(view, p)
        net = view.nets[p['number']]
        reach = STUB + (6.0 if net is None or is_power(net) else 3.0 + LABEL_CHAR * len(net))
        xs += [x, x + ox * reach]
        ys += [y, y + oy * reach]
        xs += [x - 1.5 * abs(oy), x + 1.5 * abs(oy)]     # label text height across the stub
        ys += [y - 1.5 * abs(ox), y + 1.5 * abs(ox)]
    for (bx, by) in body_corners(view):
        xs.append(bx)
        ys.append(by)
    if not xs:
        xs, ys = [view.at[0]], [view.at[1]]
    return min(xs) - 2, min(ys) - 6, max(xs) + 2, max(ys) + 6      # fields above/below


def body_corners(view):
    """corners of the symbol's rectangles/polylines for this unit (and common unit 0), in sheet coords"""
    from schgen import rot_vec
    from sexp import findall, find
    sym = schgen.symlib.get_symbol(view.lib)
    units = {p['unit'] for p in view.pins} | {0}
    out = []
    for sub in findall(sym, 'symbol'):
        parts = str(sub[1]).rsplit('_', 2)
        unit = int(parts[-2]) if len(parts) >= 3 and parts[-2].isdigit() else 0
        if unit not in units:
            continue
        pts = []
        for r in findall(sub, 'rectangle'):
            pts += [(float(find(r, 'start')[1]), float(find(r, 'start')[2])),
                    (float(find(r, 'end')[1]), float(find(r, 'end')[2]))]
        for pl in findall(sub, 'polyline'):
            pts += [(float(xy[1]), float(xy[2])) for xy in findall(find(pl, 'pts'), 'xy')]
        for (sx, sy) in pts:
            vx, vy = rot_vec(sx, -sy, view.rot)
            out.append((view.at[0] + vx, view.at[1] + vy))
    return out


def views(part):
    units = sorted({p['unit'] for p in part.pins} - {0})
    if len(units) <= 1:
        return [(None, part)]
    return [(u, UnitView(part, u, (0, 0))) for u in units]


def pack(sheet):
    items = []
    for part in S.parts[sheet]:
        for u, v in views(part):
            v.at = (0, 0)
            x0, y0, x1, y1 = extent(v)
            items.append((part, u, v, x0, y0, x1 - x0, y1 - y0))
    notes = NOTES.get(sheet, [])
    note_h = sum(1.8 * (n.count('\n') + 1) + 3 for n in notes)
    for name, pw, ph in PAPERS:
        W, H = pw - 40, ph - 30 - note_h
        x, y, shelf, placed = 20.0, 25.0 + note_h, 0.0, []
        ok = True
        for it in sorted(items, key=lambda i: -i[6]):
            w, h = it[5], it[6]
            if x + w > 20 + W:
                x, y, shelf = 20.0, y + shelf + 2, 0.0
            if y + h > 25 + note_h + H or w > W:
                ok = False
                break
            placed.append((it, x, y))
            x += w + 2
            shelf = max(shelf, h)
        if ok:
            break
    else:
        raise SystemExit('%s does not fit on A0' % sheet)
    for (part, u, v, x0, y0, w, h), x, y in placed:
        pos = (snap(x - x0), snap(y - y0))
        if u is None:
            part.at = pos
        else:
            part.unit_at[u] = pos
            if u == min(part.unit_at):
                part.at = pos
    yy = 22.0
    for n in notes:
        S.texts[sheet].append((20.0, yy, n, 1.27))
        yy += 1.8 * (n.count('\n') + 1) + 3
    return name


def ensure_project():
    """main.kicad_pro is written once (with the ERC severities); KiCad owns it afterwards"""
    path = os.path.join(HERE, PROJECT + '.kicad_pro')
    if os.path.exists(path):
        return
    sev = {"bus_definition_conflict": "error", "bus_entry_needed": "error", "bus_to_bus_conflict": "error",
           "bus_to_net_conflict": "error", "different_unit_footprint": "error", "different_unit_net": "error",
           "duplicate_reference": "error", "duplicate_sheet_names": "error", "endpoint_off_grid": "warning",
           "extra_units": "error", "field_name_whitespace": "warning", "footprint_filter": "ignore",
           "footprint_link_issues": "warning", "four_way_junction": "ignore", "ground_pin_not_ground": "warning",
           "hier_label_mismatch": "error", "isolated_pin_label": "warning", "label_dangling": "error",
           "label_multiple_wires": "warning", "lib_symbol_issues": "warning", "lib_symbol_mismatch": "warning",
           "missing_bidi_pin": "warning", "missing_input_pin": "warning", "missing_power_pin": "error",
           "missing_unit": "warning", "multiple_net_names": "warning", "net_not_bus_member": "warning",
           "no_connect_connected": "warning", "no_connect_dangling": "warning", "pin_not_connected": "error",
           "pin_not_driven": "error", "pin_to_pin": "warning", "power_pin_not_driven": "error",
           "similar_labels": "warning", "simulation_model_issue": "ignore", "single_global_label": "ignore",
           "unannotated": "error", "unit_value_mismatch": "error", "unresolved_variable": "error",
           "wire_dangling": "error"}
    pro = {"meta": {"filename": PROJECT + ".kicad_pro", "version": 3},
           "erc": {"erc_exclusions": [], "meta": {"version": 0}, "rule_severities": sev},
           "libraries": {"pinned_footprint_libs": [], "pinned_symbol_libs": []},
           "net_settings": {"classes": [{"name": "Default", "clearance": 0.15, "track_width": 0.2,
                                         "via_diameter": 0.6, "via_drill": 0.3, "diff_pair_gap": 0.25,
                                         "diff_pair_width": 0.2, "priority": -1, "tuning_profile": "",
                                         "pcb_color": "rgba(0, 0, 0, 0.000)",
                                         "schematic_color": "rgba(0, 0, 0, 0.000)"}],
                            "meta": {"version": 4}, "net_colors": None, "netclass_assignments": None,
                            "netclass_patterns": []},
           "sheets": [[str(uuid.uuid5(NS, 'root')), PROJECT]] + [[d[2], d[0]] for d in SHEET_DEFS],
           "text_variables": {}}
    with open(path, 'w') as f:
        json.dump(pro, f, indent=2)
        f.write('\n')
    print('wrote', path)


def main():
    for name, file, suuid, title, page in SHEET_DEFS:
        code = open(os.path.join(HERE, 'capture', 'sheet' + name + '.py')).read()
        exec(compile(code, 'sheet' + name + '.py', 'exec'), dict(NS_SHEET, SH=name))
    refs = {}
    for name in S.parts:
        for p in S.parts[name]:
            if p.ref in refs:
                raise SystemExit('duplicate ref %s on %s and %s' % (p.ref, refs[p.ref], name))
            refs[p.ref] = name
    S.paper = {name: pack(name) for name in S.parts}
    print('papers:', S.paper)
    root_extra = [['text', schgen.QStr('A1200 HDMI - main board, revision A (schematic only)\n'
                                       'Lisa clip-on: inverted PLCC-84 socket, 4 x 74LVC16244A, GW2A-18 FPGA, SDRAM, ADV7513 (HDMI board on an FFC), Si5351, PCM1808, power.\n'
                                       'Generated by gen_capture.py from capture/sheet*.py; ball table hw/main/balls.py.'),
                   ['exclude_from_sim', 'no'], ['at', 25.4, 200.0, 0],
                   ['effects', ['font', ['size', 1.524, 1.524]], ['justify', 'left', 'top']],
                   ['uuid', schgen.uid('root', 'note')]]]
    ensure_project()
    S.write(HERE, ROOT_FILE, 'A1200 HDMI main board rev A', root_extra)
    os.makedirs(os.path.join(HERE, 'build'), exist_ok=True)
    want = {p.ref: dict(p.nets) for name in S.parts for p in S.parts[name]}
    json.dump(want, open(os.path.join(HERE, 'build', 'intended_nets.json'), 'w'), indent=0, sort_keys=True)
    n = sum(len(v) for v in S.parts.values())
    print('wrote %s + %d sheet(s), %d parts' % (ROOT_FILE, len(SHEET_DEFS), n))


if __name__ == '__main__':
    main()
