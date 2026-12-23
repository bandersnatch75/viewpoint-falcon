; weapons.i - player weapons of Viewpoint, from the P-ROM (docs/analysis.md,
; "Player weapons"): main and charge shots ($9CB0, $A516, $A588, glows $A3D8),
; options ($A6E2, $A80C), shield ($AC68, $ACFA, $AD42), bombs ($9DB4, $9E54,
; $9EF4, $A0AC) and the hit test of the objects ($B73E, $CDC6, $BD02).
; All per original frame; coordinates v/u in 1/16 px, camera-relative.

; player object (shots, bombs, options, glows, shield)
PO_ACT		equ	0		; .b state: 0 free, 4 start, 8 active, $C impact/blast
PO_TYPE		equ	1		; .b shot type (4, 8, $C, $10, $14)
PO_COLL		equ	2		; .b collidable (+$0 bit 4)
PO_FLY		equ	3		; .b +$36: $FF flying, 0 touched
PO_V		equ	4
PO_U		equ	6
PO_HV		equ	8		; hit box half sizes (u: + flag nibble)
PO_HU		equ	10
PO_DMG		equ	12		; damage per test (+$3E)
PO_VV		equ	14		; velocity v, u
PO_VU		equ	16
PO_ANIM		equ	18		; .l animation table (anim_*, make_vp.py)
PO_AIDX		equ	22		; .w index in it
PO_FIELD	equ	24		; .b frame field (1-based, 0 none)
PO_FLIP		equ	25		; .b frame of the flipped half of the set
PO_HEAD		equ	26		; .b heading (missiles)
PO_CYC		equ	27		; .b exhaust cycle 0..11 (missiles)
PO_ID		equ	28		; .b missile id 1..16
PO_STEER	equ	29		; .b steering countdown
PO_TGT		equ	30		; .l target (enemy slot)
PO_SET		equ	34		; .l sprite set (offset in the buffer)
PO_LAT		equ	38		; .b follows the lateral camera
PO_SPEED	equ	39		; .b animation speed
PO_SPREAD	equ	40		; option: distance along u (+$42)
PO_SPTGT	equ	42		; option: its target (+$44)
PO_ENTRY	equ	44

SHOT_MAX	equ	18		; player shot pool (a6+$1848)
SHOT_NEED	equ	3		; free slots needed to fire
BOMB_SLOTS	equ	16		; bomb pool (a6+$13E6)
CHARGE_GLOW	equ	$0F		; charge counter: glow start / release threshold ($8567)
CHARGE_UNIT	equ	$14		; charge level unit (+$57), $0F with fast charge
CHARGE_UNITF	equ	$0F
CHARGE_FULL	equ	$4B		; charge counter: full-charge sound ($9D1C), with
CHARGE_FULLF	equ	$3C		; fast charge
SHOT_V0		equ	$80		; shot spawn: ship v + $80
SHOT_WALL	equ	$90		; shots explode beyond the floor side limits + $90
GLOW_DV		equ	$C0		; charge glow at ship v + $C0
OPT_DV		equ	-$20		; options: ship v - $20, u -+ spread
OPT_SPREAD0	equ	$20
OPT_SPREAD	equ	$180
OPT_STEP	equ	$10
BOMB1_V		equ	$A00		; bomb W: screen centre
BOMB2_DV	equ	$100		; bomb F: first link at ship v + $100 (+ next ones)
BOMB2_NEXT	equ	$C0
BOMB2_END	equ	$1200		; a link ending beyond this v ends the bomb
MISSILES	equ	16
MISSILE_SPD	equ	$3800		; ($8568)
MISSILE_STEER	equ	4
FLOOR_DV	equ	-8		; a6+$A0A: floor motion along v per frame

; --------------------------------------------------------------------------
; animations: tables length.w, loop.w (-1 none), event.w (-1 none), frames.b
; --------------------------------------------------------------------------

; anim_start: animation a1 for the object a0 (its first frame shown).
anim_start:
	move.l	a1,PO_ANIM(a0)
	clr.w	PO_AIDX(a0)
	move.b	6(a1),PO_FIELD(a0)
	move.b	#1,PO_SPEED(a0)
	rts

; anim_step: next original frame of the animation of a0: C set at its end
; (no loop), d0 = 1 when the event index is reached (else 0).  Uses d0-d1/a1.
anim_step:
	move.l	PO_ANIM(a0),a1
	moveq	#0,d1
	move.b	PO_SPEED(a0),d1
	add.w	PO_AIDX(a0),d1
	cmp.w	(a1),d1
	blo.s	.in
	move.w	2(a1),d0
	bmi.s	.end
	sub.w	(a1),d1
	add.w	d0,d1
.in:	move.w	d1,PO_AIDX(a0)
	move.b	6(a1,d1.w),PO_FIELD(a0)
	moveq	#0,d0
	cmp.w	4(a1),d1
	bne	.ne
	moveq	#1,d0
.ne:	andi.b	#$FE,ccr
	rts
.end:	ori.b	#1,ccr
	rts

; po_clear: clear the player object a0.  Uses d0.
po_clear:
	moveq	#PO_ENTRY/2-1,d0
.c:	clr.w	(a0)+
	dbra	d0,.c
	lea	-PO_ENTRY(a0),a0
	rts

; --------------------------------------------------------------------------
; weapons_start: no weapon (stage start); bomb stock F, H, W ($8834)
; --------------------------------------------------------------------------
weapons_start:
	movem.l	d0/a0,-(sp)
	lea	opt_pool,a0
	move.w	#(wp_end-opt_pool)/2-1,d0
.c:	clr.w	(a0)+
	dbra	d0,.c
	move.w	#SHOT_MAX,shot_free
	clr.b	charge_beep		; (+$6C: the player init, $86B0)
	move.w	#3,bomb_count
	move.l	#$02030100,bomb_types
	movem.l	(sp)+,d0/a0
	rts

; weapons_clear: nothing in flight (restart): shots, bombs, options, glows;
; the stock and the shield are kept.  Preserves all registers.
weapons_clear:
	movem.l	d0/a0,-(sp)
	lea	opt_pool,a0
	move.w	#(shield_obj-opt_pool)/2-1,d0
.c:	clr.w	(a0)+
	dbra	d0,.c
	move.w	#SHOT_MAX,shot_free
	clr.b	bomb_on
	clr.b	charge
	clr.b	glow_release
	clr.b	opt_fire
	clr.b	charge_beep
	movem.l	(sp)+,d0/a0
	rts

; --------------------------------------------------------------------------
; weapons_frame: one original frame of the player weapons (d0.b = controls):
; fire ($9CB0), bomb button ($9DB4), glows, options, shield, shots ($A588),
; bomb ($896E).  Preserves all registers.
; --------------------------------------------------------------------------
weapons_frame:
	movem.l	d0-d7/a0-a4,-(sp)
	move.b	d0,d7			; d7: controls
	tst.w	quit
	bne	.nofire
	bsr	fire_frame
	bsr	bomb_button
.nofire:	bsr	glows_frame
	bsr	options_frame
	bsr	shield_frame
	bsr	shots_frame
	move.b	bomb_on,d0
	beq	.out
	cmp.b	#1,d0
	bne	.b2
	bsr	bomb1_frame
	bra	.out
.b2:	cmp.b	#2,d0
	bne	.b3
	bsr	bomb2_frame
	bra	.out
