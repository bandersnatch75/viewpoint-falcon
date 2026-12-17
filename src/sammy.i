; sammy.i - the Sammy intro (attract, $28C0: 576 frames, every third attract cycle, before the
; title; docs/intro.md).  The original: a logo of 10 sprites (160 x 128, tiles of the map $197E,
; palettes $FC-$FE) whose x a line interrupt ($1D1E, timer: one line) changes on each of 128
; lines, from a table the VBL routine makes ($11FE): the even lines and the odd ones move apart
; by +-a1.0 px with a sine wave each (amplitude a1.3, phase a1.4), so that two halves of the logo
; come from the sides, wave and meet; 4 dots (sprites 11-14, shrunk) spiral to their places; the
; 48 colours fade in ($174E), then the "Sammy" letters and the dots shine ($137C, $1428).
; Here: the same logic on the same work area (sm_m = the original's a6 = $10A000, offsets as in
; the ROM; checked frame by frame against MAME's RAM), the tables from VP.DAT (sm_rom: $1400-
; $1C7F, sm_tiles: tiles 1-$24).  Drawing: the logo pre-shifted (16 x 128 rows of 11 groups of 6
; planes, built once: sm_build), one x per row (row r of the logo: entry r + 2, measured on
; MAME's pictures), the dots plotted (the shrink: MAME's pattern of kept pixels, both ways).
; Palette: the title's, its entries not used by the CREDIT glyphs (title glyphs, drawn as on the
; title) taken by the intro's 45 colours (sm_idx: Neo Geo palette $FC + k / 16, colour k & 15).

GS_SAMMY	equ	16		; game_state: the Sammy intro
SM_FRAMES	equ	$240		; its length ($11FE: a6+$412)
SM_ROWS		equ	128		; logo: 128 rows of 160 px
SM_GROUPS	equ	11		; 10 groups of 16 px + 1 (shifted)
SM_ROWB		equ	SM_GROUPS*12	; a row: 11 groups x 6 plane words
SM_SHIFTB	equ	SM_ROWS*SM_ROWB	; one shift
SM_CHUNKY	equ	16*SM_SHIFTB	; (the chunky logo after the 16 shifts, while building)
SM_BUF		equ	SM_CHUNKY+160*SM_ROWS
SM_LEAD		equ	2		; logo row r: table entry r + 2 (MAME: first interrupt 2 lines above)
SM_Y0		equ	42-VP_Y_CROP	; rows rewritten each frame (Falcon): logo and dots
SM_Y1		equ	188-VP_Y_CROP
SM_YOFS		equ	VP_Y_CROP	; Neo Geo visible line -> Falcon line (Y_CROP)
SMR		equ	-$1400		; sm_rom + SMR + address = the ROM's table

SM_ON		set	0		; (fewer planes: no room for its 45 colours, no intro; the
	ifeq	VP_NPLANES-6		;  4-plane mode draws it in 6 planes all the same, as the
SM_ON		set	1		;  game over scene: VP_GO_NPLANES)
	endc
	ifd	VP_GO_NPLANES
SM_ON		set	1
	endc
	ifne	SM_ON

; sm_build: once, after the data: the pre-shifted logo in sm_buf (0: no intro).  All registers.
sm_build:
	movem.l	d0-d7/a0-a6,-(sp)
	clr.l	sm_buf
	move.w	#3,-(sp)		; Mxalloc(SM_BUF, any memory)
	move.l	#SM_BUF,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	beq	.x
	move.l	d0,a6
	; 0. the intro's colours: the entries the CREDIT glyphs do not use (sm_idx)
	lea	sm_used,a0
	moveq	#64/4-1,d0
.u0:	clr.l	(a0)+
	dbra	d0,.u0
	lea	sm_glyphs,a2
.ug:	move.w	(a2)+,d0		; glyph
	bmi.s	.uf
	mulu.w	#8*VP_NPLANES,d0	; (the title's glyphs: the game's planes)
	move.l	buffer,a0
	add.l	#VP_TI_GLYPHS,a0
	add.l	d0,a0
	moveq	#7,d1			; rows
.ur:	moveq	#7,d2			; pixels
.ux:	moveq	#0,d3
	moveq	#VP_NPLANES-1,d4
.up:	btst	d2,(a0,d4.w)
	beq.s	.u1
	bset	d4,d3
.u1:	dbra	d4,.up
	lea	sm_used,a1
	st	(a1,d3.w)
	dbra	d2,.ux
	addq.l	#VP_NPLANES,a0
	dbra	d1,.ur
	bra.s	.ug
.uf:	lea	sm_used,a0
	lea	sm_idx,a1
	moveq	#1,d0			; free entry
	moveq	#0,d1			; k
.ui:	moveq	#0,d2
	moveq	#15,d3
	and.w	d1,d3
	beq.s	.us			; (colour 0: transparent)
.uk:	tst.b	(a0,d0.w)
	beq.s	.uo
	addq.w	#1,d0
	bra.s	.uk
.uo:	move.w	d0,d2
	addq.w	#1,d0
