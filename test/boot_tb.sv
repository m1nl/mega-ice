// Feed the real SERV image through the flash pins. Check SDRAM before
// the first instruction, then wait for the firmware to access SD.
module boot_tb;
  reg f = 0, m = 0, reset = 1;
  // The physical clock ratio sweeps through all 91 relative phases.
  always #91 f = ~f;
  always #456 m = ~m;
  wire ready, run, rv_ready, req, ack;
  reg s0_n = 1;
  reg s1_n = 1;
  wire rst_sdram_n, rst_mclk_n, rst_fclk_n, rst_hclk_n, rst_uclk_n, serv_reset;
  wire flash_reset, flash_loaded;
  rst_sync resets (
      .clk_fclk   (f),
      .clk_mclk   (m),
      .clk_hclk   (m),
      .clk_uclk   (m),
      .pll1_lock  (!reset),
      .pll2_lock  (!reset),
      .sdram_ready(ready),
      .rst_sdram_n(rst_sdram_n),
      .rst_mclk_n (rst_mclk_n),
      .rst_fclk_n (rst_fclk_n),
      .rst_hclk_n (rst_hclk_n),
      .rst_uclk_n (rst_uclk_n)
  );
  wire [23:0] addr;
  wire [31:0] data, q;
  wire [15:0] dq;
  wire [ 3:0] we;
  wire [1:0] ba, dqm;
  wire [ 3:0] cmd;
  wire [12:0] a;
  wire loading, abort_load, fm_port0, no_sram, rv_valid;
  wire [ 6:0] rom_mask;
  wire [23:0] rv_addr;
  wire [31:0] wd, rv_q;
  wire [3:0] be;
  wire cs, sck, mosi, sd_clk;
  reg     [ 7:0] image       [0:262143];
  reg     [31:0] command = 0;
  integer        nbits = 0;
  always @(posedge sck or posedge cs) begin
    if (cs) begin
      nbits   <= 0;
      command <= 0;
    end else begin
      if (nbits < 32) command <= {command[30:0], mosi};
      nbits <= nbits + 1;
    end
  end
  wire miso = nbits >= 32 && command == 32'h03500000 ? image[(nbits-32)>>3][7-nbits%8] : 1'b1;
  iosys_serv #(
      .CORE_ID(4),
      .FREQ(21428571)
  ) io (
      .clk           (m),
      .hclk          (m),
      .resetn        (!serv_reset),
      .flash_resetn  (!flash_reset),
      .hresetn       (rst_hclk_n),
      .joy1          (12'd0),
      .joy2          (12'd0),
      .overlay_x     (8'd0),
      .overlay_y     (8'd0),
      .rom_loading   (loading),
      .abort_load    (abort_load),
      .fm_port0      (fm_port0),
      .no_sram       (no_sram),
      .rom_mask      (rom_mask),
      .rv_valid      (rv_valid),
      .rv_ready      (rv_ready),
      .rv_addr       (rv_addr),
      .rv_wstrb      (be),
      .rv_wdata      (wd),
      .rv_rdata      (rv_q),
      .flash_loaded  (flash_loaded),
      .flash_spi_cs_n(cs),
      .flash_spi_clk (sck),
      .flash_spi_miso(miso),
      .flash_spi_mosi(mosi),
      .sd_clk        (sd_clk),
      .sd_dat0       (1'b1),
      .uart_rx       (1'b1)
  );
  md_host host (
      .clk         (m),
      .reset       (!rst_mclk_n),
      .s0_n        (s0_n),
      .s1_n        (s1_n),
      .flash_loaded(flash_loaded),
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
      .POWERUP(22000)
  ) ctrl (
      .clk      (f),
      .reset    (!rst_sdram_n),
      .ready    (ready),
      .req      (1'b0),
      .req_sram (1'b0),
      .addr     (23'd0),
      .wdata    (16'd0),
      .we       (2'd0),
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
  sdram_model #(
      .ROW_BITS(13)
  ) model (
      .clk(f),
      .cmd(cmd),
      .a  (a),
      .ba (ba),
      .dqm(dqm),
      .dq (dq)
  );
  // Count completed writes independently of the SPI stream.
  integer boot_words = 0;
  always @(posedge m) begin
    if (flash_reset) begin
      boot_words <= 0;
    end else if (!flash_loaded) begin
      if (host.busy && !rv_valid) $fatal(1, "boot request dropped before ack");
      if (rv_valid && (sck || cs)) $fatal(1, "SPI not paused during boot request");
      if (rv_ready) begin
        if (!rv_valid || be !== 4'hf) $fatal(1, "expected full-word boot write at ack");
        if (rv_addr != 4 * boot_words || nbits != 32 * (boot_words + 2))
          $fatal(1, "wrong boot write address or SPI byte count");
        boot_words <= boot_words + 1;
      end
    end
  end
  // Read cycles have no write data.
  wire [31:0] write_bytes = data & {{8{we[3]}}, {8{we[2]}}, {8{we[1]}}, {8{we[0]}}};
  reg  [59:0] held;
  reg         prev_req = 0;
  // Retain every row so cartridge SRAM cannot alias the ROM header.
  localparam integer SRAM_BASE   = 'h200000;
  localparam integer SERV_BASE   = 'h400000;
  localparam integer MIRROR_BASE = 'h5f8000;
  localparam integer WRAM_BASE   = 'h800000;
  localparam integer WRAM_WORDS  = 32768;
  integer       wram_halfwords = 0;
  integer       cart_bytes = 0;
  time          clear_start;
  wire    [8:0] cart_config = {rom_mask, no_sram, fm_port0};
  reg     [8:0] last_config = 0;
  reg           was_loading = 0;
  always @(posedge m) begin
    if (ready) begin
      if (cart_config !== last_config && !(was_loading && !loading && !abort_load && !run))
        $fatal(1, "cartridge settings changed outside a commit under reset");
      last_config <= cart_config;
      was_loading <= loading;
    end
    prev_req <= req;
    if (prev_req != req) held <= {addr, write_bytes, we};
    else if (host.busy && held !== {addr, write_bytes, we})
      $fatal(1, "boot payload changed from %h to %h before ack", held, {addr, write_bytes, we});
    if (loading && !was_loading) cart_bytes <= 0;
    if (prev_req != req && addr[23:22] == 2'b00) begin
      if (!loading || run) $fatal(1, "bad cartridge access at %h", addr);
      if (addr < 770) cart_bytes <= cart_bytes + we[0] + we[1] + we[2] + we[3];
      else if (addr < SRAM_BASE || addr >= SRAM_BASE + 32768 || we !== 4'hf)
        $fatal(1, "bad SRAM initialization at %h", addr);
    end
    if (prev_req != req && addr[23:22] == 2'b10) begin
      if (!loading || run || we !== 4'hf || data !== 0 || addr[21:0] !== wram_halfwords % WRAM_WORDS)
        $fatal(1, "unexpected WRAM request at %h data %h mask %b", addr, data, we);
      if (addr[21:0] == 0) clear_start <= $time;
      if (addr[21:0] == WRAM_WORDS - 2)
        $display("WRAM first to last write request in %0d SERV clocks", ($time - clear_start) / 912);
      wram_halfwords <= wram_halfwords + 2;
    end
  end
  // Capture the last 23 characters written to the status row. These
  // test files have one-digit KiB counts and a 16-cell progress bar.
  reg     [8*22-1:0] status_line;
  integer            updates = 0;
  always @(posedge m) begin
    if (loading && io.textdisp_reg_char_sel && io.ext_wstrb[0] && io.ext_wdata[15:8] == 27) begin
      status_line <= {status_line[8*21-1:0], io.ext_wdata[7:0]};
      if (io.ext_wdata[7:0] == "]") begin
        if (io.ext_wdata[20:16] != 24) $fatal(1, "wrong progress position");
        if (status_line !== "1/1K [################") $fatal(1, "bad ROM progress");
        updates <= updates + 1;
      end
    end
  end
  integer file, bytes, i;
  initial begin
    if ($test$plusargs("stream")) file = $fopen("../../firmware/stream.bin", "rb");
    else file = $fopen("../../firmware/firmware.bin", "rb");
    if (!file) $fatal(1, "no firmware");
    bytes = $fread(image, file);
    $fclose(file);
    if (bytes < 4 || bytes > 262144) $fatal(1, "invalid firmware length");
    for (i = bytes; i < 262144; i = i + 1) image[i] = 8'hff;
    repeat (20) @(negedge f);
    reset = 0;
    if (!$test$plusargs("stream") && !$test$plusargs("cold")) begin
      // Restart while the first flash word is crossing to SDRAM.
      wait (req && !ack);
      @(negedge m);
      s0_n = 0;
      wait (serv_reset);
      if (!flash_reset || !req || !ack || !ready) $fatal(1, "lost flash write during S0");
      repeat (16) @(negedge m);
      s0_n = 1;
      wait (!serv_reset);
      $display("S0 during flash write preserved the SDRAM handshake");
      wait (boot_words == 2);
      @(negedge m);
      s1_n = 0;
      repeat (16) begin
        @(negedge m);
        if (flash_reset || serv_reset || cs) $fatal(1, "S1 interrupted flash copy");
      end
      s1_n = 1;
    end
    wait (flash_loaded);
    if (boot_words != 65536 || !cs) $fatal(1, "boot failed after %0d words", boot_words);
    for (i = 0; i < 131072; i = i + 1)
    if (model.mem[SERV_BASE+i] !== {image[2*i], image[2*i+1]})
      $fatal(1, "flash mismatch at %h got %h expected %h", 2 * i, model.mem[SERV_BASE+i], {image[2*i], image[2*i+1]});
    $display("SPI flash to SDRAM passed (%0d firmware bytes)", bytes);
    if ($test$plusargs("stream")) begin
      for (integer pass = 0; pass < 3; pass++) begin
        reg [79:0] id_words;
        case (pass)
          0: id_words = {8'h00, "T-44016 ", 8'h00};
          1: id_words = {8'h00, "T-113016", 8'h00};
          2: id_words = {8'h00, " GM 0000", 8'h00};
        endcase
        // Simulate RAM left dirty by the preceding game.
        for (i = 0; i < 32768; i++) begin
          model.mem[SRAM_BASE+i]   = 16'h1234;
          model.mem[MIRROR_BASE+i] = 16'h5678;
        end
        for (i = 0; i <= WRAM_WORDS; i++) model.mem[WRAM_BASE+i] = 16'ha500 + pass;
        wait ((loading && rv_valid && rv_addr[23]) || abort_load || run);
        if (run || abort_load || cart_config !== (pass == 0 ? 9'h1fc : pass == 1 ? 9'd1 : 9'd2))
          $fatal(1, "previous cartridge settings lost on start %0d", pass);
        wait (run || abort_load);
        if (abort_load || cart_bytes !== 1540 || cart_config !== {7'd0, pass == 1, pass == 0})
          $fatal(1, "bad load %0d, bytes %0d config %h", pass, cart_bytes, cart_config);
        for (i = 0; i < 32768; i++) begin
          if (pass == 1) begin
            if (model.mem[SRAM_BASE+i] !== 16'h1234 || model.mem[MIRROR_BASE+i] !== 16'h5678)
              $fatal(1, "Puggsy touched SRAM or mirror at word %0d", i);
          end else if (model.mem[SRAM_BASE+i] !== (pass == 0 ? 16'hffff : 16'h0000) ||
                       model.mem[MIRROR_BASE+i] !== model.mem[SRAM_BASE+i])
            $fatal(1, "bad SRAM or mirror at word %0d on load %0d", i, pass);
        end
        if (updates != pass + 1) $fatal(1, "bad progress update count %0d", updates);
        if (wram_halfwords != WRAM_WORDS * (pass + 1)) $fatal(1, "incomplete WRAM clear");
        for (i = 0; i < WRAM_WORDS; i++)
        if (model.mem[WRAM_BASE+i] !== 0) $fatal(1, "dirty WRAM word %0d on load %0d", i, pass);
        if (model.mem[WRAM_BASE+WRAM_WORDS] !== 16'ha500 + pass) $fatal(1, "WRAM overrun");
        for (i = 0; i < 256; i = i + 1) begin
          reg [15:0] header;
          header = i >= 193 && i <= 197 ? id_words[16*(197-i)+:16] : 0;
          if (model.mem[i] !== header) $fatal(1, "bad header word %d", i);
          if (model.mem[256+2*i] !== (16'h1234 ^ {2{i[7:0]}}) || model.mem[257+2*i] !== (16'h5678 ^ {2{i[7:0]}}))
            $fatal(1, "bad stream word %d", i);
        end
        if (model.mem[768] !== 16'habcd || model.mem[769] !== 16'hffff) $fatal(1, "bad ROM tail");
        $display("SERV cartridge %0d, bytes %0d FM mode %b no SRAM %b", pass, cart_bytes, fm_port0, no_sram);
        if (pass < 2) wait (!run);
      end
      $display("SERV FatFs BIN/MD/GEN reloads, WRAM clearing, OSD progress, ROM mask and FM control passed");
      $finish;
    end
    if (!$test$plusargs("cold")) begin
      // Restart during a SERV access and check the first fetch after release.
      wait (host.busy && rv_addr != 0);
      @(negedge m);
      s1_n = 0;
      wait (serv_reset);
      repeat (16) begin
        @(negedge m);
        if (!serv_reset || flash_reset || !flash_loaded || !cs || sck || !ready || host.busy || req != ack)
          $fatal(1, "S1 disrupted flash or SDRAM");
      end
      s1_n = 1;
      wait (!serv_reset);
      wait (rv_valid && rv_ready);
      if (!flash_loaded || boot_words != 65536 || rv_addr != 0 || be != 0 || rv_q !== {image[3], image[2], image[1], image[0]})
        $fatal(1, "bad reset vector fetch after S1 at %h data %h", rv_addr, rv_q);
      $display("S1 restarted SERV from SDRAM without reloading flash");
    end
    wait (io.id_reg_sel);
    if (io.ext_rdata !== 4) $fatal(1, "bad core id");
    @(posedge sd_clk);
    if (run) $fatal(1, "console started without ROM");
    $display("SERV firmware boot through first SD clock passed");
    $finish;
  end
  initial begin
    repeat ($test$plusargs("stream") ? 100000000 : 36000000) @(posedge m);
    $fatal(1, "SERV timeout flash=%b addr=%h", flash_loaded, rv_addr);
  end
endmodule
// @formatter: verible
