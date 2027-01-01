// Check the live VDP bus against a byte array and an instantaneous row snapshot.
module row_monitor (
    input wire       clk,
    input wire       cold,
    input wire       open_col,
    input wire       snapshot,
    input wire       shift,
    input wire       commit,
    input wire [7:0] row,
    input wire [7:0] col,
    input wire [7:0] payload,
    input wire [7:0] copy_row,
    input wire [5:0] remain,
    input wire [4:0] block_no,
    input wire       copy_d2,
    input wire [4:0] block_d2,
    input wire [7:0] serial_col,
    input wire [7:0] rd,
    input wire       rd_valid,
    input wire [7:0] sd
);
  reg [255:0][7:0] mem    [0:255];
  reg [255:0][7:0] frozen;
  reg [7:0] expected_rd, expected_sd, next_col;
  always @(posedge clk) begin
    if (commit) mem[row][col] <= payload;
    expected_rd <= mem[row][col];
    if (snapshot) begin
      frozen   <= mem[row];
      next_col <= col;
    end else if (shift) begin
      expected_sd <= frozen[next_col];
      next_col    <= next_col + 1'b1;
    end
  end
  integer cycle = 0, snapshot_time = -1;
  integer column_time = -1;
  integer min_shift = 10000000, min_write = 10000000, min_gap = 10000000;
  integer reads = 0, shifts = 0, snapshots = 0;
  reg shifted = 0;
  // A new transfer may abandon the tail of an old row. Track the
  // actual read and write hazards separately for each eight-byte block.
  reg [31:0] fetched = 0, cached = 0;
  reg     [1:0] ready = 0;
  integer       interrupted = 0;
  always @(posedge clk) begin
    if (snapshot) begin
      if (remain > 1) interrupted <= interrupted + 1;
      fetched <= 0;
      cached  <= 0;
      ready   <= 0;
    end else if (!cold && snapshot_time >= 0) begin
      if (remain != 0) fetched[block_no] <= 1;
      if (commit && row == copy_row && !fetched[col[7:3]]) $fatal(1, "overwrite before block fetch at tick %0d", cycle);
      // The first two cycles may still commit bytes of the previous row.
      if (copy_d2 && cycle - snapshot_time >= 3) cached[block_d2] <= 1;
      ready <= {ready[0], cached[serial_col[7:3]]};
      if (shift && !ready[1]) $fatal(1, "serial read before block ready at tick %0d", cycle);
    end
  end
  always @(posedge clk) begin
    cycle <= cycle + 1;
    if (open_col) column_time <= cycle;
    shifted <= shift && !snapshot;
    if (!cold && snapshot_time >= 0) begin
      if (shifted) begin
        shifts <= shifts + 1;
        if (expected_sd !== sd) $fatal(1, "serial mismatch at tick %0d expected %h got %h", cycle, expected_sd, sd);
      end
      if (shift && !snapshot && cycle - snapshot_time < min_shift) min_shift <= cycle - snapshot_time;
      if (commit && cycle - snapshot_time - 1 < min_write) min_write <= cycle - snapshot_time - 1;
      if (snapshot && cycle - snapshot_time < min_gap) min_gap <= cycle - snapshot_time;
    end
    if (!cold && snapshot) begin
      snapshots     <= snapshots + 1;
      snapshot_time <= cycle;
    end
    if (!cold && rd_valid) begin
      // Data becomes valid after CAS + 2 and is first sampled at CAS + 3.
      if (column_time < 0 || cycle - column_time < 3)
        $fatal(1, "random read before registered column data ready at tick %0d", cycle);
      reads <= reads + 1;
      if (expected_rd !== rd) $fatal(1, "random port mismatch at tick %0d expected %h got %h", cycle, expected_rd, rd);
    end
  end
  final begin
    $display("VRAM snapshots=%0d shifts=%0d reads=%0d minSC=%0d minWrite=%0d minGap=%0d", snapshots, shifts, reads,
             min_shift, min_write, min_gap);
    $display("Row copies superseded before the last fetch: %0d", interrupted);
    if (!shifts || !reads || !snapshots || min_shift < 6) $fatal(1, "row copy coverage or spacing");
  end
endmodule
// @formatter: verible
