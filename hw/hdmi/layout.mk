# Board layout targets of the HDMI board (included by Makefile)
#
#   make place   — unrouted board build/placed.kicad_pcb from the netlist, placement.py and pairs.py
#   make route   — route it (under a minute) into build/krt_routed.kicad_pcb
#   make layout  — place + route + silkscreen -> hdmi.kicad_pcb  (OVERWRITES it: not after hand edits)
#   make drc     — KiCad DRC with schematic parity + vias on pads, sharp corners, pad-edge track ends, staircases
#   make fab     — fab/: Gerbers and drill (zip), JLC BOM and CPL, hand-solder list
#   make cost    — fab, then live JLC stock and price

PCBTOOLS ?= $(abspath ../../../kicad-scripted-pcb/tools)
LAYERS   := F.Cu,In1.Cu,In2.Cu,B.Cu
Q        := 2>&1 | grep -v 'assert\|Debug' || true
export PCBTOOLS

.PHONY: place route silk layout drc fab cost

place: netlist
	python3 setup_rules.py
	python3 build_pcb.py $(BUILD)/placed.kicad_pcb $(Q)
	cp hdmi.kicad_pro $(BUILD)/placed.kicad_pro

route:
	./krt_route.sh $(BUILD)/placed.kicad_pcb $(BUILD)/krt_routed.kicad_pcb

silk:
	cp hdmi.kicad_pro $(BUILD)/krt_routed.kicad_pro      # without it the planes are filled at KiCad's default clearance
	cp hdmi.kicad_pro $(BUILD)/refs.kicad_pro
	python3 $(PCBTOOLS)/silk_refs.py $(BUILD)/krt_routed.kicad_pcb $(BUILD)/refs.kicad_pcb labels.json $(Q)
	python3 silk.py $(BUILD)/refs.kicad_pcb hdmi.kicad_pcb $(Q)

layout: place
	$(MAKE) route
	$(MAKE) silk
	$(MAKE) drc

drc: | $(BUILD)
	@python3 $(PCBTOOLS)/grade.py $(CURDIR)/hdmi.kicad_pcb --parity --json $(BUILD)/drc.json $(Q)
	@$(KICAD_CLI) pcb drc --severity-all --format json -o $(BUILD)/drc_saved.json hdmi.kicad_pcb >/dev/null
	@python3 -c "import json,sys; n=len(json.load(open('$(BUILD)/drc_saved.json'))['unconnected_items']); print('planes as saved: %d open connections' % n); sys.exit(n>0)"
	@python3 $(PCBTOOLS)/straighten.py --check hdmi.kicad_pcb 0.15 2>/dev/null

fab: drc | $(BUILD)
	@mkdir -p fab $(BUILD)/gerber
	$(KICAD_CLI) pcb export gerbers --check-zones --no-protel-ext -o $(BUILD)/gerber/ \
		--layers $(LAYERS),F.SilkS,B.SilkS,F.Mask,B.Mask,F.Paste,Edge.Cuts hdmi.kicad_pcb >/dev/null
	$(KICAD_CLI) pcb export drill --format excellon --excellon-units mm --excellon-separate-th -o $(BUILD)/gerber/ hdmi.kicad_pcb >/dev/null
	cd $(BUILD)/gerber && zip -q -FS ../../fab/hdmi-gerbers.zip *
	$(KICAD_CLI) sch export bom --fields 'Reference,Value,Footprint,LCSC,MPN,Manufacturer,$${DNP},$${EXCLUDE_FROM_BOM}' \
		--labels 'Reference,Value,Footprint,LCSC,MPN,Manufacturer,DNP,ExcludeFromBOM' -o $(BUILD)/bom_raw.csv $(SCH) >/dev/null
	python3 $(PCBTOOLS)/jlc_export.py --pcb hdmi.kicad_pcb --bom $(BUILD)/bom_raw.csv --out fab --name hdmi --with-tht $(Q)

cost: fab
	python3 $(PCBTOOLS)/jlc_check.py fab/hdmi-bom-jlc.csv --boards 5