.b3:	bsr	bomb3_frame
.out:	movem.l	(sp)+,d0-d7/a0-a4
	rts

; fire_frame ($9CB0): button A (d7 bit JOY_FIRE): a press fires a shot (and the
; options), holding it charges, releasing it after CHARGE_GLOW frames fires the
; charge shot (from the glow).
fire_frame:
	moveq	#0,d1			; d1: held, d2: new press (armed)
	btst	#JOY_FIRE,d7
	sne	d1
	move.b	fire_arm,d2
	and.b	d1,d2
	move.b	d1,d0
	not.b	d0
	or.b	d0,fire_arm
	move.b	charge,d0
	bne	.held
	tst.b	d2
	beq	.out
	clr.w	charge_lvl
	cmp.w	#SHOT_NEED,shot_free
	blo.s	.out
	clr.b	fire_arm
	st	opt_fire
	move.w	#$C2,d0			; the shot ($9CD4)
	bsr	snd_req
	moveq	#4,d0
	move.w	pl_v,d1
	add.w	#SHOT_V0,d1
	move.w	pl_u,d2
	bsr	shot_spawn
	move.b	#1,charge
.out:	rts
.held:	tst.b	d1
	bne	.still
	clr.b	charge			; released
	cmp.b	#CHARGE_GLOW,d0
	blo.s	.out
	st	glow_release
	move.w	#$C5,d0			; the charge shot ($9DAA)
	bra	snd_req
.still:	moveq	#CHARGE_FULL,d1		; fully charged: a sound every 15 frames
	tst.b	fast_charge		; ($9D1C)
	beq.s	.sf
	moveq	#CHARGE_FULLF,d1
.sf:	cmp.b	d1,d0
	blo.s	.sn
	tst.b	charge_beep
	bne.s	.sd
	move.b	#$E,charge_beep
	move.w	d0,-(sp)
	move.w	#$C4,d0			; ($9D42)
	bsr	snd_req
	move.w	(sp)+,d0
	bra.s	.sn
.sd:	subq.b	#1,charge_beep
.sn:	cmp.b	#$FE,d0
	beq	.s1
	addq.b	#1,d0
	move.b	d0,charge
.s1:	cmp.b	#CHARGE_GLOW,d0
	bne	.out
	lea	glow_pool,a0		; the charge glows start
	bsr	po_clear
	move.b	#4,PO_ACT(a0)
	move.l	#VP_SHOT,PO_SET(a0)
	lea	anim_glow0,a1
	move.b	#CHARGE_UNIT,charge_unit
	tst.b	fast_charge
	beq	.g0
	lea	anim_glow0f,a1
	move.b	#CHARGE_UNITF,charge_unit
.g0:	bsr	anim_start
	lea	PO_ENTRY(a0),a0
	bsr	po_clear
	move.b	#8,PO_ACT(a0)
	move.l	#VP_SHOT,PO_SET(a0)
	lea	anim_glow1,a1
	bsr	anim_start
	clr.b	glow_release
	rts

; glows_frame ($A3D8): the charge level rises (glow 0), the glows follow the
; ship; on release glow 0 fires the charge shot of the level reached.
glows_frame:
	lea	glow_pool,a0
	tst.b	PO_ACT(a0)
	beq	.out
	moveq	#0,d0			; glow 0: level += 1 up to 4 units
	move.b	charge_unit,d0
	lsl.w	#2,d0
	cmp.w	charge_lvl,d0
	bls.s	.lv
	tst.w	charge_lvl
	bne.s	.lup
	move.w	#$C3,d0			; the charge starts ($A468)
	bsr	snd_req
.lup:	addq.w	#1,charge_lvl
.lv:	moveq	#1,d6
.g:	move.w	pl_v,d0
	add.w	#GLOW_DV,d0
	move.w	d0,PO_V(a0)
	move.w	pl_u,PO_U(a0)
	tst.b	glow_release
	beq	.anim
	cmp.l	#glow_pool,a0
	bne	.free
	moveq	#4,d0			; type: 8, $C, $10, $14 by level
	moveq	#0,d1
	moveq	#0,d2
	move.b	charge_unit,d2
.ty:	addq.w	#4,d0
	add.w	d2,d1
	cmp.w	charge_lvl,d1
	blo.s	.ty
	move.w	pl_v,d1
	add.w	#SHOT_V0,d1
	move.w	pl_u,d2
	bsr	shot_spawn
.free:	clr.b	PO_ACT(a0)
	bra	.nx
.anim:	bsr	anim_step
.nx:	lea	PO_ENTRY(a0),a0
	dbra	d6,.g
	clr.b	glow_release
.out:	rts

; shot_spawn ($A516): shot type d0.w at v d1.w, u d2.w.  Preserves d3-d7/a0.
shot_spawn:
	movem.l	d0-d3/a0-a1,-(sp)
	lea	shot_pool,a0
	moveq	#SHOT_MAX-1,d3
.f:	tst.b	PO_ACT(a0)
	beq	.got
	lea	PO_ENTRY(a0),a0
	dbra	d3,.f
	bra	.out
.got:	subq.w	#1,shot_free
	move.w	d0,d3
	bsr	po_clear
	move.b	#8,PO_ACT(a0)
	move.b	d3,PO_TYPE(a0)
	st	PO_COLL(a0)
	st	PO_FLY(a0)
	st	PO_LAT(a0)
	move.w	d1,PO_V(a0)
	move.w	d2,PO_U(a0)
	move.l	#VP_SHOT,PO_SET(a0)
	lsl.w	#2,d3			; (type - 4) x 4: 16 bytes per type
	lea	shot_types-16,a1
	add.w	d3,a1
	move.w	(a1)+,PO_DMG(a0)
	move.w	(a1)+,PO_HV(a0)
	move.w	(a1)+,PO_HU(a0)
	move.w	(a1)+,PO_VV(a0)
	move.l	(a1),a1
	bsr	anim_start
.out:	movem.l	(sp)+,d0-d3/a0-a1
	rts

; shots_frame ($A588): flight (v += speed, explodes beyond the floor side
; limits), impact (moves with the floor), removal off the screen.
shots_frame:
	lea	shot_pool,a0
	moveq	#SHOT_MAX-1,d6
.s:	move.b	PO_ACT(a0),d0
	beq	.nx
	cmp.b	#8,d0
	bne	.imp
	move.w	PO_V(a0),d2		; side walls ($A6AA)
	ext.l	d2
	add.l	cam16,d2
	asr.l	#4,d2
	bsr	floor_limits
	move.w	PO_U(a0),d4
	add.w	lat16,d4
	sub.w	#SHOT_WALL,d2
	cmp.w	d2,d4
	blt.s	.hit
	add.w	#SHOT_WALL,d3
	cmp.w	d3,d4
	bgt.s	.hit
	tst.b	PO_FLY(a0)
	bne	.fly
.hit:	clr.b	PO_COLL(a0)		; impact animation, with the floor
	move.b	#$C,PO_ACT(a0)
	moveq	#0,d0
	move.b	PO_TYPE(a0),d0
	lsl.w	#2,d0
	lea	shot_types-16+12,a1
	move.l	(a1,d0.w),a1
	bsr	anim_start
	subq.w	#-FLOOR_DV,PO_V(a0)
	bra	.nx
