`timescale 1ns / 1ps
module vram_tb;
  reg clk = 0, ras = 1, cas = 1, we = 1, oe = 1, sc = 0;
  reg [7:0] ad = 0;
  reg [7:0] selected_row = 8'h3c;
  wire [7:0] serial, random_data;
  wire rd_d, sd_d;
`ifndef MD_BEHAVIORAL
  GSR GSR_INST (.GSR(1'b1));
  PUR PUR_INST (.PUR(1'b1));
`endif
  vram dut (
      .MCLK(clk),
      .RAS (ras),
      .CAS (cas),
      .WE  (we),
      .OE  (oe),
      .SC  (sc),
      .SE  (sc),
      .AD  (ad),
      .RD_i(ad),
      .RD_o(random_data),
      .RD_d(rd_d),
      .SD_o(serial),
      .SD_d(sd_d)
  );
  task automatic tick;
    #10 clk = 1;
    #10 clk = 0;
    if (sd_d !== sc || ((cas || oe) && !rd_d)) $fatal(1, "VRAM drive window");
  endtask
  task automatic open(input [7:0] column);
    ras = 0;
    ad  = selected_row;
    tick();
    cas = 0;
    ad  = column;
    tick();
  endtask
  task automatic close;
    we  = 1;
    cas = 1;
    ras = 1;
    oe  = 1;
    tick();
  endtask
  task automatic read_byte(input [7:0] column);
    open(column);
    tick();  // Port A samples the registered column before OE goes low.
    oe = 0;
    tick();
  endtask
  task automatic write_byte(input [7:0] column, input [7:0] value);
    open(column);
    ad = value;
    we = 0;
    tick();
    close();
  endtask
  function automatic [7:0] pattern(input [7:0] column);
    pattern = (column * 73) ^ 8'h9c;
  endfunction
  integer       i;
  reg     [7:0] col;
  initial begin
    repeat (8) tick();
    for (i = 0; i < 256; i++) write_byte(i, pattern(i));
    for (i = 0; i < 256; i++) begin
      read_byte(i);
      if (rd_d || random_data !== pattern(i)) $fatal(1, "random at %0d expected %h got %h", i, pattern(i), random_data);
      close();
    end
    // Interrupt a transfer after 30 clocks as observed on mode changes.
    // Both rows target block 31 during the changeover.
    selected_row = 8'h3d;
    write_byte(16, 8'h55);
    write_byte(255, 8'h44);
    oe = 0;
    open(16);
    tick();
    close();
    repeat (6) tick();
    sc = 1;
    tick();
    if (serial !== 8'h55) $fatal(1, "first row");
    sc = 0;
    repeat (19) tick();
    selected_row = 8'h3c;
    oe           = 0;
    open(255);
    tick();
    close();
    repeat (6) tick();
    for (i = 0; i < 256; i++) begin
      col = i + 255;
      sc  = 1;
      tick();
      if (serial !== pattern(col)) $fatal(1, "serial at %0d expected %h got %h", col, pattern(col), serial);
      sc = 0;
      if (i == 4) begin
        write_byte(93, 8'haf);
        repeat (3) tick();
      end else if (i == 5) begin
        write_byte(93, 8'h56);
        repeat (3) tick();
      end else repeat (7) tick();
    end
    read_byte(93);
    if (rd_d || random_data !== 8'h56) $fatal(1, "repeated write");
    close();
    $display("Registered VRAM byte read, H40 first shift, wrap, row preservation passed");
    $finish;
  end
endmodule
// @formatter: verible
