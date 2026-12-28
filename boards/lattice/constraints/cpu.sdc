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
set_multicycle_path -from [remove_from_collection $t80_state $t80_nmi] -to $t80_state 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.IR[*]}] -to [get_cells {chip.board.z80.RD_n chip.board.z80.MREQ_n}] 2
# Three guarded clocks after chipset release. Keep reset assertion,
# memory_hold, bus sources and all other destinations at one clock.
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.req}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.req_addr[*]}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.req_bank[*]}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.req_we[*]}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.last_access_valid}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.prev_write}] 3
