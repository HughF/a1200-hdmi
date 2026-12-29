#!/usr/bin/env python3
"""Make the 3D pictures and STL models of the boards shown in README.md.

    python3 scripts/render_boards.py [clip main hdmi]

Writes docs/images/<board>-top.png, <board>-bottom.png and docs/models/<board>.stl.
Works on copies, so the boards themselves are never written. Needs kicad-cli and
ImageMagick.

Component models come from the KiCad 3D library. Any that are not already in
build/3dmodels are downloaded there. The KiCad library has no model for the 86-pin memory
chip or the upside-down Lisa socket: those two are drawn here as plain boxes. Their
outlines and pads match our footprints; the heights are only typical values.
"""
import os
import re
import struct
import subprocess
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = os.path.join(ROOT, 'build', '3d')
MODELS = os.path.join(ROOT, 'build', '3dmodels')
URL = 'https://gitlab.com/kicad/libraries/kicad-packages3D/-/raw/10.0.8/'

# Footprint model names the library does not have, and the nearest one it does
SAME_SHAPE = {
    'LQFP-64-1EP_10x10mm_P0.5mm_EP5x5mm': 'LQFP-64_10x10mm_P0.5mm',
    'SOIC-8_5.275x5.275mm_P1.27mm': 'SOIC-8_5.3x5.3mm_P1.27mm',
}
ZOOM = {'hdmi': '0.72'}        # the HDMI socket hangs over the edge and gets cropped at 1
VIEWS = {'top': '-40,0,-20', 'bottom': '-40,0,20'}

BLACK, METAL, BROWN = (.10, .10, .11), (.75, .75, .76), (.20, .15, .12)


def tsop86():
    """Boxes (x0, y0, z0, x1, y1, z1, colour); y points up, as in KiCad models."""
    out = [(-5.08, -11.11, .1, 5.08, 11.11, 1.1, BLACK),
           (-4.4, 9.9, 1.1, -3.8, 10.5, 1.11, METAL)]           # pin 1 mark
    for i in range(43):
        y = 10.5 - .5 * i
        for s in (-1, 1):
            foot = sorted((s * 5.35, s * 5.88))
            leg = sorted((s * 5.08, s * 5.35))
            out.append((foot[0], y - .1, 0, foot[1], y + .1, .13, METAL))
            out.append((leg[0], y - .1, 0, leg[1], y + .1, .6, METAL))
    return out


def lisa_socket():
    o, i, top = 18.0, 15.175, 4.9
    out = [(-o, -o, .4, o, -i, top, BROWN), (-o, i, .4, o, o, top, BROWN),
           (-o, -i, .4, -i, i, top, BROWN), (i, -i, .4, o, i, top, BROWN)]
    for k in range(-10, 11):
        c = 1.27 * k
        for s in (-1, 1):
            tail = sorted((s * 13.3, s * 15.1))
            pin = sorted((s * 14.75, s * i))
            for (a, b), z0, z1 in ((tail, 0, .2), (pin, .2, 4.2)):
                out.append((c - .25, a, z0, c + .25, b, z1, METAL))
                out.append((a, c - .25, z0, b, c + .25, z1, METAL))
    return out