.fly:	move.w	PO_VV(a0),d0
	add.w	d0,PO_V(a0)
	move.w	PO_V(a0),d0
	move.w	PO_U(a0),d1
	move.w	d0,d2			; off the screen: y8 >= $C00 or x16 >= $1300
	sub.w	d1,d2
	asr.w	#1,d2
	cmp.w	#$C00,d2
	bge.s	.rem
	add.w	d1,d0
	cmp.w	#$1300,d0
	bge.s	.rem
	bsr	anim_step
	bra	.nx
.imp:	subq.w	#-FLOOR_DV,PO_V(a0)
	bsr	anim_step
	bcc.s	.nx
.rem:	clr.b	PO_ACT(a0)
	clr.b	PO_COLL(a0)
	addq.w	#1,shot_free
.nx:	lea	PO_ENTRY(a0),a0
	dbra	d6,.s
	rts

; --------------------------------------------------------------------------
; options ($A6E2, $A80C): two satellites beside the ship, firing with it
; --------------------------------------------------------------------------

; options_add (item code 4): the options, or fast charge + a score bonus when
; they are already there (d0 = bonus count, else 0).  Preserves d1-d7/a0-a6.
options_add:
	movem.l	d1/a0-a1,-(sp)
	lea	opt_pool,a0
	tst.b	PO_ACT(a0)
	beq	.new
	st	fast_charge
	bsr	bonus_add
	bra	.out
.new:	moveq	#1,d1
	lea	anim_sat0,a1
.o:	bsr	po_clear
	move.b	#4,PO_ACT(a0)
	st	PO_COLL(a0)
	move.w	#1,PO_DMG(a0)
	move.w	#VP_BOX_OPTION_V,PO_HV(a0)
	move.w	#VP_BOX_OPTION_U,PO_HU(a0)
	move.w	#OPT_SPREAD0,PO_SPREAD(a0)
	move.w	#OPT_SPREAD,PO_SPTGT(a0)
	move.w	pl_v,PO_V(a0)
	move.w	pl_u,PO_U(a0)
	move.l	#VP_OPTION,PO_SET(a0)
	bsr	anim_start
	lea	PO_ENTRY(a0),a0
	lea	anim_sat1,a1
	dbra	d1,.o
	move.w	#$DC,d0			; the pickup ($A7F4)
	bsr	snd_req
	moveq	#0,d0
.out:	movem.l	(sp)+,d1/a0-a1
	rts

; options_frame ($A80C): fire with the ship, open up to their spread, follow
; the ship; after a death they close up, then drop as an option item.
options_frame:
	lea	opt_pool,a0
	moveq	#1,d6
