#!/bin/sh
# gw_sh.sh — run Gowin's headless Tcl shell.
#
# gw_sh needs three workarounds on this machine; without them it fails in three
# different and unobvious ways:
#
#   1. LICENSE.  IDE/bin/gwlicense.ini shipped pointing at a network licence
#      server ("jinan3016:10559"), so every headless run died with
#      "License verification failed  Connection timeout" even though a valid
#      node-locked licence sits in ~/.gowinsemi/gowin.lic.  Point the ini at
#      the local file (a .bak of the original is kept alongside it).
#
#   2. FREETYPE.  The system libfontconfig resolves against Gowin's older
#      bundled freetype and dies with
#      "undefined symbol: FT_Done_MM_Var".  Preloading the system freetype
#      fixes it.
#
#   3. GLX.  gw_sh links Qt and initialises GLX even for a pure Tcl run.
#      QT_QPA_PLATFORM=offscreen is NOT enough — it still calls glXChooseFBConfig
#      and core-dumps with "Could not initialize GLX".  It needs a real X server,
#      so run it under xvfb.
#
# Usage:  sh scripts/gw_sh.sh <script.tcl>
#         LiteX calls `gw_sh` by name, so the LiteX builds (scripts/litex_build.sh,
#         scripts/build_persist.sh) put a shim named gw_sh on PATH that execs this.

IDE=${GOWIN_IDE:-$HOME/Downloads/IDE}
[ -x "$IDE/bin/gw_sh" ] || IDE=/opt/gowin/IDE

FT=$(ls /usr/lib/libfreetype.so.6 /usr/lib64/libfreetype.so.6 2>/dev/null | head -1)

exec env \
    LD_LIBRARY_PATH="$IDE/lib" \
    ${FT:+LD_PRELOAD="$FT"} \
    xvfb-run -a -s "-screen 0 1280x1024x24 +extension GLX" \
    "$IDE/bin/gw_sh" "$@"
