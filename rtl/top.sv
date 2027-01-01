// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

module top (
    input  wire        sys_clk,
    input  wire        s0_n,
    input  wire        s1_n,
    inout  wire        programn_v13,
    inout  wire        programn_v14,
    output wire        UART_TXD,
    output wire [ 4:0] led,
    output wire        sd_clk,
    inout  wire        sd_cmd,
    input  wire        sd_dat0,
    output wire        sd_dat1,
    output wire        sd_dat2,
    output wire        sd_dat3,
    output wire        flash_spi_cs_n,
    input  wire        flash_spi_miso,
    output wire        flash_spi_mosi,
    output wire        flash_spi_wp_n,
    output wire        flash_spi_hold_n,
    input  wire        flash_spi_clk_ts,
    inout  wire [ 1:0] usb_dp,
    inout  wire [ 1:0] usb_dn,
    output wire [ 1:0] usb_pull_dp,
    output wire [ 1:0] usb_pull_dn,
    output wire [ 2:0] tmds_d_p,
    output wire        tmds_clk_p,
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_wen_n,
    output wire [12:0] O_sdram_addr,
    output wire [ 1:0] O_sdram_ba,
    output wire [ 1:0] O_sdram_dqm,
    inout  wire [15:0] IO_sdram_dq
);
  // ---------------------------------------------------------------------------
  // Board clocks and reset sequencing
  // ---------------------------------------------------------------------------
  // LPF OPENDRAIN releases both PROGRAMN pins when the SERV request is low.
  wire reboot_request;
  assign programn_v13 = ~reboot_request;
  assign programn_v14 = ~reboot_request;

  // PLL1 supplies USB and SERV plus the reference for PLL2.
  // PLL2 supplies the console, SDRAM and HDMI clocks.
  wire mclk, uclk, fclk, hclk, hclk5, refclk, lock1, lock2;
  ecp5_pll pll1 (
      .clkin  (sys_clk),
      .clkout0(uclk),
      .clkout1(mclk),
      .clkout2(refclk),
      .locked (lock1)
  );
  md_pll pll2 (
      .refclk(refclk),
      .hclk5 (hclk5),
      .hclk  (hclk),
      .fclk  (fclk),
      .locked(lock2)
  );
  // The SDRAM samples commands on the falling edge of fclk.
  ODDRX1F ddr (
      .D0  (1'b0),
      .D1  (1'b1),
      .Q   (O_sdram_clk),
      .SCLK(fclk),
      .RST (1'b0)
  );
  wire sdram_ready, run;
  wire rst_sdram_n, rst_fclk_n, rst_mclk_n, rst_hclk_n, rst_uclk_n, serv_reset;
  wire flash_reset, flash_loaded;
  rst_sync resets (
      .clk_fclk   (fclk),
      .clk_mclk   (mclk),
      .clk_hclk   (hclk),
      .clk_uclk   (uclk),
      .pll1_lock  (lock1),
      .pll2_lock  (lock2),
      .sdram_ready(sdram_ready),
      .rst_sdram_n(rst_sdram_n),
      .rst_fclk_n (rst_fclk_n),
      .rst_mclk_n (rst_mclk_n),
      .rst_hclk_n (rst_hclk_n),
      .rst_uclk_n (rst_uclk_n)
  );
  (* ASYNC_REG="TRUE" *)reg  [1:0] run_sync = 0;
  // SERV commits these while the console is in reset and holds them
  // throughout execution. Only run needs synchronization here.
  wire       fm_port0;
  wire       no_sram;
  wire [6:0] rom_mask;
  always @(posedge fclk)
    if (!rst_fclk_n) run_sync <= 0;
    else run_sync <= {run_sync[0], run};
  wire running = run_sync[1];
  wire loading;

  // ---------------------------------------------------------------------------
  // USB gamepads and status LEDs
  // ---------------------------------------------------------------------------
  // Dim all five LEDs to 25% duty cycle.
  wire [1:0] connected, report_type;
  wire full_report, report_port;
  wire       audio_ce;
  reg  [1:0] pad_seen = 0;
  reg  [1:0] led_pwm = 0;
  always @(posedge hclk) if (audio_ce) led_pwm <= led_pwm + 1'b1;
  assign led = {pad_seen[1], pad_seen[0], running, loading, sdram_ready} & {5{led_pwm == 0}};

  wire [1:0] usb_oe, usb_dp_out, usb_dm_out;
  wire [1:0] game_left, game_right, game_up, game_down;
  wire [1:0] game_a, game_b, game_x, game_y, game_select, game_start;
  wire [7:0] game_extra;
  // Check for release in the USB clock domain, where each report updates together.
  wire       overlay;
  (* ASYNC_REG="TRUE" *)reg  [1:0] osd_sync;
  always @(posedge uclk)
    if (!rst_uclk_n) osd_sync <= 2'b11;
    else osd_sync <= {osd_sync[0], overlay};

  // Both consumers sample the USB host's latched button levels asynchronously.
  wire [23:0] menu_buttons, pad_buttons;
  assign usb_pull_dp = 0;
  assign usb_pull_dn = 0;
  usb_hid_host #(
      .PORTS(2),
      .FULL_SPEED(1),
      .KEYBOARD_SUPPORT(0),
      .MOUSE_SUPPORT(0),
      .GAME_SUPPORT(1),
      .SWAP_AB_XY(0),
      .MEMORY_FILE("usb_hid_host_rom.mem")
  ) usb (
      .clk           (uclk),
      .reset         (!rst_uclk_n),
      .usb_dp_i      (usb_dp),
      .usb_dm_i      (usb_dn),
      .usb_dp_o      (usb_dp_out),
      .usb_dm_o      (usb_dm_out),
      .usb_oe        (usb_oe),
      .port_connected(connected),
      .full_report   (full_report),
      .report_port   (report_port),
      .typ           (report_type),
      .game_l        (game_left),
      .game_r        (game_right),
      .game_u        (game_up),
      .game_d        (game_down),
      .game_a        (game_a),
      .game_b        (game_b),
      .game_x        (game_x),
      .game_y        (game_y),
      .game_sel      (game_select),
      .game_sta      (game_start),
      .game_extra    (game_extra),
      .rom_b_clk     (1'b0),
      .rom_b_en      (1'b0),
      .rom_b_we      (1'b0),
      .rom_b_addr    (11'b0),
      .rom_b_din     (8'b0)
  );
  for (genvar p = 0; p < 2; p = p + 1) begin : ports
    assign usb_dp[p] = usb_oe[p] ? usb_dp_out[p] : 1'bz;
    assign usb_dn[p] = usb_oe[p] ? usb_dm_out[p] : 1'bz;
    // Enumeration alone also succeeds for non-gamepad USB devices.
    always @(posedge uclk)
      if (!rst_uclk_n || !connected[p]) pad_seen[p] <= 0;
      else if (full_report && report_port == p && report_type == 2'b11) pad_seen[p] <= 1;
    // Match SNESTang on IcePi. USB port 1 is player 1 in the menu and game.
    wire c = |game_extra[4*p+:2];  // RT (M30 C) or R
    wire z = |game_extra[4*p+2+:2];  // LT (M30 Z) or L
    // SERV order follows the USB host button labels.
    assign menu_buttons[12*(1-p)+:12] = {
      c,
      z,
      game_x[p],
      game_a[p],
      game_right[p],
      game_left[p],
      game_down[p],
      game_up[p],
      game_start[p],
      game_select[p],
      game_y[p],
      game_b[p]
    };
    // MiSTer order: Z Y X Mode Start C B A Up Down Left Right.
    wire [11:0] keys = {
      z,
      game_y[p],
      game_x[p],
      game_select[p],
      game_start[p],
      c,
      game_b[p],
      game_a[p],
      game_up[p],
      game_down[p],
      game_left[p],
      game_right[p]
    };
    // Keep polling both pads. Each player resumes after releasing all controls.
    reg masked;
    always @(posedge uclk)
      if (!rst_uclk_n || osd_sync[1]) masked <= 1;
      else if (keys == 0) masked <= 0;
    assign pad_buttons[12*(1-p)+:12] = masked ? 12'b0 : keys;
  end

  // ---------------------------------------------------------------------------
  // SERV firmware, menu and cartridge loading
  // ---------------------------------------------------------------------------
  wire flash_clk, abort_load;
  wire rv_valid, rv_ready;
  wire [7:0] osd_x, osd_y;
  wire [14:0] osd_color;
  wire [23:0] rv_addr;
  wire [31:0] rv_wdata, rv_q;
  wire [3:0] rv_we;
  iosys_serv #(
      .CORE_ID(4),
      .COLOR_LOGO(15'b11111_11001_01011),  // Ice blue, BGR555
      .FREQ(21428571)
  ) iosys (
      .clk             (mclk),
      .hclk            (hclk),
      .resetn          (!serv_reset),
      .flash_resetn    (!flash_reset),
      .hresetn         (rst_hclk_n),
      .overlay         (overlay),
      .overlay_x       (osd_x),
      .overlay_y       (osd_y),
      .overlay_color   (osd_color),
      .joy1            (menu_buttons[11:0]),
      .joy2            (menu_buttons[23:12]),
      .reboot_request  (reboot_request),
      .rom_loading     (loading),
      .abort_load      (abort_load),
      .fm_port0        (fm_port0),
      .no_sram         (no_sram),
      .rom_mask        (rom_mask),
      .rv_valid        (rv_valid),
      .rv_ready        (rv_ready),
      .rv_addr         (rv_addr),
      .rv_wdata        (rv_wdata),
      .rv_wstrb        (rv_we),
      .rv_rdata        (rv_q),
      .flash_loaded    (flash_loaded),
      .flash_spi_cs_n  (flash_spi_cs_n),
      .flash_spi_miso  (flash_spi_miso),
      .flash_spi_mosi  (flash_spi_mosi),
      .flash_spi_clk   (flash_clk),
      .flash_spi_wp_n  (flash_spi_wp_n),
      .flash_spi_hold_n(flash_spi_hold_n),
      .uart_tx         (UART_TXD),
      .uart_rx         (1'b1),
      .sd_clk          (sd_clk),
      .sd_cmd          (sd_cmd),
      .sd_dat0         (sd_dat0),
      .sd_dat1         (sd_dat1),
      .sd_dat2         (sd_dat2),
      .sd_dat3         (sd_dat3)
  );
  USRMCLK flash (
      .USRMCLKI (flash_clk),
      .USRMCLKTS(flash_spi_clk_ts)
  )  /* synthesis syn_noprune=1 */;

  // ---------------------------------------------------------------------------
  // Shared SDRAM
  // ---------------------------------------------------------------------------
  // The host exchanges toggles across mclk and fclk. The console runs
  // on fclk and holds its request until the one-cycle completion pulse.
  wire host_req, host_ack;
  wire game_req_sram, game_req, game_done;
  wire [23:0] host_addr;
  wire [22:0] game_addr;
  wire [31:0] host_data, host_q;
  wire [3:0] host_we;
  wire [15:0] game_wdata, game_rdata;
  wire [1:0] game_we;
  md_host host (
      .clk         (mclk),
      .reset       (!rst_mclk_n),
      .s0_n        (s0_n),
      .s1_n        (s1_n),
      .flash_loaded(flash_loaded),
      .flash_reset (flash_reset),
      .serv_reset  (serv_reset),
      .loading     (loading),
      .abort_load  (abort_load),
      .run         (run),
      .rv_valid    (rv_valid),
      .rv_addr     (rv_addr),
      .rv_data     (rv_wdata),
      .rv_we       (rv_we),
      .rv_ready    (rv_ready),
      .rv_q        (rv_q),
      .req         (host_req),
      .addr        (host_addr),
      .data        (host_data),
      .we          (host_we),
      .ack         (host_ack),
      .q           (host_q)
  );
  md_sdram ram (
      .clk      (fclk),
      .reset    (!rst_sdram_n),
      .ready    (sdram_ready),
      .req_sram (game_req_sram),
      .req      (game_req),
      .addr     (game_addr),
      .wdata    (game_wdata),
      .we       (game_we),
      .done     (game_done),
      .rdata    (game_rdata),
      .host_req (host_req),
      .host_addr(host_addr),
      .host_data(host_data),
      .host_we  (host_we),
      .host_ack (host_ack),
      .host_q   (host_q),
      .dq       (IO_sdram_dq),
      .a        (O_sdram_addr),
      .ba       (O_sdram_ba),
      .dqm      (O_sdram_dqm),
      .cs_n     (O_sdram_cs_n),
      .ras_n    (O_sdram_ras_n),
      .cas_n    (O_sdram_cas_n),
      .we_n     (O_sdram_wen_n),
      .cke      (O_sdram_cke)
  );

  // ---------------------------------------------------------------------------
  // Mega Drive and video output
  // ---------------------------------------------------------------------------
  wire [23:0] rgb;
  wire hs, vs, de, h40, pixel;
`ifdef MD_YM3438
  localparam bit YM3438 = 1;
`else
  localparam bit YM3438 = 0;
`endif
  localparam integer AUDIO_BITS = YM3438 ? 16 : 18;
  wire [AUDIO_BITS-1:0] left, right;
  md_chip #(
      .YM3438(YM3438)
  ) chip (
      .clk     (fclk),
      .reset   (!running),
      .fm_port0(fm_port0),
      .no_sram (no_sram),
      .rom_mask(rom_mask),
      .joy1    (pad_buttons[11:0]),
      .joy2    (pad_buttons[23:12]),
      .req_sram(game_req_sram),
      .req     (game_req),
      .mem_addr(game_addr),
      .req_data(game_wdata),
      .req_we  (game_we),
      .done    (game_done),
      .rdata   (game_rdata),
      .late    (),
      .rgb     (rgb),
      .hsync   (hs),
      .vsync   (vs),
      .active_h(de),
      .h40     (h40),
      .pixel   (pixel),
      .audio_l (left),
      .audio_r (right)
  );
  md_video #(
      .AUDIO_BITS(AUDIO_BITS)
  ) video (
      .clk      (fclk),
      .hclk     (hclk),
      .hclk5    (hclk5),
      .reset    (!rst_hclk_n),
      .running  (running),
      .pixel    (pixel),
      .rgb      (rgb),
      .hsync    (hs),
      .vsync    (vs),
      .de       (de),
      .h40      (h40),
      .left     (left),
      .right    (right),
      .audio_ce (audio_ce),
      .overlay  (overlay),
      .osd_x    (osd_x),
      .osd_y    (osd_y),
      .osd_color(osd_color),
      .tmds     (tmds_d_p),
      .tmds_clk (tmds_clk_p)
  );
endmodule
// @formatter: verible
