; ymt.s - test of the YM2610 on the DSP (build/ym.a56): the frames of YMT.IN (24-bit words, 3 bytes
; each, made by tools-py/test_ym.py in the render mode $F1) are sent through the host port, the
; samples come back (2 words per sample: left, right; the top 16 bits kept) into YMT.OUT. The
; 200 Hz ticks of the run in the first long of YMT.OUT. test_ym.py compares them with ym_light.py.

	include	"falcon.i"
	include	"ym_dsp.i"

HOST_ISR	equ	$ffffa202
HOST_DATA	equ	$ffffa204

main:
	move.w	#$0091,$ffff8930.w	; source: the DSP's transmitter, 25 MHz, no handshake
	move.w	#$2000,$ffff8932.w	; destination: the DAC <- the DSP
	move.b	#3,$ffff8935.w		; 25.175 MHz / 256 / 4 = 24 585 Hz
	move.b	#2,$ffff8937.w
	clr.w	$ffff8920.w
	clr.b	$ffff8939.w
	clr.w	$ffff893a.w
	clr.w	-(sp)			; Dsp_ExecProg(code, words, ability)
	move.l	#DSP_YM_WORDS,-(sp)
	pea	ym_code
	move.w	#109,-(sp)
	trap	#14
	lea	12(sp),sp
	clr.w	-(sp)			; Fopen(YMT.IN)
	pea	in_name(pc)
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.w	d0
	bmi	.quit
	move.w	d0,d7
	move.w	#2,-(sp)		; Fseek(0, end): its size
	move.w	d7,-(sp)
	clr.l	-(sp)
	move.w	#$42,-(sp)
	trap	#1
	lea	10(sp),sp
	move.l	d0,d6
	clr.w	-(sp)
	move.w	d7,-(sp)
	clr.l	-(sp)
	move.w	#$42,-(sp)
	trap	#1
	lea	10(sp),sp
	move.w	#3,-(sp)		; Mxalloc(size, any)
	move.l	d6,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	move.l	d0,a5
	move.l	a5,-(sp)		; Fread
	move.l	d6,-(sp)
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d7,-(sp)		; Fclose
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	move.w	#3,-(sp)		; Mxalloc(OUT_MAX)
	move.l	#OUT_MAX,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	move.l	d0,a4
	move.l	a4,a3
	addq.l	#4,a3			; (the ticks)
	lea	(a5,d6.l),a6		; end of the input
	move.l	$4ba.w,d5
.frame:	cmp.l	a6,a5
	bhs.s	.done
	bsr	get			; header
	move.l	d0,d4
	bsr	put
	bsr	get			; length
	move.l	d0,d3
	bsr	put
	subq.l	#1,d3
	bmi.s	.read
.send:	bsr	get
	bsr	put
	subq.l	#1,d3
	bpl.s	.send
.read:	btst	#17,d4			; $F2: the dump, 512 words (longs)
	beq.s	.blk
	move.w	#512-1,d4
.dm:	btst	#0,HOST_ISR.w
	beq.s	.dm
	move.l	HOST_DATA.w,d0
	and.l	#$ffffff,d0
	move.l	d0,(a3)+
	dbra	d4,.dm
	bra	.frame
.blk:	and.l	#$ffff,d4		; blocks x 32 words back
	lsl.l	#5,d4
	subq.l	#1,d4
	bmi.s	.frame
.r:	btst	#0,HOST_ISR.w
	beq.s	.r
	move.l	HOST_DATA.w,d0
	lsr.l	#8,d0
	move.w	d0,(a3)+
	subq.l	#1,d4
	bpl.s	.r
	bra.s	.frame
.done:	move.l	$4ba.w,d0
	sub.l	d5,d0
	move.l	d0,(a4)
	clr.w	-(sp)			; Fcreate(YMT.OUT)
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

get:	moveq	#0,d0			; next 24-bit word of the input
	move.b	(a5)+,d0
	lsl.l	#8,d0
	move.b	(a5)+,d0
	lsl.l	#8,d0
	move.b	(a5)+,d0
	rts
put:	btst	#1,HOST_ISR.w
	beq.s	put
	move.l	d0,HOST_DATA.w
	rts

OUT_MAX		equ	6*1024*1024
in_name:	dc.b	"YMT.IN",0
out_name:	dc.b	"YMT.OUT",0
	even
	section	data
ym_code:	incbin	"ym.dsp"
	even
