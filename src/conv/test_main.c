/* test_main.c - the converter on the Mac, against the files of make_vp.py (scripts/conv_test.sh):
 * test_main ROM_FOLDER OUT_FOLDER: the raw contents, uncompressed (the 4-plane files in OUT_FOLDER/P4). */
#include <stdio.h>
#include <stdlib.h>
#include "conv.h"
static const char *out;
static int sub;
void p_folder(int p4) { sub = p4; }
static unsigned total;
void *p_alloc(u32 n) { total += n; return malloc(n); }
void p_free(void *p) { free(p); }
void p_say(const char *t) { printf("  %s\n", t); fflush(stdout); }
void p_fail(const char *t) { fprintf(stderr, "FAILED: %s\n", t); abort(); }
void p_emit_raw(const char *name, const u8 *d, u32 n)
{
	char b[512];
	FILE *f;
	snprintf(b, sizeof b, "%s/%s%s", out, sub ? "P4/" : "", name);
	f = fopen(b, "wb");
	fwrite(d, 1, n, f);
	fclose(f);
}
void p_emit(const char *name, const u8 *d, u32 n) { p_emit_raw(name, d, n); }
static u8 *load(const char *dir, const char *name, u32 n)
{
	char b[512];
	u8 *p = malloc(n);
	FILE *f;
	snprintf(b, sizeof b, "%s/%s", dir, name);
	f = fopen(b, "rb");
	if (!f || fread(p, 1, n, f) != n)
		p_fail(name);
	fclose(f);
	return p;
}
int main(int c, char **v)
{
	u32 i;
	if (c != 3)
		return 1;
	out = v[2];
	rom_p = load(v[1], "051-p1.p1", 1048576);
	for (i = 0; i < 1048576; i += 2) {
		u8 t = rom_p[i];
		rom_p[i] = rom_p[i + 1];
		rom_p[i + 1] = t;
	}
	rom_s = load(v[1], "051-s1.s1", 131072);
	rom_c1 = load(v[1], "051-c1.c1", 2097152);
	rom_c2 = load(v[1], "051-c2.c2", 2097152);
	conv_all(6);
	conv_all(4);
	printf("memory: %u KB\n", total / 1024);
	return 0;
}
