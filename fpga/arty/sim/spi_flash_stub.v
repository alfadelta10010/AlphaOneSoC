// Minimal SPI-mode W25Q128 stand-in for the bridge bench (tb/qspi_pmod_model.v has no JEDEC ID, erase or
// page program and stops the run on any command it does not know). 1 MB, mode 0.
//   9F JEDEC (EF 70 18)   06 write enable   05 status 1 (bit0 WIP, bit1 WEL)   03 read
//   20 4 KB sector erase  02 page program (256 B page, wraps, AND into the array; needs WEL)
// After an erase or a program WIP reads 1 for BUSY_POLLS reads of the status register.
module spi_flash_stub #(parameter BUSY_POLLS = 2) (
    input  wire sck, cs_n, mosi,
    output reg  miso
);
    reg [7:0] mem [0:1048575];
    integer k;
    initial for (k = 0; k < 1048576; k = k + 1) mem[k] = 8'hFF;
    reg [7:0]  inb, outb, cmd;
    reg [2:0]  bit_n;
    integer    nb;
    reg [23:0] addr;
    reg        wel;
    integer    busy;
    integer    n_erase = 0, n_prog = 0, n_jedec = 0;
    always @(negedge cs_n) begin bit_n = 0; nb = 0; inb = 0; outb = 8'hFF; miso <= 1'bz; end
    always @(posedge cs_n) begin
        if (cmd == 8'h06 && nb == 1) wel = 1'b1;
    end
    always @(posedge sck) if (!cs_n) begin
        inb = {inb[6:0], mosi};
        if (bit_n == 3'd7) begin
            // a byte is complete
            if (nb == 0) begin
                cmd = inb;
                if (cmd == 8'h05) begin outb = {6'b0, wel, busy > 0}; if (busy > 0) busy = busy - 1; end
                else if (cmd == 8'h9F) begin outb = 8'hEF; n_jedec = n_jedec + 1; end
                else outb = 8'hFF;
            end else begin
                case (cmd)
                    8'h9F: outb = (nb == 1) ? 8'h70 : (nb == 2) ? 8'h18 : 8'h00;
                    8'h05: begin outb = {6'b0, wel, busy > 0}; if (busy > 0) busy = busy - 1; end
                    8'h03: begin
                        if (nb <= 3) addr = {addr[15:0], inb};
                        if (nb >= 3) begin outb = mem[addr[19:0]]; addr = addr + 1; end else outb = 8'hFF;
                    end
                    8'h20: begin
                        if (nb <= 3) addr = {addr[15:0], inb};
                        if (nb == 3 && wel) begin
                            for (k = 0; k < 4096; k = k + 1) mem[{addr[19:12], 12'h000} + k] = 8'hFF;
                            n_erase = n_erase + 1; wel = 1'b0; busy = BUSY_POLLS;
                        end
                    end
                    8'h02: begin
                        if (nb <= 3) addr = {addr[15:0], inb};
                        else if (wel) begin
                            mem[addr[19:0]] = mem[addr[19:0]] & inb;
                            addr[7:0] = addr[7:0] + 1;
                        end
                        if (nb == 4) begin n_prog = n_prog + 1; end
                    end
                    default: outb = 8'hFF;
                endcase
                if (cmd == 8'h02 && nb == 3 && !wel) $display("stub flash: page program without WEL ignored");
            end
            // the program ends with CS; clear WEL and set busy then (done at the last byte seen: good enough)
            nb = nb + 1;
        end
        bit_n = bit_n + 1;
    end
    // program done on CS rising: WEL cleared, busy
    always @(posedge cs_n) if (cmd == 8'h02 && nb >= 5 && wel) begin wel = 1'b0; busy = BUSY_POLLS; end
    initial begin wel = 0; busy = 0; cmd = 0; nb = 0; end
    // data out: MSB first, changes on the falling edge
    always @(negedge sck) if (!cs_n) begin
        miso <= outb[3'd7 - bit_n];
    end
endmodule
