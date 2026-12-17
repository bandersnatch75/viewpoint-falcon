; gameover.i - end of a game, as the original (MVS, measured in MAME): after the
; last life the game runs on while the ship explodes, then freezes under
; "CONTINUE? 9..0" ($8148: one count per 60 frames, a button skips to the next
; one, START with a credit continues); then the game over scene ($448C: sunset
; and wreck, the 8 letters turning in one after the other), then a new game.

GS_PLAY		equ	0		; game_state
GS_DEAD		equ	1		; ship lost: frozen game (gf_timer counts up)
GS_CONTINUE	equ	2		; frozen, countdown
GS_SCENE	equ	3		; game over scene
GS_RESTART	equ	4		; black, READY, the stage at its restart point
GS_FLYIN	equ	5		; the ship flies in ($8C0C)
DEAD_GO		equ	122		; original frames after the death: explosion (52)
					; + 70, then the countdown (no life left)
DEAD_FADE0	equ	102		; with lives: fade out ($4828), then black
DEAD_FADE	equ	30
DEAD_BLACK	equ	DEAD_FADE0+DEAD_FADE
DEAD_RESTART	equ	160		; then READY and the restart (MAME: 173 to the fly-in)
RS_FADE0	equ	13		; restart: black with READY, then fade in
RS_FADE		equ	27
FLYIN_V0	equ	-64		; fly-in: from v -64 ($856E), +24 per frame up to $500
FLYIN_DV	equ	24
FLYIN_END	equ	$500
FLYIN_SHADOW	equ	$90		; its shadow (graphic $5E) at v - $90
SCENE_FADE	equ	16		; game over scene: fade in, fade out at the end
SCENE_FADEOUT	equ	30
CONT_COUNT	equ	9		; countdown 9..0
CONT_FRAMES	equ	60		; original frames per count
CONT_END	equ	30		; frames after 0 ($82D2)
SCENE_END	equ	89		; frames after the letters ($4564)
CONT_ROW	equ	(12-2)*8-VP_Y_CROP	; "CONTINUE?" (fix row 12) on the Falcon screen
CONT_COL	equ	9		; columns 9-26, the count on 29-30
CONT_MSG_ROW	equ	15*8-VP_Y_CROP		; "INSERT COIN" / "PUSH START" below
READY_ROW	equ	92-VP_Y_CROP		; "READY" (MAME)
READY_COL	equ	17
P2_COL		equ	27		; 2P side of the HUD: "INSERT COIN" / "PUSH START"
P2_BLINK	equ	30		; during the game it blinks (frames on / off)
KEY_START	equ	$02		; key "1" (as MAME), also Return
KEY_RETURN	equ	$1c
GO_LETTER_ENTRY	equ	8		; per letter: state.b, done.b, anim index.w, frame.w, pad

; game_flow: one tick of the game states (d0 = controls); Z set when the game
; logic must run this tick.  Preserves all registers.
game_flow:
	movem.l	d0-d7/a0-a3,-(sp)
	tst.b	demo_on			; a demo of the attract (attract.i)
	beq.s	.nodemo
	bsr	demo_flow
	bne	.frozen
	bra	.run
.nodemo:	move.w	game_state,d1
	bne.s	.np
	tst.b	stage_clear		; the stage cleared (stageclr.i)
	beq	.run
	tst.b	pl_dead
	bne	.run
	bsr	clear_begin
	bra	.run
.np:	cmp.w	#GS_FLYIN,d1
	beq	.run
	move.w	ng_frames,d7
	cmp.w	#GS_FLYOUT,d1
	beq	.run
	cmp.w	#GS_CLEAR,d1
	bne.s	.ncl
	add.w	d7,gf_timer
	cmp.w	#CLR_WAIT,gf_timer
	blo	.run
	bsr	flyout_begin
	bra	.run
.ncl:	cmp.w	#GS_BONUS,d1
	bne.s	.nbn
	bsr	bonus_flow
	bra	.frozen
