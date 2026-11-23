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
TI_ROW_MSG	equ	15*8-12		; INSERT COIN / GAME OVER, PUSH
TI_ROW_START	equ	17*8-12		; START BUTTON
TI_ROW_TIME	equ	20*8-12		; TIME nn
TI_ROW_SAMMY	equ	21*8-12		; (c) SAMMY 1992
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
L_BUDGET	equ	16		; floor cells built per tick (fast scroll)

; title_begin: the attract title (after a game over, at the start)
title_begin:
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
	move.w	#$21,d0			; the attract's song ($28D0; heard once the
	bsr	snd_req			; sound is enabled: after a game)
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
	beq.s	.tstart
	cmp.w	#RK_AFTER,ti_frames	; the title a while, then TOP RANKING
	blo.s	.trk
	tst.w	credits
	bne.s	.trk
	bra	rank_show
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
	bsr	floor_view
	move.l	d3,cam_fy16
	move.l	d2,cam_fx16
	bsr	floor_update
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
	move.w	#L_BUDGET,floor_budget
	move.l	#8,cam16		; scroll position 0.5 ($63C4)
	clr.w	ce8
	clr.w	lat16
	clr.w	lat_tick
	bsr	floor_view
	move.l	d3,cam_fy16
	move.l	d2,cam_fx16
	bsr	floor_init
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
	move.l	#hud_glyphs,hud_glyph_tab
	movem.l	(sp)+,d0/a0
	rts

; launch_frame: one original frame of the launch ($918E, $91EA, $92EE, $936C)
launch_frame:
	movem.l	d0-d3/a0-a1,-(sp)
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
	sub.w	#L_TRAIL_DV,d1
	move.w	d1,PO_V(a0)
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
.g:	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	addq.l	#4,a1
	dbra	d7,.g
	moveq	#0,d1			; band black
	move.w	#(SCR_H-PLAY_H)*20-1,d7
.b:	move.l	d1,(a1)+
	move.l	d1,(a1)+
	move.l	d1,(a1)+
	addq.l	#4,a1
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

; draw_launch: area 0 on the screen a6: clouds (floor engine, half speed), the
; base (front layer, normal speed: masked cells), the trail, the ship, the sled
draw_launch:
	movem.l	d0-d7/a0-a5,-(sp)
	bsr	draw_floor
	move.l	cam16,d4		; base: image x on column 0 = pos, row on
	asr.l	#4,d4			; line 0 = Y0 - pos / 2
	move.l	floor_y0_16,d5
	move.l	cam16,d0
	asr.l	#1,d0
	sub.l	d0,d5
	asr.l	#4,d5
	lea	base_cmds,a1
	move.l	buffer,a2
	add.l	#VP_A0_BMAP,a2
	move.w	d4,d6			; first column
	asr.w	#4,d6
	moveq	#20,d7			; 21 columns
.col:	cmp.w	#VP_A0_BCOLS,d6
	bhs.s	.ncol
	tst.w	d6
	bmi.s	.ncol
	move.w	d5,d3			; first row
	asr.w	#4,d3
	moveq	#12,d2			; 13 rows
.row:	move.w	d3,d0
	and.w	#VP_FLOOR_ROWS-1,d0
	move.w	d6,d1
	lsl.w	#5,d1			; (32 rows per column)
	add.w	d1,d0
	add.w	d0,d0
	move.w	(a2,d0.w),d0
	beq.s	.nrow
	subq.w	#1,d0
	move.w	d6,d1
	lsl.w	#4,d1
	sub.w	d4,d1
	move.w	d1,(a1)+		; x
	move.w	d3,d1
	lsl.w	#4,d1
	sub.w	d5,d1
	move.w	d1,(a1)+		; y
	move.w	d0,(a1)+		; tile
.nrow:	addq.w	#1,d3
	dbra	d2,.row
.ncol:	addq.w	#1,d6
	dbra	d7,.col
	move.w	#$7FFF,(a1)
	move.l	buffer,a5
	add.l	#VP_A0_BANK,a5
	clr.w	render_ox
	clr.w	render_oy
	lea	base_cmds,a4
	bsr	draw_tiles
	lea	l_trail,a4		; sprites
	moveq	#0,d6
	bsr	draw_po
	lea	l_ship,a4
	moveq	#0,d6
	bsr	draw_po
	lea	l_sled,a4
	moveq	#0,d6
	bsr	draw_po
	movem.l	(sp)+,d0-d7/a0-a5
	rts
