#!/usr/bin/env bash
# Route the main board with KiCadRoutingTools (https://github.com/drandyhaas/KiCadRoutingTools, MIT).
#
#   ./krt_route.sh [in.kicad_pcb [out.kicad_pcb]]     (default build/placed.kicad_pcb -> build/krt_routed.kicad_pcb)
#
# Never writes over its input. This is the recipe to copy for a new board: change the block
# marked BOARD below (plane nets, supply nets and widths, rules) and leave the order alone.
#
#   0  5 V stubs LISA_* nets, on an empty board, so that they come out short
#   1  signals   every other net except the plane nets, --ordering ${ORDER:-inside_out}
#   1b repair    nets not yet routed: finer grid, every layer at equal cost
#   (no plane step: build_pcb.py has already joined every GND and +3V3 pad to its plane, see power_vias.py)
#   2  straighten  tools/straighten.py (no staircases), tools/extend_into_pads.py (tracks that stop at a pad's edge run on
#                to its centre). Not clean_tracks.py or miter_corners.py: the router (0.25.3) leaves nothing for them to do
#   3  grade     tools/grade.py: KiCad DRC with the project rules + vias on pads / sharp corners
#
# Needs KiCadRoutingTools of 2026-12-28 (0.25.3) or later: older ones leave staircases beside fine-pitch parts.
#
# On every router call: --escalation off (without it the router uses tracks and vias smaller
# than the fab allows, and does not say so) and --same-net-pad-clearance 0.15 (this is what keeps vias off pads).
#
# Env: KRT = KiCadRoutingTools checkout (default ~/tools/KiCadRoutingTools), KRT_PY = the Python
# with its requirements (default python3), PCBNEW_PY = a Python that can import pcbnew
# (default python3; the two can differ, e.g. a venv for the router and the system one for KiCad).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TOOLS=${PCBTOOLS:-$HERE/../../../kicad-scripted-pcb/tools}
KRT=${KRT:-$HOME/tools/KiCadRoutingTools}
PY=${KRT_PY:-$HOME/tools/krt-venv/bin/python}
KPY=${PCBNEW_PY:-python3}

# ---------------------------------------------------------------- BOARD
NAME=main
LAYERS=${LAYERS:-"F.Cu In1.Cu In2.Cu B.Cu"}
COSTS=${COSTS:-"1.0 9.0 4.0 1.0"}                  # outer layers for signals; GND (In1) is kept whole, In2 only if needed
PLANES=(GND +3V3 VCC_CORE)                        # plane nets: never routed here
POWER=(--power-nets +5V +5V_LISA +5V_AUX +1V0 VCC_CORE VCCPLL +1V8 '*SW_3V3' '*SW_1V0' '*AVDD' '*DVDD' '*PVDD' '*3V3_ADV' --power-nets-widths 0.4 0.4 0.4 0.4 0.4 0.3 0.4 0.4 0.4 0.3 0.3 0.3 0.3)     # supply nets that are routed as tracks
RULES="--clearance 0.15 --track-width 0.15 --via-size 0.5 --via-drill 0.3"
# ----------------------------------------------------------------------

