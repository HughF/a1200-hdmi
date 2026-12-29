#!/usr/bin/env python3
"""Choose the FPGA ball of every signal from the placement, and write ball_table.py (read by balls.py).

All eight banks run at 3.3 V, so any ordinary I/O ball can carry any signal. The clock inputs stay on their dedicated balls
(balls.FIXED) and configuration balls are not used. Each signal has a place where its track reaches the edge of the FPGA; the
assignment with the smallest sum of squared distances is the one in which neighbours stay neighbours, so tracks do not cross.
The outer two rows of balls escape on the top layer, the others need a via: signals that arrive on top prefer the outer
rows, the far side of the SDRAM (reached on the underside) prefers the inner ones.
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.environ.get('PCBTOOLS', os.path.join(HERE, '..', '..', '..', 'kicad-scripted-pcb', 'tools')))
import pcbnew
import partdata
import balls
from buses import SLOTS, BLUE
from placement import LX, LY, FPGA

ROWS = 'ABCDEFGHJKLMNPRT'


def ball_xy(b):
    return FPGA[0] - 7.5 + int(b[1:]) - 1, FPGA[1] - 7.5 + ROWS.index(b[0])


def ring(b):
    r, c = ROWS.index(b[0]), int(b[1:]) - 1
    return min(r, c, 15 - r, 15 - c) + 1


def hungarian(cost):
    """rows <= columns; returns the column of each row"""
    n, m, inf = len(cost), len(cost[0]), float('inf')
    u, v, p, way = [0] * (n + 1), [0] * (m + 1), [0] * (m + 1), [0] * (m + 1)
    for i in range(1, n + 1):
        p[0], j0 = i, 0
        minv, used = [inf] * (m + 1), [False] * (m + 1)
        while True:
            used[j0] = True
            i0, delta, j1 = p[j0], inf, 0
            for j in range(1, m + 1):
                if not used[j]:
                    c = cost[i0 - 1][j - 1] - u[i0] - v[j]
                    if c < minv[j]:
                        minv[j], way[j] = c, j0
                    if minv[j] < delta:
                        delta, j1 = minv[j], j
            for j in range(m + 1):
                if used[j]:
                    u[p[j]] += delta
                    v[j] -= delta
                else:
                    minv[j] -= delta
            j0 = j1
            if p[j0] == 0:
                break
        while j0:
            j1 = way[j0]
            p[j0], j0 = p[j1], j1
    out = [0] * n
    for j in range(1, m + 1):
        if p[j]:
            out[p[j] - 1] = j - 1
    return out


def main():
    b = pcbnew.LoadBoard(os.path.join(HERE, 'build', 'placed.kicad_pcb'))
    pads = {}
    for f in b.GetFootprints():
        for p in f.Pads():
            q = p.GetPosition()
            pads.setdefault(p.GetNetname().split('/')[-1], []).append(
                (f.GetReference(), pcbnew.ToMM(q.x) - LX, pcbnew.ToMM(q.y) - LY))
    want = {}                                                    # net -> (x, y, layer)
    w, n, e, s = FPGA[0] - 7.5, FPGA[1] - 7.5, FPGA[0] + 7.5, FPGA[1] + 7.5
    fixed = dict(balls.FIXED, **SLOTS)                           # buses.py has the bundled signals
    for k, net in enumerate(BLUE):                               # they arrive from the left on the underside
        want[net] = (w, -3.4 + 0.5 * k, 'B')
    for net in balls.NETS:
        if net in want or net in fixed:
            continue
        src = net + '_R' if net == 'SD_CLK' else net
        ref, x, y = next((q for q in pads[src] if q[0] in ('U7', 'U8', 'U9', 'U10', 'R401')), None) or \
            next(q for q in pads[src] if q[0] != 'U5')
        if ref == 'U7':                                          # the SDRAM is wider than the FPGA: squeeze its pins on to the lower edge
            want[net] = (FPGA[0] + (x - FPGA[0]) * 0.72, s, 'F' if y < 19.2 else 'B')
        elif ref == 'U8':                                        # its rear side by way of the underside, or the few in front
            want[net] = (e - 2, n + 1.5, 'B') if y < 0 else (e, FPGA[1] + 1, 'B')
        else:
            want[net] = (e, s, 'B')
    nets = list(want)
    free = [k for k, p in balls.B.items() if p['TYPE'] == 'I/O' and p.get('CFG') not in partdata.CFG_PINS and k not in fixed.values()]
    cost = []
    for net in nets:
        x, y, layer = want[net]
        row = []
        for k in free:
            bx, by = ball_xy(k)
            r = ring(k)
            c = (bx - x) ** 2 + (by - y) ** 2
            c += (30 * (r - 2) if layer == 'F' and r > 2 else 25 * (3 - r) if layer == 'B' and r < 3 else 0)
            c += 3 if k in balls.CLOCKISH else 0
            c += 1000 if net.startswith('SD_') and k[0] in 'ABCDEFGHJ' else 0     # keep the SDRAM on the lower side
            row.append(c)
        cost.append(row)
    pick = hungarian(cost)
    table = dict(fixed)
    table.update({net: free[j] for net, j in zip(nets, pick)})
    with open(os.path.join(HERE, 'ball_table.py'), 'w') as f:
        f.write('"""Signal -> FPGA ball. WRITTEN by assign_balls.py from the placement; do not edit. Used by balls.py."""\nBALL = {\n')
        for net in balls.NETS:
            f.write('    %r: %r,\n' % (net, table[net]))
        f.write('}\n')
    print('%d signals in bundles, %d placed by distance' % (len(fixed), len(nets)))


if __name__ == '__main__':
    main()
