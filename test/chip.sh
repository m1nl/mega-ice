#!/usr/bin/env bash
set -euo pipefail
if [[ ${1:-} == rom ]]; then
    rom=$(realpath -e -- "${ROM:?Set ROM to a raw .md file}")
fi
cd "$(dirname "$0")/.."
suffix=-sim
if [[ ${1:-} == sweep ]]; then suffix=-dma; fi
extra=()
if [[ ${1:-} == rom ]]; then
    suffix=-rom
elif [[ ${1:-} == modes ]]; then
    suffix=-modes
    extra=(-DMD_CHECK_VRAM test/row_monitor.sv)
fi
d=build/chip$suffix
export CCACHE_DIR="$PWD/build/ccache"
md=Nuked-MD-FPGA
mkdir -p "$d/impl"
python3 tools/patch_fx68k.py
python3 tools/patch_t80.py
cp fx68k/microrom.mem rtl/nanorom.mem "$d/impl/"
ghdl synth --std=08 -fsynopsys --out=verilog T80/{T80_Pack,T80_ALU,T80_Reg,T80_MCode}.vhd \
    rtl/T80.vhd T80/T80pa.vhd -e T80pa >"$d/t80net.v"
verilator --binary --timing --no-assert-case -Wno-fatal -Wno-BLKANDNBLK -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-PINMISSING -Wno-TIMESCALEMOD \
    --Mdir "$d/sim" -j 6 --top-module chip_tb rtl/fx68k.sv "$d/t80net.v" "$md/md_board.v" fx68k/{fx68kAlu,uaddrPla}.sv \
    rtl/pad_io.sv "$md"/{ym7101,fc1004,ym6045,ym6046,tmss}.v \
    -DMD_BEHAVIORAL "$md"/ym3438*.v "$md"/{ym_lib.v,md_fm_delay.sv} rtl/{md_regfile,md_chip,vram,md_sdram}.sv "${extra[@]}" test/{sdram_model,chip_tb}.sv
cd "$d/impl"
if [[ ${1:-} == rom ]]; then
    ../sim/Vchip_tb "+ROM=$rom" "+cycles=${CYCLES:-300000000}" "+phase=${PHASE:-0}"
elif [[ ${1:-} == modes ]]; then
    ../sim/Vchip_tb +phase=2 +work
    ../sim/Vchip_tb +phase=2 +h40
elif [[ ${1:-} == sweep ]]; then
    for mode in h32 h40; do
        for offset in {0..7}; do
            ../sim/Vchip_tb "+$mode" "+phase=$offset"
            ../sim/Vchip_tb "+$mode" "+phase=$offset" +work
        done
    done
else
    ../sim/Vchip_tb
    # Word 39 of H40 cartridge DMA used to hit the early refresh.
    # Work RAM reads started too late even when no refresh was pending.
    ../sim/Vchip_tb +h40 +phase=2
    ../sim/Vchip_tb +h40 +phase=2 +work
    ../sim/Vchip_tb +phase=2 +reload
    ../sim/Vchip_tb +phase=2 +h40 +ssf2
    ../sim/Vchip_tb +phase=2 +sram
    ../sim/Vchip_tb +phase=2 +sram +no_sram
    ../sim/Vchip_tb +phase=2 +h40 +sram +large
    for pages in 1 2 4 8 16 32 64; do
        ../sim/Vchip_tb +h40 +phase=2 "+pages=$pages"
    done
fi
