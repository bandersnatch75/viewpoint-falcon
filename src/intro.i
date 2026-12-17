; intro.i - title screens and the launch level, as the original (docs/analysis.md,
; "Title screens", "Launch level"):
; - attract title ($2926): fix logo, the ship (graphic $20) turning, INSERT COIN /
;   GAME OVER blinking, (c) SAMMY 1992; with a credit, the start screen ($2AFE):
;   PUSH START BUTTON blinking, TIME 30..1 (the game starts by itself at 0);
; - the launch (stage 0, area 0, player states $24-$34): the ship in its sled on
;   the base, the floor accelerating, the ship boosting off, fade, then stage 1.

GS_TITLE	equ	6
GS_TSTART	equ	7
GS_LAUNCH	equ	8
GS_LAUNCHEND	equ	9		; black after the launch, then stage 1

TI_BLINK	equ	32		; blink period of the title texts ($126AC)
TI_TIME0	equ	30		; start screen countdown (MVS BIOS)
TI_TIME_FIRST	equ	82		; frames of the first count (MAME), then 60
TI_TIME_STEP	equ	60
TI_ROW_MSG	equ	15*8-VP_Y_CROP		; INSERT COIN / GAME OVER, PUSH
TI_ROW_START	equ	17*8-VP_Y_CROP		; START BUTTON
TI_ROW_TIME	equ	20*8-VP_Y_CROP		; TIME nn
TI_ROW_SAMMY	equ	21*8-VP_Y_CROP		; (c) SAMMY 1992
TI_SHIP_V	equ	2128		; ship anchor (160, 128) on the Neo Geo screen,
TI_SHIP_U	equ	432		; as v/u for draw_po

L_SHIP_V	equ	$900		; launch ($90B0, $8576 / $857E)
L_SHIP_U	equ	-$70
L_SLED_V	equ	$800
L_SHIP_FIELD	equ	$25		; frame 36 of graphic $01
L_SLED_FIELD	equ	$19		; frame 24
L_TIMER0	equ	100		; state $28: timer, engines at $44
L_IGNITE	equ	$44
L_TIMER2C	equ	$10		; state $2C: frames before the detach
L_POS_END	equ	$246		; scroll position: sled engines off, ship engines on
L_POS_MOVE	equ	$291		; then the sled falls behind, the ship drifts back
L_SLED_DV	equ	$D0
L_SHIP_DV	equ	8
L_SHIP_STOP	equ	$700
L_TRAIL_DV	equ	$90		; trail at ship v - $90
L_BOOST		equ	4		; state $30: v speed += 4 per frame
L_EXIT		equ	$1700
L_TIMER34	equ	36		; state $34: fade at $12, stage 1 at 0
L_FADE		equ	$12
L_SPEED_STEP	equ	$2000		; scroll speed (16.16 px per frame)
L_SPEED_MAX	equ	$100000
L_BLACK		equ	58		; black frames before READY (MAME 1761-1819)
L_FILL		equ	256		; cloud cells built, then copied (launch_fill)
L_FILL_STEP	equ	6		; per image

