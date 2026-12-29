# Board layout targets of the main board (included by Makefile)
#
#   make place   — unrouted board build/placed.kicad_pcb from the netlist, placement.py, buses.py and fanout.py
#   make route   — route it (about 7 minutes) into build/krt_routed.kicad_pcb
#   make layout  — place + route + silkscreen -> main.kicad_pcb  (OVERWRITES it: not after hand edits). The router does not give
#                  the same board twice and may leave a net or two open; the main.kicad_pcb kept here is a complete run
#   make drc     — KiCad DRC with schematic parity + vias on pads, sharp corners, pad-edge track ends, staircases, 5 V stub lengths
#   make fab     — fab/: Gerbers and drill (zip), JLC BOM and CPL, hand-solder list
#   make cost    — fab, then live JLC stock and price

PCBTOOLS ?= $(abspath ../../../kicad-scripted-pcb/tools)
LAYERS   := F.Cu,In1.Cu,In2.Cu,In3.Cu,In4.Cu,B.Cu
Q        := 2>&1 | grep -v 'assert\|Debug' || true
export PCBTOOLS

.PHONY: place route silk layout drc fab cost

place: netlist
	python3 setup_rules.py
	python3 build_pcb.py $(BUILD)/placed.kicad_pcb $(Q)
	cp main.kicad_pro $(BUILD)/placed.kicad_pro

route:
	./krt_route.sh $(BUILD)/placed.kicad_pcb $(BUILD)/krt_routed.kicad_pcb

silk:
	cp main.kicad_pro $(BUILD)/krt_routed.kicad_pro      # without it the planes are filled at KiCad's default clearance
	cp main.kicad_pro $(BUILD)/refs.kicad_pro
	python3 $(PCBTOOLS)/silk_refs.py $(BUILD)/krt_routed.kicad_pcb $(BUILD)/refs.kicad_pcb labels.json $(Q)
	python3 silk.py $(BUILD)/refs.kicad_pcb main.kicad_pcb $(Q)

layout: place
	$(MAKE) route
	$(MAKE) silk
	$(MAKE) drc

drc: | $(BUILD)
	@python3 $(PCBTOOLS)/grade.py $(CURDIR)/main.kicad_pcb --parity --json $(BUILD)/drc.json $(Q)
	@$(KICAD_CLI) pcb drc --severity-all --format json -o $(BUILD)/drc_saved.json main.kicad_pcb >/dev/null
	@python3 -c "import json,sys; n=len(json.load(open('$(BUILD)/drc_saved.json'))['unconnected_items']); print('planes as saved: %d open connections' % n); sys.exit(n>0)"
	@python3 $(PCBTOOLS)/straighten.py --check main.kicad_pcb 0.15 2>/dev/null
	@python3 tools/check_lengths.py main.kicad_pcb 2>/dev/null

fab: drc | $(BUILD)
	@mkdir -p fab $(BUILD)/gerber
	$(KICAD_CLI) pcb export gerbers --check-zones --no-protel-ext -o $(BUILD)/gerber/ \
		--layers $(LAYERS),F.SilkS,B.SilkS,F.Mask,B.Mask,F.Paste,Edge.Cuts main.kicad_pcb >/dev/null
	$(KICAD_CLI) pcb export drill --format excellon --excellon-units mm --excellon-separate-th -o $(BUILD)/gerber/ main.kicad_pcb >/dev/null
	cd $(BUILD)/gerber && zip -q -FS ../../fab/main-gerbers.zip *
	$(KICAD_CLI) sch export bom --fields 'Reference,Value,Footprint,LCSC,MPN,Manufacturer,$${DNP},$${EXCLUDE_FROM_BOM}' \
		--labels 'Reference,Value,Footprint,LCSC,MPN,Manufacturer,DNP,ExcludeFromBOM' -o $(BUILD)/bom_raw.csv $(SCH) >/dev/null
	python3 $(PCBTOOLS)/jlc_export.py --pcb main.kicad_pcb --bom $(BUILD)/bom_raw.csv --out fab --name main --skip J1 $(Q)

cost: fab
	python3 $(PCBTOOLS)/jlc_check.py fab/main-bom-jlc.csv --boards 5