.us:	move.b	d2,(a1,d1.w)
	addq.w	#1,d1
	cmp.w	#48,d1
	blo.s	.ui
	ifd	VP_GO_NPLANES		; (enough room below the HUD entries: else no intro;
	cmp.w	#62,d0			;  4 planes: the band's palette is its own)
	else
	cmp.w	#VP_HUD_BG,d0
	endc
	bhi	.x
	; 1. chunky logo (160 x 128, Falcon indices) and the 4 dots (16 x 16 each)
	lea	sm_rom+SMR+$197E,a5	; tile map: 10 sprites x 8 (tile, attr), then 4 x 1
	moveq	#0,d7			; sprite column
.col:	moveq	#0,d6			; tile row
.til:	move.w	(a5)+,d0		; code
	move.w	(a5)+,d1		; attr
	move.l	a6,a1
	add.l	#SM_CHUNKY,a1
	move.l	d6,d2
	mulu.w	#16*160,d2
	add.l	d2,a1
	move.l	d7,d2
	lsl.w	#4,d2
	add.w	d2,a1
	move.w	#160,d2
	bsr	sm_tile
	addq.w	#1,d6
	cmp.w	#8,d6
	blo.s	.til
	addq.w	#1,d7
	cmp.w	#10,d7
	blo.s	.col
	lea	sm_dotpix,a1
	moveq	#3,d7
.dot:	move.w	(a5)+,d0
	move.w	(a5)+,d1
	moveq	#16,d2
	bsr	sm_tile
	lea	256(a1),a1
	dbra	d7,.dot
	; 1b. the dots shrunk: 4 dots x 16 shrinks x 16 rows of (mask, 6 planes), the kept
	;  pixels of each way (sm_zoom) packed to the left
	lea	sm_dotspr,a1
	move.w	#4*16*16*14/4-1,d0
.dc:	clr.l	(a1)+
	dbra	d0,.dc
	lea	sm_dotspr,a1
	moveq	#0,d7			; dot
.dd:	moveq	#0,d6			; shrink
.dh:	lea	sm_zoom,a0
	move.w	(a0,d6.w*2),d5		; kept pixels
	move.l	a1,a2			; its rows
	moveq	#15,d4			; tile row (bit)
.dry:	btst	d4,d5
	beq.s	.dny
	lea	sm_dotpix,a0
	move.w	d7,d0
	lsl.w	#8,d0
	add.w	d0,a0
	moveq	#15,d0
	sub.w	d4,d0
	lsl.w	#4,d0
	add.w	d0,a0			; tile row
	moveq	#15,d3			; bit of the image
	moveq	#15,d2			; tile column (bit)
.drx:	btst	d2,d5
	beq.s	.dnx
	moveq	#15,d0
	sub.w	d2,d0
	move.b	(a0,d0.w),d0		; colour
	beq.s	.dsk
	move.l	a2,a4
	bsr	sm_dbit			; mask
	moveq	#5,d1
.dpl:	addq.l	#2,a4
	lsr.b	#1,d0
	bcc.s	.dp0
	bsr	sm_dbit
.dp0:	dbra	d1,.dpl
.dsk:	subq.w	#1,d3
.dnx:	dbra	d2,.drx
	lea	14(a2),a2
.dny:	dbra	d4,.dry
	lea	16*14(a1),a1
	addq.w	#1,d6
	cmp.w	#16,d6
	blo.s	.dh
	addq.w	#1,d7
	cmp.w	#4,d7
	blo.s	.dd
	; 2. shift 0: the 6 planes of each group of 16 px
	move.l	a6,a1			; out
	move.l	a6,a0
	add.l	#SM_CHUNKY,a0		; in
	move.w	#SM_ROWS-1,d7
.r0:	moveq	#SM_GROUPS-1,d6
	moveq	#0,d5			; x of the group
.g0:	lea	sm_pw,a2
	clr.l	(a2)+
	clr.l	(a2)+
	clr.l	(a2)+
	moveq	#15,d4
.px:	moveq	#15,d1
	sub.w	d4,d1
	add.w	d5,d1			; x, left to right
	moveq	#0,d2
	cmp.w	#160,d1
	bhs.s	.z
	move.b	(a0,d1.w),d2
.z:	lea	sm_pw,a2
	moveq	#5,d3
.pl:	lsr.b	#1,d2			; plane bit into X, then into its word
	roxl.w	(a2)+
	dbra	d3,.pl
	dbra	d4,.px
	lea	sm_pw,a2
	move.l	(a2)+,(a1)+
	move.l	(a2)+,(a1)+
	move.l	(a2)+,(a1)+
	add.w	#16,d5
	dbra	d6,.g0
	lea	160(a0),a0
	dbra	d7,.r0
	; 3. shifts 1-15 from shift 0: word k of a plane = (w[k-1] : w[k]) >> s
	moveq	#1,d7			; shift
.sh:	move.l	a6,a0			; shift 0
	move.l	a6,a1
	move.l	#SM_SHIFTB,d0
	mulu.l	d7,d0
	add.l	d0,a1
	move.w	#SM_ROWS-1,d6
.sr:	moveq	#5,d5			; plane
.sp:	moveq	#0,d1			; w[k-1]
	moveq	#0,d4			; k
.sk:	moveq	#0,d0
	move.w	d4,d2
	mulu.w	#12,d2
	add.w	d5,d2
	add.w	d5,d2
	move.w	(a0,d2.w),d0
	move.l	d1,d3
	swap	d3
	or.l	d0,d3
	lsr.l	d7,d3
	move.w	d3,(a1,d2.w)
	move.l	d0,d1
	addq.w	#1,d4
	cmp.w	#SM_GROUPS,d4
	blo.s	.sk
	dbra	d5,.sp
	lea	SM_ROWB(a0),a0
	lea	SM_ROWB(a1),a1
	dbra	d6,.sr
	addq.w	#1,d7
	cmp.w	#16,d7
	blo.s	.sh
	move.l	a6,sm_buf
.x:	movem.l	(sp)+,d0-d7/a0-a6
	rts

; sm_dbit: bit d3 of the word at a4 set.  Keeps the registers.
sm_dbit:
	move.l	d0,-(sp)
	move.w	(a4),d0
	bset	d3,d0
	move.w	d0,(a4)
	move.l	(sp)+,d0
	rts

; sm_tile: tile d0 (1-$24), attr d1 (palette $FC-$FE in the high byte, bit 0: h flip, bit 1:
; v flip) as Falcon indices at a1, d2 bytes per row.  All registers kept.
sm_tile:
	movem.l	d0-d7/a0-a3,-(sp)
	lea	sm_idx,a3
	move.w	d2,a2			; (row step)
	lea	sm_tiles,a0
	subq.w	#1,d0
	mulu.w	#128,d0
	add.l	d0,a0			; C1 (64 bytes), C2 (64)
	move.w	d1,d5
	lsr.w	#8,d5
	sub.w	#$FC,d5
	lsl.w	#4,d5			; palette * 16
	moveq	#0,d7			; y
.y:	move.w	d7,d6
	btst	#1,d1
	beq.s	.nv
	moveq	#15,d6
	sub.w	d7,d6
.nv:	add.w	d6,d6			; 2 bytes per row and half
	moveq	#0,d4			; x
.x:	move.w	d4,d3
	btst	#0,d1
	beq.s	.nh
	moveq	#15,d3
	sub.w	d4,d3
.nh:	moveq	#32,d0			; columns 0-7: bytes 32-63, 8-15: bytes 0-31
	cmp.w	#8,d3
	blo.s	.l
	moveq	#0,d0
	subq.w	#8,d3
.l:	add.w	d6,d0
	moveq	#0,d2			; bit x of the 4 planes (bit 0 = leftmost)
	btst	d3,(a0,d0.w)
	beq.s	.b1
	addq.w	#1,d2
.b1:	btst	d3,1(a0,d0.w)
	beq.s	.b2
	addq.w	#2,d2
.b2:	btst	d3,64(a0,d0.w)
	beq.s	.b3
	addq.w	#4,d2
.b3:	btst	d3,65(a0,d0.w)
	beq.s	.b4
	addq.w	#8,d2
.b4:	tst.w	d2
	beq.s	.t
	add.w	d5,d2
	move.b	(a3,d2.w),d2		; its entry
.t:	move.b	d2,(a1,d4.w)
	addq.w	#1,d4
	cmp.w	#16,d4
	blo.s	.x
	add.l	a2,a1
	addq.w	#1,d7
	cmp.w	#16,d7
	blo.s	.y
	movem.l	(sp)+,d0-d7/a0-a3
	rts

; sm_begin: the intro starts (from title_begin): its music ($21, $28D0), black screens.
sm_begin:
	movem.l	d0-d2/a0-a1,-(sp)
	move.w	#GS_SAMMY,game_state
	sf	blackout
	sf	pl_dead
	lea	sm_m,a0			; the original's work area: zero (as the MVS RAM there)
	move.w	#$500/4-1,d0
.c:	clr.l	(a0)+
	dbra	d0,.c
	lea	sm_shown,a0
	moveq	#SM_SHOWN/4-1,d0
.c2:	clr.l	(a0)+
	dbra	d0,.c2
	sf	sm_raster
	lea	screen_front,a1		; the three screens black
	moveq	#2,d2
.s:	move.l	(a1)+,a0
	move.w	#SCR_SIZE/16-1,d1
	moveq	#0,d0
.s2:	move.l	d0,(a0)+
	move.l	d0,(a0)+
	move.l	d0,(a0)+
	move.l	d0,(a0)+
	dbra	d1,.s2
	dbra	d2,.s
	move.l	buffer,a0		; the title's palette under the intro's colours
	add.l	#VP_TI_PAL,a0
	move.l	a0,pal_base
	lea	sm_lastpal,a0		; (the first palette made whatever the colours)
	moveq	#48/2-1,d0
.lp:	move.l	#-1,(a0)+
	dbra	d0,.lp
	bsr	sm_palette
	move.w	#$21,d0			; the attract's song ($28D0)
	bsr	snd_req
	movem.l	(sp)+,d0-d2/a0-a1
	rts

; sm_flow: one tick of the intro (intro_flow; d7 = original frames): a coin ends it (the start
; screen), its end gives the title.
sm_flow:
	tst.w	credits
	ifd	VP_GO_NPLANES
	bne	.end
	else
	bne	title_show
	endc
	movem.l	d0-d7/a0-a6,-(sp)
	lea	sm_m,a6
	moveq	#1,d6			; one original frame per tick (not d7: a double step
	bra.s	.in			;  of the waves, one tick in 5, showed as a jerk)
