#!/usr/bin/env python3
"""Generate lib/hdmi.pretty (the HDMI board's own footprints). Run from this directory:  python3 gen_footprints.py

  CMC_Murata_DLW21S_2.0x1.2mm
      Land pattern of Murata's reference specification JEFL243C-0003T-01 (docs/refs/hw/DLW21SN_murata_JEFL243C.pdf),
      section 16.7 "Standard Land Dimensions (Reflow)": four pads 0.8 x 0.4 mm, two rows 0.8 mm apart (centres), the pads
      of a row 1.0 mm apart (outer span 2.6 mm). Pad numbers as the terminal drawing of section 5 ((1) top left, (2) top
      right, (3) bottom right, (4) bottom left; windings 1-2 and 4-3). Seen from the other side the drawing is
      mirrored, which keeps both windings in their rows, and the part has no polarity, so the numbering is valid on the
      PCB top view either way.
"""
import os
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, 'lib', 'hdmi.pretty')
NS = uuid.UUID('b41d7e90-3f2a-4c68-8d15-a9e07c52f3b6')
U = lambda *k: str(uuid.uuid5(NS, '/'.join(str(x) for x in k)))


def cmc():
    name = 'CMC_Murata_DLW21S_2.0x1.2mm'
    px, py, pw, ph = 0.9, 0.4, 0.8, 0.4          # pad centre x, y, size
    out = ['(footprint "%s"' % name, '\t(version 20240108)', '\t(generator "gen_footprints.py")', '\t(layer "F.Cu")',
           '\t(descr "Murata DLW21S 0805 common mode choke, land pattern from JEFL243C-0003T-01 section 16.7 (pads 0.8 x 0.4, rows 0.8 mm, span 2.6 mm)")',
           '\t(tags "common mode choke 0805 DLW21S")',
           '\t(property "Reference" "REF**" (at 0 -2.2 0) (layer "F.SilkS") (uuid "%s") (effects (font (size 1 1) (thickness 0.15))))' % U('ref'),
           '\t(property "Value" "%s" (at 0 2.2 0) (layer "F.Fab") (uuid "%s") (effects (font (size 1 1) (thickness 0.15))))' % (name, U('val')),
           '\t(property "Footprint" "" (at 0 0 0) (layer "F.Fab") (hide yes) (uuid "%s") (effects (font (size 1.27 1.27))))' % U('fp'),
           '\t(property "Datasheet" "" (at 0 0 0) (layer "F.Fab") (hide yes) (uuid "%s") (effects (font (size 1.27 1.27))))' % U('ds'),
           '\t(property "Description" "" (at 0 0 0) (layer "F.Fab") (hide yes) (uuid "%s") (effects (font (size 1.27 1.27))))' % U('de'),
           '\t(attr smd)']
    # body 2.0 x 1.2 on the fab layer, pin-1 corner marked
    bx, by = 1.0, 0.6
    pts = [(-bx, -by), (bx, -by), (bx, by), (-bx, by), (-bx, -by)]
    for i in range(4):
        out.append('\t(fp_line (start %.3f %.3f) (end %.3f %.3f) (stroke (width 0.1) (type solid)) (layer "F.Fab") (uuid "%s"))'
                   % (pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1], U('fab', i)))
    out.append('\t(fp_line (start -0.4 -0.75) (end 0.4 -0.75) (stroke (width 0.12) (type solid)) (layer "F.SilkS") (uuid "%s"))' % U('s1'))
    out.append('\t(fp_line (start -0.4 0.75) (end 0.4 0.75) (stroke (width 0.12) (type solid)) (layer "F.SilkS") (uuid "%s"))' % U('s2'))
    out.append('\t(fp_circle (center -1.75 -0.75) (end -1.65 -0.75) (stroke (width 0.12) (type solid)) (fill none) (layer "F.SilkS") (uuid "%s"))' % U('p1'))
    cx, cy = 1.55, 0.85
    cp = [(-cx, -cy), (cx, -cy), (cx, cy), (-cx, cy), (-cx, -cy)]
    for i in range(4):
        out.append('\t(fp_line (start %.3f %.3f) (end %.3f %.3f) (stroke (width 0.05) (type solid)) (layer "F.CrtYd") (uuid "%s"))'
                   % (cp[i][0], cp[i][1], cp[i + 1][0], cp[i + 1][1], U('crt', i)))
    for num, x, y in ((1, -px, -py), (2, px, -py), (3, px, py), (4, -px, py)):
        out.append('\t(pad "%d" smd rect (at %.3f %.3f) (size %.2f %.2f) (layers "F.Cu" "F.Paste" "F.Mask") (uuid "%s"))'
                   % (num, x, y, pw, ph, U('pad', num)))
    out.append(')')
    return name, '\n'.join(out) + '\n'


def main():
    os.makedirs(OUT, exist_ok=True)
    name, text = cmc()
    with open(os.path.join(OUT, name + '.kicad_mod'), 'w') as f:
        f.write(text)
    print('wrote', name)


if __name__ == '__main__':
    main()
