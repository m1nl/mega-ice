"""Reproduce the tracked fx68k integration without editing the submodule."""

from patch_cpu import main

if __name__ == "__main__":
    main("fx68k/fx68k.sv", "fx68k.sv.patch", "regfile.sv.patch", "nanorom.sv.patch")
