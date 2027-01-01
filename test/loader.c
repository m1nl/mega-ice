// Exercise the generated loader with a fault-injecting FatFs stub.
#define _GNU_SOURCE
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "firmware/firmware.h"

typedef unsigned FIL;
enum { FR_OK, FA_READ };
enum { OK, OPEN, SHORT, ERROR, CLOSE, FIRST_SHORT, FIRST_ERROR };
static unsigned fault, size, offset, begin, commit, aborts, hidden;
static unsigned reads, progress, bar, mode;
static bool no_sram;
static uint8_t restore_fill;
static const char *product_id;
static uint8_t md_rom[0x800000 + 1];
static uint32_t md_wram[65536 / sizeof(uint32_t)];
static char load_fname[1024], pwd[] = "/roms";
static char *file_names[1];
static bool core_running, core_backup_valid;
static int core_backup_size;
static char core_backup_name[256];
static unsigned restores;
int backup_save(char *name, int bytes) {
    assert(!begin && name == core_backup_name && bytes == 65536);
    return 2;
}
static void md_restore(const char *name, unsigned stem_len, uint8_t fill) {
    assert(begin && !commit && !core_backup_valid && core_backup_size == 0);
    assert(name + stem_len == strrchr(name, '.'));
    restore_fill = fill;
    ++restores;
}
void status(char *s) { if (!*s) bar = 0; }
static void check_progress(const char *fmt, unsigned loaded, unsigned total) {
    assert(!strcmp(fmt, "%d/%dK [") && begin && !commit && !aborts);
    assert(loaded == offset / 1024 && total == size / 1024);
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
    assert(buf == md_rom + offset);
    assert(n == (left < ROM_READ_CHUNK ? left : ROM_READ_CHUNK));
    ++reads;
    if (fault == (offset ? ERROR : FIRST_ERROR)) return 1;
    *actual = n - (fault == (offset ? SHORT : FIRST_SHORT));
    for (unsigned i = 0; i < *actual; ++i) ((uint8_t *)buf)[i] = rom_byte(offset + i);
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
        assert(begin == 1 && (value & ~0x7f0cu) == 0 && value >> 8 == mask);
        mode = (value >> 2) & 1;
        no_sram = (value >> 3) & 1;
        for (unsigned i = 0; i < sizeof md_wram / sizeof *md_wram; ++i)
            assert(md_wram[i] == 0);
        ++commit;
    }
    else { assert(value == 2); ++aborts; }
}
static void overlay(int enable) { assert(!enable); ++hidden; }

#define printf check_progress
#define putchar check_bar
#include "loadmd.inc"
#undef putchar
#undef printf

static void test(char *name, unsigned bytes, unsigned fail, bool starts, bool success) {
    unsigned previous_mode = mode;
    bool previous_no_sram = no_sram;
    file_names[0] = name;
    size = bytes;
    fault = fail;
    restores = offset = begin = commit = aborts = hidden = reads = progress = 0;
    if (size <= 0x800000) memset(md_rom, 0xa5, ((size + 3u) & ~3u) + 1);
    core_running = false;
    memset(md_wram, 0xa5, sizeof md_wram);
    assert((loadmd(0) == 0) == success);
    assert(begin == starts && commit == success && aborts == (starts && !success));
    assert(restores == (success && bytes <= 0x400000 && !no_sram));
    assert(hidden == success && core_running == success);
    if (success) {
        assert(offset == size && reads == (size + ROM_READ_CHUNK - 1) / ROM_READ_CHUNK);
        assert(progress == reads);
        for (unsigned i = 0; i < size; ++i) assert(md_rom[i] == rom_byte(i));
        unsigned padded = (size + 3u) & ~3u;
        for (unsigned i = size; i < padded; ++i) assert(md_rom[i] == 255);
        assert(md_rom[padded] == 0xa5);
    } else {
        for (unsigned i = 0; i < sizeof md_wram / sizeof *md_wram; ++i)
            assert(md_wram[i] == 0xa5a5a5a5u);
        assert(mode == previous_mode && no_sram == previous_no_sram);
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
    test("x.bin", 65538, SHORT, true, false);
    test("x.bin", 65538, ERROR, true, false);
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
    test("x.bin", 1026, FIRST_ERROR, true, false);
    test("x.bin", 1026, FIRST_SHORT, true, false);
    test("x.bin", 1026, CLOSE, true, false);
    product_id = "T-44023X";
    test("x.bin", 512, OK, true, true);
    assert(!mode);
    product_id = "T-113016";
    test("x.bin", 2097152, OK, true, true);
    assert(no_sram && !mode && !restores);
    test("x.bin", 512, CLOSE, true, false);
    test("x.bin", 394, OK, true, true);
    assert(!no_sram && restore_fill == 0xff);
    product_id = "T-113017";
    test("x.bin", 512, OK, true, true);
    assert(!no_sram && restore_fill == 0xff);
    product_id = " GM 0000";
    test("x.bin", 396, OK, true, true);
    assert(!no_sram && !mode && restore_fill == 0);
    test("x.bin", 394, OK, true, true);
    assert(restore_fill == 0xff);
    product_id = "XGM 0000";
    test("x.bin", 512, OK, true, true);
    assert(restore_fill == 0xff);
    core_running = core_backup_valid = true;
    core_backup_size = 65536;
    begin = 0;
    assert(loadmd(0) && !begin && core_running && core_backup_valid);
    puts("BIN/MD/GEN mapped loads, 64 KiB to 8 MiB ROM masks, progress bar, FM status IDs, WRAM clearing, tail padding and aborts passed");
}
