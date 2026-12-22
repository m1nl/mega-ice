#!/usr/bin/env bash
# Build MegaIce and load the IcePi FPGA without writing SPI flash.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

if (( $# < 1 || $# > 2 )) || [[ $# == 2 && $2 != --no-load ]]; then
    echo "Usage: $0 BOARD [--no-load]" >&2
    exit 2
fi

board=$1
project="../../build/${board}${MD_SUFFIX:-}"
bit="$project/impl/md_impl.bit"
colors=./diamondc.grc

if [[ -t 1 && -r $colors ]] && command -v grc >/dev/null; then
    grc --config="$colors" ./diamond.sh "$board" bit
else
    ./diamond.sh "$board" bit
fi

# prepare.py rewrites md.sdc before every build. Diamond may leave an old .bit.
if [[ ! -s $bit || ! -f $project/md.sdc || ! $bit -nt $project/md.sdc ]]; then
    echo "Diamond did not export a new bitstream. See $project/build.log" >&2
    exit 1
fi
echo "Bitstream: $PWD/$bit"
if (( $# == 1 )); then
    # Both densities use the same FTDI interface.
    exec openFPGALoader -b icepi-zero "$bit"
fi
