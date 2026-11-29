; blitbench.s - the BLiTTER against the 68030 for the game's floor copy (test tool for a real
; Falcon; not used by the game). docs/hardware-tests.md (B).
;
; The game copies its floor each image: 184 lines x 20 groups of 6 plane words (12 bytes) from a
; ring buffer (624-byte lines) to the screen (16-byte groups: planes 6-7 not written), with movem
; (draw_floor). Measured here, each for N copies (200 Hz counter):
;  1. the 68030's copy (the game's loop);
;  2. the BLiTTER, HOG mode (the 68030 stopped): 20 blits, one per group column (6 words x 184);
;  3. the BLiTTER sharing the bus, the 68030 only waiting;
;  4. a piece of work of the 68030 alone (reads, writes and computing over 16 KB, like the logic);
;  5. the 68030's copy then that work;
;  6. the BLiTTER copying (shared bus) while the 68030 does that work, starting the next column
;     between its pieces: what the game would win by handing the copy to the BLiTTER;
;  7, 8: the same with a work in registers only (no memory access): the most it could win.
; The BLiTTER's copy is checked against the 68030's (the same screen bytes).
; Results: on the desktop after the exit (a key).

VSETMODE_MODE	equ	$23		; 8 bits, 320 x 200 (as the game)
SCR_SIZE	equ	320*200
N		equ	50		; copies per measure
GROUPS		equ	20
LINES		equ	184
RING_LINE	equ	52*12		; the game's ring line (32 groups + 20 repeated)
RING_SIZE	equ	256*RING_LINE
WORK_SIZE	equ	16384
WORK_PIECES	equ	40		; the work in pieces (between them: the next column)
WORK_LOOPS	equ	180		; iterations per piece (8 bytes each: within 2 KB)
WORK_RLOOPS	equ	1000		; iterations per piece, registers only (about as long)
BLT		equ	$ffff8a00
B_SXINC		equ	$20
B_SYINC		equ	$22
B_SRC		equ	$24
B_MASK1		equ	$28
B_MASK2		equ	$2a
B_MASK3		equ	$2c
B_DXINC		equ	$2e
B_DYINC		equ	$30
B_DST		equ	$32
B_XCNT		equ	$36
B_YCNT		equ	$38
B_HOP		equ	$3a
B_OP		equ	$3b
B_CTRL		equ	$3c
B_SKEW		equ	$3d

	include	"falcon.i"

main:
	move.w	#1,exit_wait
	move.l	a6,scr
	lea	txt_buf,a0
	move.l	a0,txt
	tst.w	machine_tt
	bne	.tt
	move.w	#3,-(sp)		; the ring (any memory) and the work area
	move.l	#RING_SIZE+WORK_SIZE,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	beq	.mem
	move.l	d0,ring
	add.l	#RING_SIZE,d0
	move.l	d0,work
	move.l	ring,a0			; a pattern in the ring
	move.l	#RING_SIZE/4-1,d0
	move.l	#$12345678,d1
.f:	move.l	d1,(a0)+
	rol.l	#3,d1
	add.l	#$9e3779b9,d1
	subq.l	#1,d0
	bpl.s	.f
	lea	work_piece,a0
	move.l	a0,piece
	lea	t_title,a1
	bsr	write
	; the BLiTTER's copy checked against the 68030's
	bsr	clear_scr
	bsr	cpu_copy
	bsr	sum_scr
	move.l	d0,d7
	bsr	clear_scr
	moveq	#$c0-256,d6		; (HOG)
	bsr	blit_copy
	bsr	sum_scr
	lea	t_ok,a1
	cmp.l	d0,d7
	beq.s	.ok
	lea	t_err,a1
.ok:	bsr	write
	lea	t_cpu,a1		; 1
	lea	cpu_copy,a2
	bsr	measure
	lea	t_hog,a1		; 2
	lea	blit_hog,a2
	bsr	measure
	lea	t_shared,a1		; 3
	lea	blit_shared,a2
	bsr	measure
	lea	t_work,a1		; 4
	lea	work_all,a2
	bsr	measure
	lea	t_seq,a1		; 5
	lea	cpu_then_work,a2
	bsr	measure
	lea	t_par,a1		; 6
	lea	blit_with_work,a2
	bsr	measure
	lea	work_piece,a0		; 7, 8: the work in registers
	move.l	a0,piece
	lea	work_reg,a0
	move.l	a0,piece
	lea	t_rwork,a1
	lea	work_all,a2
	bsr	measure
	lea	t_rpar,a1
	lea	blit_with_work,a2
	bsr	measure
	bra.s	.end
.tt:	lea	t_tt,a1
	bsr	write
	bra.s	.end
.mem:	lea	t_mem,a1
	bsr	write