.o:	move.b	PO_ACT(a0),d0
	beq	.nx
	cmp.b	#4,d0
	bne	.st8
	tst.b	opt_fire		; ($A9E2: from last frame's position)
	beq	.place
	moveq	#4,d0
	move.w	PO_V(a0),d1
	add.w	#SHOT_V0,d1
	move.w	PO_U(a0),d2
	bsr	shot_spawn
	bra	.place
.st8:	cmp.b	#8,d0
	bne	.stc
	bsr	.pl
	tst.w	PO_SPREAD(a0)
	bne	.nx
	move.b	#$C,PO_ACT(a0)
	bra	.nx
.stc:	tst.w	opt_pool+PO_ENTRY+PO_SPREAD	; both closed: the option item
	bne	.nx
	cmp.l	#opt_pool,a0
	bne	.drop
	movem.l	d0-d5,-(sp)
	move.w	stg_item_opt,d0
	moveq	#0,d1
	move.w	PO_U(a0),d2
	move.w	PO_V(a0),d3
	moveq	#0,d4
	moveq	#0,d5
	bsr	spawn_kind
	move.l	spawned,d0
	beq	.nosp
	move.l	a0,-(sp)
	move.l	d0,a0
	move.w	#ITEM_FREE,E_SUB(a0)
	moveq	#1,d0
	bsr	obj_anim
	move.l	(sp)+,a0
.nosp:	movem.l	(sp)+,d0-d5
.drop:	clr.b	opt_pool+PO_ACT
	clr.b	opt_pool+PO_ENTRY+PO_ACT
	bra	.nx
.place:	bsr	.pl
.nx:	lea	PO_ENTRY(a0),a0
	dbra	d6,.o
	clr.b	opt_fire
	rts
.pl:	move.w	PO_SPREAD(a0),d0	; place ($A954)
	cmp.w	PO_SPTGT(a0),d0
	beq	.p1
	blo.s	.pup
	sub.w	#OPT_STEP,d0
	bra	.p0
.pup:	add.w	#OPT_STEP,d0
.p0:	move.w	d0,PO_SPREAD(a0)
.p1:	move.w	pl_u,d1
	cmp.l	#opt_pool,a0
	bne	.p2
	neg.w	d0
.p2:	add.w	d0,d1
	move.w	d1,PO_U(a0)
	move.w	pl_v,d0
	add.w	#OPT_DV,d0
	move.w	d0,PO_V(a0)
	bra	anim_step

; --------------------------------------------------------------------------
; shield ($AC68, $ACFA, $AD42)
; --------------------------------------------------------------------------

; shield_add (item code 5): the shield, or a refill.  d0 = 0.
shield_add:
	movem.l	a0-a1,-(sp)
	lea	shield_obj,a0
	tst.b	PO_ACT(a0)
	bne	.refill
	bsr	po_clear
	move.b	#4,PO_ACT(a0)
	move.l	#VP_SHIELD,PO_SET(a0)
	lea	anim_shield,a1
	bsr	anim_start
.refill:	move.b	#1,PO_SPEED(a0)
	move.w	#VP_SHIELD_HITS,shield_hits
	move.w	#$DC,d0			; the pickup ($ACF0)
	bsr	snd_req
	moveq	#0,d0
	movem.l	(sp)+,a0-a1
	rts

; shield_frame ($ACFA): on the ship (drawn 2 px to the left).
shield_frame:
	lea	shield_obj,a0
	tst.b	PO_ACT(a0)
	beq	.out
	move.w	pl_v,PO_V(a0)
	move.w	pl_u,PO_U(a0)
	bsr	anim_step
.out:	rts

; player_touch ($AD42): the player is touched (enemy shot, object, crushed):
; the shield takes the hit, else the player dies when vulnerable.  d0 = -1
; absorbed, 0 not vulnerable, 1 killed.  Preserves the other registers.
player_touch:
	tst.b	shield_obj+PO_ACT
	beq	.noshd
	move.w	#$CD,d0			; the shield takes it ($AD7E)
	bsr	snd_req
	subq.w	#1,shield_hits
	bne	.left
	clr.b	shield_obj+PO_ACT
	bra	.abs
.left:	cmp.w	#2,shield_hits		; animation faster as it weakens
	bne	.l1
	move.b	#2,shield_obj+PO_SPEED
.l1:	cmp.w	#1,shield_hits
	bne	.abs
	move.b	#4,shield_obj+PO_SPEED
.abs:	moveq	#-1,d0
	rts
.noshd:	tst.w	invuln
	bne	.not
	tst.b	stage_clear
	bne	.not
	tst.w	quit
	bne	.not
	bsr	player_hit
	moveq	#1,d0
	rts
.not:	moveq	#0,d0
	rts

; weapons_death ($ADF0): the charge glows go, the options close up, fast
; charge and the bonus level are lost; bombs added up to 3 (H, F, W: $AA76,
; stage 1).  Preserves all registers.
weapons_death:
	movem.l	d0-d1/a0-a1,-(sp)
	clr.b	glow_pool+PO_ACT
	clr.b	glow_pool+PO_ENTRY+PO_ACT
	clr.b	charge
	lea	opt_pool,a0
	tst.b	PO_ACT(a0)
	beq	.noopt
	moveq	#1,d0
.o:	move.b	#8,PO_ACT(a0)
	clr.w	PO_SPTGT(a0)
	lea	PO_ENTRY(a0),a0
	dbra	d0,.o
.noopt:	clr.b	fast_charge
	clr.w	bonus_count
	lea	bomb_refill,a0
	lea	bomb_types,a1
.r:	move.w	bomb_count,d0
	cmp.w	#BOMB_MAX,d0
	bhs.s	.out
	move.b	(a0)+,(a1,d0.w)
	addq.w	#1,bomb_count
	bra	.r
.out:	movem.l	(sp)+,d0-d1/a0-a1
	rts

; --------------------------------------------------------------------------
; bombs ($9DB4)
; --------------------------------------------------------------------------

; bomb_button ($9DB4/$9DCA): a press of B fires the oldest bomb of the stock
; (lost while a bomb runs).
bomb_button:
	moveq	#0,d1
	btst	#JOY_BOMB,d7
	sne	d1
	move.b	bomb_arm,d2
	and.b	d1,d2
	not.b	d1
	or.b	d1,bomb_arm
	tst.b	d2
	beq	.out
	clr.b	bomb_arm
	tst.b	bomb_on
	bne	.out
	moveq	#0,d0
	move.b	bomb_types,d0
	beq	.out
	move.w	d0,-(sp)
	bsr	bomb_pop
	move.w	(sp)+,d0
	cmp.b	#1,d0
	beq	bomb1_start
	cmp.b	#2,d0
	beq	bomb2_start
	bra	bomb3_start
.out:	rts

; bomb_pop ($AB04): the oldest bomb leaves the stock.  Uses d0/a1.
bomb_pop:
	lea	bomb_types,a1
	move.b	1(a1),(a1)
	move.b	2(a1),1(a1)
	subq.w	#1,bomb_count
	move.w	bomb_count,d0
	clr.b	(a1,d0.w)
	rts

; bomb_obj: a0 = bomb slot d0.w cleared, collidable, set d1.l, damage d2.w,
; box d3.w (v), d4.w (u).  Uses d0.
bomb_obj:
	lea	bomb_pool,a0
	mulu	#PO_ENTRY,d0
	add.w	d0,a0
	bsr	po_clear
	st	PO_COLL(a0)
	move.l	d1,PO_SET(a0)
	move.w	d2,PO_DMG(a0)
	move.w	d3,PO_HV(a0)
	move.w	d4,PO_HU(a0)
	rts

; bomb W ($9DFA, $9E54): one explosion fixed at the screen centre
bomb1_start:
	move.b	#1,bomb_on
	moveq	#0,d0
	move.l	#VP_BOMB1,d1
	move.w	#VP_DMG_BOMB1,d2
	move.w	#VP_BOX_BOMB1_V,d3
	move.w	#VP_BOX_BOMB1_U,d4
	bsr	bomb_obj
	move.b	#8,PO_ACT(a0)
	move.w	#BOMB1_V,PO_V(a0)
	lea	anim_bomb1,a1
	move.w	#$CC,d0			; ($9E86)
	bsr	snd_req
	bra	anim_start
bomb1_frame:
	lea	bomb_pool,a0
	st	PO_FLY(a0)
	bsr	anim_step
	bcc.s	.out
	clr.b	PO_ACT(a0)
	clr.b	PO_COLL(a0)
	clr.b	bomb_on
.out:	rts

; bomb F ($9EC6, $9EF4): a fire wall across the floor, a chain of links
bomb2_start:
	move.b	#2,bomb_on
	lea	bomb_pool,a0
	moveq	#2,d1
.c:	bsr	po_clear
	lea	PO_ENTRY(a0),a0
	dbra	d1,.c
	lea	bomb_pool,a0
	move.w	pl_v,PO_V(a0)
	move.b	#4,PO_ACT(a0)
	rts
bomb2_frame:
	lea	bomb_pool,a0
	moveq	#2,d6
.l:	move.b	PO_ACT(a0),d0
	beq	.nx
	cmp.b	#4,d0
	bne	.run
	move.w	PO_V(a0),d5		; new link ($9F16): v + $100, world u 0
	move.l	a0,d0
	sub.l	#bomb_pool,d0
	divu	#PO_ENTRY,d0
	move.l	#VP_BOMB2,d1
	move.w	#VP_DMG_BOMB2,d2
	move.w	#VP_BOX_BOMB2_V,d3
	move.w	#VP_BOX_BOMB2_U,d4
	bsr	bomb_obj
	add.w	#BOMB2_DV,d5
	move.w	d5,PO_V(a0)
	move.w	lat16,d0
	neg.w	d0
	move.w	d0,PO_U(a0)
	st	PO_LAT(a0)
	move.b	#8,PO_ACT(a0)
	lea	anim_bomb2,a1
	bsr	anim_start
	move.w	#$CA,d0			; a link ($9F76)
	bsr	snd_req
.run:	st	PO_FLY(a0)
	subq.w	#-FLOOR_DV,PO_V(a0)
	bsr	anim_step
	bcs.s	.end
	tst.w	d0
	beq	.nx
	lea	bomb_pool,a2		; event: the next link $C0 further
	moveq	#2,d1
.f:	tst.b	PO_ACT(a2)
	beq	.fr
	lea	PO_ENTRY(a2),a2
	dbra	d1,.f
	bra	.nx
.fr:	move.b	#4,PO_ACT(a2)
	move.w	PO_V(a0),d0
	add.w	#BOMB2_NEXT+FLOOR_DV,d0
	move.w	d0,PO_V(a2)
	cmp.l	#bomb_pool,a2		; not slot 0: this link runs once more
	beq	.nx
	subq.w	#-FLOOR_DV,PO_V(a0)
	bsr	anim_step
	bra	.nx
.end:	clr.b	PO_ACT(a0)
	clr.b	PO_COLL(a0)
	cmp.w	#BOMB2_END,PO_V(a0)
	blo.s	.nx
	lea	bomb_pool,a0		; the front is far enough: the bomb ends
	clr.b	PO_ACT(a0)
	clr.b	PO_COLL(a0)
	clr.b	PO_ACT+PO_ENTRY(a0)
	clr.b	PO_COLL+PO_ENTRY(a0)
	clr.b	PO_ACT+2*PO_ENTRY(a0)
	clr.b	PO_COLL+2*PO_ENTRY(a0)
	clr.b	bomb_on
	rts
.nx:	lea	PO_ENTRY(a0),a0
	dbra	d6,.l
	rts

; bomb H ($A042, $A0AC): 16 homing missiles from the ship, blasts on contact
bomb3_start:
	move.b	#4,bomb_on
	move.w	#MISSILES,missiles
	moveq	#0,d5
.m:	move.w	d5,d0
	move.l	#VP_MISSILE,d1
	move.w	#VP_DMG_MISSILE,d2
	move.w	#VP_BOX_MISSILE_V,d3
	move.w	#VP_BOX_MISSILE_U,d4
	bsr	bomb_obj
	move.b	#8,PO_ACT(a0)
	st	PO_FLY(a0)
	st	PO_LAT(a0)
	move.b	d5,PO_ID(a0)
	addq.b	#1,PO_ID(a0)
	move.w	pl_v,PO_V(a0)
	move.w	pl_u,PO_U(a0)
	move.b	d5,d0
	lsl.b	#4,d0
	move.b	d0,PO_HEAD(a0)
	move.b	#MISSILE_STEER,PO_STEER(a0)
	bsr	missile_vel
	addq.w	#1,d5
	cmp.w	#MISSILES,d5
	blo.s	.m
	move.w	#$DB,d0			; three times ($A098)
	bsr	snd_req
	bsr	snd_req
	bra	snd_req

; missile_vel: velocity of the missile a0 from its heading.  Uses d0-d2/a2.
missile_vel:
	move.b	PO_HEAD(a0),d0
	bsr	vm_sincos
	muls	#MISSILE_SPD,d0
	muls	#MISSILE_SPD,d1
	swap	d0
	swap	d1
	move.w	d0,PO_VU(a0)
	move.w	d1,PO_VV(a0)
	rts

bomb3_frame:
	lea	bomb_pool,a0
	moveq	#MISSILES-1,d6
.l:	move.b	PO_ACT(a0),d0
	beq	.nx
	cmp.b	#8,d0
	bne	.blast
	tst.b	PO_FLY(a0)		; touched an object: blast
	beq	.hit
	subq.b	#1,PO_STEER(a0)
	bcc.s	.mv
	move.b	#MISSILE_STEER,PO_STEER(a0)
	bsr	missile_steer
.mv:	addq.b	#1,PO_CYC(a0)		; frame by heading ($A396)
	cmp.b	#12,PO_CYC(a0)
	blo.s	.c1
	clr.b	PO_CYC(a0)
.c1:	moveq	#0,d0
	move.b	PO_HEAD(a0),d0
	and.w	#$F8,d0
	lsr.w	#1,d0
	moveq	#3,d1
	and.b	PO_CYC(a0),d1
	or.w	d1,d0
	lea	missile_frames,a1
	move.b	(a1,d0.w),d0
	moveq	#0,d1
	tst.b	d0
	bpl.s	.nf
	moveq	#51,d1			; flipped frames follow in the set
.nf:	move.b	d1,PO_FLIP(a0)
	and.b	#$3F,d0
	move.b	d0,PO_FIELD(a0)
	move.w	PO_VV(a0),d0
	add.w	d0,PO_V(a0)
	move.w	PO_VU(a0),d0
	add.w	d0,PO_U(a0)
	move.w	PO_V(a0),d0		; off the screen
	move.w	PO_U(a0),d1
	move.w	d0,d2
	sub.w	d1,d2
	asr.w	#1,d2
	add.w	#$300,d2
	cmp.w	#$1200,d2
	bhs.s	.free
	add.w	d1,d0
	add.w	#$100,d0
	cmp.w	#$2000,d0
	bhs.s	.free
	bra	.nx
.hit:	bsr	missile_unlock
	move.w	#$CB,d0			; the blast ($A236)
	bsr	snd_req
	move.l	#VP_BLAST,PO_SET(a0)
	clr.b	PO_FLIP(a0)
	move.w	#VP_DMG_BLAST,PO_DMG(a0)
	move.b	#$C,PO_ACT(a0)
	lea	anim_blast,a1
	bsr	anim_start
	subq.w	#-FLOOR_DV,PO_V(a0)
	bra	.nx
.blast:	subq.w	#-FLOOR_DV,PO_V(a0)	; with the floor
	bsr	anim_step
	bcc.s	.nx
.free:	bsr	missile_unlock
	clr.b	PO_ACT(a0)
	clr.b	PO_COLL(a0)
	subq.w	#1,missiles
	bne	.nx
	clr.b	bomb_on
.nx:	lea	PO_ENTRY(a0),a0
	dbra	d6,.l
	rts

; missile_unlock: the missile a0 leaves its target.  Uses a1.
missile_unlock:
	move.l	PO_TGT(a0),d0
	beq	.out
	move.l	d0,a1
	tst.b	E_LOCKS(a1)
	beq	.c
	subq.b	#1,E_LOCKS(a1)
.c:	clr.l	PO_TGT(a0)
.out:	rts

; missile_steer ($A288, $A33C): target = the object with the fewest missiles
; (first slot), then turn towards it: under 14 angle units exactly, else 12-14.
missile_steer:
	movem.l	d0-d4/a1-a2,-(sp)
	move.l	PO_TGT(a0),d0
	beq	.pick
	move.l	d0,a1
	tst.w	E_ACT(a1)
	bne	.steer
	clr.l	PO_TGT(a0)
.pick:	lea	enemy_data,a1		; ($A288: list sorted by missiles on them)
	sub.l	a2,a2
	moveq	#127,d2
	moveq	#ENEMY_MAX-1,d1
.p:	tst.w	E_ACT(a1)
	beq	.pn
	moveq	#0,d3
	move.b	E_LOCKS(a1),d3
	cmp.w	d2,d3
	bhs.s	.pn
	move.w	d3,d2
	move.l	a1,a2
.pn:	lea	ENEMY_ENTRY(a1),a1
	dbra	d1,.p
	move.l	a2,d0
	beq	.out
	move.l	a2,a1
	addq.b	#1,E_LOCKS(a1)
	move.l	a1,PO_TGT(a0)
.steer:	move.w	E_V(a1),d1		; $A33C
	sub.w	PO_V(a0),d1
	move.w	E_U(a1),d2
	sub.w	PO_U(a0),d2
	bsr	vm_atan2
	sub.b	PO_HEAD(a0),d0
	lsl.w	#8,d0
	bmi.s	.neg
	cmp.w	#$E00,d0
	blt.s	.t
	move.w	d0,d1
	asr.w	#6,d1
	move.w	#$E00,d0
	sub.w	d1,d0
	bra	.t
.neg:	cmp.w	#-$E00,d0
	bgt.s	.t
	move.w	d0,d1
	asr.w	#6,d1
	move.w	#-$E00,d0
	sub.w	d1,d0
.t:	asr.w	#8,d0
	add.b	d0,PO_HEAD(a0)
	bsr	missile_vel
.out:	movem.l	(sp)+,d0-d4/a1-a2
	rts

; --------------------------------------------------------------------------
; box_test ($BD02): self at d0 v, d1 u, half sizes d2 v, d3 u; other at d4 v,
; d5 u, half sizes d6 v, d7 u (u halves: + flag nibbles).  d4 = 1 and d6 =
; flag nibble when they overlap (u: -(sum + $10) < du < sum, v: |dv| < sum),
; else d4 = 0.  Uses d4-d7.
; --------------------------------------------------------------------------
box_test:
	add.w	d3,d7
	sub.w	d1,d5
	bmi.s	.un
	cmp.w	d7,d5
	bhs.s	.no
	bra	.v
.un:	eor.w	#$FFF0,d7
	cmp.w	d7,d5
	bls.s	.no
.v:	add.w	d2,d6
	sub.w	d0,d4
	bpl.s	.vp
	neg.w	d4
.vp:	cmp.w	d6,d4
	bhs.s	.no
	moveq	#$F,d6
	and.w	d7,d6
	moveq	#1,d4
	rts
.no:	moveq	#0,d4
	rts

; obj_boxes: a3 = box list (count.w, then dv du hv hu) of the object a0 (kind
; a2) for its frame shown, Z set when it has none.  Uses d0, a1.
obj_boxes:
	bsr	vm_shown
	tst.w	d0
	bne	.f
	moveq	#1,d0
.f:	cmp.w	KT_NFR(a2),d0
	bls.s	.g
	move.w	KT_NFR(a2),d0
.g:	subq.w	#1,d0
	lsl.w	#2,d0
	move.l	KT_BOXT(a2),a3
	move.l	(a3,d0.w),a3
	tst.w	(a3)
	rts

; obj_hit ($CDC6 / $B73E): the object a0 (kind a2) against the player (contact
; kills it, solid boxes push it), the options, the shots and the bombs: their
; damage is summed; gate fans spin, capsules break, the others lose hit points
; (every other test).  Preserves all registers.
obj_hit:
	tst.b	E_FLASH(a0)		; hit flash ($CDC6: +$29)
	beq.s	.nfl
	subq.b	#1,E_FLASH(a0)
.nfl:	btst	#VF_KILL,E_VFLAGS(a0)	; removed by its script ($CECE): a part
	beq.s	.nkill			;  leaves the chain (a first part: the
	tst.l	E_PARENT(a0)		;  object loop removes it)
	beq.s	.quick
	move.l	a1,-(sp)
	move.l	a0,a1
	bsr	remove_part
	move.l	(sp)+,a1
	rts
.nkill:	btst	#VF_DYING,E_VFLAGS(a0)	; on its death path ($CDEA): no hits
	bne.s	.quick
	cmp.b	#8,KT_STATE(a2)		; items: only $BACE
	beq.s	.quick
	cmp.w	#ITEM_HELD,E_SUB(a0)	; (an item's sub-states: 8 and up; a chain's
	bhs.s	.quick			;  head keeps 1 there, run_chain)
	movem.l	d0/a1/a3,-(sp)		; (quick exits first: other frame, no box)
	move.b	KT_STATE(a2),d0
	cmp.b	#5,d0			; fans and capsules: $B73E every frame
	beq.s	.box
	cmp.b	#7,d0
	beq.s	.box
	bchg	#0,hit_toggle		; ($CDF6: every object toggles, boxes or not)
	beq.s	.q2
