#!/usr/bin/env bash
# Route the main board with KiCadRoutingTools (https://github.com/drandyhaas/KiCadRoutingTools, MIT).
#
#   ./krt_route.sh [in.kicad_pcb [out.kicad_pcb]]     (default build/placed.kicad_pcb -> build/krt_routed.kicad_pcb)
#
# Never writes over its input. This is the recipe to copy for a new board: change the block
# marked BOARD below (plane nets, supply nets and widths, rules) and leave the order alone.
#
#   0  short ones  supplies in a fixed order, then SHORT: LISA_* (5 V stubs) and one reference resistor: on an empty board.
#                More nets in this list cost others their way: with the clocks and audio inputs in it four nets failed
#   1  signals   every other net except the plane nets, --ordering ${ORDER:-inside_out}
#   1b repair    nets not yet routed: finer grid, every layer at equal cost
#   (no plane step: build_pcb.py has already joined every GND and +3V3 pad to its plane, see power_vias.py)
#   2  straighten  the router's own pull_straight.py, then tools/straighten.py for the few runs it leaves. route.py leaves the
#                staircases round fine-pitch parts on purpose, in case a later pin needs the room: without this step they stay.
#                Then tools/miter_corners.py (90 degree corners), tools/extend_into_pads.py (tracks that stop at a pad's edge run on to its centre),
#                tools/drop_dangling.py (escape vias that turned out not to be needed)
#   3  grade     tools/grade.py: KiCad DRC with the project rules + vias on pads / sharp corners
#
# Needs KiCadRoutingTools of 2026-12-28 (0.25.3) or later: older ones leave staircases beside fine-pitch parts.
#
# On every router call: --escalation off (without it the router uses tracks and vias smaller
# than the fab allows, and does not say so) and --same-net-pad-clearance 0.15 (this is what keeps vias off pads).
#
# The router does not give the same board twice: one run may connect everything and the next leave a net or two open. Keep the
# build/krt/p2.kicad_pcb of a complete run; FROM=that.kicad_pcb ./krt_route.sh repeats only the steps after routing.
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
LAYERS=${LAYERS:-"F.Cu In2.Cu B.Cu"}
COSTS=${COSTS:-"1.0 1.0 1.0"}                      # In1 and In4 are GND, In3 the supplies: nothing is routed there
PLANES=(GND +3V3 +5V VCC_CORE)                        # plane nets: never routed here
POWER=(--power-nets +5V_LISA +5V_AUX +1V0 VCC_CORE VCCPLL +1V8 '*SW_3V3' '*SW_1V0' '*AVDD' '*DVDD' '*PVDD' '*3V3_ADV' --power-nets-widths 0.4 0.4 0.4 0.4 0.3 0.4 0.4 0.4 0.3 0.3 0.3 0.3)     # supply nets that are routed as tracks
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
for s in in pp p0 p1 p1b p2 p2s p2d p3 p4 p5; do pro $s; done      # the router reads the rules beside each board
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
SHORT=${SHORT:-*LISA_* *EXTR}; set -f; NOT_SHORT=(); for n in $SHORT; do NOT_SHORT+=("!$n"); done; EXCL=(); for n in "${PLANES[@]}"; do EXCL+=("!$n"); done
summary() { grep -E "Single-ended|Multi-point:" "$1" | tail -2 | sed 's/^ */    /' || true; }

if [ -n "${FROM:-}" ]; then cp "$(cd "$HERE" && realpath "$FROM")" p2.kicad_pcb; else       # FROM=board: only tidy and grade that one
echo "1/3 signals"
# 5 V stubs (Lisa pin to buffer input) and the 2 mm hops to the resistors first: the stubs must stay under 15 mm (tools/check_lengths.py)
# supplies before those: they get boxed in otherwise. The order matters (found by trial): any other one tried left 1 to 3 pads open
i=0; cp in.kicad_pcb s0.kicad_pcb; pro s0
for nets in "*DVDD" "*PVDD *AVDD" "VCCPLL" "VCCPLL +1V0 +1V8 *AVDD *DVDD *PVDD *3V3_ADV *SW_*"; do
    j=$((i+1)); pro s$j
    $R s$i.kicad_pcb s$j.kicad_pcb --nets $nets $COMMON --layer-costs $COSTS --grid-step 0.05 "${POWER[@]}" > s$j.log 2>&1 || true
    [ -f s$j.kicad_pcb ] || cp s$i.kicad_pcb s$j.kicad_pcb
    i=$j
done
summary s$i.log; mv s$i.kicad_pcb pp.kicad_pcb
[ -f pp.kicad_pcb ] || cp in.kicad_pcb pp.kicad_pcb
$R pp.kicad_pcb p0.kicad_pcb --nets $SHORT $COMMON --layer-costs $COSTS --grid-step 0.05 > p0.log 2>&1 || true; summary p0.log
[ -f p0.kicad_pcb ] || { echo "the router wrote no board: see $W/p0.log"; exit 1; }
$R p0.kicad_pcb p1.kicad_pcb --nets '*' "${NOT_SHORT[@]}" "${EXCL[@]}" $COMMON --layer-costs $COSTS --grid-step 0.1 \
    --ordering ${ORDER:-inside_out} "${POWER[@]}" > p1.log 2>&1 || true; summary p1.log
[ -f p1.kicad_pcb ] || { echo "the router wrote no board: see $W/p1.log"; exit 1; }
if [ -z "${NO_REPAIR:-}" ]; then
echo "1b repair (fine grid, all layers)"
$R p1.kicad_pcb p1b.kicad_pcb --nets '*' "${EXCL[@]}" $COMMON --layer-costs $COSTS --grid-step 0.05 \
    "${POWER[@]}" > p1b.log 2>&1 || true; summary p1b.log
fi
[ -f p1b.kicad_pcb ] || cp p1.kicad_pcb p1b.kicad_pcb

mv p1b.kicad_pcb p2.kicad_pcb
fi
echo "2/3 straighten"
nice -n 19 $PY $KRT/py_router/pull_straight.py p2.kicad_pcb p2s.kicad_pcb --given in.kicad_pcb --clearance 0.15 > p2s.log 2>&1 || true
grep "Pulled straight" p2s.log | sed 's/^ */    /' || true
[ -f p2s.kicad_pcb ] || { echo "pull_straight.py wrote no board: see $W/p2s.log"; exit 1; }
$KPY "$TOOLS/drop_dangling.py" p2s.kicad_pcb p2d.kicad_pcb '*' 2>&1 | quiet
[ -f p2d.kicad_pcb ] || { echo "drop_dangling.py refused its own result"; exit 1; }
$KPY "$TOOLS/straighten.py" p2d.kicad_pcb p3.kicad_pcb 0.15 2>&1 | quiet
$KPY "$TOOLS/miter_corners.py" p3.kicad_pcb p4.kicad_pcb 2>&1 | quiet
$KPY "$TOOLS/extend_into_pads.py" p4.kicad_pcb p5.kicad_pcb 2>&1 | quiet
$KPY "$TOOLS/straighten.py" p5.kicad_pcb "$OUT" 0.15 2>&1 | quiet        # the last two can leave a step behind
echo "3/3 grade"
$KPY "$TOOLS/grade.py" "$OUT" --project "$HERE/$NAME.kicad_pro" 2>&1 | quiet
$KPY "$TOOLS/track_audit.py" "$OUT" "${PLANES[@]}" 2>&1 | quiet
$KPY "$TOOLS/straighten.py" --check "$OUT" 0.15 2>&1 | quiet
echo "wrote $OUT"
