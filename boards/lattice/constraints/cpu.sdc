# Synplify wildcards stop at instance boundaries. Keep the register file
# and ROMs separate. A 2x rule would mask overlapping 3x rules here.
set cpu_regs [get_cells {chip.board.m68k.* chip.board.m68k.busArbiter.* chip.board.m68k.busControl.* \
                         chip.board.m68k.sequencer.* chip.board.m68k.nDecoder.* chip.board.m68k.excUnit.* \
                         chip.board.m68k.excUnit.alu.* chip.board.m68k.excUnit.dataIo.*}]
set cpu_ir [get_cells {chip.board.m68k.Ir[*]}]
set cpu_addr [get_cells {chip.board.m68k.microAddr* chip.board.m68k.nanoAddr*}]
set_multicycle_path -from [remove_from_collection $cpu_regs $cpu_ir] -to $cpu_regs 2
set_multicycle_path -from $cpu_ir -to [remove_from_collection $cpu_regs $cpu_addr] 2
set_multicycle_path -from $cpu_ir -to $cpu_addr 3
# Include the nested register file. Keep full-rate NMI launches at 1x.
set t80_state [get_cells {chip.board.z80.u0.* chip.board.z80.u0.Regs.Regs*}]
set t80_nmi [get_cells {chip.board.z80.u0.NMI_s chip.board.z80.u0.oldnmi_n}]
set t80_cen [remove_from_collection $t80_state $t80_nmi]
set t80_io [get_cells {chip.board.z80.u0.IO_Operand[*]}]
# IO_Operand feeds C, H and P/V. Name C and H explicitly so Synplify
# keeps the 3x rule off P/V, which has two enables from M2 T2 to M3 T1.
set_multicycle_path -from [remove_from_collection $t80_cen $t80_io] -to $t80_state 3
set_multicycle_path -from $t80_io -to [get_cells {chip.board.z80.u0.F[0] chip.board.z80.u0.F[4]}] 3
set_multicycle_path -from $t80_io -to [get_cells {chip.board.z80.u0.F[2]}] 6
set_multicycle_path -from [get_cells {chip.board.z80.u0.IR[*]}] -to [get_cells {chip.board.z80.RD_n chip.board.z80.MREQ_n}] 2
# The request interface stays in reset for three clocks after chipset release.
# Keep memory_hold and the live bus sources at one clock.
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.req}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.req_addr[*]}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.req_bank[*]}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.req_we[*]}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.last_access_valid}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.prev_write}] 3
# The arbiter holds the 68000 in reset across chipset release.
# Assume no consumer needs the VD value retained across reset.
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.board.VD[*]}] 2
