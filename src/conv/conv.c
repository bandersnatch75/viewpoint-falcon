/* conv.c - the data files of the port from the player's ROMs: the C twin of tools-py/make_vp.py (the
 * reference: same files to the byte, scripts/conv_test.sh).  Nothing of the ROMs here: addresses, layouts
 * and our choices (recipe.h, recipe4.h: the palettes).  The comments of make_vp.py say where each format comes
 * from.  6 planes (DATA\), or 4 (DATA\P4\: `make p4`, the HUD band in a palette of its own, no debris).
 * Integers only. */
#include "conv.h"
#include "recipe.h"
#include "recipe4.h"

/* SNDV.DAT (tools-py/make_sndv.py): the 1 KB pages of the V ROMs that hold a sample of the driver's two
 * tables (M1: ADPCM-A 1-$75 at $90E5, 11 bytes; ADPCM-B 1-$37 at $963D, 26 bytes; start, end at +1, +3 in
 * 256-byte units); delta: V ROM offset - data offset (SNDV_NONE: not kept) */
u32 sndv_map(const u8 *m1, u32 *delta)
{
	static const u32 tab[2][3] = { { 0x90E5, 0x75, 11 }, { 0x963D, 0x37, 26 } };
	u32 t, e, p, k = 0;
	for (p = 0; p < SNDV_PAGES; p++)
		delta[p] = SNDV_NONE;
	for (t = 0; t < 2; t++)
		for (e = 1; e <= tab[t][1]; e++) {
			const u8 *ix = m1 + tab[t][0] + tab[t][2] * e;
			u32 s = (ix[1] | ix[2] << 8) >> 2, f = (ix[3] | ix[4] << 8) >> 2;
			if (f > SNDV_PAGES - 1)
				f = SNDV_PAGES - 1;
			for (p = s; p <= f; p++)
				delta[p] = 0;
		}
	for (p = 0; p < SNDV_PAGES; p++)
		if (delta[p] != SNDV_NONE)
			delta[p] = (p - k++) * 1024;
	return k * 1024;
}

/* buffers (checked; the sizes of this set: 3.90 MB, 367 KB with the check's room, 1958, 2205, 384...) */
#define CONV_BLOB 3960000u		/* the largest file */
#define CONV_LISTS 400000u
#define CONV_FTILES 2100u

/* the planes of what is made (set_planes): 6, or 4 (the game over scene in 6 then too) */
static u32 planes, tile_bytes, max_colors, hud_bg_i, hud_col_i;	/* (tile: 16 rows of the plane words + mask) */
static int p4;				/* the 4-plane mode: the HUD band's own palette (hud_raster), no debris */
static void set_planes(u32 np)		/* palette entries of the game: 1-max_colors, then the HUD's two */
{
	planes = np;
	tile_bytes = 32 * (np + 1);
	max_colors = np == 6 ? 61 : 15;
	hud_bg_i = max_colors + 1;
	hud_col_i = max_colors + 2;
}
#define FLOOR_ROWS 32
#define NG_SCREEN_Y0 181
/* the picture: 6 planes: the original's 224 lines; 4 planes: 184 from its line 12 (make_vp.py) */
#define Y_CROP (p4 ? 12 : 0)
#define PLAY_H (p4 ? 184 : 224)
#define FLIP_OFS (-14)
#define FIX_PALS 0x7A0E8
#define ESHOT_GID 0x37
#define PART_NONE 0x7FFE
#define SCROLL_START 160
#define END_STAGE 8
#define ROM_BASE 0x20000u
#define SM_ROM 0x1400u			/* the Sammy intro's tables ($1400-$1C7F), tiles 1-$24 */
#define SM_ROM_END 0x1C80u
#define DEMO_ROM 0x16000u		/* the attract's demos: lengths, recorded controls */
#define DEMO_ROM_END 0x16410u
#define SM_TILES 0x24u
#define ROM_END 0x40000u
#define TRIG_BASE 0x11026u
#define TRIG_END 0x13494u

u8 *rom_p, *rom_s, *rom_c1, *rom_c2;

static u32 B(u32 a) { return rom_p[a]; }
static u32 W(u32 a) { return (u32)rom_p[a] << 8 | rom_p[a + 1]; }
static s32 SW(u32 a) { return (s16)W(a); }
static u32 L(u32 a) { return W(a) << 16 | W(a + 2); }
static s32 S8(u32 b) { return (s8)b; }

static void check(int ok, const char *what)
{
	if (!ok)
		p_fail(what);
}

/* ---- output blob ------------------------------------------------------------------------------ */
static u8 *blob;
static u32 blob_n, blob_max;

static void room(u32 n) { check(blob_n + n <= blob_max, "output too large"); }
static void o8(u32 v) { room(1); blob[blob_n++] = (u8)v; }
static void o16(u32 v) { room(2); blob[blob_n++] = (u8)(v >> 8); blob[blob_n++] = (u8)v; }
static void o32(u32 v) { o16(v >> 16); o16(v); }
static void obytes(const u8 *p, u32 n) { room(n); memcpy(blob + blob_n, p, n); blob_n += n; }
static void ozero(u32 n) { room(n); memset(blob + blob_n, 0, n); blob_n += n; }
static u32 align(u32 a) { while (blob_n % a) o8(0); return blob_n; }
static void set16(u32 o, u32 v) { blob[o] = (u8)(v >> 8); blob[o + 1] = (u8)v; }
static void set32(u32 o, u32 v) { set16(o, v >> 16); set16(o + 2, v); }

/* ---- colours ---------------------------------------------------------------------------------- */
static const u8 dac[5] = { 8, 14, 30, 65, 138 };	/* (the DAC's weights, as make_vp.py) */
static u32 ng_rgb(u32 w)		/* Neo Geo word -> 0x00RRGGBB */
{
	u32 c[3], out = 0;
	int k, b;
	if (!w)
		return 0;
	c[0] = ((w >> 8 & 15) << 1) | (w >> 14 & 1);
	c[1] = ((w >> 4 & 15) << 1) | (w >> 13 & 1);
	c[2] = ((w & 15) << 1) | (w >> 12 & 1);
	for (k = 0; k < 3; k++) {
		u32 v = 0;
		for (b = 0; b < 5; b++)
			if (c[k] >> b & 1)
				v += dac[b];
		out = out << 8 | v;
	}
	return out;
}
static u32 dist(u32 a, u32 b)
{
	s32 r = (s32)(a >> 16) - (s32)(b >> 16), g = (s32)(a >> 8 & 255) - (s32)(b >> 8 & 255),
	    l = (s32)(a & 255) - (s32)(b & 255);
	return (u32)(r * r + g * g + l * l);
}
static u32 rgb256[256];
static void out_palette(void)		/* Videl palette */
{
	int i;
	for (i = 0; i < 256; i++) {
		o8(rgb256[i] >> 16 & 0xFC);
		o8(rgb256[i] >> 8 & 0xFC);
		o8(0);
		o8(rgb256[i] & 0xFC);
	}
}
static void hud_entries(void) { rgb256[hud_col_i] = 0xE8E8E8; rgb256[hud_bg_i] = 0x101018; }

/* ---- tiles ------------------------------------------------------------------------------------ */
static u32 spread_l[256], spread_r[256];	/* bit x of a byte -> nibble 7 - x, or x */
static u32 pa[64], pb[64];		/* pixel value -> its bit in 4 + 3 byte lanes (planes, mask) */

static void tables_init(void)
{
	int b, x;
	for (b = 0; b < 256; b++) {
		u32 l = 0, r = 0;
		for (x = 0; x < 8; x++)
			if (b >> x & 1) {
				l |= 1u << 4 * (7 - x);
				r |= 1u << 4 * x;
			}
		spread_l[b] = l;
		spread_r[b] = r;
	}
	for (b = 0; b < 64; b++) {
		pa[b] = (u32)(b & 1) << 24 | (u32)(b >> 1 & 1) << 16 | (u32)(b >> 2 & 1) << 8 | (u32)(b >> 3 & 1);
		pb[b] = (u32)(b >> 4 & 1) << 24 | (u32)(b >> 5 & 1) << 16 | (u32)(b != 0) << 8;
	}
}

static s32 tile_offset(u32 code)	/* in C1 / C2, -1: the gap (empty tile) */
{
	u32 o = (code * 128u) % 0x600000u;
	if (o < 0x200000u)
		return (s32)(o / 2);
	if (o < 0x400000u)
		return -1;
	o = 0x100000u + (o - 0x400000u) / 2;
	return o + 64 <= 0x200000u ? (s32)o : -1;
}

/* the 32 half rows of a tile (left, right): 8 pixels of 4 bits each, leftmost in the high nibble */
static void tile_nibbles(u32 code, int hf, int vf, u32 *out)
{
	s32 off = tile_offset(code);
	int y;
	if (off < 0) {
		memset(out, 0, 32 * sizeof(u32));
		return;
	}
	for (y = 0; y < 16; y++) {
		const u8 *a = rom_c1 + off + 2 * (vf ? 15 - y : y), *b = rom_c2 + off + 2 * (vf ? 15 - y : y);
		const u32 *t = hf ? spread_r : spread_l;
		u32 l = t[a[32]] | t[a[33]] << 1 | t[b[32]] << 2 | t[b[33]] << 3;
		u32 r = t[a[0]] | t[a[1]] << 1 | t[b[0]] << 2 | t[b[1]] << 3;
		*out++ = hf ? r : l;
		*out++ = hf ? l : r;
	}
}

/* a palette's table for pairs of pixels: lanes of 8 bits (the planes, the mask), the pair in their low bits */
typedef struct { u32 a[256], b[256]; } Pairs;
static void pairs_make(Pairs *t, const u8 *lut)
{
	int h, l;
	for (h = 0; h < 16; h++)
		for (l = 0; l < 16; l++) {
			t->a[h << 4 | l] = pa[lut[h]] << 1 | pa[lut[l]];
			t->b[h << 4 | l] = pb[lut[h]] << 1 | pb[lut[l]];
		}
}

/* the lanes a (planes 0-3), b (planes 4, 5, mask) at q, a byte apart from the next: planes, then the mask */
static void lanes_out(u8 *q, u32 a, u32 b, int mask)
{
	q[0] = (u8)(a >> 24);
	q[2] = (u8)(a >> 16);
	q[4] = (u8)(a >> 8);
	q[6] = (u8)a;
	q += 8;
	if (planes == 6) {
		q[0] = (u8)(b >> 24);
		q[2] = (u8)(b >> 16);
		q += 4;
	}
	if (mask)
		q[0] = (u8)(b >> 8);
}

/* a masked tile (bank format) at d */
static void tile_out(u8 *d, const u32 *nib, const Pairs *t)
{
	int i;
	for (i = 0; i < 32; i++) {
		u32 n = nib[i], a, b;
		a = t->a[n >> 24] << 6 | t->a[n >> 16 & 255] << 4 | t->a[n >> 8 & 255] << 2 | t->a[n & 255];
		b = t->b[n >> 24] << 6 | t->b[n >> 16 & 255] << 4 | t->b[n >> 8 & 255] << 2 | t->b[n & 255];
		lanes_out(d + (i & 1), a, b, 1);
		if (i & 1)
			d += 2 * (planes + 1);
	}
}

/* 16 chunky pixels -> the plane words */
static void words_out(u8 *d, const u8 *px)
{
	u32 a = 0, b = 0;
	int i, k;
	for (k = 0; k < 2; k++) {
		a = b = 0;
		for (i = 0; i < 8; i++) {
			a = a << 1 | pa[*px];
			b = b << 1 | pb[*px++];
		}
		lanes_out(d++, a, b, 0);
	}
}

static void nib_chunky(const u32 *nib, u8 *px)	/* 256 bytes */
{
	int i, k;
	for (i = 0; i < 32; i++)
		for (k = 28; k >= 0; k -= 4)
			*px++ = (u8)(nib[i] >> k & 15);
}

/* ---- graphics --------------------------------------------------------------------------------- */
typedef struct { s16 x, y; u32 code; u32 pal; u8 hf, vf; } Tile;	/* pal: address of 16 words, 0 none */
typedef struct { s16 dy; u16 n; } Part;

#define MAX_TILES 4096
#define MAX_PARTS 64
static Tile *ft;			/* frame_tiles: the tiles of a frame, its parts (ft_parts -1: none) */
static u32 ft_n;
static Part ft_part[MAX_PARTS];
static s32 ft_parts;

static u32 gfx_entry(u32 gid) { return L(L(0x40000) + (u32)(S8(gid) * 4)); }
static u32 frame_count(u32 gid) { return W(gfx_entry(gid) & 0xFFFFFF); }

static u32 rom_palette(u32 gid, u32 idx)
{
	u32 e = L(L(0x7A008) + (u32)(S8(gid) * 4));
	if (e == 0xFFFFFFFFu)
		return 0;
	e &= 0xFFFFFF;
	if (idx > W(e) - 1)
		idx = W(e) - 1;
	return e + 2 + 32 * idx;
}

static void flip_from(u32 n0, u32 attr, s32 dx, s32 dy)	/* tiles n0.. flipped, then moved */
{
	u32 i;
	for (i = n0; i < ft_n; i++) {
		Tile *t = ft + i;
		if (attr & 1) {
			t->x = (s16)(FLIP_OFS - t->x);
			t->hf ^= 1;
		}
		if (attr & 2) {
			t->y = (s16)(FLIP_OFS - t->y);
			t->vf ^= 1;
		}
		t->x = (s16)(t->x + dx);
		t->y = (s16)(t->y + dy);
	}
}

