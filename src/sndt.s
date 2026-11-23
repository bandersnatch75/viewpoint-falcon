; sndt.s - test of the sound driver (src/snddrv.i): runs the events of SNDT.EVT (made by
; tools-py/test_snd.py --events from a MAME capture) and records every YM2610 write into
; SNDT.OUT; test_snd.py --falcon compares it with the Python model (tools-py/vp_snd.py).
;
; SNDT.EVT: "VPSE", repetitions of the timing pass (word), flags (word: bit 0 = a 40 KB ROM
; image follows the shadow and replaces SNDM1.DAT; bit 1 = pass 3), the event after which the
; RAM is dumped (long, -1 = none), the part A shadow (256 bytes), then the events: 1 = reset, 2 b = nmi, 3 = main, 4 p4 p6 = irq, 0 = end.
; SNDT.OUT: 3 bytes per write (port 0/1, register, value); after each event $FF and the sum of
; the 2 KB of snd_ram (512 longwords, 4 bytes), preceded by $FC + the 2 KB after the event
; asked for; then $FE and the timing pass: 200 Hz ticks
; (long) for all the repetitions, the repetitions (word), 0 (word, long, long: unused); then,
; if pass 3 (each event timed alone, started at the beginning of a 200 Hz tick, then a spin
; loop counted up to the next tick): $FD, spin loops in a whole tick (long), and per event the
; ticks spanned (word) and the spin loops left (long).

	include	"falcon.i"
	include	"lzb.i"
	include	"sndm1.i"

OUT_MAX		equ	4*1024*1024

main:
	lea	m1_name(pc),a0		; the M1 ROM image
	lea	snd_rom,a1
	bsr	lzb_load
	bmi	.quit
	clr.w	-(sp)			; Fopen(SNDT.EVT)
	pea	evt_name(pc)
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.w	d0
	bmi	.quit
	move.w	d0,d7
	move.w	#2,-(sp)		; its size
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
	move.w	#3,-(sp)		; Mxalloc(size + output, any)
	move.l	d6,d0
	add.l	#OUT_MAX,d0
	move.l	d0,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	beq	.quit
	move.l	d0,evt_buf
	move.l	d0,-(sp)		; Fread
	move.l	d6,-(sp)
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d7,-(sp)		; Fclose
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	move.l	evt_buf,a0
	add.l	d6,a0
	addq.l	#1,a0
	move.l	a0,d0
	and.w	#$fffe,d0
	move.l	d0,out_buf
	move.l	evt_buf,a0
	cmp.l	#"VPSE",(a0)+
	bne	.quit
	move.w	(a0)+,nrep
	move.w	(a0)+,d0		; flags
	move.w	d0,flags
	move.l	(a0)+,dump_i		; event after which the RAM is dumped ($FC + 2 KB), or -1
	lea	256(a0),a1
	btst	#0,d0
	beq.s	.norom
	lea	snd_rom,a2		; ROM image of the file
	move.w	#SNDM1_SIZE/4-1,d1
.cr:	move.l	(a1)+,(a2)+
	dbra	d1,.cr
	move.w	#($F800-SNDM1_SIZE)/4-1,d1	; (zeros up to the RAM, as in the models)
.cz:	clr.l	(a2)+
	dbra	d1,.cz
.norom:	move.l	a0,shadow0
	move.l	a1,evt_start

	; pass 1: record the writes
	bsr	init_shadow
	move.l	out_buf,out_ptr
	st	rec_on
	clr.l	ev_i
	move.l	evt_start,a0
.ev:	moveq	#0,d0
	move.b	(a0)+,d0
	beq.s	.end
	move.l	a0,-(sp)
	bsr	event
	move.l	(sp)+,a0
	add.l	d1,a0
	move.l	out_ptr,a1
	move.l	ev_i,d0
	addq.l	#1,ev_i
	cmp.l	dump_i,d0
	bne.s	.nod
	move.b	#$fc,(a1)+		; RAM dump
	lea	snd_ram,a2
	move.w	#2048-1,d2
.dmp:	move.b	(a2)+,(a1)+
	dbra	d2,.dmp
.nod:					; end of event: $FF, sum of the RAM
	st	(a1)+
	lea	snd_ram,a2
	moveq	#0,d0
	move.w	#512-1,d2
.sum:	add.l	(a2)+,d0
	dbra	d2,.sum
	move.b	d0,3(a1)
	lsr.l	#8,d0
	move.b	d0,2(a1)
	lsr.l	#8,d0
	move.b	d0,1(a1)
	lsr.l	#8,d0
	move.b	d0,(a1)
	addq.l	#4,a1
	move.l	a1,out_ptr
	bra.s	.ev
.end:	sf	rec_on

	; pass 2: timing (writes not recorded)
	clr.l	t_ticks
	clr.w	t_worst
	clr.l	t_worst_i
	clr.l	t_sum
	move.w	nrep,d7
	beq	.save
	subq.w	#1,d7
	move.l	$4ba.w,d6
.rep:	bsr	init_shadow
	move.l	evt_start,a0
	moveq	#0,d5			; event index
.ev2:	moveq	#0,d0
	move.b	(a0)+,d0
	beq.s	.end2
	movem.l	d5-d7/a0,-(sp)
	bsr	event
	movem.l	(sp)+,d5-d7/a0
	add.l	d1,a0
	bra.s	.ev2
.end2:	dbra	d7,.rep
	move.l	$4ba.w,d0
	sub.l	d6,d0
	move.l	d0,t_ticks

