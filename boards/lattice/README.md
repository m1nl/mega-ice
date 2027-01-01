# IcePi Zero and IcePi Zero XL

## Building from source

Install Bash, GNU Make, GNU patch, Python 3.9 or newer and Diamond 3.14
with licensed Synplify Pro. Put `diamondc` on your PATH. The firmware
needs bare-metal RISC-V GCC with RV32I/ILP32 support, C headers and libgcc.
Make looks for xPack 15.2.0-1 in `toolchain/` and then `firmware/toolchain/`.
If neither contains the compiler, Make uses `riscv-none-elf-gcc` on your PATH.
To choose another compiler, run
`make firmware RISCV=/opt/xpack/bin/riscv-none-elf`.

For an existing checkout, update the submodules before building.

```sh
git submodule sync -- Nuked-MD-FPGA
git submodule update --init --recursive
make firmware
make bit                     # IcePi Zero
make bit BOARD=icepi-xl      # IcePi Zero XL
make bit YM_DAC=3438         # Use the linear FM DAC on IcePi Zero
make bit AUDIO_FILTER=0      # Bypass the DC blocker and 5/16 low-pass filter
make bit AUDIO_RESAMPLER=0   # Sample the latest PCM pair directly at 48 kHz
```

Both boards default to the YM2612 ladder DAC (`YM_DAC=2612`). Select
`YM_DAC=3438` for the previous linear YM3438 mix. The choice applies
at synthesis. Use `YM_DAC=3438 ./build.sh` to build both boards that way.
The FM status port setting is independent of the DAC.

Both boards enable the mix filters (`AUDIO_FILTER=1`) and the 32× HDMI
resampler (`AUDIO_RESAMPLER=1`) by default. The options are independent.
Use `make bit YM_DAC=3438 AUDIO_FILTER=0 AUDIO_RESAMPLER=0` for the
original unfiltered linear path.

To package both boards, run `./build.sh` from the repository root.
It builds both bitstreams and copies them into `dist/` as
`megaice-icepi-zero-<version>.bit` and `megaice-icepi-xl-<version>.bit`.
The shared firmware is built separately with `make firmware`.
The version defaults to `git describe --tags --always --dirty`.
Use `./build.sh --version v1` to choose a label or
`./build.sh --copy-only --version v1` to package existing builds.
Copy-only mode cannot verify which revision produced them.

## Diamond projects

Run the commands below at the repository root. The default board is
`icepi-zero`. Append `BOARD=icepi-xl` to any of the Make commands for the
45F, including `make report BOARD=icepi-xl` and `make timing BOARD=icepi-xl`.

| Board | Device | Strategy | Diamond project |
| --- | --- | --- | --- |
| `icepi-zero` | LFE5U-25F-6BG256C | [25F](../icepi-zero/md.sty) | `build/icepi-zero/md.ldf` |
| `icepi-xl` | LFE5U-45F-6BG256C | [45F](../icepi-xl/md.sty) | `build/icepi-xl/md.ldf` |

[prepare.py](prepare.py) copies the board's strategy into its project
and assembles `md.sdc` and `md.lpf` from the [shared constraints](constraints).
Only the 25F project includes [hdmi-25f.lpf](../icepi-zero/hdmi-25f.lpf).
The XL uses automatic HDMI placement. Both strategies start with Synplify
area optimization, EBR register storage, automatic packing and NBR routing
with CDR off. The 25F uses placement cost table 4 and the 45F uses table 2.

Both boards use [defines.f](defines.f) to select the Lattice HDMI serializer,
packet synthesis attributes and display RAM image paths. Use one `+define+NAME`
per line. The project generator sets Diamond's `VERILOG_DIRECTIVES` from this
file. For standalone Icarus or Verilator runs, pass `-f boards/lattice/defines.f`.

Both IcePi boards enable `LATTICE_TMDS_REGISTER_STAGE`. It delays all three
data lanes and the forwarded clock by one extra ×5 clock cycle before the
DDR output registers. Omit the define to bypass that stage.