static void frame_rec(u32 gid, u32 frame, int depth, s32 pal_gid)
{
	u32 raw = gfx_entry(gid), e = raw & 0xFFFFFF, a = e + 2 + 2 * frame + W(e + 2 + 2 * frame), k, i;
	if (raw >> 24 == 4) {
		u32 count = W(L(e - 4) & 0xFFFFFF), order[MAX_PARTS], m = 0;
		check(count <= MAX_PARTS, "compound");
		for (k = 0; k < count; k++) {	/* by dy down, the last first */
			u32 q;
			for (q = m; q > 0; q--) {
				if (SW(a + order[q - 1] * 8) > SW(a + k * 8))
					break;
				order[q] = order[q - 1];
			}
			order[q] = k;
			m++;
		}
		for (i = 0; i < m; i++) {
			s32 dy, dx;
			u32 gf, attr, n0 = ft_n;
			k = order[i];
			dy = SW(a + k * 8);
			dx = SW(a + k * 8 + 2);
			gf = W(a + k * 8 + 4);
			attr = W(a + k * 8 + 6);
			if (!(gf & 0xFF))
				continue;
			frame_rec(gf >> 8, (gf & 0xFF) - 1, depth + 1, -1);
			flip_from(n0, attr, dx >> 4, -(dy >> 4));
			if (!depth) {
				ft_part[ft_parts].dy = (s16)dy;
				ft_part[ft_parts++].n = (u16)(ft_n - n0);
			}
		}
		return;
	}
	k = W(a);
	if (k == 0 || k == 4) {
		u32 cols = W(a + 2), rows = W(a + 4), attr = W(a + 8), pal;
		s32 ax = SW(a + 10) >> 4, ay = SW(a + 12) >> 4;
		pal = rom_palette(pal_gid < 0 ? gid : (u32)pal_gid, attr >> 8);
		for (i = 0; i < cols * rows; i++) {
			u32 t = W(a + 14 + i * 2), n0 = ft_n;
			if (!t)
				continue;
			check(ft_n < MAX_TILES, "frame tiles");
			ft[ft_n].x = (s16)(i / rows * 16 - ax);
			ft[ft_n].y = (s16)(i % rows * 16 - ay);
			ft[ft_n].code = t;
			ft[ft_n].pal = pal;
			ft[ft_n].hf = ft[ft_n].vf = 0;
			ft_n++;
			flip_from(n0, attr, 0, 0);
		}
		return;
	}
	check(k == 8 && depth < 4, "graphic kind");
	for (k = 0; k < W(a + 2); k++) {
		u32 q = a + 4 + k * 8, gf = W(q + 4), attr = W(q + 6), n0 = ft_n;
		s32 dx = SW(q) >> 4, dy = -(SW(q + 2) >> 4);
		if (!(gf & 0xFF))
			continue;
		if (attr & 1)
			dx = -dx;
		if (attr & 2)
			dy = -dy;
		frame_rec(gf >> 8 ? gf >> 8 : gid, (gf & 0xFF) - 1, depth + 1, pal_gid < 0 ? (s32)gid : pal_gid);
		flip_from(n0, attr, dx, dy);
	}
}

static void frame_tiles(u32 gid, u32 frame)
{
	ft_n = 0;
	ft_parts = gfx_entry(gid) >> 24 == 4 ? 0 : -1;
	frame_rec(gid, frame, 0, -1);
}

/* compound_posts: posts of frame 0 of a compound graphic */
static u32 posts_n;
static struct { s16 x, y; u16 gf; } posts[32];
static void compound_posts(u32 gid)
{
	u32 e = gfx_entry(gid) & 0xFFFFFF, f0 = e + 2 + W(e + 2), i;
	posts_n = W(L(e - 4) & 0xFFFFFF);
	check(posts_n <= 32, "posts");
	for (i = 0; i < posts_n; i++) {
		posts[i].x = (s16)(SW(f0 + 8 * i + 2) >> 4);
		posts[i].y = (s16)-(SW(f0 + 8 * i) >> 4);
		posts[i].gf = (u16)W(f0 + 8 * i + 4);
	}
}

/* the sets of graphics of a file: a graphic's frames [0, n), then the same flipped (bomb H) */
typedef struct { u8 gid, kind, flipped; u16 n; u32 off; } Set;	/* kind: 'C' common, 'E', 'K', 'D', 'S' */
#define MAX_SETS 256
static Set sets[MAX_SETS];
static u32 nsets;
static void add_set(u32 kind, u32 gid, u32 n, u32 flipped)
{
	check(nsets < MAX_SETS, "sets");
	sets[nsets].kind = (u8)kind;
	sets[nsets].gid = (u8)gid;
	sets[nsets].n = (u16)n;
	sets[nsets].flipped = (u8)flipped;
	nsets++;
}
static u32 set_frames(const Set *s) { return s->flipped ? 2u * s->n : s->n; }
static void set_tiles(const Set *s, u32 f)
{
	if (f < s->n)
		frame_tiles(s->gid, f);
	else {
		frame_tiles(s->gid, f - s->n);
		flip_from(0, 1, 0, 0);
		ft_parts = -1;
	}
}

/* ---- hash of 32-bit keys -> values (the tile bank, the floor cells) ----------------------------- */
#define HASH_N 32768u
static u32 *hk;				/* keys + 1 (0: free) */
static u16 *hv;
static void hash_clear(void) { memset(hk, 0, HASH_N * sizeof(u32)); }
static u32 *hash_find(u32 key, u32 *slot)
{
	u32 h = (key * 2654435761u) >> 17;
	while (hk[h] && hk[h] != key + 1)
		h = (h + 1) & (HASH_N - 1);
	*slot = h;
	return hk[h] ? hk + h : 0;
}

/* ---- fix layer -------------------------------------------------------------------------------- */
static void fix_row(u32 tile, u32 y, u8 *px)	/* 8 pixels */
{
	static const u8 base[4] = { 16, 24, 0, 8 };
	const u8 *b = rom_s + tile * 32 + y;
	int k;
	for (k = 0; k < 4; k++) {
		px[2 * k] = b[base[k]] & 15;
		px[2 * k + 1] = b[base[k]] >> 4;
	}
}
static u32 fix_color(u32 pal, u32 c) { return ng_rgb(W(FIX_PALS + 32 * pal + 2 * c)); }
static void out_planes8(const u8 *v)	/* 8 pixels -> a byte per plane */
{
	u32 a = 0, b = 0;
	int i;
	for (i = 0; i < 8; i++) {
		a = a << 1 | pa[v[i]];
		b = b << 1 | pb[v[i]];
	}
	o8(a >> 24);
	o8(a >> 16 & 255);
	o8(a >> 8 & 255);
	o8(a & 255);
	if (planes == 6) {
		o8(b >> 24);
		o8(b >> 16 & 255);
	}
}

typedef struct { u16 tile; u8 pal; } Glyph;
#define NHUD 53
static Glyph hud_glyphs[NHUD];
static const char big_chars[] = "CONTIUE?0123456789SAGLR";
static void hud_init(void)
{
	u32 n = 0, i;
	const char *s;
	for (i = 0; i < 10; i++, n++) hud_glyphs[n].tile = (u16)(0x330 + i), hud_glyphs[n].pal = 0;
	for (s = "1UP"; *s; s++, n++) hud_glyphs[n].tile = (u16)(0x300 + *s), hud_glyphs[n].pal = 2;
	for (s = "HIGSCORE"; *s; s++, n++) hud_glyphs[n].tile = (u16)(0x300 + *s), hud_glyphs[n].pal = 1;
	hud_glyphs[n].tile = 0x3A0, hud_glyphs[n++].pal = 4;
	for (i = 0; i < 3; i++, n++) hud_glyphs[n].tile = (u16)(0x3A1 + i), hud_glyphs[n].pal = 5;
	hud_glyphs[n].tile = 0x320, hud_glyphs[n++].pal = 0;
	for (i = 0; i < 5; i++, n++) hud_glyphs[n].tile = (u16)(0x5A8 + i), hud_glyphs[n].pal = 0;
	for (i = 0; i < 10; i++, n++) hud_glyphs[n].tile = (u16)(0x5AE + i), hud_glyphs[n].pal = 0;
	for (s = "INSERTCOPUHA"; *s; s++, n++) hud_glyphs[n].tile = (u16)(0x300 + *s), hud_glyphs[n].pal = 3;
	check(n == NHUD, "HUD glyphs");
}

static u32 nearest(u32 rgb)		/* closest game colour, the HUD's white included */
{
	u32 i, best = 1, d = dist(rgb256[1], rgb);
	for (i = 2; i <= max_colors; i++)
		if (dist(rgb256[i], rgb) < d)
			d = dist(rgb256[i], rgb), best = i;
	if (!p4 && dist(rgb256[hud_col_i], rgb) < d)	/* (4 planes: the HUD band has its own palette) */
		best = hud_col_i;
	return best;
}
/* glyph colours: per fix palette, the palette entry of each colour */
static u8 glyph_lut[16][16];
static void glyph_luts(u32 (*f)(u32), u32 bg)
{
	u32 p, c;
	for (p = 0; p < 16; p++) {
		glyph_lut[p][0] = (u8)bg;
		for (c = 1; c < 16; c++)
			glyph_lut[p][c] = (u8)f(fix_color(p, c));
	}
}
/* 4 planes: the HUD glyphs in the band's own palette (hud_raster of make_vp.py: index 0 black, the 15
 * commonest colours of the glyphs, the others as the closest) */
static u8 hr_glyphs[NHUD * 8 * 4];
static u32 hr_pal[16];
static void hud_raster(void)
{
	static u32 rgb[256], cnt[256];
	u32 n = 0, g, y, x, i, k, keep;
	u8 px[8];
	for (g = 0; g < NHUD; g++)
		for (y = 0; y < 8; y++) {
			fix_row(hud_glyphs[g].tile, y, px);
			for (x = 0; x < 8; x++) {
				u32 c = px[x] ? fix_color(hud_glyphs[g].pal, px[x]) : 0;
				if (!c)
					continue;
				for (i = 0; i < n && rgb[i] != c; i++)
					;
				if (i == n) {
					check(n < 256, "HUD colours");
					rgb[n] = c, cnt[n++] = 0;
				}
				cnt[i]++;
			}
		}
	for (i = 1; i < n; i++)			/* by count down, then colour */
		for (k = i; k > 0 && (cnt[k - 1] < cnt[k] || (cnt[k - 1] == cnt[k] && rgb[k - 1] > rgb[k])); k--) {
			u32 t = rgb[k]; rgb[k] = rgb[k - 1]; rgb[k - 1] = t;
			t = cnt[k]; cnt[k] = cnt[k - 1]; cnt[k - 1] = t;
		}
	keep = n < 15 ? n : 15;
	memset(hr_pal, 0, sizeof hr_pal);
	for (i = 0; i < keep; i++)
		hr_pal[i + 1] = rgb[i];
	for (g = 0, k = 0; g < NHUD; g++)
		for (y = 0; y < 8; y++) {
			u32 a = 0;
			fix_row(hud_glyphs[g].tile, y, px);
			for (x = 0; x < 8; x++) {
				u32 c = px[x] ? fix_color(hud_glyphs[g].pal, px[x]) : 0, best = 0, d = 0xFFFFFFFFu;
				if (c)
					for (i = 1; i <= keep; i++)
						if (dist(hr_pal[i], c) < d)
							d = dist(hr_pal[i], c), best = i;
				a = a << 1 | pa[best];
			}
			hr_glyphs[k++] = (u8)(a >> 24);
			hr_glyphs[k++] = (u8)(a >> 16);
			hr_glyphs[k++] = (u8)(a >> 8);
			hr_glyphs[k++] = (u8)a;
		}
}
static void out_hud(void)		/* 8 rows of a byte per plane per glyph, background hud_bg_i */
{
	u32 g, y, x;
	u8 px[8];
	if (p4) {
		obytes(hr_glyphs, sizeof hr_glyphs);
		return;
	}
	for (g = 0; g < NHUD; g++)
		for (y = 0; y < 8; y++) {
			fix_row(hud_glyphs[g].tile, y, px);
			for (x = 0; x < 8; x++)
				px[x] = glyph_lut[hud_glyphs[g].pal][px[x]];
			out_planes8(px);
		}
}
static void overlay_glyph(u32 tile, u32 pal)
{
	u32 y, x, m;
	u8 px[8];
	for (y = 0; y < 8; y++) {
		fix_row(tile, y, px);
		for (m = x = 0; x < 8; x++) {
			if (px[x]) {
				m |= 1u << (7 - x);
				px[x] = glyph_lut[pal][px[x]];
			}
		}
		o8(m);
		out_planes8(px);
	}
}
static const u8 font_codes[] = {
	0x20, 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P', 'Q', 'R', 'S', 'T',
	'U', 'V', 'W', 'X', 'Y', 'Z', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 0x80, 0x81, 0x82, 0x83,
	0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x7F, 0x2C, 0x2E, 0x26, 0x21, 0x3F, 0x1A, 0x1B, 0x1C, 0x1D, 0x1E, 0x1F
};
static u32 font_char(u32 c) { u32 a = 0x105A8 + 2 * c; return a + W(a); }
static Glyph tgl[128];			/* the title's glyphs (title_glyphs) */
static u32 ntgl;
static void title_glyphs(void);
static u32 overlay_names;		/* glyphs before the big font */
static u32 overlay_size(void)
{
	u32 n = 4 * (sizeof big_chars - 1) + 18 + 10 + 1, i;
	n = ((n + 3) & ~3u) + 40;
	for (i = 0; i < sizeof font_codes; i++)
		n += 3 * B(font_char(font_codes[i])) * B(font_char(font_codes[i]) + 1);
	title_glyphs();				/* the title over the demos: glyphs, logo */
	n += ntgl + B(font_char(9)) * B(font_char(9) + 1);
	return n * 8 * (planes + 1);
}
static void out_overlay(void)
{
	const char *s;
	u32 k, i, n;
	for (s = big_chars; *s; s++)
		for (k = 0; k < 4; k++)
			overlay_glyph(W(font_char((u8)*s) + 2 + 2 * k), 0);
	n = 4 * (sizeof big_chars - 1);
	for (s = "INSERTCOPUHADYLBKM"; *s; s++, n++)
		overlay_glyph(0x300u + (u8)*s, 2);
	for (i = 0; i < 10; i++, n++)
		overlay_glyph(0x330 + i, 0);
	overlay_glyph(0x491, 1);
	n++;
	for (; n % 4; n++)
		ozero(8 * (planes + 1));
	for (i = 0; i < 10; i++, n += 4)
		for (k = 0; k < 4; k++)
			overlay_glyph(W(font_char('0' + i) + 2 + 2 * k), 1);
	overlay_names = n;
	for (k = 0; k < 3; k++)
		for (i = 0; i < sizeof font_codes; i++) {
			u32 a = font_char(font_codes[i]), j;
			for (j = 0; j < B(a) * B(a + 1); j++)
				overlay_glyph(W(a + 2 + 2 * j), k);
		}
	title_glyphs();
	for (i = 0; i < ntgl; i++)
		overlay_glyph(tgl[i].tile, tgl[i].pal);
	k = font_char(9);
	for (i = 0; i < B(k) * B(k + 1); i++)
		overlay_glyph(W(k + 2 + 2 * i), 6);
}

