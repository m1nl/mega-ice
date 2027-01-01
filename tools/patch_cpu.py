"""Generate a CPU source from a pinned submodule and local patches."""

import argparse
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def patched_cpu(upstream, patches):
    # fx68k mixes DOS and Unix line endings. All patches use LF context.
    source = upstream.read_text()
    with tempfile.TemporaryDirectory() as work:
        for name in patches:
            path = Path(work) / upstream.name
            path.write_text(source)
            patch = ROOT / "patches" / name
            source = subprocess.run(
                ["patch", "--batch", "--forward", "--fuzz=0", "--silent",
                 "-o", "-", path, patch],
                check=True, text=True, stdout=subprocess.PIPE,
            ).stdout
    return source.encode()


def main(source, *patches):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail on a stale tracked copy")
    args = parser.parse_args()
    upstream = ROOT / source
    out = ROOT / "rtl" / upstream.name
    result = patched_cpu(upstream, patches)
    if out.exists() and out.read_bytes() == result:
        return
    if args.check:
        raise SystemExit(f"Regenerate rtl/{out.name} with python3 tools/{Path(sys.argv[0]).name}")
    # Publish only after all patches have applied in full.
    with tempfile.NamedTemporaryFile(dir=out.parent, delete=False) as f:
        f.write(result)
    temp = Path(f.name)
    temp.chmod(0o644)
    temp.replace(out)
