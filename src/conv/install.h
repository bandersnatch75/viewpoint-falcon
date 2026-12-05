/* install.h - platform functions of the converter's run (install.c) */
#ifndef INSTALL_H
#define INSTALL_H
#include "conv.h"
#define M_6 1				/* the files to make: the 6-plane game's (DATA\), */
#define M_4 2				/*  the 4-plane game's (DATA\P4\) */
void install(const char *zip, int modes);	/* zip: 0 none */
int has_file(u32 r);			/* the ROM r as a file? */
int find_file(u32 r, u8 *dest);		/* loaded, checked */
void p_begin(int modes);		/* the ROMs found: the data folders, the room on the disk */
void w_open(const char *name);		/* a data file, written in order */
void w_write(const u8 *d, u32 n);
void w_close(void);
#endif