.box:	bsr	obj_boxes
	bne.s	.every
.q2:	movem.l	(sp)+,d0/a1/a3
.quick:	rts
.every:	movem.l	d1-d7/a2/a4,-(sp)	; (d0/a1/a3 saved above)
	ifd	HITCOUNT		; (test: per kind 0-15, tests at $380.w, hits at $3A0.w)
	move.w	E_KIND(a0),d1
	cmp.w	#16,d1
	bhs.s	.hc0
	add.w	d1,d1
	lea	$380.w,a4
	addq.w	#1,(a4,d1.w)
.hc0:
	endc
	move.w	(a3)+,d0
	subq.w	#1,d0
	move.w	d0,hit_nbox
	move.l	a3,hit_boxes
	clr.w	hit_dmg
	clr.w	hit_flags
	clr.l	hit_last
	ifd	OPT_HIT			; (variant: a one-box object outside the box of all the
	tst.w	hit_nbox		;  colliders, hit_union, is hit by none of them)
	bne.s	.full
	move.w	E_V(a0),d1
	add.w	(a3),d1
	move.w	4(a3),d2
	move.w	d1,d3
	add.w	d2,d3
	cmp.w	hu_vmin,d3
	blt	.out
	sub.w	d2,d1
	cmp.w	hu_vmax,d1
	bgt	.out
	move.w	E_U(a0),d1
	add.w	2(a3),d1
	move.w	6(a3),d2
	move.w	d1,d3
	add.w	d2,d3
	cmp.w	hu_umin,d3
	blt	.out
	sub.w	d2,d1
	cmp.w	hu_umax,d1
	bgt	.out
