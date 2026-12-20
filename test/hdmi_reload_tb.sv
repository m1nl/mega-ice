// Reproduce a game's first VDP frame starting partway through an HDMI
// data island. Keep audio running, then start another game outside the
// island. Decode the actual words handed to the three TMDS channels.
module hdmi_reload_tb;
  reg clk = 0, reset = 1, resync = 0;
  always #1 clk = ~clk;
  reg [23:0] phase = 0;
  always @(posedge clk) phase <= phase + 24'd10714;
  wire [15:0] samples[1:0];
  assign samples[0] = 16'h1234;
  assign samples[1] = 16'hb6df;
  wire [10:0] x;
  wire [ 9:0] y;
  hdmi #(
      .VIDEO_ID_CODE(4),
      .VIDEO_REFRESH_RATE(60.0),
      .AUDIO_RATE(48000),
      .AUDIO_BIT_WIDTH(16)
  ) dut (
      .clk_pixel_x5     (clk),
      .clk_pixel        (clk),
      .clk_audio        (phase[23]),
      .reset            (reset),
      .resync           (resync),
      .rgb              (24'd0),
      .audio_sample_word(samples),
      .cx               (x),
      .cy               (y)
  );
  // Count symbols from the start of each island independently of the
  // assembler's counter. Header bit 0 and the two subpacket bit planes
  // are sent on different channels.
  integer offset = 0, valid_audio = 0, invalid_audio = 0, acr = 0;
  reg  [31:0] header;
  reg  [63:0] payload                    [0:3];
  wire [11:0] bus = dut.data_island_data;
  always @(negedge clk) begin
    if (dut.mode == 3) begin
      header[offset] = bus[2];
      for (integer n = 0; n < 4; n++) payload[n][2*offset+:2] = {bus[8+n], bus[4+n]};
      if (offset == 31) begin
        if (header[7:0] == 2 && header[11:8] == 15) begin
          valid_audio++;
          for (integer n = 0; n < 4; n++) if (payload[n][47:0] !== 48'hb6df00_123400) invalid_audio++;
        end
        if (header[7:0] == 1 && payload[0][55:32] == 24'h001800) acr++;
      end
      offset = (offset + 1) % 32;
    end else offset = 0;
  end
  task automatic restart_at(input integer column);
    while (x != column) @(negedge clk);
    resync = 1;
    @(negedge clk);
    resync = 0;
    repeat (8) @(negedge clk);
  endtask
  integer failed = 0, start_count, first_bad = -1;
  initial begin
    // At 1596 total pixels the island contains eight 32-pixel packets.
    // Test every cut, including all eight intact packet boundaries.
    for (integer length = 1; length <= 256; length++) begin
      reset = 1;
      repeat (4) @(negedge clk);
      reset = 0;
      restart_at(1280 + 14 + length - 1);
      start_count = valid_audio;
      repeat (10 * 1596) @(negedge clk);
      restart_at(500);
      if (valid_audio == start_count && first_bad < 0) first_bad = length;
      start_count = valid_audio;
      repeat (10 * 1596) @(negedge clk);
      if (valid_audio == start_count) failed++;
    end
    $display(
        "HDMI restart sweep: 256 cuts, first missing audio at %0d, persistent losses=%0d, stereo packets=%0d, invalid samples=%0d, ACR=%0d",
        first_bad, failed, valid_audio, invalid_audio, acr);
    if (first_bad >= 0 || failed || invalid_audio || !acr) $fatal(1, "HDMI packet alignment");
    $finish;
  end
endmodule
// @formatter: verible