.end:	move.l	txt,a0
	clr.b	(a0)
	move.l	#txt_buf,exit_msg
	bsr	res_append		; (also added to RESULTS.TXT; run by RUNALL.PRG: no key)
	move.l	basepage,a0
	lea	$80(a0),a0
	tst.b	(a0)+
	beq.s	.k
	cmp.b	#"B",(a0)
	bne.s	.k
	clr.w	exit_wait
.k:	rts

; res_append: txt_buf added at the end of RESULTS.TXT (created if missing)
res_append:
	move.w	#1,-(sp)
	pea	res_name
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bpl.s	.o
	clr.w	-(sp)
	pea	res_name
	move.w	#$3c,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bmi.s	.x
.o:	move.w	d0,d2
	move.w	#2,-(sp)
	move.w	d2,-(sp)
	clr.l	-(sp)
	move.w	#$42,-(sp)
	trap	#1
	lea	10(sp),sp
	move.l	txt,d0
	sub.l	#txt_buf,d0
	pea	txt_buf
	move.l	d0,-(sp)
	move.w	d2,-(sp)
	move.w	#$40,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d2,-(sp)
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
.x:	rts
res_name:	dc.b	"RESULTS.TXT",0
	even

; measure: text a1, then the time of routine a2 (N runs) in ms per run, one decimal
measure:
	move.l	a2,-(sp)
	bsr	write
	move.l	(sp)+,a2
	bsr	vsync
	move.l	$4ba.w,d7
	moveq	#N-1,d6
.r:	movem.l	d6-d7/a2,-(sp)
	jsr	(a2)
	movem.l	(sp)+,d6-d7/a2
	dbra	d6,.r
	move.l	$4ba.w,d0
	sub.l	d7,d0			; ticks of 5 ms for N runs: ms x 10 per run = ticks x 50 / N
	mulu.l	#50,d0
	divu.l	#N,d0
	move.l	txt,a0
	bsr	write_tenths
	move.l	a0,txt
	lea	t_ms,a1
	bra	write

; the 68030's copy: draw_floor's loop (ring line 0 up, 20 groups, planes 0-5)
cpu_copy:
	move.l	ring,a2
	move.l	scr,a1
	move.w	#LINES-1,d7
.line:	move.l	a2,a0
	rept	6
	movem.l	(a0)+,d0-d5/a3-a5
	movem.l	d0-d2,(a1)
	movem.l	d3-d5,16(a1)
	movem.l	a3-a5,32(a1)
	lea	48(a1),a1
	endr
	movem.l	(a0)+,d0-d5
	movem.l	d0-d2,(a1)
	movem.l	d3-d5,16(a1)
	lea	32(a1),a1
	lea	RING_LINE(a2),a2
	dbra	d7,.line
	rts

; the BLiTTER's copy, control byte d6 ($c0 HOG, $80 shared): 20 column blits, waiting for each
blit_hog:
	moveq	#$c0-256,d6
	bra.s	blit_copy
blit_shared:
	move.w	#$80,d6
blit_copy:
	bsr	blit_setup
	moveq	#GROUPS-1,d5
.c:	bsr	blit_column
	bsr	blit_wait
	dbra	d5,.c
	rts

; blit_setup: copy, all masks, source x +2 (6 words), y + a ring line; screen x +2, y + a line
blit_setup:
	lea	BLT.w,a5
	move.w	#2,B_SXINC(a5)
	move.w	#RING_LINE-10,B_SYINC(a5)
	move.w	#-1,B_MASK1(a5)
	move.w	#-1,B_MASK2(a5)
	move.w	#-1,B_MASK3(a5)
	move.w	#2,B_DXINC(a5)
	move.w	#320-10,B_DYINC(a5)
	move.b	#2,B_HOP(a5)		; source
	move.b	#3,B_OP(a5)		; source
	clr.b	B_SKEW(a5)
	move.l	ring,a3			; next column's source and screen
	move.l	scr,a4
	rts

; blit_column: the column of a3 to a4 (then both + one group), control d6 (does not wait)
blit_column:
	lea	BLT.w,a5
	move.l	a3,B_SRC(a5)
	move.l	a4,B_DST(a5)
	move.w	#6,B_XCNT(a5)
	move.w	#LINES,B_YCNT(a5)
	move.b	d6,B_CTRL(a5)
	lea	12(a3),a3
	lea	16(a4),a4
	rts

; blit_wait: until the BLiTTER is done (shared mode: restarted while busy, the usual way)
blit_wait:
.w:	bset	#7,BLT+B_CTRL.w
	nop
	bne.s	.w
	rts

; the work: WORK_PIECES pieces (work_piece)
work_all:
	moveq	#WORK_PIECES-1,d5
.p:	move.l	piece,a0
	jsr	(a0)
	dbra	d5,.p
	rts

