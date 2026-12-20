"""Rank failing paths from a Diamond TRACE setup/hold report by endpoint pair."""

import argparse
from collections import Counter, defaultdict
from pathlib import Path
import re


def endpoint(line):
    # Preserve hierarchy and ASIC names, folding vector bits and replicas.
    name = line.split("  (")[0].split()[-1].removeprefix("chip/board/")
    return re.sub(r"(?:\[\d+\]|_fast\d*|_\d+_rep\d+|_rep\d+)+$", "", name)


def summarize(path, top):
    pairs = defaultdict(Counter)
    worst = defaultdict(dict)
    summary = None
    check, group = "setup", "other"
    miss = None
    io_limits = 0
    with path.open(errors="replace") as report:
        for line in report:
            if line.startswith("Lattice TRACE Report - Hold"):
                check = "hold"
            if line.startswith("Preference: "):
                group = line.split()[1]
                if group == "FREQUENCY":
                    group = line.split('"')[1]
            if line.startswith("Timing errors:"):
                match = re.search(r"(\d+) \(setup\), (\d+) \(hold\)", line)
                if match:
                    summary = tuple(map(int, match.groups()))
            if line.startswith("Error:"):
                match = re.search(r"by ([\d.]+)ns", line)
                miss = float(match[1]) if match else None
                src = "(device limit)"
                limit = False
            if miss is None:
                continue
            if "internal maximum frequency" in line and "250.000 MHz" in line:
                limit = True
            if line.startswith("   Source:"):
                src = endpoint(line)
            if line.startswith("   Destination:"):
                dst = endpoint(line)
                if limit and group == "hclk5" and dst.startswith("tmds_"):
                    io_limits += 1
                else:
                    bucket = (check, group)
                    pair = (src, dst)
                    pairs[bucket][pair] += 1
                    worst[bucket][pair] = max(miss, worst[bucket].get(pair, 0))
                miss = None

    if summary is None:
        raise SystemExit("Incomplete TRACE report or missing -sethld")
    print(f"TRACE reports {summary[0]} setup and {summary[1]} hold errors")
    print("Counts cover listed paths only. TRACE caps each timing preference.")
    print(f"Separate 250 MHz HDMI I/O limit entries  {io_limits}")
    for bucket, counts in pairs.items():
        print(f"\n{bucket[0]}  {bucket[1]}  ({sum(counts.values())} paths)")
        print(" Slack (ns)   Count   Source -> destination")
        for pair in sorted(counts, key=worst[bucket].get, reverse=True)[:top]:
            print(
                f"{-worst[bucket][pair]:11.3f} {counts[pair]:7d}   {pair[0]} -> {pair[1]}"
            )
    return int(any(summary))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", type=Path)
    parser.add_argument("--top", type=int, default=8, help="pairs per group")
    args = parser.parse_args()
    raise SystemExit(summarize(args.report, args.top))
