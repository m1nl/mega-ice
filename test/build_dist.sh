#!/usr/bin/env bash
# Run both project generators and the release wrapper without FPGA tools.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cp -R build.sh boards "$work/"
cd "$work"
ln -s "$root"/{tools,rtl,fx68k,T80,Nuked-MD-FPGA,serv,usb_hid_host} .
mkdir bin
export PATH="$work/bin:$PATH" MD_SUFFIX=-test
cat >bin/diamondc <<'EOF'
#!/usr/bin/env bash
set -eu
[[ $MD_TASK == bit && -f $1 && -f md.ldf ]]
if [[ ${PWD##*/} == icepi-xl-test ]]; then
    case ${XL_MODE:-} in
        fail) exit 1 ;;
        stale) exit 0 ;;
    esac
fi
echo "${PWD##*/}" >impl/md_impl.bit
EOF
printf '#!/bin/sh\nexit 1\n' >bin/openFPGALoader
chmod +x bin/*

unset YM_DAC AUDIO_FILTER AUDIO_RESAMPLER
./build.sh --version test
python3 "$root/test/boards.py"
for board in icepi-zero icepi-xl; do
    [[ $(<"dist/megaice-$board-test.bit") == "$board-test" ]]
done

YM_DAC=3438 AUDIO_FILTER=1 AUDIO_RESAMPLER=1 ./build.sh --version linear
python3 "$root/test/boards.py" MD_YM3438
AUDIO_FILTER=0 ./build.sh --version unfiltered
python3 "$root/test/boards.py" MD_NO_AUDIO_FILTER
AUDIO_RESAMPLER=0 ./build.sh --version direct
python3 "$root/test/boards.py" MD_NO_AUDIO_RESAMPLER
YM_DAC=3438 AUDIO_FILTER=0 AUDIO_RESAMPLER=0 ./build.sh --version original
python3 "$root/test/boards.py" MD_YM3438 MD_NO_AUDIO_FILTER MD_NO_AUDIO_RESAMPLER
if AUDIO_RESAMPLER=invalid ./build.sh --version invalid >build.log 2>&1; then exit 1; fi
grep -q 'AUDIO_RESAMPLER must be 0 or 1' build.log
if AUDIO_FILTER=invalid ./build.sh --version invalid >build.log 2>&1; then exit 1; fi
grep -q 'AUDIO_FILTER must be 0 or 1' build.log
if YM_DAC=invalid ./build.sh --version invalid >build.log 2>&1; then exit 1; fi
grep -q 'YM_DAC must be 2612 or 3438' build.log

for mode in fail stale; do
    if XL_MODE=$mode ./build.sh --version=bad >build.log 2>&1; then exit 1; fi
    grep -q 'Building icepi-xl' build.log
    [[ -z $(find dist -name '*-bad.bit' -o -name '.build.*') ]]
done
grep -q 'did not export a new bitstream' build.log

XL_MODE=fail ./build.sh --copy-only --version=release/1
for board in icepi-zero icepi-xl; do
    cmp "dist/megaice-$board-test.bit" "dist/megaice-$board-release%2F1.bit"
done
truncate -s 0 build/icepi-xl-test/impl/md_impl.bit
if ./build.sh --copy-only --version=empty >build.log 2>&1; then exit 1; fi
grep -q 'Missing or empty' build.log
echo "IcePi distribution build passed"
