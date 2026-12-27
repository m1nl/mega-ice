// Independent full-word model of the serial stereo filter, including truncation.
module audio_filter_tb;
  reg clk = 0, running = 1;
  reg signed [17:0] left = 0, right = 0;
  wire [31:0] pcm;
  wire        toggle;
  md_audio dut (
      .clk       (clk),
      .running   (running),
      .left      (left),
      .right     (right),
      .pcm       (pcm),
      .pcm_toggle(toggle)
  );

  task automatic channel(input integer x, inout integer dc, inout integer lp, output reg [15:0] out);
    integer ac, y;
    begin
      ac  = x - (dc >>> 10);
      dc  = dc + ac;
      lp  = lp + 5 * (ac - (lp >>> 4));
      y   = lp >>> 4;
      out = y > 32767 ? 16'h7fff : y < -32768 ? 16'h8000 : y[15:0];
    end
  endtask

  // Check the 32x HDMI resampler independently of the scan filter.
  reg         hclk = 0;
  reg  [23:0] phase = 0;
  reg  [31:0] pair_in = 0;
  wire [31:0] pair_out;
  md_resample resample (
      .hclk    (hclk),
      .phase   (phase),
      .pcm_hclk(pair_in),
      .samples (pair_out)
  );

  task automatic update(input integer x, inout integer a, inout integer b, inout integer c, output reg [15:0] y);
    integer prev_c;
    begin
      prev_c = c;
      y      = c > 2097151 ? 16'h7fff : c < -2097152 ? 16'h8000 : c[21:6];
      c      = c + (b >>> 4) + (b >>> 5);
      b      = b + (a >>> 4) - (prev_c >>> 4) - (b >>> 4);
      a      = a + 4 * x - (a >>> 4);
    end
  endtask

  initial begin : check_resample
    automatic integer al = 0, bl = 0, cl = 0, ar = 0, br = 0, cr = 0;
    automatic reg [31:0] pending = 0, current;
    // The packet picker reads the pair prepared at the preceding rising
    // audio edge. Change inputs during both halves of serial processing.
    for (integer k = 0; k < 230000; k = k + 1) begin
      if (k % 1411 == 0) pair_in = k < 5000 ? 32'h7fff8000 : k < 180000 ? $urandom : 0;
      if (k != 0 && phase[18:0] < 10714) begin
        update($signed(pair_in[31:16]), al, bl, cl, current[31:16]);
        update($signed(pair_in[15:0]), ar, br, cr, current[15:0]);
        if (phase[23:19] == 16) begin
          if (pair_out !== pending) $fatal(1, "hclk %0d: expected %h got %h", k, pending, pair_out);
          if (k >= 220000 && pair_out !== 0) $fatal(1, "residual resampler output %h", pair_out);
          pending = current;
        end
      end
      #1 hclk = 1;
      #1 hclk = 0;
      phase = phase + 24'd10714;
    end
    $display("Stereo resampler matched full-word model");
  end

  integer i, n, dl = 0, dr = 0, ll = 0, lr = 0;
  reg [31:0] expected = 0;
  reg        last_toggle = 0;
  reg        clipped = 0;
  initial begin
    for (n = 0; n < 12800; n = n + 1) begin
      // Drive full-scale steps, unrelated samples, a brief stop, then pure DC.
      if (n < 32) begin
        left  = n < 16 ? 18'sd131071 : 18'sh20000;
        right = n < 16 ? 18'sh20000 : 18'sd131071;
      end else if (n < 512) begin
        left  = 18'($urandom);
        right = 18'($urandom);
      end else begin
        left  = 192;
        right = -4800;
      end
      for (i = 0; i < 2016; i = i + 1) begin
        running = !(n == 511 && i == 1500);
        #1 clk = 1;
        #1 clk = 0;
        if (toggle !== last_toggle) begin
          if (i != 66 || pcm !== expected) $fatal(1, "scan %0d tick %0d: expected %h got %h", n, i, expected, pcm);
          if (pcm == 32'h7fff8000) clipped = 1;
          last_toggle = toggle;
        end else if (i == 66) $fatal(1, "missing output at scan %0d", n);
      end
      if (n == 511) begin
        dl       = 0;
        dr       = 0;
        ll       = 0;
        lr       = 0;
        expected = 0;
      end else begin
        channel(($signed(left) * 2016) >>> 10, dl, ll, expected[31:16]);
        channel(($signed(right) * 2016) >>> 10, dr, lr, expected[15:0]);
      end
    end
    if (!clipped || pcm !== 0) $fatal(1, "missing saturation or residual DC: %h", pcm);
    $display("%0d stereo filter scans, signed saturation, restart and DC rejection passed", n);
    $finish;
  end
endmodule
// @formatter: verible
