/* install.h - platform functions of the converter's run (install.c) */
#ifndef INSTALL_H
#define INSTALL_H
#include "conv.h"
void install(const char *zip);		/* zip: 0 none */
int has_file(u32 r);			/* the ROM r as a file? */
int find_file(u32 r, u8 *dest);		/* loaded, checked */
void p_begin(void);			/* the ROMs found: the data folder, the room on the disk */
void w_open(const char *name);		/* a data file, written in order */
void w_write(const u8 *d, u32 n);
void w_close(void);
#endif
