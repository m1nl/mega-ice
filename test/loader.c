// Exercise the generated loader with a fault-injecting FatFs stub.
#define _GNU_SOURCE
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "firmware/firmware.h"
#include "firmware/fatfs/ffconf.h"

typedef unsigned FIL;
enum { FR_OK, FA_READ };
enum { OK, OPEN, SHORT, ERROR, CLOSE, HEADER_SHORT, HEADER_ERROR };
static unsigned fault, size, offset, sent, begin, commit, aborts, hidden;
static unsigned streamed, reads, progress, bar, mode;
static const char *product_id;
static uint32_t stream_port;
static uint32_t md_wram[65536 / sizeof(uint32_t)];
#define reg_romload_stream ((void *)&stream_port)
static char load_buf[1024], load_fname[1024], pwd[] = "/roms";
static char *file_names[1];
static bool core_running;
void status(char *s) { if (!*s) bar = 0; }
static void check_progress(const char *fmt, unsigned loaded, unsigned total) {
    assert(!strcmp(fmt, "%d/%dK [") && begin && !commit && !aborts);
    assert(loaded == offset / 1024 && total == size / 1024);
    assert(offset == size || sent == offset);
    assert(!bar);
}
static void check_bar(int c) {
    if (bar == 16) {
        assert(c == ']');
        ++progress;
    } else {
        assert(c == (16 * offset >= (bar + 1) * size ? '#' : '-'));
    }
    ++bar;
}
static uint8_t rom_byte(unsigned pos) {
    if (product_id && pos >= 0x183 && pos < 0x18b) return product_id[pos - 0x183];
    return (uint8_t)pos;
}
static int sd_init(void) { return 0; }
static int f_open(FIL *f, const char *path, int mode) {
    assert(!strncmp(path, "/roms/", 6) && mode == FA_READ);
    *f = size;
    return fault == OPEN;
}
static unsigned f_size(FIL *f) { return *f; }
static int f_close(FIL *f) { (void)f; return fault == CLOSE; }
static int f_read(FIL *f, void *buf, unsigned n, unsigned *actual) {
    assert(begin == 1 && !aborts && !commit && offset + n <= *f);
    unsigned left = *f - offset;
    unsigned whole = left - left % FF_MAX_SS;
    if (!offset) {
        assert(buf == load_buf && n == (left < FF_MAX_SS ? left : FF_MAX_SS));
    } else if (whole) {
        assert(buf == reg_romload_stream && offset == sent);
        assert(n == (whole < ROM_READ_CHUNK ? whole : ROM_READ_CHUNK));
        ++reads;
    } else {
        assert(buf == load_buf && n == left && n < FF_MAX_SS);
    }
    if (fault == (offset ? ERROR : HEADER_ERROR)) return 1;
    *actual = n - (fault == (offset ? SHORT : HEADER_SHORT));
    if (buf == reg_romload_stream) {
        streamed += *actual;
        sent += *actual;
    } else {
        for (unsigned i = 0; i < *actual; ++i) load_buf[i] = rom_byte(offset + i);
    }
    offset += *actual;
    return FR_OK;
}
static void core_ctrl(uint32_t value) {
    if (value == 1) ++begin;
    else if ((value & 3u) == 0) {
        unsigned mask = (size - 1) >> 16;
        mask |= mask >> 1;
        mask |= mask >> 2;
        mask |= mask >> 4;
        assert(begin == 1 && (value & ~0x7f04u) == 0 && value >> 8 == mask);
        mode = (value >> 2) & 1;
        for (unsigned i = 0; i < sizeof md_wram / sizeof *md_wram; ++i)
            assert(md_wram[i] == 0);
        ++commit;
    }
    else { assert(value == 2); ++aborts; }
}
static void core_data(uint32_t value) {
    assert(begin == 1 && !aborts && !commit);
    for (unsigned i = 0; i < 4; ++i, ++sent)
        assert((uint8_t)(value >> (i * 8)) == (sent < size ? rom_byte(sent) : 255));
}
static void overlay(int enable) { assert(!enable); ++hidden; }