IN=$(realpath "${1:-$HERE/build/placed.kicad_pcb}")
OUT=${2:-$HERE/build/krt_routed.kicad_pcb}
mkdir -p "$(dirname "$OUT")"; OUT=$(realpath -m "$OUT")
[ "$IN" != "$OUT" ] || { echo "refusing to write over the input"; exit 1; }
[ -f "$KRT/py_router/route.py" ] || { echo "KiCadRoutingTools not found at $KRT (set KRT)"; exit 1; }
W=${KRT_WORK:-$HERE/build/krt}
rm -rf "$W"; mkdir -p "$W"
cp "$IN" "$W/in.kicad_pcb"
pro() { for e in kicad_pro kicad_dru; do [ ! -f "$HERE/$NAME.$e" ] || cp "$HERE/$NAME.$e" "$W/$1.$e"; done; }
for s in in pp p0 p1 p1b p2a p2w p2; do pro $s; done      # the router reads the rules beside each board
cd "$W"
# the tracks drawn by power_vias.py and buses.py are locked while the router runs, so that its finishing pass leaves
# them alone. They stay locked in the finished board: straighten.py --check then knows they are meant to be that way
lock() { $KPY -c "import sys, pcbnew
b = pcbnew.LoadBoard(sys.argv[1]); t = b.Tracks()
for i in range(len(t)): t[i].SetLocked(sys.argv[2] == '1')
pcbnew.SaveBoard(sys.argv[1], b, True)" "$1" "$2" 2>&1 | quiet || true; }
quiet() { grep -v "assert\|Debug" | sed 's/^/    /'; }
lock in.kicad_pcb 1
R="nice -n 19 $PY $KRT/py_router/route.py"
COMMON="--no-bga-zones $RULES --layers $LAYERS --escalation off --same-net-pad-clearance 0.15"
EXCL=(); for n in "${PLANES[@]}"; do EXCL+=("!$n"); done
summary() { grep -E "Single-ended|Multi-point:" "$1" | tail -2 | sed 's/^ */    /' || true; }

echo "1/3 signals"
# 5 V stubs (Lisa pin to buffer input) and the 2 mm hops to the resistors first: the stubs must stay under 15 mm (tools/check_lengths.py)
$R in.kicad_pcb pp.kicad_pcb --nets VCCPLL +1V0 +1V8 '*AVDD' '*DVDD' '*PVDD' '*3V3_ADV' '*SW_*' $COMMON --layer-costs $COSTS --grid-step 0.05 \
    "${POWER[@]}" > pp.log 2>&1 || true; summary pp.log                                      # supplies first: they get boxed in otherwise
[ -f pp.kicad_pcb ] || cp in.kicad_pcb pp.kicad_pcb
$R pp.kicad_pcb p0.kicad_pcb --nets '*LISA_*' $COMMON --layer-costs $COSTS --grid-step 0.05 > p0.log 2>&1 || true; summary p0.log
[ -f p0.kicad_pcb ] || { echo "the router wrote no board: see $W/p0.log"; exit 1; }
$R p0.kicad_pcb p1.kicad_pcb --nets '*' '!*LISA_*' "${EXCL[@]}" $COMMON --layer-costs $COSTS --grid-step 0.1 \
    --ordering ${ORDER:-inside_out} "${POWER[@]}" > p1.log 2>&1 || true; summary p1.log
[ -f p1.kicad_pcb ] || { echo "the router wrote no board: see $W/p1.log"; exit 1; }
if [ -z "${NO_REPAIR:-}" ]; then
echo "1b repair (fine grid, all layers)"
$R p1.kicad_pcb p1b.kicad_pcb --nets '*' "${EXCL[@]}" $COMMON --layer-costs $COSTS --grid-step 0.05 \
    "${POWER[@]}" > p1b.log 2>&1 || true; summary p1b.log
fi
[ -f p1b.kicad_pcb ] || cp p1.kicad_pcb p1b.kicad_pcb

mv p1b.kicad_pcb p2.kicad_pcb
echo "2/3 straighten"
$KPY "$TOOLS/straighten.py" p2.kicad_pcb p3.kicad_pcb 0.15 2>&1 | quiet
$KPY "$TOOLS/extend_into_pads.py" p3.kicad_pcb "$OUT" 2>&1 | quiet
echo "3/3 grade"
$KPY "$TOOLS/grade.py" "$OUT" --project "$HERE/$NAME.kicad_pro" 2>&1 | quiet
$KPY "$TOOLS/track_audit.py" "$OUT" "${PLANES[@]}" 2>&1 | quiet
$KPY "$TOOLS/straighten.py" --check "$OUT" 0.15 2>&1 | quiet
echo "wrote $OUT"
