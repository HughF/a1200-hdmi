#!/usr/bin/env bash
# Route the slow signals and supplies of the HDMI board with KiCadRoutingTools:  ./krt_route.sh [in.kicad_pcb [out.kicad_pcb]]
#
# The TMDS pairs and every ground via are already there (pairs.py) and are locked while the router runs. See
# hw/main/krt_route.sh for the reasons behind the options and for the environment variables KRT, KRT_PY and PCBNEW_PY.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TOOLS=${PCBTOOLS:-$HERE/../../../kicad-scripted-pcb/tools}
KRT=${KRT:-$HOME/tools/KiCadRoutingTools}
PY=${KRT_PY:-$HOME/tools/krt-venv/bin/python}
KPY=${PCBNEW_PY:-python3}
NAME=hdmi

IN=$(realpath "${1:-$HERE/build/placed.kicad_pcb}")
OUT=$(realpath -m "${2:-$HERE/build/krt_routed.kicad_pcb}")
[ "$IN" != "$OUT" ] || { echo "refusing to write over the input"; exit 1; }
W=$HERE/build/krt; rm -rf "$W"; mkdir -p "$W"; cp "$IN" "$W/in.kicad_pcb"
for s in in p1 p1b p2 p2d p3 p4 p5; do cp "$HERE/$NAME.kicad_pro" "$W/$s.kicad_pro"; done
cd "$W"
quiet() { grep -v "assert\|Debug" | sed 's/^/    /' || true; }
$KPY -c "import sys, pcbnew
b = pcbnew.LoadBoard(sys.argv[1]); t = b.Tracks()
for i in range(len(t)): t[i].SetLocked(True)
pcbnew.SaveBoard(sys.argv[1], b, True)" in.kicad_pcb 2>&1 | quiet
R="nice -n 19 $PY $KRT/py_router/route.py"
COMMON="--clearance 0.15 --track-width 0.15 --via-size 0.5 --via-drill 0.3 --layers F.Cu B.Cu --layer-costs 1.0 1.0 --escalation off --same-net-pad-clearance 0.15"
POWER=(--power-nets +3V3 +5V '*HDMI_5V' --power-nets-widths 0.3 0.4 0.4)
summary() { grep -E "Single-ended|Multi-point:" "$1" | tail -2 | sed 's/^ */    /' || true; }
echo "1/3 supplies and slow signals"
$R in.kicad_pcb p1.kicad_pcb --nets +3V3 +5V '*HDMI_5V' $COMMON --grid-step 0.05 "${POWER[@]}" > p1.log 2>&1 || true; summary p1.log
$R p1.kicad_pcb p1b.kicad_pcb --nets '*' '!GND' $COMMON --grid-step 0.05 "${POWER[@]}" > p1b.log 2>&1 || true; summary p1b.log
[ -f p1b.kicad_pcb ] || { echo "the router wrote no board: see $W/p1.log and p1b.log"; exit 1; }
echo "2/3 straighten"
nice -n 19 $PY $KRT/py_router/pull_straight.py p1b.kicad_pcb p2.kicad_pcb --given in.kicad_pcb --clearance 0.15 > p2.log 2>&1 || true
[ -f p2.kicad_pcb ] || { echo "pull_straight.py wrote no board: see $W/p2.log"; exit 1; }
$KPY "$TOOLS/drop_dangling.py" p2.kicad_pcb p2d.kicad_pcb '*' 2>&1 | quiet
[ -f p2d.kicad_pcb ] || { echo "drop_dangling.py refused its own result"; exit 1; }
$KPY "$TOOLS/straighten.py" p2d.kicad_pcb p3.kicad_pcb 0.15 2>&1 | quiet
$KPY "$TOOLS/miter_corners.py" p3.kicad_pcb p4.kicad_pcb 2>&1 | quiet
$KPY "$TOOLS/extend_into_pads.py" p4.kicad_pcb p5.kicad_pcb 2>&1 | quiet
$KPY "$TOOLS/straighten.py" p5.kicad_pcb "$OUT" 0.15 2>&1 | quiet        # the last two can leave a step behind
echo "3/3 grade"
$KPY "$TOOLS/grade.py" "$OUT" --project "$HERE/$NAME.kicad_pro" 2>&1 | quiet
$KPY "$TOOLS/track_audit.py" "$OUT" GND 2>&1 | quiet
$KPY "$TOOLS/straighten.py" --check "$OUT" 0.15 2>&1 | quiet
echo "wrote $OUT"
