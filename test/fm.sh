#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
d=build/test-fm
mkdir -p "$d"
simulate() {
    local variant=$1
    shift
    iverilog -g2012 -s fm_tb -o "$d/$variant" "$@" Nuked-MD-FPGA/{ym3438*.v,ym_lib.v,md_fm_delay.sv} test/fm_tb.sv
    vvp "$d/$variant" > "$d/$variant.txt"
}
simulate orig -DMD_FM_REFERENCE &
pid=$!
simulate ring
wait "$pid"
cmp "$d/orig.txt" "$d/ring.txt"
# Unknowns in the original DAC pipeline must clear during power-up reset.
awk 'NR <= 125000 { if (NR > 3001 && /[xXzZ]/) exit 1; seen[$0]=1 }
     END { if (NR < 125000 || length(seen) < 2) exit 1 }' "$d/orig.txt"
echo "FM traces match"
