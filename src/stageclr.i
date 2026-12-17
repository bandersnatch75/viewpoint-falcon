; stageclr.i - the end of a stage, as the original (MVS loop $3526, $3608; measured in
; MAME, docs/analysis.md "End of a stage"): the destruction of the stage's last
; counted object (kind flags +$1 bit 2, count per stage at $CB2A: $CB56) sets the
; clear flag ($CF86: a6+$20; the player can no longer be hit, a6+$1E bit 1). The game
; goes on 90 frames (music request $0A), then the ship flies away (player states $18,
; $1C: $8F0C, $8F4E), then the bonus screen ($7F64: black, STAGE n CLEAR, CLEAR
; BONUS, the bonus counted into the score, $804E), then the next stage (READY, the
; fly-in). Timings in original frames.

GS_CLEAR	equ	10		; cleared: the game goes on (gf_timer counts up)
GS_FLYOUT	equ	11		; the ship flies away
GS_BONUS	equ	12		; the bonus screen, then the next stage
CLR_WAIT	equ	90		; frames before the fly-away ($362A)
FO_COUNT	equ	$30		; fly-away: frames before the boost ($8F1A)
FO_STEP		equ	2		; then v speed += 2 per frame ($856C)
FO_MAX		equ	$80		; up to $80 ($9012)
FO_EXIT		equ	$2000		; gone at v $2000 ($8FCE)
FO_TRAIL	equ	$90		; its trail (graphic $5E, $B1EC) at v - $90
BN_BLACK	equ	12		; bonus screen (from the ship gone): black (MAME)
BN_JINGLE	equ	22		; the clear music ($3664: request $30)
BN_TEXT		equ	88		; the texts and the bonus
BN_COUNT	equ	154		; the count starts ($7FDC: 60 frames or a button)
BN_STEP		equ	5		; frames per step ($80A8)
BN_NEXT		equ	120		; after the count + a step: music request $0A, then
					; the next stage (READY)
BIG_S		equ	18		; BIG_CHARS (make_vp.py) indices
BIG_T		equ	3
BIG_A		equ	19
BIG_G		equ	20
BIG_E		equ	6
BIG_C		equ	0
BIG_L		equ	21
BIG_R		equ	22

; clear_begin: the stage is cleared (game_flow, GS_PLAY with stage_clear set)
clear_begin:
	move.l	d0,-(sp)
	move.w	#GS_CLEAR,game_state
	clr.w	gf_timer
	move.w	#$0A,d0			; ($361C)
	bsr	snd_req
	move.l	(sp)+,d0
	rts

; flyout_begin: the fly-away starts (player state $18: $8F0C)
flyout_begin:
	move.w	#GS_FLYOUT,game_state
	move.w	#FO_COUNT,fo_count
	clr.w	fo_speed
	clr.b	fo_trail+PO_ACT
	rts

; flyout_frame: one original frame of the fly-away instead of player_frame: the
; camera goes on ($66AC); after FO_COUNT frames the trail and the boost sound ($D9),
; then v += speed, speed += 2 up to $80, until v $2000 ($8F4E).  Preserves all
; registers.
flyout_frame:
	movem.l	d0-d1/a0-a1,-(sp)
	move.w	ce8,d0
	asr.w	#1,d0
	move.w	d0,lat16
	add.l	#CAMERA_DV,cam16
	bsr	decor_frame
	tst.w	fo_count
	beq.s	.fly
	subq.w	#1,fo_count
	bne	.out
	lea	fo_trail,a0		; the trail ($8F7C), the boost
	bsr	po_clear
	move.b	#8,PO_ACT(a0)
	move.l	#VP_FLYIN,PO_SET(a0)
	lea	anim_ltrail,a1
	bsr	anim_start
	move.b	#2,PO_SPEED(a0)
	move.w	#$D9,d0
	bsr	snd_req
	bra.s	.pos
.fly:	move.w	fo_speed,d1
	add.w	d1,pl_v
	addq.w	#FO_STEP,d1
	cmp.w	#FO_MAX,d1
	bls.s	.sp
	move.w	#FO_MAX,d1
.sp:	move.w	d1,fo_speed
	cmp.w	#FO_EXIT,pl_v
	blt.s	.anim
	clr.b	fo_trail+PO_ACT		; gone ($8FD6)
	st	pl_gone
	bsr	bonus_begin
	bra.s	.out
.anim:	lea	fo_trail,a0
	bsr	anim_step
.pos:	lea	fo_trail,a0
	move.w	pl_v,d0
	sub.w	#FO_TRAIL,d0
	move.w	d0,PO_V(a0)
	move.w	pl_u,PO_U(a0)
