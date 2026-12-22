"""Summarize Diamond results and check that RF timing exceptions reached MAP."""

import argparse
from pathlib import Path
import re

parser = argparse.ArgumentParser()
parser.add_argument(
    "project", nargs="?", type=Path, default=Path(__file__).resolve().parents[2] / "build/icepi-zero"
)
args = parser.parse_args()
impl = args.project / "impl"


def report(ext):
    path = impl / ("md_impl." + ext)
    return path.read_text(errors="replace") if path.is_file() else ""


mrp = report("mrp")
if not mrp or "Number of SLICEs:" not in mrp:
    parser.error(f"No completed map report under {impl}")
for line in mrp.splitlines():
    if re.match(r" +Number of (registers|SLICEs|LUT4s|block RAMs|PLLs):", line):
        print(line.strip())
pads = re.findall(r"^\| IO_sdram_dq\[\d+\].*?\| (OUT(?:/TRI)?) +\|", mrp, re.M)
if pads:
    print(
        f"SDRAM data and tri-state registers packed in {pads.count('OUT/TRI')}/{len(pads)} pads"
    )
lpf = (args.project / "md.lpf").read_text()
prf = report("prf")
# The early Synplify RTL checker runs before RAM inference. Check the
# mapped primitives and the translated preferences instead.
asic = r'MULTICYCLE FROM ASIC "([^"]+)" PIN "\*" TO CELL "([^"]+)"'
requested = set(re.findall(asic, lpf))
if requested:
    blocks = set(re.findall(r"Instance Name: (\S+)\s+Type: DP16KD", mrp))
    names = {name for name, _ in requested}
    missing = requested - set(re.findall(asic, prf))
    if len(names) != 3 or len(requested) != 6 or names - blocks or missing:
        raise SystemExit(
            f"Check register file. Missing EBRs {names-blocks}, missing paths {missing}"
        )
    print(
        f"Register file uses {len(names)} DP16KDs with {len(requested)} mapped multicycle preferences"
    )
mapped_at = (impl / "md_impl_map.ncd").stat().st_mtime
# During a project run Diamond logs to a seed-specific file first.
# Never report a previous run's route against a new map.
# The driver also writes md_impl.dir/md_impl.par after copying the winning
# seed. That file only lists seeds and has no PAR_SUMMARY records.
logs = [impl / "md_impl.par", *(impl / "md_impl.dir").glob("[0-9]*.par")]
logs = [f for f in logs if f.is_file() and f.stat().st_mtime >= mapped_at]
if not logs:
    print("No PAR report for this map yet")
    raise SystemExit(0)
active = max(logs, key=lambda p: p.stat().st_mtime)
print(f"Reading {active}")
par = active.read_text(errors="replace")
connections = re.search(r"Number of Connections: (\d+)", par)
if connections:
    print(f"Connections to route  {connections[1]}")
route = re.findall(r"PAR_SUMMARY::Number of unrouted conns = (\d+)", par)
if "PAR_SUMMARY::Run status = Failed" in par:
    raise SystemExit("PAR failed. Check the report for routing and preference errors.")
if not route:
    # PAR writes buffered blocks. Drop the incomplete line at the end.
    par = par.rpartition("\n")[0]
    stages = re.findall(
        r"^(?:Start(?:ing)? (?:NBR|Placer|router)|End NBR|Finished Placer|Completed router|Level \d+, iteration|\d+\([\d.]+%\) conflicts?|Estimated worst slack|\d+ successful).*",
        par,
        re.MULTILINE,
    )
    print("PAR has not reported completion")
    print("\n".join(stages[-3:]))
    raise SystemExit(0)
if int(route[-1]) != 0:
    raise SystemExit(f"Route failed with {route[-1]} unrouted connections")
print("Routing complete")
trace = report("twr")
if not trace or (impl / "md_impl.twr").stat().st_mtime < mapped_at:
    raise SystemExit("Waiting for TRACE")
for line in trace.splitlines():
    if line.startswith("FREQUENCY NET") and "MHz|" in line:
        print(line.strip())
# A preference in the PRF can still match zero physical paths. Require
# actual paths for the mailbox and both pre-bus groups on all three EBRs.
setup_trace = trace.partition("Lattice TRACE Report - Hold")[0]
for rule in ("MULTICYCLE FROM ASIC", "MAXDELAY FROM CELL"):
    expected = sum(line.startswith(rule) for line in lpf.splitlines())
    if not expected:
        continue
    counts = re.findall(
        rf"^Preference: {rule} .*\n\s+(\d+) items? scored, (\d+) timing errors",
        setup_trace,
        re.M,
    )
    if len(counts) != expected or any(int(n) == 0 for n, _ in counts):
        raise SystemExit(
            f"Check {rule} preferences, expected {expected} nonempty groups, found {counts}"
        )
    print(
        f"{rule}  {sum(int(n) for n, _ in counts)} paths in {expected} groups, "
        f"{sum(int(n) for _, n in counts)} setup errors"
    )
errors = re.findall(r"Timing errors: (\d+) \(setup\), (\d+) \(hold\)", trace)
if not errors:
    raise SystemExit("No TRACE setup and hold summary")
setup, hold = errors[-1]
print(f"TRACE reports {setup} setup and {hold} hold errors")
raise SystemExit(int(int(setup) + int(hold) != 0))
