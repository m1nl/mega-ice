// Nominal 7:10 clocks. Feed a ramp with different columns, rows and
// frames so stale ring entries and errors at the window edges are visible.
module video_tb;
  reg clk = 0, hclk = 0, reset = 1;
  always #7 clk = ~clk;
  always #10 hclk = ~hclk;
  integer tick = 0, y = 0, frame = 0, checked = 0;
  wire       h40 = frame == 1;
  wire [9:0] first_pixel = h40 ? 733 : 769;
  wire [8:0] col = (tick - first_pixel) / (h40 ? 16 : 20);
  wire       pixel = (tick >= first_pixel) && ((tick - first_pixel) % (h40 ? 16 : 20) == 0);
  wire       de = tick >= first_pixel && tick < first_pixel + 5120;
  // Two independent DAC voices. With a full scan their contribution
  // must be constant even though the window starts partway into a slot.
  integer phase = 37, scans = 0;
  wire [15:0] left = phase < 336 ? 16'd12288 : 16'd0;
  wire [15:0] right = phase >= 840 && phase < 1176 ? -16'sd24576 : 16'd0;
  integer dl = 0, dr = 0, ll = 0, lr = 0;
  reg        last_tick = 0;
  reg [31:0] expected_pcm = 0;
  always @(negedge clk) begin
    phase = phase == 2015 ? 0 : phase + 1;
    if (dut.pcm_toggle != last_tick) begin
      // The first window crosses reset. Subsequent scans integrate to
      // +4032 and -8064, then decay toward zero through the DC blocker.
      if (scans > 1) begin
        ll = ll + 5 * (4032 - (dl >>> 10) - (ll >>> 4));
        lr = lr + 5 * (-8064 - (dr >>> 10) - (lr >>> 4));
        dl = dl + 4032 - (dl >>> 10);
        dr = dr - 8064 - (dr >>> 10);
      end
      expected_pcm = {ll[19:4], lr[19:4]};
      if (dut.pcm !== expected_pcm) $fatal(1, "filtered scan %0d: %h expected %h", scans, dut.pcm, expected_pcm);
      scans = scans + 1;
    end
    last_tick = dut.pcm_toggle;
  end
  function automatic [23:0] pattern(input integer x, input integer row, input integer field);
    pattern = {x[4:0], 3'b0, row[4:0], 3'b0, field[4:0], 3'b0};
  endfunction
  md_video dut (
      .clk      (clk),
      .hclk     (hclk),
      .hclk5    (hclk),
      .reset    (reset),
      .running  (!reset),
      .pixel    (pixel),
      .rgb      (pattern(col, y - 28, frame)),
      .hsync    (tick >= 1),
      .vsync    (y != 0),
      .de       (de),
      .h40      (h40),
      .left     (left),
      .right    (right),
      .overlay  (1'b0),
      .osd_color(15'd0)
  );
  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    for (frame = 0; frame < 2; frame = frame + 1)
    for (y = 0; y < 262; y = y + 1) for (tick = 0; tick < 6840; tick = tick + 1) @(negedge clk);
    // The last scaled rows are still being read during source blanking.
    for (y = 0; y < 8; y = y + 1) for (tick = 0; tick < 6840; tick = tick + 1) @(negedge clk);
    if (checked != 2) $fatal(1, "missing video frames");
    if (scans < 1700 || dut.pcm_hclk !== expected_pcm) $fatal(1, "audio channel mismatch");
    $display("H32/H40 960x720, menu coordinates and %0d stereo DAC windows passed", scans - 1);
    $finish;
  end
  integer x, row, column, field;
  reg [23:0] expected;
  reg        locked = 0;
  always @(negedge hclk) begin
    if (locked && dut.cy < 720 && dut.cx < 1280) begin
      x        = dut.cx;
      row      = dut.cy * 14 / 45;
      column   = (x - 160) * (field == 1 ? 5 : 4) / 15;
      expected = (x >= 160 && x < 1120) ? pattern(column, row, field) : 0;
      if (dut.hdmi_rgb !== expected)
        $fatal(1, "frame %0d at %0d,%0d expected %h got %h", frame, x, dut.cy, expected, dut.hdmi_rgb);
      if (dut.cy >= 24 && dut.cy < 696 && x >= 128 && x < 1152)
        if (dut.osd_x != (x - 128) / 4 || dut.osd_y != (dut.cy - 24) / 3) $fatal(1, "menu moved");
      if (dut.cx == 1279 && dut.cy == 719) begin
        checked = checked + 1;
        locked  = 0;
      end
    end
    if (dut.restart) begin
      locked = 1;
      field  = frame;
    end
  end
endmodule
// @formatter: verible
