// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// Bridge the SERV bus to the x16 SDRAM port.
module md_host (
    input  wire        clk,
    input  wire        reset,
    input  wire        s0_n,
    output reg         serv_reset = 1,
    input  wire        loading,
    input  wire        abort_load,
    output reg         run = 0,
    input  wire        rv_valid,
    input  wire [23:0] rv_addr,
    input  wire [31:0] rv_data,
    input  wire [ 3:0] rv_we,
    output reg         rv_ready = 0,
    output reg  [31:0] rv_q,
    output reg         req = 0,
    output wire [23:0] addr,
    output wire [15:0] data,
    output wire [ 1:0] we,
    input  wire        ack,
    input  wire [15:0] q
);
  // ---------------------------------------------------------------------------
  // SDRAM mailbox and address mapping
  // ---------------------------------------------------------------------------
  // Each request toggles req. The controller toggles ack on completion.
  // Keep the payload stable until the synchronized ack matches req.
  // SERV holds its bus until rv_ready and flash holds each byte between strobes.
  (* ASYNC_REG="TRUE" *)reg [1:0] ack_sync = 0;
  reg       cart_written = 0;
  localparam [1:0] IDLE = 0, SERV_LOW = 1, SERV_HIGH = 2;
  reg  [1:0] state = IDLE;

  // During loading, bit 23 selects the full 8 MiB cartridge in bank 0.
  // The upper half of the usual SERV window maps to WRAM in bank 2.
  wire       cart = rv_addr[23];
  wire       wram = loading && rv_addr[22] && !cart;
  wire [1:0] bank = cart ? 2'b00 : wram ? 2'b10 : 2'b01;
  assign addr = {bank, rv_addr[22] && !wram, rv_addr[21:2], state == SERV_HIGH};

  // Reads need both halves. Writes skip any half with no enabled bytes.
  wire        upper_only = |rv_we && !(|rv_we[1:0]);
  wire        need_upper_half = !(|rv_we) || (|rv_we[3:2]);
  // SERV stores file bytes in little-endian order. Reverse the lanes of
  // every host word on both writes and reads, including the byte enables.
  wire [15:0] half_data = state == SERV_HIGH ? rv_data[31:16] : rv_data[15:0];
  wire [ 1:0] half_we = state == SERV_HIGH ? rv_we[3:2] : rv_we[1:0];
  wire [15:0] half_q = {q[7:0], q[15:8]};
  assign data = {half_data[7:0], half_data[15:8]};
  assign we   = {half_we[0], half_we[1]};

  // ---------------------------------------------------------------------------
  // S0 restart
  // ---------------------------------------------------------------------------
  // Drain both halves before resetting SERV. Clearing req alone would look
  // like a new request to the still-running SDRAM controller. Stop the
  // console one mclk before SERV clears its cartridge settings.
  (* ASYNC_REG="TRUE" *)reg  [1:0] s0_sync = 0;
  reg        restart_pending = 0;
  wire       restart = s0_sync[1] || restart_pending;
  wire       stop = restart && state == IDLE;
  always @(posedge clk) begin
    s0_sync         <= {s0_sync[0], !s0_n};
    restart_pending <= !reset && restart && (state != IDLE || run);
    serv_reset      <= reset || (stop && !run);
  end

  // ---------------------------------------------------------------------------
  // SERV transfers and cartridge commit
  // ---------------------------------------------------------------------------
  always @(posedge clk) begin
    ack_sync <= {ack_sync[0], ack};
    rv_ready <= 0;
    if (reset) begin
      req      <= 0;
      ack_sync <= 0;
    end
    if (reset || stop || serv_reset) begin
      run          <= 0;
      cart_written <= 0;
      state        <= IDLE;
    end else begin
      // The control store follows the final acknowledged memory access.
      // An empty or aborted load must leave the console in reset.
      if (loading) run <= 0;
      else if (cart_written && state == IDLE) begin
        cart_written <= 0;
        run          <= !abort_load;
      end
      if (state == IDLE) begin
        if (rv_valid && !rv_ready) begin
          if (cart && !loading) begin
            // A running console owns bank 0 exclusively.
            rv_ready <= 1;
            rv_q     <= 0;
          end else begin
            state <= upper_only ? SERV_HIGH : SERV_LOW;
            req   <= ~req;
          end
        end
      end else if (ack_sync[1] == req) begin
        if (state == SERV_LOW) rv_q[15:0] <= half_q;
        if (state == SERV_HIGH) rv_q[31:16] <= half_q;
        if (state == SERV_LOW && need_upper_half) begin
          state <= SERV_HIGH;
          req   <= ~req;
        end else begin
          if (cart && |rv_we) cart_written <= 1;
          rv_ready <= 1;
          state    <= IDLE;
        end
      end
    end
  end
endmodule
// @formatter: verible
