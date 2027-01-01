module chip_tb;
  reg clk = 0, reset = 1;
  wire req, req_sram, late, done, ready;
  reg         host_req = 0;
  wire        host_ack;
  wire [22:0] addr;
  wire [15:0] data, result, dq;
  wire [1:0] we, ba, dqm;
  wire [12:0] a;
  wire [ 3:0] cmd;
  integer cycles, pc, delay_ticks = 0;
  reg     dma_only = 0;
  reg     work_ram = 0;
  reg     sram_test = 0;
  wire    no_sram = $test$plusargs("no_sram");
  integer sram_writes = 0;
  integer last_write = 0, min_write_gap = 1000000;
  integer last_issue = 0, min_issue_gap = 1000000;
  string        rom_path;
  reg           external_rom = 0;
  reg           mirror_test = 0;
  reg           ssf2 = 0;
  integer       pages = 1;
  wire    [6:0] rom_mask = pages - 1;
  integer       run_cycles = 3000000;
  integer       source_base;
  integer blocked = 0, refreshes = 0, request_cycle = 0, max_latency = 0;
  reg [3:0] phase_offset = 0;
  reg reload = 0, restarted = 0;
  always @(posedge clk) if (ready && phase_offset != 0) phase_offset <= phase_offset - 1'b1;
  md_chip dut (
      .clk     (clk),
      .reset   (reset || !ready || phase_offset != 0 || reload),
      .fm_port0($test$plusargs("fm_port0")),
      .no_sram (no_sram),
      .rom_mask(rom_mask),
      .joy1    (12'd0),
      .joy2    (12'd0),
      .req     (req),
      .req_sram(req_sram),
      .mem_addr(addr),
      .req_data(data),
      .req_we  (we),
      .done    (done),
      .rdata   (result),
      .late    (late)
  );
  // Count edges independently of the DUT shift register. A reload can
  // interrupt a live request without resetting SDRAM or its refresh timer.
  integer        released_edges = 0;
  reg            was_held = 0;
  reg     [43:0] held_payload;
  reg     [22:0] previous_addr;
  reg            outstanding = 0;
  reg            prev_reload = 0;
  always @(posedge clk) begin
    // A reload stops requests immediately and resets the chipset one clock later.
    if (reload && dut.chip_reset) $fatal(1, "unregistered chipset reset");
    if (prev_reload && !dut.chip_reset) $fatal(1, "missing chipset reset after reload");
    prev_reload <= reload;
    if (dut.memory_reset !== (dut.reset || dut.chip_reset || released_edges < 3))
      $fatal(1, "wrong memory reset at edge %0d after chipset release", released_edges);
    if (dut.memory_reset && !dut.board.memory_wait) $fatal(1, "missing wait during memory reset");
    if (!dut.chip_reset && released_edges == 0) begin
      for (integer n = 0; n < 8192; n++) if (dut.zram[n] !== 8'hc7) $fatal(1, "missing Z80 RST 00h at %h", n);
    end
    if (no_sram && !dut.memory_reset && (dut.sram_ctrl != 0 || (req && (req_sram || (!addr[22] && |we)))))
      $fatal(1, "Puggsy enabled SRAM or wrote cartridge memory");
    if (was_held && (req || late || dut.last_access_valid || dut.prev_write || {dut.req_bank, dut.req_addr, data, we} !== held_payload))
      $fatal(1, "console memory state changed while held in reset");
    if (outstanding && !dut.memory_reset && addr !== previous_addr)
      $fatal(1, "mapped address changed during an SDRAM request");
    previous_addr <= addr;
    outstanding   <= req && !done && !dut.memory_reset;
    was_held      <= dut.memory_reset;
    held_payload  <= {dut.req_bank, dut.req_addr, data, we};
    if (dut.chip_reset) released_edges <= 0;
    else if (released_edges < 3) released_edges <= released_edges + 1;
  end
`ifdef MD_CHECK_VRAM
  row_monitor monitor (
      .clk       (clk),
      .cold      (dut.chip_reset),
      .open_col  (dut.board.vram1.open_col),
      .snapshot  (dut.board.vram1.snapshot),
      .shift     (dut.board.vram1.shift),
      .commit    (dut.board.vram1.write_commit),
      .row       (dut.board.vram1.row),
      .col       (dut.board.vram1.col),
      .payload   (dut.board.vram1.write_data),
      .copy_row  (dut.board.vram1.copy_row),
      .remain    (dut.board.vram1.blocks_remaining),
      .block_no  (dut.board.vram1.copy_block),
      .copy_d2   (dut.board.vram1.copy_valid_d2),
      .block_d2  (dut.board.vram1.block_d2),
      .serial_col(dut.board.vram1.serial_col),
      .rd        (dut.board.vram1.RD_o),
      .rd_valid  (!dut.board.vram1.RD_d),
      .sd        (dut.board.vram1.SD_o)
  );
`endif
  // Keep the host competing for slots throughout the SRAM program.
  always @(posedge clk) if (sram_test && ready && host_req == host_ack) host_req <= ~host_req;
  md_sdram #(
      .POWERUP(20)
  ) ctrl (
      .clk      (clk),
      .reset    (reset),
      .ready    (ready),
      .req      (req),
      .req_sram (req_sram),
      .addr     (addr),
      .wdata    (data),
      .we       (we),
      .done     (done),
      .rdata    (result),
      .host_req (host_req),
      .host_ack (host_ack),
      .host_addr(24'h400000),
      .host_data(32'd0),
      .host_we  (4'd0),
      .dq       (dq),
      .a        (a),
      .ba       (ba),
      .dqm      (dqm),
      .cs_n     (cmd[3]),
      .ras_n    (cmd[2]),
      .cas_n    (cmd[1]),
      .we_n     (cmd[0])
  );
  sdram_model #(
      .ROW_BITS(13)
  ) model (
      .clk(clk),
      .cmd(cmd),
      .a  (a),
      .ba (ba),
      .dqm(dqm),
      .dq (dq)
  );
  task automatic emit(input [15:0] word);
    model.mem[pc] = word;
    pc            = pc + 1;
  endtask
  // Match a source word to the VDP input latches, then check the
  // selected FIFO entry after its write enable has gone low. A stale
  // bus at the start of a transparent window can still recover.
  wire sample = dut.board.ym.vdp.w304;
  wire [3:0] fifo_en = {dut.board.ym.vdp.w293, dut.board.ym.vdp.w292, dut.board.ym.vdp.w291, dut.board.ym.vdp.w294};
  wire [15:0] fifo[0:3];
  assign fifo[0] = {dut.board.ym.vdp.l96, dut.board.ym.vdp.l97};
  assign fifo[1] = {dut.board.ym.vdp.l98, dut.board.ym.vdp.l99};
  assign fifo[2] = {dut.board.ym.vdp.l100, dut.board.ym.vdp.l101};
  assign fifo[3] = {dut.board.ym.vdp.l102, dut.board.ym.vdp.l103};
  // Track mapper writes independently in CPU byte addresses.
  reg  [ 3:0] banks                            [0:7];
  wire [23:0] cpu_addr = {dut.cart_addr, 1'b1};
  always @(posedge clk) begin
    if (dut.chip_reset) begin
      for (integer i = 0; i < 8; i++) banks[i] <= i[3:0];
    end else if (pages > 64 && dut.cart_lwr && cpu_addr >= 'ha130f3 && cpu_addr <= 'ha130ff)
      banks[cpu_addr[3:1]] <= dut.cart_data_wr[3:0];
  end
  wire [23:0] mapped = {2'b0, banks[cpu_addr[21:19]], cpu_addr[18:1]};
  wire [23:0] source = !dut.rom_access ? {9'h100, dut.wram_addr} : sram_test && !no_sram ? {9'h040, dut.cart_addr[14:0]} : pages > 64 ? mapped : dut.cart_addr % (pages * 32768);
  reg prev_sample = 0, pending = 0;
  reg  [ 3:0] prev_en = 0;
  wire [ 3:0] closed = prev_en & ~fifo_en;
  reg  [15:0] expected;
  reg  [23:0] sample_source;
  integer samples = 0, early_misses = 0, checked = 0, deferred = 0;
  always @(posedge clk) begin
    prev_sample <= sample;
    prev_en     <= fifo_en;
    if (!dut.chip_reset && dut.vdp_dma && ctrl.phase[0] && req && ctrl.refresh_pending && !ctrl.refresh_now)
      deferred <= deferred + 1;
    if (pending && |closed) begin
      for (integer i = 0; i < 4; i++) begin
        if (closed[i] && fifo[i] !== expected)
          $fatal(
              1,
              "VDP FIFO %0d mismatch at clock %0d source %h expected %h got %h",
              i,
              cycles,
              sample_source,
              expected,
              fifo[i]
          );
      end
      checked <= checked + 1;
      pending <= 0;
    end
    if (!dut.chip_reset && dut.vdp_dma && sample && !prev_sample && (dut.rom_access || dut.wram_read)) begin
      if (pending && closed == 0) $fatal(1, "DMA sample without FIFO write at clock %0d", cycles);
      if (sram_test && (!dut.rom_access || dut.cart_addr !== 'h100200 + samples || source !== source_base + samples))
        $fatal(1, "bad SRAM DMA source %h at word %0d", dut.cart_addr, samples);
      if (ssf2 && (!dut.rom_access || dut.cart_addr !== 'h1c0200 + samples || source !== source_base + samples))
        $fatal(1, "bad SSF2 DMA source %h at word %0d", dut.cart_addr, samples);
      if (mirror_test && (!dut.rom_access || dut.cart_addr !== 'h1f8200 + samples || source !== source_base + samples))
        $fatal(1, "bad mirrored DMA source %h at word %0d", dut.cart_addr, samples);
      samples <= samples + 1;
      if (dut.board.VD !== model.mem[source]) early_misses <= early_misses + 1;
      expected      <= model.mem[source];
      sample_source <= source;
      pending       <= 1;
    end
  end
  task automatic move(input [15:0] op, input [15:0] val, input [23:0] dest);
    emit(op);
    emit(val);
    emit({8'd0, dest[23:16]});
    emit(dest[15:0]);
  endtask
  task automatic ctrl_write(input [15:0] v);
    move('h33fc, v, 'hc00004);
  endtask
  // Compare both video prescalers to the unmodified VDP cells at every
  // master tick, including reset, DMA and test-register clock changes.
  wire [4:0] ref_div;
  wire [4:0] ref_next = {ref_div[3], ~ref_div[4], ref_div[0], ref_div[2], ~(ref_div[2] & ref_div[1])};
  for (genvar n = 0; n < 5; n++) begin : prescaler
    ym7101_dff original (
        .MCLK(clk),
        .clk (dut.board.MCLK_e),
        .inp (ref_next[n]),
        .rst (dut.board.ym.vdp.mclk_and1),
        .outp(ref_div[n])
    );
  end
  always @(posedge clk) begin
    if ({dut.board.ym.vdp.div4, dut.board.ym.vdp.div5} !== ref_div) $fatal(1, "VDP divider phase");
  end
  // Check the minimum launch-to-capture gaps used in the constraints.
  // nanoLatch can also be cleared outside T3 by reset or a bus error.
  reg  nano_written = 0;
  wire cpu_phase = !dut.board.cold && (dut.board.m68k.enPhi1 || dut.board.m68k.enPhi2);
  reg  previous_phase = 0;
  always @(posedge clk) begin
    if (nano_written && dut.board.m68k.enT3) $fatal(1, "nanoLatch to ALU flags spacing");
    nano_written <= dut.board.m68k.extReset || dut.board.m68k.rstUrom || dut.board.m68k.enT3;
    // The VDP test reset can change the divider while the 68000 runs.
    if (previous_phase && cpu_phase) $fatal(1, "Adjacent 68000 phases at tick %0d", cycles);
    previous_phase <= cpu_phase;
  end
  integer last_t4 = -100, last_t1 = -100, last_t3 = -100, last_z = -100;
  integer min_z = 100, min_rf = 100, min_t1 = 100, switches = 0;
  reg old_mode = 0, predicted_zclk = 0;
  reg previous_test_reset = 0, saw_external = 0, saw_test_reset = 0;
  wire external_reset = dut.board.ym.vdp.reset_ext;
  wire vdp_reset = dut.board.ym.vdp.reset_comb;
  // The T80 predicts the next clock from the previously latched test
  // selector. Check it against the actual divider outputs one tick later.
  wire selected_zclk = old_mode ? dut.board.ym.vdp.CLK1_o : dut.board.ym.vdp.mclk_clk5;
  always @(posedge clk) begin
    predicted_zclk <= dut.board.znext;
    old_mode       <= !external_reset && dut.board.ym.vdp.reg_test1[0];
    if (!dut.chip_reset && (predicted_zclk !== selected_zclk || dut.board.ZCLK !== selected_zclk))
      $fatal(1, "Z80 clock select at tick %0d, mode %b", cycles, old_mode);
    previous_test_reset <= !external_reset && !dut.board.ym.vdp.w100;
    if (external_reset) saw_external <= 1;
    if (vdp_reset !== (external_reset || previous_test_reset)) $fatal(1, "VDP reset timing");
    if (!external_reset && vdp_reset) saw_test_reset <= 1;
  end
  always @(posedge clk) begin
    if (!dut.chip_reset) begin
      if (old_mode != dut.board.ym.vdp.reg_test1[0]) switches <= switches + 1;
      if (dut.board.m68k.enT4) last_t4 <= cycles;
      if (dut.board.m68k.enT1) begin
        if (cycles - last_t4 < 3 || cycles - last_t1 < 3) $fatal(1, "T1 spacing");
        if (cycles - last_t4 < min_rf) min_rf <= cycles - last_t4;
        if (cycles - last_t1 < min_t1) min_t1 <= cycles - last_t1;
        last_t1 <= cycles;
      end
      if (dut.board.m68k.enT3) begin
        if (cycles - last_t3 < 2 || cycles - last_t4 < 2) $fatal(1, "T3 spacing");
        last_t3 <= cycles;
      end
      if (dut.board.z80.cen) begin
        if (cycles - last_z < 3) $fatal(1, "T80 CEN spacing");
        if (dut.board.ZRES && cycles - last_z < min_z) min_z <= cycles - last_z;
        last_z <= cycles;
      end
    end
  end
  reg copied = 0, acknowledged = 0, high_word = 0, low_word = 0;
  reg         z80_passed = 0;
  wire        dma_complete = !z80_passed && copied && dut.zram_we && dut.zram_addr == 13'h1234 && dut.board.ZBAK;
  // The 1024-word DMA fills columns 0..7 of every row. Each of the
  // 32 two-bit slices stores its share of one word from each row.
  reg  [31:0] verified = 0;
  for (genvar part = 0; part < 32; part++) begin : verify_slice
    localparam integer word_offset = (part / 16) * 512 + (part / 8) % 2;
    localparam integer bit_index   = (part % 8) * 2;
    always @(negedge clk) begin
      if (dma_complete) begin
        for (integer row = 0; row < 256; row++) begin
          if (dut.board.vram1.bits[part].part.mem[row*32] !== model.mem[source_base+word_offset+row*2][bit_index+:2])
            $fatal(1, "VRAM slice %0d mismatch in row %0d", part, row);
        end
        verified[part] <= 1;
      end
    end
  end
`ifdef MD_CHECK_VRAM
  reg last_h40 = 0;
  integer width_changes = 0, visible_changes = 0;
  always @(posedge clk) begin
    last_h40 <= dut.h40;
    if (z80_passed && last_h40 != dut.h40) begin
      width_changes <= width_changes + 1;
      if (dut.active_v && dut.active_h) visible_changes <= visible_changes + 1;
    end
    if (done && addr == 'h40200c && we == 3 && data == 'h7123) begin
      if (!z80_passed || late || width_changes != 128) $fatal(1, "VDP width change coverage");
      if (visible_changes < 8) $fatal(1, "too few switches during active display");
      $display("%0d H32/H40 switches passed including %0d during active display", width_changes, visible_changes);
      $finish;
    end
  end
`endif
  always @(posedge clk) begin
    if (dut.vdp_dma && ctrl.phase[0] && ctrl.refresh_now) begin
      refreshes <= refreshes + 1;
      if (req) blocked <= blocked + 1;
    end
    if (dut.launch) request_cycle <= cycles;
    if (dut.vdp_dma && done && cycles - request_cycle > max_latency) max_latency <= cycles - request_cycle;
    if (sram_test && done && !addr[22] && |we) begin
      if (!req_sram || (sram_writes < 3 && addr != 'h200008)) $fatal(1, "unexpected cartridge write to %h", addr);
      if (sram_writes > 0) begin
        if (request_cycle - last_issue < 4 * 14) $fatal(1, "SRAM writes less than four CPU clocks apart");
        if (request_cycle - last_issue < min_issue_gap) min_issue_gap <= request_cycle - last_issue;
        if (cycles - last_write < min_write_gap) min_write_gap <= cycles - last_write;
      end
      last_issue <= request_cycle;
      last_write <= cycles;
      case (sram_writes)
        0: if (we != 3 || data != 'h1234) $fatal(1, "bad SRAM word write");
        1: if (we != 1 || data[7:0] != 'h56) $fatal(1, "bad SRAM odd write");
        2: if (we != 2 || data[15:8] != 'hab) $fatal(1, "bad SRAM even write");
        default:
        if (sram_writes >= 19 || we != 3 || addr != 'h200080 + sram_writes - 3)
          $fatal(1, "bad MOVEM write to %h", addr);
      endcase
      sram_writes <= sram_writes + 1;
    end
    if (!external_rom && done && addr == 'h402009 && we == 3) begin
      if (data !== 16'h1234 || late) $fatal(1, "bad WRAM copy %h", data);
      if (sram_test && no_sram) begin
        if (model.mem['h802010] !== 16'hface || model.mem['h802011] !== 16'hface)
          $fatal(1, "Puggsy lost the ROM mirror at $200010");
        $display("Puggsy ROM mirror survived SRAM control and cartridge writes");
      end else if (sram_test) begin
        $display("SRAM=%h ROM=%h readback=%h disabled=%h", model.mem['h200008], model.mem['h100008],
                 model.mem['h802010], model.mem['h802011]);
        if (sram_writes != 19 || model.mem['h5f8008] !== 16'hab56) $fatal(1, "missing SRAM writes or bad mirror");
        for (integer n = 0; n < 16; n++) begin
          if (model.mem['h200080+n] !== (n[0] ? (n / 2 + 1) : 0) || model.mem['h5f8080+n] !== model.mem['h200080+n])
            $fatal(1, "MOVEM SRAM or mirror mismatch at word %0d", n);
        end
        $display("SRAM mirror passed, %0d writes, minimum gaps in fclk ticks, issue=%0d done=%0d", sram_writes,
                 min_issue_gap, min_write_gap);
        if (model.mem['h200008] !== 16'hab56 || model.mem['h100008] !== 16'hd00d || model.mem['h802010] !== 16'hab56 ||
            model.mem['h802011] !== (pages == 64 ? 16'hd00d : 16'hface))
          $fatal(1, "SRAM failure");
      end
      $display("CPU read/write passed");
      copied <= 1;
    end
    if (done && we == 3 && addr == 'h40200a) high_word <= data == 16'h1234;
    if (done && we == 3 && addr == 'h40200b) low_word <= data == 16'haa56;
    if (copied && !dut.board.ZBAK) acknowledged <= 1;
    if (dma_complete) begin
      if ($test$plusargs("reload") && !restarted) $fatal(1, "reload was not exercised");
      if (!(&verified)) $fatal(1, "Missing registered VRAM slice checks");
      if (dut.h40 != $test$plusargs("h40")) $fatal(1, "unexpected VDP mode");
      if (samples != 1024 || checked != samples)
        $fatal(1, "DMA coverage %0d samples %0d FIFO writes", samples, checked);
      $display("DMA FIFO words=%0d early_misses=%0d deferred=%0d", checked, early_misses, deferred);
      if (mirror_test) $display("68000 fetch at $3f0100 and DMA at $3f0400 passed for %0d KiB ROM", pages * 64);
      if (refreshes == 0) $fatal(1, "no refresh during DMA");
      if (blocked != 0 || max_latency > 15) $fatal(1, "DMA missed an SDRAM slot");
      $display("1024-word %s to VRAM DMA passed at offset %0d H40=%0d refreshes=%0d blocked=%0d max=%0d",
               sram_test && !no_sram ? "SRAM" : work_ram ? "WRAM" : " ROM", delay_ticks, dut.h40, refreshes, blocked,
               max_latency);
      if (!high_word || !low_word) $fatal(1, "68000 byte/long register write");
      if (last_z < 0 || last_t4 < 0 || last_t3 < 0 || last_t1 < 0) $fatal(1, "missing CPU phase");
      $display("CPU phases and partial register update passed");
      if (late) $fatal(1, "overlapping console requests");
      if (dut.zram_wdata !== 8'h5a || !acknowledged) $fatal(1, "Z80 data or bus handoff");
      $display("68000 to Z80 bus handoff and Z80 program passed");
      z80_passed <= 1;
`ifndef MD_CHECK_VRAM
      if (dma_only) $finish;
`endif
    end
    if (!external_rom && saw_test_reset && !vdp_reset && done && addr == 'h40200c && we == 3) begin
      if (!saw_external || switches != 1200 || data !== 'h5aa5) $fatal(1, "reset coverage");
      if (!z80_passed || late) $fatal(1, "incomplete Z80 program or overlapping request");
      $display("External and software VDP resets and post-reset WRAM write passed");
      $display("VDP clock switches %0d, minimum gaps T80 %0d, T4 to T1 %0d, T1 to T1 %0d", switches, min_z, min_rf,
               min_t1);
      $finish;
    end
  end
  task automatic make_program;
    // In the mirror test, run the program and DMA from the last page
    // of the 4 MiB bus window. Only populate the last physical ROM page.
    integer page_base;
    page_base   = mirror_test ? (pages - 1) * 32768 : 0;
    source_base = work_ram ? 'h803000 : page_base + 'h200;
    pc          = 0;
    emit('h00ff);
    emit('hff00);
    emit(mirror_test ? 'h003f : 0);
    emit('h0100);
    pc = page_base + 'h80;
    if (sram_test) begin
      // Keep distinguishable ROM contents under the window and in the small ROM mirror.
      model.mem['h100008] = 16'hd00d;
      model.mem[8]        = 16'hface;
      source_base         = no_sram ? 'h200 : 'h200200;
      if (pages == 64) begin
        move('h33fc, 'hbeef, 'h200010);
        move('h13fc, 1, 'ha130f1);
      end
      move('h33fc, 'h1234, 'h200010);
      move('h13fc, 'h56, 'h200011);
      move('h13fc, 'hab, 'h200010);
      move('h13fc, 3, 'ha130f1);
      move('h33fc, 'hbeef, 'h200010);
      emit('h3039);
      emit('h0020);
      emit('h0010);
      emit('h33c0);
      emit('h00ff);
      emit('h0020);
      move('h13fc, 0, 'ha130f1);
      emit('h3039);
      emit('h0020);
      emit('h0010);
      emit('h33c0);
      emit('h00ff);
      emit('h0022);
      // Re-enable SRAM for a VDP DMA from $200400.
      move('h13fc, 1, 'ha130f1);
      // MOVEM.L D0-D7,(A0) streams 16 words without intervening opcode fetches.
      emit('h207c);  // MOVEA.L #$200100,A0
      emit('h0020);
      emit('h0100);
      for (integer n = 0; n < 8; n++) emit('h7001 + n * 'h201);  // MOVEQ #n+1,Dn
      emit('h48d0);
      emit('h00ff);
    end
    if (ssf2) begin
      // Fetch code from bank 8 via slot 6, then DMA bank 9 via slot 7.
      move('h13fc, 1, 'ha130f1);  // Slot zero must stay fixed.
      move('h13fc, 8, 'ha130fd);
      move('h13fc, 9, 'ha130ff);
      emit('h4ef9);
      emit('h0030);
      emit('h0100);
      pc          = 'h200080;
      source_base = 'h240200;
    end
    // MOVE.W #$1234,$ff0010 / MOVE.W $ff0010,D0 / MOVE.W D0,$ff0012
    move('h33fc, 'h1234, 'hff0010);
    emit('h3039);
    emit('h00ff);
    emit('h0010);
    emit('h33c0);
    emit('h00ff);
    emit('h0012);
    // MOVE.L #$1234aaaa,D1 / MOVE.B #$56,D1 / MOVE.L D1,$ff0014
    emit('h223c);
    emit('h1234);
    emit('haaaa);
    emit('h123c);
    emit('h0056);
    emit('h23c1);
    emit('h00ff);
    emit('h0014);
    // Enable Mode 5 and DMA. Cross a 512-word boundary while refresh
    // competes with the DMA reader for SDRAM slots.
    ctrl_write('h8004);
`ifdef MD_CHECK_VRAM
    ctrl_write('h8154);
`else
    ctrl_write('h8114);
`endif
    if ($test$plusargs("h40")) ctrl_write('h8c81);
    ctrl_write('h8f02);
    ctrl_write('h9300);
    ctrl_write('h9404);
    ctrl_write('h9500);
    ctrl_write(work_ram ? 'h9690 : (mirror_test ? 'h9682 : 'h9602));
    ctrl_write(sram_test ? 'h9710 : ssf2 ? 'h971c : work_ram ? 'h977f : (mirror_test ? 'h971f : 'h9700));
    ctrl_write('h4000);
    ctrl_write('h0080);
    repeat (16) emit('h4e71);
    for (integer n = 0; n < 1024; n = n + 1) model.mem[source_base+n] = 16'h8170 + n * 257;
    // Request the sound bus, release reset and install LD A,$5A /
    // LD ($1234),A / HALT. Assert reset again before releasing the bus.
    move('h33fc, 'h0100, 'ha11100);
    move('h33fc, 'h0100, 'ha11200);
    repeat (16) emit('h4e71);
    move('h13fc, 'h3e, 'ha00000);
    move('h13fc, 'h5a, 'ha00001);
    move('h13fc, 'h32, 'ha00002);
    move('h13fc, 'h34, 'ha00003);
    move('h13fc, 'h12, 'ha00004);
    move('h13fc, 'h76, 'ha00005);
    move('h33fc, 0, 'ha11200);
    repeat (8) emit('h4e71);
    move('h33fc, 0, 'ha11100);
    move('h33fc, 'h0100, 'ha11200);
    // Keep the clock test beyond the DMA source. Alternate the Z80
    // divider and the 68000 clock through real test-register writes.
    emit('h4ef9);
    emit(0);
    emit('h1000);
    pc = 'h800;
    repeat (48) emit('h4e71);
`ifdef MD_CHECK_VRAM
    // Vary the interval so width changes land at different dot phases.
    for (integer n = 0; n < 128; n++) begin
      repeat (56 + n % 23) emit('h4e71);
      ctrl_write(n[0] == $test$plusargs("h40") ? 'h8c81 : 'h8c00);
    end
    move('h33fc, 'h7123, 'hff0018);
`else
    move('h33fc, 'h0100, 'hc00018);
    for (integer n = 0; n < 600; n = n + 1) begin
      repeat (n % 5) emit('h4e71);
      move('h33fc, 1, 'hc0001c);
      repeat (n % 7) emit('h4e71);
      move('h33fc, 0, 'hc0001c);
    end
    // Test selector F drives the VDP reset. Confirm that CPU execution
    // continues after the pulse, including a new WRAM transaction.
    move('h33fc, 'h0f00, 'hc00018);
    move('h33fc, 0, 'hc0001c);
    repeat (16) emit('h4e71);
    move('h33fc, 'h5aa5, 'hff0018);
`endif
    emit('h60fe);
    emit('h4e71);
  endtask
  initial begin
    dma_only = $value$plusargs("phase=%d", delay_ticks);
    if (delay_ticks < 0 || delay_ticks > 7) $fatal(1, "Phase must be in [0,7]");
    phase_offset = delay_ticks;
    work_ram     = $test$plusargs("work");
    external_rom = $value$plusargs("ROM=%s", rom_path);
    mirror_test  = $value$plusargs("pages=%d", pages);
    if (mirror_test && (work_ram || external_rom || pages < 1 || pages > 64 || (pages & (pages - 1)) != 0))
      $fatal(1, "Use a power of two from 1 to 64 pages for synthetic ROM DMA");
    ssf2 = $test$plusargs("ssf2");
    if (ssf2) pages = 128;
    sram_test = $test$plusargs("sram");
    if (sram_test && (ssf2 || work_ram || mirror_test || external_rom)) $fatal(1, "Use +sram alone or with +large");
    if (sram_test) pages = $test$plusargs("large") ? 64 : 32;
    if (external_rom) begin
      integer fd, bytes;
      fd = $fopen(rom_path, "rb");
      if (!fd) $fatal(1, "Cannot open %s", rom_path);
      bytes = $fread(model.mem, fd, 0, 4194304);
      if (bytes < 8 || bytes[0] || $fgetc(fd) != -1) $fatal(1, "Expected raw even-length ROM up to 8 MiB");
      while (pages * 65536 < bytes) pages = pages * 2;
      $fclose(fd);
      if (!$value$plusargs("cycles=%d", run_cycles)) run_cycles = 300000000;
    end else make_program();
    if ($test$plusargs("reload") && !external_rom) run_cycles = 5000000;
    for (cycles = 0; cycles < run_cycles; cycles = cycles + 1) begin
      // MCLK_e runs through reset. Preserve the starting polarity of
      // the recorded ROM traces and the original synthetic phase sweep.
      if (cycles == (external_rom ? 60 : 61)) reset = 0;
      reload = $test$plusargs("reload") && !restarted && req && !done;
      if (reload) begin
        restarted = 1;
        $display("Resetting console with an outstanding request at tick %0d", cycles);
      end
      // Match the SDRAM model's 182-tick period used by boot and memory.
      #91 clk = 1;
      #91 clk = 0;
    end
    if (external_rom) begin
      $display("DMA samples=%0d early_misses=%0d FIFO words=%0d deferred=%0d blocked=%0d", samples, early_misses,
               checked, deferred, blocked);
      if (!checked || late) $fatal(1, "No FIFO coverage or overlapping requests");
      $finish;
    end else
      $fatal(
          1,
          "timeout copy=%d ack=%d ZRES=%b ZA=%h ZRAM=%x%x%x%x%x%x",
          copied,
          acknowledged,
          dut.board.ZRES,
          dut.zram_addr,
          dut.zram[0],
          dut.zram[1],
          dut.zram[2],
          dut.zram[3],
          dut.zram[4],
          dut.zram[5]
      );
  end
endmodule
// @formatter: verible
