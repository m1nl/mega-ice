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