.nbn:	cmp.w	#GS_ENDING,d1		; the ending (ending.i)
	bne.s	.nen
	bsr	ending_flow
	cmp.w	#GS_ENDING,game_state
	beq	.run
	bra	.frozen
.nen:	cmp.w	#GS_NAME,d1		; the name entry (ranking.i)
	bne.s	.nne
	bsr	name_flow
	bra	.frozen
.nne:	cmp.w	#GS_TITLE,d1		; title screens, launch (intro.i)
	blo.s	.notin
	bsr	intro_flow
	bra	.frozen
.notin:	cmp.w	#GS_DEAD,d1
	bne	.notdead
	; --- ship lost: frozen game, the explosion plays ---
	bsr	expl_tick
	add.w	d7,gf_timer
	move.w	gf_timer,d2
	cmp.w	#1,lives		; no life left: the countdown
	bhi.s	.lives
	cmp.w	#DEAD_GO,d2
	blo	.frozen
	moveq	#0,d0			; a score of the ranking: the name entry
	bsr	name_begin		;  first ($3CD2)
	bne	.frozen
	bsr	continue_start
	bra	.frozen
.lives:	cmp.w	#DEAD_FADE0,d2		; fade out, black, then the restart
	blo	.frozen
	cmp.w	#DEAD_BLACK,d2
	bhs.s	.black
	sub.w	#DEAD_FADE0,d2
	lsl.w	#4,d2
	divu	#DEAD_FADE,d2
	moveq	#16,d3
	sub.w	d2,d3
	move.w	d3,d0
	bsr	fade_to
	bra	.frozen
.black:	st	blackout		; play area black, HUD in its colours
	moveq	#16,d0
	bsr	fade_to
	cmp.w	#DEAD_RESTART,gf_timer
	blo	.frozen
	st	rs_dec			; (a life less at the restart)
	bsr	restart_begin
	bra	.frozen
.notdead:	cmp.w	#GS_RESTART,d1
	bne.s	.notrs
	; --- restart: black with READY, then fade in while the game starts ---
	add.w	d7,gf_timer
	move.w	gf_timer,d2
	sub.w	#RS_FADE0,d2
	blo	.frozen
	sf	blackout
	cmp.w	#RS_FADE,d2
	bhs.s	.rsend
	lsl.w	#4,d2
	divu	#RS_FADE,d2
	move.w	d2,d0
	bsr	fade_to
	bra	.run
.rsend:	moveq	#16,d0
	bsr	fade_to
	move.w	#GS_FLYIN,game_state
	bra	.run
.notrs:	cmp.w	#GS_CONTINUE,d1
	bne	.scene
	; --- countdown ($8148) ---
	tst.w	credits			; START with a credit: continue
	beq.s	.nostart
	bsr	start_pressed
	beq.s	.nostart
	subq.w	#1,credits
	move.w	#$1F,d0			; music off (end of $8148: $835E)
	bsr	snd_req
	bsr	continue_game
	bra	.frozen
.nostart:	tst.w	gf_count
	bmi.s	.cend
	moveq	#0,d1			; a button: next count at once
	btst	#JOY_FIRE,d0
	sne	d1
	move.b	gf_arm,d2
	and.b	d1,d2
	not.b	d1
	move.b	d1,gf_arm
	tst.b	d2
	bne.s	.next
	sub.w	d7,gf_timer
	bgt	.frozen
.next:	move.w	#CONT_FRAMES,gf_timer
	subq.w	#1,gf_count
	bmi.s	.c0
	move.w	#$CF,d0			; the next count ($82BA)
	bsr	snd_req
	bra	.frozen
.c0:
	move.w	#CONT_END,gf_timer
	bra	.frozen
.cend:	sub.w	d7,gf_timer		; 0 has passed: the scene
	bgt	.frozen
	move.w	#$1F,d0			; music off (end of $8148: $835E)
	bsr	snd_req
	bsr	scene_start
	bra	.frozen
	; --- game over scene ($448C) ---