.out:	movem.l	(sp)+,d0-d1/a0-a1
	rts

; bonus_begin: the bonus screen; the bonus ($8008): the stage's, + extras by
; condition ($AEDE): no death in the stage, options, shield, 3 bombs, the three
bonus_begin:
	movem.l	d0-d3/a0,-(sp)
	move.w	#GS_BONUS,game_state
	clr.w	gf_timer
	clr.w	bn_end
	sf	bn_arm
	lea	stage_bonus,a0
	move.w	stage_num,d0
	cmp.w	#6,d0
	bls.s	.s
	moveq	#6,d0
.s:	add.w	d0,d0
	add.w	d0,d0
	move.l	(a0,d0.w),d1
	lea	bonus_extra,a0
	moveq	#0,d2			; conditions 1-3 met
	tst.b	stage_died		; (bit 0: no death)
	bne.s	.c1
	add.l	(a0),d1
.c1:	tst.b	opt_pool+PO_ACT		; (bit 1: options)
	beq.s	.c2
	add.l	4(a0),d1
	addq.w	#1,d2
.c2:	tst.w	shield_hits		; (bit 2: the shield)
	beq.s	.c3
	add.l	8(a0),d1
	addq.w	#1,d2
.c3:	cmp.w	#BOMB_MAX,bomb_count	; (bit 3: a full bomb stock)
	bne.s	.c4
	add.l	12(a0),d1
	addq.w	#1,d2
.c4:	cmp.w	#3,d2			; (bit 4: all three)
	bne.s	.c5
	add.l	16(a0),d1
.c5:	move.l	d1,bn_bonus
	move.l	#10000000,bn_place
	sf	stage_died		; ($AEE0)
	movem.l	(sp)+,d0-d3/a0
	rts

; bonus_flow: one tick of the bonus screen (d0 = controls, d7 = original frames).
; Uses d1-d3.
bonus_flow:
	move.w	d0,-(sp)
	moveq	#0,d1			; a button (pressed now): the rest at once ($80D8)
	btst	#JOY_FIRE,d0
	sne	d1
	move.b	bn_arm,d2
	and.b	d1,d2
	not.b	d1
	move.b	d1,bn_arm
	bra	.fd
.f:	addq.w	#1,gf_timer
	move.w	gf_timer,d1
	cmp.w	#BN_BLACK,d1
	bne.s	.n1
	st	blackout
	moveq	#16,d0
	bsr	fade_to
.n1:	cmp.w	#BN_JINGLE,d1
	bne.s	.n2
	move.w	#$30,d0
	bsr	snd_req
.n2:	tst.w	bn_end			; the count done: the end
	beq.s	.cnt
	cmp.w	bn_end,d1
	bne.s	.n3
	move.w	#$0A,d0			; ($3674)
	bsr	snd_req
.n3:	move.w	bn_end,d3
	add.w	#BN_NEXT,d3
	cmp.w	d3,d1
	blo	.fd
	bsr	stage_next
	bra	.x
.cnt:	cmp.w	#BN_TEXT,d1
	blo.s	.fd
	tst.b	d2			; a button: all at once
	beq.s	.nb
	sf	d2
	move.l	bn_bonus,d0
	clr.l	bn_bonus
	bsr	score_add
	move.w	#$CE,d0
	bsr	snd_req
	bra.s	.done
.nb:	cmp.w	#BN_COUNT,d1
	blo.s	.fd
	sub.w	#BN_COUNT,d1		; a step every BN_STEP frames
	ext.l	d1
	divu	#BN_STEP,d1
	swap	d1
	tst.w	d1
	bne.s	.fd
.pl:	move.l	bn_place,d3		; the highest place left ($8060)
	beq.s	.done
	cmp.l	bn_bonus,d3
	bls.s	.step
	divu.l	#10,d3
	move.l	d3,bn_place
	bra.s	.pl
.step:	sub.l	d3,bn_bonus
	move.l	d3,d0
	bsr	score_add
	move.w	#$CE,d0
	bsr	snd_req
	bra.s	.fd
.done:	move.w	gf_timer,d1
	addq.w	#BN_STEP,d1
	move.w	d1,bn_end
.fd:	dbra	d7,.f
.x:	move.w	(sp)+,d0
	rts

; stage_next: the next stage ($2F12): its file loaded, then READY and the fly-in
; (stages beyond the last one built: stage 1 again)
stage_next:
	movem.l	d0-d7/a0-a6,-(sp)
	move.w	stage_num,d0
	addq.w	#1,d0
	cmp.w	#VP_STAGES,d0
	bls.s	.l
	bsr	ending_begin		; after the last one: the ending ($3EE2)
	movem.l	(sp)+,d0-d7/a0-a6
	rts