.f:
	ifd	SMFREEZE		; (test: the intro stops at frame SMFREEZE)
	cmp.w	#SMFREEZE,$412(a6)
	ifd	SMBENCH			; (and its drawing timed: 50 images)
	bhs	.bench
	else
	bhs.s	.in
	endc
	endc
	lea	$42C(a6),a0		; what the VBL sends to the video ($1C7E): palettes, sprites;
	lea	sm_shown,a1		;  then the frame's table ($11FE)
	moveq	#SM_SHOWN/4-1,d0
.c:	move.l	(a0)+,(a1)+
	dbra	d0,.c
	bsr	sm_seq
	beq.s	.over
.in:	dbra	d6,.f
	bsr	sm_palette
	movem.l	(sp)+,d0-d7/a0-a6
	rts
.over:	movem.l	(sp)+,d0-d7/a0-a6
	ifd	VP_GO_NPLANES		; (planes 4 and 5 drawn: cleared, the title draws 4)
.end:	bsr	go_clear45
	endc
	bra	title_show
	ifd	SMBENCH
.bench:	move.l	$4BA.w,d5
	moveq	#49,d4
.bd:	move.l	screen_back,a6
	bsr	sm_draw
	dbra	d4,.bd
	move.l	$4BA.w,d0
	sub.l	d5,d0
	move.l	d0,bench_ticks
	move.w	#1,quit
	movem.l	(sp)+,d0-d7/a0-a6
	rts
	endc

