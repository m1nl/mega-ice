create_clock -name sys_clk -period 20 [get_ports {sys_clk}]
create_clock -name fclk -period 9.312 [get_nets {pll2.fclk}]
create_clock -name mclk -period 46.666 [get_nets {pll1.clkout1}]
create_clock -name uclk -period 16.666 [get_nets {pll1.clkout0}]
create_clock -name hclk5 -period 2.660 [get_nets {pll2.hclk5}]
create_clock -name hclk -period 13.300 [get_nets {pll2.hclk}]
# Synplify caps long periods. Use 10 us as a conservative bound on 48 kHz.
create_clock -name clk_audio -period 10000 [get_nets {video.clk_audio}]
# The mclk/uclk exception covers iosys.overlay_buf to osd_sync[0].
# Both osd_sync stages use uclk, so their local path remains timed.
set_clock_groups -asynchronous -group [get_clocks {fclk mclk}] -group [get_clocks {uclk}] -group [get_clocks {hclk hclk5}] -group [get_clocks {clk_audio}]
# Status LEDs have no external timing requirement.
set_false_path -to [get_ports {led[*]}]
# Exclude the dimmer feedback and enable. Keep audio capture timed.
set_false_path -to [get_cells {led_pwm[*]}]
# These two USB report flags only drive the player LEDs.
set_false_path -to [get_cells {ports*pad_seen[*]}]
# S0 and S1 are asynchronous. Keep the host button synchronizer stages timed.
set_false_path -from [get_ports {s0_n}]
set_false_path -from [get_ports {s1_n}]
# The SERV mailbox uses two-stage toggle synchronizers in both directions.
# Bound payload delays independently of the phase of the two PLLs.
set_false_path -from [get_cells {host.req}] -to [get_cells {ram.sync_req[0]}]
set_false_path -from [get_cells {host.run}] -to [get_cells {run_sync[0]}]
set_false_path -from [get_cells {ram.host_ack}] -to [get_cells {host.ack_sync[0]}]
# Cartridge settings change only at commit, while the console is in reset.
set_false_path -from [get_cells {iosys.fm_port0}] -to [get_clocks {fclk}]
set_false_path -from [get_cells {iosys.no_sram}] -to [get_clocks {fclk}]
set_false_path -from [get_cells {iosys.rom_mask[*]}] -to [get_clocks {fclk}]
# SERV samples SDRAM ready across PLLs. USB and HDMI are in separate clock groups.
set_false_path -from [get_cells {ram.ready}] -to [get_cells {resets.mclk_sync[*]}]
set_max_delay 18.624 -from [get_cells {iosys.*}] -to [get_cells {ram.*}]
set_max_delay 18.624 -from [get_cells {host.*}] -to [get_cells {ram.*}]
set_max_delay 46.774 -from [get_cells {ram.host_q*}] -to [get_cells {iosys.*}]
# The SNESTang serializer acquires phase through a toggle synchronizer.
set_false_path -to [get_cells {video.encoder.serializer.pixel_toggle_sync[0]}]
set_multicycle_path 2 -setup -end -from [get_cells {video.encoder.tmds_gen*.tmds_channel.*}] -to [get_cells {video.encoder.serializer.g_ser*.shift*}]
set_multicycle_path 1 -hold -end -from [get_cells {video.encoder.tmds_gen*.tmds_channel.*}] -to [get_cells {video.encoder.serializer.g_ser*.shift*}]
