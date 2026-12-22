// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

module md_video (
    input  wire        clk,
    input  wire        hclk,
    input  wire        hclk5,
    input  wire        reset,
    input  wire        running,
    input  wire        pixel,
    input  wire [23:0] rgb,
    input  wire        hsync,
    input  wire        vsync,
    input  wire        de,
    input  wire        h40,
    input  wire [15:0] left,
    input  wire [15:0] right,
    output wire        audio_ce,
    input  wire        overlay,
    output wire [ 7:0] osd_x,
    output wire [ 7:0] osd_y,
    input  wire [14:0] osd_color,
    output wire [ 2:0] tmds,
    output wire        tmds_clk
);
  // ---------------------------------------------------------------------------
  // VDP line capture
  // ---------------------------------------------------------------------------
  // 720 output lines take 240 source line periods. The writer starts
  // one row ahead and gains another 16 rows while displaying 224 rows.
  // Use 320-word strides in an 8192-word ring, including in H32 mode.
  reg [14:0] lines                [0:8191]  /* synthesis syn_ramstyle="block_ram" */;
  reg [12:0] write_addr = 0;
  reg [ 6:0] write_row_base64 = 0;
  reg [ 8:0] source_line = 0;
  reg pix_q = 0, hs_q = 0;
  reg  capture = 0;
  reg  frame_toggle = 0;
  wire start_line = hsync && !hs_q;
  always @(posedge clk) begin
    pix_q <= pixel;
    hs_q  <= hsync;
    if (!vsync || !running) source_line <= 0;
    else if (start_line) begin
      source_line <= source_line + 1'b1;
      if (source_line == 28) frame_toggle <= ~frame_toggle;
    end
    if (start_line) begin
      // Row 28 is the first visible NTSC line. Prepare its base one line
      // early. Advance by five 64-word units even for short H32 lines.
      write_row_base64 <= source_line == 26 ? 0 : write_row_base64 + 7'd5;
      write_addr       <= {write_row_base64, 6'b0};
      capture          <= source_line >= 27 && source_line < 251;
    end else if (de && pixel && !pix_q && capture) begin
      lines[write_addr] <= {rgb[23:19], rgb[15:11], rgb[7:3]};
      write_addr        <= write_addr + 1'b1;
    end
  end

  // ---------------------------------------------------------------------------
  // Nearest-neighbor scaling and menu overlay
  // ---------------------------------------------------------------------------
  // Hold H32/H40 for the entire output frame. The fractional accumulators
  // advance the source position on overflow without a divider.
  wire [10:0] cx;
  wire [ 9:0] cy;
  reg  [ 2:0] sync_frame = 0;
  reg [1:0] sync_wide = 0, sync_osd = 0, sync_run = 0;
  reg         frame_h40 = 0;
  wire        restart = sync_frame[2] != sync_frame[1];
  reg  [12:0] read_addr = 0;
  reg  [ 6:0] read_row_base64 = 0;
  reg  [ 3:0] scale_x_frac = 0;
  reg  [ 5:0] scale_y_frac = 0;
  reg  [ 7:0] menu_line = 0;
  reg  [ 1:0] menu_suby = 0;
  reg  [14:0] pixel_rgb555;
  reg  [23:0] hdmi_rgb;
  reg         game_area = 0;
  reg  [ 1:0] menu_area = 0;
  wire [10:0] menu_x = cx - 11'd128;
  assign osd_x = menu_x[9:2];
  assign osd_y = menu_line;
  always @(posedge hclk) begin
    sync_frame <= {sync_frame[1:0], frame_toggle};
    sync_wide  <= {sync_wide[0], h40};
    sync_osd   <= {sync_osd[0], overlay};
    sync_run   <= {sync_run[0], running};
    if (restart) frame_h40 <= sync_wide[1];
    // Keep the SERV text display at its original 4x3 integer scale.
    if (cy < 24 || restart || reset) begin
      menu_line <= 0;
      menu_suby <= 0;
    end else if (cx == 1595) begin
      menu_suby <= menu_suby == 2 ? 0 : menu_suby + 1'b1;
      if (menu_suby == 2) menu_line <= menu_line + 1'b1;
    end
    // Vertical step 224/720 = 14/45. At 31 or above, adding 14 wraps
    // the fraction and advances the read base by one 320-word stride.
    if (cy >= 720 || restart || reset) begin
      read_row_base64 <= 0;
      scale_y_frac    <= 0;
    end else if (cx == 1595) begin
      if (scale_y_frac >= 31) begin
        read_row_base64 <= read_row_base64 + 7'd5;
        scale_y_frac    <= scale_y_frac - 6'd31;
      end else scale_y_frac <= scale_y_frac + 6'd14;
    end
    // Horizontal step is 5/15 for H40 and 4/15 for H32. Fetch two pixels early
    // for the synchronous EBR read and the registered RGB output.
    if (cx < 158) begin
      read_addr    <= {read_row_base64, 6'b0};
      scale_x_frac <= 0;
    end else if (scale_x_frac >= (frame_h40 ? 10 : 11)) begin
      scale_x_frac <= scale_x_frac - (frame_h40 ? 4'd10 : 4'd11);
      read_addr    <= read_addr + 1'b1;
    end else scale_x_frac <= scale_x_frac + (frame_h40 ? 4'd5 : 4'd4);
    pixel_rgb555 <= lines[read_addr];
    game_area    <= sync_run[1] && cx >= 158 && cx < 1118 && cy < 720;
    menu_area    <= {menu_area[0], cx >= 128 && cx < 1152 && cy >= 24 && cy < 696};
    if (sync_osd[1])
      hdmi_rgb <= menu_area[1] ? {osd_color[4:0], 3'b0, osd_color[9:5], 3'b0, osd_color[14:10], 3'b0} : 0;
    else hdmi_rgb <= game_area ? {pixel_rgb555[14:10], 3'b0, pixel_rgb555[9:5], 3'b0, pixel_rgb555[4:0], 3'b0} : 0;
  end

  // ---------------------------------------------------------------------------
  // Stereo DAC integration and sample transfer
  // ---------------------------------------------------------------------------
  // One complete YM3438 scan is 24 slots of 84 clocks. Partial scans
  // modulate the channel weights as the window moves across the DAC.
  // Divide by 1024 for +6 dB over the original /2048. Clamp the
  // 17-bit result when its top two bits disagree.
  function automatic [15:0] pcm_sample(input signed [26:0] acc);
    pcm_sample = (acc[26] != acc[25]) ? (acc[26] ? 16'h8000 : 16'h7fff) : acc[25:10];
  endfunction

  reg [10:0] dac_scan_count = 2015;
  reg signed [26:0] acc_l = 0, acc_r = 0;
  reg [31:0] pcm = 0;
  reg        pcm_toggle = 0;
  always @(posedge clk) begin
    if (dac_scan_count == 2015) begin
      dac_scan_count <= 0;
      pcm            <= running ? {pcm_sample(acc_l), pcm_sample(acc_r)} : 0;
      acc_l          <= $signed(left);
      acc_r          <= $signed(right);
      pcm_toggle     <= ~pcm_toggle;
    end else begin
      dac_scan_count <= dac_scan_count + 1'b1;
      acc_l          <= acc_l + $signed(left);
      acc_r          <= acc_r + $signed(right);
    end
  end

  // Each completed scan toggles a flag. The stereo word stays stable
  // while the flag crosses into hclk. The 48 kHz NCO samples the latest pair.
  reg  [ 2:0] sync_pcm = 0;
  reg  [31:0] pcm_hclk = 0;
  reg  [23:0] audio_nco_phase = 0;
  wire        clk_audio = audio_nco_phase[23]  /* synthesis syn_keep=1 */;
  reg  [15:0] samples                                                     [1:0];
  assign audio_ce = sync_pcm[2] ^ sync_pcm[1];
  always @(posedge hclk) begin
    sync_pcm <= {sync_pcm[1:0], pcm_toggle};
    if (audio_ce) pcm_hclk <= pcm;
    audio_nco_phase <= audio_nco_phase + 24'd10714;
    if (audio_nco_phase[23:14] == 10'b1000000000) begin
      samples[0] <= pcm_hclk[31:16];
      samples[1] <= pcm_hclk[15:0];
    end
  end
  hdmi #(
      .VIDEO_ID_CODE(4),
      .VIDEO_REFRESH_RATE(60.0),
      .AUDIO_RATE(48000),
      .AUDIO_BIT_WIDTH(16)
  ) encoder (
      .clk_pixel_x5     (hclk5),
      .clk_pixel        (hclk),
      .clk_audio        (clk_audio),
      .reset            (reset),
      .resync           (restart),
      .rgb              (hdmi_rgb),
      .audio_sample_word(samples),
      .tmds             (tmds),
      .tmds_clock       (tmds_clk),
      .cx               (cx),
      .cy               (cy)
  );
endmodule
// @formatter: verible