; sm_palette: pal_work = the title's palette, the intro's entries (sm_idx) = the colours sent
; ($42C, Neo Geo).
sm_palette:
	movem.l	d0-d3/a0-a2,-(sp)
	lea	sm_shown,a0		; (the same colours: nothing to do)
	lea	sm_lastpal,a1
	moveq	#48/2-1,d0
.s:	cmpm.l	(a0)+,(a1)+
	dbne	d0,.s
	beq	.x
	lea	sm_shown,a0
	lea	sm_lastpal,a1
	moveq	#48/2-1,d0
.s2:	move.l	(a0)+,(a1)+
	dbra	d0,.s2
	move.l	pal_base,a0
	lea	pal_work,a1
	move.w	#256-1,d0
.c:	move.l	(a0)+,(a1)+
	dbra	d0,.c
	lea	sm_shown+2,a0
	lea	sm_dac,a2
	moveq	#1,d3			; k
.k:	move.w	(a0)+,d0
	lea	sm_idx,a1
	moveq	#0,d1
	move.b	(a1,d3.w),d1
	beq	.nk
	lea	pal_work,a1
	lea	(a1,d1.w*4),a1		; D R0 G0 B0 R4-1 G4-1 B4-1 -> RRRRRRxx GGGGGGxx 0 BBBBBBxx
	move.w	d0,d1			; red
	lsr.w	#7,d1
	and.w	#$1E,d1
	btst	#14,d0
	beq.s	.r
	addq.w	#1,d1
.r:	move.b	(a2,d1.w),d2
	lsl.l	#8,d2
	move.w	d0,d1			; green
	lsr.w	#3,d1
	and.w	#$1E,d1
	btst	#13,d0
	beq.s	.g
	addq.w	#1,d1
.g:	move.b	(a2,d1.w),d2
	lsl.l	#8,d2
	lsl.l	#8,d2
	move.w	d0,d1			; blue
	add.w	d1,d1
	and.w	#$1E,d1
	btst	#12,d0
	beq.s	.b
	addq.w	#1,d1
.b:	move.b	(a2,d1.w),d2
	move.l	d2,(a1)
.nk:	addq.w	#1,d3
	cmp.w	#48,d3
	blo	.k
	st	pal_new
	move.w	#16,fade_level
.x:	movem.l	(sp)+,d0-d3/a0-a2
	rts

; --------------------------------------------------------------------------
; The original's logic, a6 = sm_m (its a6 = $10A000); its addresses in the comments.
; --------------------------------------------------------------------------

; sm_seq ($11FE): one frame.  -> d0 = 0 (Z): the intro is over.
sm_seq:
	addq.w	#1,$412(a6)
	cmp.w	#SM_FRAMES,$412(a6)
	bhs.s	.over
	tst.w	$406(a6)		; (state word: frames to wait, state)
	beq.s	.init
	subq.b	#1,$406(a6)
	bne.s	.ok
	move.w	$406(a6),d0
	beq.s	.init
	cmp.w	#1,d0
	beq.s	.main
	bsr	sm_137c			; state 2 ($136C): the letters and the dots shine
	bsr	sm_1428
	move.w	#$0202,$406(a6)
	bra.s	.ok
.init:	bsr	sm_init
.main:	bsr	sm_main
.ok:	moveq	#1,d0
	rts
.over:	moveq	#0,d0
	rts

; sm_init ($1242, $1874): the sprites' x, y and shrink; the line interrupts on.
sm_init:
	movem.l	d0/a0-a1,-(sp)
	move.b	#$60,$400(a6)		; halves 96 px apart
	move.b	#$E0,$403(a6)		; wave amplitude
	lea	sm_rom+SMR+$18BA,a0	; shrink ($48C), y ($4A8), x ($4C4) of the 14 sprites
	lea	$48C(a6),a1
	moveq	#42-1,d0
