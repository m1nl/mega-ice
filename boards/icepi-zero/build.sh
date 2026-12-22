#!/usr/bin/env bash
exec "$(dirname "$(readlink -f "$0")")/../lattice/build.sh" icepi-zero "$@"
