// Inject USB reports at the HID packet interface and read both console ports.
// Icarus -i leaves unrelated board peripherals and the console core unelaborated.
module pads_tb;
  reg mclk = 0, fclk = 0, uclk = 0;
  always #23 mclk = ~mclk;
  always #5 fclk = ~fclk;
  always #8 uclk = ~uclk;
  top dut ();
  reg hclk = 0, audio_ce = 0;
  always #7 hclk = ~hclk;
  reg  [3:0] status = 0;
  wire       ready = status[2], loading = status[1], running = status[0], boot_error = status[3];
  reg reset = 1, packet_start = 0, packet_valid = 0, port = 0, overlay = 0;
  wire       reset_n = !reset;
  reg  [7:0] data = 0;
  task cfg(input [2:0] index, input [7:0] value);
    force dut.usb.addra = index;
    force dut.usb.save_w = value;
    force dut.usb.save = 1;
    @(negedge uclk);
    release dut.usb.save;
    release dut.usb.addra;
    release dut.usb.save_w;
  endtask
  reg  [1:0] th = 3;
  reg  [1:0] floating = 0;
  wire [1:0] idle = {dut.chip.pads[1].pad.TH, dut.chip.pads[0].pad.TH};
  task sample (input reg level, input reg [5:0] expected);
    reg [6:0] actual;
    th[!port] = level;
    repeat (10) @(negedge fclk);
    actual = dut.chip.pad_in[!port];
    if (actual !== {level, expected}) $fatal(1, "USB%0d TH=%b got %b expected %b", port, level, actual, expected);
    if (dut.chip.pad_in[port] !== 7'h7f) $fatal(1, "Other player affected");
  endtask
  task send_report(input reg [79:0] payload, input integer count);
    @(negedge uclk);
    packet_start = 1;
    @(negedge uclk);
    packet_start = 0;
    packet_valid = 1;
    for (integer n = 0; n < count + 2; n++) begin
      data    = payload[7:0];
      payload = payload >> 8;
      @(negedge uclk);
    end
    packet_valid = 0;
    repeat (6) @(negedge uclk);
  endtask
  task poll_pad(input reg [11:0] keys);
    reg [5:0] normal, low;
    normal = ~{keys[6:5], keys[0], keys[1], keys[2], keys[3]};
    low    = {~keys[7], ~keys[4], 2'b00, ~keys[2], ~keys[3]};
    sample (1, normal);
    repeat (2) begin
      sample (0, low);
      sample (1, normal);
    end
    sample (0, {low[5:4], 4'h0});
    sample (1, ~{keys[6:5], keys[8], keys[9], keys[10], keys[11]});
    sample (0, {low[5:4], 4'hf});
    sample (1, normal);
  endtask
  task report(input reg [79:0] payload, input integer count, input reg [11:0] keys);
    reg [11:0] menu;
    send_report(payload, count);
    poll_pad(keys);
    // SERV packs R L X A Right Left Down Up Start Select Y B.
    menu = {
      keys[6], keys[11], keys[9], keys[4], keys[0], keys[1], keys[2], keys[3], keys[7], keys[8], keys[10], keys[5]
    };
    if (dut.menu_buttons !== (port ? {12'b0, menu} : {menu, 12'b0}))
      $fatal(1, "USB%0d menu buttons %h expected %h", port, dut.menu_buttons, menu);
  endtask
  task m30(input reg [7:0] right, input reg [7:0] mid, input reg [7:0] left, input reg [11:0] keys);
    report({8'd0, 24'h7f0800, left, mid, right, 24'h71da30}, 9, keys);
  endtask
  task check_osd;
    reset = 1;
    repeat (6) @(negedge uclk);
    reset = 0;
    for (integer p = 0; p < 2; p++) begin
      port = p[0];
      cfg(5, 7);
      cfg(6, 8'hb9);
      cfg(7, 1);
    end
    // Open with a button already held, then navigate using both M30s.
    m30(8, 0, 0, 12'h010);
    overlay = 1;
    repeat (5) @(negedge uclk);
    poll_pad(0);
    port = 0;
    send_report(72'h7f0800_c003cf_71da30, 9);  // All face buttons, Start and Mode
    poll_pad(0);
    port = 1;
    send_report(72'h7f0800_040100_71da30, 9);  // Select + Right
    poll_pad(0);
    if (dut.menu_buttons !== 24'hf0f084) $fatal(1, "OSD menu input %h", dut.menu_buttons);
    overlay = 0;
    repeat (5) @(negedge uclk);
    poll_pad(0);
    send_report(72'h7f0800_040000_71da30, 9);  // Right still held
    poll_pad(0);
    // Player 1 can resume while player 2 is still holding buttons.
    send_report(72'h7f0800_000000_71da30, 9);
    send_report(72'h7f0800_000002_71da30, 9);
    poll_pad(12'h200);
    send_report(72'h7f0800_000000_71da30, 9);
    port = 0;
    poll_pad(0);
    m30(0, 0, 0, 0);
    m30(0, 0, 64, 12'h800);
    m30(0, 0, 0, 0);
    $display("OSD masking, six-button polling and independent release passed");
  endtask
  task check_leds(input [1:0] players);
    reg [4:0] expected;
    repeat (3) @(negedge uclk);
    @(negedge hclk);
    // Rotate each status indicator through an entire PWM cycle.
    for (integer n = 0; n < 5; n++) begin
      status = n == 0 ? 0 : (1 << (n - 1));
      for (integer step = 0; step < 4; step++) begin
        expected = step == 0 ? {players[0], players[1], status[0], status[1], status[2]} : 5'b0;
        if (step == 0 && status[3]) expected[2:1] = 2'b11;
        repeat (3) begin
          @(negedge hclk);
          if (dut.led !== expected) $fatal(1, "LEDs %b expected %b", dut.led, expected);
        end
        audio_ce = 1;
        @(negedge hclk);
        audio_ce = 0;
      end
    end
    status = 0;
    @(negedge uclk);
  endtask
  wire [6:0] pa = {th[0], 6'b0};
  wire [6:0] pb = {th[1], 6'b0};
  wire [6:0] da = {floating[0], 6'h3f};
  wire [6:0] db = {floating[1], 6'h3f};
  initial begin
    force dut.mclk = mclk;
    force dut.hclk = hclk;
    force dut.audio_ce = audio_ce;
    force dut.sdram_ready = ready;
    force dut.loading = loading;
    force dut.running = running;
    force dut.overlay = overlay;
    force dut.boot_error = boot_error;
    force dut.fclk = fclk;
    force dut.uclk = uclk;
    force dut.rst_uclk_n = reset_n;
    force dut.usb.port = port;
    force dut.usb.connected = 2'b11;
    force dut.usb.connerr = 0;
    force dut.usb.typ_next = 6'b011011;
    force dut.usb.ukpstart = packet_start;
    force dut.usb.ukprdy = packet_valid;
    force dut.usb.ukpstb = packet_valid;
    force dut.usb.ukpdat = data;
    force dut.chip.reset = reset;
    force dut.chip.initializing = reset;  // Skip Z80 RAM clearing but still reset the pads.
    force dut.chip.pad_a_out = pa;
    force dut.chip.pad_b_out = pb;
    force dut.chip.pad_a_dir = da;
    force dut.chip.pad_b_dir = db;
    repeat (4) @(negedge uclk);
    reset = 0;
    check_leds(2'b00);
    force dut.usb.typ_next = 6'b011001;
    report(0, 8, 0);  // keyboard on port 0
    check_leds(2'b00);
    force dut.usb.typ_next = 6'b011011;
    for (integer i = 0; i < 2; i++) begin
      @(negedge uclk);
      port = i;
      cfg(5, 7);
      cfg(6, 8'hb9);
      cfg(7, 1);
      m30(8, 0, 0, 12'h010);  // A
      check_leds(port ? 2'b11 : 2'b10);
      m30(4, 0, 0, 12'h020);  // B
      m30(64, 0, 0, 12'h040);  // C
      m30(2, 0, 0, 12'h200);  // X
      m30(1, 0, 0, 12'h400);  // Y
      m30(0, 0, 64, 12'h800);  // Z
      m30(0, 0, 128, 12'h800);  // L
      m30(128, 0, 0, 12'h040);  // R
      m30(0, 2, 0, 12'h080);  // Start
      m30(0, 1, 0, 12'h100);  // Mode
      m30(0, 0, 10, 12'h00a);  // Up and left
      m30(0, 0, 5, 12'h005);  // Down and right
      m30(8'hcf, 3, 8'hc0, 12'hff0);
      m30(0, 0, 0, 0);
      // A partial sequence must time out, and floating TH must pull up.
      sample (0, 6'h33);
      sample (1, 6'h3f);
      sample (0, 6'h33);
      sample (1, 6'h3f);
      repeat (162420) @(negedge fclk);
      sample (0, 6'h33);
      floating[!port] = 1;
      repeat (2800) @(negedge fclk);
      if (idle[!port] !== 0) $fatal(1, "Early TH pullup");
      repeat (160) @(negedge fclk);
      if (idle[!port] !== 1) $fatal(1, "Missing TH pullup");
      floating[!port] = 0;
      th[!port]       = 1;
      reset           = 1;
      repeat (6) @(negedge uclk);
      check_leds(2'b00);
      reset = 0;
      cfg(5, 3);
      cfg(6, 8'hbd);
      cfg(7, 2);
      report(80'h0000000000ff00000000, 10, 12'h800);  // LT
      report(80'h00000000ff0000000000, 10, 12'h040);  // RT
      report(80'h00000000000001000000, 10, 12'h800);  // LB
      report(80'h00000000000002000000, 10, 12'h040);  // RB
      report(80'h00000000000000000000, 10, 0);
      check_leds(port ? 2'b01 : 2'b10);
    end
    force dut.usb.connected = 2'b01;
    check_leds(2'b00);
    force dut.usb.connected = 2'b11;
    check_leds(2'b00);
    cfg(5, 3);
    cfg(6, 8'hbd);
    cfg(7, 2);
    report(0, 10, 0);
    check_leds(2'b01);
    force dut.usb.connerr = 2'b10;
    check_leds(2'b00);
    force dut.usb.connerr = 0;
    check_osd();
    // Keep USB inputs idle while resetting the pads mid-handshake on both enable phases.
    force dut.rst_uclk_n = 0;
    repeat (4) @(negedge uclk);
    for (integer phase = 0; phase < 2; phase++) begin
      port = phase[0];
      repeat (2) begin
        sample (0, 6'h33);
        sample (1, 6'h3f);
      end
      sample (0, 6'h30);
      if (dut.chip.pads[0].pad.pad_ce != phase[0]) @(negedge fclk);
      if (dut.chip.pads[0].pad.pad_ce !== phase[0]) $fatal(1, "Missing pad_ce phase %b", phase[0]);
      reset = 1;
      th    = 2'b11;
      @(negedge fclk);
      if (idle !== 2'b11 || dut.chip.pad_in[!port] !== 7'h7f) $fatal(1, "Pad failed to reset with pad_ce=%b", phase[0]);
      reset = 0;
      sample (1, 6'h3f);
      sample (0, 6'h33);
      sample (1, 6'h3f);
    end
    $display("SERV buttons, five LEDs, PCM-enabled PWM, reset, disconnect, reconnect and USB error passed");
    $display("M30 and XInput, player order, six-button reads, timeout and TH pullup passed");
    $finish;
  end
endmodule
// @formatter: verible
