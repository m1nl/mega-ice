# fx68k RF launches one clock after T4. Only T1 samples the pre-bus registers.
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.rf.words*}] -to [get_cells {chip.board.m68k.excUnit.preAb*}] 2
set_multicycle_path -from [get_cells {chip.board.m68k.excUnit.rf.words*}] -to [get_cells {chip.board.m68k.excUnit.preDb*}] 2