.c:	move.w	(a0)+,(a1)+
	dbra	d0,.c
	st	sm_raster
	movem.l	(sp)+,d0/a0-a1
	rts

; sm_main ($1270): the table of the 128 lines (8 bytes each from a6: x, VRAM address, timer)
sm_main:
	movem.l	d0-d7/a0-a4,-(sp)
	bsr	sm_174e
	lea	$400(a6),a1
	lea	$4C4(a6),a2		; x of sprite 1 (the logo)
	lea	$4A8(a6),a3		; its y
	lea	sm_rom+SMR+$1B7C,a4	; sine
	moveq	#0,d0			; the timer to the next frame ($40A)
	move.w	(a3),d0
	neg.w	d0
	sub.w	#$880,d0
	lsr.w	#7,d0
	mulu.w	#$180,d0
	add.l	#$3A80,d0
	swap	d0
	move.l	d0,$40A(a6)
	clr.b	1(a1)
	clr.b	2(a1)
	move.b	4(a1),d5		; phase
	move.w	(a3),d4
	move.l	a6,a0
	moveq	#64-1,d6
.l:	move.w	(a2),d3			; even line: + a1.0, phase + 4
	moveq	#0,d0
	move.b	(a1),d0
	lsl.w	#7,d0
	add.w	d0,(a2)
	addq.b	#4,4(a1)
	bsr	sm_1ace
	move.w	(a2),(a0)+
	move.w	#$8401,(a0)+
	move.l	#$01800000,(a0)+
	move.w	d3,(a2)
	moveq	#0,d0			; odd line: - a1.0, phase + $84 (then - $80)
	move.b	(a1),d0
	lsl.w	#7,d0
	sub.w	d0,(a2)
	add.b	#$84,4(a1)
	bsr	sm_1ace
	sub.b	#$80,4(a1)
	move.w	(a2),(a0)+
	move.w	#$8401,(a0)+
	move.l	#$01800000,(a0)+
	move.w	d3,(a2)
	dbra	d6,.l
	move.l	$40A(a6),-$C(a0)
	move.l	$40A(a6),-4(a0)
	move.w	d4,(a3)
	add.b	#9,d5
	move.b	d5,4(a1)
	btst	#0,$413(a6)		; every other frame: smaller wave, closer halves
	bne.s	.dots
	subq.b	#1,3(a1)
	tst.b	(a1)
	beq.s	.l1356
	addq.b	#1,(a1)
	bcc.s	.dots
	move.w	#$2800,$4C4(a6)		; met: the logo at x 80
.l1356:	tst.b	3(a1)
	bne.s	.dots
	sf	sm_raster		; ($135C: the line interrupts off) state 2
	clr.w	$40E(a6)
	clr.w	$410(a6)
	bsr	sm_137c
	bsr	sm_1428
	move.w	#$0202,$406(a6)
	bra.s	.x
.dots:	bsr	sm_159a
	move.w	#$0101,$406(a6)
.x:	movem.l	(sp)+,d0-d7/a0-a4
	rts

; sm_1ace: (a2) += sine(a1.4) x a1.3 / 256 px (a1.1: the fraction).  Uses d0-d1.
sm_1ace:
	moveq	#0,d1
	move.b	4(a1),d1
	move.b	(a4,d1.w),d0
	ext.w	d0
	moveq	#0,d1
	move.b	3(a1),d1
	mulu.w	d1,d0
	ext.l	d0
	moveq	#0,d1
	move.w	(a2),d1
	add.l	d1,d1
	move.b	1(a1),d1
	add.l	d1,d0
	move.b	d0,1(a1)
	lsr.l	#1,d0
	and.w	#$FF80,d0
	move.w	d0,(a2)
	rts

; sm_174e: the 48 colours fade in (frames 0-127): channel = target ($17C4) x t / 128 ($14DA).
sm_174e:
	move.w	$412(a6),d3
	cmp.w	#$80,d3
	bhs.s	.x
	lsr.w	#2,d3
	lea	sm_rom+SMR+$17C4,a1
	lea	$42C(a6),a2
	moveq	#48-1,d7
.c:	moveq	#0,d1
	lea	sm_rom+SMR+$14DA,a0
	moveq	#2,d6
.ch:	moveq	#0,d2
	move.b	(a1)+,d2
	lsl.w	#3,d2
	mulu.w	d3,d2
	lsr.w	#8,d2
	add.w	d2,d2
	or.w	(a0,d2.w),d1
	lea	$40(a0),a0
	dbra	d6,.ch
	move.w	d1,(a2)+
	dbra	d7,.c
.x:	rts

; sm_159a: the 4 dots ($15B4, $160E, $1668, $16C2): grow, spiral, then their places
sm_159a:
	movem.l	d0-d7/a0-a5,-(sp)
	lea	sm_dotp,a5
	moveq	#0,d7			; 2 x dot
.k:	move.w	(a5)+,d0
	lea	(a6,d0.w),a1		; its variables
	move.w	(a5)+,d4		; first phase
	move.w	(a5)+,d5		; place: x, y
	move.w	(a5)+,d6
	lea	$4D8(a6),a2		; x (sprites 11-14)
	add.w	d7,a2
	lea	$4BC(a6),a3		; y
	add.w	d7,a3
	tst.w	4(a1)
	bne.s	.run
	move.w	#1,4(a1)
	move.b	#1,2(a1)
	move.b	d4,3(a1)
	bra.s	.next
