// Feed the real SERV image through the flash pins. Check SDRAM before
// the first instruction, then wait for the firmware to access SD.
module boot_tb;
  reg f = 0, m = 0, reset = 1;
  // The physical clock ratio sweeps through all 91 relative phases.
  always #91 f = ~f;
  always #456 m = ~m;
  wire ready, run, accept, rv_ready, req, ack;
  reg s0_n = 1;
  wire rst_sdram_n, rst_mclk_n, rst_fclk_n, rst_hclk_n, rst_uclk_n, serv_reset;
  rst_sync resets (
      .clk_fclk   (f),
      .clk_mclk   (m),
      .clk_hclk   (m),
      .clk_uclk   (m),
      .pll_lock   (!reset),
      .sdram_ready(ready),
      .rst_sdram_n(rst_sdram_n),
      .rst_mclk_n (rst_mclk_n),
      .rst_fclk_n (rst_fclk_n),
      .rst_hclk_n (rst_hclk_n),
      .rst_uclk_n (rst_uclk_n)
  );
  wire [23:0] addr;
  wire [15:0] data, q, dq;
  wire [1:0] we, ba, dqm;
  wire [ 3:0] cmd;
  wire [12:0] a;
  wire loading, valid, abort_load, fm_port0, rv_valid;
  wire [ 6:0] rom_mask;
  wire [ 7:0] payload;
  wire [22:0] rv_addr;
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
      .hresetn       (rst_hclk_n),
      .joy1          (12'd0),
      .joy2          (12'd0),
      .overlay_x     (8'd0),
      .overlay_y     (8'd0),
      .rom_loading   (loading),
      .abort_load    (abort_load),
      .fm_port0      (fm_port0),
      .rom_mask      (rom_mask),
      .rom_do        (payload),
      .rom_do_ready  (accept),
      .rom_do_valid  (valid),
      .rv_valid      (rv_valid),
      .rv_ready      (rv_ready),
      .rv_addr       (rv_addr),
      .rv_wstrb      (be),
      .rv_wdata      (wd),
      .rv_rdata      (rv_q),
      .flash_spi_cs_n(cs),
      .flash_spi_clk (sck),
      .flash_spi_miso(miso),
      .flash_spi_mosi(mosi),
      .sd_clk        (sd_clk),
      .sd_dat0       (1'b1),
      .uart_rx       (1'b1)
  );
  md_host host (
      .clk       (m),
      .reset     (!rst_mclk_n),
      .s0_n      (s0_n),
      .serv_reset(serv_reset),
      .loading   (loading),
      .abort_load(abort_load),
      .valid     (valid),
      .byte_in   (payload),
      .accept    (accept),
      .run       (run),
      .rv_valid  (rv_valid),
      .rv_addr   (rv_addr),
      .rv_data   (wd),
      .rv_we     (be),
      .rv_ready  (rv_ready),
      .rv_q      (rv_q),
      .req       (req),
      .addr      (addr),
      .data      (data),
      .we        (we),
      .ack       (ack),
      .q         (q)
  );
  md_sdram #(
      .POWERUP(20)
  ) ctrl (
      .clk      (f),
      .reset    (!rst_sdram_n),
      .ready    (ready),
      .req      (1'b0),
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
      .ROW_BITS(10)
  ) model (
      .clk(f),
      .cmd(cmd),
      .a  (a),
      .ba (ba),
      .dqm(dqm),
      .dq (dq)
  );
  // Flash pulses valid, but each active byte lane and the address must
  // stay stable until acknowledgement. Read cycles have no write data.
  wire [15:0] write_bytes = data & {{8{we[1]}}, {8{we[0]}}};
  reg  [41:0] held;
  reg         prev_req = 0;
  // Each modeled bank has 1024 rows of 512 words. Check the full
  // request address as well, since the model omits the upper row bits.
  localparam integer WRAM_BASE  = 2 * 1024 * 512;
  localparam integer WRAM_WORDS = 32768;
  integer       wram_writes = 0;
  time          clear_start;
  reg     [7:0] last_config = 0;
  reg           was_loading = 0;
  always @(posedge m) begin
    if (ready) begin
      if ({rom_mask, fm_port0} !== last_config && !(was_loading && !loading && !abort_load && !run))
        $fatal(1, "cartridge settings changed outside a commit under reset");
      last_config <= {rom_mask, fm_port0};
      was_loading <= loading;
    end
    prev_req <= req;
    if (prev_req != req) held <= {addr, write_bytes, we};
    else if (host.state != 0 && held !== {addr, write_bytes, we})
      $fatal(1, "boot payload changed from %h to %h before ack", held, {addr, write_bytes, we});
    if (prev_req != req && addr[23:22] == 2'b10) begin
      if (!loading || run || we !== 2'b11 || data !== 0 || addr[21:0] !== wram_writes % WRAM_WORDS)
        $fatal(1, "unexpected WRAM request at %h data %h mask %b", addr, data, we);
      if (addr[21:0] == 0) clear_start <= $time;
      if (addr[21:0] == WRAM_WORDS - 1)
        $display("WRAM first to last write request in %0d SERV clocks", ($time - clear_start) / 912);
      wram_writes <= wram_writes + 1;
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
        case (updates % 3)
          0: if (status_line !== "0/1K [#####-----------") $fatal(1, "bad header progress");
          1: if (status_line !== "1/1K [###############-") $fatal(1, "bad bulk progress");
          2: if (status_line !== "1/1K [################") $fatal(1, "bad tail progress");
        endcase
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
    if (!$test$plusargs("stream")) begin
      // Restart while the very first flash byte is crossing to SDRAM.
      wait (req && !ack);
      @(negedge m);
      s0_n = 0;
      wait (serv_reset);
      if (!req || !ack || !ready) $fatal(1, "lost flash write during S0");
      repeat (16) @(negedge m);
      s0_n = 1;
      wait (!serv_reset);
      $display("S0 during flash write preserved the SDRAM handshake");
    end
    wait (io.flash_loaded);
    for (i = 0; i < 131072; i = i + 1)
    if (model.mem[524288+i] !== {image[2*i+1], image[2*i]})
      $fatal(1, "flash mismatch at %h got %h expected %h", 2 * i, model.mem[524288+i], {image[2*i+1], image[2*i]});
    $display("SPI flash to SDRAM passed (%0d firmware bytes)", bytes);
    if ($test$plusargs("stream")) begin
      for (integer pass = 0; pass < 3; pass++) begin
        // Simulate RAM left dirty by the preceding game.
        for (i = 0; i <= WRAM_WORDS; i++) model.mem[WRAM_BASE+i] = 16'ha500 + pass;
        wait ((loading && valid) || abort_load || run);
        if (run || abort_load || {rom_mask, fm_port0} !== (pass == 0 ? 8'hfe : {7'd0, pass == 1}))
          $fatal(1, "previous cartridge settings lost on start %0d", pass);
        wait (run || abort_load);
        if (abort_load || host.cart_word_count !== 770 || rom_mask !== 0 || fm_port0 !== (pass != 1))
          $fatal(1, "bad load %0d, words %0d mask %h FM mode %b", pass, host.cart_word_count, rom_mask, fm_port0);
        if (updates != 3 * (pass + 1)) $fatal(1, "bad progress update count %0d", updates);
        if (wram_writes != WRAM_WORDS * (pass + 1)) $fatal(1, "incomplete WRAM clear");
        for (i = 0; i < WRAM_WORDS; i++)
        if (model.mem[WRAM_BASE+i] !== 0) $fatal(1, "dirty WRAM word %0d on load %0d", i, pass);
        if (model.mem[WRAM_BASE+WRAM_WORDS] !== 16'ha500 + pass) $fatal(1, "WRAM overrun");
        for (i = 0; i < 256; i = i + 1) begin
          reg [15:0] header;
          case (i)
            193: header = 16'h0054;
            194: header = 16'h2d34;
            195: header = 16'h3430;
            196: header = 16'h3136;
            197: header = pass == 1 ? 16'h5800 : 16'h2000;
            default: header = 0;
          endcase
          if (model.mem[i] !== header) $fatal(1, "bad header word %d", i);
          if (model.mem[256+2*i] !== (16'h1234 ^ {2{i[7:0]}}) || model.mem[257+2*i] !== (16'h5678 ^ {2{i[7:0]}}))
            $fatal(1, "bad stream word %d", i);
        end
        if (model.mem[768] !== 16'habcd || model.mem[769] !== 16'hffff) $fatal(1, "bad ROM tail");
        $display("SERV cartridge %0d, words %0d FM mode %b", pass, host.cart_word_count, fm_port0);
        if (pass < 2) wait (!run);
      end
      $display("SERV FatFs BIN/MD/GEN reloads, WRAM clearing, OSD progress, ROM mask and FM control passed");
      $finish;
    end
    wait (io.id_reg_sel);
    if (io.ext_rdata !== 4) $fatal(1, "bad core id");
    @(posedge sd_clk);
    if (run) $fatal(1, "console started without ROM");
    $display("SERV firmware boot through first SD clock passed");
    $finish;
  end
  initial begin
    repeat (36000000) @(posedge m);
    $fatal(1, "SERV timeout flash=%b addr=%h", io.flash_loaded, rv_addr);
  end
endmodule
// @formatter: verible
