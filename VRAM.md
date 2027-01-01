# Registered ECP5 VRAM row copy

[rtl/vram.sv](rtl/vram.sv) implements both VRAM ports for every IcePi
build. The board and chip simulations use the same row copy logic.

The 64 KiB array uses 32 `DP16KD` blocks in 8K × 2 configuration. Four
blocks form one byte bank. All eight banks have independent write enables.
Port A reads or writes a random byte. Port B fetches eight adjacent
bytes per clock, starting with the block containing the requested serial
column. The transfer wraps within the selected row. Both ports have
`OUTREG` enabled.

Two `PDPW16KD` blocks hold the 256-byte snapshot. Each accepts four
bytes on its 36-bit write port and supplies one byte on its registered
9-bit read port. Each ninth bit is unused. Serial column bit 2 selects
the output byte. The first registered VRAM route
used one additional EBR and 572 fewer LUT4s. The worst random read to
the VDP improved from −1.414 ns to +0.165 ns. The array input and
feedback paths still missed setup.

## Timing assumptions

For a random read, the falling CAS edge latches the column at tick 0.
Port A samples the registered address at tick 1. The VDP must keep OE
high through tick 1 so the EBR output is ready when the VRAM starts
driving the bus after tick 2. The first sampling edge is tick 3.
The live VDP monitor checks this spacing even when consecutive reads
return the same byte.

| Event | Ticks from snapshot |
|---|---:|
| Issue first eight-byte read | 1 |
| Write first block into snapshot RAM | 3 |
| Earliest supported first serial shift | 6 |
| Issue final eight-byte read | 32 |
| Write final block into snapshot RAM | 34 |

An uninterrupted copy takes 32 reads. A new snapshot can discard the
unread tail because the serial port immediately switches to the new row.
The checks track which blocks have been fetched before a conflicting write
and which are available to shift after the registered read latency.
In steady H40 the measured minima were 7 clocks to the first shift,
36 to the next write and 32 to the next snapshot. For H32 the corresponding
values were 9, 46 and 40.

The two switch tests alternated H32 and H40 128 times each, including 98
changes during visible pixels. The shortest interval between snapshots
fell to 30 clocks. Four transfers were superseded before the last read.
The comparison covered 223,998 serial shifts and 1,303,355 enabled
random-port samples. These measurements cover the tested NTSC sequences. Other modes and test-port accesses remain unverified.

## Simulation

Run from the repository root with Icarus, Verilator and GHDL.
Only `vram-ebr` needs Diamond. Set `ECP5_LIB` if the Diamond simulation
models are outside the default installation.

```sh
make vram
make vram-ebr
make vram-modes
make chip
make dma
```

1. [vram_tb.sv](test/vram_tb.sv) checks all 256 bytes, column wrap,
   the first shift at seven ticks, an interrupted row transfer and repeated
   writes during serial output. The `vram` target uses portable EBR models
   with the same two-stage read latency. The `vram-ebr` target uses
   Diamond's EBR models.
2. [row_monitor.sv](test/row_monitor.sv) runs alongside the live Nuked
   VDP during `vram-modes`. It checks random reads against a byte array,
   serial output against a frozen row, and shift and write spacing during
   H32/H40 switches.
3. The chip and DMA targets verify the 1,024 DMA words directly in all
   32 two-bit slices of the simulated VRAM. The DMA sweep covers H32,
   H40, cartridge and work RAM sources and all eight slot phases.
