// SPDX-License-Identifier: GPL-3.0-only
// MegaIce integration by Mateusz Nalewajski, 2026.
// Integration assisted by OpenAI Codex.

// Read the firmware into SDRAM before handing SPI to the optional MMIO port.
//
// MMIO Registers:
// 0x4000_0070: Byte reg. Write to initiate a byte transfer.
//             The lowest byte is transfered over SPI.
//             Then a read will return the received byte.
// 0x4000_0074: Word transfer. Writes and reads 4 bytes.
// 0x4000_0078: Control register (write-only). [0]=CS_N
//
// Chip is Winbond W25Q64
module spiflash #(
    parameter CLK_DIV = 2,
    parameter [23:0] ADDR = 1024*1024,
    parameter LEN = 1024,       // Whole 32-bit words, length in bytes
    parameter VERIFY_FIRST_WORD = 1,
    parameter ENABLE_MMIO = 0
) (
    input wire clk,
    input wire resetn,

    output wire ncs,
    input wire miso,
    output wire mosi,
    output wire sck,

    // Hold each aligned SDRAM request until the host acknowledges completion.
    output wire boot_valid,
    output wire boot_write,
    output wire [23:0] boot_addr,
    output wire [31:0] boot_data,
    input wire boot_ready,
    input wire [31:0] boot_rdata,
    output reg boot_done,
    output reg boot_error,

    // RV MMIO interface
    input wire reg_byte_we,
    input wire reg_word_we,
    input wire reg_ctrl_we,
    input wire [31:0] reg_di,
    output wire [31:0] reg_do,
    output wire reg_wait
);

localparam [3:0] INIT_SELECT = 4'd0,
                 INIT_FIRST  = 4'd1,
                 INIT_SECOND = 4'd2,
                 INIT_FINISH = 4'd3,
                 READ_SELECT = 4'd4,
                 READ_CMD    = 4'd5,
                 READ_DATA   = 4'd6,
                 WRITE_WORD  = 4'd7,
                 VERIFY_WORD = 4'd8,
                 COMPLETE    = 4'd9,
                 FAILED      = 4'd10;

reg [3:0] state;

reg ncs_buf = 1'b1;
assign ncs = ncs_buf;
reg [7:0] data_in;
wire [7:0] data_out;
reg spi_start;
wire spi_ready;

localparam WORD_BITS = LEN > 4 ? $clog2(LEN / 4) : 1;
localparam [WORD_BITS-1:0] LAST_WORD = LEN / 4 - 1;
reg [WORD_BITS-1:0] word_addr;
reg [1:0] byte_idx;
reg [23:0] shift;

