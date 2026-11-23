/* zip.c - zip directory, inflate (RFC 1951), CRC32: just what the converter needs.  The unpacked file is
 * its own window; codes of 9 bits or less by a table, the longer ones bit by bit (canonical codes). */
#include "zip.h"

const Rom roms[R_N] = {			/* MAME set "viewpoin" */
	{ "051-P1.P1", 1048576, 0x17AA899Du }, { "051-S1.S1", 131072, 0x9FEA5758u },
	{ "051-M1.M1", 131072, 0x8E69F29Au }, { "051-V2.V1", 2097152, 0x019978B6u },
	{ "051-V4.V2", 2097152, 0x5758F38Cu }, { "051-C1.C1", 2097152, 0xD624C132u },
	{ "051-C2.C2", 2097152, 0x40D69F1Eu }
};
u8 zip_has[R_N];
static struct { u32 method, csize, offset; } ent[R_N];

static u32 crc_tab[256];
static u32 crc32(const u8 *p, u32 n)
{
	u32 c = 0xFFFFFFFFu, i, k;
	if (!crc_tab[1])
		for (i = 0; i < 256; i++) {
			u32 v = i;
			for (k = 0; k < 8; k++)
				v = v & 1 ? v >> 1 ^ 0xEDB88320u : v >> 1;
			crc_tab[i] = v;
		}
	while (n--)
		c = crc_tab[(c ^ *p++) & 255] ^ c >> 8;
	return ~c;
}

static u32 le16(const u8 *p) { return p[0] | (u32)p[1] << 8; }
static u32 le32(const u8 *p) { return le16(p) | le16(p + 2) << 16; }

#define BUF 32768u
static u8 buf[BUF];

int zip_open(const char *name)
{
	u32 size, n, i, pos, count, dir, r, found = 0;
	u8 e[46];
	memset(zip_has, 0, sizeof zip_has);
	if (!f_open(name))
		return -1;
	size = f_size();
	n = size < BUF ? size : BUF;		/* the end record (the comment: up to 32 KB here) */
	if (n < 22 || !f_read(size - n, buf, n))
		return -1;
	for (i = n - 22; ; i--) {
		if (le32(buf + i) == 0x06054B50u)
			break;
		if (!i)
			return -1;
	}
	count = le16(buf + i + 10);
	dir = le32(buf + i + 16);
	for (pos = dir; count; count--) {
		if (!f_read(pos, e, 46) || le32(e) != 0x02014B50u)
			return -1;
		for (r = 0; r < R_N; r++)
			if (!zip_has[r] && le32(e + 24) == roms[r].size && le32(e + 16) == roms[r].crc
			    && (le16(e + 10) == 0 || le16(e + 10) == 8)) {
				zip_has[r] = 1;
				ent[r].method = le16(e + 10);
				ent[r].csize = le32(e + 20);
				ent[r].offset = le32(e + 42);
				found++;
			}
		pos += 46 + le16(e + 28) + le16(e + 30) + le16(e + 32);
	}
	return (int)found;
}

/* ---- inflate ------------------------------------------------------------------------------------ */
static u32 in_pos, in_left;		/* the stream in the file */
static const u8 *ip, *iend;
static u32 bits, nbits;
static int bad;

static u32 next_byte(void)
{
	if (ip == iend) {
		u32 n = in_left < BUF ? in_left : BUF;
		if (!n || !f_read(in_pos, buf, n)) {
			bad |= !n ? 2 : 1;	/* (zeros after the end: the last codes may look further) */
			return 0;
		}
		in_pos += n;
		in_left -= n;
		ip = buf;
		iend = buf + n;
	}
	return *ip++;
}
#define NEED(n) while (nbits < (n)) bits |= next_byte() << nbits, nbits += 8
static u32 get(u32 n)
{
	u32 v;
	if (!n)
		return 0;
	NEED(n);
	v = bits & ((1u << n) - 1);
	bits >>= n;
	nbits -= n;
	return v;
}

#define TB 9
typedef struct { u16 fast[1 << TB]; u16 count[16], sym[288]; } Huff;	/* fast: symbol << 4 | length (0: longer) */
static Huff hl, hd;

