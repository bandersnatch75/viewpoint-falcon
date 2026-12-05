/* conv.h - the converter of the player's MAME ROM set into the data files of the port:
 * the platform (plat_tos.c: the Falcon; plat_pc.c: PC, Mac, Linux) and the core (conv.c). */
#ifndef CONV_H
#define CONV_H

typedef unsigned char u8;
typedef signed char s8;
typedef unsigned short u16;
typedef short s16;
typedef unsigned int u32;		/* (int: 32 bits on every target) */
typedef int s32;

/* the ROM set, in memory: P already byte-swapped (68000 order) */
extern u8 *rom_p, *rom_s, *rom_c1, *rom_c2;

/* core */
void conv_all(u32 planes);		/* every file made from P, S, C1, C2: SNDQ.DAT, then STGn.DAT, VP.DAT, VPID.DAT
					 * of the 6-plane game (DATA\) or the 4-plane one (DATA\P4\) */
#define SNDV_PAGES 4096			/* SNDV.DAT: 1 KB pages of the V ROMs (4 MB) */
#define SNDV_NONE 0xFFFFFFFFu
u32 sndv_map(const u8 *m1, u32 *delta);	/* the samples kept: delta per page, -> bytes of data */

/* platform */
void *p_alloc(u32 n);			/* (fails by itself) */
void p_free(void *p);
void p_emit(const char *name, const u8 *data, u32 len);	/* a data file, stored ("LZB0") */
void p_emit_raw(const char *name, const u8 *data, u32 len);
void p_folder(int p4);			/* the next files: DATA\ (0) or DATA\P4\ (1, made if needed) */
void p_say(const char *text);		/* progress */
void p_fail(const char *text);		/* stops */

#ifdef __m68k__				/* (no C library: plat_tos.c) */
void *memcpy(void *d, const void *s, __SIZE_TYPE__ n);
void *memset(void *d, int c, __SIZE_TYPE__ n);
int memcmp(const void *a, const void *b, __SIZE_TYPE__ n);
#else
#include <string.h>
#endif

#endif
