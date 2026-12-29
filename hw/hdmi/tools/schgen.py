"""Write KiCad 10 hierarchical schematics from a Python netlist.

Every symbol pin gets a short wire stub ending in a net label, a power
symbol, or a no-connect flag, so connectivity is explicit and checkable
with ERC and the exported netlist. Nets on more than one sheet become
global labels; nets starting with '+' or equal to 'GND' become power
symbols. Rails without a power_out driver get a PWR_FLAG.
"""
import math, os, uuid
from collections import defaultdict
from sexp import QStr, dumps, find, findall
import symlib

PROJECT = 'main'          # set by gen_capture.py before writing
NS = uuid.UUID('a1200c11-9d3e-4b7a-8c52-6e0f1d4a7b34')
COMPANY = 'A1200 HDMI'
DATE = '2026-12-23'
REV = 'A'
G = 1.27            # schematic grid
STUB = 2.54

def uid(*k):
    return QStr(str(uuid.uuid5(NS, '/'.join(str(x) for x in k))))

def snap(v):
    return round(round(v / G) * G, 4)

_power_ok = {}

def is_power(net):
    """GND and '+' rails that have a stock power symbol; other rails are drawn as labels"""
    if net == 'GND':
        return True
    if not net.startswith('+'):
        return False
    if net not in _power_ok:
        _power_ok[net] = symlib.has_symbol('power:' + net)
    return _power_ok[net]

class Part:
    def __init__(self, ref, lib, value, fp=None, nets=None, at=(0, 0), rot=0,
                 fields=None, rest=None, dnp=False, bom=True, unit_at=None):
        self.ref, self.lib, self.value = ref, lib, value
        self.unit_at = unit_at or {}
        self.sym = symlib.get_symbol(lib)
        self.fp = fp if fp is not None else (symlib.prop(self.sym, 'Footprint') or '')
        self.nets = {str(k): v for k, v in (nets or {}).items()}
        self.at, self.rot = at, rot
        self.fields = fields or {}
        self.dnp = dnp
        self.bom = bom
        self.pins = symlib.pins(self.sym)
        nums = {p['number'] for p in self.pins}
        bad = set(self.nets) - nums
        if bad:
            raise ValueError('%s: no pin(s) %s on %s' % (ref, sorted(bad), lib))
        for p in self.pins:
            if p['number'] not in self.nets:
                if p['type'] == 'no_connect' or rest == 'NC':
                    self.nets[p['number']] = None
                else:
                    raise ValueError('%s: pin %s (%s) not assigned' % (ref, p['number'], p['name']))

class UnitView:
    """one unit of a multi-unit Part, placed at its own position"""
    def __init__(self, part, unit, at):
        self.ref, self.lib, self.value, self.fp = part.ref, part.lib, part.value, part.fp
        self.rot, self.fields, self.dnp, self.bom, self.nets = part.rot, part.fields, part.dnp, part.bom, part.nets
        self.at = at
        first = unit == min({p['unit'] for p in part.pins} - {0})
        self.pins = [p for p in part.pins if p['unit'] == unit or (p['unit'] == 0 and first)]

def rot_vec(vx, vy, deg):
    """rotate a screen vector (y down) counter-clockwise on screen"""
    t = math.radians(deg)
    c, s = round(math.cos(t), 6), round(math.sin(t), 6)
    return (vx * c + vy * s, -vx * s + vy * c)

def pin_geom(part, p):
    """(point, outward unit vector) in sheet coords"""
    vx, vy = rot_vec(p['x'], -p['y'], part.rot)
    a = math.radians(p['angle'] + 180)
    ox, oy = rot_vec(round(math.cos(a), 6), -round(math.sin(a), 6), part.rot)
    return (snap(part.at[0] + vx), snap(part.at[1] + vy)), (round(ox), round(oy))

def bbox(part):
    xs, ys = [], []
    for p in part.pins:
        (x, y), _ = pin_geom(part, p)
        xs.append(x)
        ys.append(y)
    return min(xs), min(ys), max(xs), max(ys)

def font(size=1.27, justify=None, hide=False):
    e = ['effects', ['font', ['size', size, size]]]
    if justify:
        e.append(['justify'] + justify)
    if hide:
        e.append(['hide', 'yes'])
    return e

def prop(key, val, x, y, hide=False, angle=0, justify=None):
    p = ['property', QStr(key), QStr(val), ['at', x, y, angle]]
    if hide:
        p.append(['hide', 'yes'])
    p.append(font(justify=justify))
    return p

