// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// Registered VRAM for normal MD H32/H40 strobes. The source must leave
// six ticks before the first serial shift and 33 before a conflicting write.
module vram (
    input  wire       MCLK,
    input  wire       RAS,
    input  wire       CAS,
    input  wire       WE,
    input  wire       OE,
    input  wire       SC,
    input  wire       SE,
    input  wire [7:0] AD,
    input  wire [7:0] RD_i,
    output wire [7:0] RD_o,
    output wire       RD_d,
    output reg  [7:0] SD_o,
    output wire       SD_d
);
  // ---------------------------------------------------------------------------
  // VRAM bus strobes
  // ---------------------------------------------------------------------------
  // OE low on the falling RAS edge selects a row transfer. The rising
  // OE edge starts the snapshot at the column latched by CAS.
  reg ras_q = 1, cas_q = 0, oe_q = 1, sc_q = 0, row_transfer = 0;
  reg [7:0] row, col, serial_col;
  wire        cas_active = !RAS && !CAS;
  wire        open_col = cas_active && !cas_q;
  wire        snapshot = row_transfer && !oe_q && OE;
  wire        shift = SC && !sc_q;
  // CAS latches col. Port A accepts it on the next tick and returns data
  // one tick later, when the VDP can first assert OE for a random read.
  wire [12:0] addr = {row, col[7:3]};
  reg  [ 7:0] write_data;
  reg  [ 2:0] read_byte_lane;
  reg         write_commit = 0;
  reg  [ 7:0] copy_row;
  reg [4:0] copy_block, block_d1, block_d2;
  reg [5:0] blocks_remaining = 0;
  reg copy_valid_d1 = 0, copy_valid_d2 = 0;
  wire [63:0] random_q, transfer_q;
  wire [15:0] snapshot_q;
  assign RD_o = random_q[read_byte_lane*8+:8];
  // Match the random and serial bus drive windows of the original VRAM.
  reg random_read_valid = 0;
  assign RD_d = !random_read_valid;
  assign SD_d = SE;

  // ---------------------------------------------------------------------------
  // Random port and serial row snapshot
  // ---------------------------------------------------------------------------
  // Port A accesses individual bytes. Port B copies a 256-byte row in
  // 32 eight-byte reads, starting with the first block needed for shifting.
  // The five-bit block index wraps within the selected row.
  for (genvar partno = 0; partno < 32; partno++) begin : bits
    localparam integer bitno = partno * 2;
    md_vram_ebr part (
        .clk      (MCLK),
        .addr     (addr),
        .we       (write_commit && col[2:0] == bitno / 8),
        .din      (write_data[(bitno%8)+:2]),
        .dout     (random_q[bitno+:2]),
        .read_addr({copy_row, copy_block}),
        .read_q   (transfer_q[bitno+:2])
    );
  end
  // Each cache RAM supplies one byte. Column bit 2 selects which RAM
  // supplies the serial output, so it is omitted from the read address.
  for (genvar n = 0; n < 2; n++) begin : cache
    md_vram_cache part (
        .clk      (MCLK),
        .we       (copy_valid_d2),
        .addr     (block_d2),
        .din      (transfer_q[n*32+:32]),
        .read_addr({serial_col[7:3], serial_col[1:0]}),
        .read_q   (snapshot_q[n*8+:8])
    );
  end
  always @(posedge MCLK) begin
    ras_q <= RAS;
    cas_q <= cas_active;
    oe_q  <= OE;
    sc_q  <= SC;
    if (cas_active && !OE && !row_transfer) random_read_valid <= 1;
    else if (CAS || OE) random_read_valid <= 0;
    if (ras_q && !RAS) begin
      row          <= AD;
      row_transfer <= !OE;
    end
    if (open_col) col <= AD;
    read_byte_lane <= col[2:0];
    write_commit   <= cas_active && cas_q && !WE;
    write_data     <= RD_i;
    if (snapshot) begin
      serial_col       <= col;
      copy_row         <= row;
      copy_block       <= col[7:3];
      blocks_remaining <= 32;
    end else begin
      if (blocks_remaining != 0) begin
        blocks_remaining <= blocks_remaining - 1'b1;
        copy_block       <= copy_block + 1'b1;
      end
      if (shift) begin
        serial_col <= serial_col + 1'b1;
        SD_o       <= snapshot_q[serial_col[2]*8+:8];
      end
    end
    // Match the two-cycle registered EBR read latency. A new snapshot
    // can replace the unread tail while earlier reads finish in order.
    block_d1      <= copy_block;
    block_d2      <= block_d1;
    copy_valid_d1 <= blocks_remaining != 0;
    copy_valid_d2 <= copy_valid_d1;
  end
