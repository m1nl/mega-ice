// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// Each PLL clears its own reset chains asynchronously on loss of lock.
// Clients sample SDRAM readiness and release after three local clock edges.
module rst_sync (
    input  wire clk_fclk,
    input  wire clk_mclk,
    input  wire clk_hclk,
    input  wire clk_uclk,
    input  wire pll1_lock,
    input  wire pll2_lock,
    input  wire sdram_ready,
    output wire rst_sdram_n,
    output wire rst_fclk_n,
    output wire rst_mclk_n,
    output wire rst_hclk_n,
    output wire rst_uclk_n
);
  reg [2:0] sdram_sync = 0  /* synthesis syn_preserve=1 */;
  reg [2:0] fclk_sync = 0  /* synthesis syn_preserve=1 */;
  reg [2:0] mclk_sync = 0  /* synthesis syn_preserve=1 */;
  reg [2:0] hclk_sync = 0  /* synthesis syn_preserve=1 */;
  reg [2:0] uclk_sync = 0  /* synthesis syn_preserve=1 */;

  always @(posedge clk_fclk or negedge pll2_lock)
    if (!pll2_lock) sdram_sync <= 0;
    else sdram_sync <= {sdram_sync[1:0], 1'b1};

  always @(posedge clk_fclk or negedge pll2_lock)
    if (!pll2_lock) fclk_sync <= 0;
    else if (!sdram_ready) fclk_sync <= 0;
    else fclk_sync <= {fclk_sync[1:0], 1'b1};

  always @(posedge clk_mclk or negedge pll1_lock)
    if (!pll1_lock) mclk_sync <= 0;
    else if (!sdram_ready) mclk_sync <= 0;
    else mclk_sync <= {mclk_sync[1:0], 1'b1};

  always @(posedge clk_hclk or negedge pll2_lock)
    if (!pll2_lock) hclk_sync <= 0;
    else if (!sdram_ready) hclk_sync <= 0;
    else hclk_sync <= {hclk_sync[1:0], 1'b1};

  always @(posedge clk_uclk or negedge pll1_lock)
    if (!pll1_lock) uclk_sync <= 0;
    else if (!sdram_ready) uclk_sync <= 0;
    else uclk_sync <= {uclk_sync[1:0], 1'b1};

  assign rst_sdram_n = sdram_sync[2];
  assign rst_fclk_n  = fclk_sync[2];
  assign rst_mclk_n  = mclk_sync[2];
  assign rst_hclk_n  = hclk_sync[2];
  assign rst_uclk_n  = uclk_sync[2];
endmodule
// @formatter: verible