/* ---- areas ------------------------------------------------------------------------------------ */
static u8 pals[512][32];		/* area_palettes: palette RAM (big-endian words) */
static void area_palettes(u32 area, int keep)
{
	u32 a = L(0x7A000) + 2 * (area + 1), n, i;
	if (!keep)
		memset(pals, 0, sizeof pals);
	a += W(a);
	while ((n = W(a)) != 0) {
		u32 src, dst;
		a += 2;
		if (n >= 0x8000 && n < 0xC000)
			continue;
		check(!(n & 0x8000), "palette command");
		src = L(a);
		dst = L(a + 4);
		a += 8;
		for (i = 0; i < n; i++) {
			u32 c = (dst - 0x400000) / 2 + i;
			check(c / 16 < 512, "palette");
			pals[c / 16][c % 16 * 2] = (u8)B(src + 2 * i);
			pals[c / 16][c % 16 * 2 + 1] = (u8)B(src + 2 * i + 1);
		}
	}
}

typedef struct { u32 code; u16 attr; u16 on; } Cell;
#define MAX_COLS 448
static Cell *cells;			/* [column][row][layer] */
static u32 fcols, floop, floopw, layers_n;
#define CELL(c, r, l) (cells + ((c) * FLOOR_ROWS + (r)) * 2 + (l))

static u32 area_desc(u32 area) { return L(L(0x80000) + 4 * area); }
static u32 layer_mode(u32 area, u32 l) { return W(area_desc(area) + 14 + 6 * l); }

/* the layers of an area in cells: [column][row][layer]; fcols: columns of layer 0 up to the end of its loop */
static u32 layer_cols[2];
static void area_cells(u32 area)
{
	u32 desc = area_desc(area), l, x, c, s, k;
	layers_n = (B(desc + 1) & 3) ? 2 : 1;
	memset(cells, 0, MAX_COLS * FLOOR_ROWS * 2 * sizeof(Cell));
	for (l = 0; l < layers_n; l++) {
		u32 a = L(desc + 14 + 6 * l + 2);
		x = 0;
		for (;;) {
			u32 count = W(a), w = W(a + 4), blk = L(a + 6), m;
			check(count != 0xFFFF && W(a + 2) == FLOOR_ROWS, "floor segment");
			for (m = 0; m < (count ? count : 1); m++) {
				check(x + w <= MAX_COLS, "floor columns");
				if (blk) {
					u32 a4 = blk + 2, idx = a4 + W(blk) * 4;
					for (c = 0; c < w; c++)
						for (s = 0; s < FLOOR_ROWS / 2; s++) {
							u32 e = a4 + W(idx + (c * (FLOOR_ROWS / 2) + s) * 2);
							for (k = 0; k < 2; k++) {
								u32 code = W(e + k * 4), attr = W(e + k * 4 + 2);
								code |= (attr >> 4 & 15) << 16;
								if (code) {
									Cell *q = CELL(x + c, s * 2 + k, l);
									q->code = code;
									q->attr = (u16)attr;
									q->on = 1;
								}
							}
						}
				}
				x += w;
			}
			if (!count) {
				if (!l) {
					floop = x - w;
					floopw = w;
				}
				break;
			}
			a += 10;
		}
		layer_cols[l] = x;
	}
	fcols = floop + floopw;
}

/* ---- stage: kinds ----------------------------------------------------------------------------- */
typedef struct {
	u32 script, atab, path;
	u8 gid, big, field, state, beh, pidx, flags, cls, type, set_gid;
	s16 hp, offv, offu, next;
	u32 set, box;
} Kind;
#define MAX_KINDS 250
static Kind kinds[MAX_KINDS];
static u32 nkinds;
static s16 first_part[256];
static u8 types[256];
static u32 ntypes;

static const u8 kind_types1[] = {
	0x03, 0x0A, 0x11, 0x13, 0x24, 0x0B, 0x04, 0x08, 0x2C, 0x2D, 0x2E, 0x36, 0x37, 0x4E, 0x4F, 0x52,
	0x0C, 0x0F, 0x06, 0x16, 0x05, 0x2B, 0x33, 0x21, 0x23, 0x01, 0x02, 0x3E,
	0x3F					/* (DEATH_DECOR of make_vp.py) */
};
static const u8 spawned[7][14] = {	/* (0 ends; + DEATH_TYPES, DEATH_DECOR of make_vp.py) */
	{ 0 }, { 0 }, { 0x62, 0x63, 0x3C, 0x6D, 0x42, 0x25, 0 }, { 0x1A, 0x3F, 0x47, 0x45, 0 }, { 0x4A, 0x10, 0x3F, 0 },
	{ 0x05, 0x3C, 0x6D, 0x1A, 0x47, 0x45, 0x42, 0 },
	{ 0x3F, 0x10, 0x71, 0x5C, 0x45, 0x6F, 0x70, 0x2A, 0x65, 0x06, 0x05, 0x69, 0x1D, 0 }
};
static const u8 shot_types[7][6] = {	/* (0 ends) */
	{ 0 }, { 5, 0 }, { 3, 4, 0 }, { 10, 0 }, { 11, 15, 16, 17, 0 }, { 4, 5, 0 }, { 11, 17, 18, 21, 26, 0 }
};

typedef struct { u32 addr, script; u16 pos, flags, section; s16 u, v; u8 param, type; } Rec;
#define MAX_RECS 512
static Rec *recs;
static u32 nrecs;
static u32 sec_addr[64], nsecs;		/* sections of a single list stage */

static u32 read_list(u32 a, u32 section)	/* records from a until $FFFF, appended */
{
	u32 n = 0;
	while (a && W(a) != 0xFFFF) {
		Rec *r = recs + nrecs++;
		check(nrecs < MAX_RECS, "records");
		r->addr = a;
		r->pos = (u16)W(a);
		r->flags = (u16)W(a + 2);
		r->u = (s16)W(a + 4);
		r->v = (s16)W(a + 6);
		r->param = (u8)B(a + 8);
		r->type = (u8)B(a + 9);
		r->section = (u16)section;
		r->script = r->type == 0xFF ? L(a + 10) : 0;
		a += r->type == 0xFF ? 14 : 10;
		n++;
	}
	return n;
}
static u32 dual_n, dual_a[16], dual_na[16], dual_b[16], dual_nb[16];	/* lists of a stage with sections */
static int stage_records(u32 stage)	/* 1: sections */
{
	u32 base = L(L(0x20004) + stage * 4), n = W(base) - 1, i, k;
	nrecs = 0;
	dual_n = 0;
	if (B(0xCB2A + stage) != 1) {
		check(n <= 16, "sections");
		for (i = 0; i < n; i++) {
			u32 a = base + 2 + 4 * i;
			dual_a[i] = nrecs;
			dual_na[i] = read_list(W(a) ? a + W(a) : 0, i);
			dual_b[i] = nrecs;
			dual_nb[i] = read_list(W(a + 2) ? a + 2 + W(a + 2) : 0, i);
		}
		dual_n = n;
		return 1;
	}
	nsecs = n;
	check(nsecs <= 64, "sections");
	for (i = 0; i < n; i++)
		sec_addr[i] = base + 2 + 2 * i + W(base + 2 + 2 * i);
	read_list(sec_addr[0], 0);
	for (i = 0; i < nrecs; i++)
		for (k = 0; k < n; k++)
			if (sec_addr[k] <= recs[i].addr)
				recs[i].section = (u16)k;
	return 0;
}

static void add_type(u32 t)
{
	u32 i;
	if (t == 0xFF)
		return;
	for (i = 0; i < ntypes; i++)
		if (types[i] == t)
			return;
	types[ntypes++] = (u8)t;
}
static void stage_types(u32 stage)
{
	u32 i, k;
	ntypes = 0;
	if (stage == 1) {
		for (i = 0; i < sizeof kind_types1 - (u32)p4; i++)	/* (4 planes: no crater, DEATH_DECOR) */
			types[ntypes++] = kind_types1[i];
		return;
	}
	for (i = 0; i < nrecs; i++) {
		u32 a = recs[i].script;
		if (recs[i].type != 0xFF) {
			add_type(recs[i].type);
			continue;
		}
		k = W(a);
		if (k == 4) {
			add_type(W(a + 2));
			add_type(W(a + 10));
		} else if (k == 8) {
			add_type(W(a + 2));
			add_type(B(a + 5));
		} else if (k == 0)
			for (k = 0; k < W(a + 2); k++)
				add_type(B(a + 10 + 2 * k + 1));
	}
	add_type(1);
	add_type(2);
	add_type(0x3E);
	if (stage <= 6)
		for (i = 0; spawned[stage][i]; i++)
			if (!(p4 && stage == 4 && spawned[stage][i] == 0x3F))	/* (DEATH_DECOR) */
				add_type(spawned[stage][i]);
}

static void kind_parts(void)
{
	u32 t, i, n;
	nkinds = 0;
	for (i = 0; i < 256; i++)
		first_part[i] = -1;
	for (t = 0; t < ntypes; t++) {
		u32 s0 = L(L(0x20000) + types[t] * 4u);
		first_part[types[t]] = (s16)nkinds;
		n = B(s0) ? B(s0 + 1) : 1;
		check(B(s0) <= 2, "type script");
		for (i = 0; i < n; i++) {
			u32 s = B(s0) ? s0 + 2 + 20 * i : s0, extra = L(s + 16);
			s32 hp;
			Kind *k = kinds + nkinds;
			check(nkinds < MAX_KINDS, "kinds");
			k->script = s;
			k->gid = (u8)B(s + 1);
			k->flags = B(s + 7) & 0x1F;
			hp = SW(L(0x20010) + (u32)(2 * S8(k->gid)));
			k->big = hp < -16;
			if (hp < -16) {
				hp = 2 * hp & 0xFFFF;
				if (hp >= 0xFFF0)
					hp = 0xFFE0;
				if (hp >= 0x8000)
					hp = 0;
			}
			k->hp = (s16)(hp < 0 ? 0 : hp);
			k->atab = L(s + 8) & 0xFFFFFF;
			if (k->atab == 0xFFFFFF)
				k->atab = 0;
			k->pidx = (u8)B(s + 6);
			k->path = k->pidx ? L(s + 12) & 0xFFFFFF : 0;
			k->field = (u8)B(s + 2);
			k->state = (u8)B(s + 3);
			k->beh = (u8)B(s + 5);
			k->cls = k->flags & 2 ? 2 : k->flags & 1 ? 1 : 0;
			k->offv = k->offu = 0;
			if (extra != 0xFFFFFFFFu && i) {
				k->offv = (s16)W(s + 16);
				k->offu = (s16)W(s + 18);
			}
			k->type = types[t];
			k->next = (s16)(i + 1 < n ? (s32)nkinds + 1 : -1);
			k->set_gid = k->gid;
			nkinds++;
		}
	}
}

/* ---- stage: waves ------------------------------------------------------------------------------ */
typedef struct { u16 tick, kind, param, wf, ang, pad; s16 u0, v0; s32 pos16; } Wave;
#define MAX_WAVES 512
static Wave *waves;
static u32 nwaves;
typedef struct { s16 v[6]; } Gate;
static Gate gates[64];
static u32 ngates;

static void ng_sincos(u32 ang, s32 *sn, s32 *cs)	/* $11438 */
{
	u32 d0, off;
	s32 s, c;
	ang &= 255;
	d0 = ang << 6;
	off = ang & 0x40 ? (0u - d0) & 0x1FFC : d0 & 0xFFC;
	s = SW(0x11494 + off);
	c = SW(0x11494 + off + 2);
	if (!(ang & 0x80)) {
		if (ang & 0x40)
			c = -c;
	} else {
		s = -s;
		if (!(ang & 0x40))
			c = -c;
	}
	*sn = s >> 4;
	*cs = c >> 4;
}

static u32 tick_of(s32 pos)		/* round(2 pos / 59.185 * 50), not below 0 */
{
	return pos <= 0 ? 0 : (200000u * (u32)pos + 59185u) / 118370u;
}

static Wave *new_wave(u32 tick, s32 u0, s32 v0, s32 kind, u32 param, u32 wf, u32 ang, s32 pos16, u32 pad)
{
	Wave *w = waves + nwaves++;
	check(nwaves < MAX_WAVES, "waves");
	w->tick = (u16)tick;
	w->u0 = (s16)u0;
	w->v0 = (s16)v0;
	w->kind = (u16)kind;
	w->param = (u16)param;
	w->wf = (u16)wf;
	w->ang = (u16)ang;
	w->pos16 = pos16;
	w->pad = (u16)pad;
	return w;
}

