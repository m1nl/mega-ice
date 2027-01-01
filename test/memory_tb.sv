module memory_tb;
  reg f = 0, m = 0, lock1 = 0, lock2 = 0;
  // The physical clock ratio sweeps through all 91 relative phases.
  always #91 f = ~f;
  always #456 m = ~m;
  wire ready, run, rv_ready, req, ack, done;
  reg h = 0, u = 0;
  always #130 h = ~h;
  always #163 u = ~u;
  reg s0_n = 1;
  reg s1_n = 1;
  wire rst_sdram_n, rst_mclk_n, rst_fclk_n, rst_hclk_n, rst_uclk_n, serv_reset;
  wire flash_reset;
  rst_sync resets (
      .clk_fclk   (f),
      .clk_mclk   (m),
      .clk_hclk   (h),
      .clk_uclk   (u),
      .pll1_lock  (lock1),
      .pll2_lock  (lock2),
      .sdram_ready(ready),
      .rst_sdram_n(rst_sdram_n),
      .rst_mclk_n (rst_mclk_n),
      .rst_fclk_n (rst_fclk_n),
      .rst_hclk_n (rst_hclk_n),
      .rst_uclk_n (rst_uclk_n)
  );
  wire [3:0] clocks = {f, m, h, u};
  wire [3:0] locks = {lock2, lock1, lock2, lock1};
  // HDMI counts hclk edges from PLL2 lock even while SDRAM initializes.
  wire [3:0] client_ready = {ready, ready, 1'b1, ready};
  wire [3:0] clients = {rst_fclk_n, rst_mclk_n, rst_hclk_n, rst_uclk_n};
  for (genvar n = 0; n < 4; n++) begin : check_release
    integer edges = 0;
    always @(posedge clocks[n] or negedge locks[n]) begin
      if (!locks[n] || !client_ready[n]) edges = 0;
      else edges = edges + 1;
      #1;
      if (clients[n] !== (edges >= 3)) $fatal(1, "bad client reset %0d at edge %0d", n, edges);
    end
  end
  wire [23:0] addr;
  wire [31:0] data, q;
  wire [15:0] dq, rd;
  wire [3:0] we;
  wire [1:0] ba, dqm;
  wire [ 3:0] cmd;
  wire [12:0] a;
  reg loading = 0, abort_load = 0, rv_valid = 0;
  reg  [31:0] wd = 0;
  reg  [ 3:0] be = 0;
  reg  [23:0] rv_addr = 'h414;
  wire [31:0] rv_q;
  reg         game = 0;
  reg         req_sram = 0;
  reg  [22:0] ga;
  reg  [15:0] gd;
  reg  [ 1:0] gw;
  md_host host (
      .clk         (m),
      .reset       (!rst_mclk_n),
      .s0_n        (s0_n),
      .s1_n        (s1_n),
      .flash_loaded(1'b1),
      .flash_reset (flash_reset),
      .serv_reset  (serv_reset),
      .loading     (loading),
      .abort_load  (abort_load),
      .run         (run),
      .rv_valid    (rv_valid),
      .rv_addr     (rv_addr),
      .rv_data     (wd),
      .rv_we       (be),
      .rv_ready    (rv_ready),
      .rv_q        (rv_q),
      .req         (req),
      .addr        (addr),
      .data        (data),
      .we          (we),
      .ack         (ack),
      .q           (q)
  );
  md_sdram #(
      .POWERUP(20)
  ) ctrl (
      .clk      (f),
      .reset    (!rst_sdram_n),
      .ready    (ready),
      .req      (game),
      .req_sram (req_sram),
      .addr     (ga),
      .wdata    (gd),
      .we       (gw),
      .done     (done),
      .rdata    (rd),
      .host_req (req),
      .host_addr(addr),
      .host_data(data),
      .host_we  (we),
      .host_ack (ack),
      .host_q   (q),
      .dq       (dq),
      .a        (a),
      .ba       (ba),
      .dqm      (dqm),
      .cs_n     (cmd[3]),
      .ras_n    (cmd[2]),
      .cas_n    (cmd[1]),
      .we_n     (cmd[0])
  );
  sdram_model model (
      .clk(f),
      .cmd(cmd),
      .a  (a),
      .ba (ba),
      .dqm(dqm),
      .dq (dq)
  );
  // Verify setup intervals independently of slot scheduling and refresh.
  reg req_prev = 0, ack_prev = 0;
  integer req_age = 0, ack_age = 0;
  reg [59:0] issued;
  always @(posedge f) begin
    if ($isunknown(ctrl.phase) || !$onehot(ctrl.phase)) $fatal(1, "invalid SDRAM phase %b", ctrl.phase);
    req_prev <= req;
    if (req_prev != req) begin
      if (addr[0] !== 0) $fatal(1, "unaligned host address");
      issued  <= {addr, data, we};
      req_age <= 1;
      // Check physical addresses before the small SDRAM model truncates
      // row bits. Bank 2 starts at word zero in the upper SERV window.
      if (rv_addr[23]) begin
        if (!loading || run || addr[23:1] !== {2'b00, rv_addr[22:2]}) $fatal(1, "wrong cartridge address %h", addr);
      end else if (loading && rv_addr[22]) begin
        if (addr[23:1] !== {3'b100, rv_addr[21:2]}) $fatal(1, "wrong WRAM address %h", addr);
      end else if (addr[23:1] !== {2'b01, rv_addr[22:2]}) $fatal(1, "wrong SERV address %h", addr);
    end else if (req != ack) begin
      if (issued !== {addr, data, we}) $fatal(1, "request payload changed before acknowledgement");
      req_age <= req_age + 1;
    end
    if (ctrl.phase[3] && !ctrl.serv_active && ctrl.sync_req[1] != ack) begin
      if (req_age < 2 || req_prev != req || req == ack) $fatal(1, "early or duplicate host request");
    end
  end
  // Allow two fclk edges for run_sync and one for the registered chipset reset.
  reg [2:0] run_pipe = 0;
  always @(posedge f) run_pipe <= {run_pipe[1:0], run};
  always @(posedge m) begin
    if (serv_reset && (run || |run_pipe)) $fatal(1, "SERV cleared settings before console stop");
    ack_prev <= ack;
    if (ack_prev != ack) ack_age <= 1;
    else if (host.busy && ack == req) ack_age <= ack_age + 1;
    if (host.busy && host.ack_sync[1] == req) begin
      if (ack_age < 2 || ack_prev != ack || ack != req) $fatal(1, "early or stale response");
    end
  end
  task automatic rv(input [3:0] mask, input [31:0] value);
    @(negedge m);
    be       = mask;
    wd       = value;
    rv_valid = 1;
    wait (rv_ready);
    @(negedge m);
    rv_valid = 0;
    @(negedge m);
  endtask
  // Compare physical game writes with the unmasked half of each mirror
  // transfer. Use the full row before the small model aliases high addresses.
  reg stress = 0;
  // Four 68000 clocks per transfer, 14 fclk ticks per CPU clock.
  // A forced refresh every 101 slots sweeps all seven write alignments.
  localparam integer WRITE_GAP = 4 * 14;
  reg  [39:0] expected                                     [0:101];
  wire [39:0] transfer = {model.row[ba], a[8:0], ~dqm, dq};
  reg         competed = 0;
  integer written = 0, mirrored = 0, peak = 0, overflow = 0, refreshes = 0;
  always @(negedge f) begin
    if (stress && cmd == 1) refreshes = refreshes + 1;
    if (stress && cmd == 4 && dqm != 3) begin
      case (ba)
        0: begin
          if (!req_sram || transfer !== {ga[21:0], gw, gd}) $fatal(1, "bad game SRAM write");
          expected[written] = {7'h3f, ga[14:0], gw, gd};
          written           = written + 1;
        end
        1: begin
          if (mirrored >= written || transfer !== expected[mirrored])
            $fatal(
                1,
                "bad mirror write %0d, expected %h got %h, overflows=%0d",
                mirrored,
                expected[mirrored],
                transfer,
                overflow
            );
          mirrored = mirrored + 1;
        end
        default: $fatal(1, "unexpected SDRAM write during SRAM stress");
      endcase
    end
  end
  always @(posedge f) begin
    if (stress && ctrl.phase[3] && ctrl.serv_active && ctrl.sram_slot0_valid) competed = 1;
    if (stress && ctrl.push_sram && ctrl.sram_slot1_valid) begin
      if (!overflow) $display("SRAM FIFO full on write %0d at refresh age %0d", written, ctrl.refresh_age);
      overflow = overflow + 1;
    end
    if (stress && written - mirrored > peak) peak = written - mirrored;
  end

  task automatic stress_mirror;
    integer next_write, sent, reads;
    reg finished;
    rv_addr  = 'h400000;
    sent     = 0;
    reads    = 0;
    finished = 0;
    do @(negedge f); while (cmd !== 4'b0001);
    @(posedge f);
    stress = 1;
    fork
      begin
        // Hold valid across successive reads, including the refresh stall.
        @(negedge m);
        be       = 0;
        rv_valid = 1;
        do begin
          do @(posedge m); while (!rv_ready);
          if (rv_q !== 32'h11223344) $fatal(1, "SERV read corrupted by SRAM mirror");
          reads = reads + 1;
          @(negedge m);
        end while (!finished);
        rv_valid = 0;
      end
      begin
        do @(negedge f); while (!ctrl.phase[0]);
        next_write = model.cycle;
        // Include the first grant after the final refresh.
        // A new write pushes before the oldest entry can pop.
        while (sent < 102) begin
          // Reads defer refresh to its deadline. Don't queue a dummy
          // read on REF itself, as it would delay the next write.
          if (model.cycle > next_write) $fatal(1, "missed CPU write deadline");
          req_sram = model.cycle == next_write;
          game     = req_sram || !ctrl.refresh_force;
          if (req_sram) begin
            ga         = 'h207fff - sent;
            gd         = 'hc100 + sent;
            gw         = 1 + sent % 3;
            sent       = sent + 1;
            next_write = next_write + WRITE_GAP;
          end else begin
            ga = 0;
            gw = 0;
          end
          if (game) begin
            do @(negedge f); while (!done);
            if (!req_sram && rd !== 16'h1234) $fatal(1, "game read corrupted under load");
            @(negedge f);
          end else repeat (8) @(negedge f);
        end
        game     = 0;
        req_sram = 0;
        // Allow both entries to drain.
        repeat (32) @(negedge f);
        finished = 1;
      end
    join
    stress = 0;
    $display("SRAM gap=%0d ticks, writes=%0d mirrored=%0d peak=%0d overflows=%0d SERV reads=%0d refreshes=%0d",
             WRITE_GAP, written, mirrored, peak, overflow, reads, refreshes);
    if (written != sent || written != mirrored || overflow || ctrl.sram_slot0_valid)
      $fatal(1, "SRAM mirror lost writes");
    if (refreshes != 7 || !reads || !competed || peak != 2) $fatal(1, "missing congestion coverage");
    // The first two byte writes update opposite halves of $deadc0de.
    rv_addr = 'h3ffffc;
    rv(0, 0);
    if (rv_q !== 32'h00adc0c1) $fatal(1, "SERV mirror readback %h", rv_q);
  endtask
  task automatic access (input [22:0] ad, input [1:0] mask, input [15:0] value);
    @(negedge f);
    game = 1;
    ga   = ad;
    gd   = value;
    gw   = mask;
    wait (done);
    if (!mask && rd !== value) $fatal(1, "read %h expected %h got %h", ad, value, rd);
    @(negedge f);
    game = 0;
    @(negedge f);
  endtask
  initial begin
    repeat (20) @(negedge f);
    lock1 = 1;
    lock2 = 1;
    for (integer n = 1; n <= 3; n++) begin
      @(negedge f);
      if (rst_sdram_n !== (n == 3) || {rst_fclk_n, rst_mclk_n, rst_uclk_n} !== 0 || !serv_reset)
        $fatal(1, "bad PLL release");
    end
    wait (ready);
    wait (!serv_reset);
    if (clients !== 4'hf) $fatal(1, "client still in reset");
    $display("PLL, SDRAM and four independent client reset releases passed");
    // Outside loading, the upper window still belongs to SERV.
    rv_addr = 'h400000;
    rv(15, 32'h11223344);
    @(negedge m);
    loading = 1;
    rv_addr = 'h800000;
    rv(3, 32'hbbaa);
    loading    = 0;
    abort_load = 1;
    repeat (15) @(negedge m);
    if (run) $fatal(1, "aborted load started");
    abort_load = 0;
    // Reading the old header alone must not count as a new image.
    loading    = 1;
    rv(0, 0);
    if (rv_q[15:0] !== 16'hbbaa) $fatal(1, "cartridge half-word readback");
    loading = 0;
    repeat (3) @(negedge m);
    if (run) $fatal(1, "read-only load started");
    loading = 1;
    rv_addr = 'h400000;
    rv(15, 32'habcdef01);
    rv(8, 32'h55000000);
    rv(0, 0);
    if (rv_q !== 32'h55cdef01) $fatal(1, "WRAM byte masks");
    rv_addr = 'h40fffc;
    rv(15, 32'h87654321);
    rv_addr = 'h3ffffc;
    rv(15, 32'hdeadc0de);
    // Write out of order across the 4 MiB boundary. Check each byte lane.
    rv_addr = 'hfffffc;
    rv(15, 32'hdeadbeef);
    rv(1, 32'h00000012);
    rv(2, 32'h00003400);
    rv(4, 32'h00560000);
    rv(8, 32'h78000000);
    rv(0, 0);
    if (rv_q !== 32'h78563412) $fatal(1, "cartridge byte masks");
    rv_addr = 'hc00004;
    rv(15, 32'hfedcba98);
    rv_addr = 'h800000;
    rv(15, 32'h78563412);
    @(negedge m);
    loading = 0;
    if (run) $fatal(1, "released before commit");
    wait (run);
    // Closed cartridge window must not issue any requests to the running game.
    rv(15, 32'hdeadbeef);
    rv(0, 0);
    // The request monitor checks isolation. Verify the console still sees the original data.
    access (0, 0, 'h1234);
    access (1, 0, 'h5678);
    access ('h3ffffe, 0, 'h1234);
    access ('h3fffff, 0, 'h5678);
    access ('h200002, 0, 'h98ba);
    access ('h200003, 0, 'hdcfe);
    $display("Mapped cartridge endianness, byte masks, address range and isolation passed");
    rv_addr = 'h400000;
    rv(0, 0);
    if (rv_q !== 32'h11223344) $fatal(1, "SERV data changed by WRAM writes");
    access ('h400000, 0, 'h01ef);
    access ('h400001, 0, 'hcd55);
    access ('h407ffe, 0, 'h2143);
    access ('h407fff, 0, 'h6587);
    $display("SERV bit 22 selects WRAM only during loading, first and last words passed");
    fork
      repeat (50) begin
        rv_addr = $urandom_range(8191) * 4;
        rv(15, 32'h12345678);
        rv(8, 32'haabbccdd);
        rv(1, 32'haabbccdd);
        rv(0, 0);
        if (rv_q !== 32'haa3456dd) $fatal(1, "SERV read %h", rv_q);
      end
      repeat (80) begin
        access (0, 0, 16'h1234);
        access (1, 0, 16'h5678);
        access ('h400801, 3, 16'hfeed);
        access ('h400801, 1, 16'h12ac);
        access ('h400801, 0, 16'hfeac);
      end
    join
    // A VDP access arriving after the early reservation must still get
    // the next game slot. Refresh has another ten slots of headroom.
    do @(negedge f); while (cmd !== 4'b0001);
    repeat (722) @(negedge f);
    if (!ctrl.refresh_pending || !ctrl.phase[3]) $fatal(1, "missing early refresh reservation");
    // Keep game slots full with back-to-back identical reads, including
    // the tick immediately after done, until the forced refresh.
    game = 1;
    ga   = 0;
    gw   = 0;
    repeat (6) @(negedge f);
    if (cmd !== 4'b0011) $fatal(1, "early refresh delayed a pending read");
    repeat (79) begin
      @(negedge f);
      if (cmd === 4'b0001) $fatal(1, "premature refresh under load");
      if (done && rd !== 16'h1234) $fatal(1, "read under load");
    end
    @(negedge f);
    if (cmd !== 4'b0001) $fatal(1, "missed forced refresh");
    wait (done);
    @(negedge f);
    game = 0;
    access (0, 0, 16'h1234);
    stress_mirror();
    // Arrange for the final toggle to be high. Resetting the request to
    // zero at S0 would launch a spurious write into the live controller.
    rv_addr = 'h414;
    if (req) rv(3, 0);
    fork
      rv(15, 32'h1234abcd);
      begin
        wait (req);
        @(negedge m);
        s0_n = 0;
        @(negedge m);
        s0_n = 1;
        wait (!run || serv_reset);
        @(negedge m);
        if (run || !serv_reset || !flash_reset) $fatal(1, "S0 did not stop the console and reset SERV together");
        if (!req || !ack || host.busy) $fatal(1, "S0 interrupted a transfer");
      end
    join
    wait (!serv_reset);
    @(negedge m);
    s0_n = 0;
    wait (serv_reset);
    repeat (2000) begin
      @(negedge f);
      if (!ready || !rst_sdram_n || clients !== 4'hf || !req || !ack || !serv_reset || cmd == 3)
        $fatal(1, "S0 disrupted SDRAM or created a request");
    end
    s0_n = 1;
    wait (!serv_reset);
    rv(0, 0);
    if (rv_q !== 32'h1234abcd) $fatal(1, "bad data after S0");
    access (0, 0, 16'h1234);
    $display("S0 during word write, continuous refresh and post-restart readback passed");
    fork
      rv(0, 0);
      begin
        wait (host.busy);
        @(negedge m);
        s1_n = 0;
        @(negedge m);
        s1_n = 1;
        wait (serv_reset);
        if (flash_reset || host.busy || req != ack) $fatal(1, "S1 interrupted a transfer or reset flash");
      end
    join
    wait (!serv_reset);
    // Leave both toggles high so clearing either end on reset is observable.
    if (!req) rv(0, 0);
    // Drop each lock separately to check which clients reset immediately.
    @(negedge f);
    lock1 = 0;
    #1;
    if (!rst_sdram_n || !ready || clients !== 4'b1010) $fatal(1, "wrong PLL1 reset domains");
    @(negedge m);
    lock1 = 1;
    wait (clients == 4'hf);
    if ({req, ack, host.ack_sync, ctrl.sync_req} !== 6'h3f) $fatal(1, "PLL1 cleared the handshake");
    @(negedge f);
    lock2 = 0;
    #1;
    if (rst_sdram_n || !ready || clients !== 4'b0101) $fatal(1, "wrong PLL2 reset domains");
    @(negedge ready);
    #1;
    if (clients !== 4'b0101) $fatal(1, "ready asynchronously reset a client");
    wait (clients == 0);
    if ({req, ack, host.ack_sync, ctrl.sync_req} !== 6'h3f) $fatal(1, "PLL2 cleared the handshake");
    lock2 = 1;
    wait (!serv_reset && ready && clients == 4'hf);
    repeat (16) begin
      @(negedge f);
      if (!req || !ack || cmd == 3) $fatal(1, "spurious request after PLL recovery");
    end
    rv(0, 0);
    if (req || ack) $fatal(1, "missing transfer after PLL recovery");
    $display("SDRAM, loader and SERV passed");
    $finish;
  end
  initial begin
    repeat (50000) @(posedge f);
    $fatal(1, "timeout");
  end
endmodule
// @formatter: verible
