// The two decoder modules are extracted from their respective cores by Make.
localparam UADDR_WIDTH = 10;
localparam NADDR_WIDTH = 9;

module nanorom_tb;
  reg [9:0] uaddr;
  wire [8:0] old_addr, new_addr;
  reg     [67:0] original    [0:335];
  reg     [67:0] repacked    [0:511];
  integer        checked = 0;

  originalMicroToNanoAddr reference_decoder (
      .uAddr  (uaddr),
      .orgAddr(old_addr)
  );
  microToNanoAddr patched_decoder (
      .uAddr  (uaddr),
      .orgAddr(new_addr)
  );

  initial begin
    $readmemb("fx68k/nanorom.mem", original);
    $readmemb("rtl/nanorom.mem", repacked);
    for (integer i = 0; i < 1024; i++) begin
      uaddr = i[9:0];
      #1;
      // The reference decoder returns X outside the defined microaddresses.
      if (!$isunknown(old_addr)) begin
        if ($isunknown(new_addr) || (^repacked[new_addr] === 1'bx) || original[old_addr] !== repacked[new_addr])
          $fatal(1, "Nano-ROM mismatch at microaddress %h (old %h, new %h)", uaddr, old_addr, new_addr);
        checked = checked + 1;
      end
    end
    if (checked != 544) $fatal(1, "Expected 544 defined microaddresses, got %0d", checked);
    $display("Nano-ROM matched all %0d defined microaddresses", checked);
  end
endmodule
// @formatter: verible