def write_step(path, name, boxes):
    """Write axis-aligned boxes as coloured solids in one STEP part."""
    lines = []

    def e(text):
        lines.append(text)
        return '#%d' % len(lines)

    def refs(items):
        return '(' + ','.join(items) + ')'

    def point(p):
        return e("CARTESIAN_POINT('',(%s))" % ','.join('%.5f' % v for v in p))

    def direction(d):
        return e("DIRECTION('',(%s))" % ','.join('%.1f' % v for v in d))

    app = e("APPLICATION_CONTEXT('automotive design')")
    e("APPLICATION_PROTOCOL_DEFINITION('international standard',"
      "'automotive_design',2000,%s)" % app)
    pctx = e("PRODUCT_CONTEXT('',%s,'mechanical')" % app)
    prod = e("PRODUCT('%s','%s','',(%s))" % (name, name, pctx))
    form = e("PRODUCT_DEFINITION_FORMATION('','',%s)" % prod)
    dctx = e("PRODUCT_DEFINITION_CONTEXT('part definition',%s,'design')" % app)
    pdef = e("PRODUCT_DEFINITION('design','',%s,%s)" % (form, dctx))
    shape = e("PRODUCT_DEFINITION_SHAPE('','',%s)" % pdef)
    mm = e('(LENGTH_UNIT() NAMED_UNIT(*) SI_UNIT(.MILLI.,.METRE.))')
    rad = e('(NAMED_UNIT(*) PLANE_ANGLE_UNIT() SI_UNIT($,.RADIAN.))')
    ster = e('(NAMED_UNIT(*) SI_UNIT($,.STERADIAN.) SOLID_ANGLE_UNIT())')
    unc = e("UNCERTAINTY_MEASURE_WITH_UNIT(LENGTH_MEASURE(1.E-05),%s,"
            "'distance_accuracy_value','')" % mm)
    ctx = e("(GEOMETRIC_REPRESENTATION_CONTEXT(3) "
            "GLOBAL_UNCERTAINTY_ASSIGNED_CONTEXT((%s)) "
            "GLOBAL_UNIT_ASSIGNED_CONTEXT((%s,%s,%s)) "
            "REPRESENTATION_CONTEXT('',''))" % (unc, mm, rad, ster))
    unit = {(a, s): direction([s if k == a else 0 for k in range(3)])
            for a in range(3) for s in (1, -1)}
    origin = e("AXIS2_PLACEMENT_3D('',%s,%s,%s)"
               % (point((0, 0, 0)), unit[2, 1], unit[0, 1]))
    solids, styles = [], []
    for x0, y0, z0, x1, y1, z1, colour in boxes:
        lo, hi = (x0, y0, z0), (x1, y1, z1)
        pos = {c: tuple(hi[k] if c[k] else lo[k] for k in range(3))
               for c in [(a, b, d) for a in (0, 1) for b in (0, 1) for d in (0, 1)]}
        pts = {c: point(p) for c, p in pos.items()}
        verts = {c: e("VERTEX_POINT('',%s)" % p) for c, p in pts.items()}
        edges = {}
        for c in pos:
            for k in range(3):
                if not c[k]:
                    d = tuple(1 if j == k else c[j] for j in range(3))
                    vec = e("VECTOR('',%s,1.)" % unit[k, 1])
                    line = e("LINE('',%s,%s)" % (pts[c], vec))
                    edges[c, d] = e("EDGE_CURVE('',%s,%s,%s,.T.)"
                                    % (verts[c], verts[d], line))
        faces = []
        for k in range(3):
            u, v = (k + 1) % 3, (k + 2) % 3
            for side in (0, 1):
                loop = []
                for a, b in ((0, 0), (1, 0), (1, 1), (0, 1)):
                    c = [0, 0, 0]
                    c[k], c[u], c[v] = side, a, b
                    loop.append(tuple(c))
                if not side:                        # anticlockwise from outside
                    loop.reverse()
                oriented = []
                for a, b in zip(loop, loop[1:] + loop[:1]):
                    fwd = (a, b) in edges
                    oriented.append(e("ORIENTED_EDGE('',*,*,%s,.%s.)" % (
                        edges[(a, b) if fwd else (b, a)], 'T' if fwd else 'F')))
                bound = e("FACE_OUTER_BOUND('',%s,.T.)"
                          % e("EDGE_LOOP('',%s)" % refs(oriented)))
                place = e("AXIS2_PLACEMENT_3D('',%s,%s,%s)" % (
                    pts[loop[0]], unit[k, 1 if side else -1], unit[u, 1]))
                faces.append(e("ADVANCED_FACE('',(%s),%s,.T.)"
                               % (bound, e("PLANE('',%s)" % place))))
        solid = e("MANIFOLD_SOLID_BREP('',%s)" % e("CLOSED_SHELL('',%s)" % refs(faces)))
        solids.append(solid)
        rgb = e("COLOUR_RGB('',%.3f,%.3f,%.3f)" % colour)
        fill = e("FILL_AREA_STYLE('',(%s))" % e("FILL_AREA_STYLE_COLOUR('',%s)" % rgb))
        side = e("SURFACE_SIDE_STYLE('',(%s))" % e('SURFACE_STYLE_FILL_AREA(%s)' % fill))
        style = e('PRESENTATION_STYLE_ASSIGNMENT((%s))'
                  % e('SURFACE_STYLE_USAGE(.BOTH.,%s)' % side))
        styles.append(e("STYLED_ITEM('',(%s),%s)" % (style, solid)))
    rep = e("ADVANCED_BREP_SHAPE_REPRESENTATION('',%s,%s)" % (refs([origin] + solids), ctx))
    e('SHAPE_DEFINITION_REPRESENTATION(%s,%s)' % (shape, rep))
    e("MECHANICAL_DESIGN_GEOMETRIC_PRESENTATION_REPRESENTATION('',%s,%s)"
      % (refs(styles), ctx))
    with open(path, 'w') as f:
        f.write("ISO-10303-21;\nHEADER;\nFILE_DESCRIPTION((''),'2;1');\n"
                "FILE_NAME('%s','',(''),(''),'','','');\n"
                "FILE_SCHEMA(('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'));\n"
                "ENDSEC;\nDATA;\n" % name)
        f.writelines('#%d=%s;\n' % (n, t) for n, t in enumerate(lines, 1))
        f.write('ENDSEC;\nEND-ISO-10303-21;\n')


