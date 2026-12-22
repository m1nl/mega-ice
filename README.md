<h1 align="center">
  <img src="boards/lattice/megaice.svg" alt="MegaIce" width="432">
</h1>

MegaIce is a **Sega Mega Drive / Genesis** FPGA core for the **IcePi Zero (25F)**
and **IcePi Zero XL (45F)**. Play NTSC games with 720p HDMI video, stereo
sound and up to two six-button USB controllers.

## Running

1. Copy your games to a FAT-formatted SD card. Use headerless `.md`, `.bin`
   or `.gen` files up to 8 MiB.
2. Insert the card, connect HDMI and plug player 1’s controller into the
   **second USB port**. Player 2 uses the first port.
3. [Install the menu firmware and your board’s `.bit` file](boards/lattice/README.md#board-programming).
   Check [Releases](https://github.com/m1nl/mega-ice/releases) for downloads
   or [build from source](#building).
4. Choose **Load ROM from SD card**. Use the D-pad to browse and press
   **A** or **B** to play. Press **S0** on the board to return to the menu.

MegaIce is experimental. PAL games and battery-backed saves are unsupported.

## Building

Follow the [build guide](boards/lattice/README.md#building-from-source)
to set up Lattice Diamond 3.14, Synplify Pro and RISC-V GCC.

```sh
git clone --recurse-submodules https://github.com/m1nl/mega-ice.git
cd mega-ice
make firmware
./build.sh
```

The build puts `firmware.bin` in `build/firmware/` and both `.bit` files in `dist/`.

[Design notes](DESIGN.md) · [Credits](SOURCES.md) · [License](LICENSE)
