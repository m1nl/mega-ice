# Synplify sees RTL hierarchy. Both endpoints in each group are phase
# enabled. Leave the enables themselves and every bus crossing at 1x.
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alub*}] -to [get_cells {chip.board.m68k.excUnit.alu.pswCcr*}] 2
# T4 launches oper. T1 and T2 precede the next T3 flag capture.
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alu.oper[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.pswCcr*}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alu.oper[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.ccrCore*}] 2
# Both endpoints update at T1, separated by T2, T3 and T4.
set_multicycle_path -from [get_cells {chip.board.m68k.Ir[*]}] -to [get_cells {chip.board.m68k.microAddr*}] 3
set_multicycle_path -from [get_cells {chip.board.m68k.Ir[*]}] -to [get_cells {chip.board.m68k.nanoAddr*}] 3
# Ird and the microcode addresses update on T1.
# Diamond maps the upper nanoAddr bits to microToNanoAddr/orgBase*_dreg.
set_multicycle_path -from [get_cells {chip.board.m68k.Ird[*]}] -to [get_cells {chip.board.m68k.microAddr[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.Ird[*]}] -to [get_cells {chip.board.m68k.nanoAddr[*]}] 2
# Ird launches at T1. T2 and T3 precede T4 register selection.
set_multicycle_path -from [get_cells {chip.board.m68k.Ird[*]}] -to [get_cells {chip.board.m68k.excUnit.actualRx[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.Ird[*]}] -to [get_cells {chip.board.m68k.excUnit.byteNotSpAlign}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.Ird[*]}] -to [get_cells {chip.board.m68k.excUnit.rxIsAreg}] 2
# The T3 flags and address result reach the next T1 after T4.
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alu.pswCcr[*]}] -to [get_cells {chip.board.m68k.microAddr[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alu.pswCcr[*]}] -to [get_cells {chip.board.m68k.nanoAddr[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.auReg[*]}] -to [get_cells {chip.board.m68k.microAddr[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.auReg[*]}] -to [get_cells {chip.board.m68k.nanoAddr[*]}] 2
# ALU feedback and flag captures only sample on T3.
# nanoLatch loads or clears on Phi1, which cannot leave the sequencer in T2
# for a T3 capture on the next clock. External reset forces T0.
set_multicycle_path -from [get_cells {chip.board.m68k.nanoLatch[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.pswCcr[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.nanoLatch[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.ccrCore[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alu.ccrCore[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.ccrCore[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alu.ccrCore[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.pswCcr[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alu.pswCcr[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.ccrCore[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alu.pswCcr[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.pswCcr[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alu.row[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.ccrCore[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alu.row[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.pswCcr[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alub[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.aluLatch[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alub[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.ccrCore[*]}] 2
# T4 selects reach the T2 bus registers after T1. Exclude the T1 pre-bus captures.
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.rxIsAreg}] -to [get_cells {chip.board.m68k.excUnit.Abd[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.rxIsAreg}] -to [get_cells {chip.board.m68k.excUnit.Dbd[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.ryIsAreg}] -to [get_cells {chip.board.m68k.excUnit.Abd[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.ryIsAreg}] -to [get_cells {chip.board.m68k.excUnit.Dbd[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.nDecoder.Nanod.ablAbd}] -to [get_cells {chip.board.m68k.excUnit.Abd[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.nDecoder.Nanod.rxl2ab}] -to [get_cells {chip.board.m68k.excUnit.Abd[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.nDecoder.Nanod.ryl2ab}] -to [get_cells {chip.board.m68k.excUnit.Abd[*]}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.nDecoder.Nanod.ryl2db}] -to [get_cells {chip.board.m68k.excUnit.Dbd[*]}] 2
# The T4 operation code reaches the T3 ALU latch after T1 and T2.
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.alu.oper[*]}] -to [get_cells {chip.board.m68k.excUnit.alu.aluLatch[*]}] 2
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
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.prev}] 3
set_multicycle_path -from [get_cells {chip.initializing}] -to [get_cells {chip.writing}] 3
