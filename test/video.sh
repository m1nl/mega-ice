#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
d=build/board-sim
export CCACHE_DIR="$PWD/build/ccache"
mkdir -p "$d"
# Verilator skips the serializer. Check both pipeline depths up to the DDR inputs.
check_serializer() {
    iverilog -g2012 "$@" -i -s serializer_tb -o "$d/serializer_tb" \
        test/serializer_tb.sv rtl/hdmi/serializer.sv
    vvp "$d/serializer_tb"
}
check_serializer -f boards/lattice/defines.f
check_serializer -DLATTICE -Pserializer_tb.EXTRA_STAGE=0
# Verilator 5.052 cannot fold the real casts in these two localparams.
# For 75.164835 MHz and 48 kHz audio, N=6144, CTS=75165, width=17.
sed -e 's/CYCLE_TIME_STAMP_COUNTER_IDEAL = .*/CYCLE_TIME_STAMP_COUNTER_IDEAL = 75165;/' \
    -e 's/CYCLE_TIME_STAMP_COUNTER_WIDTH = .*/CYCLE_TIME_STAMP_COUNTER_WIDTH = 17;/' \
    rtl/hdmi/audio_clock_regeneration_packet.sv > "$d/audio_clock.sv"
for top in hdmi_reload_tb video_tb; do
    verilator -f boards/lattice/defines.f --binary --timing \
        -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-PINMISSING -Wno-TIMESCALEMOD \
        --Mdir "$d/sim" -j 4 --top-module "$top" "test/$top.sv" rtl/md_audio.sv rtl/md_video.sv \
        "$d/audio_clock.sv" rtl/hdmi/{hdmi,packet_assembler,packet_picker,serializer}.sv \
        rtl/hdmi/{audio_info*,audio_sample*,auxiliary*,source*,tmds*}.sv
    "$d/sim/V$top"
done
