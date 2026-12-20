#!/usr/bin/env bash
# Build MegaIce and load the IcePi Zero FPGA without writing SPI flash.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

if (( $# > 1 )) || [[ $# == 1 && $1 != --no-load ]]; then
    echo "Usage: $0 [--no-load]" >&2
    exit 2
fi

board="../../build/icepi-zero${MD_SUFFIX:-}"
bit="$board/impl/md_impl.bit"
colors=./diamondc.grc

if [[ -t 1 && -r $colors ]] && command -v grc >/dev/null; then
    grc --config="$colors" ./diamond.sh bit
else
    ./diamond.sh bit
fi

# prepare.py rewrites md.sdc before every build. Diamond may leave an old .bit.
if [[ ! -s $bit || ! -f $board/md.sdc || ! $bit -nt $board/md.sdc ]]; then
    echo "Diamond did not export a new bitstream. See $board/build.log" >&2
    exit 1
fi
echo "Bitstream: $PWD/$bit"
if (( $# == 0 )); then
    exec openFPGALoader -b icepi-zero "$bit"
fi
