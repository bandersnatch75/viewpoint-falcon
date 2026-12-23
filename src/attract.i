; attract.i - the demos of the attract ($2970): after the title, stages 1, 2 and 3 in turn, flown by
; the controls recorded in the original (demo_rom: its $16000-$1640F, from VP.DAT), the title's logo
; and texts over the game.  Then a fade, TOP RANKING, the next cycle.  docs/intro.md.
;
; The game itself runs (GS_FLYIN, GS_PLAY), with demo_on set:
; - the controls: one byte per original frame (demo_in: those of the tick, read by demo_flow), not the
;   player's; a credit leaves the demo;
; - no score, no READY, no stage music; the ship destroyed (stage 2's demo, at its frame 818): the
;   scroll goes on without it to the end.

TI_DEMO		equ	300		; the title, then the demo (frames, $2946)
DM_OUT		equ	15		; black between the title and the demo
DM_IN		equ	8		; the demo's first frames black, then 8 to fade in
DM_FADE		equ	19		; fade out ($4828: $12 + 1 frames), then black ($2AC2)
DM_BLACK	equ	60
DM_LOAD		equ	DM_FADE+15	; (black on the screens: stage 1 loaded again)
DM_ADDR		equ	$16000		; address of demo_rom in the original
DM_LENGTHS	equ	$16022-DM_ADDR
DM_STREAMS	equ	$16004-DM_ADDR
DM_MAXF		equ	8		; original frames of a tick at most

LOGO_COL	equ	3		; the logo: fix columns 3-37, rows 9-12
LOGO_Y		equ	9*8-VP_Y_CROP
LOGO_GROUPS	equ	(LOGO_COL+LOGO_COLS+1)/2-LOGO_COL/2
LG_GROUP	equ	2+2*VP_NPLANES	; a group of 16 pixels: mask, planes
LG_LINE		equ	LOGO_GROUPS*LG_GROUP

	section	text

; demo_begin: the demo of the cycle sm_cycle (= $100092).  Preserves all registers.
demo_begin:
	movem.l	d0-d7/a0-a6,-(sp)
	ifd	DEMOLOG
	move.l	$4ba.w,$3e0.w		; (the pause before the demo: $3e4, ticks of 5 ms)
	endc
	moveq	#0,d1
	move.b	sm_cycle,d1
	add.w	d1,d1
	lea	demo_rom+DM_LENGTHS,a0
	move.w	(a0,d1.w),demo_len
	lea	demo_stages,a0
	moveq	#0,d0
	move.b	(a0,d1.w),d0
	moveq	#0,d2
	move.b	1(a0,d1.w),d2
	move.w	d2,rs_point
	add.w	d1,d1
	lea	demo_rom+DM_STREAMS,a0
	move.l	(a0,d1.w),d1		; its controls
	sub.l	#DM_ADDR,d1
	lea	demo_rom,a0
	add.l	d1,a0
	move.l	a0,demo_ptr
	move.w	#1,demo_p1		; (count 1: the first words at the first frame)
	move.w	#1,demo_p2
	clr.w	demo_time
	cmp.w	stage_num,d0
	beq.s	.l
	bsr	stage_load
.l:	bsr	area1_set		; its floor, palette and glyphs
	move.w	#-1,fade_level		; (black: demo_flow fades it in)
	moveq	#0,d0
	bsr	fade_to
	bsr	weapons_start
	move.w	#INIT_LIVES+1,lives	; (3 spare ones shown: none taken at the start, $8868)
	clr.l	score
	clr.w	bonus_count
	move.w	rs_point,d0
	bsr	stage_restart
	bsr	weapons_clear
	move.w	#FLYIN_V0-FLYIN_DV,pl_v	; (its first frame: v = FLYIN_V0)
	clr.w	pl_u
	clr.w	tilt
	clr.b	ship_anim
	clr.w	invuln
	sf	blackout
	sf	pl_gone
	st	pl_dead			; (until it has flown in)
	st	demo_on
	sf	demo_black
	bsr	logo_build
	move.w	#GS_FLYIN,game_state
	move.w	#3,hud_dirty
	ifd	DEMOLOG
	move.l	$4ba.w,d0
	sub.l	$3e0.w,d0
	move.l	d0,$3e4.w
	endc
	movem.l	(sp)+,d0-d7/a0-a6
	rts

; demo_flow: one tick of the demo (game_flow): the controls of its frames.  -> Z clear: no game
; logic (the end, a credit).  Uses d0-d2/a0-a1.
demo_flow:
	move.w	ng_frames,d1
	add.w	d1,ti_frames		; (the texts go on blinking)
	move.w	demo_time,d0
	add.w	d1,demo_time
	sub.w	demo_len,d0
	bhs.s	.end
	tst.w	credits			; a coin: black, then the title's start screen
	bne.s	.coin
	move.w	demo_time,d0		; fade in
	sub.w	#DM_IN,d0
	bpl.s	.in0
	moveq	#0,d0
.in0:	add.w	d0,d0
	cmp.w	#16,d0
	bls.s	.in1
	moveq	#16,d0
.in1:	bsr	fade_to
	lea	demo_in,a1
	move.l	demo_ptr,a0
	move.w	d1,d2
	bra.s	.in
.n:	lea	demo_p1,a2		; the two players' words come from the same stream
	bsr	demo_read
	move.b	d0,(a1)+
	addq.l	#2,a2			; (demo_p2)
	bsr	demo_read		; (not shown: player 2 does not play)
.in:	dbra	d2,.n
	move.l	a0,demo_ptr
	moveq	#0,d0
	rts
.coin:	move.w	demo_len,d0		; (the end, its fade over)
	add.w	#DM_FADE,d0
	move.w	d0,demo_time
	moveq	#DM_FADE,d0
.end:	cmp.w	#DM_FADE,d0		; d0: frames since the end
	bhs.s	.black
	ifd	DEMOLOG
	bsr	demolog_write
	endc
	lsl.w	#4,d0
	ext.l	d0
	divu	#DM_FADE,d0
	neg.w	d0
	add.w	#16,d0
	bsr	fade_to
	bra.s	.frozen
.black:	st	blackout
	move.w	d0,d1
	moveq	#0,d0
	bsr	fade_to
	cmp.w	#DM_LOAD,d1
	blo.s	.frozen
	tst.b	demo_black
	bne.s	.loaded
	st	demo_black
	bsr	stage_first		; (a new game starts with stage 1)
	move.w	#3,hud_dirty		; (the band in its colours)
.loaded:	tst.w	credits
	bne.s	.title
	cmp.w	#DM_FADE+DM_BLACK,d1
	blo.s	.frozen
	sf	demo_on
	addq.b	#1,sm_cycle		; an attract cycle more ($2A84: $100092 + 1, modulo 3)
	cmp.b	#3,sm_cycle
	blo.s	.c
	sf	sm_cycle
.c:	bsr	rank_show
.frozen:	moveq	#1,d0
	rts
.title:	sf	demo_on
	bsr	title_begin
	bra.s	.frozen

; demo_read ($B676): a2 = the player's word (controls.b, frames left.b), a0 = the stream ->
; d0.b = the controls of this frame.
demo_read:
	subq.b	#1,1(a2)
	bne.s	.same
	move.w	(a0)+,(a2)
.same:	move.w	(a2),d0
	cmp.w	#$FF00,d0		; (the end)
	bhs.s	.none
	lsr.w	#8,d0
	rts
.none:	moveq	#0,d0
	rts

; demo_controls: the recorded controls of the frame d1.w of the tick -> d0.w (JOY_ bits: the
; directions as the Neo Geo's, A fires, B bombs; none before the ship is there).
demo_controls:
	moveq	#0,d0
	tst.b	pl_dead
	bne.s	.x
	move.l	a0,-(sp)
	lea	demo_in,a0
	move.b	(a0,d1.w),d1
	move.l	(sp)+,a0
	moveq	#$F,d0
	and.w	d1,d0
	btst	#4,d1
	beq.s	.na
	bset	#JOY_FIRE,d0
.na:	btst	#5,d1
	beq.s	.x
	bset	#JOY_BOMB,d0
.x:	rts

; demo_tilt: d3 as above for the frame ng_frames - 1 - d4 of the tick.  Uses d2/a1.
demo_tilt:
	movem.l	d0-d1,-(sp)
	move.w	ng_frames,d1
	subq.w	#1,d1
	sub.w	d4,d1
	bsr	demo_controls
	bsr	stick_index
	move.w	2(a1,d2.w),d3		; du: 1/16 px
	add.w	d3,d3
	add.w	d3,d3
	movem.l	(sp)+,d0-d1
	rts
; stick_index: controls d0 -> pl_stick(a1) + d2.w = dv, du ($95F2 / $9602)
stick_index:
	moveq	#$F,d2			; (JOY_UP, DOWN, LEFT, RIGHT: bits 0-3)
	and.w	d0,d2
	lea	pl_stick_idx,a1
	move.b	(a1,d2.w),d2
	ext.w	d2
	lea	pl_stick,a1
	rts

; logo_build: the logo in the stage's palette (overlay glyphs) as groups of 16 pixels.
logo_build:
	movem.l	d0-d5/a0-a3,-(sp)
	lea	logo_buf,a1
	move.w	#LG_LINE*LOGO_ROWS*8/2-1,d0
.c:	clr.w	(a1)+
	dbra	d0,.c
	lea	overlay_glyphs+OG_LOGO*OG_BYTES,a0
	lea	logo_buf,a3
	moveq	#LOGO_ROWS-1,d5
.row:	moveq	#LOGO_COL&1,d4		; byte of the line
.g:	move.w	d4,d0
	lsr.w	#1,d0
	mulu.w	#LG_GROUP,d0
	move.w	d4,d1
	and.w	#1,d1
	add.w	d1,d0
	lea	(a3,d0.w),a1
	moveq	#7,d3
.l:	move.l	a1,a2
	moveq	#VP_NPLANES,d2
.p:	move.b	(a0)+,(a2)
	addq.l	#2,a2
	dbra	d2,.p
	lea	LG_LINE(a1),a1
	dbra	d3,.l
	addq.w	#1,d4
	cmp.w	#(LOGO_COL&1)+LOGO_COLS,d4
	blo.s	.g
	lea	LG_LINE*8(a3),a3
	dbra	d5,.row
	movem.l	(sp)+,d0-d5/a0-a3
	rts

; draw_demo: the title over the game's picture (screen a6): the logo, (c) SAMMY, INSERT COIN /
; GAME OVER blinking.
draw_demo:
	movem.l	d0-d4/a0-a2,-(sp)
	lea	logo_buf,a0
	lea	LOGO_Y*LINE_BYTES+LOGO_COL/2*16(a6),a1
	moveq	#LOGO_ROWS*8-1,d4
.l:	moveq	#LOGO_GROUPS-1,d3
.g:	move.w	(a0)+,d1
	beq.s	.none
	move.w	d1,d0
	swap	d0
	move.w	d1,d0
	not.l	d0
FO	set	0
	rept	VP_NPLANES/2
	move.l	FO(a1),d1
	and.l	d0,d1
	or.l	(a0)+,d1
	move.l	d1,FO(a1)
FO	set	FO+4
	endr
	bra.s	.nx
.none:	lea	2*VP_NPLANES(a0),a0
.nx:	lea	16(a1),a1
	dbra	d3,.g
	lea	LINE_BYTES-LOGO_GROUPS*16(a1),a1
	dbra	d4,.l
	lea	ti_sammy,a2
	move.w	#TI_ROW_SAMMY,d2
	bsr.s	.text
	move.w	ti_frames,d4
	lsr.w	#5,d4			; (TI_BLINK = 32)
	and.w	#3,d4			; INSERT COIN, -, GAME OVER, -
	lea	ti_insert,a2
	beq.s	.m
	lea	ti_gameover,a2
	cmp.w	#2,d4
	bne.s	.x
.m:	move.w	#TI_ROW_MSG,d2
	bsr.s	.text
.x:	movem.l	(sp)+,d0-d4/a0-a2
	rts
.text:	moveq	#14,d0
.t:	move.b	(a2)+,d1
	ext.w	d1
	cmp.w	#-1,d1
	beq.s	.te
	cmp.w	#-2,d1
	beq.s	.ts
	add.w	#OG_TITLE,d1
	bsr	ov_glyph
.ts:	addq.w	#1,d0
	bra.s	.t
.te:	rts

	ifd	DEMOLOG			; (test: the demo's ship per tick, in DEMOn.LOG: frame, v, u,
demolog_tick:				;  camera, lateral, hits, objects; tools-py/demo_compare.py)
	movem.l	d0-d1/a0-a1,-(sp)
	tst.b	demo_on
	beq	.x
	tst.b	blackout
	bne	.x
	move.l	demolog_ptr,a0
	tst.l	demolog_ptr
	bne.s	.p
	lea	demolog_buf,a0
.p:	move.w	demo_time,(a0)+
	move.w	pl_v,(a0)+
	move.w	pl_u,(a0)+
	move.l	cam16,d0
	move.w	d0,(a0)+
	move.w	lat16,(a0)+
	move.w	demo_hits,(a0)+
	lea	enemy_data,a1		; the objects: kind (-1: none), v, u, hit points
	moveq	#ENEMY_MAX-1,d1
.o:	moveq	#-1,d0
	tst.w	E_ACT(a1)
	beq.s	.on
	move.w	E_KIND(a1),d0
.on:	move.w	d0,(a0)+
	move.w	E_V(a1),(a0)+
	move.w	E_U(a1),(a0)+
	move.w	E_HP(a1),(a0)+
	lea	ENEMY_ENTRY(a1),a1
	dbra	d1,.o
	lea	eshot_data,a1		; the enemy shots: v, u (-$8000: none), frame field
	moveq	#ESHOT_MAX-1,d1
.s:	move.l	#$80008000,d0
	tst.w	E_ACT(a1)
	beq.s	.sn
	move.w	E_V(a1),d0
	swap	d0
	move.w	E_U(a1),d0
.sn:	move.l	d0,(a0)+
	move.b	E_FIELD(a1),(a0)+
	move.b	E_KIND+1(a1),(a0)+
	lea	ENEMY_ENTRY(a1),a1
	dbra	d1,.s
	move.l	a0,demolog_ptr
.x:	movem.l	(sp)+,d0-d1/a0-a1
	rts
demolog_write:
	tst.l	demolog_ptr
	beq.s	.x
	movem.l	d0-d7/a0-a6,-(sp)
	move.b	sm_cycle,d0
	add.b	#'0',d0
	move.b	d0,demolog_name+4
	clr.w	-(sp)
	pea	demolog_name
	move.w	#$3C,-(sp)
	trap	#1
	addq.l	#8,sp
	move.w	d0,d7
	pea	demolog_buf
	move.l	demolog_ptr,d1
	sub.l	#demolog_buf,d1
	move.l	d1,-(sp)
	move.w	d7,-(sp)
	move.w	#$40,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d7,-(sp)
	move.w	#$3E,-(sp)
	trap	#1
	addq.l	#4,sp
	clr.l	demolog_ptr
	clr.w	demo_hits
	movem.l	(sp)+,d0-d7/a0-a6
.x:	rts
demolog_name:	dc.b	"DEMO0.LOG",0
	even
	endc

	section	bss
demo_ptr:	ds.l	1		; the next word of the stream
demo_p1:	ds.w	1		; controls.b, frames left.b of player 1, of player 2
demo_p2:	ds.w	1
demo_time:	ds.w	1		; original frames of the demo
demo_len:	ds.w	1
demo_hits:	ds.w	1		; hits of the ship (-DDEMOLOG)
demo_in:	ds.b	DM_MAXF		; the controls of the frames of the tick
logo_buf:	ds.b	LG_LINE*LOGO_ROWS*8
	ifd	DEMOLOG
demolog_ptr:	ds.l	1
demolog_buf:	ds.b	1700*(12+ENEMY_MAX*8+ESHOT_MAX*6)
	endc
demo_on:	ds.b	1		; a demo runs
demo_black:	ds.b	1		; its end: stage 1 is back
	even
	section	text
