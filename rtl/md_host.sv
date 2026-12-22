// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// One outstanding x16 transaction. SERV holds address, data and masks
// until rv_ready. The flash loader holds each byte between strobes.
// Only the cartridge stream needs storage to assemble a word.
module md_host (
    input  wire        clk,
    input  wire        reset,
    input  wire        s0_n,
    output reg         serv_reset = 1,
    input  wire        loading,
    input  wire        abort_load,
    input  wire        valid,
    input  wire [ 7:0] byte_in,
    output wire        accept,
    output reg         run = 0,
    input  wire        rv_valid,
    input  wire [22:0] rv_addr,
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
  (* ASYNC_REG="TRUE" *)reg [ 1:0] ack_sync = 0;
  reg [22:0] words = 0;
  reg half = 0, session = 0, error = 0;
  reg [7:0] first, second;
  localparam [1:0] IDLE = 0, LOW = 1, HIGH = 2, CART = 3;
  reg  [1:0] state = IDLE;
  // While loading, SERV address bit 22 selects bank 2 at 0x400000.
  // SERV holds the address until ack and commits with a separate store.
  wire       wram = loading && rv_addr[22];
  wire [2:0] region = {wram, ~wram, rv_addr[22] && !loading};
  wire       upper_only = |rv_we && !(|rv_we[1:0]);
  wire       both = !(|rv_we) || (|rv_we[3:2]);
  assign addr = state == CART ? {2'b00, words[21:0]} : {region, rv_addr[21:2], state == HIGH};
  assign data = state == CART ? {first, second} : (state == HIGH ? rv_data[31:16] : rv_data[15:0]);
  assign we   = state == CART ? 2'b11 : (state == HIGH ? rv_we[3:2] : rv_we[1:0]);
  // S0 restarts SERV without disturbing the live SDRAM mailbox. Drain
  // both halves of any transfer and preserve the request toggle. Stop
  // the console one mclk before SERV clears its cartridge settings.
  (* ASYNC_REG="TRUE" *)reg  [1:0] button = 0;
  reg        pending = 0;
  wire       restart = button[1] || pending;
  wire       stop = restart && state == IDLE;
  always @(posedge clk) begin
    button     <= {button[0], !s0_n};
    pending    <= !reset && restart && (state != IDLE || run);
    serv_reset <= reset || (stop && !run);
  end
  assign accept = session && state == IDLE && !rv_valid && !restart;
  always @(posedge clk) begin
    ack_sync <= {ack_sync[0], ack};
    rv_ready <= 0;
    if (reset) begin
      req      <= 0;
      ack_sync <= 0;
    end
    if (reset || stop || serv_reset) begin
      run     <= 0;
      session <= 0;
      half    <= 0;
      words   <= 0;
      error   <= 0;
      state   <= IDLE;
    end else begin
      if (loading && !session) begin
        session <= 1;
        run     <= 0;
        words   <= 0;
        half    <= 0;
        error   <= 0;
      end
      if (session && !loading && !valid && state != CART) begin
        session <= 0;
        run     <= !half && !error && !abort_load && words != 0;
      end
      if (state == IDLE) begin
        if (rv_valid && !rv_ready) begin
          state <= upper_only ? HIGH : LOW;
          req   <= ~req;
        end else if (accept && valid) begin
          half <= ~half;
          if (!half) first <= byte_in;
          else if (words[22]) error <= 1;
          else begin
            second <= byte_in;
            state  <= CART;
            req    <= ~req;
          end
        end
      end else if (ack_sync[1] == req) begin
        if (state == CART) words <= words + 1'b1;
        if (state == LOW) rv_q[15:0] <= q;
        if (state == HIGH) rv_q[31:16] <= q;
        if (state == LOW && both) begin
          state <= HIGH;
          req   <= ~req;
        end else begin
          rv_ready <= state != CART;
          state    <= IDLE;
        end
      end
    end
  end
endmodule
// @formatter: verible