.scene:	add.w	d7,gf_fade		; fade in
	move.w	gf_fade,d0
	cmp.w	#SCENE_FADE,d0
	bls.s	.sfi
	moveq	#SCENE_FADE,d0
.sfi:	tst.w	gf_count
	bpl.s	.sfset
	move.w	gf_timer,d2		; fade out at the end
	cmp.w	#SCENE_FADEOUT,d2
	bhs.s	.sfset
	lsl.w	#4,d2
	divu	#SCENE_FADEOUT,d2
	move.w	d2,d0
.sfset:	bsr	fade_to
	bra.s	.sfin
.sfr:	tst.w	gf_count		; letters running
	bmi.s	.swait
	bsr	scene_letters
	bra.s	.sfin
.swait:	subq.w	#1,gf_timer		; then a pause, then a new game
	bgt.s	.sfin
	bsr	scene_end
	bra.s	.frozen
.sfin:	dbra	d7,.sfr
	tst.w	gf_count		; a button ends the letters ($43E2)
	bmi.s	.frozen
	btst	#JOY_FIRE,d0
	beq.s	.frozen
	move.w	#-1,gf_count
	move.w	#SCENE_END,gf_timer
.frozen:	moveq	#1,d0			; (Z clear: no game logic)
	bra.s	.out
.run:	moveq	#0,d0
.out:	movem.l	(sp)+,d0-d7/a0-a3
	rts

; expl_tick: the explosion timers, one tick (frozen game; the debris: their
; animations, the floor still).  Uses d1/a0.
expl_tick:
	lea	expl_data,a0
	moveq	#EXPL_MAX-1,d1
	tst.b	tick_50			; (60 Hz ticks: not each one)
	beq.s	.deb
.x:	tst.w	4(a0)
	beq.s	.n
	subq.w	#1,4(a0)
.n:	addq.l	#EXPL_ENTRY,a0
	dbra	d1,.x
.deb:
	ifd	VP_DEBRIS
	move.l	d0,-(sp)
	moveq	#0,d0
	bsr	debris_frame
	move.l	(sp)+,d0
	endc
	rts