static int build(Huff *h, const u8 *len, u32 n)
{
	u32 i, l, k, code, first[16], offs[16];
	s32 left = 1;
	memset(h->count, 0, sizeof h->count);
	memset(h->fast, 0, sizeof h->fast);
	for (i = 0; i < n; i++)
		h->count[len[i]]++;
	h->count[0] = 0;
	for (l = 1; l < 16; l++)
		if ((left = left * 2 - h->count[l]) < 0)
			return 0;
	offs[0] = offs[1] = 0;
	for (l = 1; l < 15; l++)
		offs[l + 1] = offs[l] + h->count[l];
	code = 0;
	first[0] = 0;
	for (l = 1; l < 16; l++) {
		code = (code + (l > 1 ? h->count[l - 1] : 0)) << 1;
		first[l] = code;
	}
	for (i = 0; i < n; i++)
		if ((l = len[i]) != 0) {
			u32 c = first[l]++, rev = 0;
			h->sym[offs[l]++] = (u16)i;
			if (l > TB)
				continue;
			for (k = 0; k < l; k++)
				rev |= (c >> k & 1) << (l - 1 - k);
			for (; rev < 1u << TB; rev += 1u << l)
				h->fast[rev] = (u16)(i << 4 | l);
		}
	return 1;
}
static u32 decode(Huff *h)
{
	u32 e, l;
	s32 code = 0, first = 0, index = 0;
	NEED(15);
	e = h->fast[bits & ((1 << TB) - 1)];
	if (e) {
		l = e & 15;
		bits >>= l;
		nbits -= l;
		return e >> 4;
	}
	for (l = 1; l < 16; l++) {
		code |= (s32)(bits & 1);
		bits >>= 1;
		nbits--;
		if (code - h->count[l] < first)
			return h->sym[index + (code - first)];
		index += h->count[l];
		first = (first + h->count[l]) << 1;
		code <<= 1;
	}
	bad |= 1;
	return 256;
}

static int inflate(u8 *out, u32 size)
{
	static const u16 lbase[29] = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83,
		99, 115, 131, 163, 195, 227, 258 };
	static const u8 lext[29] = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 };
	static const u16 dbase[30] = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
		1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 };
	static const u8 dext[30] = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11,
		12, 12, 13, 13 };
	static const u8 order[19] = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 };
	static u8 len[320];
	u8 *o = out, *end = out + size;
	u32 last, type, i, n, nl, ndi, s;
	bits = nbits = 0;
	bad = 0;
	ip = iend = buf;
	do {
		last = get(1);
		type = get(2);
		if (type == 0) {
			get(nbits & 7);
			n = get(16);
			if ((get(16) ^ 0xFFFF) != n || n > (u32)(end - o))
				return 0;
			while (n && nbits)
				*o++ = (u8)get(8), n--;
			while (n--)
				*o++ = (u8)next_byte();
		} else if (type == 3)
			return 0;
		else {
			if (type == 1) {
				for (i = 0; i < 288; i++)
					len[i] = (u8)(i < 144 ? 8 : i < 256 ? 9 : i < 280 ? 7 : 8);
				build(&hl, len, 288);
				memset(len, 5, 30);
				build(&hd, len, 30);
			} else {
				nl = get(5) + 257;
				ndi = get(5) + 1;
				n = get(4) + 4;
				if (nl > 286 || ndi > 30)
					return 0;
				memset(len, 0, 19);
				for (i = 0; i < n; i++)
					len[order[i]] = (u8)get(3);
				if (!build(&hl, len, 19))
					return 0;
				for (i = 0; i < nl + ndi && !(bad & 1);) {
					u32 v = 0;
					s = decode(&hl);
					if (s < 16) {
						len[i++] = (u8)s;
						continue;
					}
					if (s == 16) {
						if (!i)
							return 0;
						v = len[i - 1];
						n = 3 + get(2);
					} else
						n = s == 17 ? 3 + get(3) : 11 + get(7);
					if (i + n > nl + ndi)
						return 0;
					while (n--)
						len[i++] = (u8)v;
				}
				if (!build(&hd, len + nl, ndi))
					return 0;
				if (!build(&hl, len, nl))
					return 0;
			}
			for (;;) {
				s = decode(&hl);
				if (s < 256) {
					if (o == end)
						return 0;
					*o++ = (u8)s;
				} else if (s == 256)
					break;
				else {
					u32 d;
					u8 *q;
					s -= 257;
					if (s > 28)
						return 0;
					n = lbase[s] + get(lext[s]);
					s = decode(&hd);
					if (s > 29)
						return 0;
					d = dbase[s] + get(dext[s]);
					if (d > (u32)(o - out) || n > (u32)(end - o))
						return 0;
					for (q = o - d; n; n--)
						*o++ = *q++;
				}
				if (bad & 1)
					return 0;
			}
		}
	} while (!last && !(bad & 1));
	return o == end && !(bad & 1);
}

int zip_rom(u32 r, u8 *dest)
{
	u8 e[30];
	u32 n = roms[r].size, pos;
	if (!zip_has[r] || !f_read(ent[r].offset, e, 30) || le32(e) != 0x04034B50u)
		return 0;
	pos = ent[r].offset + 30 + le16(e + 26) + le16(e + 28);
	if (ent[r].method == 0) {
		if (ent[r].csize != n || !f_read(pos, dest, n))
			return 0;
	} else {
		in_pos = pos;
		in_left = ent[r].csize;
		if (!inflate(dest, n))
			return 0;
	}
	return crc32(dest, n) == roms[r].crc;
}

int file_rom(u32 r, const char *name, u8 *dest)
{
	int ok = f_open(name);
	if (!ok)
		return 0;
	ok = f_size() == roms[r].size && f_read(0, dest, roms[r].size) && crc32(dest, roms[r].size) == roms[r].crc;
	f_close();
	return ok;
}