/* waves of the records r0..r0+n, sorted by tick; rel: a B list (ticks from its section's start) */
static void stage_waves(u32 r0, u32 n, int rel)
{
	u32 i, j, start = rel ? 0 : SCROLL_START;
	nwaves = 0;
	for (i = r0; i < r0 + n; i++) {
		Rec *r = recs + i;
		u32 d1 = r->flags & 3, d2 = r->flags >> 4 & 15, mode = r->u & 3, wf, tick, a, ang;
		s32 u = r->u & ~7, u0, v0, pos16;
		if (r->flags & 0x8000 ? !(d1 == 1 && (d2 == 0 || d2 == 1)) : !(d1 <= 1 && (d2 == 0 || d2 <= 1)))
			continue;
		if (mode == 0) {
			u0 = 2 * u;
			v0 = 16 * r->v;
		} else if (mode == 1) {
			u0 = 2 * u;
			v0 = 16 * r->v - 16 * r->pos;
		} else if (mode == 2) {
			u0 = -2 * u + 8 * r->v;
			v0 = 2 * u + 8 * r->v + 8 - 16 * r->pos;
		} else
			continue;
		tick = tick_of((s32)r->pos - (s32)start);
		pos16 = 16 * ((s32)r->pos + (rel ? SCROLL_START : 0));
		wf = r->u & 4 ? 1 : 0;
		if (r->type != 0xFF) {
			if (first_part[r->type] >= 0)
				new_wave(tick, u0, v0, first_part[r->type], r->param, wf, 0, pos16, 0);
			continue;
		}
		a = r->script;
		if (W(a) == 4) {
			Gate *g = gates + ngates;
			check(ngates < 64, "gates");
			g->v[0] = first_part[W(a + 10)];
			g->v[1] = (s16)W(a + 12);
			g->v[2] = (s16)W(a + 14);
			g->v[3] = (s16)W(a + 4);
			g->v[4] = (s16)W(a + 6);
			g->v[5] = (s16)W(a + 8);
			new_wave(tick, u0, v0, first_part[W(a + 2)], r->param, wf | 2, 0, pos16, ngates);
			ngates++;
			continue;
		}
		if (W(a) == 8) {
			new_wave(tick, u0, v0, first_part[W(a + 2)], r->param, wf | 4, 0, pos16,
				 (u32)first_part[B(a + 5)] | B(a + 4) << 8);
			continue;
		}
		check(W(a) == 0, "$FF record");
		ang = W(a + 6);
		for (j = 0; j < W(a + 2); j++) {
			u32 param = B(a + 10 + 2 * j), typ = B(a + 11 + 2 * j);
			s32 sn, cs, radius = SW(a + 4), step = SW(a + 8);
			ng_sincos(((ang + 0x80) & 0xFFFF) >> 8, &sn, &cs);
			if (first_part[typ] >= 0)
				new_wave(tick, u0 + (sn * radius >> 8), v0 + (cs * radius >> 8), first_part[typ],
					 param, wf, (ang + (step < 0 ? 0x4000 : 0xC000)) & 0xFFFF, pos16, 0);
			ang = (ang + (u32)step) & 0xFFFF;
		}
	}
	for (i = 1; i < nwaves; i++) {		/* stable */
		Wave w = waves[i];
		for (j = i; j > 0 && waves[j - 1].tick > w.tick; j--)
			waves[j] = waves[j - 1];
		waves[j] = w;
	}
}
static void out_waves(void)
{
	u32 i;
	for (i = 0; i < nwaves; i++) {
		Wave *w = waves + i;
		o16(w->tick);
		o16((u16)w->u0);
		o16((u16)w->v0);
		o16(w->kind);
		o16(w->param);
		o16(w->wf);
		o16(w->ang);
		o16(w->pad);
	}
	o16(0x7FFF);
}

/* ---- stage: palettes ---------------------------------------------------------------------------- */
#define MAX_SLOTS 256
static u8 slot_key[MAX_SLOTS][32];
static u8 slot_lut[MAX_SLOTS][16];
static Pairs *slot_pairs[MAX_SLOTS];
static Pairs *pairs_pool;
static u32 nslots;
static u32 pal_cache_a[256];
static u16 pal_cache_s[256];

static u32 slot_of(const u8 *key, int add)
{
	u32 i;
	for (i = 0; i < nslots; i++)
		if (!memcmp(slot_key[i], key, 32))
			return i;
	check(add && nslots < MAX_SLOTS, "palette slots");
	memcpy(slot_key[nslots], key, 32);
	return nslots++;
}
static u32 slot_of_pal(u32 pal, int add)	/* pal: ROM address (0: none, slot 0) */
{
	u32 h = pal >> 1 & 255;
	if (!pal)
		return 0;
	if (pal_cache_a[h] != pal) {
		pal_cache_s[h] = (u16)slot_of(rom_p + pal, add);
		pal_cache_a[h] = pal;
	}
	return pal_cache_s[h];
}
static u32 distinct[1024], ndistinct;
static u32 distinct_of(u32 rgb)		/* index in the order met */
{
	u32 i;
	for (i = 0; i < ndistinct; i++)
		if (distinct[i] == rgb)
			return i;
	check(ndistinct < 1024, "colours");
	distinct[ndistinct] = rgb;
	return ndistinct++;
}

/* the palette and the tables per slot, from the recipe when the colours are too many */
static void make_palette(const u8 *recipe, u32 recipe_n, const u8 *fixrec, u32 fixrec_n)
{
	u32 s, c, i, k;
	ndistinct = 0;
	memset(rgb256, 0, sizeof rgb256);
	check(nslots * 15 > max_colors, "palette layout");
	for (s = 0; s < nslots; s++) {
		slot_lut[s][0] = 0;
		for (c = 1; c < 16; c++) {
			u32 w = (u32)slot_key[s][2 * c] << 8 | slot_key[s][2 * c + 1];
			i = distinct_of(ng_rgb(w));
			slot_lut[s][c] = recipe_n ? (i < recipe_n ? recipe[2 * i] : 0) : (u8)(i + 1);
		}
	}
	if (ndistinct <= max_colors) {
		check(!recipe_n, "palette recipe");
		for (i = 0; i < ndistinct; i++)
			rgb256[i + 1] = distinct[i];
	} else {
		check(recipe_n == ndistinct, "palette recipe");
		for (k = 1; k <= max_colors; k++) {
			u32 r = 0, g = 0, b = 0, t = 0;
			for (i = 0; i < ndistinct; i++)
				if (recipe[2 * i] == k) {
					u32 w = recipe[2 * i + 1];
					r += w * (distinct[i] >> 16);
					g += w * (distinct[i] >> 8 & 255);
					b += w * (distinct[i] & 255);
					t += w;
				}
			if (t)
				rgb256[k] = (2 * r + t) / (2 * t) << 16 | (2 * g + t) / (2 * t) << 8
					| (2 * b + t) / (2 * t);
		}
		for (k = 1; fixrec_n && k <= max_colors; k++) {	/* 4 planes: the ship's and shots' centres */
			u32 r = 0, g = 0, b = 0, t = 0;
			for (i = 0; i < fixrec_n; i++)
				if (fixrec[4 * i + 2] == k) {
					u32 w = fixrec[4 * i + 3], c = (u32)fixrec[4 * i] << 8 | fixrec[4 * i + 1];
					check(c < ndistinct, "palette recipe");
					r += w * (distinct[c] >> 16);
					g += w * (distinct[c] >> 8 & 255);
					b += w * (distinct[c] & 255);
					t += w;
				}
			if (t)
				rgb256[k] = (2 * r + t) / (2 * t) << 16 | (2 * g + t) / (2 * t) << 8
					| (2 * b + t) / (2 * t);
		}
	}
	hud_entries();
	for (s = 0; s < MAX_SLOTS; s++)
		slot_pairs[s] = 0;
}
static const Pairs *pairs_of(u32 slot)	/* (a few kept) */
{
	static u32 used[16], next;
	u32 i;
	if (slot_pairs[slot])
		return slot_pairs[slot];
	i = next++ & 15;
	if (used[i] && slot_pairs[used[i] - 1] == pairs_pool + i)
		slot_pairs[used[i] - 1] = 0;
	used[i] = slot + 1;
	slot_pairs[slot] = pairs_pool + i;
	pairs_make(pairs_pool + i, slot_lut[slot]);
	return pairs_pool + i;
}

/* ---- stage: tile bank ---------------------------------------------------------------------------- */
static u8 *bank;
static u32 nbank, bank_max;
static u32 add_tile(u32 code, u32 slot, u32 hf, u32 vf)
{
	u32 key = (code << 10 | slot << 2 | hf << 1 | vf), h, nib[32];
	if (hash_find(key, &h))
		return hv[h];
	check(nbank < bank_max && nbank < 0xFFFF, "tile bank");
	hk[h] = key + 1;
	hv[h] = (u16)nbank;
	tile_nibbles(code, (int)hf, (int)vf, nib);
	tile_out(bank + nbank * tile_bytes, nib, pairs_of(slot));
	return nbank++;
}

/* a set's data at the current place of the blob (the tiles added to the bank); lists first in "lists" */
static u8 *lists;
static u32 lists_n;
#define LISTS_MAX CONV_LISTS
static void l16(u32 v) { lists[lists_n++] = (u8)(v >> 8); lists[lists_n++] = (u8)v; }

static u32 set_start[MAX_SETS + 1];	/* in lists */
static void set_lists(u32 si)
{
	Set *s = sets + si;
	u32 nf = set_frames(s), f, t, i, start = lists_n, p, tab = lists_n;
	lists_n += 2 * nf;
	for (f = 0; f < nf; f++) {
		u32 o = lists_n - start;
		lists[tab + 2 * f] = (u8)(o >> 8);
		lists[tab + 2 * f + 1] = (u8)o;
		set_tiles(s, f);
		check(lists_n + ft_n * 6 + 1024 < LISTS_MAX, "set lists");
		if (ft_parts >= 0) {
			l16(PART_NONE);
			l16((u32)ft_parts);
			o = 4 * (u32)ft_parts;
			for (i = 0; i < (u32)ft_parts; i++) {
				l16((u16)ft_part[i].dy);
				l16(o - (4 * i + 2));
				o += 6u * ft_part[i].n + 2;
			}
		}
		for (i = p = t = 0; t < ft_n || (ft_parts >= 0 && p < (u32)ft_parts); t++) {
			while (ft_parts >= 0 && p < (u32)ft_parts && i == ft_part[p].n) {
				l16(0x7FFF);
				p++;
				i = 0;
			}
			if (t >= ft_n)
				break;
			l16((u16)ft[t].x);
			l16((u16)ft[t].y);
			l16(add_tile(ft[t].code, slot_of_pal(ft[t].pal, 0), ft[t].hf, ft[t].vf));
			i++;
		}
		if (ft_parts < 0)
			l16(0x7FFF);
	}
	check(lists_n - start < 0x8000, "set size");
	set_start[si] = start;
	set_start[si + 1] = lists_n;
}
static u32 set_size(u32 si)		/* bytes of its data */
{
	u32 nf = set_frames(sets + si), f, n = 2 * nf;
	for (f = 0; f < nf; f++) {
		set_tiles(sets + si, f);
		n += 6 * ft_n + (ft_parts < 0 ? 2 : 4 + 6 * (u32)ft_parts);
	}
	return n;
}
static u32 out_set(u32 si)
{
	u32 o = align(2);
	obytes(lists + set_start[si], set_start[si + 1] - set_start[si]);
	return o;
}

/* ---- stage: floor ---------------------------------------------------------------------------------- */
static u8 *ftiles;			/* 32 bytes per plane each */
static u32 nftiles, ftiles_max;
static u32 *fhash;			/* per tile: hash of its pixels; chains */
static s32 *fnext, fhead[4096];
static u8 pal_slot[512];

static u32 floor_tile(const Cell *c, u32 nl)
{
	static u8 px[256], src[256];
	u32 l, i, h = 0, nib[32];
	u32 fb = 32 * planes;
	u8 *d = ftiles + fb * nftiles;
	s32 t;
	check(nftiles < ftiles_max, "floor tiles");
	memset(px, 0, 256);
	for (l = 0; l < nl; l++) {
		const u8 *lut;
		if (!c[l].on)
			continue;
		tile_nibbles(c[l].code, c[l].attr & 1, c[l].attr >> 1 & 1, nib);
		nib_chunky(nib, src);
		lut = slot_lut[pal_slot[c[l].attr >> 8]];
		for (i = 0; i < 256; i++)
			if (src[i])
				px[i] = lut[src[i]];
	}
	for (i = 0; i < 16; i++)
		words_out(d + 2 * planes * i, px + 16 * i);
	for (i = 0; i < fb; i += 4)
		h = h * 33 + ((u32)d[i] << 24 | (u32)d[i + 1] << 16 | (u32)d[i + 2] << 8 | d[i + 3]);
	h ^= h >> 13;
	for (t = fhead[h & 4095]; t >= 0; t = fnext[t])
		if (fhash[t] == h && !memcmp(ftiles + fb * t, d, fb))
			return (u32)t;
	fhash[nftiles] = h;
	fnext[nftiles] = fhead[h & 4095];
	fhead[h & 4095] = (s32)nftiles;
	return nftiles++;
}

/* floor_tile with the cells met kept (the same cells come again and again) */
typedef struct { u32 a, b, c; u16 t, on; } CellKey;
static CellKey *ckeys;
static u32 nckeys;
#define CK_N 4096u
static u32 floor_cell(const Cell *q, u32 nl)
{
	u32 a = q[0].on ? q[0].code | 0x80000000u : 0, b = 0, c = q[0].on ? q[0].attr : 0, h;
	if (nl > 1 && q[1].on) {
		b = q[1].code | 0x80000000u;
		c |= (u32)q[1].attr << 16;
	}
	h = ((a * 2654435761u) ^ (b * 40503u) ^ (c * 2246822519u)) >> 20;
	while (ckeys[h].on && (ckeys[h].a != a || ckeys[h].b != b || ckeys[h].c != c))
		h = (h + 1) & (CK_N - 1);
	if (!ckeys[h].on) {
		check(++nckeys < CK_N - 64, "floor cells");
		ckeys[h].on = 1;
		ckeys[h].a = a;
		ckeys[h].b = b;
		ckeys[h].c = c;
		ckeys[h].t = (u16)floor_tile(q, nl);
	}
	return ckeys[h].t;
}

