// Check the pairs presented to the four ODDRX1F cells, low bits first.
module serializer_tb #(
    parameter bit EXTRA_STAGE = 1'b1
);
  reg pixel = 0, fast = 0, reset = 1;
  always #5 pixel = ~pixel;
  always #1 fast = ~fast;
  reg [9:0] data[2:0];
  always @(posedge pixel) begin
    for (integer lane = 0; lane < 3; lane++) data[lane] <= $urandom;
  end
  serializer #(
      .VIDEO_RATE(75.164835E6)
  ) dut (
      .clk_pixel    (pixel),
      .clk_pixel_x5 (fast),
      .reset        (reset),
      .tmds_internal(data)
  );
  wire [7:0] pairs = {dut.clk_out, dut.g_ser[2].out, dut.g_ser[1].out, dut.g_ser[0].out};

  reg  [9:0] word                                                                        [0:3];
  reg [7:0] first, second, expected;
  integer offset = 0, cycles = 0, checked = 0;
  always @(posedge fast) begin
    if (dut.reset_x5) cycles = 0;
    else if (dut.load_word || cycles != 0) begin
      if (dut.load_word !== (cycles % 5 == 0)) $fatal(1, "TMDS load cadence");
      if (cycles >= (EXTRA_STAGE ? 3 : 2)) begin
        if (pairs !== expected) $fatal(1, "expected %h at DDR inputs, got %h", expected, pairs);
        checked++;
      end
      if (dut.load_word) begin
        for (integer lane = 0; lane < 3; lane++) word[lane] = data[lane];
        word[3] = 10'b0000011111;
        offset  = 0;
      end
      // The DDR cell samples out on the next rising edge.
      expected = EXTRA_STAGE ? second : first;
      second   = first;
      for (integer lane = 0; lane < 4; lane++) first[2*lane+:2] = word[lane][offset+:2];
      offset += 2;
      cycles++;
    end
  end
  initial begin
    for (integer phase = 0; phase < 5; phase++) begin
      reset = 1;
      repeat (16) @(negedge fast);
      reset = 0;
      repeat (1000) @(negedge fast);
      if (cycles < 980) $fatal(1, "TMDS phase acquisition");
    end
    $display("TMDS clock and data aligned for %0d DDR pairs across five reset phases", checked);
    $finish;
  end
endmodule
// @formatter: verible
