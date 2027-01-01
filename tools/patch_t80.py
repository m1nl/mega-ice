"""Reproduce the tracked T80 integration without editing the submodule."""

from patch_cpu import main

if __name__ == "__main__":
    main("T80/T80.vhd", "T80.vhd.patch")
