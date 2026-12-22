// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// The first PLL in the SNESTang board support generates 600/7 MHz.
// VCO = (600/7) * 57 / 13 * 2 MHz.
module md_pll (
    input  wire refclk,
    output wire hclk5,
    output wire hclk,
    output wire fclk,
    output wire locked
);
  (* FREQUENCY_PIN_CLKI="85.714286", FREQUENCY_PIN_CLKOP="375.824176" *)
    (* FREQUENCY_PIN_CLKOS="75.164835", FREQUENCY_PIN_CLKOS2="107.378336" *)
    (* ICP_CURRENT="12", LPF_RESISTOR="8", MFG_ENABLE_FILTEROPAMP="1", MFG_GMCREF_SEL="2" *)
  EHXPLLL #(
      .PLLRST_ENA("DISABLED"),
      .INTFB_WAKE("DISABLED"),
      .STDBY_ENABLE("DISABLED"),
      .DPHASE_SOURCE("DISABLED"),
      .OUTDIVIDER_MUXA("DIVA"),
      .OUTDIVIDER_MUXB("DIVB"),
      .OUTDIVIDER_MUXC("DIVC"),
      .OUTDIVIDER_MUXD("DIVD"),
      .CLKI_DIV(13),
      .CLKFB_DIV(57),
      .FEEDBK_PATH("CLKOP"),
      .CLKOP_ENABLE("ENABLED"),
      .CLKOP_DIV(2),
      .CLKOP_CPHASE(1),
      .CLKOS_ENABLE("ENABLED"),
      .CLKOS_DIV(10),
      .CLKOS_CPHASE(9),
      .CLKOS2_ENABLE("ENABLED"),
      .CLKOS2_DIV(7),
      .CLKOS2_CPHASE(6)
  ) pll_i (
      .CLKI        (refclk),
      .CLKFB       (hclk5),
      .CLKOP       (hclk5),
      .CLKOS       (hclk),
      .CLKOS2      (fclk),
      .LOCK        (locked),
      .RST         (1'b0),
      .STDBY       (1'b0),
      .PHASESEL0   (1'b0),
      .PHASESEL1   (1'b0),
      .PHASEDIR    (1'b1),
      .PHASESTEP   (1'b1),
      .PHASELOADREG(1'b1),
      .PLLWAKESYNC (1'b0),
      .ENCLKOP     (1'b0)
  );
endmodule
// @formatter: verible
