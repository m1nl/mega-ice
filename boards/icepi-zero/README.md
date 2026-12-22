# IcePi Zero 25F

Run the following commands at the repository root. The default strategy
uses Synplify area optimization, EBR register storage, automatic packing,
cost table 2 and NBR routing with CDR off. [prepare.py](prepare.py)
generates separate Synplify SDC and Diamond LPF files from [constraints](constraints).
Build products stay in `build/icepi-zero/`.

| Command | Result |
| --- | --- |
| `make prepare` | Refresh the patched CPU, memory images and GUI project |
| `make map` | Run synthesis and MAP |
| `make route` | Run synthesis, MAP and PAR |
| `make bit` or `boards/icepi-zero/build.sh --no-load` | Export a bitstream without accessing the board |
| `boards/icepi-zero/build.sh` | Build and temporarily load the FPGA over USB |
| `make report` | Show MAP utilization, routing status, clock results and matched preferences |
| `make timing` | Run expanded TRACE on the completed route and rank failing paths |

Each Diamond build starts at synthesis. Choose one build command.
Use the same `MD_SUFFIX` for the build and reports to keep separate output
directories. The wrapper optionally uses `grc` in a terminal.
`DIAMOND_BIN` selects the tool directory for TRACE if `trce` is absent from PATH.

## Board programming

Install openFPGALoader. The first command below writes the menu firmware
to SPI flash. The second loads the FPGA temporarily. Both expect the
outputs of `make firmware` and `make bit`.

```sh
openFPGALoader -b icepi-zero --write-flash --offset 0x500000 build/firmware/firmware.bin
openFPGALoader -b icepi-zero build/icepi-zero/impl/md_impl.bit
```

To replace the power-on FPGA image, add `--write-flash` to the second
command. The script never writes flash automatically.

## Reports

Look in `build/icepi-zero/build.log` for the overall build. Paths below
are relative to `build/icepi-zero/impl/`.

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