.run:	bsr	sm_171c
	lea	$4A0(a6),a0		; shrink
	add.w	d7,a0
	cmp.w	(a0),d1
	beq.s	.same
	sub.w	#$80,(a2)
	add.w	#$80,(a3)
	move.w	d1,(a0)
.same:	addq.w	#1,4(a1)
	cmp.w	#$1A7,4(a1)
	blo.s	.orb
	move.w	#$1A7,4(a1)
	move.w	d5,(a2)
	move.w	d6,(a3)
	bra.s	.next
.orb:	bsr	sm_1b00
	subq.b	#4,3(a1)
	moveq	#$3F,d0
	and.b	3(a1),d0
	bne.s	.next
	addq.b	#8,2(a1)
.next:	addq.w	#2,d7
	cmp.w	#8,d7
	blo.s	.k
	movem.l	(sp)+,d0-d7/a0-a5
	rts

; sm_171c: d1 = the shrink of a dot from its frame count (a1+4).  Uses d0.
sm_171c:
	move.w	4(a1),d0
	and.w	#$1E0,d0
	lsl.w	#3,d0
	add.w	#$200,d0
	move.w	d0,d1
	lsr.w	#4,d1
	add.w	#$F,d1
	or.w	d0,d1
	rts

; sm_1b00: a dot moves: x += sine(a1.3) x a1.2 / 16, y += cosine (a1.0, a1.1: fractions).
sm_1b00:
	tst.b	2(a1)
	beq.s	.x
	lea	sm_rom+SMR+$1B7C,a4
	moveq	#0,d1
	move.b	3(a1),d1
	move.b	(a4,d1.w),d0
	ext.w	d0
	moveq	#0,d1
	move.b	2(a1),d1
	mulu.w	d1,d0
	ext.l	d0
	lsr.l	#4,d0
	ext.l	d0
	moveq	#0,d1
	move.w	(a2),d1
	add.l	d1,d1
	move.b	(a1),d1
	add.l	d1,d0
	move.b	d0,(a1)
	lsr.l	#1,d0
	and.w	#$FF80,d0
	move.w	d0,(a2)
	moveq	#0,d1
	move.b	3(a1),d1
	add.b	#$40,d1
	move.b	(a4,d1.w),d0
	ext.w	d0
	moveq	#0,d1
	move.b	2(a1),d1
	mulu.w	d1,d0
	ext.l	d0
	lsr.l	#4,d0
	ext.l	d0
	moveq	#0,d1
	move.w	(a3),d1
	add.l	d1,d1
	move.b	1(a1),d1
	add.l	d1,d0
	move.b	d0,1(a1)
	lsr.l	#1,d0
	and.w	#$FF80,d0
	and.w	#$7F,(a3)
	or.w	d0,(a3)
.x:	rts

; sm_137c: the letters' colours ($46E: 4 x 3) step to their targets ($1856) along $1410
sm_137c:
	movem.l	d0-d4/a0-a2,-(sp)
	lea	sm_rom+SMR+$1410,a0
	lea	sm_rom+SMR+$1856,a1
	lea	$46E(a6),a2
	move.w	$40E(a6),d1
	addq.w	#2,$40E(a6)
	moveq	#0,d3			; 8 x block
.blk:	cmp.w	d3,d1
	blo.s	.x
	move.w	d1,d2
	sub.w	d3,d2
	moveq	#2,d0
.c:	move.w	(a1)+,d4
	cmp.w	(a2),d4
	beq.s	.s
	move.w	(a0,d2.w),(a2)
.s:	addq.l	#2,a2
	dbra	d0,.c
	addq.w	#8,d3
	cmp.w	#32,d3
	blo.s	.blk
.x:	movem.l	(sp)+,d0-d4/a0-a2
	rts

; sm_1428: the dots' colours ($44E: 6) brighten per channel ($14B6 start, $14C8 frames)
sm_1428:
	movem.l	d0-d5/a0-a4,-(sp)
	lea	sm_rom+SMR+$14B6,a0
	lea	sm_rom+SMR+$14C8,a1
	lea	$44E(a6),a2
	move.w	$410(a6),d0
	addq.w	#1,$410(a6)
	moveq	#5,d3
.c:	lea	sm_rom+SMR+$14DA,a3
	lea	sm_masks,a4
	moveq	#0,d2
	moveq	#2,d5
.ch:	moveq	#0,d1
	move.b	(a0)+,d1
	cmp.b	(a1)+,d0
	bcs.s	.ramp
	move.w	(a2),d1			; done: the channel as it is
	and.w	(a4),d1
	or.w	d1,d2
	bra.s	.nx
.ramp:	sub.w	d0,d1
	add.w	d1,d1
	or.w	(a3,d1.w),d2
.nx:	lea	$40(a3),a3
	addq.l	#2,a4
	dbra	d5,.ch
	tst.w	d2
	beq.s	.z
	move.w	d2,(a2)
.z:	addq.l	#2,a2
	dbra	d3,.c
	movem.l	(sp)+,d0-d5/a0-a4
	rts