/* ---- stage: hit boxes -------------------------------------------------------------------------------- */
static u32 *reloc;
static u32 nreloc;
#define MAX_RELOC 5000
static u16 boxd[2048], boxd_n;		/* a box list: count, 4 words per box */
static void box_one(u32 v)
{
	boxd_n = 0;
	if (!v)
		boxd[boxd_n++] = 0;
	else if (v & 0x80000000u) {
		u32 q = v & 0xFFFFFF, i;
		check(W(q) * 4 < 2000, "boxes");
		boxd[boxd_n++] = (u16)W(q);
		for (i = 0; i < 4 * W(q); i++)
			boxd[boxd_n++] = (u16)W(q + 2 + 2 * i);
	} else {
		boxd[0] = 1;
		boxd[1] = boxd[2] = 0;
		boxd[3] = (u16)(v >> 16);
		boxd[4] = (u16)v;
		boxd_n = 5;
	}
}
static u32 *box_at;			/* offsets of the box lists put */
static u32 nboxes;
static u32 box_put(void)		/* offset in the blob of the list boxd */
{
	u32 i, k;
	for (i = 0; i < nboxes; i++) {
		const u8 *p = blob + box_at[i];
		for (k = 0; k < boxd_n; k++)
			if (p[2 * k] != boxd[k] >> 8 || p[2 * k + 1] != (boxd[k] & 255))
				break;
		if (k == boxd_n)
			return box_at[i];	/* (the count first: the same length) */
	}
	check(nboxes < 512, "box lists");
	box_at[nboxes] = align(2);
	for (k = 0; k < boxd_n; k++)
		o16(boxd[k]);
	return box_at[nboxes++];
}

/* ---- a stage ------------------------------------------------------------------------------------------ */
enum { H_MAGIC, H_FLOOR_TILES, H_FLOOR_MAP, H_FLOOR_COLS, H_FLOOR_LOOP, H_FLOOR_LOOPW, H_WAVES, H_NWAVES,
	H_WAVE_LAST, H_NKINDS, H_ITEM_BOMB, H_ITEM_OPT, H_BOSS_KIND, H_NBANK, H_STAGE, H_AREA, H_NRESTARTS,
	H_NWALL_POSTS, H_COPY, H_RELOC, H_NRELOC, H_COUNTED, H_FLOOR_ANIM, H_FLOOR_ASTEP, H_FLOOR_AMASK,
	H_FLOOR_APM, H_DECOR, H_NDECOR, H_SHOTS, H_SECW, H_NSECW, H_FLOOR_HALF, H_FRONT, H_FLOOR_STATIC,
	H_END_PLANET, H_END_SHIP, H_NSEC, H_SECTAB, H_FRONT_OVER, H_SHOTBOX, H_N };

static u16 *fmap, *front_map, *anim_tab;
static u32 nanim;
typedef struct { u16 pos; s16 h; u32 gf; } Decor;
static Decor decor[1024];
static u32 ndecor;

static u32 shot_graphic(u32 t)
{
	u32 a = L(0x2000C) + 2 * t, d = a + W(a) + 2;
	return W(d + 12 + W(d + 12)) >> 8;
}

static void read_decor(u32 area)
{
	static u32 addr[1024];
	u32 dl = L(area_desc(area) + 2) & 0xFFFFFF, i, j, tgt;
	u32 jumps[16], jt[16], nj = 0;
	ndecor = 0;
	if (!dl)
		return;
	for (;;) {
		if (W(dl + 2) == 0x8000)
			break;
		for (i = 0; i < ndecor && addr[i] != dl; i++)
			;
		if (i < ndecor)
			break;
		check(ndecor < 1024 && nj < 16, "decor");
		addr[ndecor] = dl;
		decor[ndecor].pos = (u16)W(dl);
		if (W(dl + 2) == 0x8001) {
			tgt = dl + 6 + (u32)SW(dl + 6);
			jumps[nj] = ndecor;
			jt[nj++] = tgt;
			decor[ndecor].h = -0x7FFF;
			decor[ndecor++].gf = W(dl + 4) << 16;
			for (i = 0; i < ndecor && addr[i] != tgt; i++)
				;
			if (i < ndecor)
				break;
			dl = tgt;
			continue;
		}
		decor[ndecor].h = (s16)W(dl + 2);
		decor[ndecor++].gf = W(dl + 4);
		dl += 6;
	}
	for (j = 0; j < nj; j++)
		for (i = 0; i < ndecor; i++)
			if (addr[i] == jt[j])
				decor[jumps[j]].gf |= i;
}

static u32 blob_hdr[H_N];

