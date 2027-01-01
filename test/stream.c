// Link the real loader, filesystem and MMIO routines into a SERV test image.
// The SD stub provides three 1538-byte cartridges on a FAT12 volume.
#include "picorv32.h"
#include "firmware.h"
#include "fatfs/ff.h"

extern FATFS fs;
extern char file_names[][256];

int __wrap_sd_init(void) { return 0; }

int __wrap_sd_readsector_multi(uint32_t lba, uint8_t *out, uint32_t count) {
    unsigned cart = lba < 3 ? 0 : (lba - 3) / 4;
    if (cart >= 3) return 0;
    lba -= cart * 4;
    // FatFs delivers all three complete sectors to the cartridge in one call.
    if (lba == 3) {
        if (count != 3 || (uintptr_t)out != 0x800000u) return 0;
        memset(out, 0, 0x183);
        const char *id = cart == 0 ? "T-44016 " : cart == 1 ? "T-113016" : " GM 0000";
        memcpy(out + 0x183, id, 8);
        memset(out + 0x18b, 0, 512 - 0x18b);
        uint32_t *words = (uint32_t *)(out + 512);
        for (unsigned i = 0; i < 256; ++i)
            words[i] = 0x78563412u ^ (i * 0x01010101u);
        return 1;
    }
    if (count != 1 || (uintptr_t)out >= 0x800000u) return 0;
    memset(out, 0, 512);
    switch (lba) {
    case 0:
        out[0] = 0xeb;
        out[2] = 0x90;
        out[12] = 2;  // 512 bytes per sector
        out[13] = 4;  // four sectors per cluster
        out[14] = 1;  // reserved sectors
        out[16] = 1;  // FAT count
        out[17] = 16; // root entries
        out[20] = 4;  // 1024 sectors total
        out[21] = 0xf8;
        out[22] = 1;  // sectors per FAT
        out[510] = 0x55;
        out[511] = 0xaa;
        break;
    case 1:
        out[0] = 0xf8;
        memset(out + 1, 0xff, 6);
        out[7] = 0x0f;
        break;
    case 2:
        memcpy(out, "TEST    BIN", 11);
        memcpy(out + 32, "TEST    MD ", 11);
        memcpy(out + 64, "TEST    GEN", 11);
        for (unsigned i = 0; i < 3; ++i) {
            out[32*i + 26] = 2 + i;  // first data cluster
            out[32*i + 28] = 2;
            out[32*i + 29] = 6;
        }
        break;
    case 6:
        out[0] = 0xab;
        out[1] = 0xcd;
        break;
    default:
        return 0;
    }
    return 1;
}

int __wrap_main(void) {
    // Prime all seven mask bits. With no ROM words, the host stays in reset.
    core_ctrl(1);
    core_ctrl(0x7f00);
    strcpy(file_names[0], "TEST.BIN");
    strcpy(file_names[1], "TEST.Md");
    strcpy(file_names[2], "TEST.gen");
    if (f_mount(&fs, "", 1) != FR_OK || loadmd(0) || loadmd(1) || loadmd(2)) core_ctrl(2);
    for (;;) {}
}
