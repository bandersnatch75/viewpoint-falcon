/* install.c - the converter's run, the same on every machine: the ROMs (zip or files), the sounds, then
 * the files of conv.c (the 6-plane game's, the 4-plane game's, or both).  VPID.DAT last (the game asks for
 * it): after an interrupted run, the game starts it again. */
#include "zip.h"
#include "install.h"

static int from_zip;

static void load(u32 r, u8 *dest)
{
	if (!(from_zip ? zip_rom(r, dest) : find_file(r, dest)))
		p_fail(from_zip ? "The zip file cannot be read (damaged?)." : "A file of the ROM set cannot be read.");
}

/* SNDV.DAT: 'SNDV', the bytes of data, the deltas of the pages (sndv_map), the pages kept of V1 then V2
 * (t: a buffer of V1's size, the M1 ROM in it) */
static void sndv_write(u8 *t)
{
	static u32 delta[SNDV_PAGES];
	static u8 h[8 + 4 * SNDV_PAGES];
	u32 n = sndv_map(t, delta), i, r, p, per = roms[R_V1].size / 1024;
	memcpy(h, "SNDV", 4);
	for (i = 0; i <= SNDV_PAGES; i++) {
		u32 v = i ? delta[i - 1] : n;
		h[4 + 4 * i] = (u8)(v >> 24);
		h[5 + 4 * i] = (u8)(v >> 16);
		h[6 + 4 * i] = (u8)(v >> 8);
		h[7 + 4 * i] = (u8)v;
	}
	w_open("SNDV.DAT");
	w_write(h, sizeof h);
	for (r = 0; r < 2; r++) {
		load(r ? R_V2 : R_V1, t);
		for (p = 0; p < per; p = i) {		/* (runs of pages: one write each) */
			for (i = p; i < per && delta[r * per + i] != SNDV_NONE; i++)
				;
			if (i > p)
				w_write(t + p * 1024, (i - p) * 1024);
			else
				i++;
		}
	}
	w_close();
}

/* the ROMs found? (files: the sizes and CRC are checked when they are loaded) */
void install(const char *zip, int modes)
{
	u32 i;
	u8 *t;
	int n = zip ? zip_open(zip) : -1;
	if (n >= 0) {
		from_zip = 1;
		if (n < R_N) {
			p_say("This zip is not the set \"viewpoin\"");
			p_say("of MAME. Missing or different:");
			for (i = 0; i < R_N; i++)
				if (!zip_has[i])
					p_say(roms[i].name);
			p_fail("Nothing converted.");
		}
	} else {
		int miss = 0;
		for (i = 0; i < R_N; i++)
			if (!has_file(i)) {
				if (!miss++)
					p_say("ROM set not found. Missing:");
				p_say(roms[i].name);
			}
		if (miss)
			p_fail("Nothing converted.");
	}
	p_begin(modes);
	p_say("Sounds");
	t = p_alloc(roms[R_V1].size);
	load(R_M, t);
	p_emit("SNDM1.DAT", t, 0xA000);
	sndv_write(t);
	p_free(t);
	p_say("Reading the program and the tiles");
	rom_p = p_alloc(roms[R_P].size);
	load(R_P, rom_p);
	for (i = 0; i < roms[R_P].size; i += 2) {
		u8 b = rom_p[i];
		rom_p[i] = rom_p[i + 1];
		rom_p[i + 1] = b;
	}
	rom_s = p_alloc(roms[R_S].size);
	load(R_S, rom_s);
	rom_c1 = p_alloc(roms[R_C1].size);
	load(R_C1, rom_c1);
	rom_c2 = p_alloc(roms[R_C2].size);
	load(R_C2, rom_c2);
	if (from_zip)
		f_close();
	if (modes & M_6)
		conv_all(6);
	if (modes & M_4)
		conv_all(4);
}

void p_emit_raw(const char *name, const u8 *d, u32 n)
{
	w_open(name);
	w_write(d, n);
	w_close();
}
