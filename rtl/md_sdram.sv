// SPDX-FileCopyrightText: 2026 Mateusz Nalewajski
// SPDX-License-Identifier: GPL-3.0-only
// Developed with AI assistance from OpenAI Codex.

// x16, four banks, 13 row / 9 column. The SDRAM samples on the
// falling system edge. Each client owns a slot every eight clocks.
// phase        0     1     2     3        4     5     6     7
// game         ACT         READ           WRITE PRE   done
// host               DQ0   DQ1   ACT/ack              CAS0  CAS1
// BL1, CL2. Game reads use explicit PRE, writes auto-precharge.
// Host accesses use two column commands with auto-precharge only on CAS1.
module md_sdram #(
    parameter integer POWERUP = 22000,
    parameter integer REFRESH = 800
) (
    input  wire        clk,
    input  wire        reset,
    output reg         ready = 0,
    input  wire        req_sram,
    input  wire        req,
    input  wire [22:0] addr,
    input  wire [15:0] wdata,
    input  wire [ 1:0] we,
    output reg         done,
    output reg  [15:0] rdata,
    input  wire        host_req,
    input  wire [23:0] host_addr,
    input  wire [31:0] host_data,
    input  wire [ 3:0] host_we,
    output reg         host_ack = 0,
    output reg  [31:0] host_q,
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
  reg [ 1:0] dqm_next = 0;
  reg        drive_next = 0;
  reg [15:0] high_z = '1  /* synthesis syn_preserve=1 syn_useioff=1 */;
  reg [15:0] data;  // Keep this name. With dq_out, MAP chose IN on all 16 pads on both IcePi boards.
  for (genvar bitno = 0; bitno < 16; bitno = bitno + 1) begin : dq_pads
    assign dq[bitno] = high_z[bitno] ? 1'bz : data[bitno];
  end

  // ---------------------------------------------------------------------------
  // Slot arbitration and address mapping
  // ---------------------------------------------------------------------------
  localparam [15:0] INIT_START = 16'(POWERUP - 1);
  reg [15:0] init_count = INIT_START;
  reg [ 2:0] init_step = 0;
  reg [ 9:0] refresh_age = 0;
  reg [ 7:0] phase = 8'b1;
  // Reserve the host slot one tick in advance. A VDP read may arrive
  // after this decision, so arbitrate again at the actual game slot.
  localparam integer REFRESH_DUE = REFRESH - 2;
  reg        refresh_pending = 0;
  reg        refresh_force = 0;
  reg        refresh_recovery = 0;
  wire       refresh_now = refresh_pending && (!req || refresh_force);
  (* ASYNC_REG="TRUE" *)reg  [1:0] sync_req = 0;
  reg  [1:0] game_write_en;
  reg  [3:0] host_write_en;
  reg game_busy = 0, host_busy = 0, host_sram = 0;
  reg game_sram_write = 0;
  reg game_write, host_write;

  // Word address [23:22] selects an 8 MiB bank, [21:9] the row and
  // [8:0] the column. Bank 0 holds the cartridge, 1 holds SERV memory,
  // 2 holds WRAM and 3 is unused. The console can select only 0 or 2.
  wire [ 1:0] game_bank = {addr[22], 1'b0};
  reg  [15:0] host_half;
  // With the inverted SDRAM clock and CL2, capture three rising edges
  // after issuing READ. The client register takes the word one tick later.
  reg  [15:0] dq_in;
  always @(posedge clk) dq_in <= dq;

  reg [33:0] sram_slot0, sram_slot1;
  reg        sram_slot0_valid, sram_slot1_valid;

  wire [33:0] sram_entry = {
    addr[0] ? {we, 2'b00} : {2'b00, we},
    addr[14:1],
    wdata
  };

  wire push_sram = phase[1] && game_busy && game_sram_write;
  wire pop_sram  = phase[7] && host_busy && host_sram;

  always @(posedge clk) begin
    if (push_sram && sram_slot0_valid)
      sram_slot1 <= sram_entry;
    if (push_sram && !sram_slot0_valid)
      sram_slot0 <= sram_entry;
    else if (pop_sram)
      sram_slot0 <= sram_slot1;
  end

  always @(posedge clk) begin
    if (reset) begin
      sram_slot0_valid <= 0;
      sram_slot1_valid <= 0;
    end else if (push_sram) begin
      sram_slot0_valid <= 1;
      sram_slot1_valid <= sram_slot0_valid;
    end else if (pop_sram) begin
      sram_slot0_valid <= sram_slot1_valid;
      sram_slot1_valid <= 0;
    end
  end

  // Mirror cartridge SRAM at SERV byte address $3F0000.
  wire [23:0] sram_addr     = {2'b01, 7'h3f, sram_slot0[29:16], 1'b0};
  wire [23:0] host_mem_addr = sram_slot0_valid ? sram_addr : host_addr;

  wire serv_pending = sync_req[1] != host_ack;
  wire serv_active = host_busy && !host_sram;
  wire host_pending = sram_slot0_valid || serv_pending;
  wire host_allowed = !refresh_pending && !refresh_recovery;

  // ---------------------------------------------------------------------------
  // Power-up sequence and eight-phase command schedule
  // ---------------------------------------------------------------------------
  always @(posedge clk) begin
    sync_req   <= {sync_req[0], host_req};
    command    <= NOP;
    // Prepare DQ drive one cycle before the game and host WRITE slots.
    drive_next <= 0;
    dqm_next   <= 0;
    case (1'b1)
      phase[3]:
      if (game_busy && game_write) begin
        drive_next <= 1;
        dqm_next   <= ~game_write_en;
      end
      phase[5], phase[6]:
      if (host_busy && host_write) begin
        drive_next <= 1;
        dqm_next   <= phase[6] ? ~host_write_en[3:2] : ~host_write_en[1:0];
      end
      default: ;
    endcase
    high_z     <= {16{!drive_next}};
    // Both clients hold write data through CAS. Clock data and tri-state
    // unconditionally so Diamond can pack both registers in each PIO.
    // The data register is ignored outside the selected write slot.
    data       <= phase[4] ? wdata : host_half;
    dqm        <= dqm_next;
    done       <= 0;
    init_count <= init_count - 1'b1;
    if (reset) begin
      drive_next       <= 0;
      dqm_next         <= 0;
      init_count       <= INIT_START;
      init_step        <= 0;
      phase            <= 8'b1;
      ready            <= 0;
      refresh_age      <= 0;
      refresh_pending  <= 0;
      refresh_force    <= 0;
      refresh_recovery <= 0;
      game_busy        <= 0;
      game_sram_write  <= 0;
      host_busy        <= 0;
      host_sram        <= 0;
      ba               <= 0;
    end else if (!ready) begin
      if (init_count[15]) begin
        // Underflow is observed one clock after zero. Reload N-2 for an N-clock gap.
        init_step <= init_step + 1'b1;
        case (init_step)
          3'd0: begin
            command    <= PRE;
            a          <= 13'h400;
            init_count <= 16'd2;
          end
          3'd1, 3'd2: begin
            command    <= REF;
            init_count <= 16'd8;
          end
          3'd3: begin
            command    <= MODE;
            a          <= 13'h020;
            init_count <= 16'd2;
          end
          3'd4: ready <= 1;
          default: ;
        endcase
      end
    end else begin
      phase       <= {phase[6:0], phase[7]};
      refresh_age <= refresh_age + 1'b1;
      // Start looking for an idle game slot ten slots before the forced
      // refresh. Recheck the live request at phase 0 to avoid delaying DMA.
      if (phase[2]) begin
        refresh_pending <= refresh_age >= REFRESH_DUE - 80;
        refresh_force   <= refresh_age >= REFRESH_DUE;
      end
      if (phase[6] && game_busy) begin
        rdata     <= dq_in;
        done      <= 1;
        game_busy <= 0;
      end
      // NOP ignores the address pins. Keep arbitration out of the address mux.
      unique case (1'b1)
        phase[0]: a <= addr[21:9];
        phase[2]: a <= {4'b0, addr[8:0]};
        phase[3]: a <= host_mem_addr[21:9];
        phase[4]: a <= {4'b0010, addr[8:0]};
        phase[5]: a[10] <= 0;
        // A10 (auto-precharge) and A0 are both set only on the second CAS.
        phase[6], phase[7]: a <= {2'b00, phase[7], 1'b0, host_mem_addr[8:1], phase[7]};
        default: ;
      endcase
      unique case (1'b1)
        phase[5]: host_half <= host_sram ? sram_slot0[15:0] : host_data[15:0];
        phase[6]: host_half <= host_sram ? sram_slot0[15:0] : host_data[31:16];
        default: ;
      endcase

      ba <= phase[3] || phase[6] || phase[7] ? host_mem_addr[23:22] : game_bank;

      unique case (1'b1)
        phase[0]: begin
          // Skip the host ACT on each side of the all-bank REF.
          // This leaves at least eight clocks to either adjacent ACT.
          refresh_pending  <= 0;
          refresh_recovery <= refresh_now;
          if (refresh_now) begin
            command     <= REF;
            refresh_age <= 0;
          end else if (req) begin
            game_busy       <= 1;
            game_sram_write <= req_sram && |we;
            game_write      <= |we;
            game_write_en   <= we;
            command         <= ACT;
          end
        end
        phase[1]: ;
        phase[2]: begin
          if (serv_active) host_q[15:0] <= dq_in;
          if (game_busy && !game_write) command <= READ;
        end
        phase[3]: begin
          host_busy <= 0;

          if (serv_active) begin
            host_q[31:16] <= dq_in;
            host_ack <= ~host_ack;
          end else if (host_allowed && host_pending) begin
            command       <= ACT;
            host_busy     <= 1;
            host_sram     <= sram_slot0_valid;
            host_write    <= sram_slot0_valid || (|host_we);
            host_write_en <= sram_slot0_valid ? sram_slot0[33:30] : host_we;
          end
        end
        // Wait for the previous host read to release DQ.
        phase[4]: if (game_busy && game_write) command <= WRITE;
        // Meet tRAS and close only the game bank.
        phase[5]: if (game_busy && !game_write) command <= PRE;
        phase[6], phase[7]: if (host_busy) command <= host_write ? WRITE : READ;
        default: ;
      endcase
    end
  end
endmodule
// @formatter: verible
