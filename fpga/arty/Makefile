# Arty A7 build. Run on the sandbox (see README). BOARD 100t (default) | 35t; F_MHZ 52.63 (default) | 50 | 40 | 31.25 | 55.56 | 58.82 | 62.5.
# arty_io.xdc (JB pad bounds) is part of every build; IO_CONSTR=0 in the environment leaves it out (experiments only).
#   make manifest        pin src check, build/MANIFEST
#   make check-xdc      Pmod pin check against Digilent's physical headers
#   make bit             Vivado: build/arty.bit  (use ~/regr/slot.sh --big make bit)
#   make prog            volatile program with openFPGALoader
#   make clean           removes build/ only
BOARD  ?= 100t
F_MHZ  ?= 52.63
VIVADO ?= vivado
SERIAL ?=
FORCE_RDLATE ?= 0
FORCE_NOSTREAM ?= 0
IN_DELAY ?= 0
BENCH ?= 0
PINDIR ?=
PART_100t := xc7a100tcsg324-1
PART_35t  := xc7a35ticsg324-1L
PART      := $(PART_$(BOARD))
DIV_52.63 := 19.0
DIV_50    := 20.0
DIV_40    := 25.0
DIV_31.25 := 32.0
DIV_55.56 := 18.0
DIV_58.82 := 17.0
DIV_62.5  := 16.0
CLK_DIV   := $(DIV_$(F_MHZ))
OFL       ?= $(HOME)/tools/oss-cad-suite/bin/openFPGALoader
OFLBOARD  := arty_a7_$(BOARD)

all: bit
manifest:
	PINDIR=$(PINDIR) scripts/manifest.sh
check-xdc:
	python3 -I tools/check_xdc.py arty.xdc
bit: manifest check-xdc
	@test -n "$(PART)" -a -n "$(CLK_DIV)" || { echo "BOARD must be 100t|35t and F_MHZ 52.63|50|40|31.25|55.56|58.82|62.5"; exit 2; }
	$(VIVADO) -mode batch -nojournal -log build/vivado.log -source build.tcl -tclargs $(PART) $(CLK_DIV) $(if $(PINDIR),$(PINDIR),build/pin) $(FORCE_RDLATE) $(FORCE_NOSTREAM) $(IN_DELAY) $(BENCH)
	@grep -E "^arty: part|Peak|peak" build/vivado.log | tail -3
prog:
	$(OFL) -b $(OFLBOARD) $(if $(SERIAL),--ftdi-serial $(SERIAL)) build/arty.bit
clean:
	rm -rf build
.PHONY: all manifest check-xdc bit prog clean
