// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// Bridge the SERV bus and cartridge byte stream to the x16 SDRAM port.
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
  // ---------------------------------------------------------------------------
  // SDRAM mailbox and word assembly
  // ---------------------------------------------------------------------------
  // Each request toggles req. The controller toggles ack on completion.
  // Keep the payload stable until the synchronized ack matches req.
  // SERV holds its bus until rv_ready and flash holds each byte between strobes.
  (* ASYNC_REG="TRUE" *)reg [ 1:0] ack_sync = 0;
  reg [22:0] cart_word_count = 0;
  reg cart_have_high_byte = 0, load_active = 0, cart_overflow = 0;
  reg [7:0] cart_byte_hi, cart_byte_lo;
  localparam [1:0] IDLE = 0, SERV_LOW = 1, SERV_HIGH = 2, CART_WRITE = 3;
  reg  [1:0] state = IDLE;

  // During loading, redirect the upper 4 MiB of SERV's address space to
  // bank 2 so firmware can clear WRAM before committing the cartridge.
  wire       wram = loading && rv_addr[22];
  wire [2:0] region = {wram, ~wram, rv_addr[22] && !loading};
  // Reads need both halves. Writes skip any half with no enabled bytes.
  wire       upper_only = |rv_we && !(|rv_we[1:0]);
  wire       need_upper_half = !(|rv_we) || (|rv_we[3:2]);
  assign addr = state == CART_WRITE ? {2'b00, cart_word_count[21:0]} : {region, rv_addr[21:2], state == SERV_HIGH};
  assign data = state == CART_WRITE ? {cart_byte_hi, cart_byte_lo} : (state == SERV_HIGH ? rv_data[31:16] : rv_data[15:0]);
  assign we = state == CART_WRITE ? 2'b11 : (state == SERV_HIGH ? rv_we[3:2] : rv_we[1:0]);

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
  // Transfer arbitration and cartridge commit
  // ---------------------------------------------------------------------------
  // SERV takes priority. A cartridge byte transfers only on valid && accept.
  assign accept = load_active && state == IDLE && !rv_valid && !restart;
  always @(posedge clk) begin
    ack_sync <= {ack_sync[0], ack};
    rv_ready <= 0;
    if (reset) begin
      req      <= 0;
      ack_sync <= 0;
    end
    if (reset || stop || serv_reset) begin
      run                 <= 0;
      load_active         <= 0;
      cart_have_high_byte <= 0;
      cart_word_count     <= 0;
      cart_overflow       <= 0;
      state               <= IDLE;
    end else begin
      if (loading && !load_active) begin
        load_active         <= 1;
        run                 <= 0;
        cart_word_count     <= 0;
        cart_have_high_byte <= 0;
        cart_overflow       <= 0;
      end
      // The control store can arrive before the last SDRAM acknowledgement.
      // Start only after a complete, nonempty image has reached memory.
      if (load_active && !loading && !valid && state != CART_WRITE) begin
        load_active <= 0;
        run         <= !cart_have_high_byte && !cart_overflow && !abort_load && cart_word_count != 0;
      end
      if (state == IDLE) begin
        if (rv_valid && !rv_ready) begin
          state <= upper_only ? SERV_HIGH : SERV_LOW;
          req   <= ~req;
        end else if (accept && valid) begin
          // Big-endian cartridge words arrive high byte first. Advance the
          // word address on acknowledgement so a stalled write stays put.
          cart_have_high_byte <= ~cart_have_high_byte;
          if (!cart_have_high_byte) cart_byte_hi <= byte_in;
          else if (cart_word_count[22]) cart_overflow <= 1;
          else begin
            cart_byte_lo <= byte_in;
            state        <= CART_WRITE;
            req          <= ~req;
          end
        end
      end else if (ack_sync[1] == req) begin
        if (state == CART_WRITE) cart_word_count <= cart_word_count + 1'b1;
        if (state == SERV_LOW) rv_q[15:0] <= q;
        if (state == SERV_HIGH) rv_q[31:16] <= q;
        if (state == SERV_LOW && need_upper_half) begin
          state <= SERV_HIGH;
          req   <= ~req;
        end else begin
          rv_ready <= state != CART_WRITE;
          state    <= IDLE;
        end
      end
    end
  end
endmodule
// @formatter: verible
