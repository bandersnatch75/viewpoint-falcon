/* plat_tos.c - INSTALL.PRG: the converter on the Falcon (GEMDOS calls, no C library) */
#include "zip.h"
#include "install.h"

/* ---- GEMDOS ---------------------------------------------------------------------------------- */
#define CLOB "d1", "d2", "a0", "a1", "a2", "cc", "memory"
static long gd_0(short n)
{
	register long r __asm__("d0");
	__asm__ volatile("movw %1,%%sp@-\n\ttrap #1\n\taddql #2,%%sp" : "=r"(r) : "d"(n) : CLOB);
	return r;
}
static long gd_w(short n, short a)
{
	register long r __asm__("d0");
	__asm__ volatile("movw %2,%%sp@-\n\tmovw %1,%%sp@-\n\ttrap #1\n\taddql #4,%%sp"
			 : "=r"(r) : "d"(n), "d"(a) : CLOB);
	return r;
}
static long gd_l(short n, long a)
{
	register long r __asm__("d0");
	__asm__ volatile("movl %2,%%sp@-\n\tmovw %1,%%sp@-\n\ttrap #1\n\taddql #6,%%sp"
			 : "=r"(r) : "d"(n), "d"(a) : CLOB);
	return r;
}
static long gd_lw(short n, long a, short b)
{
	register long r __asm__("d0");
	__asm__ volatile("movw %3,%%sp@-\n\tmovl %2,%%sp@-\n\tmovw %1,%%sp@-\n\ttrap #1\n\taddql #8,%%sp"
			 : "=r"(r) : "d"(n), "d"(a), "d"(b) : CLOB);
	return r;
}
static long gd_wll(short n, short a, long b, long c)
{
	register long r __asm__("d0");
	__asm__ volatile("movl %4,%%sp@-\n\tmovl %3,%%sp@-\n\tmovw %2,%%sp@-\n\tmovw %1,%%sp@-\n\ttrap #1\n\t"
			 "lea %%sp@(12),%%sp" : "=r"(r) : "d"(n), "d"(a), "d"(b), "d"(c) : CLOB);
	return r;
}
static long gd_lww(short n, long a, short b, short c)
{
	register long r __asm__("d0");
	__asm__ volatile("movw %4,%%sp@-\n\tmovw %3,%%sp@-\n\tmovl %2,%%sp@-\n\tmovw %1,%%sp@-\n\ttrap #1\n\t"
			 "lea %%sp@(10),%%sp" : "=r"(r) : "d"(n), "d"(a), "d"(b), "d"(c) : CLOB);
	return r;
}
static void print(const char *s) { gd_l(9, (long)s); }
static void key(void) { gd_0(7); }
static void quit(short r) { gd_w(0x4C, r); for (;;) ; }

static u32 supexec_hz(void)		/* the 200 Hz counter */
{
	long r;
	__asm__ volatile("pea 0f\n\tmovew #38,%%sp@-\n\ttrap #14\n\taddql #6,%%sp\n\tbras 1f\n"
			 "0:\tmovel 0x4ba.w,%%d0\n\trts\n1:\tmovel %%d0,%0" : "=d"(r) : : "d0", CLOB);
	return (u32)r;
}

/* ---- C library: what gcc and the converter use ------------------------------------------------- */
void *memcpy(void *d, const void *s, __SIZE_TYPE__ n)
{
	u8 *a = d;
	const u8 *b = s;
	if (!(((u32)a | (u32)b) & 1)) {
		u32 *x = (u32 *)a;
		const u32 *y = (const u32 *)b;
		for (; n >= 16; n -= 16) {
			*x++ = *y++;
			*x++ = *y++;
			*x++ = *y++;
			*x++ = *y++;
		}
		a = (u8 *)x;
		b = (const u8 *)y;
	}
	while (n--)
		*a++ = *b++;
	return d;
}
void *memset(void *d, int c, __SIZE_TYPE__ n)
{
	u8 *a = d;
	u32 v = (u8)c * 0x01010101u;
	while (n && (u32)a & 3)
		*a++ = (u8)c, n--;
	for (; n >= 16; n -= 16, a += 16) {
		((u32 *)a)[0] = v;
		((u32 *)a)[1] = v;
		((u32 *)a)[2] = v;
		((u32 *)a)[3] = v;
	}
	while (n--)
		*a++ = (u8)c;
	return d;
}
int memcmp(const void *a, const void *b, __SIZE_TYPE__ n)
{
	const u8 *x = a, *y = b;
	for (; n; n--, x++, y++)
		if (*x != *y)
			return *x - *y;
	return 0;
}

/* ---- platform ------------------------------------------------------------------------------------ */
void p_say(const char *t) { print("  "); print(t); print("\r\n"); }
void p_fail(const char *t)
{
	print("\r\n");
	print(t);
	print("\r\n\r\nPress a key.\r\n");
	key();
	quit(1);
}
void *p_alloc(u32 n)
{
	long p = gd_lw(0x44, (long)n, 3);	/* Mxalloc: any memory */
	if (p <= 0)
		p_fail("Not enough memory: 14 MB are needed.\r\n(Remove the accessories, the AUTO programs.)");
	return (void *)p;
}
void p_free(void *p) { gd_l(0x49, (long)p); }