| Command | Result |
| --- | --- |
| `make prepare` | Refresh the patched CPU, memory images and GUI project |
| `make map` | Run synthesis and MAP |
| `make route` | Run synthesis, MAP and PAR |
| `make bit` | Export a bitstream without accessing the board |
| `make report` | Show MAP utilization, routing status, clock results and matched preferences |
| `make timing` | Run expanded TRACE on the completed route and rank failing paths |

Each Diamond build starts at synthesis. Use `make icepi-zero` or
`make icepi-xl` to build a single bitstream, or `make icepi-zero icepi-xl`
to export both.
Use the same `MD_SUFFIX` for the build and reports to keep separate output
directories. The wrapper optionally uses `grc` in a terminal.
`DIAMOND_BIN` selects the tool directory for TRACE if `trce` is absent from PATH.

## Board programming

Install openFPGALoader. Both boards use its `icepi-zero` profile.
Choose the `icepi-zero` bitstream for 25F or `icepi-xl` for 45F.
If you downloaded the files or ran `./build.sh`, substitute the paths
to your `firmware.bin` and board-specific `.bit` file in the commands below.
Install the matching firmware and bitstream together. The Mega Drive
loader uses a cartridge memory window at `0x00800000`. Earlier bitstreams
map that address to firmware RAM.

The first command below writes the menu firmware
to SPI flash. The second loads the FPGA temporarily. Both expect the
outputs of `make firmware` and `make bit`.

```sh
openFPGALoader -b icepi-zero --write-flash --offset 0x500000 build/firmware/firmware.bin
openFPGALoader -b icepi-zero build/icepi-zero/impl/md_impl.bit  # 25F
```

For the 45F, use `build/icepi-xl/impl/md_impl.bit` in the second command.
To replace the power-on FPGA image, add `--write-flash` to that command.
The wrappers `boards/icepi-zero/build.sh` and `boards/icepi-xl/build.sh`
build and temporarily load their respective FPGA. Pass `--no-load` to
skip loading. Neither wrapper writes flash.

## Reports

Setup timing remains open on both boards. A bitstream can export
successfully even when timing checks fail.

Look in `build/<board>/build.log` for the overall build. Paths below
are relative to `build/<board>/impl/`.

| Path | Contents |
| --- | --- |
| `md_impl.srr`, `md_impl.areasrr` | Synplify diagnostics and hierarchical usage |
| `md_impl.mrp`, `md_impl.prf` | MAP usage, ASIC names and translated preferences |
| `md_impl.dir/5_4.par` (25F), `md_impl.dir/5_2.par` (45F) | Live PAR log |
| `md_impl.par` | Final route report |
| `md_impl.twr` | Diamond timing report |
| `paths.twr` | Expanded TRACE report from `make timing` |

Both report commands return a failure status on timing violations.
The expanded report requests up to 32,000 paths per preference and lists
the 250 MHz HDMI I/O limit separately from serializer fabric timing.
See [timing checks](../../DESIGN.md#timing-checks) for the assumptions
behind the exceptions.

## Development checks

The board and chip builds regenerate both CPU cores from the pinned
submodules and [patches](../../patches). After editing a patch, regenerate
the corresponding file and commit it with the patch.

| Generated source | Regenerate | Check tracked copy |
|---|---|---|
| [rtl/fx68k.sv](../../rtl/fx68k.sv) | `python3 tools/patch_fx68k.py` | `make check-fx68k` |
| [rtl/T80.vhd](../../rtl/T80.vhd) | `python3 tools/patch_t80.py` | `make check-t80` |

Use `make check-nanorom` to compare all 544 defined microaddresses
against the original decoder and image.

See the [test guide](../../DESIGN.md#tests) for prerequisites and coverage.
Run `make -j3 test` for the standard suite and `make vram-ebr vram-modes dma`
for the Diamond EBR models, live mode switches and DMA phase sweep.
Set `ECP5_LIB` if Diamond’s simulation library is outside the default location.
Run `make -C firmware test` for the shared firmware tests.