#define printf check_progress
#define putchar check_bar
#include "loadmd.inc"
#undef putchar
#undef printf

static void test(char *name, unsigned bytes, unsigned fail, bool starts, bool success) {
    unsigned previous_mode = mode;
    file_names[0] = name;
    size = bytes;
    fault = fail;
    offset = sent = begin = commit = aborts = hidden = streamed = reads = progress = 0;
    core_running = false;
    memset(md_wram, 0xa5, sizeof md_wram);
    assert((loadmd(0) == 0) == success);
    assert(begin == starts && commit == success && aborts == (starts && !success));
    assert(hidden == success && core_running == success);
    if (success) {
        assert(offset == size && sent == ((size + 3u) & ~3u));
        assert(streamed == (size < FF_MAX_SS ? 0 : size - size % FF_MAX_SS - FF_MAX_SS));
        assert(reads == (streamed + ROM_READ_CHUNK - 1) / ROM_READ_CHUNK);
        assert(progress == 1 + reads + (size > FF_MAX_SS && size % FF_MAX_SS != 0));
    } else {
        for (unsigned i = 0; i < sizeof md_wram / sizeof *md_wram; ++i)
            assert(md_wram[i] == 0xa5a5a5a5u);
        assert(mode == previous_mode);
    }
}
int main(void) {
    test("bad.bin.zip", 4, OK, false, false);
    test("bad.md.bak", 4, OK, false, false);
    test(".gen", 4, OK, false, false);
    test("bad", 4, OK, false, false);
    test("bad.sms", 4, OK, false, false);
    test("bad.smd", 4, OK, false, false);
    test("x.md", 512, OK, true, true);
    test("Game (USA).Md", 65536, OK, true, true);
    test("version.2.gEn", 131072, OK, true, true);
    test("x.gen", 1026, OK, true, true);
    test("x.bin", 0, OK, false, false);
    test("x.bin", 3, OK, false, false);
    test("x.bin", 8388610, OK, false, false);
    test("x.bin", 4, OPEN, false, false);
    test("x.bin", 2, OK, true, true);
    test("x.bin", 510, OK, true, true);
    test("x.bin", 512, OK, true, true);
    test("x.BIN", 1026, OK, true, true);
    for (unsigned span = 65536; span <= 8388608; span *= 2) {
        test("x.bin", span - 2, OK, true, true);
        test("x.bin", span, OK, true, true);
        if (span < 8388608) test("x.bin", span + 2, OK, true, true);
    }
    test("x.bin", 66566, OK, true, true);
    test("x.bin", 1572864, OK, true, true);
    test("x.bin", 3145728, OK, true, true);
    test("ssf2.md", 5242880, OK, true, true);
    test("x.bin", 131072, SHORT, true, false);
    test("x.bin", 131072, ERROR, true, false);
    test("x.bin", 1026, SHORT, true, false);
    test("x.bin", 1026, ERROR, true, false);
    test("x.bin", 1026, CLOSE, true, false);
    assert(!mode);
    const char *ids[] = {"T-35036 ", "T-25073 ", "MK-1137-", "G-4034  ", "T-44016 ", "T-44023 "};
    for (unsigned i = 0; i < sizeof ids / sizeof *ids; ++i) {
        product_id = ids[i];
        test("x.bin", 1026, OK, true, true);
        assert(mode == 1);
        test("x.bin", 394, OK, true, true);
        assert(!mode);
    }
    test("x.bin", 2097152, OK, true, true);
    assert(mode == 1);
    test("x.bin", 1026, HEADER_ERROR, true, false);
    test("x.bin", 1026, HEADER_SHORT, true, false);
    test("x.bin", 1026, CLOSE, true, false);
    product_id = "T-44023X";
    test("x.bin", 512, OK, true, true);
    assert(!mode);
    puts("BIN/MD/GEN streaming, 64 KiB to 8 MiB ROM masks, progress bar, FM status IDs, WRAM clearing, tail padding and aborts passed");
}
