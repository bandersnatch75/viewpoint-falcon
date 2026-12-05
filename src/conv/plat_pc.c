/* plat_pc.c - the converter on a PC, a Mac or Linux: vpconv [viewpoin.zip or folder] [DATA folder].
 * The data files of both games (VP6.PRG: DATA, VP4.PRG: DATA/P4) compressed (tools-c/lzb.c), the same
 * as the build's. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/stat.h>
#ifdef _WIN32
#include <direct.h>
#define mkdir(p, m) _mkdir(p)
#endif
#define LZB_LIB
#include "../../tools-c/lzb.c"
#include "zip.h"
#include "install.h"

static const char *out_dir = "DATA", *in_dir = ".";
static FILE *fi, *fo;
static long fi_size;

static void leave(int r)
{
#ifdef _WIN32
	printf("\nPress Return.\n");		/* (a window opened by a double click) */
	getchar();
#endif
	exit(r);
}
void p_say(const char *t) { printf("  %s\n", t); fflush(stdout); }
void p_fail(const char *t) { printf("\n%s\n", t); leave(1); }
void *p_alloc(u32 size)
{
	void *p = malloc(size);
	if (!p)
		p_fail("Not enough memory.");
	return p;
}
void p_free(void *p) { free(p); }
int f_open(const char *name)
{
	fi = fopen(name, "rb");
	if (!fi)
		return 0;
	fseek(fi, 0, SEEK_END);
	fi_size = ftell(fi);
	return 1;
}
void f_close(void) { if (fi) fclose(fi); fi = 0; }
u32 f_size(void) { return (u32)fi_size; }
int f_read(u32 pos, void *d, u32 size)
{
	return !fseek(fi, (long)pos, SEEK_SET) && fread(d, 1, size, fi) == size;
}
static const char *rom_file(u32 r)	/* (MAME's names are in lower case) */
{
	static char p[1200];
	char b[16];
	FILE *f;
	int i, up;
	for (up = 0; up < 2; up++) {
		for (i = 0; roms[r].name[i]; i++) {
			char c = roms[r].name[i];
			b[i] = (char)(!up && c >= 'A' && c <= 'Z' ? c + 32 : c);
		}
		b[i] = 0;
		snprintf(p, sizeof p, "%s/%s", in_dir, b);
		if ((f = fopen(p, "rb")) != 0) {
			fclose(f);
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
static int sub4;			/* p_folder: DATA/P4 */
static const char *out_path(const char *name)
{
	static char p[1200];
	snprintf(p, sizeof p, "%s/%s%s", out_dir, sub4 ? "P4/" : "", name);
	return p;
}
void p_folder(int p4)
{
	static char d[1200];
	sub4 = p4;
	if (p4) {
		snprintf(d, sizeof d, "%s/P4", out_dir);
		mkdir(d, 0777);
	}
}
void p_begin(int modes)
{
	mkdir(out_dir, 0777);
	remove(out_path("VPID.DAT"));
	if (modes & M_4) {
		p_folder(1);
		remove(out_path("VPID.DAT"));
		p_folder(0);
	}
	printf("Data folder: %s (and %s/P4)\n", out_dir, out_dir);
}
void w_open(const char *name)
{
	fo = fopen(out_path(name), "wb");
	if (!fo)
		p_fail("Cannot write in the data folder.");
}
void w_write(const u8 *d, u32 size)
{
	if (fwrite(d, 1, size, fo) != size)
		p_fail("Writing failed.");
}
void w_close(void) { if (fclose(fo)) p_fail("Writing failed."); }
void p_emit(const char *name, const u8 *d, u32 size)
{
	long gap;
	unsigned char e[12];
	if (!lzb_pack(d, (long)size, &gap))
		p_fail("Compression failed.");
	lzb_header(e, (long)size, gap);
	w_open(name);
	w_write(e, 12);
	w_write(dst, (u32)nd);
	w_close();
	free(dst);
}

static int is_dir(const char *p)
{
	struct stat s;
	return !stat(p, &s) && (s.st_mode & S_IFDIR);
}

int main(int c, char **v)
{
	time_t t = time(0);
	static char dir[1000], zdir[1200], odir[1200];
	const char *zip = "viewpoin.zip", *q;
	printf("Viewpoint (Falcon030) - data converter\n"
	       "Makes the game's data files from your own MAME ROM set (viewpoin.zip).\n\n");
	for (q = v[0]; *q; q++)			/* without arguments (a double click): the program's folder */
		if ((*q == '/' || *q == '\\') && q - v[0] < (long)sizeof dir)
			memcpy(dir, v[0], (size_t)(q - v[0])), dir[q - v[0]] = 0;
	if (c == 1 && dir[0]) {
		in_dir = dir;
		snprintf(zdir, sizeof zdir, "%s/viewpoin.zip", dir);
		zip = zdir;
		snprintf(odir, sizeof odir, "%s/DATA", dir);
		out_dir = odir;
	}
	if (c > 1) {
		if (is_dir(v[1])) {
			static char z[1200];
			in_dir = v[1];
			snprintf(z, sizeof z, "%s/viewpoin.zip", v[1]);
			zip = z;
		} else {
			zip = v[1];
			if (!f_open(zip)) {
				printf("%s: not found.\n", zip);
				leave(1);
			}
			f_close();
		}
	}
	if (c > 2)
		out_dir = v[2];
	install(zip, M_6 | M_4);
	printf("\nDone: %ld s.\n", (long)(time(0) - t));
	leave(0);
	return 0;
}
