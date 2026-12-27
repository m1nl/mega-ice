// Command-level CL2 model. Only the lowest region of each bank is
// populated for tests. Check bank spacing, bus ownership and refresh.
module sdram_model #(
    parameter integer ROW_BITS = 6
) (
    input wire        clk,
    input wire [ 3:0] cmd,
    input wire [12:0] a,
    input wire [ 1:0] ba,
    input wire [ 1:0] dqm,
    inout wire [15:0] dq
);
  reg     [15:0] mem        [0:(1<<(ROW_BITS+11))-1];
  reg     [12:0] row        [                   0:3];
  reg     [ 3:0] opened = 0;
  integer        act        [                   0:3];
  initial for (integer i = 0; i < 4; i++) act[i] = -100;
  reg [3:0] next_cmd = 0;
  reg [1:0] next_bank;
  reg [8:0] next_col;
  reg [3:0] need_pre = 0;
  integer cycle = 0, last_act = -100, last_ref = -100;
  // All benches use 182 ticks per 9.312 ns fclk period. Use a fixed
  // 6 ns delay for both DQ enable and release, as in the z386 model.
  localparam integer DQ_DELAY = 117;
  reg read_pending = 0;
  reg [15:0] data, q;
  reg                  driving = 0;
  wire [ROW_BITS+10:0] index = {ba, row[ba][ROW_BITS-1:0], a[8:0]};
  assign dq = driving ? q : 16'bz;
  always @(negedge clk) begin
    cycle        <= cycle + 1;
    // READ at edge N launches DQ after N+1, valid across N+2.
    read_pending <= cmd == 5;
    if (read_pending) q <= #DQ_DELAY data;
    if (read_pending || driving) driving <= #DQ_DELAY read_pending;
    if (last_ref >= 0 && cycle - last_ref > 825) $fatal(1, "refresh overdue");
    if (next_cmd != 0 && {cmd, ba, a[10], a[8:0]} !== {next_cmd, next_bank, 1'b1, next_col})
      $fatal(1, "missing or incorrect second host CAS");
    case (cmd)
      1: begin
        if (opened || cycle - last_act < 8 || cycle - last_ref < 8) $fatal(1, "refresh collision");
        last_ref <= cycle;
      end
      2:
      if (!a[10]) begin
        if (!need_pre[ba] || cycle - act[ba] != 5) $fatal(1, "unexpected game PRE");
        need_pre[ba] <= 0;
        opened[ba]   <= 0;
      end else if (opened) $fatal(1, "unexpected PRE all");
      3: begin
        if (opened[ba] || cycle - last_act < 2 || cycle - last_ref < 8 || cycle - act[ba] < 8) $fatal(1, "ACT spacing");
        last_act   <= cycle;
        opened[ba] <= 1;
        row[ba]    <= a;
        act[ba]    <= cycle;
      end
      4, 5: begin
        if (!opened[ba] || need_pre[ba]) $fatal(1, "CAS without available row");
        case (cycle - act[ba])
          2: begin
            if (cmd != 5 || a[10]) $fatal(1, "game READ protocol");
            need_pre[ba] <= 1;
          end
          3: begin
            if (a[10] || a[0]) $fatal(1, "first host CAS must be even without AP");
            next_cmd  <= cmd;
            next_bank <= ba;
            next_col  <= {a[8:1], 1'b1};
          end
          4: begin
            if (!a[10] || (next_cmd == 0 && cmd != 4)) $fatal(1, "expected final CAS with AP");
            next_cmd   <= 0;
            opened[ba] <= 0;
          end
          default: $fatal(1, "CAS timing");
        endcase
        if (cmd == 4) begin
          if (driving || ^dq === 1'bx) $fatal(1, "DQ contention");
          if (!dqm[0]) mem[index][7:0] <= dq[7:0];
          if (!dqm[1]) mem[index][15:8] <= dq[15:8];
        end else data <= mem[index];
      end
      0: if (a != 13'h20) $fatal(1, "unexpected mode register");
      default: ;
    endcase
  end
endmodule
// @formatter: verible
