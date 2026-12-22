#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
target=$PWD
board=$1
export MD_TASK=$2
python3 prepare.py "$board"
cd "../../build/${board}${MD_SUFFIX:-}"
diamondc "$target/build.tcl" 2>&1 | tee build.log
