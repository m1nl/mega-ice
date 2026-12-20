module fm_tb;
  reg       clk = 0;
  reg       phi = 0;
  reg       ic = 0;
  reg [7:0] data = 0;
  reg       wr = 1;
  reg rd = 1, fm_port0 = 1;
  reg     [ 1:0] addr = 0;
  reg     [31:0] rng = 123;
  integer        i;
  ym3438 fm (
      .MCLK                (clk),
      .PHI                 (phi),
      .IC                  (ic),
      .CS                  (1'b0),
      .WR                  (wr),
      .RD                  (rd),
      .ADDRESS             (addr),
      .DATA_i              (data),
      .TEST_i              (1'b0),
      .ym2612_status_enable(fm_port0)
  );
  initial begin
    for (i = 0; i < 125000; i = i + 1) begin
      if (i % 7 == 0) phi = ~phi;
      ic = i > 3000 && !(i >= 71000 && i < 72810);
      if (i % 256 == 0) begin
        rng  = rng * 1664525 + 1013904223;
        addr = {i[13], i[8]};
        data = i[8] ? rng[31:24] : {4'(3 + (i / 512) % 7), rng[7:4]};
        // exercise channel, DAC and key-on writes too
        if (!i[8] && i[11]) data = rng[23:16];
      end
      wr = (i % 256) >= 50;
      #1 clk = 1;
      #1 clk = 0;
      if (fm.c1 && fm.c2) $fatal(1, "overlap");
      $display("%h", {fm.MOL, fm.MOR, fm.MOL_2612, fm.MOR_2612, fm.DATA_o, fm.IRQ, fm.reg_multi, fm.reg_dt, fm.reg_tl,
                      fm.reg_rate, fm.reg_ks, fm.reg_sl, fm.pg.pg_values_o, fm.eg.eg_level_sr_o1, fm.op.op_op1_1_sr_o,
                      fm.op.op_op1_2_sr_o, fm.op.op_op2_sr_o, fm.op.mod_add});
    end
    // Reading port zero always refreshes status. The other three ports
    // only refresh it in the default YM3438 mode.
    wr = 1;
    rd = 0;
    for (i = 0; i < 8; i++) begin
      {fm_port0, addr} = i[2:0];
      #1 clk = 1;
      #1 clk = 0;
      if (fm.io.status_time !== (26'd40000000 - (fm_port0 ? addr : 0)))
        $fatal(1, "bad FM status refresh for mode %b port %d", fm_port0, addr);
    end
    $finish;
  end
endmodule
// @formatter: verible
