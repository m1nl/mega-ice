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
# Only CEN/ClkEn-launched T80 state with DIRSet tied low. Match whole
# register families, including bit indices and synthesis replicas.
# Never use u0/* as a source. NMI_s and oldnmi_n run at full rate.
# External NMI inputs, bus data, the wrapper and CEN stay at 1x.
# Synplify wildcards stop at hierarchy boundaries. Include Regs.Regs*
# explicitly on each side for the nested register file.
set_multicycle_path -from [get_cells {chip.board.z80.u0.A*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.B*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.F*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.Halt_FF*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.I*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.MCycle*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.NMICycle*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.No_BTR*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.PC*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.Pre*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.Q_*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.R*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.Save_ALU_r*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.SP*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.TState*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.WZ*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.XY_*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.Z16_r*}] -to [get_cells {chip.board.z80.u0.*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.Regs.Regs*}] -to [get_cells {chip.board.z80.u0.*}] 3
# ClkEn-qualified families that drive the register file.
set_multicycle_path -from [get_cells {chip.board.z80.u0.A*}] -to [get_cells {chip.board.z80.u0.Regs.Regs*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.Bus*}] -to [get_cells {chip.board.z80.u0.Regs.Regs*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.F*}] -to [get_cells {chip.board.z80.u0.Regs.Regs*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.I*}] -to [get_cells {chip.board.z80.u0.Regs.Regs*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.MCycle*}] -to [get_cells {chip.board.z80.u0.Regs.Regs*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.NMICycle*}] -to [get_cells {chip.board.z80.u0.Regs.Regs*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.R*}] -to [get_cells {chip.board.z80.u0.Regs.Regs*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.Save_ALU_r*}] -to [get_cells {chip.board.z80.u0.Regs.Regs*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.TState*}] -to [get_cells {chip.board.z80.u0.Regs.Regs*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.WZ*}] -to [get_cells {chip.board.z80.u0.Regs.Regs*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.XY_*}] -to [get_cells {chip.board.z80.u0.Regs.Regs*}] 3
set_multicycle_path -from [get_cells {chip.board.z80.u0.Regs.Regs*}] -to [get_cells {chip.board.z80.u0.Regs.Regs*}] 3
# Three guarded clocks after chipset release. Keep reset assertion,
# memory_hold, bus sources and all other destinations at one clock.
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.req}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.req_addr[*]}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.req_we[*]}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.last_access_valid}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.prev_write}] 3
