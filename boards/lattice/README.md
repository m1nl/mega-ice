# IcePi Zero and IcePi Zero XL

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
area optimization, EBR register storage, automatic packing, cost table 2
and NBR routing with CDR off.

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

Look in `build/<board>/build.log` for the overall build. Paths below
are relative to `build/<board>/impl/`.

| Path | Contents |
| --- | --- |
| `md_impl.srr`, `md_impl.areasrr` | Synplify diagnostics and hierarchical usage |
| `md_impl.mrp`, `md_impl.prf` | MAP usage, ASIC names and translated preferences |
| `md_impl.dir/5_2.par`, `md_impl.par` | Live cost 2 PAR log and final route report |
| `md_impl.twr` | Diamond timing report |
| `paths.twr` | Expanded TRACE report from `make timing` |

Both report commands return a failure status on timing violations.
The expanded report requests up to 32,000 paths per preference and lists
the 250 MHz HDMI I/O limit separately from serializer fabric timing.
See [timing checks](../../DESIGN.md#timing-checks) for the assumptions
behind the exceptions.
