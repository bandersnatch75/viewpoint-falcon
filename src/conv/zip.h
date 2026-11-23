/* zip.h - the player's ROMs: in viewpoin.zip, or as files; found by size and CRC32 */
#ifndef ZIP_H
#define ZIP_H
#include "conv.h"

typedef struct { const char *name; u32 size, crc; } Rom;
enum { R_P, R_S, R_M, R_V1, R_V2, R_C1, R_C2, R_N };
extern const Rom roms[R_N];

/* platform: a file read by parts */
int f_open(const char *name);		/* 0: no file */
void f_close(void);
u32 f_size(void);
int f_read(u32 pos, void *d, u32 n);	/* 0: failed */

int zip_open(const char *name);		/* the file opened, its directory read: number of the ROMs found, -1: no zip */
extern u8 zip_has[R_N];
int zip_rom(u32 r, u8 *dest);		/* a ROM unpacked at dest, its CRC checked: 0 failed */
int file_rom(u32 r, const char *name, u8 *dest);	/* a ROM as a file: 0 no, 1 loaded and checked */
#endif
