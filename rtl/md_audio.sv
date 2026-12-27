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

// Third-order anti-alias filter for the 53.26 kHz to 48 kHz conversion.
// Process the held stereo pair one bit at a time, 24 bits per channel.
module md_resample (
    input  wire        hclk,
    input  wire [23:0] phase,
    input  wire [31:0] pcm_hclk,
    output reg  [31:0] samples = 0
);
`ifdef MD_NO_AUDIO_RESAMPLER
  always @(posedge hclk) begin
    if (phase[23:14] == 10'b1000000000) samples <= pcm_hclk;
  end
`else
  // Each transition of phase[19] starts one of 32 updates per HDMI
  // sample. With NCO step 10714 they are 48 or 49 hclks apart. On a
  // 48-clock interval the next capture overlaps the last bit of R.
  reg        prev = 0;
  wire       tick = prev ^ phase[19];
  reg  [5:0] pos = 48;
  wire       busy = pos < 48;
  wire       right = pos >= 24;
  wire [4:0] idx = right ? pos[4:0] - 5'd24 : pos[4:0];
  wire       last = idx == 23;
  reg        publish = 0;
  reg [15:0] left_in = 0, right_in = 0;
  always @(posedge hclk) begin
    prev <= phase[19];
    if (tick) begin
      pos                 <= 0;
      publish             <= phase[23:19] == 5'd16;
      {left_in, right_in} <= pcm_hclk;
    end else if (busy) begin
      pos <= pos + 1'b1;
      if (idx >= 2) begin
        if (right) right_in <= {right_in[15], right_in[15:1]};
        else left_in <= {left_in[15], left_in[15:1]};
      end
    end
  end

  // Each tick uses the old values on the right, with arithmetic shifts.
  // a += (pcm << 2) - (a >> 4)
  // b += (a >> 4) - (c >> 4) - (b >> 4)
  // c += (b >> 4) + (b >> 5)
  // The stereo rings are 48 bits long. Keep 16 bits for direct taps,
  // then use two 16-deep RAM delays per state. Read before overwrite.
  reg [15:0] a = 0, b = 0, c = 0;
  reg     [5:0] history[0:15]  /* synthesis syn_ramstyle="distributed" */;
  integer       i;
  initial for (i = 0; i < 16; i = i + 1) history[i] = 0;
  wire [5:0] row = history[pos[3:0]];
  reg sa = 0, sb = 0, sc = 0;
  wire xa = idx < 20 ? a[4] : sa;
  wire xb = idx < 20 ? b[4] : sb;
  wire xb_half = idx < 19 ? b[5] : xb;  // xb is already the sign at bit 19.
  wire xc = idx < 20 ? c[4] : sc;
  wire x = idx >= 2 && (right ? right_in[0] : left_in[0]);

  reg ab = 0, ac = 0, bb0 = 0, bb1 = 0, bc = 0, step_carry = 0, cc = 0;
  wire [1:0] da = x - xa - ab;
  wire [1:0] sum_a = a[0] + da[0] + ac;
  wire [1:0] error = xa - xc - bb0;
  wire [1:0] db = error[0] - xb - bb1;
  wire [1:0] sum_b = b[0] + db[0] + bc;
  wire [1:0] step = xb + xb_half + step_carry;
  wire [1:0] sum_c = c[0] + step[0] + cc;
  always @(posedge hclk) begin
    if (busy) begin
      if (idx == 19) {sa, sb, sc} <= {a[4], b[4], c[4]};
      ab                <= !last && da[1];
      ac                <= !last && sum_a[1];
      bb0               <= !last && error[1];
      bb1               <= !last && db[1];
      bc                <= !last && sum_b[1];
      step_carry        <= !last && step[1];
      cc                <= !last && sum_c[1];
      a                 <= {row[0], a[15:1]};
      b                 <= {row[1], b[15:1]};
      c                 <= {row[2], c[15:1]};
      history[pos[3:0]] <= {sum_c[0], sum_b[0], sum_a[0], row[5:3]};
    end
  end

  // Emit the old value c >>> 6, saturating on overshoot. The packet
  // picker only consumes this word once, over 1500 clocks after the shift.
  reg  [15:0] word_out = 0;
  reg         guard_bit = 0;
  wire        overflow = (guard_bit != c[0]) || (word_out[15] != c[0]);
  wire [15:0] clipped = overflow ? {c[0], {15{~c[0]}}} : word_out;
  always @(posedge hclk) begin
    if (busy && publish) begin
      if (idx >= 6 && idx < 22) word_out <= {c[0], word_out[15:1]};
      if (idx == 22) guard_bit <= c[0];
      if (last) samples <= {samples[15:0], clipped};
    end
  end
`endif
endmodule
// @formatter: verible
