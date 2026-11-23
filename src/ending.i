; --------------------------------------------------------------------------
; The ending ($3EE2): after the bonus of the last stage, stage and area 8 run
; as a stage (STG8.DAT: its fixed floor of stars, mode $10; its waves: the
; credits, type $73, and the flash, $6B; its music, $20056) while the player's
; slot plays the planet and the ship ($4220, the player states $38-$4C at
; $9398-$9586): the planet (graphic $D3) slides in from the right and
; explodes, later the ship (graphic $01) and its trail ($5E) cross the
; screen; then a6+$1F ends it, as a button does ($43E2).  The name entry that
; follows in the original is not ported: the title screens come back.
; --------------------------------------------------------------------------

GS_ENDING	equ	13		; game_state: the ending
EN_PX0		equ	$1800		; planet: screen x16, y8 ($9398)
EN_PY		equ	$600
EN_PXSLOW	equ	$E00		; x16 above: 4 per frame, then 2 down to EN_PXSTOP
EN_PXSTOP	equ	$D80
EN_POS_EXPL	equ	$2D0		; scroll position: the planet explodes ($93E4)
EN_SV0		equ	-$480		; ship: v, u ($9416)
EN_SU0		equ	$280
EN_POS_SHIP	equ	$1030		; scroll position: the ship moves ($9460)
EN_SVSTOP	equ	$400		; v of the ship's wait, then $30 frames
EN_SWAIT	equ	$30
EN_TRAIL_DV	equ	$90		; the trail: v - $90
EN_SVMAX	equ	$80		; speed: +4 a frame up to it ($9534)
EN_SVEND	equ	$2000		; v of the end, then $1E frames
EN_ENDWAIT	equ	$1E

; ending_begin: the ending's stage loaded and started, the ship gone.
ending_begin:
	movem.l	d0-d7/a0-a6,-(sp)
	moveq	#VP_END_STAGE,d0
	bsr	stage_load
	bsr	area1_set
	bsr	weapons_clear
	bsr	stage_start		; its waves, the camera at 160, its floor
	st	stage_clear		; (no player collision)
	st	pl_gone
	sf	blackout
	clr.b	snd_music
	moveq	#VP_END_STAGE,d0
	bsr	stage_music
	move.w	#GS_ENDING,game_state
	clr.w	gf_timer
	sf	en_done
	st	en_fire			; (a button held now does not skip it)
	move.w	#$3C,en_state		; the planet ($9398 done)
	move.w	#EN_PX0,en_x
	lea	en_planet,a0
	bsr	po_clear
	move.b	#8,PO_ACT(a0)
	move.l	buffer,a1
	move.l	SH_END_PLANET(a1),PO_SET(a0)
	lea	anim_end_planet,a1
	bsr	anim_start
	bsr	en_planet_pos
	lea	en_ship,a0
	bsr	po_clear
	lea	en_trail,a0
	bsr	po_clear
	move.w	#-1,fade_level		; (its palette into the Videl)
	moveq	#16,d0
	bsr	fade_to
	movem.l	(sp)+,d0-d7/a0-a6
	rts

; en_planet_pos: the planet's u, v from its screen x16 (en_x), y8 EN_PY:
; v = x / 2 + y, u = x / 2 - y.  Uses d0-d1.
en_planet_pos:
	move.w	en_x,d0
	asr.w	#1,d0
	move.w	d0,d1
	add.w	#EN_PY,d0
	sub.w	#EN_PY,d1
	move.w	d0,en_planet+PO_V
	move.w	d1,en_planet+PO_U
	rts

; ending_frame: one original frame of the ending instead of player_frame:
; the camera goes on ($66AC), the player's slot states $3C-$4C.  Preserves
; all registers.
ending_frame:
	movem.l	d0-d2/a0-a1,-(sp)
	clr.w	lat16
	add.l	#CAMERA_DV,cam16
	bsr	decor_frame
	move.l	cam16,d2		; d2: scroll position (a6+$A12)
	asr.l	#4,d2
	move.w	en_state,d0
	cmp.w	#$3C,d0
	beq.s	.s3c
	cmp.w	#$40,d0
	beq.s	.s40
	cmp.w	#$44,d0
	beq	.s44
	cmp.w	#$48,d0
	beq	.s48
	cmp.w	#$4C,d0
	beq	.s4c
	bra	.out
.s3c:	move.w	en_x,d0			; $93C8: slide in, slower near the end
	cmp.w	#EN_PXSTOP,d0
	ble.s	.wexp
	cmp.w	#EN_PXSLOW,d0
	ble.s	.slow
	subq.w	#4,d0
	bra.s	.setx
.slow:	subq.w	#2,d0
.setx:	move.w	d0,en_x
	bsr	en_planet_pos
	bra	.out
.wexp:	cmp.w	#EN_POS_EXPL,d2
	blo	.out
	move.w	#$40,en_state
