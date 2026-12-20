// Reference the two ordered writes used by the original fx68k process.
// Exercise same-address requests as well as independent port traffic.
module regfile_tb;
  reg clk = 0;
  reg [4:0] ax = 0, ay = 0;
  reg [2:0] wx = 0, wy = 0;
  reg [31:0] dx = 0, dy = 0;
  wire [31:0] qx, qy;
  md_regfile dut (
      .clk(clk),
      .ax (ax),
      .ay (ay),
      .wx (wx),
      .wy (wy),
      .dx (dx),
      .dy (dy),
      .qx (qx),
      .qy (qy)
  );
  reg     [31:0] expected[0:17];
  integer        i;
  task automatic check_read;
    wx = 0;
    wy = 0;
    #1 clk = 1;
    #1 clk = 0;
    if (qx !== expected[ax] || qy !== expected[ay])
      $fatal(1, "port mismatch X[%0d]=%h/%h Y[%0d]=%h/%h", ax, qx, expected[ax], ay, qy, expected[ay]);
  endtask
  task automatic write_ref(input [4:0] a, input [31:0] d, input [2:0] w);
    if (w[0]) expected[a][7:0] = d[7:0];
    if (w[1]) expected[a][15:8] = d[15:8];
    if (w[2]) expected[a][31:16] = d[31:16];
  endtask
  initial begin
    for (i = 0; i < 18; i = i + 1) expected[i] = 0;
    for (i = 0; i < 20000; i = i + 1) begin
      ax = $urandom_range(17);
      ay = i[6] ? ax : $urandom_range(17);
      check_read();
      dx = $urandom;
      dy = $urandom;
      wx = i[2:0];
      wy = i[5:3];
      write_ref(ax, dx, wx);
      write_ref(ay, dy, wy);
      #1 clk = 1;
      #1 clk = 0;
      check_read();
    end
    $display("fx68k register file passed 20000 ordered dual-port writes");
    $finish;
  end
endmodule
// @formatter: verible
