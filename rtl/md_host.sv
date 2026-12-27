// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// Issue one aligned 32-bit SDRAM request per SERV access.
module md_host (
    input  wire        clk,
    input  wire        reset,
    input  wire        s0_n,
    input  wire        s1_n,
    input  wire        flash_loaded,
    output reg         flash_reset = 1,
    output reg         serv_reset = 1,
    input  wire        loading,
    input  wire        abort_load,
    output reg         run = 0,
    input  wire        rv_valid,
    input  wire [23:0] rv_addr,
    input  wire [31:0] rv_data,
    input  wire [ 3:0] rv_we,
    output reg         rv_ready = 0,
    output wire [31:0] rv_q,
    output reg         req = 0,
    output wire [23:0] addr,
    output wire [31:0] data,
    output wire [ 3:0] we,
    input  wire        ack,
    input  wire [31:0] q
);
  // ---------------------------------------------------------------------------
  // SDRAM mailbox and address mapping
  // ---------------------------------------------------------------------------
  // Each request toggles req. The controller toggles ack on completion.
  // Keep the payload stable until the synchronized ack matches req.
  // Both SERV and the flash loader hold each request until rv_ready.
  (* ASYNC_REG="TRUE" *)reg  [1:0] ack_sync = 0;
  reg        cart_written = 0;
  reg        busy = 0;

  // During loading, bit 23 selects the full 8 MiB cartridge in bank 0.
  // The upper half of the usual SERV window maps to WRAM in bank 2.
  wire       cart = rv_addr[23];
  wire       wram = loading && rv_addr[22] && !cart;
  wire [1:0] bank = cart ? 2'b00 : wram ? 2'b10 : 2'b01;
  // The byte enables select lanes within the aligned word.
  assign addr = {bank, rv_addr[22] && !wram, rv_addr[21:2], 1'b0};

  // Reverse byte lanes within each halfword for the Mega Drive.
  assign data = {rv_data[23:16], rv_data[31:24], rv_data[7:0], rv_data[15:8]};
  assign we   = {rv_we[2], rv_we[3], rv_we[0], rv_we[1]};
  assign rv_q = {q[23:16], q[31:24], q[7:0], q[15:8]};

  // ---------------------------------------------------------------------------
  // S0 reloads firmware. S1 restarts SERV from the existing SDRAM image.
  // ---------------------------------------------------------------------------
  // Drain both halves before resetting SERV. Clearing req alone would look
  // like a new request to the still-running SDRAM controller. Drop run
  // with serv_reset. SERV clears its settings on the next mclk edge.
  (* ASYNC_REG="TRUE" *)reg  [1:0] s0_sync = 0;
  (* ASYNC_REG="TRUE" *)reg  [1:0] s1_sync = 0;
  reg  [1:0] restart_pending = 0;
  // SERV is already held in reset while the loader owns the bridge.
  wire [1:0] restart = {s1_sync[1] && flash_loaded, s0_sync[1]} | restart_pending;
  wire       stop = (|restart) && !busy;
  always @(posedge clk) begin
    s0_sync         <= {s0_sync[0], !s0_n};
    s1_sync         <= {s1_sync[0], !s1_n};
    restart_pending <= !reset && busy ? restart : 2'b0;
    flash_reset     <= reset || (stop && restart[0]);
    serv_reset      <= reset || stop;
  end

  // ---------------------------------------------------------------------------
  // SERV transfers and cartridge commit
  // ---------------------------------------------------------------------------
  always @(posedge clk) begin
    ack_sync <= {ack_sync[0], ack};
  end

  always @(posedge clk) begin
    if (reset || stop || serv_reset) begin
      run          <= 0;
      cart_written <= 0;
      busy         <= 0;
      rv_ready     <= 0;
    end else begin
      rv_ready <= 0;
      // The control store follows the final acknowledged memory access.
      // An empty or aborted load must leave the console in reset.
      if (loading) run <= 0;
      else if (cart_written && !busy) begin
        cart_written <= 0;
        run          <= !abort_load;
      end
      if (!busy && rv_valid && !rv_ready) begin
        if (cart && !loading) begin
          // Acknowledge locally. The console owns bank 0 and read data is unspecified.
          rv_ready <= 1;
        end else begin
          busy <= 1;
          req  <= ~req;
        end
      end else if (busy && ack_sync[1] == req) begin
        if (cart && |rv_we) cart_written <= 1;
        rv_ready <= 1;
        busy     <= 0;
      end
    end
  end
endmodule
// @formatter: verible
