# Synplify escapes brackets and the dot inside each generated l1[i].sr name.
# YM3438 v2 and the delay head update on c2. The selected v1 registers
# capture on c1 with at least one intervening tick. Keep the prescaler at 1x.
set_multicycle_path -from [get_cells {chip.board.ym.fm.eg.eg_level_sr1.head[*]}] -to [get_cells {chip.board.ym.fm.eg.rate_nz_sr.v1[*]}] 2
set_multicycle_path -from [get_cells {chip.board.ym.fm.fsm.cnt_high.mem.l1*sr.v2[*]}] -to [get_cells {chip.board.ym.fm.ch.ch_accm_sr.l1*sr.v1[*]}] 2
set_multicycle_path -from [get_cells {chip.board.ym.fm.fsm.cnt_high.mem.l1*sr.v2[*]}] -to [get_cells {chip.board.ym.fm.eg.rate_nz_sr.v1[*]}] 2
set_multicycle_path -from [get_cells {chip.board.ym.fm.fsm.cnt_high.mem.l1*sr.v2[*]}] -to [get_cells {chip.board.ym.fm.op.op_sum_sr.l1*sr.v1[*]}] 2
set_multicycle_path -from [get_cells {chip.board.ym.fm.fsm.cnt_low.mem.l1*sr.v2[*]}] -to [get_cells {chip.board.ym.fm.ch.ch_accm_sr.l1*sr.v1[*]}] 2
set_multicycle_path -from [get_cells {chip.board.ym.fm.fsm.cnt_low.mem.l1*sr.v2[*]}] -to [get_cells {chip.board.ym.fm.eg.rate_nz_sr.v1[*]}] 2
set_multicycle_path -from [get_cells {chip.board.ym.fm.fsm.cnt_low.mem.l1*sr.v2[*]}] -to [get_cells {chip.board.ym.fm.op.op_sum_sr.l1*sr.v1[*]}] 2
set_multicycle_path -from [get_cells {chip.board.ym.fm.op.pow_index_0_sr.v2[*]}] -to [get_cells {chip.board.ym.fm.op.op_value_sr.l1*sr.v1[*]}] 2
set_multicycle_path -from [get_cells {chip.board.ym.fm.op.pow_lut_sr.l1*sr.v2[*]}] -to [get_cells {chip.board.ym.fm.op.op_value_sr.l1*sr.v1[*]}] 2
set_multicycle_path -from [get_cells {chip.board.ym.fm.reg_ctrl.reg_connect.s_5.l1*sr.v2[*]}] -to [get_cells {chip.board.ym.fm.ch.ch_accm_sr.l1*sr.v1[*]}] 2