static void make_stage(u32 stage, const u8 *recipe, u32 recipe_n, const u8 *fixrec, u32 fixrec_n)
{
	static const struct { u8 gid, flipped; s16 n; } common[14] = {	/* (the last 3: the debris) */
		{ 0x01, 0, 15 }, { 0x05, 0, 46 }, { 0x4E, 0, 12 }, { ESHOT_GID, 0, -1 }, { 0x58, 0, -1 }, { 0x59, 0, 16 },
		{ 0x43, 1, 51 }, { 0x07, 0, 11 }, { 0x41, 0, 12 }, { 0x5E, 0, -1 }, { 0x40, 0, 8 },
		{ 0x37, 0, -1 }, { 0x21, 0, -1 }, { 0x4D, 0, -1 }
	};
	u32 *hdr = blob_hdr, area = stage, i, k, c, r, l, o, half, fstatic, over, dual, nset_common, first_k, first_d, first_s;
	u32 ngm, wn, starts[64], nstarts, points[64], npoints, npost = 0, kboxs, sec_off[16], cps[64], ncps, a, speed;
	u8 used[512], sg[64];
	u16 *ids;
	u32 copy_o[8], copy_n[8];

	memset(hdr, 0, sizeof blob_hdr);
	area_cells(area);
	half = layer_mode(area, 0) == 8;
	fstatic = layer_mode(area, 0) == 16;
	/* two layers at the normal speed, the second over the sprites (config 2, $63DC): drawn again over
	   the objects (FRONT map, FRONT_OVER) */
	over = !half && !fstatic && (B(area_desc(area) + 1) & 3) == 2;
	for (l = 0; l < layers_n; l++)
		check(layer_mode(area, l) == 4 || (layer_mode(area, l) == 8 && !l && layers_n > 1)
		      || (layer_mode(area, l) == 16 && layers_n == 1), "layer mode");
	area_palettes(area, 0);
	if (stage == END_STAGE)
		area_palettes(0x10, 1);
	memset(used, 0, sizeof used);
	for (c = 0; c < fcols; c++)
		for (r = 0; r < FLOOR_ROWS; r++)
			for (l = 0; l < layers_n; l++)
				if (CELL(c, r, l)->on)
					used[CELL(c, r, l)->attr >> 8] = 1;

	/* the kinds, the sets */
	dual = (u32)stage_records(stage);
	stage_types(stage);
	kind_parts();
	nsets = 0;
	for (i = 0; i < sizeof common / sizeof common[0] - (p4 ? 3 : 0); i++)	/* (4 planes: no debris) */
		add_set('C', common[i].gid, common[i].n < 0 ? frame_count(common[i].gid) : (u32)common[i].n,
			common[i].flipped);
	nset_common = nsets;
	if (stage == END_STAGE) {
		add_set('E', 0xD3, frame_count(0xD3), 0);
		add_set('E', 0x01, frame_count(0x01), 0);
	}
	first_k = nsets;
	for (k = 0; k < nkinds; k++) {
		u32 gid = kinds[k].gid;
		if (kinds[k].state == 6) {
			compound_posts(gid);
			npost = posts_n;
			gid = posts[0].gf >> 8;
		}
		kinds[k].set_gid = (u8)gid;
		add_set('K', gid, frame_count(gid), 0);
	}
	read_decor(area);
	first_d = nsets;
	for (i = 0; i < 256; i++)
		for (k = 0; k < ndecor; k++)
			if (decor[k].h != -0x7FFF && decor[k].gf >> 8 == i) {
				add_set('D', i, frame_count(i), 0);
				break;
			}
	first_s = nsets;
	memset(sg, 0, sizeof sg);
	if (stage <= 6)
		for (i = 0; shot_types[stage][i]; i++) {
			u32 g = shot_graphic(shot_types[stage][i]);
			if (g && g != ESHOT_GID)
				sg[shot_types[stage][i]] = (u8)g;
		}
	for (i = 1; i < 256; i++)
		for (k = 0; k < 64; k++)
			if (sg[k] == i) {
				add_set('S', i, frame_count(i), 0);
				break;
			}

	/* palettes */
	nslots = 0;
	memset(pal_cache_a, 0, sizeof pal_cache_a);
	for (i = 0; i < 512; i++)
		if (used[i])
			pal_slot[i & 511] = (u8)slot_of(pals[i], 1);
	for (i = 0; i < nsets; i++)
		for (k = 0; k < set_frames(sets + i); k++) {
			set_tiles(sets + i, k);
			for (c = 0; c < ft_n; c++)
				if (ft[c].pal)
					slot_of_pal(ft[c].pal, 1);
		}
	make_palette(recipe, recipe_n, fixrec, fixrec_n);
	glyph_luts(nearest, hud_bg_i);

	/* floor */
	memset(fhead, 0xFF, sizeof fhead);
	memset(ckeys, 0, CK_N * sizeof(CellKey));
	nckeys = 0;
	nftiles = nanim = 0;
	speed = B(area_desc(area));
	for (c = 0; c < fcols; c++)
		for (r = 0; r < FLOOR_ROWS; r++) {
			Cell *q = CELL(c, r, 0), t[2];
			u32 nl = half ? 1 : layers_n, anim = 0, ph;
			for (l = 0; l < nl; l++)
				if (q[l].on && q[l].attr & 0xC)
					anim = 1;
			if (!(speed && anim)) {
				fmap[c * FLOOR_ROWS + r] = (u16)floor_cell(q, nl);
				continue;
			}
			check(nanim < 256, "animated cells");
			ids = anim_tab + 8 * nanim;
			for (ph = 0; ph < 8; ph++) {
				for (l = 0; l < nl; l++) {
					t[l] = q[l];
					if (q[l].on && q[l].attr & 0xC) {
						u32 m = q[l].attr & 8 ? 7 : 3;
						t[l].code = (q[l].code & ~m) | (ph & m);
					}
				}
				ids[ph] = (u16)floor_cell(t, nl);
			}
			for (k = 0; k < nanim; k++)
				if (!memcmp(anim_tab + 8 * k, ids, 16))
					break;
			if (k == nanim)
				nanim++;
			fmap[c * FLOOR_ROWS + r] = (u16)(0x8000 | k);
		}

	/* sets -> lists and bank; the front layer */
	hash_clear();
	nbank = 0;
	lists_n = 0;
	o = 4 * 48 + 1024;			/* the bank at its place in the file, after the common sets */
	for (i = 0; i < nset_common; i++)
		o += set_size(i);
	o += 8 * planes * NHUD + overlay_size();
	o = (o + 3) & ~3u;
	bank = blob + o;
	bank_max = (blob_max - o) / tile_bytes;
	for (i = 0; i < nsets; i++)
		set_lists(i);
	if (half || over)
		for (c = 0; c < fcols; c++)
			for (r = 0; r < FLOOR_ROWS; r++) {
				Cell *q = CELL(c, r, 1);
				front_map[c * FLOOR_ROWS + r] = (u16)(q->on ? add_tile(q->code, pal_slot[q->attr >> 8],
					q->attr & 1, q->attr >> 1 & 1) + 1 : 0);
			}

	/* the file */
	blob_n = 0;
	ozero(4 * 48);
	hdr[H_MAGIC] = 0x53544700u | stage;
	hdr[H_STAGE] = hdr[H_AREA] = stage;
	hdr[H_NBANK] = nbank;
	hdr[H_NKINDS] = nkinds;
	hdr[H_ITEM_BOMB] = first_part[1] < 0 ? 0xFFFF : (u32)first_part[1];
	hdr[H_ITEM_OPT] = first_part[2] < 0 ? 0xFFFF : (u32)first_part[2];
	hdr[H_BOSS_KIND] = stage == 1 ? (u32)first_part[6] : 0xFFFF;
	hdr[H_FLOOR_COLS] = fcols;
	hdr[H_FLOOR_LOOP] = floop;
	hdr[H_FLOOR_LOOPW] = floopw;
	hdr[H_COUNTED] = B(0xCB2A + stage);
	align(2);
	out_palette();
	for (i = 0; i < nset_common; i++)
		sets[i].off = out_set(i);
	align(2);
	out_hud();
	align(2);
	out_overlay();
	align(4);
	check(blob + blob_n == bank, "bank");
	blob_n += nbank * tile_bytes;
	hdr[H_FLOOR_TILES] = align(4);
	obytes(ftiles, 32 * planes * nftiles);
	hdr[H_FLOOR_MAP] = align(2);
	for (i = 0; i < fcols * FLOOR_ROWS; i++)
		o16(fmap[i]);
	hdr[H_FLOOR_ANIM] = align(2);
	for (i = 0; i < 8 * nanim; i++)
		o16(anim_tab[i]);
	if (!nanim)
		ozero(16);
	hdr[H_FLOOR_AMASK] = align(4);
	for (c = 0; c < fcols; c++) {
		u32 c1 = c + 1 < fcols ? c + 1 : floop + ((c + 1 - floop) & (floopw - 1)), m = 0;
		for (r = 0; r < FLOOR_ROWS; r++)
			if ((fmap[c * FLOOR_ROWS + r] | fmap[c1 * FLOOR_ROWS + r]) & 0x8000)
				m |= 1u << r;
		o32(m);
	}
	hdr[H_FLOOR_ASTEP] = nanim ? speed + 1 : 0;
	hdr[H_FLOOR_APM] = 3;
	for (c = 0; c < fcols; c++)
		for (r = 0; r < FLOOR_ROWS; r++)
			for (l = 0; l < layers_n; l++)
				if (CELL(c, r, l)->on && CELL(c, r, l)->attr & 8)
					hdr[H_FLOOR_APM] = 7;
	for (k = 0; k < nkinds; k++)
		kinds[k].set = out_set(first_k + k);
	ngates = 0;
	if (!dual)
		stage_waves(0, nrecs, 0);
	else
		stage_waves(dual_a[0], dual_na[0], 0);
	wn = nwaves;
	hdr[H_WAVES] = align(4);
	out_waves();
	hdr[H_NWAVES] = wn;
	hdr[H_WAVE_LAST] = waves[wn - 1].tick;
	/* restart points: first waves (before the B lists replace the waves) */
	ncps = 0;
	for (a = L(area_desc(area) + 10) & 0xFFFFFF; a && W(a) != 0xFFFF; a += 2)
		if (W(a) < 0x7FFF) {
			check(ncps < 60, "checkpoints");
			cps[ncps++] = W(a);
		}
	npoints = 0;
	points[npoints++] = SCROLL_START;
	if (!dual)
		for (i = 0; i < ncps; i++)
			points[npoints++] = cps[i];
	else
		for (i = 0; i + 1 < dual_n; i++)
			points[npoints++] = cps[i < ncps - 1 ? i : ncps - 1];
	nstarts = 0;
	if (!dual)
		for (k = 0; k < nsecs; k++) {
			u32 m = 0xFFFFFF;
			for (i = 0; i < nrecs; i++)
				if (recs[i].section == k && recs[i].pos < m)
					m = recs[i].pos;
			if (m != 0xFFFFFF)
				starts[nstarts++] = m;
		}
	for (k = 0; k < npoints; k++) {
		u32 fw = 0;
		if (!dual) {
			s32 p = 16 * (s32)starts[k < nstarts - 1 ? k : nstarts - 1];
			for (fw = 0; fw < wn && waves[fw].pos16 < p; fw++)
				;
		}
		points[k] |= fw << 16;
	}
	for (i = 0; i < dual_n && dual; i++) {
		stage_waves(dual_b[i], dual_nb[i], 1);
		sec_off[i] = align(4);
		out_waves();
	}
	if (dual) {
		hdr[H_SECW] = align(4);
		for (i = 0; i < dual_n; i++)
			o32(sec_off[i]);
		hdr[H_NSECW] = dual_n;
	}
	hdr[H_FLOOR_HALF] = half;
	hdr[H_FLOOR_STATIC] = fstatic;
	hdr[H_FRONT_OVER] = over;
	if (stage == END_STAGE) {
		hdr[H_END_PLANET] = out_set(nset_common);
		hdr[H_END_SHIP] = out_set(nset_common + 1);
	}
	if (half || over) {
		hdr[H_FRONT] = align(2);
		for (i = 0; i < fcols * FLOOR_ROWS; i++)
			o16(front_map[i]);
	}
	for (i = first_d; i < first_s; i++)
		sets[i].off = out_set(i);
	hdr[H_DECOR] = align(4);
	for (i = 0; i < ndecor; i++) {
		o16(decor[i].pos);
		o16((u16)decor[i].h);
		if (decor[i].h != -0x7FFF) {
			for (k = first_d; k < first_s && sets[k].gid != decor[i].gf >> 8; k++)
				;
			o32(sets[k].off);
			o16((decor[i].gf & 255) - 1);
		} else {
			o32(decor[i].gf);
			o16(0);
		}
	}
	o16(0x7FFF);
	hdr[H_NDECOR] = ndecor;
	for (i = first_s; i < nsets; i++)
		sets[i].off = out_set(i);
	hdr[H_SHOTS] = align(4);
	for (k = 0; k < 64; k++) {
		for (i = first_s; i < nsets && !(sg[k] && sets[i].gid == sg[k]); i++)
			;
		o32(i < nsets ? sets[i].off : 0);
	}
	/* hit boxes */
	nboxes = nreloc = 0;
	kboxs = lists_n;			/* (the offsets per kind and frame, kept after the lists) */
	check(lists_n + nkinds * 4 * 256 < LISTS_MAX, "box tables");
	for (k = 0; k < nkinds; k++) {
		u32 gid = kinds[k].state != 6 ? kinds[k].set_gid : kinds[k].gid, nfr = frame_count(kinds[k].set_gid), v, f;
		v = L(0x18200 + (u32)(4 * S8(gid)));
		for (f = 1; f <= nfr; f++) {
			if (v & 0x80000000u && !W(v & 0xFFFFFF))
				box_one(L((v & 0xFFFFFF) + 4 * f));
			else if (v & 0x80000000u)
				box_one(v + 2);
			else
				box_one(v);
			o = box_put();
			l16(o >> 16);
			l16(o);
		}
	}
	for (k = 0; k < nkinds; k++) {
		u32 nfr = frame_count(kinds[k].set_gid), f;
		kinds[k].box = align(4);
		for (f = 0; f < nfr; f++, kboxs += 4) {
			check(nreloc < MAX_RELOC, "relocations");
			reloc[nreloc++] = blob_n;
			obytes(lists + kboxs, 4);
		}
	}
	/* hit boxes per enemy shot type ($BB46: the shot's +$38, its graphic's, ESHOT_GID for a type without
	   one): the lists of each graphic's frame fields (as the kinds'), then per graphic nfr.w, 0.w and the
	   lists' pointers, then H_SHOTBOX: per type 0-63 the pointer of its graphic's table (relocated) */
	{
		u32 sgl[64], nsg = 0, sgo[64], sgt[64], t, j, f, v, nfr;
		u32 lo[64][64];
		for (t = 0; t < 64; t++) {
			u32 g = sg[t] ? sg[t] : ESHOT_GID;
			for (j = 0; j < nsg && sgl[j] != g; j++)
				;
			if (j == nsg)
				sgl[nsg++] = g;
			sgt[t] = j;
		}
		for (j = 0; j < nsg; j++) {
			nfr = frame_count(sgl[j]);
			check(nfr <= 64, "shot frames");
			v = L(0x18200 + (u32)(4 * S8(sgl[j])));
			for (f = 1; f <= nfr; f++) {
				if (v & 0x80000000u && !W(v & 0xFFFFFF))
					box_one(L((v & 0xFFFFFF) + 4 * f));
				else if (v & 0x80000000u)
					box_one(v + 2);
				else
					box_one(v);
				lo[j][f - 1] = box_put();
			}
		}
		for (j = 0; j < nsg; j++) {
			nfr = frame_count(sgl[j]);
			sgo[j] = align(4);
			o16(nfr);
			o16(0);
			for (f = 0; f < nfr; f++) {
				check(nreloc < MAX_RELOC, "relocations");
				reloc[nreloc++] = blob_n;
				o32(lo[j][f]);
			}
		}
		hdr[H_SHOTBOX] = align(4);
		for (t = 0; t < 64; t++) {
			check(nreloc < MAX_RELOC, "relocations");
			reloc[nreloc++] = blob_n;
			o32(sgo[sgt[t]]);
		}
	}
	/* the tables copied into the program */
	copy_o[0] = align(4);
	for (k = 0; k < nkinds; k++) {
		Kind *q = kinds + k;
		s32 vmin = -0x400, vmax = 0x1800, uchk = 1;
		u32 s = q->state;
		if (s == 2)
			vmin = -0xF00, vmax = 0x2300, uchk = 0;
		else if (s == 9)
			vmin = -0x300, vmax = 0x1700, uchk = 0;
		else if (s == 5 || s == 6 || s == 8)
			uchk = 0;
		o32(q->set);
		ozero(8);
		o16(q->cls);
		o16((u16)q->hp);
		o32(q->atab);
		o8(q->beh);
		o8(q->field);
		o32(q->path);
		o8(q->pidx);
		o8(q->flags);
		o16((u16)q->next);
		o16((u16)q->offv);
		o16((u16)q->offu);
		o8(q->state);
		o8((u32)uchk);
		o16((u16)vmin);
		o16((u16)vmax);
		o16(frame_count(q->set_gid));
		o32(q->box);
		o8(q->big);
		o8(q->gid);
		ozero(16);
	}
	copy_n[0] = blob_n - copy_o[0];
	copy_o[1] = align(4);
	for (i = 0; i < 256; i++)
		o8(first_part[i] < 0 ? 0xFF : (u32)first_part[i]);
	copy_n[1] = 256;
	copy_o[2] = align(4);
	for (k = 0; k < npoints; k++) {
		u32 pos = points[k] & 0xFFFF;
		o16(pos);
		o16(tick_of((s32)pos - SCROLL_START));
		o16(points[k] >> 16);
	}
	copy_n[2] = blob_n - copy_o[2];
	hdr[H_NRESTARTS] = npoints;
	copy_o[3] = align(4);
	for (ngm = 0; ngm < ngates; ngm++) {
		for (i = 0; i < 6; i++)
			o16((u16)gates[ngm].v[i]);
		o32(0);
	}
	copy_n[3] = blob_n - copy_o[3];
	copy_o[4] = align(4);
	for (i = 0; i < npost; i++) {
		o16((u16)posts[i].x);
		o16((u16)posts[i].y);
		o16((posts[i].gf & 255u) - 1);
	}
	copy_n[4] = blob_n - copy_o[4];
	hdr[H_NWALL_POSTS] = npost;
	copy_o[5] = align(4);
	for (a = L(area_desc(area) + 6); a && W(a) != 0xFFFF; a += 6)
		if (W(a) < 0xFF00) {
			o16(W(a));
			o16(W(a + 2));
			o16(W(a + 4));
		}
	o16(0xFFFF);
	copy_n[5] = blob_n - copy_o[5];
	copy_o[6] = align(4);
	out_hud();
	copy_n[6] = blob_n - copy_o[6];
	copy_o[7] = align(4);
	out_overlay();
	copy_n[7] = blob_n - copy_o[7];
	for (k = 0; k < nkinds; k++) {
		check(nreloc < MAX_RELOC, "relocations");
		reloc[nreloc++] = copy_o[0] + 64 * k + 42;
	}
	hdr[H_COPY] = align(4);
	for (i = 0; i < 8; i++) {
		o32(copy_o[i]);
		o32(copy_n[i]);
	}
	hdr[H_RELOC] = align(4);
	for (i = 0; i < nreloc; i++)
		o32(reloc[i]);
	hdr[H_NRELOC] = nreloc;
	align(4);
	for (i = 0; i < H_N; i++)
		set32(4 * i, hdr[i]);
}

/* ---- the scenes: title, launch, game over ---------------------------------------------------------------- */
static u32 colset[1024], ncolset;	/* a set of colours */
static void col_add(u32 rgb)
{
	u32 i;
	for (i = 0; i < ncolset; i++)
		if (colset[i] == rgb)
			return;
	check(ncolset < 1024, "colours");
	colset[ncolset++] = rgb;
}
static void col_sort(void)
{
	u32 i, j, v;
	for (i = 1; i < ncolset; i++) {
		v = colset[i];
		for (j = i; j > 0 && colset[j - 1] > v; j--)
			colset[j] = colset[j - 1];
		colset[j] = v;
	}
}
static void col_tile(u32 code, u32 pal, const u8 *palp)	/* the colours a tile uses (pal: ROM address, or 16 words) */
{
	u32 nib[32], i, used = 0, k;
	tile_nibbles(code, 0, 0, nib);
	for (i = 0; i < 32; i++)
		for (k = 0; k < 32; k += 4)
			used |= 1u << (nib[i] >> k & 15);
	if (!palp)
		palp = rom_p + pal;
	for (i = 1; i < 16; i++)
		if (used >> i & 1)
			col_add(ng_rgb((u32)palp[2 * i] << 8 | palp[2 * i + 1]));
}
static void col_fix(u32 tile, u32 pal)
{
	u32 y, x;
	u8 px[8];
	for (y = 0; y < 8; y++) {
		fix_row(tile, y, px);
		for (x = 0; x < 8; x++)
			if (px[x])
				col_add(fix_color(pal, px[x]));
	}
}
static void col_hud(void)
{
	u32 i;
	for (i = 0; i < NHUD; i++)
		col_fix(hud_glyphs[i].tile, hud_glyphs[i].pal);
}
/* colours merged (the closest first) down to max_colors: entry per colour, rgb256 */
static u8 col_entry[1024];
static u32 ncolreps;
static void col_merge(void)
{
	u32 rep[1024], i, j, n = ncolset;
	static u16 grp[1024];			/* colour -> its representative's colour index */
	col_sort();
	for (i = 0; i < n; i++)
		rep[i] = i, grp[i] = (u16)i;
	while (n > max_colors) {
		u32 bi = 0, bj = 0, bd = 0xFFFFFFFFu;
		for (i = 0; i < n; i++)
			for (j = i + 1; j < n; j++) {
				u32 d = dist(colset[rep[i]], colset[rep[j]]);
				if (d < bd)
					bd = d, bi = i, bj = j;
			}
		for (i = 0; i < ncolset; i++)
			if (grp[i] == rep[bj])
				grp[i] = (u16)rep[bi];
		for (j = bj; j + 1 < n; j++)
			rep[j] = rep[j + 1];
		n--;
	}
	ncolreps = n;
	memset(rgb256, 0, sizeof rgb256);
	for (i = 0; i < n; i++) {
		u32 r = 0, g = 0, b = 0, k = 0;
		for (j = 0; j < ncolset; j++)
			if (grp[j] == rep[i]) {
				r += colset[j] >> 16;
				g += colset[j] >> 8 & 255;
				b += colset[j] & 255;
				k++;
				col_entry[j] = (u8)(i + 1);
			}
		rgb256[i + 1] = r / k << 16 | g / k << 8 | b / k;
	}
	hud_entries();
}
static void col_recipe(const u8 *rec, u32 n)	/* the same from a recipe (lab_reduce of make_vp.py) */
{
	u32 i, k;
	col_sort();
	check(n == ncolset, "palette recipe");
	memset(rgb256, 0, sizeof rgb256);
	for (ncolreps = 0, i = 0; i < n; i++) {
		col_entry[i] = rec[2 * i];
		if (rec[2 * i] > ncolreps)
			ncolreps = rec[2 * i];
	}
	check(ncolreps <= max_colors, "palette recipe");
	for (k = 1; k <= ncolreps; k++) {
		u32 r = 0, g = 0, b = 0, t = 0;
		for (i = 0; i < n; i++)
			if (rec[2 * i] == k) {
				u32 w = rec[2 * i + 1];
				r += w * (colset[i] >> 16);
				g += w * (colset[i] >> 8 & 255);
				b += w * (colset[i] & 255);
				t += w;
			}
		if (t)
			rgb256[k] = (2 * r + t) / (2 * t) << 16 | (2 * g + t) / (2 * t) << 8 | (2 * b + t) / (2 * t);
	}
	hud_entries();
}
static u32 col_index(u32 rgb)		/* 0: not a colour of the scene */
{
	u32 i;
	for (i = 0; i < ncolset; i++)
		if (colset[i] == rgb)
			return col_entry[i];
	return 0;
}
static u32 col_near(u32 rgb)
{
	u32 i = col_index(rgb), k, d;
	if (i)
		return i;
	for (d = 0xFFFFFFFFu, k = 1; k <= ncolreps; k++)
		if (dist(rgb256[k], rgb) < d)
			d = dist(rgb256[k], rgb), i = k;
	return i;
}
static void pal_lut(const u8 *palp, u8 *lut, u32 (*f)(u32))
{
	u32 i;
	lut[0] = 0;
	for (i = 1; i < 16; i++)
		lut[i] = (u8)f(ng_rgb((u32)palp[2 * i] << 8 | palp[2 * i + 1]));
}