.save:	move.l	out_ptr,a1		; $FE + timing
	move.b	#$fe,(a1)+
	move.l	t_ticks,d0
	bsr	put_l
	move.w	nrep,d0
	bsr	put_w
	move.w	t_worst,d0
	bsr	put_w
	move.l	t_worst_i,d0
	bsr	put_l
	move.l	t_sum,d0
	bsr	put_l
	move.l	a1,out_ptr
	btst	#1,flags+1		; pass 3: each event timed alone
	beq	.write
	move.l	$4ba.w,d0		; calibration: spin loops in one 200 Hz tick
.w0:	cmp.l	$4ba.w,d0
	beq.s	.w0
	move.l	$4ba.w,d0
	moveq	#0,d4
.w1:	addq.l	#1,d4
	cmp.l	$4ba.w,d0
	beq.s	.w1
	move.l	out_ptr,a1
	move.b	#$fd,(a1)+
	move.l	d4,d0
	bsr	put_l
	move.l	a1,out_ptr
	bsr	init_shadow
	move.l	evt_start,a0
.ev3:	moveq	#0,d0
	move.b	(a0)+,d0
	beq.s	.write
	move.l	a0,-(sp)
	move.l	$4ba.w,d3		; start at the beginning of a tick
.w2:	cmp.l	$4ba.w,d3
	beq.s	.w2
	move.l	$4ba.w,d3
	move.l	d3,-(sp)
	bsr	event			; (changes d0-d7/a0-a5)
	move.l	(sp)+,d3
	move.l	d1,-(sp)
	moveq	#0,d4			; spin up to the next tick
.w3:	addq.l	#1,d4
	cmp.l	$4ba.w,d3
	beq.s	.w3
	move.l	$4ba.w,d0
	sub.l	d3,d0
	move.l	out_ptr,a1
	bsr	put_w			; ticks spanned (word), spin count left (long)
	move.l	d4,d0
	bsr	put_l
	move.l	a1,out_ptr
	move.l	(sp)+,d1
	move.l	(sp)+,a0
	add.l	d1,a0
	bra.s	.ev3
.write:
	clr.w	-(sp)			; Fcreate(SNDT.OUT)
	pea	out_name(pc)
	move.w	#$3c,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.w	d0
	bmi.s	.quit
	move.w	d0,d7
	move.l	out_buf,-(sp)
	move.l	out_ptr,d0
	sub.l	out_buf,d0
	move.l	d0,-(sp)
	move.w	d7,-(sp)
	move.w	#$40,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d7,-(sp)
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	move.l	#msg_ok,exit_msg
.quit:	rts

put_l:	swap	d0
	bsr.s	put_w
	swap	d0
put_w:	ror.w	#8,d0
	move.b	d0,(a1)+
	ror.w	#8,d0
	move.b	d0,(a1)+
	rts

; one event: d0 = type, a0 = its arguments -> d1.l = bytes of arguments
event:	cmp.b	#1,d0
	bne.s	.n
	bsr	snd_drv_reset
	moveq	#0,d1
	rts
.n:	cmp.b	#2,d0
	bne.s	.m
	move.b	(a0),d0
	bsr	snd_drv_nmi
	moveq	#1,d1
	rts
.m:	cmp.b	#3,d0
	bne.s	.i
	bsr	snd_drv_main
	moveq	#0,d1
	rts
.i:	move.b	(a0),d0
	move.b	1(a0),d1
	bsr	snd_drv_irq
	moveq	#2,d1
	rts

init_shadow:
	move.l	shadow0,a1
	lea	ym_shadow_a,a2
	moveq	#256/4-1,d0
.c:	move.l	(a1)+,(a2)+
	dbra	d0,.c
	rts

; the YM2610 interface of the driver (all registers kept)
ym_wa:	move.l	a0,-(sp)
	move.w	d0,-(sp)
	and.w	#$ff,d0
	lea	ym_shadow_a,a0
	move.b	d1,(a0,d0.w)
	move.w	(sp)+,d0
	tst.b	rec_on
	beq.s	.x
	move.l	out_ptr,a0
	clr.b	(a0)+
	move.b	d0,(a0)+
	move.b	d1,(a0)+
	move.l	a0,out_ptr
.x:	move.l	(sp)+,a0
	rts
ym_wb:	tst.b	rec_on
	beq.s	.x
	move.l	a0,-(sp)
	move.l	out_ptr,a0
	move.b	#1,(a0)+
	move.b	d0,(a0)+
	move.b	d1,(a0)+
	move.l	a0,out_ptr
	move.l	(sp)+,a0
.x:	rts

	include	"snddrv.i"

m1_name:	dc.b	"DATA",92,"SNDM1.DAT",0
evt_name:	dc.b	"SNDT.EVT",0
out_name:	dc.b	"SNDT.OUT",0
msg_ok:		dc.b	"SNDT done",13,10,0
	even

	section	bss
ym_shadow_a:	ds.b	256
evt_buf:	ds.l	1
evt_start:	ds.l	1
shadow0:	ds.l	1
out_buf:	ds.l	1
out_ptr:	ds.l	1
t_ticks:	ds.l	1
t_worst_i:	ds.l	1
t_sum:		ds.l	1
dump_i:		ds.l	1
ev_i:		ds.l	1
nrep:		ds.w	1
flags:		ds.w	1
t_worst:	ds.w	1
rec_on:		ds.b	1
	even
	section	text