static short in_h = -1, out_h = -1;
static u32 in_size;
int f_open(const char *name)
{
	long h = gd_lw(0x3D, (long)name, 0);
	if (h < 0)
		return 0;
	in_h = (short)h;
	in_size = (u32)gd_lww(0x42, 0, in_h, 2);	/* Fseek */
	return 1;
}
void f_close(void) { if (in_h >= 0) gd_w(0x3E, in_h); in_h = -1; }
u32 f_size(void) { return in_size; }
static u32 in_at = 0xFFFFFFFFu;
int f_read(u32 pos, void *d, u32 n)
{
	if (gd_lww(0x42, (long)pos, in_h, 0) != (long)pos)
		return 0;
	(void)in_at;
	return gd_wll(0x3F, in_h, (long)n, (long)d) == (long)n;
}

static char path[64];
static const char *data_path(const char *name)
{
	char *q = path;
	const char *s = "DATA\\";
	while (*s)
		*q++ = *s++;
	while ((*q++ = *name++) != 0)
		;
	return path;
}
void w_open(const char *name)
{
	long h = gd_lw(0x3C, (long)data_path(name), 0);
	if (h < 0)
		p_fail("Cannot write in the folder DATA.");
	out_h = (short)h;
}
void w_write(const u8 *d, u32 n)
{
	if (gd_wll(0x40, out_h, (long)n, (long)d) != (long)n)
		p_fail("Writing failed: disk full?");
}
void w_close(void)
{
	if (gd_w(0x3E, out_h) < 0)
		p_fail("Writing failed.");
}
void p_emit(const char *name, const u8 *d, u32 n)	/* stored (lzb.i) */
{
	u32 h[3];
	h[0] = 0x4C5A4230u;			/* "LZB0" */
	h[1] = n;
	h[2] = 0;
	w_open(name);
	w_write((const u8 *)h, 12);
	w_write(d, n);
	w_close();
}

/* the ROMs as files: next to the program, or in the folder VIEWPOIN */
static const char *rom_file(u32 r)
{
	static char p[32];
	char *q;
	const char *s;
	u32 i;
	for (i = 0; i < 2; i++) {
		long h;
		q = p;
		for (s = i ? "VIEWPOIN\\" : ""; *s; )
			*q++ = *s++;
		for (s = roms[r].name; (*q++ = *s++) != 0; )
			;
		h = gd_lw(0x3D, (long)p, 0);
		if (h >= 0) {
			gd_w(0x3E, (short)h);
			return p;
		}
	}
	return 0;
}
int has_file(u32 r) { return rom_file(r) != 0; }
int find_file(u32 r, u8 *dest)
{
	const char *p = rom_file(r);
	return p && file_rom(r, p, dest);
}

#define ROOM 26500000u			/* bytes of the data files */
void p_begin(void)
{
	static const char *const files[] = { "VPID.DAT", "VP.DAT", "STG1.DAT", "STG2.DAT", "STG3.DAT", "STG4.DAT", "STG5.DAT",
		"STG6.DAT", "STG8.DAT", "SNDV.DAT", "SNDM1.DAT", "SNDQ.DAT" };
	u32 d[4], i;
	void *a = p_alloc(5400000u), *b = p_alloc(6100000u);	/* (the ROMs; conv_all's buffers: fails now) */
	p_free(b);
	p_free(a);
	gd_l(0x39, (long)"DATA");		/* Dcreate */
	for (i = 0; i < sizeof files / sizeof files[0]; i++)
		gd_l(0x41, (long)data_path(files[i]));	/* Fdelete (VPID.DAT: no game until the end) */
	if (gd_lw(0x36, (long)d, 0) == 0 && d[0] * d[2] * d[3] < ROOM && d[0] < 0x10000u)
		p_fail("Not enough room on the disk:\r\n26 MB are needed.");
}

static void print_num(u32 n)
{
	char b[12], *q = b + 11;
	*q = 0;
	do
		*--q = (char)('0' + n % 10);
	while (n /= 10);
	print(q);
}

void c_main(const u8 *basepage)
{
	u32 t;
	char from = basepage[128] ? (char)basepage[129] : 0;	/* run by VP.PRG: G no data, V another version */
	print("\33E\33pVIEWPOINT - data converter\33q\r\n\r\n");
	if (from == 'V')
		print("The data files are those of another\r\nversion: they must be made again.\r\n\r\n");
	print("Makes the game's data files (folder\r\n"
	      "DATA) from your own MAME ROM set,\r\n"
	      "VIEWPOIN.ZIP. About 26 MB, a few\r\nminutes.\r\n\r\n"
	      "Return: start    any other key: quit\r\n\r\n");
#ifndef AUTORUN
	if ((gd_0(7) & 0xFF) != 13)
		quit(2);
#endif
	t = supexec_hz();
	install("VIEWPOIN.ZIP");
	t = (supexec_hz() - t) / 200;
	print("\r\nDone: ");
	print_num(t / 60);
	print(" min ");
	print_num(t % 60);
	print(from ? " s.\r\n\r\nPress a key: the game starts.\r\n"
	      : " s.\r\nYou can run VP.PRG now.\r\n\r\nPress a key.\r\n");
#ifndef AUTORUN
	key();
#endif
	quit(0);
}