/* masked tiles of a scene, the same pixels and colours once */
static u8 *scene_bank;
static u8 *mkeys;			/* per tile: 256 pixels, 16 entries */
static u32 nmask;
#define MASK_MAX 700
static u32 *mhash;
static u32 add_masked(u32 code, u32 hf, u32 vf, const u8 *lut)
{
	u32 nib[32], i, h = 5381;
	static u8 key[128 + 16];
	Pairs *t = pairs_pool;
	tile_nibbles(code, (int)hf, (int)vf, nib);
	for (i = 0; i < 32; i++) {
		key[4 * i] = (u8)(nib[i] >> 24);
		key[4 * i + 1] = (u8)(nib[i] >> 16);
		key[4 * i + 2] = (u8)(nib[i] >> 8);
		key[4 * i + 3] = (u8)nib[i];
	}
	memcpy(key + 128, lut, 16);
	for (i = 0; i < 144; i++)
		h = h * 33 + key[i];
	for (i = 0; i < nmask; i++)
		if (mhash[i] == h && !memcmp(mkeys + 144 * i, key, 144))
			return i;
	check(nmask < MASK_MAX, "scene tiles");
	memcpy(mkeys + 144 * nmask, key, 144);
	mhash[nmask] = h;
	pairs_make(t, lut);
	tile_out(bank + tile_bytes * nmask, nib, t);
	return nmask++;
}
/* a set of a scene (flat: no parts) into lists */
static void scene_set(u32 gid, u32 nf, u32 (*f)(u32))
{
	u32 fr, t, start = lists_n, tab = lists_n;
	u8 lut[16];
	lists_n += 2 * nf;
	for (fr = 0; fr < nf; fr++) {
		u32 o = lists_n - start;
		lists[tab + 2 * fr] = (u8)(o >> 8);
		lists[tab + 2 * fr + 1] = (u8)o;
		frame_tiles(gid, fr);
		for (t = 0; t < ft_n; t++) {
			pal_lut(rom_p + ft[t].pal, lut, f);
			l16((u16)ft[t].x);
			l16((u16)ft[t].y);
			l16(add_masked(ft[t].code, ft[t].hf, ft[t].vf, lut));
		}
		l16(0x7FFF);
	}
}

/* the title: palette, logo, ship, glyphs; blob offsets */
static const struct { const char *name; u32 pal; const char *text; } title_texts[6] = {
	{ "INSERT", 2, "INSERT COIN" }, { "GAMEOVER", 2, " GAME OVER " }, { "SAMMY", 0, "@SAMMY 1992" },
	{ "PUSH", 2, "PUSH" }, { "START", 2, "START BUTTON" }, { "TIME", 0, "TIME" }
};
static u32 tglyph(u32 tile, u32 pal)
{
	u32 i;
	for (i = 0; i < ntgl; i++)
		if (tgl[i].tile == tile && tgl[i].pal == pal)
			return i;
	tgl[ntgl].tile = (u16)tile;
	tgl[ntgl].pal = (u8)pal;
	return ntgl++;
}
static s8 tmsg[6][16];
static void title_glyphs(void)
{
	u32 i;
	const char *s;
	ntgl = 0;
	for (i = 0; i < 10; i++)
		tglyph(0x330 + i, 0);
	for (i = 0; i < 6; i++) {
		s8 *m = tmsg[i];
		for (s = title_texts[i].text; *s; s++)
			*m++ = *s == ' ' ? -2 : (s8)tglyph(0x300u + (u8)*s, title_texts[i].pal);
		*m = -1;
	}
	for (i = 0; i < 5; i++)
		tglyph(0x5A8 + i, 0);
	for (i = 0; i < 10; i++)
		tglyph(0x5AE + i, 0);
}
static u8 *image;			/* 320 x PLAY_H chunky */
static void out_image(void)
{
	u32 y, g;
	for (y = 0; y < PLAY_H; y++)
		for (g = 0; g < 20; g++) {
			room(2 * planes);
			words_out(blob + blob_n, image + 320 * y + 16 * g);
			blob_n += 2 * planes;
		}
}
static u32 align_from(u32 base, u32 a) { while ((blob_n - base) % a) o8(0); return blob_n - base; }

static void make_title(void)
{
	u32 base = blob_n, a = font_char(9), cols = B(a), rows = B(a + 1), i, x, y, f, nf = frame_count(0x20);
	u8 px[8];
	title_glyphs();
	ncolset = 0;
	for (i = 0; i < cols * rows; i++)
		col_fix(W(a + 2 + 2 * i), 6);
	for (i = 0; i < ntgl; i++)
		col_fix(tgl[i].tile, tgl[i].pal);
	for (f = 0; f < nf; f++) {
		frame_tiles(0x20, f);
		for (i = 0; i < ft_n; i++)
			col_tile(ft[i].code, ft[i].pal, 0);
	}
	col_merge();				/* (6 planes: all kept) */
	memset(image, 0, 320 * PLAY_H);
	for (i = 0; i < cols * rows; i++)
		for (y = 0; y < 8; y++) {
			s32 sy = (s32)((9 + i / cols) * 8 - Y_CROP + y);
			fix_row(W(a + 2 + 2 * i), y, px);
			for (x = 0; x < 8; x++)
				if (px[x] && sy >= 0 && sy < PLAY_H)
					image[320 * sy + (3 + i % cols) * 8 + x] = (u8)col_index(fix_color(6, px[x]));
		}
	nmask = lists_n = 0;
	scene_set(0x20, nf, col_index);
	out_palette();
	align_from(base, 4);
	out_image();
	align_from(base, 4);
	obytes(bank, nmask * tile_bytes);
	align_from(base, 4);
	obytes(lists, lists_n);
	align_from(base, 4);
	for (i = 0; i < ntgl; i++)
		for (y = 0; y < 8; y++) {
			fix_row(tgl[i].tile, y, px);
			for (x = 0; x < 8; x++)
				px[x] = (u8)(px[x] ? col_index(fix_color(tgl[i].pal, px[x])) : 0);
			out_planes8(px);
		}
}

static void make_gameover(void)		/* (6 planes in the 4-plane mode too: a still picture) */
{
	u32 base = blob_n, i, x, y, f, nf = frame_count(0x61), nib[32], np = planes;
	u32 *rgb = p_alloc(320 * PLAY_H * sizeof(u32));	/* colour + 1 << 24 */
	static u8 src[256];
	set_planes(6);
	memset(rgb, 0, 320 * PLAY_H * sizeof(u32));
	frame_tiles(0x6D, 4);
	for (i = 0; i < ft_n; i++) {
		tile_nibbles(ft[i].code, ft[i].hf, ft[i].vf, nib);
		nib_chunky(nib, src);
		for (y = 0; y < 16; y++)
			for (x = 0; x < 16; x++) {
				s32 sx = ft[i].x + (s32)x, sy = 181 - 120 - Y_CROP + ft[i].y + (s32)y;
				u32 c = src[16 * y + x];
				if (c && sx >= 0 && sx < 320 && sy >= 0 && sy < PLAY_H)
					rgb[320 * sy + sx] = 0x1000000u | ng_rgb(W(ft[i].pal + 2 * c));
			}
	}
	ncolset = 0;
	for (i = 0; i < 320 * PLAY_H; i++)
		if (rgb[i] && (!i || rgb[i] != rgb[i - 1]))
			col_add(rgb[i] & 0xFFFFFF);
	for (f = 0; f < nf; f++) {
		frame_tiles(0x61, f);
		for (i = 0; i < ft_n; i++)
			col_tile(ft[i].code, ft[i].pal, 0);
	}
	col_hud();
	col_merge();
	for (i = 0; i < 320 * PLAY_H; i++) {
		if (i && rgb[i] == rgb[i - 1])
			image[i] = image[i - 1];
		else
			image[i] = (u8)(rgb[i] ? col_near(rgb[i] & 0xFFFFFF) : 0);
	}
	p_free(rgb);
	nmask = lists_n = 0;
	{	/* (the letters: the same tile code, palette and flips once, as make_vp.py) */
		u32 t, start = 0, n = 0;
		u8 lut[16];
		hash_clear();
		lists_n = 2 * nf;
		for (f = 0; f < nf; f++) {
			u32 o = lists_n - start;
			lists[2 * f] = (u8)(o >> 8);
			lists[2 * f + 1] = (u8)o;
			frame_tiles(0x61, f);
			for (t = 0; t < ft_n; t++) {
				u32 p = ft[t].pal, key, h, q;
				for (q = 0; q < nslots && memcmp(slot_key[q], rom_p + p, 32); q++)
					;
				if (!f && !t)
					nslots = q = 0;
				if (q == nslots)
					memcpy(slot_key[nslots++], rom_p + p, 32);
				key = ft[t].code << 10 | q << 2 | (u32)ft[t].hf << 1 | ft[t].vf;
				if (!hash_find(key, &h)) {
					Pairs *pt = pairs_pool;
					hk[h] = key + 1;
					hv[h] = (u16)n;
					pal_lut(rom_p + p, lut, col_near);
					pairs_make(pt, lut);
					tile_nibbles(ft[t].code, ft[t].hf, ft[t].vf, nib);
					tile_out(bank + tile_bytes * n, nib, pt);
					n++;
				}
				l16((u16)ft[t].x);
				l16((u16)ft[t].y);
				l16(hv[h]);
			}
			l16(0x7FFF);
		}
		nmask = n;
	}
	glyph_luts(col_near, hud_bg_i);
	out_palette();
	align_from(base, 4);
	out_image();
	align_from(base, 4);
	obytes(bank, nmask * tile_bytes);
	align_from(base, 4);
	obytes(lists, lists_n);
	align_from(base, 4);
	out_hud();				/* (4 planes: the band's own palette) */
	set_planes(np);
}

static u32 in_index(u32 rgb) { return col_index(rgb); }