; work_piece: WORK_LOOPS times: read two words of the area, compute, write one (like the logic's
; slots and tables).  Uses d0-d4, a0.
work_piece:
	move.l	work,a0
	moveq	#7,d0			; (8 pieces of 2 KB in the area)
	and.w	d5,d0
	moveq	#11,d1
	lsl.w	d1,d0
	add.l	d0,a0
	move.w	#WORK_LOOPS-1,d4
.l:	move.w	(a0)+,d0
	move.w	(a0)+,d1
	add.w	d0,d1
	muls.w	#3,d1
	eor.w	d4,d1
	lsr.w	#2,d1
	add.w	d1,d2
	move.w	d2,-2(a0)
	addq.l	#4,a0
	dbra	d4,.l
	rts

; work_reg: about as long, registers only.  Uses d0-d4.
work_reg:
	move.w	#WORK_RLOOPS-1,d4
.l:	move.w	d4,d0
	move.w	d2,d1
	add.w	d0,d1
	muls.w	#3,d1
	eor.w	d4,d1
	lsr.w	#2,d1
	add.w	d1,d2
	rol.l	#3,d2
	dbra	d4,.l
	rts

cpu_then_work:
	bsr	cpu_copy
	bra	work_all

; the BLiTTER copies (shared bus) while the 68030 works: between two pieces, the next column
blit_with_work:
	move.w	#$80,d6
	bsr	blit_setup
	moveq	#GROUPS,d3		; columns left to start
	bsr	blit_column		; (the first one)
	subq.w	#1,d3
	moveq	#WORK_PIECES-1,d5
.p:	move.l	piece,a0
	jsr	(a0)
	tst.w	d3
	beq.s	.n
	btst	#7,BLT+B_CTRL.w		; done: the next column
	bne.s	.n
	bsr	blit_column
	subq.w	#1,d3
.n:	dbra	d5,.p
.rest:	bsr	blit_wait		; the columns left after the work
	tst.w	d3
	beq.s	.x
	bsr	blit_column
	subq.w	#1,d3
	bra.s	.rest
.x:	rts

clear_scr:
	move.l	scr,a0
	move.w	#SCR_SIZE/4-1,d0
.c:	clr.l	(a0)+
	dbra	d0,.c
	rts

; d0 = sum of the screen's longs (the copy's area)
sum_scr:
	move.l	scr,a0
	moveq	#0,d0
	move.w	#LINES*320/4-1,d1
.s:	add.l	(a0)+,d0
	rol.l	#1,d0
	dbra	d1,.s
	rts

; text a1 at txt
write:
	move.l	txt,a0
.c:	move.b	(a1)+,(a0)+
	bne.s	.c
	subq.l	#1,a0
	move.l	a0,txt
	rts

write_number:
	movem.l	d0-d1/a1,-(sp)
	lea	.tmp+12,a1
.d:	moveq	#0,d1
	divul.l	#10,d1:d0
	add.b	#'0',d1
	move.b	d1,-(a1)
	tst.l	d0
	bne.s	.d
.c:	move.b	(a1)+,(a0)+
	cmp.l	#.tmp+12,a1
	bne.s	.c
	movem.l	(sp)+,d0-d1/a1
	rts
.tmp:	ds.b	12

write_tenths:
	movem.l	d0-d1,-(sp)
	moveq	#0,d1
	divul.l	#10,d1:d0
	bsr	write_number
	move.b	#'.',(a0)+
	add.b	#'0',d1
	move.b	d1,(a0)+
	movem.l	(sp)+,d0-d1
	rts

t_title:	dc.b	13,10,"BLITBENCH: floor copy 184 x 20 groups",13,10,0
t_ok:		dc.b	"BLiTTER copy: correct",13,10,0
t_err:		dc.b	"BLiTTER copy: ERROR",13,10,0
t_cpu:		dc.b	"1 68030 copy          ",0
t_hog:		dc.b	"2 BLiTTER HOG         ",0
t_shared:	dc.b	"3 BLiTTER shared      ",0
t_work:		dc.b	"4 work alone          ",0
t_seq:		dc.b	"5 68030 copy + work   ",0
t_par:		dc.b	"6 BLiTTER || work     ",0
t_rwork:	dc.b	"7 work in registers   ",0
t_rpar:		dc.b	"8 BLiTTER || reg work ",0
t_ms:		dc.b	" ms",13,10,0
t_tt:		dc.b	"TT: no BLiTTER here",13,10,0
t_mem:		dc.b	"Not enough memory",13,10,0
	even

	section	bss
scr:		ds.l	1
ring:		ds.l	1
work:		ds.l	1
piece:		ds.l	1		; the work's piece (memory or registers)
txt:		ds.l	1
txt_buf:	ds.b	1024
