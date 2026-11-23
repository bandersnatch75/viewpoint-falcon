; lzb.i - compressed data files (format of tools-c/lzb.c), decompressed by the 68030
; (atari-port-kit, from Shadow of the Beast: src/paquets.i)
;
; Format: "LZB1", decompressed size U, gap D (longwords), then the stream. Decompression
; IN PLACE: the stream is read at destination + D, the output (at destination) never catches up
; with it. The buffer must be max(U, D + stream size) bytes: the generator writes it in a .i (see
; tools-py/make_demo.py, <NAME>_SIZE); never copy it by hand.
;
; lzb_load: read + decompress in one go. For an animated loading screen, read in chunks then
; call lzb_chunk by slices at each VBL (complete example: the kit's modules/packages).

	section	text

; a0 = file name (0-terminated), a1 = destination -> d0.l = decompressed size, or -1
; (missing or unreadable file, or not in LZB1 / LZB0 format; N = 1). Preserves the other registers.
lzb_load:
	movem.l	d1-d7/a0-a4,-(sp)
	move.l	a1,a4			; a4 = destination
	clr.w	-(sp)			; Fopen(name, read)
	move.l	a0,-(sp)
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bmi	.err
	move.w	d0,d7			; d7 = handle
	pea	lzb_header		; Fread: header (12 bytes)
	move.l	#12,-(sp)
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	cmp.l	#12,d0
	bne	.close
	cmp.l	#"LZB0",lzb_header	; stored (the Falcon's converter): read as it is
	beq.s	.stored
	cmp.l	#"LZB1",lzb_header
	bne	.close
	move.l	a4,a3			; the stream: at destination + gap
	add.l	lzb_header+8,a3
	move.l	a3,-(sp)		; Fread(handle, all the rest, a3)
	move.l	#$7fffffff,-(sp)
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	move.l	d0,d5
	move.w	d7,-(sp)		; Fclose
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	tst.l	d5
	ble.s	.err
	move.l	a3,a0			; decompression in one go
	move.l	a4,a1
	move.l	a4,a2
	add.l	lzb_header+4,a2
	move.l	lzb_header+4,d6
	bsr.s	lzb_chunk
	move.l	lzb_header+4,d0
	movem.l	(sp)+,d1-d7/a0-a4
	rts
.stored:
	move.l	a4,-(sp)		; Fread(handle, size, destination)
	move.l	lzb_header+4,-(sp)
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	move.l	d0,d5
	move.w	d7,-(sp)		; Fclose
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	cmp.l	lzb_header+4,d5
	bne.s	.err
	move.l	d5,d0			; (N = 0)
	movem.l	(sp)+,d1-d7/a0-a4
	rts
.close:	move.w	d7,-(sp)		; Fclose
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
.err:	moveq	#-1,d0
	movem.l	(sp)+,d1-d7/a0-a4
	rts

; Decompression (format of tools-c/lzb.c): a0 = stream, a1 = output, a2 = end of the output,
; d6.l = bytes to produce at least (whole sequences) or up to a2. Returns a0 and a1 advanced.
; Copies by longwords (the 68030 accepts odd addresses; in place: the gap from the
; compressor keeps a 16-byte margin); copy at distance 1 (run of the same byte, e.g.
; shifted versions at zero): fill. Destroys d0-d2/a3-a4.
lzb_chunk:
	move.l	a1,a3
	add.l	d6,a3			; a3 = limit of the slice
	cmp.l	a2,a3
	bls.s	.seq
	move.l	a2,a3
.seq:	cmp.l	a3,a1
	bhs	.end
	moveq	#0,d0
	move.b	(a0)+,d0		; token: literals (high 4 bits), copy - 4 (low)
	move.l	d0,d1
	lsr.w	#4,d1
	beq.s	.copy
	cmp.w	#15,d1
	bne.s	.lit
.le:	moveq	#0,d2			; 15: bytes added while they are 255
	move.b	(a0)+,d2
	add.l	d2,d1
	cmp.b	#255,d2
	beq.s	.le
.lit:	subq.l	#4,d1			; literals: by 4, then the rest
	bcs.s	.lr
.l4:	move.l	(a0)+,(a1)+
	subq.l	#4,d1
	bcc.s	.l4
.lr:	addq.l	#4,d1
	beq.s	.lf
.l1:	move.b	(a0)+,(a1)+
	subq.l	#1,d1
	bne.s	.l1
.lf:	cmp.l	a2,a1
	bhs	.end
.copy:	moveq	#0,d1			; distance
	move.b	(a0)+,d1
	lsl.w	#8,d1
	move.b	(a0)+,d1
	move.l	a1,a4
	sub.l	d1,a4
	and.w	#15,d0
	cmp.w	#15,d0
	bne.s	.m
.me:	moveq	#0,d2
	move.b	(a0)+,d2
	add.l	d2,d0
	cmp.b	#255,d2
	beq.s	.me
.m:	addq.l	#4,d0
	cmp.w	#4,d1
	bhs.s	.c4
	cmp.w	#1,d1
	beq.s	.r1
.mc:	move.b	(a4)+,(a1)+		; distance 2-3: byte by byte (overlap)
	subq.l	#1,d0
	bne.s	.mc
	bra	.seq
.c4:	subq.l	#4,d0			; distance >= 4: by 4
	bcs.s	.cr
.c44:	move.l	(a4)+,(a1)+
	subq.l	#4,d0
	bcc.s	.c44
.cr:	addq.l	#4,d0
	beq	.seq
.c1:	move.b	(a4)+,(a1)+
	subq.l	#1,d0
	bne.s	.c1
	bra	.seq
.r1:	move.b	(a4),d1			; distance 1: the previous byte, repeated
	move.b	d1,d2
	lsl.w	#8,d2
	move.b	d1,d2
	move.w	d2,d1
	swap	d1
	move.w	d2,d1
	subq.l	#4,d0
	bcs.s	.rr
.r4:	move.l	d1,(a1)+
	subq.l	#4,d0
	bcc.s	.r4
.rr:	addq.l	#4,d0
	beq	.seq
.rb:	move.b	d1,(a1)+
	subq.l	#1,d0
	bne.s	.rb
	bra	.seq
.end:	rts

	section	bss
lzb_header:	ds.l	3		; "LZB1", decompressed size, gap
	section	text