static void make_area0(const u8 *a0rec, u32 a0rec_n)	/* (a0rec: 4 planes, the palette's recipe) */
{
	u32 base = blob_n, c, r, i, f, bcols, npix = 0, ls0, ls1, t;
	u32 *tkind, np[2] = { 0, 0 };
	u16 *bmap, *ofs;
	u32 *pk[2];
	area_palettes(0, 0);
	area_cells(0);
	check(layer_mode(0, 0) == 8 && layer_mode(0, 1) == 4, "launch layers");
	for (bcols = c = 0; c < layer_cols[1]; c++) {	/* the base: the columns with something */
		u32 any = 0;
		for (r = 0; r < FLOOR_ROWS; r++)
			any |= CELL(c, r, 1)->on;
		if (any) {
			check(bcols == c, "launch base");
			bcols = c + 1;
		}
	}
	/* colours */
	ncolset = 0;
	hash_clear();
	for (i = 0; i < 2; i++)
		for (c = 0; c < (i ? bcols : layer_cols[0]); c++)
			for (r = 0; r < FLOOR_ROWS; r++) {
				Cell *q = CELL(c, r, i);
				u32 h;
				if (!q->on || hash_find(q->code << 8 | q->attr >> 8, &h))
					continue;
				hk[h] = (q->code << 8 | q->attr >> 8) + 1;
				col_tile(q->code, 0, pals[q->attr >> 8]);
			}
	for (f = 0; f < 40; f++) {
		frame_tiles(0x01, f);
		for (i = 0; i < ft_n; i++)
			col_tile(ft[i].code, ft[i].pal, 0);
	}
	for (f = 0; f < 17; f++) {
		frame_tiles(0x5E, f);
		for (i = 0; i < ft_n; i++)
			col_tile(ft[i].code, ft[i].pal, 0);
	}
	if (!p4) {
		col_hud();
		col_merge();
	} else				/* the launch area's 15 colours: its recipe (sorted colours: entry, weight) */
		col_recipe(a0rec, a0rec_n);
	/* the clouds: floor tiles (the palettes' slots: the palette numbers) */
	for (i = 0; i < MAX_SLOTS; i++) {
		pal_lut(pals[i], slot_lut[i], in_index);
		pal_slot[i] = (u8)i;
	}
	memset(fhead, 0xFF, sizeof fhead);
	memset(ckeys, 0, CK_N * sizeof(CellKey));
	nckeys = 0;
	nftiles = 0;
	fcols = layer_cols[0];
	for (c = 0; c < fcols; c++)
		for (r = 0; r < FLOOR_ROWS; r++)
			fmap[c * FLOOR_ROWS + r] = (u16)floor_cell(CELL(c, r, 0), 1);
	/* the base */
	nmask = lists_n = 0;
	bmap = front_map;
	for (c = 0; c < bcols; c++)
		for (r = 0; r < FLOOR_ROWS; r++) {
			Cell *q = CELL(c, r, 1);
			if (!q->on) {
				bmap[c * FLOOR_ROWS + r] = 0;
				continue;
			}
			bmap[c * FLOOR_ROWS + r] = (u16)(add_masked(q->code, q->attr & 1, q->attr >> 1 & 1,
				slot_lut[q->attr >> 8]) + 1);
		}
	ls0 = lists_n;
	scene_set(0x01, 40, in_index);
	ls1 = lists_n;
	scene_set(0x5E, 17, in_index);
	tkind = p_alloc((nmask + 1) * sizeof(u32));
	tkind[0] = 0;
	for (t = 0; t < nmask; t++) {
		u32 m0 = 1, m1 = 1, y;
		for (y = 0; y < 16; y++) {
			const u8 *q = bank + tile_bytes * t + 2 * (planes + 1) * y + 2 * planes;
			if (q[0] | q[1])
				m0 = 0;
			if (q[0] != 255 || q[1] != 255)
				m1 = 0;
		}
		tkind[t + 1] = m0 ? 0 : m1 ? 1 : 2;
	}
	/* pairs of neighbours */
	pk[0] = p_alloc(4096 * sizeof(u32));
	pk[1] = p_alloc(4096 * sizeof(u32));
	ofs = p_alloc(bcols * FLOOR_ROWS * sizeof(u16));
	for (c = 0; c < bcols; c++)
		for (r = 0; r < FLOOR_ROWS; r++) {
			u32 x = bmap[c * FLOOR_ROWS + r], y = c + 1 < bcols ? bmap[(c + 1) * FLOOR_ROWS + r] : 0, w, k, key;
			if (!tkind[x]) x = 0;
			if (!tkind[y]) y = 0;
			if (!x && !y)
				w = 0;
			else {
				k = tkind[x] == 1 && tkind[y] == 1 ? 0 : 1;
				key = x << 16 | y;
				for (i = 0; i < np[k] && pk[k][i] != key; i++)
					;
				if (i == np[k]) {
					check(np[k] < 4096, "base pairs");
					pk[k][np[k]++] = key;
				}
				w = k ? 0x8000u | i : i + 1;
			}
			ofs[c * FLOOR_ROWS + r] = (u16)w;
		}
	glyph_luts(col_index, hud_bg_i);
	out_palette();
	align_from(base, 4);
	for (i = 0; i < fcols * FLOOR_ROWS; i++)
		o16(fmap[i]);
	align_from(base, 4);
	obytes(ftiles, 32 * planes * nftiles);
	align_from(base, 4);
	for (i = 0; i < bcols * FLOOR_ROWS; i++)
		o16(ofs[i]);
	align_from(base, 4);
	for (f = 0; f < 2; f++)
		for (i = 0; i < np[f]; i++)
			o32(pk[f][i]);
	align_from(base, 4);
	obytes(bank, nmask * tile_bytes);
	align_from(base, 4);
	out_hud();
	align_from(base, 4);
	obytes(lists + ls0, ls1 - ls0);
	align_from(base, 4);
	obytes(lists + ls1, lists_n - ls1);
	p_free(tkind);
	p_free(pk[0]);
	p_free(pk[1]);
	p_free(ofs);
	(void)npix;
}

/* ---- VP.DAT's tables ----------------------------------------------------------------------------------- */
static u32 bcd(u32 v)
{
	u32 r = 0, m = 1;
	for (; v; v >> 4 ? (v >>= 4) : (v = 0), m *= 10)
		r += (v & 15) * m;
	return r;
}
static void even(void) { if (blob_n & 1) o8(0); }

static void anim(u32 a)			/* expand_anim: length.w, loop.w, event.w, frame fields */
{
	u32 o = blob_n, n = 0, cur = 0, nseen = 0, nl = 0, i, w, op;
	static u32 seen_a[512], seen_n[512];
	u32 la[8], lc[8];
	s32 event = -1, loop = -1;
	ozero(6);
	for (;;) {
		check(n < 2000, "animation");
		w = W(a);
		if (w >> 12 == 15) {
			op = w >> 8;
			if (op == 0xF0)
				break;
			if (op == 0xF1) {
				u32 t = a + 2 + (u32)SW(a + 2);
				for (i = 0; i < nseen && seen_a[i] != t; i++)
					;
				if (i < nseen) {
					loop = (s32)seen_n[i];
					break;
				}
				a = t;
			} else if (op == 0xF2) {
				if (W(a + 2) & 0x8000) {
					a += 4;
					continue;
				}
				event = (s32)n;
				for (i = 0; i < (W(a + 4) & 0xFF); i++, n++)
					o8(cur);
				a += 8;
			} else if (op == 0xF3) {
				la[nl] = a + 4;
				lc[nl++] = W(a + 2);
				a += 4;
			} else if (op == 0xF7)
				a += 4;
			else {
				check(op == 0xF4 && nl, "animation command");
				if (--lc[nl - 1] > 0)
					a = a + 2 + (u32)SW(a + 2);
				else {
					nl--;
					a += 4;
				}
			}
			continue;
		}
		for (i = 0; i < nseen && seen_a[i] != a; i++)
			;
		if (i == nseen) {
			seen_a[nseen] = a;
			seen_n[nseen++] = n;
		}
		cur = W(a + 2) & 0xFF;
		for (i = 0; i < (w & 0xFF); i++, n++)
			o8(cur);
		a += 4;
	}
	set16(o, n);
	set16(o + 2, (u16)loop);
	set16(o + 4, (u16)event);
	even();
	(void)la;
}

static void make_tables(void)
{
	static const u32 anims1[] = { 0xB416, 0xB426, 0xB466, 0xB1EC };
	static const u32 anims2[] = { 0xAF54, 0xB070, 0xAF60, 0xAF80, 0xB08A, 0xAFA0, 0xAFE0, 0xB020, 0xB17C, 0xB148,
		0xB124, 0xB254, 0xB30E, 0xB3D4, 0xB478, 0xB416, 0xB1EC };
	u32 i, g, k;
	u16 fm[256];
	o32(p4 ? VP_LAYOUT_P4 : VP_LAYOUT);
	for (i = 0; i < 8; i++) {
		o16(W(0x45E4 + 6 * i) & 0xFF);
		o16((u16)((s16)W(0x45E4 + 6 * i + 4) >> 4));
		o16((u16)(NG_SCREEN_Y0 - ((s16)W(0x45E4 + 6 * i + 2) >> 4) - Y_CROP));
	}
	anim(0x4614);
	for (i = 0; i < 4; i++)
		anim(anims1[i]);
	for (i = 0; i < 6; i++) {
		for (k = 0; tmsg[i][k] != -1; k++)
			o8((u8)tmsg[i][k]);
		o8(0xFF);
		even();
	}
	anim(0x475A);
	memset(fm, 0, sizeof fm);
	g = overlay_names;
	for (i = 0; i < sizeof font_codes; i++) {
		u32 a = font_char(font_codes[i]);
		check(B(a + 1) == 2 && (B(a) == 1 || B(a) == 2), "font");
		fm[font_codes[i]] = (u16)(B(a) << 12 | g);
		g += B(a) * 2;
	}
	for (i = 0; i < 256; i++)
		o16(fm[i]);
	for (i = 0; i < 5; i++) {
		u32 e = 0x10C56 + 10 * i;
		o32(bcd(L(e)));
		o16(W(e + 4));
		obytes(rom_p + e + 6, 4);
	}
	for (i = 0; i < 38; i++)
		o8(W(0x7A08 + 2 * i));
	even();
	for (i = 0; i < 17; i++)
		anim(anims2[i]);
	obytes(rom_p + 0xB354, 128);
	obytes(rom_p + 0xF126, 128);
	obytes(rom_p + 0xF11E, 128);
	obytes(rom_p + 0xF7C4, 128);
	for (i = 0; i < 7; i++)
		o32(bcd(L(0x8110 + 4 * i)));
	for (i = 0; i < 5; i++)
		o32(bcd(L(0x812C + 4 * i)));
	obytes(rom_p + 0x95F2, 16);
	obytes(rom_p + 0x9602, 36);
	if (p4)					/* hud_pal: the HUD band's palette (Videl, 16 entries) */
		for (i = 0; i < 16; i++) {
			o8(hr_pal[i] >> 16 & 0xFC);
			o8(hr_pal[i] >> 8 & 0xFC);
			o8(0);
			o8(hr_pal[i] & 0xFC);
		}
	obytes(rom_p + SM_ROM, SM_ROM_END - SM_ROM);	/* the Sammy intro: tables, tiles 1-$24 */
	for (i = 1; i <= SM_TILES; i++) {
		s32 o = tile_offset(i);
		check(o >= 0, "sammy tile");
		obytes(rom_c1 + o, 64);
		obytes(rom_c2 + o, 64);
	}
	obytes(rom_p + DEMO_ROM, DEMO_ROM_END - DEMO_ROM);	/* the attract's demos; their stages */
	obytes(rom_p + 0x281E, 6);
}

static void make_common(const u8 *a0rec, u32 a0rec_n)
{
	blob_n = 0;
	obytes(rom_p + ROM_BASE, ROM_END - ROM_BASE);
	align(4);
	obytes(rom_p + TRIG_BASE, TRIG_END - TRIG_BASE);
	align(4);
	make_gameover();
	align(4);
	make_title();
	align(4);
	make_area0(a0rec, a0rec_n);
	align(4);
	make_tables();
}

void conv_all(u32 np)
{
	static const struct { u32 stage; const u8 *recipe; u32 n; const u8 *fix; u32 nfix; } st[2][7] = { {
		{ 1, recipe1, RECIPE1_N, 0, 0 }, { 2, recipe2, RECIPE2_N, 0, 0 }, { 3, recipe3, RECIPE3_N, 0, 0 },
		{ 4, recipe4, RECIPE4_N, 0, 0 }, { 5, recipe5, RECIPE5_N, 0, 0 }, { 6, recipe6, RECIPE6_N, 0, 0 },
		{ 8, recipe8, RECIPE8_N, 0, 0 } }, {
		{ 1, recipe1_p4, RECIPE1_P4_N, fixrec1_p4, FIXREC1_P4_N }, { 2, recipe2_p4, RECIPE2_P4_N, fixrec2_p4, FIXREC2_P4_N },
		{ 3, recipe3_p4, RECIPE3_P4_N, fixrec3_p4, FIXREC3_P4_N }, { 4, recipe4_p4, RECIPE4_P4_N, fixrec4_p4, FIXREC4_P4_N },
		{ 5, recipe5_p4, RECIPE5_P4_N, fixrec5_p4, FIXREC5_P4_N }, { 6, recipe6_p4, RECIPE6_P4_N, fixrec6_p4, FIXREC6_P4_N },
		{ 8, recipe8_p4, RECIPE8_P4_N, fixrec8_p4, FIXREC8_P4_N } } };
	char name[] = "STG1.DAT";
	u32 i, layout = np == 4 ? VP_LAYOUT_P4 : VP_LAYOUT;
	check(np == 4 || np == 6, "planes");
	p4 = np == 4;
	set_planes(np);
	if (blob)				/* (a second run: the same buffers) */
		goto run;
	blob_max = CONV_BLOB;
	blob = p_alloc(blob_max);
	scene_bank = p_alloc(MASK_MAX * 224);
	lists = p_alloc(LISTS_MAX);
	ft = p_alloc(MAX_TILES * sizeof(Tile));
	hk = p_alloc(HASH_N * sizeof(u32));
	hv = p_alloc(HASH_N * sizeof(u16));
	cells = p_alloc(MAX_COLS * FLOOR_ROWS * 2 * sizeof(Cell));
	recs = p_alloc(MAX_RECS * sizeof(Rec));
	waves = p_alloc(MAX_WAVES * sizeof(Wave));
	pairs_pool = p_alloc(16 * sizeof(Pairs));
	ftiles_max = CONV_FTILES;
	ftiles = p_alloc(ftiles_max * 192);	/* (6 planes) */
	fhash = p_alloc(ftiles_max * sizeof(u32));
	fnext = p_alloc(ftiles_max * sizeof(s32));
	ckeys = p_alloc(CK_N * sizeof(CellKey));
	fmap = p_alloc(MAX_COLS * FLOOR_ROWS * sizeof(u16));
	front_map = p_alloc(MAX_COLS * FLOOR_ROWS * sizeof(u16));
	anim_tab = p_alloc(256 * 16);
	reloc = p_alloc(MAX_RELOC * sizeof(u32));
	box_at = p_alloc(512 * sizeof(u32));
	mkeys = p_alloc(MASK_MAX * 144);
	mhash = p_alloc(MASK_MAX * sizeof(u32));
	image = p_alloc(320 * 224);
run:
	p_folder(0);				/* (the sounds: DATA\, both modes) */
	p_emit_raw("SNDQ.DAT", rom_p + 0x129D4, 0x129F8 + 512 - 0x129D4);
	p_folder(p4);				/* DATA\ or DATA\P4\ */
	tables_init();
	hud_init();
	hud_raster();
	for (i = 0; i < 7; i++) {
		name[3] = (char)('0' + st[p4][i].stage);
		p_say(name);
		make_stage(st[p4][i].stage, st[p4][i].recipe, st[p4][i].n, st[p4][i].fix, st[p4][i].nfix);
		p_emit(name, blob, blob_n);
	}
	p_say("VP.DAT");
	bank = scene_bank;
	make_common(p4 ? a0rec_p4 : 0, p4 ? A0REC_P4_N : 0);
	p_emit("VP.DAT", blob, blob_n);
	blob_n = 0;				/* last: the files are all there, and for which program */
	o32(layout);
	p_emit_raw("VPID.DAT", blob, 4);
}
