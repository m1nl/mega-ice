# MegaIce

Sega Mega Drive for the **IcePi Zero (25F)** and **IcePi Zero XL (45F)**.
The Nuked VDP and YM3438 run alongside fx68k, T80pa, registered VRAM,
an SDRAM controller and a SERV menu. HDMI carries stereo audio and a
960×720 game image centered in a 1280×720 frame.

This port targets NTSC games. Setup timing is still open. Simulations
and a successful bitstream export do not establish hardware reliability.

## Getting started

Run these commands from the repository root to initialize all six
submodules and build the firmware and FPGA bitstream. If you have an
existing checkout, run `git submodule sync -- Nuked-MD-FPGA` first to
pick up the [MegaIce chipset fork](https://github.com/m1nl/Nuked-MD-FPGA).

```sh
git submodule update --init --recursive
make firmware
make bit                     # IcePi Zero (default)
make bit BOARD=icepi-xl      # IcePi Zero XL
```

The build needs Bash, GNU Make, GNU patch, Python 3.9 or newer and
Diamond 3.14 with licensed Synplify Pro. Put `diamondc` on PATH. The
firmware expects a bare-metal RISC-V GCC with RV32I/ILP32 support, C
headers and libgcc. Set `RISCV=/opt/xpack/bin/riscv-none-elf` to select
a toolchain. Make searches for xPack 15.2.0-1 in `toolchain/`,
`firmware/toolchain/` and `../snestang-firmware-picorv32/toolchain/`,
in that order. It falls back to `riscv-none-elf` on PATH.

MegaIce and SNESTang share one [firmware](firmware) binary. At startup
the firmware reads the FPGA core ID and selects the matching menu and
ROM loader. You can switch between compatible bitstreams without
reflashing the firmware.

| Output | Purpose |
| --- | --- |
| `build/firmware/firmware.bin` | SERV boot firmware, SPI flash offset `0x500000` |
| `build/icepi-zero/impl/md_impl.bit` | IcePi Zero, LFE5U-25F-6BG256C |
| `build/icepi-xl/impl/md_impl.bit` | IcePi Zero XL, LFE5U-45F-6BG256C |
| `build/<board>/md.ldf` | Generated Diamond GUI project for the selected board |

`make icepi-zero icepi-xl` builds both bitstreams without accessing hardware.
See the [IcePi guide](boards/lattice/README.md)
for temporary loading, flash programming, route logs and timing checks.

## Building both bitstreams for distribution

Run `./build.sh` to build both boards without loading them. After both
builds succeed, the script puts `megaice-icepi-zero-<version>.bit` and
`megaice-icepi-xl-<version>.bit` in `dist/`. Build the shared firmware
separately with `make firmware`.

The default label comes from `git describe --tags --always --dirty`.
Use `./build.sh --version v1` to choose a label or
`./build.sh --copy-only --version v1` to package existing bitstreams.
Copy-only mode cannot verify which revision produced them.

## Playing

Put raw big-endian `.md`, `.bin` or `.gen` files on a FAT-formatted SD
card. Use headerless images of even length up to 8 MiB. Images larger
than 4 MiB use Super Street Fighter II bank switching. Other mappers,
interleaved SMD, SMS, PAL, interlace, 240-line mode and battery-backed
saves are unsupported.

Both controllers support six buttons. The second USB connector
(`usb_dp[1]`) is player 1 in the menu and game. The first is player 2.
On the 8BitDo M30 in Switch mode the labels A/B/C and X/Y/Z match the
game inputs. R also triggers C and L triggers Z. Select acts as Mode.
S0 restarts SERV and the console while SDRAM refresh continues.

| LED | Indication |
| --- | --- |
| 0 | SDRAM initialized |
| 1 | Cartridge loading |
| 2 | Console run signal asserted |
| 3 | First gamepad report received for player 2 |
| 4 | First gamepad report received for player 1 |

The LEDs run at 25% duty cycle. The PWM counter advances once per PCM
scan, including while the menu is open.

## Source layout

| Directory | Contents |
| --- | --- |
| [rtl](rtl) | `top.sv`, console wrapper, registered VRAM, SDRAM, video, audio, HDMI, gamepads and SERV peripherals |
| [boards/lattice](boards/lattice) | Shared Diamond generator, constraints, PLL, logo and build scripts |
| [boards/icepi-zero](boards/icepi-zero), [boards/icepi-xl](boards/icepi-xl) | Board strategies, build wrappers and 25F-only HDMI placement |
| [Nuked-MD-FPGA](Nuked-MD-FPGA) | MegaIce fork of the chipset, including clock enables, bus handshakes, VDP changes and FM memories |
| [T80](T80), [fx68k](fx68k), [serv](serv) | CPU submodules |
| [usb_hid_host](usb_hid_host) | USB HID host RTL and ROM |
| [patches](patches), [tools](tools) | fx68k bus, EBR and nano-ROM patches, deterministic regeneration and logo conversion |
| [firmware](firmware) | Shared TangCore firmware submodule with ROM loaders, FatFs and the SD driver |
| [test](test) | Simulation benches, generated CPU programs, loader and streaming checks |

The board and chip builds regenerate [rtl/fx68k.sv](rtl/fx68k.sv)
from the pinned submodule using [patches](patches). After editing a patch, run
`python3 tools/patch_fx68k.py` and commit the regenerated file with them.
`make check-fx68k` verifies the tracked copy without changing it.
The project takes the ALU, instruction PLA and micro-ROM from the submodule.
The patched nano-ROM address decoder requires the 512-row image in
[rtl/nanorom.mem](rtl/nanorom.mem). Both board and chip builds copy it.
Run `make check-nanorom` to compare all 544 defined microaddresses against
the original decoder and image.

See [VRAM](VRAM.md), [design notes](DESIGN.md) and [source credits](SOURCES.md).

## Validation

Install Icarus Verilog, Verilator, GHDL with synthesis support, a host
C/C++ compiler and the firmware compiler. No external game image is
needed for the standard checks.

```sh
make -j3 test
make vram-ebr vram-modes dma
```

The standard suite includes `make check-boards`, which generates both
projects and tests release packaging with a stand-in for Diamond.
The second command adds the Diamond EBR models, live H32/H40 switches
and the 32-case DMA phase sweep. Set `ECP5_LIB` if Diamond's ECP5
simulation library is outside the default installation.

Run `make -C firmware test` to check the shared firmware’s save handling,
SD driver and FatFs error handling with simulated I/O.