class Schematic:
    def __init__(self, root_uuid, sheets):
        """sheets: list of (name, file, uuid, title, page)"""
        self.root_uuid = root_uuid
        self.sheets = sheets
        self.parts = defaultdict(list)
        self.texts = defaultdict(list)
        self.libs = {}
        self.pwr_n = 0
        self.pwr_seen = {}

    def add(self, sheet, part):
        self.parts[sheet].append(part)
        return part

    def note(self, sheet, x, y, text, size=1.27):
        self.texts[sheet].append((x, y, text, size))

    # ------------------------------------------------------------------
    def net_sheets(self):
        ns = defaultdict(set)
        for sh, parts in self.parts.items():
            for pt in parts:
                for n in pt.nets.values():
                    if n:
                        ns[n].add(sh)
        return ns

    def netlist(self):
        nets = defaultdict(list)
        for sh, parts in self.parts.items():
            for pt in parts:
                for p in pt.pins:
                    n = pt.nets[p['number']]
                    if n:
                        nets[n].append((pt.ref, p['number'], p['type']))
        return nets

    def lib_symbol(self, libid):
        if libid not in self.libs:
            self.libs[libid] = symlib.get_symbol(libid)
        return libid

    def symbol_inst(self, sheet_uuid, sh, libid, ref, value, at, rot, fields, pins, fp='',
                    dnp=False, field_pos=None, in_bom=True, on_board=None, unit=1):
        self.lib_symbol(libid)
        x, y = at
        s = ['symbol', ['lib_id', QStr(libid)], ['at', x, y, rot], ['unit', unit],
             ['body_style', 1], ['exclude_from_sim', 'no'], ['in_bom', 'yes' if in_bom else 'no'],
             ['on_board', 'yes' if (in_bom if on_board is None else on_board) else 'no'],
             ['in_pos_files', 'yes' if in_bom else 'no'],
             ['dnp', 'yes' if dnp else 'no'], ['uuid', uid(sh, ref) if unit == 1 else uid(sh, ref, 'u', unit)]]
        rp, vp = field_pos or ((x, y - 3.81, False), (x, y + 3.81, False))
        fa = 90 if rot % 180 == 90 else 0     # KiCad applies the symbol rotation to field text
        s.append(prop('Reference', ref, rp[0], rp[1], hide=rp[2], angle=fa))
        s.append(prop('Value', value, vp[0], vp[1], hide=vp[2], angle=fa))
        s.append(prop('Footprint', fp, x, y, hide=True))
        s.append(prop('Datasheet', fields.get('Datasheet', ''), x, y, hide=True))
        s.append(prop('Description', fields.get('Description', ''), x, y, hide=True))
        for k, v in fields.items():
            if k not in ('Datasheet', 'Description'):
                s.append(prop(k, v, x, y, hide=True))
        for num in pins:
            s.append(['pin', QStr(num), ['uuid', uid(sh, ref, 'pin', num)]])
        s.append(['instances', ['project', QStr(PROJECT),
                                ['path', QStr('/%s/%s' % (self.root_uuid, sheet_uuid)),
                                 ['reference', QStr(ref)], ['unit', unit]]]])
        return s

    def power_inst(self, sheet_uuid, sh, net, pt, out):
        """power symbol (or GND) whose pin sits on pt, body pointing along out"""
        self.pwr_n += 1
        # neighbouring symbols of the same rail show the name once
        seen = self.pwr_seen.setdefault((sh, net), [])
        quiet = any(abs(px - pt[0]) <= 5.1 and abs(py - pt[1]) <= 5.1 for px, py in seen)
        seen.append(pt)
        ref = '#PWR%03d' % self.pwr_n
        if net == 'GND':
            libid = 'power:GND'
            rot = {(0, 1): 0, (1, 0): 90, (0, -1): 180, (-1, 0): 270}[out]
        else:
            libid = 'power:' + net
            rot = {(0, -1): 0, (-1, 0): 90, (0, 1): 180, (1, 0): 270}[out]
        x, y = pt
        tx, ty = x + out[0] * 5.0, y + out[1] * 5.0
        if out[0] == 0:
            ty = y + out[1] * (5.5 if net != 'GND' else 4.5)
        return self.symbol_inst(sheet_uuid, sh, libid, ref, net, pt, rot, {}, ['1'],
                                field_pos=((x, y, True), (snap(tx), snap(ty), quiet)), in_bom=False)

    def label(self, kind, net, pt, out, sh):
        x, y = pt
        ang = {(1, 0): 0, (0, -1): 90, (-1, 0): 180, (0, 1): 270}[out]
        just = ['left', 'bottom'] if ang in (0, 90) else ['right', 'bottom']
        if kind != 'global' and ang in (0, 180):
            just = ['left'] if ang == 0 else ['right']      # horizontal stub: text centred on the stub's line, not above it
        if kind == 'global':
            just = ['left'] if ang in (0, 90) else ['right']
            return ['global_label', QStr(net), ['shape', 'bidirectional'], ['at', x, y, ang],
                    ['fields_autoplaced', 'yes'], font(justify=just),
                    ['uuid', uid(sh, 'gl', net, x, y)],
                    ['property', QStr('Intersheetrefs'), QStr('${INTERSHEET_REFS}'), ['at', x, y, 0],
                     font(size=1.27, justify=['left'], hide=True)]]
        return ['label', QStr(net), ['at', x, y, ang], font(justify=just), ['uuid', uid(sh, 'lb', net, x, y)]]

    # ------------------------------------------------------------------
    def build_sheet(self, name, file, suuid, title, page):
        items = []
        nsheets = self.net_sheets()
        flagged = self.flag_nets
        for pt in self.parts[name]:
            items.extend(self.place_part(name, suuid, pt, nsheets))
        # PWR_FLAGs for rails that nothing drives, placed once on the first sheet using them
        fx = 30.48
        for net in sorted(flagged):
            if sorted(nsheets[net])[0] != name:
                continue
            pt = (snap(fx), snap(266.7))
            if is_power(net):
                items.append(self.power_inst(suuid, name, net, pt, (0, 1) if net == 'GND' else (0, -1)))
            else:
                kind = 'global' if len(nsheets[net]) > 1 else 'local'
                items.append(self.label(kind, net, pt, (0, 1), name))
            self.pwr_n += 1
            ref = '#FLG%03d' % self.pwr_n
            items.append(self.symbol_inst(suuid, name, 'power:PWR_FLAG', ref, 'PWR_FLAG', pt,
                                          0 if net == 'GND' else 180, {}, ['1'],
                                          field_pos=((pt[0], pt[1], True),
                                                     (pt[0], pt[1] + (-4 if net == 'GND' else 4), True)),
                                          in_bom=False))
            fx += 12.7
        for (x, y, t, size) in self.texts[name]:
            items.append(['text', QStr(t), ['exclude_from_sim', 'no'], ['at', x, y, 0],
                          ['effects', ['font', ['size', size, size]], ['justify', 'left', 'top']],
                          ['uuid', uid(name, 'txt', x, y)]])
        return self.wrap(suuid, title, page, items, paper=getattr(self, 'paper', {}).get(name, 'A3'))

    def place_part(self, sh, suuid, pt, nsheets):
        units = sorted({p['unit'] for p in pt.pins} - {0})
        if len(units) <= 1:
            return self.place_unit(sh, suuid, pt, nsheets, pt, units[0] if units else 1)
        out = []
        for i, u in enumerate(units):
            view = UnitView(pt, u, pt.unit_at.get(u, (pt.at[0] + 76.2 * i, pt.at[1])))
            out.extend(self.place_unit(sh, suuid, view, nsheets, pt, u))
        return out

    def place_unit(self, sh, suuid, pt, nsheets, part, unit):
        out = []
        x0, y0, x1, y1 = bbox(pt)
        small = len(pt.pins) <= 3 and not pt.lib.startswith('Connector_Generic')
        if pt.lib in ('Device:R', 'Device:C', 'Device:C_Polarized', 'Device:L', 'Device:FerriteBead',
                      'Device:Fuse', 'Device:LED') and pt.rot in (90, 270):
            fpos = ((pt.at[0], pt.at[1] - 2.8, False), (pt.at[0], pt.at[1] + 3.0, False))
        elif pt.lib == 'Connector:TestPoint':
            fpos = ((snap(x1 + 1.27), snap(pt.at[1] - 1.27), False), (snap(x1 + 1.27), snap(pt.at[1] + 1.27), True))
        elif small:
            fpos = ((snap(x1 + 1.27), snap(pt.at[1] - 1.27), False), (snap(x1 + 1.27), snap(pt.at[1] + 1.27), False))
        else:
            cx = snap((x0 + x1) / 2)
            # a power symbol and its name hang 6-8 mm off a pin stub: keep the fields clear of them
            up = 14.0 if any(pin_geom(pt, p)[1] == (0, -1) for p in pt.pins) else 0.0
            down = 14.0 if any(pin_geom(pt, p)[1] == (0, 1) for p in pt.pins) else 0.0
            fpos = ((cx, snap(y0 - 3.81 - up), False), (cx, snap(y1 + 3.81 + down), False))
        fields = dict(pt.fields)
        out.append(self.symbol_inst(suuid, sh, pt.lib, pt.ref, pt.value, pt.at, pt.rot, fields,
                                    sorted({p['number'] for p in pt.pins}), fp=pt.fp, dnp=pt.dnp,
                                    field_pos=fpos, in_bom=pt.bom, on_board=True, unit=unit))
        done = set()
        for p in pt.pins:
            (x, y), o = pin_geom(pt, p)
            net = pt.nets[p['number']]
            key = (x, y)
            if key in done:
                continue      # stacked pins (e.g. multiple GND on one point)
            done.add(key)
            if net is None:
                if p['type'] != 'no_connect':
                    out.append(['no_connect', ['at', x, y], ['uuid', uid(sh, pt.ref, 'nc', p['number'])]])
                continue
            ex, ey = snap(x + o[0] * STUB), snap(y + o[1] * STUB)
            out.append(['wire', ['pts', ['xy', x, y], ['xy', ex, ey]],
                        ['stroke', ['width', 0], ['type', 'default']],
                        ['uuid', uid(sh, pt.ref, 'w', p['number'])]])
            if is_power(net):
                out.append(self.power_inst(suuid, sh, net, (ex, ey), o))
            else:
                kind = 'global' if len(nsheets[net]) > 1 else 'local'
                out.append(self.label(kind, net, (ex, ey), o, sh))
        return out

    def wrap(self, suuid, title, page, items, paper='A3'):
        libsyms = ['lib_symbols'] + [self.libs[k] for k in sorted(self.libs)]
        doc = ['kicad_sch', ['version', 20260306], ['generator', QStr('eeschema')],
               ['generator_version', QStr('10.0')], ['uuid', QStr(suuid)], ['paper', QStr(paper)],
               ['title_block', ['title', QStr(title)], ['date', QStr(DATE)], ['rev', QStr(REV)],
                ['company', QStr(COMPANY)],
                ['comment', 1, QStr('Generated by gen_capture.py from capture/sheet*.py')]],
               libsyms] + items
        return doc

    def compute_flags(self):
        nets = self.netlist()
        self.flag_nets = set()
        for n, nodes in nets.items():
            types = {t for _, _, t in nodes}
            if 'power_out' in types:
                continue
            if is_power(n) or 'power_in' in types:
                self.flag_nets.add(n)

    def write(self, outdir, root_file, root_title, root_extra):
        self.compute_flags()
        for (name, file, suuid, title, page) in self.sheets:
            self.libs = {}
            doc = self.build_sheet(name, file, suuid, title, page)
            doc[[i for i, x in enumerate(doc) if isinstance(x, list) and x[0] == 'lib_symbols'][0]] = \
                ['lib_symbols'] + [self.libs[k] for k in sorted(self.libs)]
            with open(os.path.join(outdir, file), 'w') as f:
                f.write(dumps(doc) + '\n')
        # root
        self.libs = {}
        items = list(root_extra)
        for i, (name, file, suuid, title, page) in enumerate(self.sheets):
            x = 25.4 + (i % 3) * 120.65
            y = 38.1 + (i // 3) * 76.2
            items.append(['sheet', ['at', x, y], ['size', 101.6, 50.8], ['exclude_from_sim', 'no'],
                          ['in_bom', 'yes'], ['on_board', 'yes'], ['dnp', 'no'],
                          ['fields_autoplaced', 'yes'],
                          ['stroke', ['width', 0.1524], ['type', 'solid']], ['fill', ['color', 0, 0, 0, 0.0]],
                          ['uuid', QStr(suuid)],
                          ['property', QStr('Sheetname'), QStr(name), ['at', x, y - 0.7116, 0],
                           font(justify=['left', 'bottom'])],
                          ['property', QStr('Sheetfile'), QStr(file), ['at', x, y + 51.3916, 0],
                           font(justify=['left', 'top'])],
                          ['instances', ['project', QStr(PROJECT),
                                         ['path', QStr('/' + self.root_uuid), ['page', QStr(page)]]]]])
            items.append(['text', QStr(title), ['exclude_from_sim', 'no'], ['at', x + 2.54, y + 5.08, 0],
                          ['effects', ['font', ['size', 1.524, 1.524]], ['justify', 'left', 'top']],
                          ['uuid', uid('root', 'title', name)]])
        doc = self.wrap(self.root_uuid, root_title, '1', items)
        doc[[i for i, x in enumerate(doc) if isinstance(x, list) and x[0] == 'lib_symbols'][0]] = ['lib_symbols']
        doc.append(['sheet_instances', ['path', QStr('/'), ['page', QStr('1')]]])
        with open(os.path.join(outdir, root_file), 'w') as f:
            f.write(dumps(doc) + '\n')