.full:
	endc
	; the player ($B752, when vulnerable): solid boxes push it, others kill it
	tst.w	quit
	bne	.opts
	tst.w	invuln
	bne	.opts
	tst.b	stage_clear		; (cleared: a6+$1E bit 1, $BB46)
	bne	.opts
	tst.b	pl_dead
	bne	.opts
	move.w	pl_v,d4
	move.w	pl_u,d5
	move.w	#VP_BOX_PLAYER_V,d6
	move.w	#VP_BOX_PLAYER_U,d7
	bsr	hit_boxes_test
	tst.w	d4
	beq	.opts
	btst	#1,d6
	beq	.touch
	bsr	solid_push
	bra	.opts
.touch:	bsr	player_touch
	bra	.out
.opts:	tst.b	opt_pool+PO_ACT		; options ($B82C): 1 each
	beq.s	.nopt
	lea	opt_pool,a4
	lea	2*PO_ENTRY(a4),a1
	bsr	hit_pool
.nopt:	cmp.w	#SHOT_MAX,shot_free	; shots ($B8BC)
	beq.s	.nshot
	lea	shot_pool,a4
	lea	SHOT_MAX*PO_ENTRY(a4),a1
	bsr	hit_pool
.nshot:	tst.b	bomb_on			; bombs ($B914)
	beq.s	.nbomb
	lea	bomb_pool,a4
	lea	BOMB_SLOTS*PO_ENTRY(a4),a1
	bsr	hit_pool
.nbomb:
	tst.w	hit_flags
	beq	.out
	ifd	HITCOUNT
	move.w	E_KIND(a0),d1
	cmp.w	#16,d1
	bhs.s	.hc1
	add.w	d1,d1
	lea	$3A0.w,a4
	addq.w	#1,(a4,d1.w)
.hc1:
	endc
	move.w	hit_dmg,d0
	move.b	KT_STATE(a2),d1
	cmp.b	#5,d1
	beq	.fan
	cmp.b	#7,d1
	beq	.kill
	cmp.b	#6,d1
	beq	.out
	tst.w	E_HP(a0)		; $CE1C: indestructible, armoured part
	beq	.out
	btst	#0,hit_flags+1
	bne	.out
	tst.b	KT_BIG(a2)		; (+$75 bit 7: damage x2)
	beq	.nb
	add.w	d0,d0
.nb:	sub.w	d0,E_HP(a0)
	bhi	.flash
	clr.w	E_HP(a0)
.kill:	move.l	a0,a1			; destroyed: score, explosion
	bsr	destroy_part
	move.l	#SCORE_INC,d0
	bsr	score_add
	bra	.out
.fan:	cmp.w	#1,d0			; gate fan ($D9A2): spin by the damage
	bls.s	.f1
	lsr.w	#2,d0
.f1:	move.l	E_ATAB(a0),a3
	mulu	2(a3),d0
	move.l	hit_last,a1
	move.w	PO_U(a1),d1
	cmp.w	E_U(a0),d1
	blt.s	.f2
	neg.w	d0
.f2:	add.w	d0,E_SPIN(a0)
.out:	movem.l	(sp)+,d1-d7/a2/a4
	movem.l	(sp)+,d0/a1/a3
	rts