def fetch(name):
    path = os.path.join(MODELS, name)
    if not os.path.exists(path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        data = urllib.request.urlopen(URL + name, timeout=60).read()
        if not data.startswith(b'ISO-10303-21'):
            raise SystemExit('not a STEP file: ' + URL + name)
        with open(path + '.part', 'wb') as f:
            f.write(data)
        os.replace(path + '.part', path)


def model(path):
    return ('\n\t\t(model "%s"\n\t\t\t(offset (xyz 0 0 0))\n\t\t\t(scale (xyz 1 1 1))'
            '\n\t\t\t(rotate (xyz 0 0 0))\n\t\t)' % path)


def prepare(board):
    """Copy the board with every model pointing at a STEP file we have."""
    with open(os.path.join(ROOT, 'hw', board, board + '.kicad_pcb')) as f:
        text = f.read()
    names = set()

    def swap(m):
        name = m[1]
        for old, new in SAME_SHAPE.items():
            name = name.replace(old, new)
        names.add(name + '.step')
        return '(model "%s/%s.step"' % (MODELS, name)

    text = re.sub(r'\(model "\$\{KICAD\d+_3DMODEL_DIR\}/([^"]+)\.(?:wrl|step)"', swap, text)
    parts = text.split('\n\t(footprint ')
    for n, part in enumerate(parts[1:], 1):
        for key, own in (('TSOP-II-86', 'tsop86'), ('PLCC-84', 'lisa_socket')):
            if key in part.split('\n', 1)[0]:
                parts[n] = part.replace('\n\t)', model('%s/%s.step' % (WORK, own))
                                        + '\n\t)', 1)
    folder = os.path.join(WORK, board)
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, board + '.kicad_pcb'), 'w') as f:
        f.write('\n\t(footprint '.join(parts))
    return names


def normal(a, b, c):
    """Unit normal of a triangle, or zeros if its corners are in one line."""
    u, v = [[q[k] - a[k] for k in range(3)] for q in (b, c)]
    n = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
    size = sum(x * x for x in n) ** .5
    return [x / size for x in n] if size else [0, 0, 0]


def shrink_stl(src, dst, grid=.05):
    """Text STL to binary, points rounded to the grid, so GitHub's viewer (10 MB) takes it."""
    seen, out, tri = set(), [], []
    with open(src) as f:
        for line in f:
            w = line.split()
            if w and w[0] == 'vertex':
                tri.append(tuple(round(float(v) / grid) for v in w[1:]))
                if len(tri) == 3:
                    key = tuple(sorted(tri))
                    if any(normal(*tri)) and key not in seen:
                        seen.add(key)
                        out.append(struct.pack('<12fH', *normal(*tri),
                                               *(v * grid for p in tri for v in p), 0))
                    tri = []
    with open(dst, 'wb') as f:
        f.write(b'A1200 HDMI board'.ljust(80) + struct.pack('<I', len(out)) + b''.join(out))
    if os.path.getsize(dst) > 10e6:
        raise SystemExit(dst + ' is too big for the GitHub viewer')


def run(board, job):
    # each job has its own folder: kicad-cli uses a fixed temporary file name
    folder = os.path.join(WORK, board, job)
    os.makedirs(folder, exist_ok=True)
    pcb = os.path.join(WORK, board, board + '.kicad_pcb')
    if job == 'stl':
        out = os.path.join(folder, 'raw.stl')
        cmd = ['kicad-cli', 'pcb', 'export', 'stl', '--force', '-o', out, pcb]
    else:
        out = os.path.join(folder, 'raw.png')
        cmd = ['kicad-cli', 'pcb', 'render', '--side', job, '--rotate', VIEWS[job],
               '--zoom', ZOOM.get(board, '0.9'), '--perspective', '--quality', 'high', '--background', 'transparent',
               '-w', '2000', '--height', '1500', '-o', out, pcb]
    r = subprocess.run(['nice', '-n', '19'] + cmd, cwd=folder, text=True,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    bad = [l for l in r.stdout.splitlines()
           if re.search(r'not found|error|could not|cannot', l, re.I)]
    if r.returncode or bad:
        raise SystemExit('%s %s failed:\n%s' % (board, job, r.stdout))
    if job == 'stl':
        stl = os.path.join(ROOT, 'docs', 'models', board + '.stl')
        shrink_stl(out, stl)
        out = stl
    else:
        png = os.path.join(ROOT, 'docs', 'images', '%s-%s.png' % (board, job))
        subprocess.run(['magick', out, '-trim', '+repage', '-resize', '1200x1200>',
                        '-strip', png], check=True)
        out = png
    return '%s  %d kB' % (os.path.relpath(out, ROOT), os.path.getsize(out) // 1024)


def main():
    boards = sys.argv[1:] or ['clip', 'main', 'hdmi']
    for d in (WORK, MODELS, os.path.join(ROOT, 'docs', 'images'),
              os.path.join(ROOT, 'docs', 'models')):
        os.makedirs(d, exist_ok=True)
    write_step(os.path.join(WORK, 'tsop86.step'), 'TSOP-II-86', tsop86())
    write_step(os.path.join(WORK, 'lisa_socket.step'), 'PLCC-84 socket', lisa_socket())
    names = set().union(*map(prepare, boards))
    with ThreadPoolExecutor(3) as pool:
        list(pool.map(fetch, names))
        jobs = [(b, j) for b in boards for j in ('top', 'bottom', 'stl')]
        for line in pool.map(lambda bj: run(*bj), jobs):
            print(line)


if __name__ == '__main__':
    main()