endmodule

module md_vram_ebr (
    input  wire        clk,
    input  wire [12:0] addr,
    input  wire        we,
    input  wire [ 1:0] din,
    output wire [ 1:0] dout,
    input  wire [12:0] read_addr,
    output wire [ 1:0] read_q
);
`ifdef MD_BEHAVIORAL
  reg [1:0] mem[0:8191];
  reg [1:0] a0, a1, b0, b1;
  always @(posedge clk) begin
    if (we) mem[addr] <= din;
    a0 <= mem[addr];
    a1 <= a0;
    b0 <= mem[read_addr];
    b1 <= b0;
  end
  assign dout   = a1;
  assign read_q = b1;
`else
  DP16KD #(
      .REGMODE_A("OUTREG"),
      .REGMODE_B("OUTREG"),
      .DATA_WIDTH_A(2),
      .DATA_WIDTH_B(2)
  ) ram (
      .CLKA (clk),
      .RSTA (1'b0),
      .OCEA (1'b1),
      .CEA  (1'b1),
      .WEA  (we),
      .CSA0 (1'b0),
      .CSA1 (1'b0),
      .CSA2 (1'b0),
      .CLKB (clk),
      .RSTB (1'b0),
      .OCEB (1'b1),
      .CEB  (1'b1),
      .WEB  (1'b0),
      .CSB0 (1'b0),
      .CSB1 (1'b0),
      .CSB2 (1'b0),
      .ADA0 (1'b0),
      .ADA1 (addr[0]),
      .ADA2 (addr[1]),
      .ADA3 (addr[2]),
      .ADA4 (addr[3]),
      .ADA5 (addr[4]),
      .ADA6 (addr[5]),
      .ADA7 (addr[6]),
      .ADA8 (addr[7]),
      .ADA9 (addr[8]),
      .ADA10(addr[9]),
      .ADA11(addr[10]),
      .ADA12(addr[11]),
      .ADA13(addr[12]),
      .DIA0 (din[0]),
      .DIA1 (din[1]),
      .DIA2 (1'b0),
      .DIA3 (1'b0),
      .DIA4 (1'b0),
      .DIA5 (1'b0),
      .DIA6 (1'b0),
      .DIA7 (1'b0),
      .DIA8 (1'b0),
      .DIA9 (1'b0),
      .DIA10(1'b0),
      .DIA11(1'b0),
      .DIA12(1'b0),
      .DIA13(1'b0),
      .DIA14(1'b0),
      .DIA15(1'b0),
      .DIA16(1'b0),
      .DIA17(1'b0),
      .DOA0 (dout[0]),
      .DOA1 (dout[1]),
      .ADB0 (1'b0),
      .ADB1 (read_addr[0]),
      .ADB2 (read_addr[1]),
      .ADB3 (read_addr[2]),
      .ADB4 (read_addr[3]),
      .ADB5 (read_addr[4]),
      .ADB6 (read_addr[5]),
      .ADB7 (read_addr[6]),
      .ADB8 (read_addr[7]),
      .ADB9 (read_addr[8]),
      .ADB10(read_addr[9]),
      .ADB11(read_addr[10]),
      .ADB12(read_addr[11]),
      .ADB13(read_addr[12]),
      .DIB0 (1'b0),
      .DIB1 (1'b0),
      .DIB2 (1'b0),
      .DIB3 (1'b0),
      .DIB4 (1'b0),
      .DIB5 (1'b0),
      .DIB6 (1'b0),
      .DIB7 (1'b0),
      .DIB8 (1'b0),
      .DIB9 (1'b0),
      .DIB10(1'b0),
      .DIB11(1'b0),
      .DIB12(1'b0),
      .DIB13(1'b0),
      .DIB14(1'b0),
      .DIB15(1'b0),
      .DIB16(1'b0),
      .DIB17(1'b0),
      .DOB0 (read_q[0]),
      .DOB1 (read_q[1])
  );
`endif
endmodule

module md_vram_cache (
    input  wire        clk,
    input  wire        we,
    input  wire [ 4:0] addr,
    input  wire [31:0] din,
    input  wire [ 6:0] read_addr,
    output wire [ 7:0] read_q
);
`ifdef MD_BEHAVIORAL
  reg [31:0] mem[0:31];
  reg [7:0] b0, b1;
  always @(posedge clk) begin
    if (we) mem[addr] <= din;
    b0 <= mem[read_addr[6:2]][read_addr[1:0]*8+:8];
    b1 <= b0;
  end
  assign read_q = b1;
`else
  PDPW16KD #(
      .REGMODE("OUTREG"),
      .DATA_WIDTH_W(36),
      .DATA_WIDTH_R(9)
  ) ram (
      .CLKW (clk),
      .CEW  (we),
      .CSW0 (1'b0),
      .CSW1 (1'b0),
      .CSW2 (1'b0),
      .CLKR (clk),
      .CER  (1'b1),
      .OCER (1'b1),
      .CSR0 (1'b0),
      .CSR1 (1'b0),
      .CSR2 (1'b0),
      .RST  (1'b0),
      .BE0  (1'b1),
      .BE1  (1'b1),
      .BE2  (1'b1),
      .BE3  (1'b1),
      .ADW0 (addr[0]),
      .ADW1 (addr[1]),
      .ADW2 (addr[2]),
      .ADW3 (addr[3]),
      .ADW4 (addr[4]),
      .ADW5 (1'b0),
      .ADW6 (1'b0),
      .ADW7 (1'b0),
      .ADW8 (1'b0),
      .ADR0 (1'b0),
      .ADR1 (1'b0),
      .ADR2 (1'b0),
      .ADR3 (read_addr[0]),
      .ADR4 (read_addr[1]),
      .ADR5 (read_addr[2]),
      .ADR6 (read_addr[3]),
      .ADR7 (read_addr[4]),
      .ADR8 (read_addr[5]),
      .ADR9 (read_addr[6]),
      .ADR10(1'b0),
      .ADR11(1'b0),
      .ADR12(1'b0),
      .ADR13(1'b0),
      .DI0  (din[0]),
      .DI1  (din[1]),
      .DI2  (din[2]),
      .DI3  (din[3]),
      .DI4  (din[4]),
      .DI5  (din[5]),
      .DI6  (din[6]),
      .DI7  (din[7]),
      .DI8  (1'b0),
      .DI9  (din[8]),
      .DI10 (din[9]),
      .DI11 (din[10]),
      .DI12 (din[11]),
      .DI13 (din[12]),
      .DI14 (din[13]),
      .DI15 (din[14]),
      .DI16 (din[15]),
      .DI17 (1'b0),
      .DI18 (din[16]),
      .DI19 (din[17]),
      .DI20 (din[18]),
      .DI21 (din[19]),
      .DI22 (din[20]),
      .DI23 (din[21]),
      .DI24 (din[22]),
      .DI25 (din[23]),
      .DI26 (1'b0),
      .DI27 (din[24]),
      .DI28 (din[25]),
      .DI29 (din[26]),
      .DI30 (din[27]),
      .DI31 (din[28]),
      .DI32 (din[29]),
      .DI33 (din[30]),
      .DI34 (din[31]),
      .DI35 (1'b0),
      .DO0  (read_q[0]),
      .DO1  (read_q[1]),
      .DO2  (read_q[2]),
      .DO3  (read_q[3]),
      .DO4  (read_q[4]),
      .DO5  (read_q[5]),
      .DO6  (read_q[6]),
      .DO7  (read_q[7])
  );
`endif
endmodule
// @formatter: verible