.flash:	move.b	#3,E_FLASH(a0)		; still alive ($CEBA): white for 3 frames,
	bset	#0,E_FBITS(a0)		;  every other one (dl_enemy)
	bra.s	.out

	ifd	OPT_HIT
HU_MARGIN	equ	$100		; (wide: the u halves carry flag nibbles, box_test's -$10)
; hit_union: hu_vmin..hu_vmax, hu_umin..hu_umax: the boxes of the player, the options, the shots and
; the bombs that collide, widened: an object outside cannot touch any of them (obj_hit).  Once a
; tick, before the objects (the player and its weapons have moved).  Preserves all registers.
hit_union:
	movem.l	d0-d5/a0-a1,-(sp)
	move.w	#$7FFF,d2		; v min, max; u min, max
	move.w	#-$8000,d3
	move.w	#$7FFF,d4
	move.w	#-$8000,d5
	move.w	pl_v,d0			; the player (always)
	move.w	#VP_BOX_PLAYER_V,d1
	bsr.s	.v
	move.w	pl_u,d0
	move.w	#VP_BOX_PLAYER_U,d1
	bsr.s	.u
	lea	opt_pool,a0
	lea	2*PO_ENTRY(a0),a1
	bsr.s	.pool
	lea	shot_pool,a0		; shots and bombs (contiguous)
	lea	(SHOT_MAX+BOMB_SLOTS)*PO_ENTRY(a0),a1
	bsr.s	.pool
	move.w	d2,hu_vmin
	move.w	d3,hu_vmax
	move.w	d4,hu_umin
	move.w	d5,hu_umax
	movem.l	(sp)+,d0-d5/a0-a1
	rts
.pool:	tst.b	PO_COLL(a0)
	beq.s	.pn
	move.w	PO_V(a0),d0
	move.w	PO_HV(a0),d1
	bsr.s	.v
	move.w	PO_U(a0),d0
	move.w	PO_HU(a0),d1
	bsr.s	.u
.pn:	lea	PO_ENTRY(a0),a0
	cmp.l	a1,a0
	blo.s	.pool
	rts
.v:	add.w	#HU_MARGIN,d1		; v +- (half + margin)
	sub.w	d1,d0
	cmp.w	d2,d0
	bge.s	.v1
	move.w	d0,d2
.v1:	add.w	d1,d0
	add.w	d1,d0
	cmp.w	d3,d0
	ble.s	.v2
	move.w	d0,d3
.v2:	rts
.u:	add.w	#HU_MARGIN,d1
	sub.w	d1,d0
	cmp.w	d4,d0
	bge.s	.u1
	move.w	d0,d4
.u1:	add.w	d1,d0
	add.w	d1,d0
	cmp.w	d5,d0
	ble.s	.u2
	move.w	d0,d5
.u2:	rts
	endc

; hit_boxes_test: does any box of the object a0 overlap the box d4 v, d5 u,
; d6 hv, d7 hu?  d4 = 1 and d6 = flag nibble when so.  Uses d0-d7, a3.
hit_boxes_test:
	move.l	hit_boxes,a3
	tst.w	hit_nbox
	bne.s	.multi
	move.w	E_V(a0),d0		; one box (most objects)
	add.w	(a3)+,d0
	move.w	E_U(a0),d1
	add.w	(a3)+,d1
	move.w	(a3)+,d2
	move.w	(a3),d3
	bra	box_test
.multi:	movem.w	d4-d7,hit_other
	move.w	hit_nbox,d3
.b:	move.w	E_V(a0),d0
	add.w	(a3)+,d0
	move.w	E_U(a0),d1
	add.w	(a3)+,d1
	move.w	(a3)+,d2
	move.w	d3,-(sp)
	move.w	(a3)+,d3
	movem.w	hit_other,d4-d7
	bsr	box_test
	move.w	(sp)+,d3
	tst.w	d4
	dbne	d3,.b
	rts

; hit_pool: the player objects a4 (up to a1) touching the object a0 add
; their damage; shots stop unless they pierce, bombs are told.  Uses d0-d7, a3.
; One box (most objects): its place once, box_test inline (the same arithmetic).
hit_pool:
	tst.w	hit_nbox
	bne.s	.multi
	move.l	hit_boxes,a3
	move.w	E_V(a0),d0
	add.w	(a3)+,d0
	move.w	E_U(a0),d1
	add.w	(a3)+,d1
	move.w	(a3)+,d2
	move.w	(a3),d3
.s:	tst.b	PO_COLL(a4)
	beq.s	.sn
	move.w	PO_HU(a4),d7		; u: -(sum + $10) < du < sum
	add.w	d3,d7
	move.w	PO_U(a4),d5
	sub.w	d1,d5
	bmi.s	.su
	cmp.w	d7,d5
	bhs.s	.sn
	bra.s	.sv
.su:	eor.w	#$FFF0,d7
	cmp.w	d7,d5
	bls.s	.sn
.sv:	move.w	PO_HV(a4),d6		; v: |dv| < sum
	add.w	d2,d6
	move.w	PO_V(a4),d4
	sub.w	d0,d4
	bpl.s	.sp
	neg.w	d4
.sp:	cmp.w	d6,d4
	bhs.s	.sn
	moveq	#$F,d6			; (flag nibble)
	and.w	d7,d6
	bsr.s	hit_one
.sn:	lea	PO_ENTRY(a4),a4
	cmp.l	a1,a4
	blo.s	.s
	rts
.multi:
.p:	tst.b	PO_COLL(a4)
	beq.s	.nx
	move.w	PO_V(a4),d4
	move.w	PO_U(a4),d5
	move.w	PO_HV(a4),d6
	move.w	PO_HU(a4),d7
	bsr	hit_boxes_test
	tst.w	d4
	beq.s	.nx
	bsr.s	hit_one
.nx:	lea	PO_ENTRY(a4),a4
	cmp.l	a1,a4
	blo.s	.p
	rts

; hit_one: the player object a4 touches the object a0 (d6: flag nibble): its damage; a shot
; stops unless it pierces, a bomb is told.  Uses d4, d6.
hit_one:
	move.l	a4,hit_last
	or.w	#$8000,d6
	or.w	d6,hit_flags
	move.w	PO_DMG(a4),d4
	add.w	d4,hit_dmg
	cmp.l	#shot_pool,a4
	blo.s	.x
	cmp.l	#shot_pool+SHOT_MAX*PO_ENTRY,a4
	bhs.s	.bomb
	tst.w	E_HP(a0)		; a shot stops unless its damage is over
	beq.s	.stop			; the hit points left (pierces)
	btst	#0,d6
	bne.s	.stop
	cmp.w	E_HP(a0),d4
	bhi.s	.x
.stop:	clr.b	PO_FLY(a4)
	clr.b	PO_COLL(a4)
	rts
.bomb:	clr.b	PO_FLY(a4)		; (+$36: the missile blasts)
.x:	rts

; solid_push: the player overlaps a solid box (d0 v, d1 u, d2 hv, d3 hu: the
; last tested) of the object a0: pushed to the u side when within $50 of it,
; else back along v (killed when pushed below v $80, $9906).  Approximates the
; flags +$6B / +$66 of $B752 used by $979E and $98D2.  Uses d0-d7.
solid_push:
	ifd	OPT_HIT			; (the player moves: hit_union no longer holds this tick)
	move.w	#-$8000,hu_vmin
	move.w	#$7FFF,hu_vmax
	move.w	#-$8000,hu_umin
	move.w	#$7FFF,hu_umax
	endc
	move.w	#VP_BOX_PLAYER_U,d7
	add.w	d3,d7
	and.w	#$FFF0,d7		; d7: sum of the u halves
	move.w	pl_u,d5
	sub.w	d1,d5			; du
	bmi.s	.un
	move.w	d7,d4
	sub.w	d5,d4
	cmp.w	#$50,d4
	bgt.s	.v
	add.w	d7,d1
	move.w	d1,pl_u
	rts
.un:	move.w	d7,d4
	add.w	d5,d4
	cmp.w	#$50,d4
	bgt.s	.v
	sub.w	d7,d1
	move.w	d1,pl_u
	rts
.v:	add.w	#VP_BOX_PLAYER_V,d2
	cmp.w	pl_v,d0
	ble.s	.behind
	sub.w	d2,d0
	move.w	d0,pl_v
	cmp.w	#PL_V_MIN,d0
	bge.s	.out
	move.w	#PL_V_MIN,pl_v
	bsr	player_touch		; crushed against it by the scroll
	rts
.behind:	add.w	d2,d0
	move.w	d0,pl_v
.out:	rts

; eshot_block ($BB46): the enemy shot a0 hits the player (player_touch), an
; option, an active bomb W or F, or an indestructible object: Z clear when it
; must go.  Preserves d0-d3/a0.
eshot_block:
	movem.l	d0-d7/a1-a4,-(sp)
	move.l	E_BOXT(a0),d0		; the boxes of its graphic's frame field
	beq.s	.def			;  ($BB46: +$38; none: harmless, $BCF8)
	move.l	d0,a3
	moveq	#0,d0
	move.b	E_FIELD(a0),d0
	bne.s	.f1
	moveq	#1,d0
.f1:	cmp.w	(a3),d0
	bls.s	.f2
	move.w	(a3),d0
.f2:	move.l	(a3,d0.w*4),a3		; (+4 - 4: the table after nfr.w, 0.w)
	move.w	(a3)+,d0
	beq.s	.none
	subq.w	#1,d0
.box:	move.w	d0,-(sp)
	move.l	a3,-(sp)
	move.w	E_V(a0),d0
	add.w	(a3)+,d0
	move.w	E_U(a0),d1
	add.w	(a3)+,d1
	move.w	(a3)+,d2
	move.w	(a3),d3
	bsr.s	.one
	move.l	(sp)+,a3
	addq.l	#8,a3
	tst.w	d0
	bne.s	.got
	move.w	(sp)+,d0
	dbra	d0,.box
.none:	moveq	#0,d0
	bra.s	.ret
.got:	addq.l	#2,sp
	moveq	#1,d0
.ret:	movem.l	(sp)+,d0-d7/a1-a4
	rts
.def:	move.w	E_V(a0),d0		; (no table: the common shot's box)
	move.w	E_U(a0),d1
	move.w	#VP_BOX_ESHOT_V,d2
	move.w	#VP_BOX_ESHOT_U,d3
	bsr.s	.one
	tst.w	d0
	bra.s	.ret
; .one: the box d0 v, d1 u, d2 hv, d3 hu: d0.w = 1 when it hits (and must go)
.one:	movem.l	d1-d7/a1-a4,-(sp)
	tst.w	quit
	bne	.opt
	tst.b	pl_dead
	bne	.opt
	move.w	pl_v,d4
	move.w	pl_u,d5
	move.w	#VP_BOX_PLAYER_V,d6
	move.w	#VP_BOX_PLAYER_U,d7
	bsr	box_test
	tst.w	d4
	beq	.opt
	bsr	player_touch
	bra	.yes
.opt:	lea	opt_pool,a4
	moveq	#1,d5
	bsr	.pool
	bne	.yes
	move.b	bomb_on,d4
	and.b	#3,d4
	beq	.objs
	lea	bomb_pool,a4
	moveq	#2,d5
	bsr	.pool
	bne	.yes
.objs:	lea	enemy_data,a1		; objects with +$3E = $FFFF
	moveq	#ENEMY_MAX-1,d5
.ob:	tst.w	E_ACT(a1)
	beq	.obn
	tst.w	E_HP(a1)
	bne	.obn
	movem.l	d0-d3/d5/a0-a1,-(sp)
	move.l	a1,a0
	move.w	E_KIND(a0),d4
	lsl.w	#KT_SHIFT,d4
	lea	kind_table,a2
	add.w	d4,a2
	bsr	obj_boxes
	beq	.obno
	cmp.b	#8,KT_STATE(a2)
	beq	.obno
	move.w	(a3)+,d4
	subq.w	#1,d4
	move.w	d4,hit_nbox
	move.l	a3,hit_boxes
	movem.l	(sp),d0-d3
	move.w	d0,d4			; the shot as the other box
	move.w	d1,d5
	move.w	d2,d6
	move.w	d3,d7
	bsr	hit_boxes_test
	bra	.obr
.obno:	moveq	#0,d4
.obr:	movem.l	(sp)+,d0-d3/d5/a0-a1
	tst.w	d4
	bne	.yes
.obn:	lea	ENEMY_ENTRY(a1),a1
	dbra	d5,.ob
	moveq	#0,d0
	bra	.out
.yes:	moveq	#1,d0
.out:	movem.l	(sp)+,d1-d7/a1-a4
	rts
.pool:	tst.b	PO_COLL(a4)		; any of a4 (d5 + 1) over the shot?
	beq	.pn
	move.w	PO_V(a4),d4
	move.w	PO_U(a4),d6
	exg	d5,d6
	move.w	d6,-(sp)
	move.w	PO_HV(a4),d6
	move.w	PO_HU(a4),d7
	bsr	box_test
	move.w	(sp)+,d5
	tst.w	d4
	bne	.pr
.pn:	lea	PO_ENTRY(a4),a4
	dbra	d5,.pool
	moveq	#0,d4
.pr:	tst.w	d4
	rts

; --------------------------------------------------------------------------
; data
; --------------------------------------------------------------------------
; per shot type (4, 8, $C, $10, $14): damage, box v, box u, speed, flight and
; impact animations ($2002C, $18400, $A5F4, $AF3C, $B058)
shot_types:
	dc.w	VP_DMG_SHOT,VP_BOX_SHOT_V,VP_BOX_SHOT_U,$60
	dc.l	anim_shot,anim_shot_imp
	dc.w	VP_DMG_CHARGE1,VP_BOX_CHARGE12_V,VP_BOX_CHARGE12_U,$50
	dc.l	anim_charge12,anim_charge_imp
	dc.w	VP_DMG_CHARGE2,VP_BOX_CHARGE12_V,VP_BOX_CHARGE12_U,$50
	dc.l	anim_charge12,anim_charge_imp
	dc.w	VP_DMG_CHARGE3,VP_BOX_CHARGE34_V,VP_BOX_CHARGE34_U,$50
	dc.l	anim_charge34,anim_charge_imp
	dc.w	VP_DMG_CHARGE4,VP_BOX_CHARGE34_V,VP_BOX_CHARGE34_U,$50
	dc.l	anim_charge34,anim_charge_imp
bomb_refill:	dc.b	3,2,1,0		; $85CE: H, F, W
