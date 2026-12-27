// Exercise the board DAC outputs through the actual build selection and PCM scan.
// Icarus -i leaves the rest of the console and the HDMI encoder out of this test.
module audio_tb;
  top dut ();
  reg        clk = 0;
  reg [31:0] direct = 0;
  reg        differs = 0;
  reg [8:0] linear_l, linear_r;
  reg signed [9:0] ladder_l, ladder_r;
  reg [15:0] psg;
  integer i, scan, sum_l, sum_r;
  integer expected_l = 0, expected_r = 0;
`ifndef MD_YM3438
  reg [17:0] prev_mix_l = 0, prev_mix_r = 0;
`endif
`ifdef MD_NO_AUDIO_FILTER
  reg last_toggle = 0;
  function automatic [15:0] clamp(input integer sample);
    if (sample > 32767) clamp = 16'h7fff;
    else if (sample < -32768) clamp = 16'h8000;
    else clamp = sample[15:0];
  endfunction
`endif

  initial begin
    force dut.fclk = clk;
    force dut.hclk = clk;
    force dut.running = 1'b1;
    force dut.chip.board.MOL = linear_l;
    force dut.chip.board.MOR = linear_r;
    force dut.chip.board.MOL_2612 = ladder_l;
    force dut.chip.board.MOR_2612 = ladder_r;
    force dut.chip.board.PSG = psg;
    for (scan = 0; scan < 3; scan = scan + 1) begin
      sum_l = 0;
      sum_r = 0;
      for (i = 0; i < 2016; i = i + 1) begin
        // Sweep codes and pan, then overdrive both signs for a full scan.
        linear_l = i;
        linear_r = 511 - i;
        ladder_l = scan == 1 ? 256 : i % 513 - 256;
        ladder_r = scan == 1 ? -256 : i[2] ? -ladder_l : (ladder_l < 0 ? -1 : 1);
        psg      = i % 4801;
        #1;
`ifdef MD_YM3438
        if ($bits(dut.left) != 16 || dut.left !== dut.chip.board.A_L || dut.right !== dut.chip.board.A_R)
          $fatal(1, "YM3438 mix mismatch at %0d", i);
`else
        if ($bits(dut.left) != 18 || dut.left !== prev_mix_l || dut.right !== prev_mix_r)
          $fatal(1, "YM2612 mix mismatch at %0d", i);
        prev_mix_l = 168 * ladder_l + $signed({1'b0, psg});
        prev_mix_r = 168 * ladder_r + $signed({1'b0, psg});
`endif
        sum_l = sum_l + $signed(dut.left);
        sum_r = sum_r + $signed(dut.right);
        if (dut.video.audio_nco_phase[23:14] == 10'b1000000000) direct = dut.video.pcm_hclk;
        clk = 1;
        #1 clk = 0;
        if ({dut.video.samples[0], dut.video.samples[1]} !== direct) differs = 1;
`ifdef MD_NO_AUDIO_FILTER
        if (dut.video.pcm_toggle !== (last_toggle ^ (i == 0))) $fatal(1, "wrong bypass toggle timing");
        last_toggle = dut.video.pcm_toggle;
        if (dut.video.pcm !== {clamp(expected_l), clamp(expected_r)})
          $fatal(1, "scan %0d wrong unfiltered PCM %h", scan, dut.video.pcm);
`else
        if (i == 0 && ($signed(
                dut.video.audio.sample_l
            ) !== expected_l || $signed(
                dut.video.audio.sample_r
            ) !== expected_r))
          $fatal(1, "scan %0d lost precision before filtering", scan);
        if (i == 66 && ^dut.video.pcm === 1'bx) $fatal(1, "unknown filtered sample");
`endif
      end
      expected_l = sum_l >>> 10;
      expected_r = sum_r >>> 10;
    end
`ifdef MD_NO_AUDIO_RESAMPLER
    if (differs || direct == 0) $fatal(1, "HDMI bypass did not follow the latest PCM pair");
`else
    if (!differs) $fatal(1, "HDMI resampler unexpectedly bypassed");
`endif
    $display("%0d-bit stereo DAC mix, PCM scans and HDMI sample selection passed", $bits(dut.left));
    $finish;
  end
endmodule
// @formatter: verible
