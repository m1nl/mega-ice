#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
d=build/board-boot
export CCACHE_DIR="$PWD/build/ccache"
mkdir -p "$d/impl"
cp rtl/iosys/font.hex "$d/impl/"
python3 tools/logo_bin_to_hex.py boards/lattice/megaice.txt "$d/impl/megaice.hex"
verilator -f boards/lattice/defines.f --binary --timing \
    -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-PINMISSING -Wno-TIMESCALEMOD \
    --Mdir "$d/sim" -j 4 --top-module boot_tb test/{boot_tb,sdram_model}.sv rtl/{rst_sync,md_host,md_sdram}.sv \
    rtl/iosys/*.v serv/rtl/serv_*.v serv/servile/{servile,servile_arbiter,servile_mux}.v
cd "$d/impl"
../sim/Vboot_tb
