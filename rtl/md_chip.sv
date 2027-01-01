// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// ROM, cartridge SRAM and work RAM share the console bus. Keep the logical
// address for repeat detection and capture its physical bank with the request.
module md_chip #(
    parameter bit YM3438 = 0,
    localparam integer AUDIO_BITS = YM3438 ? 16 : 18
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        fm_port0,
    input  wire        no_sram,
    input  wire [ 6:0] rom_mask,
    input  wire [11:0] joy1,
    input  wire [11:0] joy2,
    output wire        req_sram,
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

    output wire [AUDIO_BITS-1:0] audio_l,
    output wire [AUDIO_BITS-1:0] audio_r
);
  // ---------------------------------------------------------------------------
  // Chipset reset and Z80 RAM initialization
  // ---------------------------------------------------------------------------
  reg [12:0] startup = 0;
  // Keep the terminal count out of the bus and CPU reset paths.
  reg        initializing = 1;
  always @(posedge clk)
    if (reset) begin
      startup      <= 0;
      initializing <= 1;
    end else if (initializing) begin
      startup      <= startup + 1'b1;
      initializing <= ~&startup;
    end
  wire       chip_reset = initializing;
  // Hold the console request interface for three more fclk edges after
  // initializing falls. Reset assertion and the shift chain stay at 1x.
  reg  [2:0] memory_hold = 3'b111;
  always @(posedge clk)
    if (reset) memory_hold <= 3'b111;
    else memory_hold <= {memory_hold[1:0], initializing};
  wire        memory_reset = reset || memory_hold[2];

  // Fill all 8 KiB with RST 00h while the Z80 is held, as in MiSTer for Titan 2.
  wire [12:0] zram_addr;
  wire [ 7:0] zram_wdata;
  wire        zram_we;
  reg  [ 7:0] zram                                              [0:8191]  /* synthesis syn_ramstyle="block_ram" */;
  reg  [ 7:0] zram_rdata;
  wire [12:0] zram_port_addr = chip_reset ? startup : zram_addr;
  always @(posedge clk) begin
    if (chip_reset || zram_we) zram[zram_port_addr] <= chip_reset ? 8'hc7 : zram_wdata;
    zram_rdata <= zram[zram_port_addr];
  end

  // ---------------------------------------------------------------------------
  // Cartridge SRAM control
  // ---------------------------------------------------------------------------
  // The WRAM data and byte enables are the raw VD and UWR/LWR bus signals.
  wire [15:0] wram_wdata;
  wire [ 1:0] wram_byte_en;
  wire cart_cs, dma_oe_early, vdp_dma;
  wire [22:0] cart_addr;
  wire cart_time, cart_lwr;
  wire [15:0] cart_data_wr;

  // $A130F1 controls SRAM enable (bit 0) and write protection (bit 1).
  // Keep the entire 8 MiB cartridge bank available to SSF2.
  reg  [ 1:0] sram_ctrl;
  always @(posedge clk) begin
    if (no_sram) sram_ctrl <= 2'b00;  // Puggsy expects ROM even after a write to $A130F1.
    else if (memory_reset) sram_ctrl <= {1'b0, rom_mask < 7'd32};
    else if (!rom_mask[6] && cart_time && cart_lwr && cart_addr[6:0] == 7'h78) sram_ctrl <= cart_data_wr[1:0];
  end
  // Reads use cart_cs because A23:A22 can change during early DMA.
  // Writes decode the full window to keep cart_cs off the write-enable path.
  wire        sram_sel = sram_ctrl[0] && cart_addr[20:15] == 6'h20;
  wire        sram_write = sram_ctrl == 2'b01 && cart_addr[22:15] == 8'h20 && (|wram_byte_en);

  // ---------------------------------------------------------------------------
  // SSF2 cartridge address translation
  // ---------------------------------------------------------------------------
  // A16..A21 of the byte address select 64 KiB cartridge pages.
  wire [21:0] rom_addr = {1'b0, cart_addr[20:15] & rom_mask[5:0], cart_addr[14:0]};

  // Look up the physical bank in parallel with the logical address comparison.
  // Slot 0 is fixed. SSF2 can replace the other seven 512 KiB slots.
  wire [ 3:0] bank                                                                            [0:7];
  assign bank[0] = 4'd0;
  for (genvar i = 1; i < 8; i++) begin : ssf2
    reg [3:0] page;
    always @(posedge clk) begin
      if (reset) page <= i;
      else if (rom_mask[6] && cart_time && cart_lwr && cart_addr[2:0] == i) page <= cart_data_wr[3:0];
    end
    assign bank[i] = page;
  end
  // At $200000-$20FFFF the low 18 word address bits already give the SRAM
  // offset. Bank 8 starts at byte $400000, above the standard ROM window.
  wire [ 3:0] cart_bank = sram_sel ? 4'd8 : bank[rom_addr[20:18]];

  // ---------------------------------------------------------------------------
  // Console bus and VDP DMA
  // ---------------------------------------------------------------------------
  // The cartridge and WRAM buses carry word addresses. Compare logical
  // addresses here so the SSF2 lookup stays off the request launch path.
  wire [14:0] wram_addr;
  wire wram_write, wram_read;
  wire        rom_access = cart_cs && dma_oe_early;
  wire        cart_access = rom_access || sram_write;
  wire        mem_write = wram_write || sram_write;
  // During DMA the work RAM address is driven before the actual RAS
  // read. Use the same early window as the cartridge. The board still
  // gates the returned word onto VD with the original RAM strobes.
  wire        dma_wram_read = vdp_dma && dma_oe_early && (&cart_addr[22:20]);
  wire        wram_access = wram_read || wram_write || dma_wram_read;
  wire        access = cart_access || wram_access;
  reg  [21:0] req_addr;
  reg  [ 3:0] req_bank;
  // Only SSF2 ROMs can use physical 512 KiB banks 8..15 for ROM.
  assign req_sram = !rom_mask[6] && req_bank[3];
  wire [21:0] wram_req_addr = {1'b1, 6'b0, wram_addr};

  // Select zero for WRAM on the data inputs, keeping the page bits on
  // the same clock enable as the rest of the address.
  wire [ 5:0] req_page  /* synthesis syn_keep=1 */;
  assign req_page = rom_addr[20:15] & {6{cart_access}};
  reg last_access_valid = 0, prev_write = 0;
  reg [15:0] last_read_data;
  // Compare both addresses while the VDP decodes CAS. Keep the late ROM
  // select after the comparisons, including when both strobes are active.
  wire launch_cart = !last_access_valid || rom_addr != req_addr || sram_sel != req_sram  /* synthesis syn_keep=1 */;
  wire launch_ram = !last_access_valid || wram_req_addr != req_addr  /* synthesis syn_keep=1 */;
  wire launch = (mem_write && !prev_write) || (cart_access ? launch_cart : (wram_access && launch_ram));
  always @(posedge clk) begin
    if (memory_reset) begin
      last_access_valid <= 0;
      prev_write        <= 0;
      req               <= 0;
      late              <= 0;
    end else begin
      // Leave the payload untouched while reset or a request is pending.
      // Across DMA gaps retain the last address for comparison.
      if (!req || done) begin
        if (access) begin
          req_addr <= {!cart_access, req_page, cart_access ? rom_addr[14:0] : wram_addr};
          req_bank <= cart_access ? cart_bank : 4'd0;
        end
        req_data <= wram_wdata;
        req_we   <= mem_write ? wram_byte_en : 2'b0;
      end
      // A stalled VDP DMA repeats the same source address across
      // several short OE pulses. Reuse its word until the address
      // changes. The end of an early OE pulse is not a data deadline.
      last_access_valid <= access || (vdp_dma && last_access_valid && !prev_write);
      prev_write        <= mem_write;
      if (done) begin
        req            <= 0;
        last_read_data <= rdata;
      end
      // A completion can coincide with the next launch. In that case the
      // request stays asserted and the controller sees the new payload.
      if (launch) begin
        if (req && !done) late <= 1;
        else req <= 1;
      end
    end
  end

  // req_bank is a 512 KiB cartridge bank. The SDRAM bank still comes from req_addr[21].
  assign mem_addr = {req_addr[21], req_bank, req_addr[17:0]};

  // Forward the new word on the completion edge, then hold it across DMA gaps.
  wire [15:0] mem_data = done ? rdata : last_read_data;

  // ---------------------------------------------------------------------------
  // Controller ports and chipset wiring
  // ---------------------------------------------------------------------------
  wire [6:0] pad_a_out, pad_b_out, pad_a_dir, pad_b_dir;
  wire [6:0] pad_in[0:1];
  for (genvar p = 0; p < 2; p++) begin : pads
    wire [11:0] keys = p == 0 ? joy1 : joy2;
    wire [ 6:0] data = p == 0 ? pad_a_out : pad_b_out;
    wire [ 6:0] direction = p == 0 ? pad_a_dir : pad_b_dir;
    pad_io pad (
        .clk        (clk),
        .reset      (chip_reset),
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
  wire [15:0] linear_l, linear_r, psg;
  wire signed [9:0] ladder_l, ladder_r;
  if (YM3438) begin : linear_dac
    assign audio_l = linear_l;
    assign audio_r = linear_r;
  end else begin : ladder_dac
    // One active slot per channel. Scale the nominal 3 * 64 gain by
    // 7/8 to raise PSG relative to FM by 1.16 dB. The ladder spans
    // -256..+256, so 14 signed bits hold the product before the shift.
    wire signed [13:0] gain_l  /* synthesis syn_multstyle="block_mult" */;
    wire signed [13:0] gain_r  /* synthesis syn_multstyle="block_mult" */;
    assign gain_l = ladder_l * 14'sd21;
    assign gain_r = ladder_r * 14'sd21;

    // Pipeline the DSP outputs before mixing and keep PSG aligned with FM.
    reg signed [13:0] gain_l_d = 0, gain_r_d = 0;
    reg [15:0] psg_d = 0;
    always @(posedge clk) begin
      gain_l_d <= gain_l;
      gain_r_d <= gain_r;
      psg_d    <= psg;
    end
    assign audio_l = {gain_l_d[13], gain_l_d, 3'b0} + {2'b0, psg_d};
    assign audio_r = {gain_r_d[13], gain_r_d, 3'b0} + {2'b0, psg_d};
  end
  md_board board (
      .MCLK2               (clk),
      .ext_reset           (chip_reset),
      .reset_button        (1'b0),
      .ext_vres            (chip_reset),
      .ext_zres            (chip_reset),
      .ram_68k_address     (wram_addr),
      .ram_68k_byteena     (wram_byte_en),
      .ram_68k_data        (wram_wdata),
      .ram_68k_wren        (wram_write),
      .ram_68k_rden        (wram_read),
      .ram_68k_o           (mem_data),
      .memory_wait         (memory_reset || launch || (req && !done)),
      .ram_z80_address     (zram_addr),
      .ram_z80_data        (zram_wdata),
      .ram_z80_wren        (zram_we),
      .ram_z80_o           (zram_rdata),
      .M3                  (1'b1),
      .cart_data           (mem_data),
      .cart_data_en        (rom_access),
      .cart_address        (cart_addr),
      .cart_cs             (cart_cs),
      .cart_time           (cart_time),
      .cart_lwr            (cart_lwr),
      .cart_data_wr        (cart_data_wr),
      .vdp_dma_oe_early    (dma_oe_early),
      .vdp_dma             (vdp_dma),
      .cart_m3_pause       (1'b0),
      .ext_dtack           (1'b0),
      .pal                 (1'b0),
      .jap                 (1'b0),
      .tmss_enable         (1'b0),
      .tmss_data           (16'b0),
      .PA_i                (pad_in[0]),
      .PA_o                (pad_a_out),
      .PA_d                (pad_a_dir),
      .PB_i                (pad_in[1]),
      .PB_o                (pad_b_out),
      .PB_d                (pad_b_dir),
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
      .A_L                 (linear_l),
      .A_R                 (linear_r),
      .MOL_2612            (ladder_l),
      .MOR_2612            (ladder_r),
      .PSG                 (psg)
  );
endmodule
// @formatter: verible
