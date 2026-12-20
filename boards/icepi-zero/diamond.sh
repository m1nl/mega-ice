#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
target=$PWD
export MD_TASK=${1:-bit}
python3 prepare.py
cd "../../build/icepi-zero${MD_SUFFIX:-}"
diamondc "$target/build.tcl" 2>&1 | tee build.log
