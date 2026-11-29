; sndq.i - the game's sound requests, as the 68000 makes them: snd_req ($128A2: a code -> a queue of
; 8, by priority) and snd_tick ($127C8, once per original frame: one byte every other frame to the
; Z80, here to snd_cmd: src/snd.i). The table of the codes (a word each: priority << 8 | byte, or the
; negative offset of a $FE-ended string of bytes) and its strings come from the P ROM
; (make_snd.py: snd_qtab points to them, the table at SNDQ_T).

SNDQ_T		equ	$24		; the code table in the blob (the 8 strings before it)
SNDQ_N		equ	8		; queue entries

	section	text

; the state at the start (as at the 68000's reset: the boot string, sound disabled)
snd_req_init:
	move.l	a0,-(sp)
	lea	sndq_vars,a0
	moveq	#(sndq_end-sndq_vars)/2-1,d0
.c:	clr.w	(a0)+
	dbra	d0,.c
	move.w	#5,sndq_boot
	move.l	(sp)+,a0
	rts

; d0.w: a sound code of the game (all registers kept)
snd_req:
	movem.l	d0-d2/a0-a1,-(sp)
	tst.b	snd_enabled		; ($23(a6): from the title screen)
	beq	.x
	tst.w	snd_on			; (no sound: its tables not loaded)
	beq	.x
	cmp.b	#$e9,d0			; two codes not repeated for a while
	bne.s	.e1
	tst.b	sndq_cool_a
	bne	.x
	move.b	#6,sndq_cool_a
	bra.s	.e2
.e1:	cmp.b	#$ec,d0
	bne.s	.e2
	tst.b	sndq_cool_b
	bne	.x
	move.b	#$1e,sndq_cool_b
.e2:	cmp.w	#$ffff,d0
	beq	.x
	ifd	NO_MUSIC		; (test: the effects only, no music: what the music costs)
	cmp.b	#$21,d0
	blo.s	.nm
	cmp.b	#$2f,d0
	bls	.x
.nm:
	endc
	cmp.b	#$21,d0			; music $22-$2f: the current one
	ble.s	.m
	cmp.b	#$2f,d0
	bhi.s	.m
	move.b	d0,snd_music
.m:	move.l	snd_qtab,a0		; its word
	and.w	#$ff,d0
	add.w	d0,d0
	move.w	SNDQ_T(a0,d0.w),d0
	beq	.x			; (none: the original prints a debug message)
	bmi.s	.str
	cmp.w	#SNDQ_N,sndq_count
	blo.s	.add
	lea	sndq_q,a1		; full: in place of the first one of a lower priority
	move.w	d0,d1
	lsr.w	#8,d1
	moveq	#SNDQ_N-1,d2
.p:	cmp.b	(a1),d1
	bhi.s	.pr
	addq.l	#2,a1
	dbra	d2,.p
	bra.s	.x
.pr:	move.w	d0,(a1)
	bra.s	.x
.str:	cmp.w	#$ffff,d0		; a string: at the end, or in place of the next one sent
	beq.s	.x
	cmp.w	#SNDQ_N,sndq_count
	blo.s	.add
	lea	sndq_q,a1
	move.w	sndq_rd,d1
	move.w	d0,(a1,d1.w)
	bra.s	.x
.add:	lea	sndq_q,a1
	move.w	sndq_wr,d1
	move.w	d0,(a1,d1.w)
	addq.w	#2,d1
	cmp.w	#2*SNDQ_N,d1
	blo.s	.w
	moveq	#0,d1
.w:	move.w	d1,sndq_wr
	addq.w	#1,sndq_count
.x:	movem.l	(sp)+,d0-d2/a0-a1
	rts

; one original frame: a byte to the driver every other frame (all registers kept)
snd_tick:
	movem.l	d0-d1/a0-a1,-(sp)
	eor.b	#$80,sndq_phase
	bmi	.x
	tst.b	snd_coin		; a coin: the jingle ($100109)
	beq.s	.nc
	clr.b	snd_coin
	moveq	#$7f,d0
	bsr	snd_cmd
	bra	.x
.nc:	tst.w	sndq_boot		; the boot string (the 68000's reset): $ff, $03, -, -, $07
	beq.s	.nb
	subq.w	#1,sndq_boot
	move.w	sndq_boot,d1
	move.b	.boot(pc,d1.w),d0
	beq	.x
	bsr	snd_cmd
	bra	.x
.boot:	dc.b	$07,$00,$00,$03,$ff,0
.nb:	tst.b	sndq_instr		; a string being sent
	beq.s	.q
	move.l	sndq_sp,a0
	move.b	(a0)+,d0
	cmp.b	#$fe,d0
	beq.s	.se
	move.l	a0,sndq_sp
	bsr	snd_cmd
	bra	.x
.se:	clr.b	sndq_instr
.q:	tst.w	sndq_count		; the queue's next entry
	beq.s	.cool
	lea	sndq_q,a1
	move.w	sndq_rd,d1
	move.w	(a1,d1.w),d0
	bpl.s	.byte
	move.l	snd_qtab,a0		; a string: its first byte now
	lea	SNDQ_T(a0,d0.w),a0
	st	sndq_instr
	move.b	(a0)+,d0
	cmp.b	#$fe,d0
	beq.s	.s0
	move.l	a0,sndq_sp
	bsr	snd_cmd
	bra.s	.deq
.s0:	clr.b	sndq_instr
	bra.s	.deq
.byte:	bsr	snd_cmd
.deq:	subq.w	#1,sndq_count
	addq.w	#2,d1
	cmp.w	#2*SNDQ_N,d1
	blo.s	.r
	moveq	#0,d1
.r:	move.w	d1,sndq_rd
.cool:	tst.b	sndq_cool_a
	beq.s	.c1
	subq.b	#1,sndq_cool_a
.c1:	tst.b	sndq_cool_b
	beq.s	.x
	subq.b	#1,sndq_cool_b
.x:	movem.l	(sp)+,d0-d1/a0-a1
	rts

	section	bss
snd_qtab:	ds.l	1		; the table of the codes (make_snd.py)
sndq_vars:
sndq_q:		ds.w	SNDQ_N
sndq_count:	ds.w	1
sndq_rd:	ds.w	1
sndq_wr:	ds.w	1
sndq_boot:	ds.w	1
sndq_sp:	ds.l	1
snd_enabled:	ds.b	1
snd_music:	ds.b	1
snd_coin:	ds.b	1
sndq_phase:	ds.b	1
sndq_instr:	ds.b	1
sndq_cool_a:	ds.b	1
sndq_cool_b:	ds.b	1
	even
sndq_end:
	section	text
