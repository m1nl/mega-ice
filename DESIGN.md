# MegaIce design notes

## Firmware and cartridge loading

MegaIce and SNESTang use the same [TangCore firmware](firmware).
At startup, SERV reads the core ID at `0x40000060`. ID 4 selects the
Mega Drive menu and loader. ID 2 selects the SNES menu and loader.

The [on-screen display](rtl/iosys/textdisp.v) has 32 columns and 28 rows
of 8×8 characters. The firmware centers the greeting on row 10 using
`(32 - strlen(welcome)) / 2` as the starting column. File names and
status messages start at column 2, leaving 30 characters per line.
The FPGA scales the 256×224 display to 1024×672 using 4× horizontal
and 3× vertical replication. It sets the menu text to cool off-white (`#E0E8F0`) and the cursor and MegaIce logo to
ice blue (`#58C8F8`). When preparing the board project, `prepare.py` runs
`tools/logo_bin_to_hex.py` on [megaice.txt](boards/lattice/megaice.txt) to pack
the 72×14 pixels into 126 bytes of the existing display RAM.

At boot, the FPGA copies 256 KiB from SPI flash offset **0x500000**
into SDRAM for SERV. The firmware Makefile checks the binary against
this limit (`FIRMWARE_SIZE=262144`). The loader issues one SPI READ,
pauses SCK with CS low after every four bytes and waits for each aligned
32-bit write to complete. It releases SERV after the write at `0x3FFFC`.

The Mega Drive loader accepts raw `.bin`, `.md` and `.gen` files
case-insensitively. The size must be even and between 2 bytes and
8 MiB. It pads a final half-word with FF bytes. Use big-endian images
starting at file offset zero. Copier headers, interleaved SMD and Master
System games are unsupported.

During a Mega Drive load, SERV address bit 23 selects the cartridge in
bank 0. FatFs reads directly into `0x00800000 + file offset` in chunks
of up to 64 KiB. Firmware reads the product ID from the mapped header
and pads the final half-word in place. The bottom menu row shows loaded
and total KiB plus a 16-cell progress bar, updated once per chunk.
Outside loading, the bridge acknowledges accesses to `0x00800000–0x00FFFFFF`
without issuing SDRAM requests. It discards writes and returns unspecified
data on reads. The console has exclusive access to bank 0.

