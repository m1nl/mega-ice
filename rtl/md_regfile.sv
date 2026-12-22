// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// The EBRs continuously read actualRx/Y, registered by fx68k at T4.
// Data first changes one tick later and is consumed at T1.
// T3 writes use the selected addresses. Same-register writes in the
// original process are ordered X then Y, independently for each lane.
module md_regfile (
    input  wire        clk,
    input  wire [ 4:0] ax,
    input  wire [ 4:0] ay,
    input  wire [ 2:0] wx,
    input  wire [ 2:0] wy,
    input  wire [31:0] dx,
    input  wire [31:0] dy,
    output wire [31:0] qx,
    output wire [31:0] qy
);
  for (genvar lane = 0; lane < 3; lane = lane + 1) begin : lanes
    localparam integer BITS = lane == 2 ? 16 : 8;
    localparam integer LO   = lane * 8;
    reg [BITS-1:0] words[0:31]  /* synthesis syn_ramstyle="block_ram" */;
    reg [BITS-1:0] x, y;
    wire    write_x = wx[lane] && !(wy[lane] && ax == ay);
    wire    write_y = wy[lane];
    // Match the simulation power-up values of the original register file.
    integer i;
    initial begin
      for (i = 0; i < 32; i = i + 1) words[i] = 0;
    end
    always @(posedge clk) begin
      if (write_x) words[ax] <= dx[LO+:BITS];
      x <= words[ax];
    end
    always @(posedge clk) begin
      if (write_y) words[ay] <= dy[LO+:BITS];
      y <= words[ay];
    end
    assign qx[LO+:BITS] = x;
    assign qy[LO+:BITS] = y;
  end
endmodule
// @formatter: verible
