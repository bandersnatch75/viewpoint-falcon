; ymh.s - test of the 68030's side of the YM2610 (src/ymhost.i) against tools-py/ym_light.py's Host:
; the register writes of YMH.IN (made by tools-py/test_ym.py --host) go through ym_wa / ym_wb, frame
; by frame; the words of each frame (ym_frame) are written into YMH.OUT (longs). The V ROM: SNDV.DAT.
; YMH.IN: per frame: blocks.w, render.w, events.w, then the events (block.w, port.b, reg.b, value.b,
; 0.b); the end: blocks = $ffff. YMH.OUT: the 200 Hz ticks of the run, then the words.

	include	"falcon.i"

main:
	lea	vrom_name(pc),a0	; the V ROM
	move.l	#YM_VROM_SIZE,d6
	bsr	loadf
	beq	.quit
	move.l	a0,ym_vrom
	lea	in_name(pc),a0		; the writes
	move.l	#IN_MAX,d6
	bsr	loadf
	beq	.quit
	move.l	a0,a5
	move.w	#3,-(sp)		; Mxalloc(OUT_MAX)
	move.l	#OUT_MAX,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	move.l	d0,a4
	lea	4(a4),a3
	lea	OUT_MAX-64*1024(a4),a6	; (the output's limit)
	bsr	ym_host_init
	move.l	$4ba.w,d5
.frame:	move.w	(a5)+,d7		; blocks
	cmp.w	#$ffff,d7
	beq	.done
	move.w	(a5)+,d6		; render
	move.w	(a5)+,d4		; events
	bra.s	.ed
.ev:	move.w	(a5)+,ym_stamp
	move.b	(a5)+,d2		; port
	moveq	#0,d0
	move.b	(a5)+,d0
	moveq	#0,d1
	move.b	(a5)+,d1
	addq.l	#1,a5
	tst.b	d2
	bne.s	.b
	bsr	ym_wa
	bra.s	.ed
.b:	bsr	ym_wb
.ed:	dbra	d4,.ev
	move.w	d7,d0
	move.w	d6,d1
	bsr	ym_frame
	move.l	ym_fhead,(a3)+		; the frame's words: header, length, its items
	move.l	ym_flen,(a3)+
	lea	ym_items,a0
	move.w	ym_nitem,d3
	bra.s	.id
.it:	move.l	(a0)+,d0		; kind
	move.l	(a0)+,a1		; address
	move.l	(a0)+,d1		; words
	tst.l	d0
	bne.s	.k1d
	bra.s	.k0d
.k0:	move.l	(a1)+,(a3)+
.k0d:	subq.l	#1,d1
	bpl.s	.k0
	bra.s	.id
.k1:	moveq	#0,d0
	move.b	(a1)+,d0
	lsl.l	#8,d0
	move.b	(a1)+,d0
	lsl.l	#8,d0
	move.b	(a1)+,d0
	move.l	d0,(a3)+
.k1d:	subq.l	#1,d1
	bpl.s	.k1
.id:	dbra	d3,.it
	bsr	ym_frame_done
	cmp.l	a6,a3
	blo	.frame
.done:	move.l	$4ba.w,d0
	sub.l	d5,d0
	move.l	d0,(a4)
	clr.w	-(sp)			; Fcreate(YMH.OUT)
	pea	out_name(pc)
	move.w	#$3c,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.w	d0
	bmi.s	.quit
	move.w	d0,d7
	move.l	a4,-(sp)
	move.l	a3,d0
	sub.l	a4,d0
	move.l	d0,-(sp)
	move.w	d7,-(sp)
	move.w	#$40,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d7,-(sp)
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
.quit:	rts

; a0 = name, d6 = most bytes -> a0 = the file in memory (any RAM), Z set if not found
loadf:	move.l	a0,a1
	move.w	#3,-(sp)		; Mxalloc(d6, any)
	move.l	d6,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	move.l	d0,a2
	clr.w	-(sp)			; Fopen
	move.l	a1,-(sp)
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.w	d0
	bmi.s	.no
	move.w	d0,d7
	move.l	a2,-(sp)		; Fread
	move.l	d6,-(sp)
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d7,-(sp)
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	move.l	a2,a0
	moveq	#1,d0
	rts
.no:	moveq	#0,d0
	rts

IN_MAX		equ	1024*1024
OUT_MAX		equ	4*1024*1024
vrom_name:	dc.b	"DATA",92,"SNDV.DAT",0
in_name:	dc.b	"YMH.IN",0
out_name:	dc.b	"YMH.OUT",0
	even

	include	"ymhost.i"