; --------------------------------------------------------------------------
; sm_draw: the intro on the screen a6 (from sm_shown and the line table of sm_m)
; --------------------------------------------------------------------------
sm_draw:
	movem.l	d0-d7/a0-a5,-(sp)
	move.l	sm_buf,a5
	lea	sm_m,a4
	move.w	sm_shown+$4A8-$42C,d6	; logo top: (496 - y) & 511, Falcon line
	lsr.w	#7,d6
	neg.w	d6
	add.w	#496,d6
	and.w	#511,d6
	sub.w	#SM_YOFS,d6
	move.l	a6,a1
	add.l	#SM_Y0*LINE_BYTES,a1
	move.w	#SM_Y0,d7		; line
.row:	move.w	d7,d5
	sub.w	d6,d5			; logo row
	cmp.w	#SM_ROWS,d5
	bhs	.empty
	move.w	sm_shown+$4C4-$42C,d0	; x: the one sent, or the line's entry
	tst.b	sm_raster
	beq.s	.x0
	move.w	d5,d0
	addq.w	#SM_LEAD,d0
	cmp.w	#127,d0
	bls.s	.e
	moveq	#127,d0
.e:	move.w	(a4,d0.w*8),d0
.x0:	lsr.w	#7,d0			; 9 bits
	cmp.w	#320,d0
	blo.s	.xp
	sub.w	#512,d0
.xp:	moveq	#15,d1
	and.w	d0,d1			; shift
	asr.w	#4,d0			; first group (may be < 0)
	move.l	a5,a0
	mulu.w	#SM_SHIFTB/16,d1	; (SM_SHIFTB / 16 x 16)
	lsl.l	#4,d1
	add.l	d1,a0
	move.w	d5,d1
	mulu.w	#SM_ROWB,d1
	add.l	d1,a0			; its row
	moveq	#0,d1
	moveq	#20,d3			; screen groups left
	moveq	#SM_GROUPS,d2		; logo groups
	tst.w	d0
	bmi.s	.left
	beq.s	.copy
	move.w	d0,d4			; black groups on the left
	cmp.w	d3,d4
	bls.s	.l1
	move.w	d3,d4
.l1:	sub.w	d4,d3
	subq.w	#1,d4
.lz:	move.l	d1,(a1)+
	move.l	d1,(a1)+
	move.l	d1,(a1)+
	addq.l	#4,a1
	dbra	d4,.lz
	bra.s	.copy
.left:	add.w	d0,d2			; logo groups cut on the left
	ble.s	.tail
	move.w	d0,d4
	neg.w	d4
	mulu.w	#12,d4
	add.l	d4,a0
.copy:	cmp.w	d3,d2
	bls.s	.c1
	move.w	d3,d2
.c1:	sub.w	d2,d3
	subq.w	#1,d2
	bmi.s	.tail
.cl:	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	addq.l	#4,a1
	dbra	d2,.cl
.tail:	subq.w	#1,d3			; black groups on the right
	bmi.s	.nrow
.tz:	move.l	d1,(a1)+
	move.l	d1,(a1)+
	move.l	d1,(a1)+
	addq.l	#4,a1
	dbra	d3,.tz
	bra.s	.nrow
.empty:	moveq	#0,d1
	moveq	#19,d4
.ez:	move.l	d1,(a1)+
	move.l	d1,(a1)+
	move.l	d1,(a1)+
	addq.l	#4,a1
	dbra	d4,.ez
.nrow:	addq.w	#1,d7
	cmp.w	#SM_Y1,d7
	blo	.row
	; the 4 dots
	moveq	#0,d7
.dot:	bsr	sm_dot
	addq.w	#1,d7
	cmp.w	#4,d7
	blo.s	.dot
	; HUD band black, CREDIT nn (the MVS BIOS)
	move.l	a6,a1
	add.l	#PLAY_H*LINE_BYTES,a1
	moveq	#0,d1
	move.w	#(SCR_H-PLAY_H)*20-1,d7