After a successful file close, SERV writes 16,384 zero words of 32 bits
each to `0x400000–0x40FFFF` before committing the load. During loading,
the range `0x400000–0x7FFFFF` selects SDRAM bank 2. The loader uses
only the first 64 KiB of this window. The lower
4 MiB remains in bank 1 for firmware, stack and data. A failed transfer
skips the clear. Outside loading the lower 8 MiB map to bank 1, so SERV and
the running console use different banks. On each cartridge start, the
chipset fills all 8 KiB of Z80 RAM with `0xC7` (`RST 00h`), following
[MiSTer's Titan 2 workaround](https://github.com/MiSTer-devel/MegaDrive_MiSTer/blob/c6efd166c6fb960d82eafba8de8451b73ecaab40/MegaDrive.sv#L610).

SERV writes the control register at `0x40000030` on its external bus.
Value 1 starts a load and 2 aborts it. A 32-bit store with bits 1:0
clear commits the cartridge during loading. Bit 2 selects port-zero-only
FM status refresh. Bit 3 disables cartridge SRAM, including writes to
the SRAM control register. Bits 14:8 hold the seven-bit cartridge page mask.
Each memory store completes after its final SDRAM acknowledgement.
An abort or a commit without any cartridge writes leaves the console in reset.

A SERV write with bit 0 set at `0x40000090` requests an FPGA reload from
SPI flash. The write-only register uses the same low-byte address decode
as the other peripherals. The request stays asserted until reset. Both
IcePi targets use open-drain C8 (TP7 on modified v1.3) and N12 (v1.4).

The loader rounds the ROM size up to a power of two with a 64 KiB minimum.
It sends the number of 64 KiB pages minus one as the mask. Cartridge reads
by the 68000 and VDP DMA apply the mask to byte address bits A21–A16.
For example, a 512 KiB ROM repeats eight times across the 4 MiB window
except where SRAM is enabled.
For images larger than 4 MiB, mask bit 6 enables SSF2 bank switching.
The first 512 KiB stays fixed. The remaining seven slots initially map
banks 1 through 7. A low-byte write with /TIME asserted selects a bank
using data bits 3:0. The slot comes from address bits A3–A1, matching
[MiSTer](https://github.com/MiSTer-devel/MegaDrive_MiSTer/blob/c6efd166c6fb960d82eafba8de8451b73ecaab40/rtl/cartridge.sv#L285-L312).
For example, writing 8 to `$A130FD` and 9 to `$A130FF` maps the fifth
MiB at `$300000–$3FFFFF` for both 68000 reads and VDP DMA.

Games up to 4 MiB can switch the 64 KiB window at `$200000–$20FFFF`
between ROM and cartridge SRAM. A low-byte write to `$A130F1` selects
SRAM with bit 0 and inhibits SRAM writes with bit 1. SRAM starts enabled
for images up to 2 MiB. Larger images start with ROM selected. SSF2
images have the full 8 MiB available and ignore the SRAM control register.
For Puggsy (product ID `T-113016`), firmware sets bit 3 of the SERV control
register and skips save handling. The cartridge window continues to mirror
ROM even if the game writes to `$A130F1`.

SRAM occupies byte offsets `$400000–$40FFFF` in SDRAM bank 0. For cartridges
with SRAM, the loader initializes both the cartridge copy at SERV
address `0xC00000` and the mirror at `0x3F0000` before releasing reset.
With **Save to SD** enabled, the loader restores `/saves/<ROM name>.srm`
as a raw 64 KiB image containing both byte lanes. Missing data defaults
to `0xFF`, except for Sonic 1 Remastered (product ID `" GM 0000"`, including
the leading space), which uses zero. This applies to new saves, the tail
of a short save and the entire SRAM when saving is disabled or restore
fails. A failed restore disables autosaving for that load to protect the
existing file.

Every 10 seconds and before switching ROMs, SERV compares the live mirror
with its snapshot one 32-bit word at a time. Only changed images trigger
a save. A failed replacement leaves a retry pending and a failed final
save prevents the switch. The game runs during the scan, so a snapshot
can include writes from different points in time. S0 and S1 restart the
firmware without a final save.

As with [MiSTer's mask](https://github.com/MiSTer-devel/MegaDrive_MiSTer/blob/c6efd166c6fb960d82eafba8de8451b73ecaab40/rtl/cartridge.sv#L135),
bytes between the file end and the rounded boundary are undefined apart
from the final half-word padding. A 3 MiB file has a 4 MiB window.

The firmware compares eight bytes starting at ROM offset `0x183` against
[MiSTer's six IDs](https://github.com/MiSTer-devel/MegaDrive_MiSTer/blob/c6efd166c6fb960d82eafba8de8451b73ecaab40/rtl/cartridge.sv#L849) for Hellfire,
Daisenpu/Twin Hawk and Tecmo World Cup. Those games refresh the status
latch only at Z80 address `$4000`. All other games refresh it at any of
`$4000` through `$4003`. This setting has no effect on HDMI packet timing.

## Clocks and memory

The 50 MHz oscillator feeds two PLLs in series. The first produces
60 MHz for USB, 21.429 MHz for SERV and 85.714 MHz for the second PLL.
The latter produces 107.378 MHz for the console and SDRAM, 75.165 MHz for
HDMI pixels and 375.824 MHz for DDR serialization. The VDP and arbiter
advance on the 2× master clock. Both CPUs use this clock with opposite
phase enables from the chipset. Effective rates are 7.670 MHz for fx68k
and 3.579 MHz for T80pa. The whole chipset cannot be slowed with a CPU
timing exception.

The [T80pa wrapper](T80/T80pa.vhd#L63) runs in standard Z80 mode.
The [board adapter](Nuked-MD-FPGA/md_board.v#L579) compares the current
and next VDP `ZCLK` levels to generate `CEN_p` and `CEN_n` on `fclk`.
The rising phase advances the CPU. The falling phase samples WAIT and
latches read data in T3. Separate phases preserve the bus strobes and
the 68000 bus handoff without a separate FPGA clock for the Z80.

The MegaIce VDP keeps external reset immediate. The
software test reset (select `$0F00` at `$C00018`, then write `$C0001C`)
asserts and releases one `fclk` tick later than upstream, about 9.31 ns.
This keeps the combinational test address decoder off the VDP reset tree.

The Z80 clock selector uses the stored `reg_test1[0]` bit. With test
register `$0100` selected at `$C00018`, a write to `$C0001C` changes the
clock selection one `fclk` tick later than upstream. This removes the
write decoder and live bus data from the T80 clock enable path. External
reset still selects the normal Z80 divider immediately. The chip test
checks the predicted and actual Z80 clock against the selected divider
on each tick after startup.

The VDP's two video dividers advance on alternating master ticks. The
MegaIce VDP combines each pair of master and slave latches into one
register and keeps both reset phases. The chip test compares the result
to the original five cells on every clock.

The HDMI output uses 1,596 by 786 total pixels at a 7:10 pixel-to-core
clock ratio. Three output lines take 6,840 core ticks, giving a custom
1280×720 mode at about 59.918 Hz. The VDP synchronizes the HDMI frame
once per field. A 960×720 viewport centers the 224-line NTSC game image
between 160-pixel sidebars. The nearest-neighbor scaler reads source
row `floor(y × 14/45)` and column `floor(x × 4/15)` for H32 or
`floor(x / 3)` for H40. The SERV menu keeps its 1024×672 integer scale.
Reading 224 rows takes 240 input line periods. The writer starts one
row ahead, so the 8,192-word ring has room for the 17-row lead at
the end of the image. Each source row starts on a 320-word stride.

The TMDS serializer uses the extra register stage from Minimig FleaOhm
commit `04de420`. All three data lanes and the forwarded clock delay
each pair by one additional 375.825 MHz cycle before the output registers.

The FM core multiplexes its output over 24 slots of 84 clocks each.
The default YM2612 DAC drives one slot per channel. The mixer multiplies
each signed ladder output by 21 and shifts it left by three before adding
PSG. This scales the nominal three-slot gain of 192 by 7/8, raising PSG
relative to FM by 1.16 dB to approximate the Model 1 VA3 balance.
The two multipliers target ECP5 DSP blocks. The mixer registers both
products and the PSG sample on the same `fclk` edge, adding one clock of
latency to the YM2612 path. The YM2612 mix uses 18 bits and a 29-bit accumulator.
`YM_DAC=3438` defines `MD_YM3438` and selects the original 16-bit linear
mix and 27-bit accumulator. Synthesis discards the unused DAC path.

`md_audio` accumulates the mixed FM and PSG signals over 2,016 clocks
and divides by 1,024, giving a gain of 63/32 relative to the scan average.
Each channel retains 19 bits in YM2612 mode or 17 bits in YM3438 mode
until filtering. At the 53.26 kHz scan rate, the DC blocker has a corner
near 8.3 Hz and the 5/16 low-pass has a corner near 3.21 kHz.
Each channel uses two signed 32-bit accumulators, updated in this order.

```
ac = sample - (dc >>> 10)
dc = dc + ac
lp = lp + 5 * (ac - (lp >>> 4))
pcm = saturate16(lp >>> 4)
```

Both channels share bit-serial arithmetic, taking 32 clocks each.
Two distributed RAMs hold 48 bits of DC history and 32 bits of low-pass
history. Flip-flops hold the remaining 48 bits for feedback and saturation.
The first scan and any scan interrupted by a stop clear the histories
and produce silence. The stereo pair becomes available 66 clocks after
the scan boundary.

After the stereo pair crosses into `hclk`, `md_resample` filters the held
PCM at 32 times the HDMI sample rate (1.536 MHz). Each transition of
bit 19 of the HDMI phase accumulator starts one update. The three
24-bit states use the previous values of all three on the right.

```
a += (pcm << 2) - (a >>> 4)
b += (a >>> 4) - (c >>> 4) - (b >>> 4)
c += (b >>> 4) + (b >>> 5)
```

Each update takes 24 clocks per channel, left first. The NCO step of
10,714 leaves 48 or 49 clocks between updates. The last bit of the right
channel can coincide with capture of the next pair. Once every 32
updates the filter prepares `saturate16(c >>> 6)` from the previous state
for the next rising edge of the 48 kHz HDMI audio clock.

Both stages default to on for either DAC and can be disabled independently.
`AUDIO_FILTER=0` defines `MD_NO_AUDIO_FILTER` and omits the DC blocker and
5/16 low-pass filter. `AUDIO_RESAMPLER=0` defines `MD_NO_AUDIO_RESAMPLER`
and omits the 32× filter so HDMI samples the latest stereo pair directly.

The first VDP frame after loading a game can restart the HDMI raster
inside a packet. The packet assembler clears its five-bit counter outside
each data island, as in Minimig commit `2485a51`. Without that clear,
the next island could start partway through a packet and audio could
stay silent across subsequent game loads.

| SDRAM bank | Client | Contents |
| --- | --- | --- |
| 0 | loader while reset, console while running | Up to 8 MiB of big-endian cartridge words |
| 1 | flash loader and SERV | 8 MiB of firmware and data, lower 4 MiB during cartridge loading |
| 2 | SERV during loading, console while running | 64 KiB 68000 work RAM |
| 3 | unused | Available for expansion |

The x16 SDRAM runs at burst length one and CAS latency two. The inverted
SDRAM clock samples commands on the falling edge of `fclk`. The controller
captures DQ on the third rising edge after issuing each READ.

| Phase | Console (16 bits) | Host (32 bits) |
|---|---|---|
| 0 | ACT or refresh | |
| 1 | | Capture low halfword |
| 2 | READ | Capture high halfword |
| 3 | | Acknowledge previous word or issue ACT |
| 4 | WRITE with auto-precharge | |
| 5 | Capture read data and precharge the console bank | |
| 6 | Signal completion | READ or WRITE even column |
| 7 | | READ or WRITE odd column with auto-precharge |

Console writes wait until phase 4 for the previous host read to release
DQ. Console reads leave the row open until phase 5 to meet the minimum
active time. Each host access uses two consecutive column commands in
one row. For partial stores, DQM masks inactive bytes on both writes,
even when one halfword has no enabled bytes.

Each cartridge SRAM write also enters a two-entry buffer at phase 1.
The controller mirrors it at SERV byte addresses `$3F0000–$3FFFFF` in
bank 1, preserving the byte enables. A pending mirror takes priority
over a new SERV request. The oldest entry leaves at phase 7, so a
write arriving earlier in the same slot still needs a free entry.

At phase 2 the controller registers the early and forced refresh
thresholds. It reserves a quiet host slot before a possible REF. At
phase 0 a pending console request takes priority over an early REF,
including a request that arrived after the reservation. The controller
retries in eight clocks and skips the host slot after REF for recovery.
Consecutive refreshes are 728 clocks apart when idle and at most
808 clocks apart under continuous console traffic.
The controller registers the write data and
tri-state control on every clock so each pin can use both output registers.
Only the selected write slot drives DQ. The 68000 waits for DTACK when
required. The VDP samples DMA data on a fixed schedule. Cartridge and
work RAM DMA both use the early VDP output-enable window to request
data. The original memory strobes still gate work RAM data onto VD.
SDRAM clock forwarding, DQ input margin, refresh behavior
under load and the CDC assumptions need hardware validation.

The [registered VRAM](VRAM.md) stores 64 KiB in 32 dual-port EBRs.
The random port accesses one byte at a time. The second port copies
eight bytes per tick into two more EBRs for the 256-byte serial row
snapshot. Z80 RAM stays in
four EBRs. The fx68k register file uses three true dual-port EBRs, one
per low byte, middle byte and high word. T4 registers both addresses.
The EBRs read continuously, so the selected values appear one clock after
T4. T1 samples the outputs. T3 writes both ports with Y priority per lane.

The YM3438 uses circular distributed RAM for selected two-phase histories.
The FM simulation defines `MD_FM_REFERENCE` for one run and compares those
original shift chains with the optimized output cycle by cycle.

## Timing checks

Both IcePi targets share the [pin and timing constraints](boards/lattice/constraints).
The SDC contains RTL names. The LPF contains mapped names. For the
register file, keep the SDC selector at `rf.words*`. Matching every cell
under `rf` prevents block RAM inference in this Synplify version.
The early RTL checker can report two missing paths before memory
inference. Check the final mapper section of the SRR, the three DP16KD
instances in the area report and all six ASIC preferences in the PRF.
The LPF explicitly names each EBR. Recheck these names after changing
the RTL or toolchain.

The 68000 uses 2× for paths between CPU registers. This assumes at
least two `fclk` ticks between active CPU phases. The chip regression
checks that gap while the CPU runs, including software VDP reset.
The rule matches endpoints, so it also covers paths that leave the
CPU and return through the chipset, such as `rFC` to `rDtack`.

`Ir` and the microcode addresses update at T1, with T2, T3 and T4
between updates. In Diamond put the 3× rules for `Ir` to `microAddr`
and `nanoAddr` after the 2× wildcard. Synplify gives the shorter
constraint priority, so the SDC keeps these groups disjoint.
The six register-file ASIC rules stay separate. Their 2× allowance
accounts for one synchronous read tick between T4 and the T1 capture,
which requires at least three ticks from T4 to T1.

The YM3438 groups in `constraints/fm.sdc` and `constraints/fm.lpf` cover
specific c2 launches and c1 captures. The phase generator leaves at least
one intervening tick.

With `DIRSet` tied low, the T80 core uses 3× timing for paths launched
by CEN-qualified state. The NMI detector samples every `fclk`. Keep the
1× overrides for `NMI_s` and `oldnmi_n` after the Diamond core wildcard.
Synplify excludes these sources and names the nested `u0.Regs.Regs*`
register file explicitly because its wildcards stop at instance boundaries.
Only `IO_Operand[*]` to the parity/overflow flag `F[2]` gets 6× timing.
The last M2 T2 operand write precedes M2 T3 and then the earliest flag
capture at M3 T1. Those two enable intervals each allow at least three
`fclk` ticks. Keep this pair out of the Synplify 3× group.
When updating T80, check the matched registers in `impl/md_impl_synplify.lpf`
and the multicycle groups in TRACE for any new full-rate sources.

Only `IR` to `RD_n` and `MREQ_n` gets 2× timing across the T80 wrapper.
Normal and indexed CB opcode fetches load `IR` at T2. Even if the falling
phase arrives on the next tick, the strobes hold their values or take
fixed values independent of the new opcode. Keep incoming data, clock
enables and all other wrapper paths, including `Wait_s` to `WZ`, at 1×.

The [25F HDMI placement constraints](boards/icepi-zero/hdmi-25f.lpf)
keep each two-bit `shift_r` stage with its `out` registers in a 2×2 group
near the right-edge DDR outputs. The forwarded clock has its own group
for `clk_shift_r` and `clk_out`. All four groups use non-exclusive regions.
The same package pins map to different I/O sites on the 45F, so the XL
build leaves placement to Diamond.

The HDMI word-load multicycle applies to transfers from the TMDS
encoders. Both `shift → shift_r` and `shift_r → out` must meet one
`hclk5` cycle (2.661 ns), as must the corresponding clock paths.
After routing, review setup and hold in TRACE. On the 25F, also check
all four `tmds_*_out` groups in `md_impl.prf`.

The console and SDRAM controller share `fclk`. A console request just before
phase 0 can be accepted at the next edge. The console can consume the read
result on the first edge after `done` rises. Neither transfer has an extra
cycle guaranteed by the eight-clock slot schedule.

Loss of PLL1 lock asynchronously resets the SERV bridge and USB reset
chains. Loss of PLL2 lock does the same for SDRAM, the console and HDMI.
PLL1 also supplies the reference clock for PLL2. After PLL2 locks, three
`fclk` edges release the SDRAM controller to perform initialization.
Each client samples the controller's registered `ready` on its own rising
clock edge. A low sample clears its reset chain. Three consecutive high
samples release the client.

S0 reloads firmware from SPI flash. S1 restarts SERV from the current
SDRAM contents, including any changes the firmware made to initialized
data. S1 has no effect during the copy because SERV is already in reset.
Both buttons leave SDRAM refresh, HDMI and USB running.

For either restart the bridge finishes the current transfer, including both halves
of a 32-bit access, and retains the request toggle. Clearing just that
toggle could generate an extra SDRAM transaction. The bridge drops `run`
and asserts `serv_reset` on the same `mclk` edge. The console blocks new
requests after two `fclk` synchronizer stages and asserts chipset reset
one `fclk` edge later. SERV clears the cartridge settings synchronously
on the next `mclk` edge.

The USB host latches each player's buttons on `uclk`. SERV always sees the
live buttons. Two registers synchronize the OSD flag into `uclk`. While the
OSD is open, both console ports report released buttons and continue the
six-button handshake. After it closes, each player resumes independently
once all buttons and directions on that pad are released.

SERV and the console sample their respective button levels directly on
`mclk` and `fclk`. These paths are excluded
from timing analysis. Without receive synchronizers, a sample during a
report change can become metastable or mix old and new button states.

The request logic compares the cartridge and work RAM addresses with the
last request in parallel. The cartridge select chooses the launch decision
and the address to store. This keeps the select out of the comparison
without delaying DTACK or changing how repeated VDP DMA reads are handled.

The SSF2 mapper looks up the masked logical slot in parallel with the
address comparison. Each request captures the selected 512 KiB bank in
`req_bank`. SRAM selects bank 8, and WRAM selects zero with a separate
SDRAM bank bit. Cartridge reads compare the SRAM selection as well as
the logical address because ROM mirroring can make both targets appear
at the same address. During early DMA, use cartridge select and A21–A16
to identify the SRAM page. A23–A22 can change while the read is active.

After routing, check the single-cycle paths into `req_bank` from the
cartridge address, ROM mask, SRAM control, mapper registers and cartridge
select. The registered bank drives SDRAM row bits A9–A12 directly
through the controller's existing address selection.

SERV and the flash loader use `mclk`. The bridge allows one outstanding
aligned 32-bit request. The host toggles its request once and the controller
toggles its acknowledgement after both halfwords. Both toggles and their
two-stage synchronizers start at zero at configuration. Runtime resets
leave them alone. Both SERV and the flash loader hold the request,
address, write strobes and active data until ready. The bridge uses the
same byte wiring for all three banks. Within each 16-bit SDRAM word,
the byte at the even SERV address occupies bits 15–8 and the odd byte
occupies bits 7–0. The write enables follow the same wiring. Reads reverse
the mapping so SERV sees little-endian data and the console reads big-endian
words. The SERV address supplies the cartridge offset on every transfer.

The SDRAM controller holds the assembled word in `host_q` until the next
host transfer. SERV samples the byte-swapped word directly when `rv_ready`
is high, one `mclk` edge after the bridge accepts the synchronized acknowledgement.
The LPF and SDC limit the request path to 18.624 ns and the return path from
`host_q` to SERV to 46.774 ns. The request, acknowledgement and run synchronizer inputs and
asynchronous reset inputs are exempted between these domains. Inspect
the mailbox preferences in TRACE after changing either the bridge or the host.

The ROM mask, SRAM disable flag and FM mode go directly from SERV to the
console. All three update together on commit while the console is in reset.
Starting or aborting a load preserves the previous settings. The host
raises `run` on a later SERV edge. After two `fclk` synchronizer stages,
the chipset stays in reset for 8,192 ticks while the startup counter
writes one byte of Z80 RAM per tick. The LPF and SDC false
paths from these nine configuration bits rely on the settings remaining
constant throughout execution. Cartridge address and data paths still
have their normal timing requirements.

On each cartridge start, the console memory interface stays in reset
for three more `fclk` edges after `chip/initializing` falls. During this
interval it blocks DTACK, suppresses new requests and holds the payload.
The six 3× rules in `cpu.lpf` and `cpu.sdc` cover only paths from
`initializing` to the guarded request registers, including `req_bank`.
Reset assertion, the hold shift register and ordinary bus transfers
keep single-cycle timing.

The chip regression executes 1,200 VDP test-clock switches using 68000
writes to `$C00018` and `$C0001C`. In the default H32 test the shortest
observed gap between T80 enables rose from 3 to 5 `fclk` ticks with the
registered selector. The minimum fx68k gaps remained 7 ticks from T4 to
T1 and 28 from T1 to T1. The regular 30-clock Z80 period does not apply
while switching clocks. The T80 constraints retain the 3-clock allowance
because the test covers a limited set of switch phases.

## Tests

`make -j3 test` uses Icarus Verilog, Verilator, GHDL with
synthesis support, a host C/C++ toolchain and the firmware compiler.
Individual Make targets can be run separately.

| Target | Checks |
| --- | --- |
| `pads` | M30 and XInput, OSD masking and independent release, five LEDs and PWM, both players, six-button handshake, timeout and floating TH |
| `regfile` | 20,000 dual-port writes, including collisions and mixed byte masks |
| `memory` | PLL and SDRAM startup, four reset domains, S0 during a write, continuous refresh, concurrent traffic at 456:91, toggle spacing, payload stability, byte masks, WRAM selection, load and abort |
| `vram` | Registered reads, serial snapshot, interrupted transfer, repeated writes and column wrap |
| `vram-ebr` | Same VRAM checks with Diamond's ECP5 primitive models |
| `vram-modes` | Live H32/H40 switches, row copy timing and data on both VRAM ports |
| `fm` | Compares 125,000 clocks of original and optimized FM traces and tests all four ports in both status modes |
| `audio` | Both DAC mixes with all filter and resampler settings, serial arithmetic against full-word models, clipping, restart, DC rejection and stereo output timing |
| `chip` | VDP dividers, reset, CPU enables, 68000 reads and writes, SRAM switching, write protection and Puggsy ROM mirroring, 1,024-word ROM, SRAM and work RAM DMA, all seven mirror sizes, SSF2 banked fetch and DMA, Z80 RAM initialization, handoff and execution |
| `dma` | Optional sweep of both DMA sources, H32 and H40, and all eight SDRAM phase offsets. Checks the FIFO and final VRAM contents |
| `rom-dma` | Optional local ROM run with VDP DMA checks at the FIFO. Supply a raw, even-length image up to 8 MiB |
| `video` | Every pixel in both 960×720 modes, sidebars, menu coordinates, repeating stereo DAC slots and HDMI packet recovery at 256 possible restart positions |
| `loader` | Extensions, mapped file offsets, progress, all six FM IDs, Puggsy and Sonic SRAM settings, ROM mask boundaries, sector and chunk boundaries, size limits, tail padding, short reads and errors |
| `boot` | S0 during a write, 65,536 acknowledged flash words, byte-for-byte SDRAM verification, S1 during the copy and after handoff, SERV core ID read and first SD clock |
| `stream` | Runs `boot`, then loads BIN, MD and GEN from a simulated FAT12 card and checks SRAM and mirror initialization, WRAM writes, ROM data, menu writes and the timing of cartridge settings |

`make memory` drives SRAM writes every seven SDRAM slots (56 `fclk`
ticks) while SERV reads continuously and console reads defer refresh
to its deadline. It checks address, data, byte enables and order at the
SDRAM pins across all seven alignments with refresh. The normal 68000
needs at least four 14-tick clocks per bus transfer. The SRAM cases in
`make chip` measure the spacing of requests and completions during a
16-word `MOVEM.L` burst and check both copies.

The chip simulation converts T80pa to Verilog with GHDL. It suppresses
Verilator's unique-case startup assertions and mixed assignment diagnostic
for the upstream fx68k decode logic. The testbench checks remain active.
The video simulation specializes two HDMI audio constants for Verilator.
Icarus checks the serialized data and clock pairs at the DDR inputs across
five reset phases. The stream test links the production
loader, FatFs and I/O functions with a test entry point and SD sector
provider. The test image `stream.bin` is for simulation only.

To check a local cartridge, run the following from the repository root.
The test loads the image straight into the SDRAM model and boots the
console with idle controllers. It skips SERV, the SD card and HDMI.

```sh
make rom-dma ROM="/absolute/path/to/game.md" CYCLES=300000000 PHASE=0
```

`PHASE` delays console reset release by 0 to 7 SDRAM clocks. The default
300 million clocks cover about 2.8 seconds of console time. A run with
no completed DMA writes fails the coverage check. For each cartridge
or work RAM sample, the monitor records the source word when the VDP
input latch opens. It counts an initial bus mismatch in `early_misses`
and checks the stored word after the selected FIFO write enable drops.
A FIFO mismatch fails the test. The `deferred` count records early
refresh reservations yielded to pending requests during DMA. A nonzero
count alone says nothing about data integrity. These simulations do
not include routed FPGA delays.
