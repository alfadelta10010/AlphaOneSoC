# Host settings for the fpga/arty build and board scripts (sourced by each of them, not run).
# Every value is taken from the environment when set; the defaults are neutral. A host keeps its own values in
# $ARTY_ENV (default ~/.config/alphaone-arty.env, sourced first if it exists; write it as : "${VAR:=value}" lines so that
# the environment still wins), e.g.
#   : "${ARTY_WORK:=/data/arty}"; : "${ARTY_SERIAL:=<FTDI serial>}"; : "${VIVADO_SETTINGS:=/opt/Xilinx/Vivado/settings64.sh}"
ARTY_ENV=${ARTY_ENV:-$HOME/.config/alphaone-arty.env}
[ -f "$ARTY_ENV" ] && . "$ARTY_ENV"
: "${ARTY_WORK:=$HOME/arty-work}"                # run dirs: bits/, board/, fw/, golden/, pin/, set2/, c1/, c2/, tft/, tree-<sha>/
: "${ARTY_LOCK:=$ARTY_WORK/locks/board.lock}"    # flock held for a whole board session (one session per board)
: "${ARTY_BOARD:=arty_a7_100t}"                 # openFPGALoader -b (arty_a7_35t for a 35T)
: "${ARTY_SERIAL:=}"                             # FTDI serial of the board; empty: the only Arty attached
: "${ARTY_TTY:=/dev/ttyUSB1}"                    # the SoC's UART (the Arty's second FTDI channel)
: "${ARTY_PY:=python3 -I}"                       # a Python with pyserial
: "${ARTY_OFL:=openFPGALoader}"
: "${ARTY_TOOLS:=$(cd "$(dirname "${BASH_SOURCE[0]}")/../tools" && pwd)}"   # flash.py, mbterm.py, bench.py
: "${ARTY_PIN:=$ARTY_WORK/pin}"                  # the pin tree (git archive $PIN src tb), checked by make manifest
: "${VIVADO_SETTINGS:=}"                         # settings64.sh to source before Vivado; empty: vivado is on PATH
: "${ARTY_SLOT:=}"                               # batch gate for heavy jobs (called as "$ARTY_SLOT [--big] cmd"); empty: run directly
export ARTY_WORK ARTY_LOCK ARTY_BOARD ARTY_SERIAL ARTY_TTY ARTY_PY ARTY_OFL ARTY_TOOLS ARTY_PIN VIVADO_SETTINGS ARTY_SLOT

ofl()        { $ARTY_OFL -b $ARTY_BOARD ${ARTY_SERIAL:+--ftdi-serial $ARTY_SERIAL} "$@"; }
board_lock() { mkdir -p "$(dirname "$ARTY_LOCK")"; exec 9>"$ARTY_LOCK"; flock 9; }
vivado_env() { if [ -n "$VIVADO_SETTINGS" ]; then . "$VIVADO_SETTINGS"; fi; }
slot()       { if [ -n "$ARTY_SLOT" ]; then "$ARTY_SLOT" "$@"; else "$@"; fi; }
slot_big()   { if [ -n "$ARTY_SLOT" ]; then "$ARTY_SLOT" --big "$@"; else "$@"; fi; }