.s40:	lea	en_planet,a0		; $93F2: its animation (the explosion)
	bsr	anim_step
	bcc	.out
	clr.b	PO_ACT(a0)		; then the ship, below the screen ($9404)
	lea	en_ship,a0
	bsr	po_clear
	move.b	#8,PO_ACT(a0)
	move.l	buffer,a1
	move.l	SH_END_SHIP(a1),PO_SET(a0)
	move.w	#EN_SV0,PO_V(a0)
	move.w	#EN_SU0,PO_U(a0)
	lea	anim_end_ship,a1
	bsr	anim_start
	move.w	#EN_SWAIT,en_count
	move.w	#$44,en_state
	bra	.out
.s44:	cmp.w	#EN_POS_SHIP,d2		; $9460: from that position on
	bls	.out
	lea	en_ship,a0
	tst.w	en_count
	beq.s	.trail
	cmp.w	#EN_SVSTOP,PO_V(a0)	; up to EN_SVSTOP, then a wait
	ble.s	.up
	subq.w	#1,en_count
	bra.s	.an44
.up:	addq.w	#4,PO_V(a0)
.an44:	bsr	anim_step
	bra	.out
.trail:	lea	en_trail,a1		; the trail ($9470), the speed 0
	exg	a0,a1
	bsr	po_clear
	move.b	#8,PO_ACT(a0)
	move.l	#VP_FLYIN,PO_SET(a0)
	move.w	PO_V(a1),d0
	sub.w	#EN_TRAIL_DV,d0
	move.w	d0,PO_V(a0)
	move.w	PO_U(a1),PO_U(a0)
	lea	anim_end_trail,a1
	bsr	anim_start
	clr.w	en_speed
	move.w	#$48,en_state
	bra.s	.out
.s48:	lea	en_ship,a0		; $94FA: away, faster and faster
	cmp.w	#EN_SVEND,PO_V(a0)
	blt.s	.fly
	clr.b	PO_ACT(a0)
	clr.b	en_trail+PO_ACT
	move.w	#EN_ENDWAIT,en_count
	move.w	#$4C,en_state
	bra.s	.out
.fly:	move.w	en_speed,d0
	add.w	d0,PO_V(a0)
	cmp.w	#EN_SVMAX,d0
	bgt.s	.fast
	addq.w	#4,en_speed
.fast:	lea	en_trail,a1
	move.w	PO_V(a0),d0
	sub.w	#EN_TRAIL_DV,d0
	move.w	d0,PO_V(a1)
	move.w	PO_U(a0),PO_U(a1)
	move.l	a1,a0
	bsr	anim_step
	bra.s	.out
.s4c:	subq.w	#1,en_count		; $9586: then the end (a6+$1F)
	bne.s	.out
	clr.w	en_state
	st	en_done
.out:	movem.l	(sp)+,d0-d2/a0-a1
	rts

; ending_flow: one tick of the ending (game_flow, d0 = controls): a button
; pressed ($43E2) or its end: the title screens.  Uses d1.
ending_flow:
	btst	#JOY_FIRE,d0
	sne	d1
	tst.b	en_fire
	move.b	d1,en_fire
	bne.s	.held			; (pressed before: not a new press)
	tst.b	d1
	bne.s	.end
.held:	tst.b	en_done
	beq.s	.x
.end:	clr.b	en_planet+PO_ACT
	clr.b	en_ship+PO_ACT
	clr.b	en_trail+PO_ACT
	movem.l	d0/a0,-(sp)		; (the credits gone)
	lea	enemy_data,a0
	move.w	#ENEMY_MAX*ENEMY_ENTRY/2-1,d0
.ce:	clr.w	(a0)+
	dbra	d0,.ce
	movem.l	(sp)+,d0/a0
	moveq	#1,d0			; the name entry, then the title screens
	bsr	name_begin
	bne.s	.x
	sf	pl_gone
	bsr	scene_end
.x:	rts

; draw_ending: the planet, the trail and the ship (draw pass, a5 = bank).
draw_ending:
	lea	en_planet,a4
	moveq	#0,d6
	bsr	draw_po
	lea	en_trail,a4
	moveq	#0,d6
	bsr	draw_po
	lea	en_ship,a4
	moveq	#0,d6
	bra	draw_po

	section	bss
en_state:	ds.w	1		; the player slot's state ($3C-$4C, 0 none)
en_x:		ds.w	1		; planet: screen x16
en_count:	ds.w	1		; waits (+$4C)
en_speed:	ds.w	1		; ship speed (+$2E)
en_done:	ds.b	1		; the end (a6+$1F)
en_fire:	ds.b	1		; fire held at the last tick
	even
en_planet:	ds.b	PO_ENTRY
en_ship:	ds.b	PO_ENTRY
en_trail:	ds.b	PO_ENTRY
	section	text
