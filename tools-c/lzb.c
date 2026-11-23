/* lzb.c - compression of the data files (.DAT) of the port, decompressed by the 68030
 * (src/lzb.i, lzb_chunk) during the loading screen.
 *
 * Usage: lzb in out
 *
 * Format (big-endian): "LZB1", decompressed size U (long), gap D (long), then sequences:
 * token (high 4 bits: L, number of literals; low 4 bits: M, length of the copy - 4), if
 * L = 15: bytes added while they are 255 (like LZ4), the L literals; end if U bytes are
 * produced; otherwise distance (word, 1-65535), if M = 15: bytes added as for L, then the
 * copy of M + 4 bytes from the output, at the distance (may overlap); end if U bytes are
 * produced.
 * In-place decompression: the stream is read at the address destination + D (D computed here:
 * the output never catches up with the reading), the buffer must be max(U, D + stream size).
 * Search for copies: hash chains (4 bytes), limited walk, lazy choice (one position further
 * if the copy is longer there).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define WINDOW 65535
#define MIN_LEN 4
#define HBITS 16
#define DEPTH 512
#define MAX_COPY 32768 /* (decompression by slices: a copy fits in a VBL) */

static unsigned char *src, *dst;
static long n, nd;
static int *head, *prev;

static unsigned hash(long i)
{
	unsigned v = src[i] | src[i + 1] << 8 | src[i + 2] << 16 | (unsigned)src[i + 3] << 24;
	return (v * 2654435761u) >> (32 - HBITS);
}

static void insert(long i)
{
	if (i + MIN_LEN > n)
		return;
	unsigned h = hash(i);
	prev[i] = head[h];
	head[h] = (int)i;
}

/* longest copy for position i -> length (0 if < MIN_LEN), distance in *dist */
static long search(long i, long *dist)
{
	long best = 0;
	if (i + MIN_LEN > n)
		return 0;
	int j = head[hash(i)];
	for (int k = 0; j >= 0 && k < DEPTH && i - j <= WINDOW; k++, j = prev[j]) {
		if (src[j + best] != src[i + best])
			continue;
		long l = 0;
		while (i + l < n && src[j + l] == src[i + l])
			l++;
		if (l > best) {
			best = l;
			*dist = i - j;
		}
	}
	if (best > MAX_COPY)
		best = MAX_COPY;
	return best >= MIN_LEN ? best : 0;
}

static void length(long v)
{
	while (v >= 255) {
		dst[nd++] = 255;
		v -= 255;
	}
	dst[nd++] = (unsigned char)v;
}

/* src (n bytes) -> the stream in dst (nd bytes), its gap; checked.  0: failed */
static int lzb_pack(const unsigned char *data, long size, long *gap_out)
{
	n = size;
	src = malloc(n + 8);
	dst = malloc(n + n / 64 + 64);
	head = malloc(sizeof(int) << HBITS);
	prev = malloc(sizeof(int) * (n + 1));
	memcpy(src, data, n);
	memset(head, 0xff, sizeof(int) << HBITS);
	long i = 0, lit = 0, gap = 0;
	nd = 0;
	while (i < n) { /* positions < i already in the chains */
		long d1 = 0, l1 = search(i, &d1);
		insert(i);
		if (!l1) {
			i++;
			continue;
		}
		long d2 = 0, l2 = i + 1 < n ? search(i + 1, &d2) : 0;
		if (l2 > l1 + 1) { /* longer copy one byte further: i stays a literal */
			i++;
			continue;
		}
		long L = i - lit, M = l1 - MIN_LEN; /* sequence: literals [lit, i), then the copy */
		dst[nd++] = (unsigned char)((L < 15 ? L : 15) << 4 | (M < 15 ? M : 15));
		if (L >= 15)
			length(L - 15);
		memcpy(dst + nd, src + lit, L);
		nd += L;
		dst[nd++] = (unsigned char)(d1 >> 8);
		dst[nd++] = (unsigned char)d1;
		if (M >= 15)
			length(M - 15);
		for (long k = i + 1; k < i + l1; k++)
			insert(k);
		i += l1;
		lit = i;
		if (i - nd > gap) /* output produced i, stream read nd: minimal gap */
			gap = i - nd;
	}
	if (lit < n) { /* last literals */
		long L = n - lit;
		dst[nd++] = (unsigned char)((L < 15 ? L : 15) << 4);
		if (L >= 15)
			length(L - 15);
		memcpy(dst + nd, src + lit, L);
		nd += L;
	}
	gap += 16; /* (margin: copies by longwords) */
	if (gap < 0)
		gap = 0;
	/* check: in-place decompression, in a buffer of max(U, D + stream) */
	long t = n > gap + nd ? n : gap + nd;
	unsigned char *b = malloc(t);
	memcpy(b + gap, dst, nd);
	long o = 0, p = gap;
	while (o < n) {
		int token = b[p++];
		long L = token >> 4, M = (token & 15);
		if (L == 15) {
			int c;
			do { c = b[p++]; L += c; } while (c == 255);
		}
		for (long k = 0; k < L; k++) {
			if (o >= p) { fprintf(stderr, "lzb: in place impossible (%ld)\n", o); return 0; }
			b[o++] = b[p++];
		}
		if (o >= n)
			break;
		long d = b[p] << 8 | b[p + 1];
		p += 2;
		if (M == 15) {
			int c;
			do { c = b[p++]; M += c; } while (c == 255);
		}
		M += MIN_LEN;
		for (long k = 0; k < M; k++) {
			if (o >= p) { fprintf(stderr, "lzb: in place impossible (%ld)\n", o); return 0; }
			b[o] = b[o - d];
			o++;
		}
	}
	if (o != n || memcmp(b, src, n)) {
		fprintf(stderr, "lzb: check failed\n");
		return 0;
	}
	free(b);
	free(src);
	free(head);
	free(prev);
	*gap_out = gap;
	return 1;
}

static void lzb_header(unsigned char *e, long u, long gap)
{
	memcpy(e, "LZB1", 4);
	for (int k = 0; k < 4; k++) {
		e[4 + k] = (unsigned char)(u >> (24 - 8 * k));
		e[8 + k] = (unsigned char)(gap >> (24 - 8 * k));
	}
}

#ifndef LZB_LIB
int main(int argc, char **argv)
{
	if (argc != 3) {
		fprintf(stderr, "usage: lzb in out\n");
		return 1;
	}
	FILE *f = fopen(argv[1], "rb");
	if (!f) {
		perror(argv[1]);
		return 1;
	}
	fseek(f, 0, SEEK_END);
	long size = ftell(f), gap;
	fseek(f, 0, SEEK_SET);
	unsigned char *data = malloc(size + 1), e[12];
	if (fread(data, 1, size, f) != (size_t)size)
		return 1;
	fclose(f);
	if (!lzb_pack(data, size, &gap))
		return 1;
	f = fopen(argv[2], "wb");
	if (!f) {
		perror(argv[2]);
		return 1;
	}
	lzb_header(e, n, gap);
	fwrite(e, 1, 12, f);
	fwrite(dst, 1, nd, f);
	fclose(f);
	printf("%s: %ld -> %ld bytes (%.1f x), gap %ld\n", argv[2], n, nd + 12,
	       (double)n / (nd + 12), gap);
	return 0;
}
#endif
