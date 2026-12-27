// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// x16, four banks, 13 row / 9 column. The SDRAM samples on the
// falling system edge. Each client owns a slot every eight clocks.
// phase        0     1     2     3     4     5     6     7
// game         ACT         CAS               DQ    done
// host               DQ    ack         ACT         CAS
// Reads at CL2 and single-word writes use auto-precharge. The controller
// accepts only one outstanding request per client. Host uses a toggle.
module md_sdram #(
    parameter integer POWERUP = 22000,
    parameter integer REFRESH = 800
) (
    input  wire        clk,
    input  wire        reset,
    output reg         ready = 0,
    input  wire        req,
    input  wire [22:0] addr,
    input  wire [15:0] wdata,
    input  wire [ 1:0] we,
    output reg         done,
    output reg  [15:0] rdata,
    input  wire        host_req,
    input  wire [23:0] host_addr,
    input  wire [15:0] host_data,
    input  wire [ 1:0] host_we,
    output reg         host_ack = 0,
    output reg  [15:0] host_q,
    inout  wire [15:0] dq,
    output reg  [12:0] a,
    output reg  [ 1:0] ba,
    output reg  [ 1:0] dqm,
    output wire        cs_n,
    output wire        ras_n,
    output wire        cas_n,
    output wire        we_n,
    output wire        cke
);
  // ---------------------------------------------------------------------------
  // SDRAM commands and bidirectional data pads
  // ---------------------------------------------------------------------------
  localparam [3:0] NOP=4'b0111, ACT=4'b0011, READ=4'b0101, WRITE=4'b0100,
        PRE=4'b0010, REF=4'b0001, MODE=4'b0000;
  reg [3:0] command = NOP;
  assign {cs_n, ras_n, cas_n, we_n} = command;
  assign cke                        = 1;
  // Give each bidirectional pad its own registered output enable.
  // A single fabric driver has a half-cycle to reach all 16 pads.
  reg [15:0] high_z = '1  /* synthesis syn_preserve=1 syn_useioff=1 */;
  reg [15:0] data;  // Keep this name. With dq_out, MAP chose IN on all 16 pads on both IcePi boards.
  for (genvar bitno = 0; bitno < 16; bitno = bitno + 1) begin : dq_pads
    assign dq[bitno] = high_z[bitno] ? 1'bz : data[bitno];
  end

  // ---------------------------------------------------------------------------
  // Slot arbitration and address mapping
  // ---------------------------------------------------------------------------
  reg [14:0] init_count = 0;
  reg [ 9:0] refresh_age = 0;
  reg [ 2:0] phase = 0;
  // Reserve the host slot two ticks in advance. A VDP read may arrive
  // after this decision, so arbitrate again at the actual game slot.
  localparam integer REFRESH_DUE = REFRESH - 2;
  reg        refresh_pending = 0;
  reg        refresh_force = 0;
  reg        refresh_recovery = 0;
  wire       refresh_now = refresh_pending && (!req || refresh_force);
  (* ASYNC_REG="TRUE" *)reg  [1:0] sync_req = 0;
  reg  [1:0] write_byte_en;
  reg  [8:0] latched_column;
  reg game_busy = 0, host_busy = 0;

  // Word address [23:22] selects an 8 MiB bank, [21:9] the row and
  // [8:0] the column. Bank 0 holds the cartridge, 1 holds SERV memory,
  // 2 holds WRAM and 3 is unused. The console can select only 0 or 2.
  wire [23:0] game_addr = {addr[22], 1'b0, addr[21:0]};
  wire [23:0] slot_addr = phase[2] ? host_addr : game_addr;
  // With the inverted SDRAM clock and CL2, capture three rising edges
  // after issuing READ. The client register takes the word one tick later.
  reg  [15:0] dq_in;
  always @(posedge clk) dq_in <= dq;

  // ---------------------------------------------------------------------------
  // Power-up sequence and eight-phase command schedule
  // ---------------------------------------------------------------------------
  always @(posedge clk) begin
    sync_req <= {sync_req[0], host_req};
    command  <= NOP;
    high_z   <= '1;
    // Both clients hold write data through CAS. Clock data and tri-state
    // unconditionally so Diamond can pack both registers in each PIO.
    // The data register is ignored outside the selected write slot.
    data     <= phase[2] ? host_data : wdata;
    dqm      <= 0;
    done     <= 0;
    if (reset) begin
      init_count       <= 0;
      phase            <= 0;
      ready            <= 0;
      refresh_age      <= 0;
      refresh_pending  <= 0;
      refresh_force    <= 0;
      refresh_recovery <= 0;
      game_busy        <= 0;
      host_busy        <= 0;
      host_ack         <= 0;
      sync_req         <= 0;
      ba               <= 0;
      a                <= 0;
    end else if (!ready) begin
      init_count <= init_count + 1'b1;
      case (init_count)
        POWERUP: begin
          command <= PRE;
          a       <= 13'h400;
        end
        POWERUP + 4, POWERUP + 14: command <= REF;
        POWERUP + 24: begin
          command <= MODE;
          a       <= 13'h020;
        end
        POWERUP + 28: ready <= 1;
        default: ;
      endcase
    end else begin
      phase       <= phase + 1'b1;
      refresh_age <= refresh_age + 1'b1;
      // Start looking for an idle game slot ten slots before the forced
      // refresh. Recheck the live request at phase 0 to avoid delaying DMA.
      if (phase == 2) begin
        refresh_pending <= refresh_age >= REFRESH_DUE - 80;
        refresh_force   <= refresh_age >= REFRESH_DUE;
      end
      if (phase == 2 && host_busy) begin
        host_q    <= dq_in;
        // Exactly one request can be pending. Both ends reset to zero.
        host_ack  <= ~host_ack;
        host_busy <= 0;
      end
      if (phase == 6 && game_busy) begin
        rdata     <= dq_in;
        done      <= 1;
        game_busy <= 0;
      end
      case (phase)
        0: begin
          // Skip the host ACT on each side of the all-bank REF.
          // This leaves at least eight clocks to either adjacent ACT.
          refresh_pending  <= 0;
          refresh_recovery <= refresh_now;
          if (refresh_now) begin
            command     <= REF;
            refresh_age <= 0;
          end else if (req) begin
            game_busy      <= 1;
            command        <= ACT;
            ba             <= slot_addr[23:22];
            a              <= slot_addr[21:9];
            latched_column <= slot_addr[8:0];
            write_byte_en  <= we;
          end
        end
        2, 6:
        if (phase[2] ? host_busy : game_busy) begin
          // A10 requests auto-precharge. Write enables are active high,
          // while DQM masks the lanes that must keep their old contents.
          a       <= {4'b0010, latched_column};
          command <= |write_byte_en ? WRITE : READ;
          high_z  <= {16{~|write_byte_en}};
          if (|write_byte_en) dqm <= ~write_byte_en;
        end
        4: begin
          if (!refresh_pending && !refresh_recovery && sync_req[1] != host_ack) begin
            host_busy      <= 1;
            command        <= ACT;
            ba             <= slot_addr[23:22];
            a              <= slot_addr[21:9];
            latched_column <= slot_addr[8:0];
            write_byte_en  <= host_we;
          end
        end
        default: ;
      endcase
    end
  end
endmodule
// @formatter: verible
