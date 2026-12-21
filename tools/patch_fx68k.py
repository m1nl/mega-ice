"""Reproduce the tracked fx68k integration without editing the submodule."""

import argparse
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "rtl/fx68k.sv"


def patched_cpu():
    # Upstream mixes DOS and Unix line endings. All patches use LF context.
    source = (ROOT / "fx68k/fx68k.sv").read_text()
    with tempfile.TemporaryDirectory() as work:
        for name in ("fx68k", "regfile", "nanorom"):
            path = Path(work) / (name + ".sv")
            path.write_text(source)
            patch = ROOT / "patches" / (path.name + ".patch")
            source = subprocess.run(
                ["patch", "--batch", "--forward", "--fuzz=0", "--silent",
                 "-o", "-", path, patch],
                check=True, text=True, stdout=subprocess.PIPE,
            ).stdout
    return source.encode()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail on a stale tracked copy")
    args = parser.parse_args()
    result = patched_cpu()
    if OUT.exists() and OUT.read_bytes() == result:
        return
    if args.check:
        raise SystemExit("Regenerate rtl/fx68k.sv with python3 tools/patch_fx68k.py")
    # Publish only after all patches have applied in full.
    with tempfile.NamedTemporaryFile(dir=OUT.parent, delete=False) as f:
        f.write(result)
    temp = Path(f.name)
    temp.chmod(0o644)
    temp.replace(OUT)


if __name__ == "__main__":
    main()
