#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

usage() {
    echo "Usage: ./build.sh [--version NAME | --version=NAME] [--copy-only]"
    echo "Build both IcePi bitstreams into dist/ without programming hardware."
    echo "--version sets the filename label (default: git describe --tags --always --dirty)."
    echo "--copy-only labels existing bitstreams without rebuilding or checking their versions."
}

copy_only=false
unset version
while (( $# )); do
    case $1 in
        --version|--version=*)
            if [[ -v version ]]; then
                echo "Specify --version only once." >&2
                exit 2
            fi
            if [[ $1 == --version ]]; then
                if (( $# < 2 )) || [[ $2 == --* ]]; then
                    usage >&2
                    exit 2
                fi
                shift
                version=$1
            else
                version=${1#--version=}
            fi
            ;;
        --copy-only) copy_only=true ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
    shift
done

if [[ ! -v version ]]; then
    version=$(git describe --tags --always --dirty)
fi
if [[ ! $version =~ ^[A-Za-z0-9._+/-]+$ ]]; then
    echo "Invalid version name: $version" >&2
    exit 2
fi
file_version=${version//\//%2F}

if ! "$copy_only" && ! command -v diamondc >/dev/null; then
    echo "Missing build tool on PATH: diamondc" >&2
    exit 1
fi

# Publish only after both boards have produced a usable bitstream.
mkdir -p dist
stage=$(mktemp -d dist/.build.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT

for board in icepi-zero icepi-xl; do
    bit="build/${board}${MD_SUFFIX:-}/impl/md_impl.bit"
    if ! "$copy_only"; then
        echo "Building $board ($version)"
        "boards/$board/build.sh" --no-load
    fi
    if [[ ! -f $bit || ! -s $bit ]]; then
        echo "Missing or empty build output: $bit" >&2
        exit 1
    fi
    cp -- "$bit" "$stage/megaice-$board-$file_version.bit"
done

mv -v -- "$stage"/*.bit dist/