; fade_to: palette pal_base at level d0.w (0 black .. 16), for the next picture
; shown (pal_queue: the Videl's palette changes at the VBL where that picture
; appears; written at once, a real Falcon showed it in the middle of a frame, on
; the picture before: a band of the launch's clouds, lines in the fades).
; Preserves all registers.
fade_to:
	cmp.w	fade_level,d0
	beq.s	.same
	movem.l	d0-d4/a0-a1,-(sp)
	move.w	d0,fade_level
	move.l	pal_base,a0
	lea	pal_work,a1
	move.w	#256-1,d2
	bsr.s	.f
	ifd	VP_HUD_RASTER		; (4 planes: the HUD band's entries, hud_pal, faded too)
	lea	hud_pal,a0
	lea	pal_work+HR_BASE*4,a1
	moveq	#16-1,d2
	bsr.s	.f
	endc
	st	pal_new
	movem.l	(sp)+,d0-d4/a0-a1
.same:	rts
.f:	move.l	(a0)+,d1		; RRGG00BB
	moveq	#4-1,d3
.b:	rol.l	#8,d1			; each byte in turn in the low byte
	moveq	#0,d4
	move.b	d1,d4
	mulu	d0,d4
	lsr.w	#4,d4
	and.b	#$FC,d4
	move.b	d4,d1
	dbra	d3,.b			; (4 x 8 bits: back in place)
	move.l	d1,(a1)+
	dbra	d2,.f
	rts

; pal_queue: after show_screen: a palette made since the last picture goes with
; this one (pal_vbl: at the VBL after the screen change, the one where it
; appears).  Preserves all registers.
pal_queue:
	tst.b	pal_new
	beq.s	.x
	movem.l	d0/a0-a1,-(sp)
	sf	pal_new
	sf	pal_q_on		; (the VBL leaves pal_q alone meanwhile)
	lea	pal_work,a0
	lea	pal_q,a1
	move.w	#256/4-1,d0
.c:	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	dbra	d0,.c
	move.l	pal_vblc,pal_q_vbl
	st	pal_q_on
	movem.l	(sp)+,d0/a0-a1
.x:	rts

; pal_vbl_on / pal_vbl_off: our VBL routine, before the system's (and tt_vbl).
pal_vbl_on:
	move.l	a0,-(sp)
	lea	pal_vbl(pc),a0
	move.l	$70.w,pal_vbl_old
	move.l	a0,$70.w
	st	pal_vbl_set
	move.l	(sp)+,a0
	rts
pal_vbl_off:
	tst.b	pal_vbl_set
	beq.s	.x
	move.l	pal_vbl_old,$70.w
	sf	pal_vbl_set
.x:	rts

; pal_vbl: the queued palette into the Videl (palette_addr: the TT's shadow) at
; the first VBL after its picture's screen change.
pal_vbl:
	addq.l	#1,pal_vblc
	tst.b	pal_q_on
	beq.s	.x
	move.l	d0,-(sp)
	move.l	pal_vblc,d0
	cmp.l	pal_q_vbl,d0
	beq.s	.n
	movem.l	a0-a1,-(sp)
	lea	pal_q,a0
	move.l	palette_addr,a1
	move.w	#256/4-1,d0
.c:	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	dbra	d0,.c
	sf	pal_q_on
	movem.l	(sp)+,a0-a1
.n:	move.l	(sp)+,d0
.x:	move.l	pal_vbl_old,-(sp)
	rts

	section	bss
pal_work:	ds.l	256		; fade_to: the palette made
pal_q:		ds.l	256		; pal_queue: waiting for its picture
pal_vblc:	ds.l	1		; VBLs counted by pal_vbl
pal_q_vbl:	ds.l	1		; pal_vblc when pal_q was queued
pal_vbl_old:	ds.l	1
pal_new:	ds.b	1
pal_q_on:	ds.b	1
pal_vbl_set:	ds.b	1
	even
	section	text

; flyin_frame: one original frame of the ship flying in (GS_RESTART: not yet
; there) instead of player_frame: the camera ($66AC), v += 24 up to $500,
; then the ship is controllable, invulnerable 64 frames ($8C1E).  Preserves
; all registers.
flyin_frame:
	move.l	d0,-(sp)
	move.w	ce8,d0
	asr.w	#1,d0
	move.w	d0,lat16
	add.l	#CAMERA_DV,cam16
	bsr	decor_frame
	cmp.w	#GS_FLYIN,game_state
	bne.s	.out
	add.w	#FLYIN_DV,pl_v
	cmp.w	#FLYIN_END,pl_v
	blt.s	.out
	move.w	#FLYIN_END,pl_v
	move.w	#GS_PLAY,game_state
	sf	pl_dead
	move.w	#INVULN_ENTRY,invuln
.out:	move.l	(sp)+,d0
	rts

; start_pressed: Z clear when START is pressed (key 1 or Return, joypad
; Option).  Uses d1.
start_pressed:
	ifd	CONTTEST		; (test: START at the count 5)
	cmp.w	#5,gf_count
	beq.s	.y
	endc
	tst.b	keys+KEY_START
	bne.s	.y
	tst.b	keys+KEY_RETURN
	bne.s	.y
	btst	#PAD_OPTION,pad_buttons
	bne.s	.y
	moveq	#0,d1
	rts
.y:	moveq	#1,d1
	rts

; death_start (player_hit): the game freezes, the ship explodes; the restart
; point is the last checkpoint passed ($6360)
death_start:
	movem.l	d0-d2/a0,-(sp)
	move.w	#GS_DEAD,game_state
	st	stage_died		; (no-death bonus lost: player +$59 bit 7)
	clr.w	gf_timer
	st	pl_dead
	move.w	#$1F,d0			; music off (the stage loop: $2DC8), the
	bsr	snd_req			; explosion (death state $10: $8D1C, the
	move.w	#$D4,d0			; next frame there)
	bsr	snd_req
	move.l	cam16,d1		; scroll position
	asr.l	#4,d1
	lea	restart_table+6,a0
	moveq	#0,d0
	move.w	stg_nrestarts,d2
	subq.w	#2,d2
.c:	cmp.w	(a0),d1
	blo.s	.cd
	addq.w	#1,d0
	addq.l	#6,a0
	dbra	d2,.c
.cd:	tst.w	stg_nsecw		; (sections: the restart point is the section,
	beq.s	.cs			;  $638E)
	move.w	sec_index,d0
.cs:	move.w	d0,rs_point
	movem.l	(sp)+,d0-d2/a0
	rts

; restart_begin: black screen with READY; the stage set at the restart point
; rs_point, the ship ready to fly in (a life less when rs_dec)
restart_begin:
	movem.l	d0-d7/a0-a6,-(sp)
	move.w	#GS_RESTART,game_state
	clr.w	gf_timer
	st	blackout
	st	pl_dead
	tst.b	rs_dec
	beq.s	.nd
	subq.w	#1,lives
	sf	rs_dec
.nd:	tst.b	mus_keep		; the stage music ($2D58: unless the launch's
	sf	mus_keep		; goes on)
	bne.s	.mk
	clr.b	snd_music
	move.w	stage_num,d0
	bsr	stage_music
.mk:	move.w	rs_point,d0
	bsr	stage_restart
	bsr	weapons_clear
	move.w	#FLYIN_V0,pl_v
	clr.w	pl_u
	clr.w	tilt
	clr.w	invuln
	move.w	#3,hud_dirty
	movem.l	(sp)+,d0-d7/a0-a6
	rts

; continue_start: the game freezes; bomb stock cleared ($AAAE); "CONTINUE? 9"
continue_start:
	move.w	#$32,d0			; the continue music ($815C)
	bsr	snd_req
	move.w	#GS_CONTINUE,game_state
	move.w	#CONT_COUNT,gf_count
	move.w	#CONT_FRAMES,gf_timer
	st	gf_arm			; (a button held from the game is not a press)
	clr.w	bomb_count
	clr.l	bomb_types
	rts

; continue_game ($2FB4, $881E): lives and bombs back, the stage restarts at
; its restart point ($2E0A)
continue_game:
	move.w	#INIT_LIVES,lives
	move.w	#3,bomb_count
	move.l	#$02030100,bomb_types
	sf	rs_dec
	bra	restart_begin

; new_game: lives, score, weapons; the stage from its start, flying in
new_game:
	st	snd_enabled		; (the sound requests heard: $23(a6))
	movem.l	d0/a0-a1,-(sp)
	move.l	buffer,a0		; game palette (black: the restart fades it in)
	add.l	#VP_PAL,a0
	move.l	a0,pal_base
	move.w	#-1,fade_level
	moveq	#16,d0
	bsr	fade_to
	move.l	#hud_glyphs,hud_glyph_tab
	bsr	weapons_start
	move.w	#INIT_LIVES,lives
	clr.l	score
	clr.w	bonus_count
	move.l	#EXTRA_LIFE_1,next_life
	clr.w	rs_point
	sf	rs_dec
	sf	stage_died
	ifd	SCORETEST		; (test: a score at the start)
	move.l	#SCORETEST,score
	endc
	ifd	ENDTEST			; (test: the ending at once)
	bsr	ending_begin
	else
	bsr	restart_begin
	endc
	ifd	SCENETEST		; (test: the game over scene at once)
	bsr	scene_start
	endc
	ifd	NAMETEST		; (test: the name entry at once, over stage 1)
	moveq	#1,d0
	bsr	name_begin
	sf	blackout
	sf	pl_dead
	endc
	movem.l	(sp)+,d0/a0-a1
	rts

; scene_start: the scene palette and HUD glyphs, the first letter
scene_start:
	movem.l	d0/a0-a1,-(sp)
	move.w	#$31,d0			; the game over song ($30CA), music off at
	bsr	snd_req			; the scene start ($4496)
	move.w	#$1F,d0
	bsr	snd_req
	move.w	#GS_SCENE,game_state
	move.l	buffer,a0		; palette of the scene, faded in
	add.l	#VP_GO_PAL,a0
	move.l	a0,pal_base
	moveq	#0,d0
	bsr	fade_to
	clr.w	gf_fade
	move.l	buffer,a0
	add.l	#VP_GO_HUD,a0
	move.l	a0,hud_glyph_tab
	move.w	#3,hud_dirty
	lea	go_state,a0		; letters ($4578): hidden, the first shown
	moveq	#8*GO_LETTER_ENTRY/2-1,d0
.c:	clr.w	(a0)+
	dbra	d0,.c
	move.b	#1,go_state		; (state 1: running)
	move.w	#$DA,d0			; a letter starts (its script $4614: $F7)
	bsr	snd_req
	clr.w	gf_count		; >= 0: letters running
	movem.l	(sp)+,d0/a0-a1
	rts

; scene_letters: one original frame of the letters ($44FA): each running letter
; steps its animation; the event of its script starts the next one; when the
; 8 are done, the pause
scene_letters:
	movem.l	d0-d3/a0-a2,-(sp)
	lea	go_state,a0
	lea	anim_go,a2
	moveq	#0,d3			; letters done
	moveq	#7,d2
.l:	tst.b	1(a0)
	bne.s	.done
	tst.b	(a0)
	beq.s	.nx
	move.w	2(a0),d0		; next frame
	addq.w	#1,d0
	cmp.w	(a2),d0
	blo.s	.st
	st	1(a0)			; end ($8000): it stays on its last frame
	bra.s	.done
.st:	move.w	d0,2(a0)
	cmp.w	4(a2),d0		; event: the next letter starts
	bne.s	.nx
	tst.w	d2
	beq.s	.nx
	move.b	#1,GO_LETTER_ENTRY(a0)
	move.w	#$DA,d0			; (its script $4614: $F7)
	bsr	snd_req
	bra.s	.nx
.done:	addq.w	#1,d3
.nx:	lea	GO_LETTER_ENTRY(a0),a0
	dbra	d2,.l
	cmp.w	#8,d3
	blo.s	.out
	move.w	#-1,gf_count
	move.w	#SCENE_END,gf_timer
	move.w	#$D3,d0			; the 8 letters done ($455E)
	bsr	snd_req
.out:	movem.l	(sp)+,d0-d3/a0-a2
	rts

; scene_end: back to the title (credits and high score kept)
scene_end:
	ifd	VP_GO_NPLANES		; (the scene in 6 planes: planes 4 and 5 of the screens
	bsr	go_clear45		;  cleared, the game draws 4)
	endc
	bsr	stage_first		; (a new game: stage 1, the title shows its floor)
	ifd	SKIP_TITLE
	bra	new_game
	else
	bra	title_begin
	endc

; draw_scene: the game over scene on the screen a6: background, letters
draw_scene:
	movem.l	d0-d7/a0-a5,-(sp)
	move.l	buffer,a0		; background: planes 0-5 of the play area
	add.l	#VP_GO_BG,a0
	move.l	a6,a1
	move.w	#PLAY_H*20-1,d7
	ifd	VP_GO_NPLANES		; (6 planes in the 4-plane mode)
.g:	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	addq.l	#4,a1
	else
.g:	GROUP_CPY	a0,a1
	endc
	dbra	d7,.g
	move.l	buffer,a5		; letters: their own tile bank
	add.l	#VP_GO_BANK,a5
	lea	go_state,a4
	lea	go_letters,a2
	moveq	#7,d6
.l:	tst.b	(a4)
	beq.s	.nx
	lea	anim_go,a1
	move.w	2(a4),d0
	moveq	#0,d2
	move.b	6(a1,d0.w),d2		; frame field + base - 1, 0-based
	add.w	(a2),d2
	subq.w	#2,d2
	move.w	2(a2),render_ox
	move.w	4(a2),render_oy
	move.l	buffer,a3
	add.l	#VP_GO_LETTERS,a3
	movem.l	a2/a4/d6,-(sp)
	ifd	VP_GO_NPLANES
	add.w	d2,d2			; (the letters' frames: tile lists, no compound)
	add.w	(a3,d2.w),a3
	move.l	a3,a4
	bsr	draw_tiles6
	else
	bsr	draw_set
	endc
	movem.l	(sp)+,a2/a4/d6
.nx:	lea	GO_LETTER_ENTRY(a4),a4
	addq.l	#6,a2
	dbra	d6,.l
	movem.l	(sp)+,d0-d7/a0-a5
	rts

	ifd	VP_GO_NPLANES
; go_clear45: planes 4 and 5 of the three screens cleared (after the game over scene in 6
; planes: the game and the title draw 4).  Preserves all registers.
go_clear45:
	movem.l	d0-d2/a0-a1,-(sp)
	lea	screen_front,a1
	moveq	#2,d2
.s:	move.l	(a1)+,a0
	addq.l	#8,a0
	move.w	#SCR_SIZE/16-1,d1
	moveq	#0,d0
.g:	move.l	d0,(a0)
	lea	16(a0),a0
	dbra	d1,.g
	dbra	d2,.s
	movem.l	(sp)+,d0-d2/a0-a1
	rts
	endc

; draw_continue: "CONTINUE? n" (big font) and "INSERT COIN" / "PUSH START"
; over the frozen game, screen a6
draw_continue:
	movem.l	d0-d4/a0-a2,-(sp)
	lea	cont_text,a2		; C O N T I N U E ?
	moveq	#CONT_COL,d3
.c:	moveq	#0,d4
	move.b	(a2)+,d4
	bmi.s	.cd
	bsr.s	.big
	addq.w	#2,d3
	bra.s	.c
.cd:	move.w	gf_count,d4		; the count
	bpl.s	.cp
	moveq	#0,d4
.cp:	addq.w	#8,d4			; (BIG_CHARS: digits from index 8)
	moveq	#CONT_COL+20,d3
	bsr.s	.big
	lea	msg_insert,a2		; the message below
	moveq	#14,d0
	tst.w	credits
	beq.s	.m
	lea	msg_push,a2
	moveq	#15,d0
.m:	move.w	#CONT_MSG_ROW,d2
.mc:	moveq	#0,d1
	move.b	(a2)+,d1
	bmi.s	.out
	beq.s	.sp
	bsr	ov_glyph
.sp:	addq.w	#1,d0
	bra.s	.mc
.out:	movem.l	(sp)+,d0-d4/a0-a2
	rts
.big:	move.w	d4,d1			; big character d4 at column d3: 4 glyphs
	lsl.w	#2,d1
	move.w	d3,d0
	move.w	#CONT_ROW,d2
	bsr	ov_glyph
	addq.w	#1,d0
	addq.w	#1,d1
	bsr	ov_glyph
	subq.w	#1,d0
	addq.w	#1,d1
	addq.w	#8,d2
	bsr	ov_glyph
	addq.w	#1,d0
	addq.w	#1,d1
	bra	ov_glyph

; draw_ready: "READY" (yellow) over the play area, screen a6
draw_ready:
	movem.l	d0-d2/a2,-(sp)
	lea	msg_ready,a2
	moveq	#READY_COL,d0
	move.w	#READY_ROW,d2
.c:	moveq	#0,d1
	move.b	(a2)+,d1
	bmi.s	.out
	bsr	ov_glyph
	addq.w	#1,d0
	bra.s	.c
.out:	movem.l	(sp)+,d0-d2/a2
	rts

; draw_flyin_shadow: the shadow of the ship flying in (graphic $5E, frames
; 16-17 by 2, $B228) at ship v - $90, screen a6
draw_flyin_shadow:
	movem.l	d0-d7/a0-a4,-(sp)
	move.w	pl_u,d0
	move.w	pl_v,d1
	sub.w	#FLYIN_SHADOW,d1
	move.w	d1,d3
	add.w	d0,d3
	asr.w	#4,d3
	move.w	d3,render_ox
	sub.w	d0,d1
	asr.w	#1,d1
	neg.w	d1
	add.w	#VP_SCREEN_Y0*16,d1
	move.w	d1,dl_key
	asr.w	#4,d1
	move.w	d1,render_oy
	moveq	#2,d2
	and.w	ng_count,d2
	lsr.w	#1,d2
	add.w	#15,d2
	move.l	buffer,a3
	add.l	#VP_FLYIN,a3
	bsr	dl_add
	movem.l	(sp)+,d0-d7/a0-a4
	rts

; ov_glyph: overlay glyph d1 at column d0, line d2 of the screen a6 (masked:
; the screen shows through).  Preserves d0-d2.  Uses d3-d4?, a0-a1.
ov_glyph:
	movem.l	d0-d4,-(sp)
	move.w	d2,d3
	mulu.w	#LINE_BYTES,d3
	move.l	a6,a1
	add.l	d3,a1
	move.w	d0,d3
	lsr.w	#1,d3
	lsl.w	#4,d3
	add.w	d3,a1
	and.w	#1,d0
	add.w	d0,a1
	mulu.w	#OG_BYTES,d1
	lea	overlay_glyphs,a0
	add.l	d1,a0
	moveq	#7,d1
.r:	move.b	(a0)+,d4		; mask
	not.b	d4
	moveq	#VP_NPLANES-1,d3
	move.l	a1,-(sp)
.p:	move.b	(a1),d0
	and.b	d4,d0
	or.b	(a0)+,d0
	move.b	d0,(a1)
	addq.l	#2,a1
	dbra	d3,.p
	move.l	(sp)+,a1
	lea	LINE_BYTES(a1),a1
	dbra	d1,.r
	movem.l	(sp)+,d0-d4
	rts

; draw_p2_side: "INSERT COIN" / "PUSH START" on the 2P side of the HUD (cyan)
draw_p2_side:
	movem.l	d0-d2/a2,-(sp)
	lea	msg_insert_hud,a2
	tst.w	credits
	beq.s	.m
	lea	msg_push_hud,a2
.m:	moveq	#P2_COL,d0
	move.w	#HUD_ROW1,d2
.c:	moveq	#0,d1
	move.b	(a2)+,d1
	bmi.s	.out
	beq.s	.sp
	bsr	hud_glyph
.sp:	addq.w	#1,d0
	bra.s	.c
.out:	movem.l	(sp)+,d0-d2/a2
	rts

cont_text:	dc.b	0,1,2,3,4,2,5,6,7,-1	; BIG_CHARS indices: CONTINUE?
msg_insert:	dc.b	OG_OI,OG_ON,OG_OS,OG_OE,OG_OR,OG_OT,0,OG_OC,OG_OO,OG_OI,OG_ON,-1
msg_push:	dc.b	OG_OP,OG_OU,OG_OS,OG_OH,0,OG_OS,OG_OT,OG_OA,OG_OR,OG_OT,-1
msg_ready:	dc.b	OG_OR,OG_OE,OG_OA,OG_OD,OG_OY,-1
msg_insert_hud:	dc.b	HG_BI,HG_BN,HG_BS,HG_BE,HG_BR,HG_BT,0,HG_BC,HG_BO,HG_BI,HG_BN,-1
msg_push_hud:	dc.b	HG_BP,HG_BU,HG_BS,HG_BH,0,HG_BS,HG_BT,HG_BA,HG_BR,HG_BT,-1
	even
