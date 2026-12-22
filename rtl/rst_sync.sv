// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// Only the SDRAM sequencer sees PLL lock. Its registered ready signal
// releases each client independently after three local clock edges.
module rst_sync (
    input  wire clk_fclk,
    input  wire clk_mclk,
    input  wire clk_hclk,
    input  wire clk_uclk,
    input  wire pll_lock,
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

  always @(posedge clk_fclk or negedge pll_lock)
    if (!pll_lock) sdram_sync <= 0;
    else sdram_sync <= {sdram_sync[1:0], 1'b1};

  always @(posedge clk_fclk or negedge sdram_ready)
    if (!sdram_ready) fclk_sync <= 0;
    else fclk_sync <= {fclk_sync[1:0], 1'b1};

  always @(posedge clk_mclk or negedge sdram_ready)
    if (!sdram_ready) mclk_sync <= 0;
    else mclk_sync <= {mclk_sync[1:0], 1'b1};

  always @(posedge clk_hclk or negedge sdram_ready)
    if (!sdram_ready) hclk_sync <= 0;
    else hclk_sync <= {hclk_sync[1:0], 1'b1};

  always @(posedge clk_uclk or negedge sdram_ready)
    if (!sdram_ready) uclk_sync <= 0;
    else uclk_sync <= {uclk_sync[1:0], 1'b1};

  assign rst_sdram_n = sdram_sync[2];
  assign rst_fclk_n  = fclk_sync[2];
  assign rst_mclk_n  = mclk_sync[2];
  assign rst_hclk_n  = hclk_sync[2];
  assign rst_uclk_n  = uclk_sync[2];
endmodule
// @formatter: verible
