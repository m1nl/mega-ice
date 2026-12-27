// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// Integrate the multiplexed FM DAC and PSG, then optionally filter each scan.
// The serial arithmetic uses 32 clocks per channel, least significant bit first.
module md_audio #(
    parameter integer AUDIO_BITS = 18
) (
    input  wire                         clk,
    input  wire                         running,
    input  wire signed [AUDIO_BITS-1:0] left,
    input  wire signed [AUDIO_BITS-1:0] right,
    output reg         [          31:0] pcm = 0,
    output reg                          pcm_toggle = 0
);
  // One complete scan is 24 slots of 84 clocks. Divide by 1024, retaining
  // the extra sign and magnitude bits until after both filters.
  localparam integer ACC_BITS = AUDIO_BITS + 11;
  reg [10:0] scan = 2015;
  reg signed [ACC_BITS-1:0] acc_l = 0, acc_r = 0;
  always @(posedge clk) begin
    if (scan == 2015) begin
      scan  <= 0;
      acc_l <= left;
      acc_r <= right;
    end else begin
      scan  <= scan + 1'b1;
      acc_l <= acc_l + left;
      acc_r <= acc_r + right;
    end
  end

  function automatic [15:0] clamp(input signed [27:0] value);
    if (value[27:15] != {13{value[27]}}) clamp = value[27] ? 16'h8000 : 16'h7fff;
    else clamp = value[15:0];
  endfunction

`ifdef MD_NO_AUDIO_FILTER
  // Publish the saturated scan directly, with the original toggle timing.
  always @(posedge clk) begin
    if (scan == 2015) begin
      pcm        <= running ? {clamp($signed(acc_l[ACC_BITS-1:10])), clamp($signed(acc_r[ACC_BITS-1:10]))} : 0;
      pcm_toggle <= ~pcm_toggle;
    end
  end
`else
  reg signed [AUDIO_BITS:0] sample_l = 0, sample_r = 0;
  // Discard any partial scan across a stop or restart. The first muted
  // pass clocks 64 zeros through each history, including any uninitialized RAM.
  reg complete = 0, filter_run = 0;
  always @(posedge clk) begin
    if (scan == 2015) begin
      filter_run <= complete && running;
      complete   <= running;
      sample_l   <= acc_l[ACC_BITS-1:10];
      sample_r   <= acc_r[ACC_BITS-1:10];
    end else begin
      if (!running) complete <= 0;
      if (scan < 32) sample_l <= sample_l >>> 1;
      if (scan >= 32 && scan < 64) sample_r <= sample_r >>> 1;
    end
  end

  // Each pair of 32-bit states rotates through the same arithmetic, L then R.
  // ac = x - (dc >>> 10), dc += ac. Hold the sign once tap 10 reaches bit 31.
  // The first 16 bits expose both DC taps. Each RAM column delays another
  // 16 bits. Read each row before replacing it on the same rising edge.
  reg  [15:0] dc = 0;
  reg  [ 2:0] dc_history                     [0:15]  /* synthesis syn_ramstyle="distributed" */;
  wire [ 2:0] dc_row = dc_history[scan[3:0]];
  reg dc_sign = 0, dc_borrow = 0, dc_carry = 0;
  wire [4:0] bit_idx = scan[4:0];
  wire       x = scan[5] ? sample_r[0] : sample_l[0];
  wire       estimate = bit_idx < 22 ? dc[10] : dc_sign;
  wire [1:0] ac = x - estimate - dc_borrow;
  wire [1:0] dc_sum = dc[0] + ac[0] + dc_carry;
  reg ac_bit = 0, ac_valid = 0;
  reg [4:0] ac_idx = 0;
  always @(posedge clk) begin
    ac_valid <= scan < 64;
    ac_idx   <= bit_idx;
    ac_bit   <= ac[0];
    if (scan < 64) begin
      if (bit_idx == 21) dc_sign <= dc[10];
      dc_borrow             <= bit_idx != 31 && ac[1];
      dc_carry              <= bit_idx != 31 && dc_sum[1];
      dc                    <= {dc_row[0], dc[15:1]};
      dc_history[scan[3:0]] <= {filter_run && dc_sum[0], dc_row[2:1]};
    end
  end

  // diff = ac - (lp >>> 4), lp += diff + (diff << 2). Two delay bits
  // implement the shift. Clear both carries and the delay between channels.
  // LP bits 0..3 hold the fractional part, bits 4..35 are two RAM
  // columns, and bits 36..63 hold the newest integer for saturation.
  reg        [ 3:0] lp = 0;
  reg        [ 1:0] lp_history                       [0:15]  /* synthesis syn_ramstyle="distributed" */;
  wire       [ 1:0] lp_row = lp_history[ac_idx[3:0]];
  reg signed [27:0] filtered = 0;
  reg lp_sign = 0, lp_borrow = 0, lp_carry = 0, step_carry = 0;
  reg  [1:0] delay_bits = 0;
  wire       feedback = ac_idx < 28 ? lp_row[0] : lp_sign;
  wire [1:0] diff = ac_bit - feedback - lp_borrow;
  wire [1:0] step = diff[0] + delay_bits[1] + step_carry;
  wire [1:0] lp_sum = lp[0] + step[0] + lp_carry;
  always @(posedge clk) begin
    if (ac_valid) begin
      if (ac_idx == 27) lp_sign <= lp_row[0];
      lp_borrow               <= ac_idx != 31 && diff[1];
      step_carry              <= ac_idx != 31 && step[1];
      lp_carry                <= ac_idx != 31 && lp_sum[1];
      delay_bits              <= ac_idx == 31 ? 0 : {delay_bits[0], diff[0]};
      lp                      <= {lp_row[0], lp[3:1]};
      lp_history[ac_idx[3:0]] <= {filtered[0], lp_row[1]};
      filtered                <= {filter_run && lp_sum[0], filtered[27:1]};
    end
  end

  // The upper word holds each newly completed channel for one clock.
  // Share the clamp and publish the pair only when R is ready.
  always @(posedge clk) begin
    if (scan == 33 || scan == 65) pcm <= {pcm[15:0], clamp(filtered)};
    if (scan == 65) pcm_toggle <= ~pcm_toggle;
  end
`endif
endmodule
// @formatter: verible