.l:	bsr	stage_load
	bsr	area1_set		; its floor, palette and glyphs
	moveq	#0,d0
	bsr	fade_to
	clr.w	rs_point
	sf	mus_keep
	clr.b	snd_music
	sf	pl_gone
	bsr	restart_begin
	movem.l	(sp)+,d0-d7/a0-a6
	rts

; stage_first: stage 1 loaded again when another one is (after a game over).
; Preserves all registers.
stage_first:
	move.l	d0,-(sp)
	cmp.w	#1,stage_num
	beq.s	.x
	moveq	#1,d0
	bsr	stage_load
	bsr	stage_floor
.x:	move.l	(sp)+,d0
	rts

; draw_bonus: STAGE n CLEAR, CLEAR BONUS and the bonus left, screen a6
draw_bonus:
	movem.l	d0-d4/a2,-(sp)
	lea	bn_text,a2		; STAGE   CLEAR (big font, 2 columns each)
	moveq	#TX_CLEAR_X/8,d3
.c:	moveq	#0,d4
	move.b	(a2)+,d4
	bmi.s	.cd
	beq.s	.sp
	subq.w	#1,d4
	move.w	#TX_CLEAR_Y,d2
	bsr	big_glyph
.sp:	addq.w	#2,d3
	bra.s	.c
.cd:	move.w	stage_num,d4		; the stage number (palette 1)
	add.w	#(OG_BIGR0_0/4),d4
	moveq	#TX_SNUM_X/8,d3
	move.w	#TX_SNUM_Y,d2
	bsr	big_glyph
	lea	bn_cbonus,a2		; CLEAR BONUS
	moveq	#TX_CBONUS_X/8,d0
	move.w	#TX_CBONUS_Y,d2
.m:	moveq	#0,d1
	move.b	(a2)+,d1
	bmi.s	.num
	beq.s	.ms
	bsr	ov_glyph
.ms:	addq.w	#1,d0
	bra.s	.m
.num:	move.l	bn_bonus,d4		; the bonus: 8 digits, the first 6 blank while 0
	moveq	#TX_BONUS_X/8,d0
	move.w	#TX_BONUS_Y,d2
	move.l	#10000000,d3
	moveq	#0,d1			; (a digit shown)
.dg:	moveq	#0,d1
	cmp.l	d3,d4
	blo.s	.dz
.dc:	addq.w	#1,d1			; d1 = digit (by subtraction)
	sub.l	d3,d4
	cmp.l	d3,d4
	bhs.s	.dc
.dz:	tst.w	d1
	bne.s	.dsh
	cmp.l	#10,d3			; the last two always, else blank while 0
	bls.s	.dsh
	tst.b	bn_lead
	beq.s	.dn
.dsh:	st	bn_lead
	add.w	#OG_W0,d1
	bsr	ov_glyph
.dn:	addq.w	#1,d0
	divu.l	#10,d3
	bne.s	.dg
	sf	bn_lead
	movem.l	(sp)+,d0-d4/a2
	rts

; big_glyph: big character d4 (4 overlay glyphs from 4 x d4) at column d3, line
; d2 of the screen a6.  Preserves d2-d4.
big_glyph:
	move.w	d4,d1
	lsl.w	#2,d1
	move.w	d3,d0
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
	bsr	ov_glyph
	subq.w	#8,d2
	rts

; texts (BIG_CHARS index + 1, 0 = space; overlay glyphs)
bn_text:	dc.b	BIG_S+1,BIG_T+1,BIG_A+1,BIG_G+1,BIG_E+1,0,0,0
		dc.b	BIG_C+1,BIG_L+1,BIG_E+1,BIG_A+1,BIG_R+1,-1
bn_cbonus:	dc.b	OG_OC,OG_OL,OG_OE,OG_OA,OG_OR,0,OG_OB,OG_OO,OG_ON,OG_OU,OG_OS,-1
	even

	section	bss
fo_trail:	ds.b	PO_ENTRY	; the fly-away trail
bn_bonus:	ds.l	1		; the bonus left
bn_place:	ds.l	1		; the place counted (10^n)
fo_count:	ds.w	1
fo_speed:	ds.w	1
bn_end:		ds.w	1		; the frame of the count's end (0: counting)
stg_count:	ds.b	1		; counted objects left (a6+$5AAD)
stage_clear:	ds.b	1		; the stage is cleared (a6+$20)
stage_died:	ds.b	1		; a death in this stage (player +$59 bit 7)
pl_gone:	ds.b	1		; the ship has flown away
bn_arm:		ds.b	1
bn_lead:	ds.b	1
	even
	section	text
