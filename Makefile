SHELL := /bin/bash
BOARD ?= icepi-zero
LATTICE := boards/lattice
PROJECT := build/$(BOARD)$(MD_SUFFIX)
# Use the known xPack installation if present, or a compiler on PATH.
XPACK := toolchain/xpack-riscv-none-elf-gcc-15.2.0-1/bin/riscv-none-elf
LOCAL_GCC := $(firstword $(wildcard $(XPACK)-gcc firmware/$(XPACK)-gcc))
RISCV ?= $(if $(LOCAL_GCC),$(abspath $(LOCAL_GCC:-gcc=)),riscv-none-elf)
export RISCV
.DEFAULT_GOAL := help
.PHONY: help prepare route check-fx68k check-t80 check-nanorom check-boards
help:
	@echo "make firmware | prepare | map | route | bit | report | timing | test | dma | vram-ebr | vram-modes"
	@echo "Select BOARD=icepi-zero (25F, default) or BOARD=icepi-xl (45F)."
	@echo "Select YM_DAC=2612 (default) or YM_DAC=3438."
	@echo "Select AUDIO_FILTER=1 (default) or AUDIO_FILTER=0 to bypass the DC blocker and low-pass filter."
	@echo "Select AUDIO_RESAMPLER=1 (default) or AUDIO_RESAMPLER=0 to bypass the HDMI resampler."
	@echo "Build both bitstreams with make icepi-zero icepi-xl"

.PHONY: test boot stream report timing memory vram vram-ebr vram-modes fm chip dma rom-dma video firmware loader regfile pads map bit

test: check-boards check-nanorom stream reboot pads memory vram regfile loader fm chip video audio

.PHONY: audio
audio:
	@mkdir -p build
	CCACHE_DIR="$(CURDIR)/build/ccache" verilator --binary --timing -Wno-WIDTHEXPAND \
	    --Mdir build/audio-sim -j 4 --top-module audio_filter_tb test/audio_filter_tb.sv rtl/md_audio.sv
	build/audio-sim/Vaudio_filter_tb
	@set -e; for dac in '' -DMD_YM3438; do \
	    for filter in '' -DMD_NO_AUDIO_FILTER; do \
	        for resampler in '' -DMD_NO_AUDIO_RESAMPLER; do \
	            iverilog -g2012 -i $$dac $$filter $$resampler -s audio_tb -o build/audio_tb \
	                rtl/{top,md_chip,md_audio,md_video}.sv \
	                Nuked-MD-FPGA/{md_board,fc1004,ym3438,ym7101,ym_lib}.v test/audio_tb.sv; \
	            vvp build/audio_tb; \
	        done; \
	    done; \
	done

check-boards: check-fx68k check-t80
	bash test/build_dist.sh

.PHONY: reboot
reboot:
	@mkdir -p build
	iverilog -g2012 -i -s reboot_tb -o build/reboot_tb rtl/top.sv rtl/iosys/{iosys_serv,spiflash}.v test/reboot_tb.sv
	vvp build/reboot_tb

pads:
	@mkdir -p build
	iverilog -g2012 -i -s pads_tb -o build/pads_tb rtl/{top,md_chip,pad_io}.sv \
	    usb_hid_host/rtl/{hid,usb_hid_host}.sv test/pads_tb.sv
	vvp build/pads_tb

regfile:
	@mkdir -p build
	iverilog -g2012 -s regfile_tb -o build/regfile_tb rtl/md_regfile.sv test/regfile_tb.sv
	vvp build/regfile_tb

memory:
	@mkdir -p build
	iverilog -g2012 -s $@_tb -o build/$@_tb rtl/{rst_sync,md_host,md_sdram}.sv test/{sdram_model,memory_tb}.sv
	vvp build/$@_tb

ECP5_LIB ?= $(HOME)/lscc/diamond/3.14/cae_library/simulation/verilog/ecp5u
vram: VRAM_MODELS = -DMD_BEHAVIORAL
vram-ebr: VRAM_MODELS = "$(ECP5_LIB)"/{GSR,PUR,DP16KD,PDPW16KD}.v
vram vram-ebr:
	@mkdir -p build
	iverilog -g2012 -s vram_tb -o build/$@_tb $(VRAM_MODELS) rtl/vram.sv test/vram_tb.sv
	vvp build/$@_tb

vram-modes:
	bash test/chip.sh modes

chip fm video:
	bash test/$@.sh

dma:
	bash test/chip.sh sweep

rom-dma:
	bash test/chip.sh rom

check-fx68k:
	python3 tools/patch_fx68k.py --check

check-t80:
	python3 tools/patch_t80.py --check

check-nanorom: check-fx68k
	@mkdir -p build
	sed -n '/^module microToNanoAddr(/,/^endmodule/p' fx68k/fx68k.sv | \
	    sed 's/^module microToNanoAddr(/module originalMicroToNanoAddr(/' > build/nanorom_decoders.sv
	sed -n '/^module microToNanoAddr(/,/^endmodule/p' rtl/fx68k.sv >> build/nanorom_decoders.sv
	iverilog -g2012 -s nanorom_tb -o build/nanorom_tb test/nanorom_tb.sv build/nanorom_decoders.sv
	vvp build/nanorom_tb

firmware:
	@mkdir -p build/firmware
	$(MAKE) -C build/firmware -f ../../firmware/Makefile firmware.bin

boot: firmware
	bash test/boot.sh

stream: boot
	$(MAKE) -C build/firmware -f ../../test/stream.mk stream.bin
	cd build/board-boot/impl && ../sim/Vboot_tb +stream

report:
	python3 $(LATTICE)/report.py "$(PROJECT)"

DIAMOND_BIN ?= $(HOME)/lscc/diamond/3.14/bin/lin64
timing:
	@cd "$(PROJECT)/impl" && \
	test md_impl.ncd -nt md_impl_map.ncd && grep -q 'PAR_SUMMARY::Number of unrouted conns = 0' md_impl.par || \
	{ echo "No completed route for this map"; exit 1; }
	@cd "$(PROJECT)/impl" && \
	if ! command -v trce >/dev/null; then bindir="$(DIAMOND_BIN)"; source "$$bindir/diamond_env" || exit 1; fi; \
	trce -e 32000 -fullname -sethld -clockdomain -sp 6 -sphld m -o paths.twr md_impl.ncd md_impl.prf > paths.log 2>&1 || \
	{ tail -15 paths.log; exit 1; }
	python3 $(LATTICE)/timing.py "$(PROJECT)/impl/paths.twr"

loader:
	@mkdir -p build
	sed -n '/^int loadmd(int rom) {/,/^}/p' firmware/firmware.c > build/loadmd.inc
	$(CC) -std=c11 -O2 -Wall -Wextra -Werror -I. -Ibuild test/loader.c -o build/loader
	build/loader

prepare:
	python3 $(LATTICE)/prepare.py "$(BOARD)"

map route:
	$(LATTICE)/diamond.sh "$(BOARD)" $@

bit:
	$(LATTICE)/build.sh "$(BOARD)" --no-load

.PHONY: icepi-zero icepi-xl
icepi-zero icepi-xl:
	$(MAKE) BOARD=$@ bit
