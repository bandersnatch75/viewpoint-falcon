; rastest.s - tests of the Videl "raster" effects on a real Falcon (test tool, not the game;
; Hatari does not render them: the kit's modules/hardware-tests/copper-experiment.md). docs/hardware-tests.md, section R.
;
; Keys 1 to 6 (row of digits, unshifted, or numeric keypad): test; Esc: exit. The number of
; the test is shown at the top left (as many small white squares). MFP Timer B interrupt in
; event count mode (one per displayed line; in VGA, counts double), restarted at each VBL.
;  1 palette per band: colour 1 changed every 25 lines (8 bands); left half in colour 1,
;    right half in colour 2 (reference, never changed).
;  2 palette per line: colour 1 changed at each line (gradient of 200 shades, the Amiga sky
;    made by the copper); same screen.
;  3 16 colours per line: colours 1 to 16 changed at each line; 16 vertical bands of these
;    colours. If the writes spill over onto the displayed line, the right-hand bands (written
;    last) change lower than the left-hand ones.
;  4 address per band: 640 px picture (VWRAP), 8 bands, each at its own speed; band 0 through
;    the base address (at the VBL: works everywhere), bands 1-7 through the video counter
;    ($ff8205-09) rewritten by Timer B. Steps of 16 px (address only).
;  5 like 4 with fine scrolling ($ff8264) per band: movement to the pixel.
;  6 reference: the whole picture scrolls to the pixel (base address + fine scrolling at the VBL).
; Key C: compensation (white line under the number): VWRAP reduced by one group (8 words)
; when the fine scrolling is not zero (Hatari: otherwise the picture slants; real Videl?).
; Tests 1-3: bar at the bottom = processor time left free (full length = without interrupt).

	ifnd	TEST_DEPART		; -DTEST_DEPART=n: test shown at startup (captures)
TEST_DEPART	equ	1
	endc
	ifnd	COMPENSE		; -DCOMPENSE=1: compensation on at startup (key C)
COMPENSE	equ	0
	endc
VSETMODE_MODE	equ	$23		; 8 bits, 320 x 200 (like the game)
SCR_SIZE	equ	320*200

IERA		equ	$fffffa07
ISRA		equ	$fffffa0f
IMRA		equ	$fffffa13
TBCR		equ	$fffffa1b
TBDR		equ	$fffffa21
VEC_TIMERB	equ	$120
VEC_VBL		equ	$70
PALETTE		equ	$ffff9800
VWRAP		equ	$ffff8210
HSCROLL		equ	$ffff8264
WIDE		equ	640		; picture of tests 4-6: 640 px, 640 bytes per line
BAND_H		equ	25
NB_BANDS	equ	8
BAR_Y		equ	192		; free time bar: lines 192-199

	include	"falcon.i"

main:
	tst.w	machine_tt
	beq.s	.falcon
	move.l	#t_tt,exit_msg
	rts
.falcon:
	move.l	a6,scr
	move.l	#WIDE*200,d0		; wide picture of tests 4-6 (ST-RAM: read by the Videl)
	bsr	alloc_stram
	bne.s	.ok
	move.l	#t_memory,exit_msg
	rts
.ok:	move.l	d0,wide
	moveq	#1,d0			; in VGA, Timer B counts twice as many lines
	tst.w	vga_monitor
	beq.s	.r
	moveq	#2,d0
.r:	move.w	d0,factor
	lea	PALETTE,a0		; state to give back
	lea	pal_saved,a1
	move.w	#255,d0
.ps:	move.l	(a0)+,(a1)+
	dbra	d0,.ps
	move.w	VWRAP,old_vwrap
	move.w	HSCROLL,old_hscroll
	move.l	VEC_TIMERB.w,old_timerb
	move.l	VEC_VBL.w,old_vbl
	move.b	TBCR.w,old_tbcr
	move.b	IERA.w,old_iera
	move.b	IMRA.w,old_imra
	bsr	tables
	bsr	wide_pattern
	move.w	#$2700,sr
	clr.b	TBCR.w
	move.l	#tb_none,VEC_TIMERB.w
	move.l	#vbl,VEC_VBL.w
	bset	#0,IERA.w
	bset	#0,IMRA.w
	move.w	#$2300,sr
	clr.w	test			; reference of the free time: without Timer B, 25 frames
	bsr	prepare
	moveq	#25,d7
.ref:	bsr	count_frame
	cmp.l	reference,d0
	bls.s	.rn
	move.l	d0,reference
.rn:	subq.w	#1,d7
	bne.s	.ref
	move.w	#TEST_DEPART,test
	if	COMPENSE
	st	compensate
	endif
	bsr	prepare
.loop:
	bsr	count_frame
	bsr	bar
	bsr	key_pressed
	beq.s	.loop
	bsr	wait_key		; key code (bits 16-23: independent of the
	swap	d0			;  AZERTY/QWERTY keyboard)
	and.w	#$ff,d0
	cmp.w	#1,d0			; Esc
	beq.s	.end
	cmp.w	#$2e,d0			; C: compensation of the fine scrolling (tests 5-6)
	bne.s	.c
	not.w	compensate
	bsr	prepare
	bra.s	.loop
.c:
	lea	test_keys,a0		; row of digits 1-6, then numeric keypad 1-6
	moveq	#12-1,d1
.t:	cmp.b	(a0,d1.w),d0
	dbeq	d1,.t
	bne.s	.loop
	cmp.w	#6,d1
	blo.s	.n
	subq.w	#6,d1
.n:	addq.w	#1,d1
	move.w	d1,test
	bsr	prepare
	bra.s	.loop
.end:	move.w	#$2700,sr
	clr.b	TBCR.w
	move.b	old_iera,IERA.w
	move.b	old_imra,IMRA.w
	move.b	old_tbcr,TBCR.w
	move.l	old_timerb,VEC_TIMERB.w
	move.l	old_vbl,VEC_VBL.w
	move.w	old_vwrap,VWRAP
	move.w	old_hscroll,HSCROLL
	move.w	#$2300,sr
	lea	pal_saved,a0
	lea	PALETTE,a1
	move.w	#255,d0
.pr:	move.l	(a0)+,(a1)+
	dbra	d0,.pr
	rts

; Count the loops until the next VBL -> d0.l (free time of the frame)
count_frame:
	move.w	frame,d1
.s:	cmp.w	frame,d1		; from one VBL to the next: a whole frame
	beq.s	.s
	move.w	frame,d1
	moveq	#0,d0
.c:	addq.l	#1,d0
	cmp.w	frame,d1
	beq.s	.c
	move.l	d0,free
	rts

; ---- setting up a test (test) ----
prepare:
	move.w	#$2700,sr
	clr.b	TBCR.w
	move.w	test,d0
	move.l	.vbl(pc,d0.w*4),vbl_test
	move.l	.tb(pc,d0.w*4),VEC_TIMERB.w
	move.w	#$2300,sr
	bsr	vsync			; (the VBL of the test has happened)
	move.w	test,d0
	move.l	.scr(pc,d0.w*4),a0
	jsr	(a0)
	rts
.vbl:	dc.l	v_none,v_band,v_line,v_sixteen,v_addr,v_fine,v_ref
.tb:	dc.l	tb_none,tb_band,tb_line,tb_sixteen,tb_addr,tb_fine,tb_none
.scr:	dc.l	s_halves,s_halves,s_halves,s_sixteen,s_wide,s_wide,s_wide

; 320 screen: left half colour 1 (plane 0), right half colour 2 (plane 1)
s_halves:
	bsr	normal_screen
	move.l	scr,a0
	move.w	#200-1,d1
.l:	moveq	#0,d0			; group
.g:	moveq	#-1,d3
	moveq	#0,d4
	cmp.w	#10,d0
	blo.s	.p
	moveq	#0,d3
	moveq	#-1,d4
.p:	move.w	d3,(a0)+
	move.w	d4,(a0)+
	rept	6
	clr.w	(a0)+
	endr
	addq.w	#1,d0
	cmp.w	#20,d0
	bne.s	.g
	dbra	d1,.l
	move.l	scr,a0
	bra	number

; 320 screen: 16 vertical bands of 16 px, colours 1 to 16 (groups 2 to 17)
s_sixteen:
	bsr	normal_screen
	move.l	scr,a0
	move.w	#200-1,d1
.l:	moveq	#0,d0
.g:	moveq	#0,d2			; colour of the group
	cmp.w	#2,d0
	blo.s	.c
	cmp.w	#18,d0
	bhs.s	.c
	move.w	d0,d2
	subq.w	#1,d2
.c:	moveq	#0,d3			; plane
.p:	moveq	#0,d4
	btst	d3,d2
	beq.s	.w
	moveq	#-1,d4
.w:	move.w	d4,(a0)+
	addq.w	#1,d3
	cmp.w	#8,d3
	bne.s	.p
	addq.w	#1,d0
	cmp.w	#20,d0
	bne.s	.g
	dbra	d1,.l
	move.l	scr,a0
	bra	number

; wide picture (tests 4-6)
s_wide:
	move.w	#WIDE/2,VWRAP		; line in memory: 640 bytes
	move.l	wide,a0
	bra	number

; normal 320 screen: base address, VWRAP, fine scrolling
normal_screen:
	move.w	#$2700,sr
	move.w	#320/2,VWRAP
	clr.w	HSCROLL
	move.l	scr,d0
	bsr	video_base
	move.w	#$2300,sr
	rts

; d0.l = address -> base registers (high, middle, then low; in VGA: vga_margin before)
video_base:
	sub.l	vga_margin,d0
	swap	d0
	move.b	d0,$ffff8201.w
	rol.l	#8,d0
	move.b	d0,$ffff8203.w
	rol.l	#8,d0
	move.b	d0,$ffff820d.w
	rts

; a0 = picture (its width: VWRAP): number of the test (small white squares, colour 255) at the
; top left, base palette (pal_normal)
number:
	move.w	VWRAP,d2
	add.w	d2,d2			; bytes per line
	move.l	a0,a1			; lines 2 to 5, from group 1
	move.w	d2,d0
	add.w	d0,d0
	add.w	d0,a1
	lea	16(a1),a1
	moveq	#4-1,d1
.y:	move.l	a1,a2
	move.w	test,d3
	subq.w	#1,d3
	bmi.s	.n
.c:	moveq	#8-1,d0			; one square: 8 px of colour 255, 8 of black
.p:	move.w	#$ff00,(a2)+
	dbra	d0,.p
	dbra	d3,.c
.n:	add.w	d2,a1
	dbra	d1,.y
	tst.w	compensate		; compensation (key C): a white line underneath
	beq.s	.pal
	add.w	d2,a1
	moveq	#8*6-1,d0
.cl:	move.w	#$ffff,(a1)+
	dbra	d0,.cl
.pal:
	lea	PALETTE,a1
	lea	pal_normal,a0
	move.w	#255,d0
.pl:	move.l	(a0)+,(a1)+
	dbra	d0,.pl
	rts

; Free time bar (tests 1-3): lines BAR_Y to 199 of the 320 screen, 288 px = reference
bar:
	move.w	test,d0
	beq.s	.f
	cmp.w	#3,d0
	bhi.s	.f
	move.l	free,d0
	mulu.l	#288,d0
	move.l	reference,d1
	beq.s	.f
	divu.l	d1,d0
	cmp.l	#288,d0
	bls.s	.b
	move.l	#288,d0
.b:	move.l	scr,a0
	add.l	#BAR_Y*320+16,a0
	moveq	#200-BAR_Y-1,d3
.y:	move.l	a0,a1
	move.w	d0,d1			; pixels left
	moveq	#18-1,d2
.g:	moveq	#0,d4			; mask of the group
	cmp.w	#16,d1
	blo.s	.part
	moveq	#-1,d4
	sub.w	#16,d1
	bra.s	.w
.part:	tst.w	d1
	beq.s	.w
	moveq	#-1,d4			; d1 pixels on the left
	lsr.w	d1,d4
	not.w	d4
	moveq	#0,d1
.w:	rept	8
	move.w	d4,(a1)+
	endr
	dbra	d2,.g
	lea	320(a0),a0
	dbra	d3,.y
.f:	rts

; ---- interrupts ----
vbl:
	addq.w	#1,frame
	movem.l	d0-d3/a0,-(sp)
	move.l	vbl_test,a0
	jsr	(a0)
	movem.l	(sp)+,d0-d3/a0
	move.l	old_vbl,-(sp)		; then the system VBL
	rts

; d0.w = lines -> Timer B restarted (event count mode)
restart:
	clr.b	TBCR.w
	mulu	factor,d0
	move.b	d0,TBDR.w
	move.b	#8,TBCR.w
	rts

v_none:
	clr.b	TBCR.w
	rts
tb_none:
	bclr	#0,ISRA.w
	rte

v_band:
	move.l	band_cols,PALETTE+4
	move.l	#band_cols+4,tb_ptr
	moveq	#BAND_H,d0
	bra.s	restart
tb_band:
	move.l	a0,-(sp)
	move.l	tb_ptr,a0
	move.l	(a0)+,PALETTE+4
	move.l	a0,tb_ptr
	move.l	(sp)+,a0
	bclr	#0,ISRA.w
	rte

v_line:
	move.l	line_cols,PALETTE+4
	move.l	#line_cols+4,tb_ptr
	moveq	#1,d0
	bra.s	restart
tb_line:
	move.l	a0,-(sp)
	move.l	tb_ptr,a0
	move.l	(a0)+,PALETTE+4
	move.l	a0,tb_ptr
	move.l	(sp)+,a0
	bclr	#0,ISRA.w
	rte

v_sixteen:
	lea	sixteen_cols,a0
	movem.l	(a0)+,d0-d3		; (VBL: only 4 registers saved)
	movem.l	d0-d3,PALETTE+4
	movem.l	(a0)+,d0-d3
	movem.l	d0-d3,PALETTE+4+16
	movem.l	(a0)+,d0-d3
	movem.l	d0-d3,PALETTE+4+32
	movem.l	(a0)+,d0-d3
	movem.l	d0-d3,PALETTE+4+48
	move.l	a0,tb_ptr
	moveq	#1,d0
	bra	restart
tb_sixteen:
	movem.l	d0-d7/a0,-(sp)
	move.l	tb_ptr,a0
	movem.l	(a0)+,d0-d7
	movem.l	d0-d7,PALETTE+4
	movem.l	(a0)+,d0-d7
	movem.l	d0-d7,PALETTE+4+32
	move.l	a0,tb_ptr
	movem.l	(sp)+,d0-d7/a0
	bclr	#0,ISRA.w
	rte

; tests 4-5: offset of band b = (b + 1) x frame px (modulo 320); test 4: rounded to 16 px
v_addr:
	moveq	#0,d3			; without fine scrolling
	bra.s	v_bands
v_fine:
	moveq	#1,d3
v_bands:
	lea	addresses,a0
	moveq	#0,d2			; band
.b:	move.w	d2,d0			; px = (band + 1) x frame mod 320
	addq.w	#1,d0
	mulu	frame,d0
	divu	#320,d0
	swap	d0
	and.l	#$ffff,d0
	moveq	#15,d1			; fine scrolling (test 5)
	and.w	d0,d1
	tst.w	d3
	bne.s	.f
	moveq	#0,d1
.f:	and.w	#$fff0,d0		; groups of 16 px = 16 bytes (8 bits)
	add.l	wide,d0
	move.l	d0,(a0)+		; (start of the band: added below)
	move.w	d1,(a0)+
	bsr	vwrap_for
	move.w	d1,(a0)+
	addq.w	#1,d2
	cmp.w	#NB_BANDS,d2
	bne.s	.b
	lea	addresses,a0		; + start of each band (band x BAND_H lines)
	moveq	#0,d0
	moveq	#NB_BANDS-1,d2
.d:	add.l	d0,(a0)
	addq.l	#8,a0
	add.l	#BAND_H*WIDE,d0
	dbra	d2,.d
	move.l	-8(a0),(a0)+		; sentinel (interrupt after the last line)
	move.l	-8(a0),(a0)+
	lea	addresses,a0		; band 0: base address, fine scrolling, width
	move.l	(a0)+,d0
	bsr	video_base
	move.w	(a0)+,HSCROLL
	move.w	(a0)+,VWRAP
	move.l	a0,tb_ptr
	moveq	#BAND_H,d0
	bra	restart

; d1.w = fine scrolling -> d1.w = VWRAP of the wide picture (compensated: one group of 16 px less
; if the fine scrolling is not zero, the Videl then reading one more group per line)
vwrap_for:
	tst.w	d1
	beq.s	.n
	tst.w	compensate
	beq.s	.n
	move.w	#WIDE/2-8,d1
	rts
.n:	move.w	#WIDE/2,d1
	rts

tb_addr:
tb_fine:
	movem.l	d0/a0,-(sp)
	move.l	tb_ptr,a0
	move.l	(a0)+,d0
	swap	d0			; video counter: high, middle, low
	move.b	d0,$ffff8205.w
	rol.l	#8,d0
	move.b	d0,$ffff8207.w
	rol.l	#8,d0
	move.b	d0,$ffff8209.w
	move.w	(a0)+,HSCROLL
	move.w	(a0)+,VWRAP
	move.l	a0,tb_ptr
	movem.l	(sp)+,d0/a0
	bclr	#0,ISRA.w
	rte

; test 6: the whole picture at frame px (modulo 320), to the pixel, at the VBL
v_ref:
	clr.b	TBCR.w
	moveq	#0,d0
	move.w	frame,d0
	divu	#320,d0
	swap	d0
	move.w	d0,d1
	and.w	#15,d1
	move.w	d1,HSCROLL
	move.w	d0,d2
	bsr	vwrap_for
	move.w	d1,VWRAP
	moveq	#0,d0
	move.w	d2,d0
	and.w	#$fff0,d0
	add.l	wide,d0
	bra	video_base

; ---- data of the tests ----

; colour tables (Videl format: R in bits 31-26, G in 23-18, B in 7-2)
tables:
	lea	line_cols,a0		; test 2: gradient blue -> red -> yellow over 200 lines
	moveq	#0,d1			; t (line)
.l:	move.w	d1,d0			; red = 63 t / 199; blue = 63 - red
	mulu	#63,d0
	divu	#199,d0
	moveq	#0,d2
	move.w	d0,d2
	ror.l	#6,d2			; red in bits 31-26
	moveq	#63,d3
	sub.w	d0,d3
	lsl.w	#2,d3			; blue in bits 7-2
	or.w	d3,d2
	move.w	d1,d0			; green = 63 (t - 100) / 99 beyond line 100
	sub.w	#100,d0
	bpl.s	.v
	moveq	#0,d0
.v:	mulu	#63,d0
	divu	#99,d0
	moveq	#0,d3
	move.w	d0,d3
	swap	d3
	lsl.l	#2,d3			; green in bits 23-18
	or.l	d3,d2
	move.l	d2,(a0)+
	addq.w	#1,d1
	cmp.w	#200,d1
	bne.s	.l
	move.l	-4(a0),(a0)+		; (sentinel)
	lea	sixteen_cols,a0		; test 3: 16 colours x 201 lines: colour k of line
	moveq	#0,d1			;  y = grey (y + 12 k) mod 64
.s:	moveq	#0,d3
.k:	move.w	d3,d0
	mulu	#12,d0
	add.w	d1,d0
	and.w	#63,d0
	lsl.w	#2,d0
	moveq	#0,d2
	move.b	d0,d2			; B
	move.l	d2,d4
	swap	d4			; G (bits 23-18)
	or.l	d4,d2
	lsl.l	#8,d4			; R (bits 31-26)
	or.l	d4,d2
	move.l	d2,(a0)+
	addq.w	#1,d3
	cmp.w	#16,d3
	bne.s	.k
	addq.w	#1,d1
	cmp.w	#201,d1
	bne.s	.s
	rts

; wide picture: vertical bands of 16 px, colours 1 to 16 (pattern of 256 px), white mark
; (colour 255, 2 px) at the start of each group of 64 px; lines from BAR_Y to the end: black
wide_pattern:
	move.l	wide,a0
	move.w	#200-1,d1
.l:	moveq	#0,d0			; group 0..39
.g:	move.w	d0,d2
	and.w	#15,d2
	addq.w	#1,d2			; colour
	moveq	#0,d5
	move.w	d0,d4
	and.w	#3,d4
	bne.s	.c
	move.w	#$c000,d5		; mark
.c:	moveq	#0,d3
.p:	moveq	#0,d4
	btst	d3,d2
	beq.s	.w
	moveq	#-1,d4
.w:	or.w	d5,d4
	move.w	d4,(a0)+
	addq.w	#1,d3
	cmp.w	#8,d3
	bne.s	.p
	addq.w	#1,d0
	cmp.w	#WIDE/16,d0
	bne.s	.g
	dbra	d1,.l
	rts

	section	data
; base palette: 0 black, 1 red, 2 magenta (reference), 1-16 rainbow (tests 3-6), 255 white
pal_normal:
	dc.l	$00000000,$fc000000,$fc0000fc,$fcfc0000,$80fc0000,$00fc0000,$00fc0080,$00fc00fc
	dc.l	$0080fc00,$000000fc,$800000fc,$fc0000fc,$fc000080,$fc800000,$80800080,$c0c000c0
	dc.l	$40400040
	dcb.l	255-17,$00000000
	dc.l	$fcfc00fc
test_keys:	dc.b	$02,$03,$04,$05,$06,$07,$6d,$6e,$6f,$6a,$6b,$6c	; 1-6, keypad 1-6
band_cols:	dc.l	$fc000000,$fc800000,$fcfc0000,$00fc0000	; red, orange, yellow, green
		dc.l	$00fc00fc,$000000fc,$fcfc00fc,$80800080	; cyan, blue, white, grey
		dc.l	$80800080
t_tt:		dc.b	"RASTEST: Falcon only",13,10,0
t_memory:	dc.b	"RASTEST: not enough memory",13,10,0
	even

	section	bss
scr:		ds.l	1
wide:		ds.l	1
vbl_test:	ds.l	1
tb_ptr:		ds.l	1
free:		ds.l	1		; loops of the last frame
reference:	ds.l	1		; the same without Timer B (the largest)
addresses:	ds.b	8*(NB_BANDS+1)	; per band: address, fine scrolling, VWRAP
line_cols:	ds.l	201
sixteen_cols:	ds.l	16*201
pal_saved:	ds.l	256
old_timerb:	ds.l	1
old_vbl:	ds.l	1
frame:		ds.w	1
test:		ds.w	1
compensate:	ds.w	1		; 1: VWRAP compensated when the fine scrolling is not zero
factor:		ds.w	1
old_vwrap:	ds.w	1
old_hscroll:	ds.w	1
old_tbcr:	ds.b	1
old_iera:	ds.b	1
old_imra:	ds.b	1
	even