.b:	move.l	d1,(a1)+
	move.l	d1,(a1)+
	move.l	d1,(a1)+
	ifd	VP_HUD_RASTER		; (4 planes: plane 6 too, the game's band set it)
	move.l	d1,(a1)+
	else
	addq.l	#4,a1
	endc
	dbra	d7,.b
	move.l	hud_glyph_tab,-(sp)	; (the title's glyphs)
	move.l	buffer,a0
	add.l	#VP_TI_GLYPHS,a0
	move.l	a0,hud_glyph_tab
	move.w	#HUD_ROW2,d2
	moveq	#HUD_CREDIT_COL,d0
	moveq	#TG_CR0,d1
	moveq	#4,d3
.cr:	bsr	hud_glyph
	addq.w	#1,d0
	addq.w	#1,d1
	dbra	d3,.cr
	moveq	#0,d4
	move.w	credits,d4
	divu	#10,d4
	moveq	#TG_C0,d1
	add.w	d4,d1
	moveq	#HUD_CREDIT_COL+7,d0
	bsr	hud_glyph
	swap	d4
	moveq	#TG_C0,d1
	add.w	d4,d1
	addq.w	#1,d0
	bsr	hud_glyph
	move.l	(sp)+,hud_glyph_tab
	movem.l	(sp)+,d0-d7/a0-a5
	rts

; sm_dot: dot d7 (sprite 11 + d7) on the screen a6: its image for the shrink h (h + 1 rows of
; mask and 6 planes, sm_dotspr), shifted to x.  Uses d0-d6, a0-a3.
sm_dot:
	movem.l	d7,-(sp)
	lea	sm_shown,a0
	move.w	d7,d0
	add.w	d0,d0
	move.w	$4A0-$42C(a0,d0.w),d6	; shrink: h in bits 8-11
	lsr.w	#8,d6
	and.w	#15,d6
	move.w	$4D8-$42C(a0,d0.w),d3	; x
	lsr.w	#7,d3
	cmp.w	#320,d3
	blo.s	.xp
	sub.w	#512,d3
.xp:	move.w	$4BC-$42C(a0,d0.w),d4	; y
	lsr.w	#7,d4
	neg.w	d4
	add.w	#496,d4
	and.w	#511,d4
	sub.w	#SM_YOFS,d4
	lea	sm_dotspr,a2
	move.w	d7,d0
	lsl.w	#4,d0
	add.w	d6,d0
	mulu.w	#16*14,d0
	add.l	d0,a2			; its image
	moveq	#15,d5
	and.w	d3,d5			; shift
	asr.w	#4,d3
	lsl.w	#4,d3			; group offset
	tst.w	d3
	bmi.s	.x
	cmp.w	#19*16,d3		; (the dots stay inside: x 82-236)
	bhi.s	.x
.r:	cmp.w	#PLAY_H,d4
	bhs.s	.skip
	move.w	d4,d0
	mulu.w	#LINE_BYTES,d0
	move.l	a6,a3
	add.l	d0,a3
	add.w	d3,a3
	moveq	#0,d0			; mask: high word for the group, low for the next
	move.w	(a2)+,d0
	swap	d0
	lsr.l	d5,d0
	not.l	d0
	swap	d0
	moveq	#5,d7
.pl:	moveq	#0,d1
	move.w	(a2)+,d1
	swap	d1
	lsr.l	d5,d1
	swap	d1
	move.w	(a3),d2
	and.w	d0,d2
	or.w	d1,d2
	move.w	d2,(a3)
	swap	d0
	swap	d1
	move.w	16(a3),d2
	and.w	d0,d2
	or.w	d1,d2
	move.w	d2,16(a3)
	swap	d0
	addq.l	#2,a3
	dbra	d7,.pl
	bra.s	.n
.skip:	lea	14(a2),a2
.n:	addq.w	#1,d4
	dbra	d6,.r
.x:	movem.l	(sp)+,d7
	rts

sm_dotp:	dc.w	$414,$08,$3000,$B401	; the dots: variables, first phase, place x, y
		dc.w	$41A,$A8,$6800,$B401	;  ($15B4, $160E, $1668, $16C2)
		dc.w	$420,$88,$6800,$D401
		dc.w	$426,$28,$3000,$D401
sm_masks:	dc.w	$4F00,$20F0,$100F	; a colour's channels (red, green, blue with their bit 0)
sm_zoom:	dc.w	$0080,$0880,$0888,$2888,$288A,$2A8A,$2AAA,$AAAA	; Neo Geo shrink: pixels
		dc.w	$AAEA,$BAEA,$BAEB,$BBEB,$BBEF,$FBEF,$FBFF,$FFFF	;  kept of 16 (MAME)
sm_glyphs:	dc.w	TG_CR0,TG_CR0+1,TG_CR0+2,TG_CR0+3,TG_CR0+4	; CREDIT nn: their colours kept
		dc.w	TG_C0,TG_C0+1,TG_C0+2,TG_C0+3,TG_C0+4,TG_C0+5,TG_C0+6,TG_C0+7,TG_C0+8,TG_C0+9,-1
sm_dac:		dc.b	0,8,12,20,28,36,44,52,64,72,76,84,92,100,108,116	; 5 bits -> 8 (the
		dc.b	136,144,152,160,168,176,180,188,200,208,216,224,232,240,244,252 ;  resistors)

	else
sm_build:	clr.l	sm_buf		; (sm_buf 0: title_begin never starts the intro)
	rts
sm_begin:
sm_flow:
sm_draw:	rts
	endc

	section	bss
SM_SHOWN	equ	$4E0-$42C	; palettes, shrink, y, x: as sent at the VBL
sm_m:		ds.b	$500		; the original's work area (a6 = $10A000)
sm_shown:	ds.b	SM_SHOWN
sm_buf:		ds.l	1		; the pre-shifted logo (0: no intro)
sm_pw:		ds.w	6
sm_used:	ds.b	64		; palette entries of the CREDIT glyphs
sm_idx:		ds.b	48		; entry of Neo Geo colour k ($FC + k / 16; 0: transparent)
sm_dotpix:	ds.b	4*256		; the dots' tiles
sm_dotspr:	ds.b	4*16*16*14	; the dots shrunk (sm_build)
sm_lastpal:	ds.w	48		; the colours of the last palette made
sm_raster:	ds.b	1		; the line table in use
sm_cycle:	ds.b	1		; attract cycles: the intro when 0 ($100092)
	even
	section	text