; title_begin: the attract (at the start, after a game over, after TOP RANKING): the MVS
; "demo sound" setting on ($488A: a6+$23 from the soft DIP; MAME's default); the Sammy intro
; first on one cycle in three ($28C0: when $100092 = 0; sammy.i), not with a credit.
title_begin:
	bsr	ikbd_resync		; (a joystick's event lost on the way here: ikbd.i)
	st	snd_enabled
	tst.w	credits
	bne.s	title_show
	tst.b	sm_cycle
	bne.s	title_show
	tst.l	sm_buf			; (no memory for it: the title)
	bne	sm_begin

; title_show: the attract title ($2926: silent, the intro played the song)
title_show:
	movem.l	d0/a0-a1,-(sp)
	move.w	#GS_TITLE,game_state
	sf	blackout
	sf	pl_dead
	move.l	buffer,a0
	add.l	#VP_TI_PAL,a0
	move.l	a0,pal_base
	move.w	#-1,fade_level
	moveq	#16,d0
	bsr	fade_to
	clr.w	ti_frames
	lea	ti_ship,a0
	bsr	po_clear
	move.b	#8,PO_ACT(a0)
	move.w	#TI_SHIP_V,PO_V(a0)
	move.w	#TI_SHIP_U,PO_U(a0)
	move.l	#VP_TI_SHIP,PO_SET(a0)
	lea	anim_title,a1
	bsr	anim_start
	movem.l	(sp)+,d0/a0-a1
	rts

; stage_music ($4848): d0.w = stage (0 launch, 1): the current music again
; (snd_music, the original's a6+$24), else the stage's one from the table
; ($20056).l of the ROM copy, made current.  Preserves all registers.
stage_music:
	movem.l	d0-d1/a0,-(sp)
	moveq	#0,d1
	move.b	snd_music,d1
	bne.s	.req
	move.l	vm_rombias,a0
	move.l	$20056(a0),d1
	add.l	vm_rombias,d1
	move.l	d1,a0
	move.b	(a0,d0.w),d1
	move.b	d1,snd_music
	and.w	#$FF,d1
.req:	move.w	d1,d0
	bsr	snd_req
	movem.l	(sp)+,d0-d1/a0
	rts

; intro_flow: one tick of the title screens / launch (d0 = controls, d7 =
; original frames of the tick).  Called by game_flow.  Uses d1-d7/a0-a3.
intro_flow:
	move.w	game_state,d1
	cmp.w	#GS_SAMMY,d1		; the Sammy intro (sammy.i)
	beq	sm_flow
	cmp.w	#GS_RANKING,d1		; TOP RANKING: a coin, the title again
	bne.s	.nrk
	tst.w	credits
	bne	title_begin
	bra	rank_flow
.nrk:	cmp.w	#GS_LAUNCH,d1
	beq	.launch
	cmp.w	#GS_LAUNCHEND,d1
	beq	.lend
	add.w	d7,ti_frames		; title, start screen: ship turning
	lea	ti_ship,a0
	move.w	d7,d6
	bra.s	.ain
.an:	bsr	anim_step
.ain:	dbra	d6,.an
	cmp.w	#GS_TSTART,game_state
	beq	.tstart
	cmp.w	#TI_DEMO,ti_frames	; the title a while, then a demo (attract.i)
	blo.s	.trk
	tst.w	credits
	bne.s	.trk
	moveq	#0,d0			; (black between their palettes; no demo
	bsr	fade_to			;  picture in the title's colours)
	cmp.w	#TI_DEMO+DM_OUT,ti_frames
	blo	.out
	bra	demo_begin
.trk:
	ifd	INTROTEST		; (test: a coin after 100 frames)
	cmp.w	#100,ti_frames
	blo.s	.nocoin
	tst.w	credits
	bne.s	.nocoin
	move.w	#1,credits
.nocoin:
	endc
	tst.w	credits			; a coin: the start screen
	beq	.out
	move.w	d0,-(sp)
	moveq	#16,d0			; (the title was going to a demo)
	bsr	fade_to
	move.w	(sp)+,d0
	move.w	#GS_TSTART,game_state
	move.w	#TI_TIME0,ti_count
	move.w	#TI_TIME_FIRST,ti_timer
	clr.w	ti_frames
	st	gf_arm
	st	snd_enabled		; the sound requests heard from now ($2B04: $23(a6))
	move.w	#$22,d0			; the start screen's music ($2B0C)
	bsr	snd_req
	bra	.out
.tstart:
	ifd	INTROTEST		; (test: START after 100 frames)
	cmp.w	#100,ti_frames
	bhs.s	.go
	endc
	bsr	start_pressed		; START (or fire): the game
	bne.s	.go
	moveq	#0,d1
	btst	#JOY_FIRE,d0
	sne	d1
	move.b	gf_arm,d2
	and.b	d1,d2
	not.b	d1
	move.b	d1,gf_arm
	tst.b	d2
	bne.s	.go
	sub.w	d7,ti_timer		; TIME: at 0 the game starts by itself
	bgt	.out
	add.w	#TI_TIME_STEP,ti_timer
	subq.w	#1,ti_count
	bgt	.out
.go:	tst.w	credits
	beq	.out
	subq.w	#1,credits
	bsr	launch_begin
	bra	.out
.launch:	move.w	d7,d6			; --- launch, per original frame ---
	bra.s	.lin
.lf:	bsr	launch_frame
	cmp.w	#GS_LAUNCH,game_state
	bne.s	.out
.lin:	dbra	d6,.lf
	bra.s	.out
.lend:	add.w	d7,gf_timer		; --- black, then stage 1 ---
	cmp.w	#L_BLACK,gf_timer
	blo.s	.out
	bsr	area1_set
	clr.w	rs_point
	sf	rs_dec
	bsr	restart_begin
.out:	rts

; launch_begin: a new game from the launch: area 0 (its palette, floor, HUD
; glyphs), the ship in its sled ($90B0)
launch_begin:
	movem.l	d0-d7/a0-a6,-(sp)
	bsr	weapons_start
	move.w	#INIT_LIVES,lives
	clr.l	score
	clr.w	bonus_count
	move.l	#EXTRA_LIFE_1,next_life
	moveq	#0,d0			; objects cleared (stage 1 waves ready)
	bsr	stage_restart
	move.l	buffer,d0		; area 0: clouds layer as the floor (half
	add.l	#VP_A0_FMAP,d0		; speed), the base drawn over it
	move.l	d0,floor_map_ptr
	move.l	buffer,d0
	add.l	#VP_A0_FTILES,d0
	move.l	d0,floor_tiles_ptr
	move.w	#VP_A0_COLS,floor_cols
	move.w	#VP_A0_LOOP,floor_loop
	move.w	#VP_A0_LOOPW-1,floor_loopm
	move.w	#1,floor_half
	clr.w	l_fill
	bsr	base_build
	move.l	#8,cam16		; scroll position 0.5 ($63C4)
	clr.w	ce8
	clr.w	lat16
	clr.w	lat_tick
	move.l	cam16,l_pcam
	move.l	buffer,a0
	add.l	#VP_A0_PAL,a0
	move.l	a0,pal_base
	move.w	#-1,fade_level
	moveq	#16,d0
	bsr	fade_to
	move.l	buffer,a0
	add.l	#VP_A0_HUD,a0
	move.l	a0,hud_glyph_tab
	move.w	#3,hud_dirty
	move.w	#GS_LAUNCH,game_state
	sf	blackout
	sf	pl_dead
	clr.w	l_vel
	lea	l_ship,a0		; ship and sled; the trail later
	bsr	po_clear
	move.b	#8,PO_ACT(a0)
	move.w	#L_SHIP_V,PO_V(a0)
	move.w	#L_SHIP_U,PO_U(a0)
	move.b	#L_SHIP_FIELD,PO_FIELD(a0)
	move.l	#VP_A0_S_LSHIP,PO_SET(a0)
	lea	l_sled,a0
	bsr	po_clear
	move.b	#8,PO_ACT(a0)
	move.w	#L_SLED_V,PO_V(a0)
	move.b	#L_SLED_FIELD,PO_FIELD(a0)
	move.l	#VP_A0_S_LSHIP,PO_SET(a0)
	lea	anim_lsled,a1
	move.l	a1,PO_ANIM(a0)
	move.w	#-1,PO_AIDX(a0)		; (first step: first frame of the script)
	move.b	#1,PO_SPEED(a0)
	lea	l_trail,a0
	bsr	po_clear
	bsr	launch_prev
	move.w	#$28,l_state
	move.w	#L_TIMER0,l_timer
	clr.l	l_speed
	sf	l_endset
	clr.b	snd_music		; the music of stage 0 ($3214), kept going on
	moveq	#0,d0			; into stage 1 ($25 bit 7)
	bsr	stage_music
	st	mus_keep
	movem.l	(sp)+,d0-d7/a0-a6
	rts

; area1_set: the floor of stage 1 (area 1) back, the game palette and glyphs
area1_set:
	movem.l	d0/a0,-(sp)
	bsr	stage_floor			; (floor_half, floor_static: its own)
	move.w	#FLOOR_BUDGET,floor_budget
	move.l	buffer,a0
	add.l	#VP_PAL,a0
	move.l	a0,pal_base
	move.w	fade_level,d0		; the palette made again from it, at the same level: the
	move.w	#-1,fade_level		;  pictures with the stage's glyphs (READY, HUD) are not
	bsr	fade_to			;  shown in the launch's colours
	move.l	#hud_glyphs,hud_glyph_tab
	movem.l	(sp)+,d0/a0
	rts

; launch_prev: the positions before a frame of the launch: the images show a point
; between them and the next ones (launch_lerp).
launch_prev:
	move.l	cam16,l_pcam
	move.w	l_ship+PO_V,l_pv
	move.w	l_sled+PO_V,l_pv+2
	move.w	l_trail+PO_V,l_pv+4
	rts

; launch_frame: one original frame of the launch ($918E, $91EA, $92EE, $936C)
launch_frame:
	movem.l	d0-d3/a0-a1,-(sp)
	bsr	launch_prev
	move.l	l_speed,d0		; scroll (16.16 px per frame -> 1/16 px)
	asr.l	#8,d0
	asr.l	#4,d0
	add.l	d0,cam16
	move.w	l_state,d0
	cmp.w	#$28,d0
	beq.s	.s28
	cmp.w	#$2C,d0
	beq	.s2c
	cmp.w	#$30,d0
	beq	.s30
	bra	.s34
.s28:	move.w	l_timer,d1		; waiting, the sled engines start at $44
	cmp.w	#L_IGNITE,d1
	bls.s	.s28b
	subq.w	#1,l_timer
	bra	.out
.s28b:	bne.s	.s28c
	move.w	#$D4,d0			; at $44: the sled engines ($919E)
	bsr	snd_req
.s28c:	tst.w	d1
	beq.s	.s28e
	subq.w	#1,l_timer
	lea	l_sled,a0
	bsr	anim_step
	bra	.out
.s28e:	move.w	#$2C,l_state
	move.w	#L_TIMER2C,l_timer
	move.w	#$C1,d0			; the launch ($91C8)
	bsr	snd_req
	bra	.out
.s2c:	lea	l_sled,a0		; the floor accelerates
	tst.b	PO_ACT(a0)
	beq.s	.s2ca
	bsr	anim_step
	bcc.s	.s2ca
	clr.b	PO_SPEED(a0)		; (its end: read once)
	bra.s	.s2cb
.s2ca:	move.l	cam16,d1
	asr.l	#4,d1
	cmp.l	#L_POS_END,d1
	blt.s	.s2cb
	tst.b	l_endset		; engines off (first frame >= $246)
	bne.s	.s2cs
	st	l_endset
	lea	l_sled,a0
	lea	anim_lsled_end,a1
	move.l	a1,PO_ANIM(a0)
	move.w	#-1,PO_AIDX(a0)
.s2cs:	lea	l_ship,a0		; the ship's engines
	tst.l	PO_ANIM(a0)
	bne.s	.s2ct
	lea	anim_lship,a1
	move.l	a1,PO_ANIM(a0)
	move.w	#-1,PO_AIDX(a0)
	move.b	#2,PO_SPEED(a0)
.s2ct:	bsr	anim_step
.s2cb:	move.l	cam16,d1
	asr.l	#4,d1
	cmp.l	#L_POS_MOVE,d1
	ble	.speed
	lea	l_sled,a0		; the sled falls behind
	tst.b	PO_ACT(a0)
	beq.s	.nosl
	sub.w	#L_SLED_DV,PO_V(a0)
	bpl.s	.nosl
	clr.b	PO_ACT(a0)
.nosl:	lea	l_ship,a0		; the ship drifts back, then boosts off
	cmp.w	#L_SHIP_STOP,PO_V(a0)
	ble.s	.stop
	subq.w	#L_SHIP_DV,PO_V(a0)
	bra.s	.speed
.stop:	tst.w	l_timer
	beq.s	.detach
	subq.w	#1,l_timer
	bra.s	.speed
.detach:	lea	l_trail,a0
	bsr	po_clear
	move.b	#8,PO_ACT(a0)
	move.l	#VP_A0_S_LTRAIL,PO_SET(a0)
	lea	anim_ltrail,a1
	bsr	anim_start
	move.b	#2,PO_SPEED(a0)
	move.w	#$30,l_state
	move.w	#$D9,d0			; the boost ($92B0)
	bsr	snd_req
	bra.s	.s30
.speed:	cmp.l	#L_SPEED_MAX,l_speed	; ($92D8)
	bhs	.out
	add.l	#L_SPEED_STEP,l_speed
	bra	.out
.s30:	lea	l_ship,a0		; boost
	addq.w	#L_BOOST,l_vel
	move.w	PO_V(a0),d1
	add.w	l_vel,d1
	cmp.w	#L_EXIT,d1
	blt.s	.s30m
	clr.b	PO_ACT(a0)
	clr.b	l_trail+PO_ACT
	move.w	#$34,l_state
	move.w	#L_TIMER34,l_timer
	bra.s	.s34
.s30m:	move.w	d1,PO_V(a0)
	move.w	PO_U(a0),d2
	lea	l_trail,a0
	bsr	anim_step
	move.w	l_ship+PO_V,d1		; (anim_step changes d1) trail v = ship v - $90
	sub.w	#L_TRAIL_DV,d1
	tst.w	l_pv+4			; (its first frame: no motion to show)
	bne.s	.s30p
	move.w	d1,l_pv+4
.s30p:	move.w	d1,PO_V(a0)
	move.w	d2,PO_U(a0)
	bra.s	.out
.s34:	move.w	l_timer,d1		; fade, then the end
	beq.s	.out
	subq.w	#1,d1
	move.w	d1,l_timer
	beq.s	.end
	moveq	#16,d0			; ($20B6 effect 4: 8 steps, 4 frames after
	sub.w	#7,d1			; the call at $12)
	bmi.s	.f0
	cmp.w	#7,d1
	bhi.s	.out
	add.w	d1,d1
	move.w	d1,d0
	bsr	fade_to
	bra.s	.out
.f0:	moveq	#0,d0
	bsr	fade_to
	bra.s	.out
.end:	move.w	#GS_LAUNCHEND,game_state	; black (HUD shown), then stage 1
	clr.w	gf_timer
	st	blackout
	moveq	#16,d0
	bsr	fade_to
.out:	movem.l	(sp)+,d0-d3/a0-a1
	rts

; draw_title: title / start screen on the screen a6
draw_title:
	movem.l	d0-d7/a0-a5,-(sp)
	move.l	buffer,a0		; logo on black (play area)
	add.l	#VP_TI_BG,a0
	move.l	a6,a1
	move.w	#PLAY_H*20-1,d7
.g:	GROUP_CPY	a0,a1
	dbra	d7,.g
	moveq	#0,d1			; band black
	move.w	#(SCR_H-PLAY_H)*20-1,d7
	ifd	VP_HUD_RASTER		; (4 planes: plane 6 too, the game's band set it)
.b:	move.l	d1,(a1)+
	move.l	d1,(a1)+
	move.l	d1,(a1)+
	move.l	d1,(a1)+
	else
.b:	GROUP_CLR	d1,a1
	endc
	dbra	d7,.b
	move.l	buffer,a5		; the ship
	add.l	#VP_TI_BANK,a5
	lea	ti_ship,a4
	moveq	#0,d6
	bsr	draw_po
	move.l	hud_glyph_tab,-(sp)	; texts: title glyphs
	move.l	buffer,a0
	add.l	#VP_TI_GLYPHS,a0
	move.l	a0,hud_glyph_tab
	move.w	ti_frames,d4
	lsr.w	#5,d4			; (TI_BLINK = 32)
	cmp.w	#GS_TSTART,game_state
	beq.s	.start
	and.w	#3,d4			; INSERT COIN, -, GAME OVER, -
	lea	ti_insert,a2
	beq.s	.m
	cmp.w	#2,d4
	bne.s	.nom
	lea	ti_gameover,a2
.m:	moveq	#14,d0
	move.w	#TI_ROW_MSG,d2
	bsr	ti_text
.nom:	lea	ti_sammy,a2
	moveq	#14,d0
	move.w	#TI_ROW_SAMMY,d2
	bsr	ti_text
	bra.s	.credit
.start:	btst	#0,d4			; PUSH / START BUTTON, then nothing
	bne.s	.nopush
	lea	ti_push,a2
	moveq	#18,d0
	move.w	#TI_ROW_MSG,d2
	bsr	ti_text
	lea	ti_start,a2
	moveq	#14,d0
	move.w	#TI_ROW_START,d2
	bsr	ti_text
.nopush:	lea	ti_time,a2		; TIME nn
	moveq	#16,d0
	move.w	#TI_ROW_TIME,d2
	bsr	ti_text
	moveq	#0,d3
	move.w	ti_count,d3
	divu	#10,d3
	moveq	#TG_D0,d1
	add.w	d3,d1
	moveq	#21,d0
	bsr	hud_glyph
	swap	d3
	moveq	#TG_D0,d1
	add.w	d3,d1
	moveq	#22,d0
	bsr	hud_glyph
.credit:	moveq	#HUD_CREDIT_COL,d0	; CREDIT nn (MVS BIOS)
	move.w	#HUD_ROW2,d2
	moveq	#TG_CR0,d1
	moveq	#4,d3
.cr:	bsr	hud_glyph
	addq.w	#1,d0
	addq.w	#1,d1
	dbra	d3,.cr
	moveq	#0,d3
	move.w	credits,d3
	divu	#10,d3
	moveq	#TG_C0,d1
	add.w	d3,d1
	moveq	#HUD_CREDIT_COL+7,d0
	bsr	hud_glyph
	swap	d3
	moveq	#TG_C0,d1
	add.w	d3,d1
	addq.w	#1,d0
	bsr	hud_glyph
	move.l	(sp)+,hud_glyph_tab
	movem.l	(sp)+,d0-d7/a0-a5
	rts

; ti_text: title text a2 (glyphs, -2 space, -1 end) from column d0, line d2
ti_text:
	movem.l	d0-d1/a2,-(sp)
.c:	move.b	(a2)+,d1
	ext.w	d1
	cmp.w	#-1,d1
	beq.s	.out
	cmp.w	#-2,d1
	beq.s	.sp
	bsr	hud_glyph
.sp:	addq.w	#1,d0
	bra.s	.c
.out:	movem.l	(sp)+,d0-d1/a2
	rts

; base_build: the pairs of base cells in their 16 shifts, in front_buf (free here:
; area 6 only): opaque ones (16 lines of 12 bytes), then masked ones (14 bytes: +
; mask); shift after shift.
BP_STRIDE	equ	VP_A0_NPAIRS*192	; a shift of the opaque pairs, of the masked
BM_STRIDE	equ	VP_A0_NMASKED*VP_TILE_BYTES

base_build:
	movem.l	d0-d7/a0-a6,-(sp)
	move.l	buffer,a5
	add.l	#VP_A0_PAIRS,a5
	move.l	front_buf,a4
	move.l	#BP_STRIDE,a3
	move.w	#VP_A0_NPAIRS-1,d7
	moveq	#VP_NPLANES-1,d6
	bsr.s	.pairs
	move.l	front_buf,a4
	add.l	#BP_STRIDE*16,a4
	move.l	#BM_STRIDE,a3
	move.w	#VP_A0_NMASKED-1,d7
	moveq	#VP_NPLANES,d6		; (and the mask)
	bsr.s	.pairs
	movem.l	(sp)+,d0-d7/a0-a6
	rts
.pairs:	move.w	(a5)+,d0		; d7 + 1 pairs, d6 + 1 words per line
	bsr	.tile
	move.l	a0,a1
	move.w	(a5)+,d0
	bsr	.tile
	move.l	a0,a2
	moveq	#15,d5
.row:	move.w	d6,d4
.w:	move.w	(a1)+,d0		; d0 = left << 16 | right
	swap	d0
	move.w	(a2)+,d0
	move.l	a4,a0
	rept	16
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	a3,a0
	add.l	d0,d0
	endr
	addq.l	#2,a4
	dbra	d4,.w
	cmp.w	#VP_NPLANES,d6
	beq.s	.m
	addq.l	#2,a1
	addq.l	#2,a2
.m:	dbra	d5,.row
	dbra	d7,.pairs
	rts
.tile:	subq.w	#1,d0			; a0 = tile d0 - 1, or nothing
	bpl.s	.t
	lea	base_none,a0
	rts
.t:	mulu.w	#VP_TILE_BYTES,d0
	move.l	buffer,a0
	add.l	#VP_A0_BANK,a0
	add.l	d0,a0
	rts

; launch_fill: d7.w + 1 more cells of the clouds' floor rings: they repeat like the
; rings (32 x 16 cells), and half of them are the others 16 columns and 8 rows
; further.  Built while the base hides them.
launch_fill:
	movem.l	d0-d7/a0-a3,-(sp)
.c:	move.w	l_fill,d0
	cmp.w	#L_FILL,d0
	bhs	.out
	addq.w	#1,l_fill
	move.w	d0,d1			; column 0-31, row 0-7
	lsr.w	#5,d1
	and.w	#31,d0
	bsr	floor_cell
	move.w	d0,d2			; a0: its lines in the shift 0
	mulu.w	#FLOOR_GROUP,d2
	move.l	floor_buf,a0
	add.l	d2,a0
	move.w	d1,d3
	mulu.w	#FLOOR_LINE*16,d3
	add.l	d3,a0
	move.w	d0,d2			; a1: column + 16, row + 8
	add.w	#16,d2
	and.w	#31,d2
	move.w	d2,d4
	mulu.w	#FLOOR_GROUP,d2
	move.l	floor_buf,a1
	add.l	d2,a1
	add.l	d3,a1
	add.l	#FLOOR_LINE*128,a1
	move.w	d7,-(sp)
	moveq	#15,d7
.sh:	move.l	a0,a2
	move.l	a1,a3
	moveq	#15,d6
	cmp.w	#20,d4			; (repeated at + 32 groups when < 20)
	blo.s	.l2
.l1:	movem.l	(a2),d1-d3
	movem.l	d1-d3,(a3)
	lea	FLOOR_LINE(a2),a2
	lea	FLOOR_LINE(a3),a3
	dbra	d6,.l1
	bra.s	.shn
.l2:	movem.l	(a2),d1-d3
	movem.l	d1-d3,(a3)
	movem.l	d1-d3,32*FLOOR_GROUP(a3)
	lea	FLOOR_LINE(a2),a2
	lea	FLOOR_LINE(a3),a3
	dbra	d6,.l2
.shn:	add.l	#FLOOR_SHIFT,a0
	add.l	#FLOOR_SHIFT,a1
	dbra	d7,.sh
	move.w	(sp)+,d7
	dbra	d7,.c
.out:	movem.l	(sp)+,d0-d7/a0-a3
	rts

; launch_lerp: the positions of this image: between the last two original frames
; (the scroll reaches 16 px per frame, 59 frames for 50 images a second: one frame
; in five would be a double step).  Uses d0-d2/a0.
launch_lerp:
	move.l	ng_acc,d2		; d2: 0-255, from the one before to the last
	lsl.l	#8,d2
	divu.w	#50000,d2
	and.l	#$FFFF,d2
	move.l	cam16,d0
	sub.l	l_pcam,d0
	muls.w	d2,d0
	asr.l	#8,d0
	add.l	l_pcam,d0
	move.l	d0,cam16
	lea	l_ship,a0
	move.w	l_pv,d0
	bsr.s	.v
	lea	l_sled,a0
	move.w	l_pv+2,d0
	bsr.s	.v
	lea	l_trail,a0
	move.w	l_pv+4,d0
.v:	move.w	PO_V(a0),d1
	sub.w	d0,d1
	muls.w	d2,d1
	asr.l	#8,d1
	add.w	d0,d1
	move.w	d1,PO_V(a0)
	rts

; draw_launch: area 0 on the screen a6: clouds (floor engine, half speed), the
; base (front layer, normal speed), the trail, the ship, the sled
draw_launch:
	movem.l	d0-d7/a0-a5,-(sp)
	move.l	cam16,-(sp)
	move.w	l_ship+PO_V,-(sp)
	move.w	l_sled+PO_V,-(sp)
	move.w	l_trail+PO_V,-(sp)
	bsr	launch_lerp
	ifd	DEBUG_MEM		; (test: ship and trail as drawn)
	move.w	l_ship+PO_V,$3E0.w
	move.w	l_ship+PO_U,$3E2.w
	move.w	l_trail+PO_V,$3E4.w
	move.w	l_trail+PO_U,$3E6.w
	move.b	l_trail+PO_FIELD,$3E8.w
	move.b	l_trail+PO_ACT,$3E9.w
	move.w	l_pv+4,$3EA.w
	move.w	po_dx,$3EC.w
	endc
	moveq	#L_FILL_STEP-1,d7
	move.l	cam16,d0		; (the base hides the clouds at first)
	cmp.l	#VP_A0_OPAQUE*16,d0
	blo.s	.hid
	move.w	#L_FILL,d7
	bsr	launch_fill
	bsr	draw_floor
	bra.s	.base
.hid:	bsr	launch_fill
.base:	bsr	draw_base
	move.l	buffer,a5
	add.l	#VP_A0_BANK,a5
	lea	l_trail,a4		; sprites
	moveq	#0,d6
	bsr	draw_po
	lea	l_ship,a4
	moveq	#0,d6
	bsr	draw_po
	lea	l_sled,a4
	moveq	#0,d6
	bsr	draw_po
	move.w	(sp)+,l_trail+PO_V
	move.w	(sp)+,l_sled+PO_V
	move.w	(sp)+,l_ship+PO_V
	move.l	(sp)+,cam16
	movem.l	(sp)+,d0-d7/a0-a5
	rts

; draw_base: the base at the scroll position cam16, pairs of cells copied (masked
; on its edges): image x on column 0 = pos, row on line 0 = Y0 - pos / 2.
draw_base:
	movem.l	d0-d7/a0-a6,-(sp)
	move.l	cam16,d4
	cmp.l	#VP_A0_BEND*16,d4
	bhs	.out
	move.l	floor_y0_16,d5
	move.l	d4,d0
	asr.l	#1,d0
	sub.l	d0,d5
	asr.l	#4,d5			; d5: image row of the line
	asr.l	#4,d4
	move.w	d4,d0
	and.w	#15,d0
	move.l	front_buf,a3		; a3, a4: opaque, masked pairs of the shift
	move.l	a3,a4
	move.w	d0,d1
	mulu.w	#BP_STRIDE/2,d1
	add.l	d1,d1
	add.l	d1,a3
	add.l	#BP_STRIDE*16,a4
	mulu.w	#BM_STRIDE,d0
	add.l	d0,a4
	asr.w	#4,d4			; d4: first column
	moveq	#20,d0			; columns shown
	move.w	#VP_A0_BCOLS,d1
	sub.w	d4,d1
	ble	.out
	cmp.w	d0,d1
	bge.s	.cw
	move.w	d1,d0
.cw:	subq.w	#1,d0
	move.w	d0,bd_cols
	lsl.w	#6,d4			; (32 rows of words per column)
	move.l	buffer,a2
	add.l	#VP_A0_BMAP,a2
	add.w	d4,a2
	move.w	#PLAY_H,d6		; d6: lines left
.row:	move.w	d5,d3			; the lines of this row of cells: d2, from
	and.w	#15,d3			;  line d3 of the cells
	moveq	#16,d2
	sub.w	d3,d2
	cmp.w	d6,d2
	ble.s	.rl
	move.w	d6,d2
.rl:	move.w	d5,d0
	lsr.w	#4,d0
	and.w	#31,d0
	add.w	d0,d0
	move.l	a2,-(sp)
	move.l	a6,-(sp)
	add.w	d0,a2
	move.w	d3,d4			; d3: offset in an opaque cell, d4: masked
	mulu.w	#VP_ROW_BYTES,d4
	mulu.w	#VP_NPLANES*2,d3
	moveq	#16,d0			; a5: into the unrolled copy (VP_NPLANES + 4 bytes a row)
	sub.w	d2,d0
	mulu.w	#VP_NPLANES+4,d0
	lea	.copy(pc),a5
	add.w	d0,a5
	move.w	bd_cols,d7
.col:	move.w	(a2),d0
	beq	.next
	bmi	.mask
	subq.w	#1,d0
	mulu.w	#16*VP_NPLANES*2,d0
	lea	(a3,d0.l),a0
	add.w	d3,a0
	move.l	a6,a1
	jmp	(a5)
.copy:	rept	16
	rept	VP_NPLANES/2
	move.l	(a0)+,(a1)+
	endr
	lea	LINE_BYTES-VP_NPLANES*2(a1),a1
	endr
.next:	lea	64(a2),a2
	lea	16(a6),a6
	dbra	d7,.col
	move.l	(sp)+,a6
	move.l	(sp)+,a2
	add.w	d2,d5
	sub.w	d2,d6
	mulu.w	#LINE_BYTES,d2
	add.l	d2,a6
	tst.w	d6
	bne	.row
.out:	movem.l	(sp)+,d0-d7/a0-a6
	rts
.mask:	and.w	#$7FFF,d0
	mulu.w	#VP_TILE_BYTES,d0
	lea	(a4,d0.l),a0
	add.w	d4,a0
	move.l	a6,a1
	movem.l	d2-d4,-(sp)
	subq.w	#1,d2
.ml:	move.w	VP_NPLANES*2(a0),d0
	beq.s	.mskip
	not.w	d0
	move.w	d0,d1
	swap	d0
	move.w	d1,d0
	rept	VP_NPLANES/2
	move.l	(a1),d3
	and.l	d0,d3
	or.l	(a0)+,d3
	move.l	d3,(a1)+
	endr
	addq.l	#2,a0
	lea	LINE_BYTES-VP_NPLANES*2(a1),a1
	dbra	d2,.ml
	bra.s	.mend
.mskip:	lea	VP_ROW_BYTES(a0),a0
	lea	LINE_BYTES(a1),a1
	dbra	d2,.ml
.mend:	movem.l	(sp)+,d2-d4
	bra	.next

	section	bss
l_pcam:		ds.l	1		; launch: cam16, v of the ship, sled, trail before
l_pv:		ds.w	3		;  the last original frame
l_fill:		ds.w	1		; launch_fill: cells built
bd_cols:	ds.w	1		; draw_base: columns shown - 1
base_none:	ds.b	VP_TILE_BYTES	; a transparent cell
	section	text
