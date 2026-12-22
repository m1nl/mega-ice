// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// ROM and work RAM share the console bus. Requests stay stable through done.
// req_addr[21] selects WRAM. Only the SDRAM address uses the SSF2 bank map.
module md_chip (
    input  wire        clk,
    input  wire        reset,
    input  wire        fm_port0,
    input  wire [ 6:0] rom_mask,
    input  wire [11:0] joy1,
    input  wire [11:0] joy2,
    output reg         req = 0,
    output wire [22:0] mem_addr,
    output reg  [15:0] req_data,
    output reg  [ 1:0] req_we,
    input  wire        done,
    input  wire [15:0] rdata,
    output reg         late = 0,
    output wire [23:0] rgb,
    output wire        hsync,
    output wire        vsync,
    output wire        active_h,
    output wire        active_v,
    output wire        h40,
    output wire        pixel,
    output wire [15:0] audio_l,
    output wire [15:0] audio_r
);
  // ---------------------------------------------------------------------------
  // Chipset reset and Z80 RAM initialization
  // ---------------------------------------------------------------------------
  reg [16:0] startup = 0;
  // Keep the 17-bit terminal count out of the bus and CPU reset paths.
  reg        initializing = 1;
  always @(posedge clk)
    if (reset) begin
      startup      <= 0;
      initializing <= 1;
    end else if (initializing) begin
      startup      <= startup + 1'b1;
      initializing <= startup != 17'h1fffe;
    end
  wire       cold = reset || initializing;
  // Hold the console request interface for three more fclk edges after
  // initializing falls. Reset assertion and the shift chain stay at 1x.
  reg  [2:0] memory_hold = 3'b111;
  always @(posedge clk)
    if (reset) memory_hold <= 3'b111;
    else memory_hold <= {memory_hold[1:0], initializing};
  wire        memory_reset = reset || memory_hold[2];

  // Sweep all 8 KiB through the normal write port while the Z80 is held.
  wire [12:0] za;
  wire [ 7:0] zd;
  wire        zw;
  reg  [ 7:0] zram                                   [0:8191]  /* synthesis syn_ramstyle="block_ram" */;
  reg  [ 7:0] zq;
  wire [12:0] zaddr = cold ? startup[12:0] : za;
  always @(posedge clk) begin
    if (cold || zw) zram[zaddr] <= cold ? 8'b0 : zd;
    zq <= zram[zaddr];
  end

  // ---------------------------------------------------------------------------
  // Console bus and VDP DMA
  // ---------------------------------------------------------------------------
  // The cartridge and WRAM buses carry word addresses. Compare logical
  // addresses here so the SSF2 lookup stays off the request launch path.
  wire [14:0] wa;
  wire [15:0] wd;
  wire [ 1:0] be;
  wire wr, rd, cs, oe, dma;
  wire [22:0] ca;
  wire        rom = cs && oe;
  // During DMA the work RAM address is driven before the actual RAS
  // read. Use the same early window as the cartridge. The board still
  // gates the returned word onto VD with the original RAM strobes.
  wire        dma_ram = dma && oe && (&ca[22:20]);
  wire        ram = rd || wr || dma_ram;
  wire        access = rom || ram;
  reg  [21:0] req_addr;
  // A16..A21 of the byte address select 64 KiB cartridge pages.
  wire [21:0] rom_addr = {1'b0, ca[20:15] & rom_mask[5:0], ca[14:0]};
  wire [21:0] ram_addr = {1'b1, 6'b0, wa};
  reg prev = 0, writing = 0;
  reg  [15:0] returned;
  // Compare both addresses while the VDP decodes CAS. Keep the late ROM
  // select after the comparisons, including when both strobes are active.
  wire        launch_rom = !prev || rom_addr != req_addr  /* synthesis syn_keep=1 */;
  wire        launch_ram = !prev || ram_addr != req_addr  /* synthesis syn_keep=1 */;
  wire        launch = (wr && !writing) || (rom ? launch_rom : (ram && launch_ram));
  always @(posedge clk) begin
    if (memory_reset) begin
      prev    <= 0;
      writing <= 0;
      req     <= 0;
      late    <= 0;
    end else begin
      // Leave the payload untouched while reset or a request is pending.
      // Across DMA gaps retain the last address for comparison.
      if (!req || done) begin
        if (access) req_addr <= rom ? rom_addr : ram_addr;
        req_data <= wd;
        req_we   <= wr ? be : 2'b0;
      end
      // A stalled VDP DMA repeats the same source address across
      // several short OE pulses. Reuse its word until the address
      // changes. The end of an early OE pulse is not a data deadline.
      prev    <= access || (dma && prev && !writing);
      writing <= wr;
      if (done) begin
        req      <= 0;
        returned <= rdata;
      end
      // A completion can coincide with the next launch. In that case the
      // request stays asserted and the controller sees the new payload.
      if (launch) begin
        if (req && !done) late <= 1;
        else req <= 1;
      end
    end
  end

  // ---------------------------------------------------------------------------
  // SSF2 cartridge address translation
  // ---------------------------------------------------------------------------
  // The 4 MiB window has eight 512 KiB slots. Mask bit 6 enables writes
  // to slots 1..7. Slot 0 stays fixed, so WRAM can use the same lookup
  // with zero slot bits and its own SDRAM bank select.
  wire cart_time, cart_lwr;
  wire [15:0] cart_data_wr;
  wire [ 3:0] bank         [0:7];
  assign bank[0] = 4'd0;
  for (genvar i = 1; i < 8; i++) begin : ssf2
    reg [3:0] page;
    always @(posedge clk) begin
      if (reset) page <= i;
      else if (rom_mask[6] && cart_time && cart_lwr && ca[2:0] == i) page <= cart_data_wr[3:0];
    end
    assign bank[i] = page;
  end
  assign mem_addr = {req_addr[21], bank[req_addr[20:18]], req_addr[17:0]};

  // Forward the new word on the completion edge, then hold it across DMA gaps.
  wire [15:0] mem_data = done ? rdata : returned;

  // ---------------------------------------------------------------------------
  // Controller ports and chipset wiring
  // ---------------------------------------------------------------------------
  wire [6:0] pa, pb, da, db;
  wire [6:0] pad_in[0:1];
  for (genvar p = 0; p < 2; p++) begin : pads
    wire [11:0] keys = p == 0 ? joy1 : joy2;
    wire [ 6:0] data = p == 0 ? pa : pb;
    wire [ 6:0] direction = p == 0 ? da : db;
    pad_io pad (
        .clk        (clk),
        .reset      (cold),
        .MODE       (1'b1),
        .SMS        (1'b0),
        .P_UP       (keys[3]),
        .P_DOWN     (keys[2]),
        .P_LEFT     (keys[1]),
        .P_RIGHT    (keys[0]),
        .P_A        (keys[4]),
        .P_B        (keys[5]),
        .P_C        (keys[6]),
        .P_START    (keys[7]),
        .P_MODE     (keys[8]),
        .P_X        (keys[9]),
        .P_Y        (keys[10]),
        .P_Z        (keys[11]),
        .GUN_EN     (1'b0),
        .GUN_TYPE   (1'b0),
        .GUN_SENSOR (1'b0),
        .GUN_A      (1'b0),
        .GUN_B      (1'b0),
        .GUN_C      (1'b0),
        .GUN_START  (1'b0),
        .MOUSE_EN   (1'b0),
        .MOUSE_FLIPY(1'b0),
        .MOUSE      (25'b0),
        .port_in    (data),
        .port_dir   (direction),
        .port_out   (pad_in[p])
    );
  end
  md_board board (
      .MCLK2               (clk),
      .ext_reset           (cold),
      .reset_button        (1'b0),
      .ext_vres            (cold),
      .ext_zres            (cold),
      .ram_68k_address     (wa),
      .ram_68k_byteena     (be),
      .ram_68k_data        (wd),
      .ram_68k_wren        (wr),
      .ram_68k_rden        (rd),
      .ram_68k_o           (mem_data),
      .memory_wait         (memory_reset || launch || (req && !done)),
      .ram_z80_address     (za),
      .ram_z80_data        (zd),
      .ram_z80_wren        (zw),
      .ram_z80_o           (zq),
      .M3                  (1'b1),
      .cart_data           (mem_data),
      .cart_data_en        (rom),
      .cart_address        (ca),
      .cart_cs             (cs),
      .cart_time           (cart_time),
      .cart_lwr            (cart_lwr),
      .cart_data_wr        (cart_data_wr),
      .vdp_dma_oe_early    (oe),
      .vdp_dma             (dma),
      .cart_m3_pause       (1'b0),
      .ext_dtack           (1'b0),
      .pal                 (1'b0),
      .jap                 (1'b0),
      .tmss_enable         (1'b0),
      .tmss_data           (16'b0),
      .PA_i                (pad_in[0]),
      .PA_o                (pa),
      .PA_d                (da),
      .PB_i                (pad_in[1]),
      .PB_o                (pb),
      .PB_d                (db),
      .PC_i                (7'h7f),
      .V_R                 (rgb[23:16]),
      .V_G                 (rgb[15:8]),
      .V_B                 (rgb[7:0]),
      .V_HS                (hsync),
      .vdp_vsync2          (vsync),
      .vdp_hclk1           (pixel),
      .vdp_de_h            (active_h),
      .vdp_de_v            (active_v),
      .vdp_rs1             (h40),
      .vdp_cramdot_dis     (1'b1),
      .ym2612_status_enable(fm_port0),
      .dma_68k_req         (1'b0),
      .dma_z80_req         (1'b0),
      .A_L                 (audio_l),
      .A_R                 (audio_r)
  );
endmodule
// @formatter: verible