// SPI_Master holds byte four while SCK is idle. The first byte goes in
// the low lane of the SERV word. md_host handles the SDRAM lane swap.
assign boot_write = state == WRITE_WORD;
assign boot_valid = boot_write || state == VERIFY_WORD;
assign boot_addr = {{(22-WORD_BITS){1'b0}}, word_addr, 2'b00};
assign boot_data = {data_out, shift};

reg [31:0] mmio_rx;
reg wait_buf = 1;
reg reg_byte_we_r, reg_word_we_r;
reg active, new_request;
wire new_request_t = (reg_byte_we && ~reg_byte_we_r) || (reg_word_we && ~reg_word_we_r);

assign reg_do = ENABLE_MMIO ? mmio_rx : 32'd0;
assign reg_wait = ENABLE_MMIO && wait_buf && (reg_byte_we || reg_word_we);

SPI_Master #(.CLKS_PER_HALF_BIT(CLK_DIV)) spi (
  .i_Clk(clk), .i_Rst_L(resetn),
  .i_TX_Byte(data_in), .i_TX_DV(spi_start), .o_TX_Ready(spi_ready),
  .o_RX_DV(), .o_RX_Byte(data_out),
  .o_SPI_Clk(sck), .i_SPI_MISO(miso), .o_SPI_MOSI(mosi)
);

always @(posedge clk) begin
    if (~resetn) begin
        state <= INIT_SELECT;
        ncs_buf <= 1'b1;
        spi_start <= 1'b0;
        boot_done <= 1'b0;
        boot_error <= 1'b0;
        wait_buf <= 1'b1;
        reg_byte_we_r <= 1'b0;
        reg_word_we_r <= 1'b0;
        new_request <= 1'b0;
        active <= 1'b0;
        word_addr <= 0;
        byte_idx <= 0;
    end else begin
        reg_byte_we_r <= reg_byte_we;
        reg_word_we_r <= reg_word_we;

        spi_start <= 0;
        wait_buf <= 1;
        case (state)
        INIT_SELECT: begin
            // A previous FPGA configuration read may have left the flash in
            // dual-I/O continuous read mode. Clock 16 ones on IO0 with /CS low.
            ncs_buf <= 0;
            state <= INIT_FIRST;
        end
        INIT_FIRST: if (~spi_start && spi_ready) begin
            data_in <= 8'hff;
            spi_start <= 1;
            state <= INIT_SECOND;
        end
        INIT_SECOND: if (~spi_start && spi_ready) begin
            data_in <= 8'hff;
            spi_start <= 1;
            state <= INIT_FINISH;
        end
        INIT_FINISH: if (~spi_start && spi_ready) begin
            ncs_buf <= 1;
            state <= READ_SELECT;
        end
        READ_SELECT: begin
            ncs_buf <= 0;
            data_in <= 8'h03;
            spi_start <= 1;
            state <= READ_CMD;
        end
        READ_CMD: if (!spi_start && spi_ready) begin
            // Address MSB first, then clock in the first firmware byte.
            case (byte_idx)
                2'd0: data_in <= ADDR[23:16];
                2'd1: data_in <= ADDR[15:8];
                2'd2: data_in <= ADDR[7:0];
                2'd3: begin
                    data_in <= 0;
                    state <= READ_DATA;
                end
            endcase
            byte_idx <= byte_idx + 1'b1;
            spi_start <= 1;
        end
        READ_DATA: if (!spi_start && spi_ready) begin
            byte_idx <= byte_idx + 1'b1;
            if (byte_idx == 3) begin
                // Leave CS low and SCK idle until SDRAM is finished.
                state <= WRITE_WORD;
            end else begin
                shift <= {data_out, shift[23:8]};
                spi_start <= 1;
            end
        end
        WRITE_WORD, VERIFY_WORD: if (boot_ready) begin
            if (VERIFY_FIRST_WORD && boot_write && word_addr == 0) begin
                // Reuse the held SPI word as the expected reset instruction.
                state <= VERIFY_WORD;
            end else if (state == VERIFY_WORD && boot_rdata != boot_data) begin
                ncs_buf <= 1;
                boot_error <= 1;
                state <= FAILED;
            end else if (word_addr == LAST_WORD) begin
                ncs_buf <= 1;
                boot_done <= 1;
                state <= COMPLETE;
            end else begin
                word_addr <= word_addr + 1'b1;
                spi_start <= 1;
                state <= READ_DATA;
            end
        end
        FAILED: ; // S0 resets the loader for another attempt.
        COMPLETE: if (ENABLE_MMIO) begin
            if (new_request_t)
                new_request <= 1;
            if (reg_ctrl_we)
                ncs_buf <= reg_di[0];

            if (spi_ready && ~spi_start && (new_request_t || new_request || active)) begin
                // send
                if (new_request || new_request_t) begin
                    data_in <= reg_di[7:0];
                    spi_start <= 1;
                    active <= 1;
                    new_request <= 0;
                end else if (reg_word_we && byte_idx != 3) begin
                    data_in <= reg_di[(byte_idx+1)*8 +: 8];
                    spi_start <= 1;
                    byte_idx <= byte_idx + 1'b1;
                end else begin      // last byte is transmitted, let CPU continue
                    wait_buf <= 0;
                    byte_idx <= 0;
                    active <= 0;
                end

                // receive
                if (~new_request)
                    mmio_rx[byte_idx*8 +: 8] <= data_out;
            end
        end
        default: state <= INIT_SELECT;
        endcase
    end
end

endmodule
