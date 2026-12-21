; pathvm.i - object behaviours, animation scripts and path bytecode of the
; original (68030 port of tools-py/vp_paths.py, the reference checked in MAME).
; See docs/analysis.md, "Path bytecode".
;
; vm_frame runs one original frame of the object a0 (enemy slot, E_* fields):
; behaviour (animator), path interpreter + motion primitive, camera motion.
; Globals: vm_rom (ROM bytecode copy), vm_trig (atan/sincos tables),
; vm_pv / vm_pu (player v, u for the tests), vm_spawn (shot spawn hook).

; Enemy slot (ENEMY_ENTRY bytes): display and game fields, then the state of
; the original object (offsets of the original in brackets)
E_X		equ	0		; screen anchor x.w, y.w
E_Y		equ	2
E_ACT		equ	4		; 0 free, 1 not yet seen, 2 seen
E_KIND		equ	6		; index in kind_table
E_U		equ	8		; u.w, v.w in 1/16 px, camera-relative (+$18, +$16)
E_V		equ	10
E_PC		equ	12		; path bytecode pointer (0: no path)
E_APTR		equ	16		; animation script pointer
E_ATAB		equ	20		; animation table of the type
E_STACK		equ	24		; gosub return addresses (3 longs, +$6E)
E_VELV		equ	36		; velocity (+$2E, +$30)
E_VELU		equ	38
E_ACCV		equ	40		; acceleration, or sin/cos for arcs (+$32, +$34)
E_ACCU		equ	42
E_ANGLE		equ	44		; heading, angle in the high byte (+$54)
E_RADIUS	equ	46		; arc radius (+$58)
E_ARCL		equ	48		; arc length left (+$5C)
E_ARCK		equ	50		; arc angle factor (+$5A)
E_COUNT		equ	52		; motion frames left (+$52)
E_T6A		equ	54		; timer (+$6A)
E_AGE		equ	56		; ticks since the spawn
E_VARS		equ	58		; 8 script variables (+$76)
E_SPEED		equ	66		; speed (+$56)
E_RAMP		equ	67		; speed ramp step, target (+$5E, +$5F)
E_RAMPTO	equ	68
E_MOTION	equ	69		; motion primitive x 4 (+$49)
E_VFLAGS	equ	70		; VF_* below (+$1)
E_OFLAGS	equ	71		; object flags (+$0)
E_MIRROR	equ	72		; mirror bits (+$75)
E_T69		equ	73		; timer (+$69)
E_C68		equ	74		; wait counter (+$68)
E_SP		equ	75		; gosub depth x 4 (+$6C)
E_BEH		equ	76		; behaviour of the type (0, 1, 6, $0A)
E_TIMER		equ	77		; animator timer, rate (+$26, +$27)
E_RATE		equ	78
E_CNT28		equ	79		; animation loop counter (+$28)
E_FIELD		equ	80		; frame shown (1-based, 0 none)
E_DIR		equ	81		; directional entry (negative animation index)
E_FRAME		equ	82		; set index drawn ($FF none)
E_FLAGS1	equ	83		; object flags +$1 (bit 0: moves with the floor)
E_HP		equ	84		; hit points (word; 0: not destroyed by shots)
E_OFFV		equ	86		; part of a composite: offset v, u from the
E_OFFU		equ	88		; first part (+$2A, +$2C)
E_PARENT	equ	90		; first part (0: this is one)
E_CHILD		equ	94		; next part (+$44)
E_F43		equ	98		; object byte +$43 (a6+$5AAA while it runs)
E_T78		equ	100		; half-health threshold (+$78)
E_LINK		equ	102		; held object (+$44 of gates and capsules), long
E_SPIN		equ	106		; gate fan: spin speed (+$2E)
E_PUSH		equ	108		; gate wall: u push of this frame (+$30)
E_LO		equ	110		; gate wall: world u range of the shown posts (+$2A)
E_HI		equ	112
E_LIM		equ	114		; gate wall: limit of its world u (+$34)
E_SUB		equ	116		; item: sub-state (+$3C: 8 held, $C free)
E_MASK		equ	118		; gate wall: shown posts (bit per post)
E_PARAM		equ	120		; record param (+$41)
E_LOCKS		equ	122		; .b missiles of a bomb H on it (+$7B)
E_ANIMW		equ	124		; animation frame word kept (+$26: behaviours 3, 8, 9)
E_TGTV		equ	126		; motion 7: the target v, u (+$32, +$34)
E_TGTU		equ	128
E_SERIAL	equ	130		; spawn serial (+$74, a6+$5AAC): attached shots
E_DEATH		equ	132		; .l death path (+$4E, op $30: run at the kill, $CE74)
E_FLASH		equ	136		; .b hit flash: original frames left (+$29, $CEBA)
E_FBITS		equ	137		; .b bit 0: hit since the last picture, bit 1: drawn white
E_BOXT		equ	138		; .l enemy shot: hit boxes of its graphic (SHOTBOX: nfr.w,
					;  0.w, a box list per frame field)
ENEMY_ENTRY	equ	142

VM_DIFFICULTY	equ	1		; a6+$A during stage 1 (measured in MAME)

VF_DYING	equ	0		; E_VFLAGS: on its death path, no more hits (+$57 bit 5)
VF_DIR		equ	1		; E_VFLAGS: directional frame (E_DIR) shown
VF_CHILD	equ	2		; part of a composite (placed by its first part)
VF_KILL		equ	3		; removed at its next hit test (op $31: +$57 bit 6)
VF_RUN		equ	6		; motion running (orig +$1 bit 6)
VF_RAMPEND	equ	7		; ramp end ends the motion (orig +$1 bit 7)
OF_ANIMEND	equ	0		; E_OFLAGS (orig +$0): animation ended
TRIG_ATAN_BASE	equ	0		; vm_trig = copy of $11026..: 8 base angles
TRIG_ATAN	equ	$10		; ratio table ($11036)
TRIG_SIN	equ	$46E		; quarter-wave table ($11494): sin, cos x 4096

; --------------------------------------------------------------------------
; vm_frame: one original frame of object a0.  Preserves all registers.
; --------------------------------------------------------------------------
vm_frame:
	movem.l	d0-d7/a1-a4,-(sp)
	bsr.s	vm_frame_raw
	movem.l	(sp)+,d0-d7/a1-a4
	rts

; vm_frame_raw: the same, registers not preserved (but a0).
vm_frame_raw:
	bsr	vm_beh
	tst.l	E_PC(a0)
	beq	.np
	bsr	vm_tick
.np:	btst	#VF_CHILD,E_VFLAGS(a0)	; ground objects move with the floor
	bne	.nd			; (flying ones only follow the lateral
	btst	#0,E_FLAGS1(a0)		; camera, handled by the caller)
	beq	.nd
	subq.w	#CAMERA_DV,E_V(a0)
.nd:	rts

; vm_init: start the object a0 (cleared slot, E_U/E_V/E_PC/E_ATAB set) of the
; kind a2 (kind_table entry): object script of the type ($5A3A).
vm_init:
	movem.l	d0-d7/a1-a4,-(sp)
	move.w	#1,E_COUNT(a0)
	move.b	KT_FLAGS(a2),E_FLAGS1(a0)
	move.w	KT_HP(a2),d0
	lsr.w	#1,d0
	move.w	d0,E_T78(a0)
	move.b	KT_BEH(a2),E_BEH(a0)
	move.b	KT_FIELD(a2),d0
	move.b	d0,E_FIELD(a0)
	move.b	E_BEH(a0),d1		; behaviour init ($E510)
	cmp.b	#6,d1			; 6, 7, $0A: the animation of the frame field
	beq	.anim
	cmp.b	#7,d1
	beq	.anim
	cmp.b	#$0A,d1
	beq	.anim
	cmp.b	#2,d1			; 2, 4 ($E5BC): no heading frame yet
	beq.s	.hd
	cmp.b	#4,d1
	beq.s	.hd
	cmp.b	#3,d1			; 3, 5, 8, 9 ($E5F0): animation 0
	beq.s	.a0
	cmp.b	#5,d1
	beq.s	.a0
	cmp.b	#8,d1
	beq.s	.a0
	cmp.b	#9,d1
	beq.s	.a0
	cmp.b	#1,d1
	bne	.done
	move.l	E_ATAB(a0),E_APTR(a0)	; behaviour 1: the table is the script
	move.b	#1,E_TIMER(a0)
	move.b	#1,E_RATE(a0)
	bsr	vm_beh
	bra	.done
.anim:	and.w	#$FF,d0			; (unsigned: $E6AC, $E71C)
	bsr	vm_set_anim_u
	bra.s	.done
.hd:	bset	#5,E_OFLAGS(a0)
	move.w	#$FF00,E_ANIMW(a0)
	bra.s	.done
.a0:	moveq	#0,d0
	bsr	vm_set_anim
	bset	#5,E_OFLAGS(a0)
.done:	movem.l	(sp)+,d0-d7/a1-a4
	rts

; vm_shown: d0.w = frame field shown (1-based, 0 = none).  Uses a1.
vm_shown:
	btst	#VF_DIR,E_VFLAGS(a0)
	bne	.dir
	moveq	#0,d0
	move.b	E_FIELD(a0),d0
	rts
.dir:	move.l	E_ATAB(a0),a1
	move.b	E_DIR(a0),d0
	ext.w	d0
	add.w	d0,d0
	add.w	d0,a1
	add.w	(a1),a1
	moveq	#0,d0
	move.b	E_ANGLE(a0),d0
	and.w	#$F8,d0
	lsr.w	#2,d0
	move.b	1(a1,d0.w),d0
	and.w	#$FF,d0
	rts

; --------------------------------------------------------------------------
; Animation ($5AC0) and behaviours ($E51A/$E54C)
; --------------------------------------------------------------------------

; vm_set_anim: d0.b = animation index (negative: directional frame)
vm_set_anim:
	ext.w	d0
	bmi	vm_set_dir
vm_set_anim_u:				; (d0.w >= 0: an animation index)
	move.l	E_ATAB(a0),a1
	add.w	d0,d0
	add.w	d0,a1
	add.w	(a1),a1
	move.l	a1,E_APTR(a0)
	move.b	#1,E_TIMER(a0)
	move.b	#1,E_RATE(a0)
	bclr	#VF_DIR,E_VFLAGS(a0)
	and.b	#$DE,E_OFLAGS(a0)
	rts
vm_set_dir:	move.b	d0,E_DIR(a0)
	bset	#VF_DIR,E_VFLAGS(a0)
	bset	#5,E_OFLAGS(a0)
	rts

; vm_anim_tick: d4.b = carry (move or end), d1.w = new frame (0 none),
; d2.w = move word.  Uses d0, d3, d5-d7, a1.
vm_anim_tick:
	moveq	#0,d4
	moveq	#0,d1
	moveq	#0,d2
	moveq	#0,d0
	move.b	E_RATE(a0),d0
	beq	.rts
	moveq	#0,d3
	move.b	E_TIMER(a0),d3
	sub.w	d0,d3
	ble	.fetch
	move.b	d3,E_TIMER(a0)
.rts:	rts
.fetch:	moveq	#0,d6			; recursion depth
vm_anim_fetch:
	move.l	E_APTR(a0),a1
	moveq	#63,d7
.lp:	move.w	(a1),d0
	beq	.none			; 0: stop (pointer kept)
	cmp.w	#$F000,d0
	bhs	.cmd
	move.b	d0,E_TIMER(a0)		; duration.b, then the frame word
	move.w	2(a1),d1
	addq.l	#4,a1
	move.l	a1,E_APTR(a0)
	moveq	#0,d4
	rts
.cmd:	bne	.notend
	clr.b	E_RATE(a0)		; $F000: end
	bset	#OF_ANIMEND,E_OFLAGS(a0)
	moveq	#1,d4
	moveq	#0,d1
	move.w	#-$8000,d2
	rts
.notend:
	move.w	d0,d3
	lsr.w	#8,d3			; d3 = $Fx, d0 = nn
	and.w	#$FF,d0
	cmp.b	#$F1,d3
	bne	.f2
	move.w	2(a1),d3		; jump
	lea	2(a1,d3.w),a1
	move.l	a1,E_APTR(a0)
	dbra	d7,.lp
	bra	.none
.f2:	cmp.b	#$F2,d3
	bne	.f3
	move.w	2(a1),d2		; move d2, wait nn
	addq.l	#4,a1
	move.l	a1,E_APTR(a0)
	move.b	d0,E_TIMER(a0)
	moveq	#0,d1
	tst.b	d0
	bne	.f2r
	cmp.w	#4,d6
	bhs	.f2r
	move.w	d2,-(sp)		; nn = 0: fetch the next entry too
	addq.w	#1,d6
	bsr	vm_anim_fetch
	subq.w	#1,d6
	move.w	(sp)+,d2
.f2r:	moveq	#1,d4
	rts
.f3:	cmp.b	#$F3,d3
	bne	.f4
	move.b	3(a1),E_CNT28(a0)	; loop counter
	addq.l	#4,a1
	bra	.tail
.f4:	cmp.b	#$F4,d3
	bne	.f5
	subq.b	#1,E_CNT28(a0)		; counted loop
	beq	.f4e
	move.w	2(a1),d3
	lea	2(a1,d3.w),a1
	bra	.tail
.f4e:	addq.l	#4,a1
	bra	.tail
.f5:	cmp.b	#$F5,d3
	bne	.f6
	movem.l	d0-d2/a1,-(sp)		; spawn (shot): 4 words
	movem.w	2(a1),d0-d3
	bsr	vm_spawn_shot
	movem.l	(sp)+,d0-d2/a1
	lea	10(a1),a1
	bra	.tail
.f6:	cmp.b	#$F6,d3
	blo	.none
	cmp.b	#$F7,d3
	bhi	.none
	bne.s	.f6p
	move.w	2(a1),d3		; $F7 sound.w ($5BEC)
	beq.s	.f6p
	exg	d0,d3
	bsr	snd_req
	exg	d0,d3
.f6p:	addq.l	#4,a1			; $F6 palette, $F7 sound
.tail:	move.l	a1,E_APTR(a0)
	move.b	d0,E_TIMER(a0)
	bne	.none
	dbra	d7,.lp
.none:	moveq	#0,d1
	moveq	#0,d4
	rts

; vm_apply_move: d2.w = animation move word (beh 6 / $0A)
vm_apply_move:
	cmp.w	#-$4000,d2
	bge	.mv
	cmp.b	#$0A,E_BEH(a0)
	bne	.rts
	move.w	d2,d3
	and.w	#$7F00,d3
	cmp.w	#$0200,d3
	bne	.rts
	move.b	d2,E_ANGLE(a0)		; set the heading (angle high byte)
.rts:	rts
.mv:	move.w	d2,d3
	asr.w	#4,d3
	and.w	#$FFF0,d3
	add.w	d3,E_V(a0)
	ext.w	d2
	lsl.w	#4,d2
	add.w	d2,E_U(a0)
	rts

; vm_beh: behaviour update ($E546: 0 none, 1 animation, 2 frame by heading (32
; directions), 3 animation + 32 directions, 4 frame by heading (64), 6 animation +
; moves, 7 as 6, 8 as 3, 9 animation + 64 directions (7-9: the animation rate from
; the speed), $0A animation with directional frames + moves)
vm_beh:
	move.b	E_BEH(a0),d0
	beq	.rts
	cmp.b	#4,d0
	beq	.b4
	cmp.b	#2,d0
	beq	.b2
	cmp.b	#7,d0			; 7-9 ($E6CC, $E60C, $E66E): rate = |speed| / 8 + 1
	blo.s	.nr
	cmp.b	#9,d0
	bhi.s	.nr
	move.b	E_SPEED(a0),d1
	bpl.s	.sp
	neg.b	d1
.sp:	lsr.b	#3,d1
	addq.b	#1,d1
	move.b	d1,E_RATE(a0)
.nr:	bsr	vm_anim_tick
	move.b	E_BEH(a0),d0
	cmp.b	#3,d0			; 3, 8: base frame + 32 directions, 9: + 64
	beq.s	.b3
	cmp.b	#8,d0
	beq.s	.b3
	cmp.b	#9,d0
	beq	.b9
	cmp.b	#7,d0
	beq	.b6
	move.b	E_BEH(a0),d0
	cmp.b	#1,d0
	bne	.b6
	tst.b	d4
	bne	.rts
	tst.w	d1
	beq	.rts
	move.b	d1,E_FIELD(a0)
.rts:	rts
.b6:	cmp.b	#6,d0
	bne	.b10
	tst.w	d1
	beq	.b6m
	move.b	d1,E_FIELD(a0)
.b6m:	tst.b	d4
	beq	.rts
	bra	vm_apply_move
.b10:	cmp.b	#$0A,d0
	bne	.rts
	tst.w	d1
	beq	.b6m
	bpl	.b10p
	move.b	d1,E_DIR(a0)
	bset	#VF_DIR,E_VFLAGS(a0)
	bra	.b6m
.b10p:	bclr	#VF_DIR,E_VFLAGS(a0)
	move.b	d1,E_FIELD(a0)
	bra	.b6m
.b3:	tst.w	d1			; ($E61C) a new frame word: the base kept
	beq.s	.b3k
	move.w	d1,E_ANIMW(a0)
.b3k:	moveq	#0,d0
	move.b	E_ANGLE(a0),d0
	and.w	#$F8,d0
	lsr.w	#2,d0
.b3f:	add.w	E_ANIMW(a0),d0
	move.l	E_ATAB(a0),a1
	move.b	3(a1,d0.w),E_FIELD(a0)
	bclr	#VF_DIR,E_VFLAGS(a0)
	rts
.b9:	tst.w	d1			; ($E66E) 64 directions
	beq.s	.b9k
	move.w	d1,E_ANIMW(a0)
.b9k:	moveq	#0,d0
	move.b	E_ANGLE(a0),d0
	and.w	#$FC,d0
	lsr.w	#1,d0
	bra.s	.b3f
.b2:	moveq	#0,d0			; 2 ($E5CA): frame by heading, 32 directions,
	move.b	E_ANGLE(a0),d0		; when it changes (kept in E_ANIMW)
	and.w	#$F8,d0
	lsr.w	#2,d0
	cmp.w	E_ANIMW(a0),d0
	beq.s	.b2x
	move.w	d0,E_ANIMW(a0)
	move.l	E_ATAB(a0),a1
	move.b	1(a1,d0.w),E_FIELD(a0)
	bclr	#VF_DIR,E_VFLAGS(a0)
.b2x:	rts
.b4:	moveq	#0,d0			; 4 ($E64A): frame by heading, 64 directions
	move.b	E_ANGLE(a0),d0
	and.w	#$FC,d0
	lsr.w	#1,d0
	move.l	E_ATAB(a0),a1
	move.b	1(a1,d0.w),E_FIELD(a0)
	bclr	#VF_DIR,E_VFLAGS(a0)
	rts

; --------------------------------------------------------------------------
; Trigonometry of the ROM
; --------------------------------------------------------------------------

; vm_sincos ($11438): d0.b angle -> d0.w sin, d1.w cos (x 256).  Uses d2, a2.
vm_sincos:
	move.l	vm_trig,a2
	lea	TRIG_SIN(a2),a2
	and.w	#$FF,d0
	move.w	d0,d2
	lsl.w	#6,d2
	btst	#7,d0
	bne	.h
	btst	#6,d0
	bne	.q1
	and.w	#$FFC,d2
	move.w	(a2,d2.w),d0
	move.w	2(a2,d2.w),d1
	bra	.done
.q1:	neg.w	d2
	and.w	#$1FFC,d2
	move.w	(a2,d2.w),d0
	move.w	2(a2,d2.w),d1
	neg.w	d1
	bra	.done
.h:	btst	#6,d0
	bne	.q3
	and.w	#$FFC,d2
	move.w	(a2,d2.w),d0
	neg.w	d0
	move.w	2(a2,d2.w),d1
	neg.w	d1
	bra	.done
.q3:	neg.w	d2
	and.w	#$1FFC,d2
	move.w	(a2,d2.w),d0
	neg.w	d0
	move.w	2(a2,d2.w),d1
.done:	asr.w	#4,d0
	asr.w	#4,d1
	rts

; vm_atan2 ($10FC6): d1.w = dv, d2.w = du -> d0.w = angle byte (0 = +v,
; $40 = +u).  Uses d1-d3, a2.
vm_atan2:
	moveq	#0,d3
	tst.w	d1
	bpl	.a
	or.w	#2,d3
	neg.w	d1
.a:	tst.w	d2
	bpl	.b
	or.w	#4,d3
	neg.w	d2
.b:	cmp.w	d1,d2
	blo	.div
	bne	.sw
.full:	move.w	#$400,d2
	bra	.tab
.sw:	or.w	#8,d3
	exg	d1,d2
.div:	swap	d2
	clr.w	d2
	divu.w	d1,d2
	add.w	#$40,d2
	bcs	.full
	and.w	#$FF80,d2
	lsr.w	#6,d2
.tab:	move.l	vm_trig,a2
	move.w	TRIG_ATAN(a2,d2.w),d2
	move.w	TRIG_ATAN_BASE(a2,d3.w),d0
	bmi	.neg
	add.w	d2,d0
	bra	.fin
.neg:	sub.w	d2,d0
.fin:	and.w	#$FFF,d0
	lsr.w	#4,d0
	rts

; --------------------------------------------------------------------------
; Path interpreter ($F06C): runs opcodes until one yields (motion step)
; --------------------------------------------------------------------------
vm_tick:
	tst.b	E_T69(a0)
	beq	.t1
	subq.b	#1,E_T69(a0)
.t1:	tst.w	E_T6A(a0)
	beq	.t2
	subq.w	#1,E_T6A(a0)
.t2:	move.l	E_PC(a0),a1
	moveq	#63,d7			; (guard: 64 opcodes without a yield)
.op:	moveq	#0,d0
	move.b	(a1),d0
	bmi	.test
	cmp.w	#$35,d0
	bhi	.halt
	add.w	d0,d0
	move.w	.jt(pc,d0.w),d0
	jmp	.jt(pc,d0.w)
.jt:	dc.w	.op00-.jt,.op01-.jt,.op02-.jt,.op03-.jt,.halt-.jt,.op05-.jt
	dc.w	.op06-.jt,.op07-.jt
	dcb.w	$0E-8,.halt-.jt
	dc.w	.op0e-.jt,.op0f-.jt,.op10-.jt,.op11-.jt,.op12-.jt,.op13-.jt
	dc.w	.op14-.jt,.op15-.jt,.op16-.jt,.op17-.jt,.op18-.jt
	dc.w	.op19-.jt
	dcb.w	$20-$1A,.halt-.jt
	dc.w	.op20-.jt,.op21-.jt,.op22-.jt,.op23-.jt,.op24-.jt,.op25-.jt
	dc.w	.op26-.jt,.op27-.jt,.op28-.jt,.op29-.jt,.op2a-.jt,.op2b-.jt
	dc.w	.op2c-.jt,.op2d-.jt,.op2e-.jt,.op2f-.jt,.op30-.jt,.op31-.jt
	dc.w	.op32-.jt,.op33-.jt,.op34-.jt,.op35-.jt

.next:	move.l	a1,E_PC(a0)		; continue with the next opcode
.cont:	dbra	d7,.op			; (tests and $FF jumps keep E_PC: a yield
					; right after one runs the test again)
.halt:	move.l	a1,E_PC(a0)		; unknown opcode / guard: stay here
.yield:	bra	vm_step

.op00:	moveq	#0,d0			; motion: wait for the current one, start cmd
	move.b	1(a1),d0
	bne	.o0a
	bra	.yield			; 00 00: keep moving for ever (pc stays)
.o0a:	btst	#VF_RUN,E_VFLAGS(a0)
	beq	.o0s
	tst.w	E_COUNT(a0)
	beq	.yield
	subq.w	#1,E_COUNT(a0)
	bne	.yield
	bclr	#VF_RUN,E_VFLAGS(a0)
.o0s:	addq.l	#2,a1
	bsr	vm_setup
	move.l	a1,E_PC(a0)
	bset	#VF_RUN,E_VFLAGS(a0)
	bra	.yield
.op01:	move.b	1(a1),E_C68(a0)		; set +$68, yield
	addq.l	#2,a1
	move.l	a1,E_PC(a0)
	bra	.yield
.op02:	move.b	1(a1),E_T69(a0)
	addq.l	#2,a1
	bra	.next
.op03:	move.w	2(a1),E_T6A(a0)
	addq.l	#4,a1
	bra	.next
.op05:	move.w	d0,-(sp)		; sound.b ($F2FE)
	moveq	#0,d0
	move.b	1(a1),d0
	bsr	snd_req
	move.w	(sp)+,d0
	addq.l	#2,a1
	bra	.next
.op06:	movem.l	d7/a1,-(sp)		; spawn (shot): 4 words
	movem.w	2(a1),d0-d3
	bsr	vm_spawn_shot
	movem.l	(sp)+,d7/a1
	lea	10(a1),a1
	bra	.next
.op07:	addq.l	#2,a1
	move.l	a1,E_PC(a0)
	bra	.yield
.op19:	move.b	1(a1),d0		; mirror
	addq.l	#2,a1
	bpl	.o19x
	and.b	#$F8,E_MIRROR(a0)
	bra	.next
.o19x:	eor.b	d0,E_MIRROR(a0)
	bra	.next
.op20:	move.w	2(a1),d0		; goto (pc not stored, like tests)
	lea	2(a1,d0.w),a1
	bra	.cont
.op21:	moveq	#0,d0			; gosub (3 levels)
	move.b	E_SP(a0),d0
	cmp.w	#3*4,d0
	bhs	.halt
	lea	4(a1),a2
	move.l	a2,E_STACK(a0,d0.w)
	addq.b	#4,E_SP(a0)
	move.w	2(a1),d0
	lea	2(a1,d0.w),a1
	bra	.next
.op22:	moveq	#0,d0			; return
	move.b	E_SP(a0),d0
	beq	.halt
	subq.w	#4,d0
	move.b	d0,E_SP(a0)
	move.l	E_STACK(a0,d0.w),a1
	bra	.next
.op24:	move.b	E_C68(a0),d0		; wait +$68 frames
	beq	.yield
	subq.b	#1,d0
	move.b	d0,E_C68(a0)
	bne	.yield
	addq.l	#2,a1
	bra	.next
.op26:	move.b	1(a1),d0		; animation
	addq.l	#2,a1
	move.l	a1,-(sp)
	bsr	vm_set_anim
	move.l	(sp)+,a1
	bra	.next
.op27:	move.b	E_OFLAGS(a0),d0		; wait until flags & m == v (low nibble)
	and.b	2(a1),d0
	and.b	#15,d0
	move.b	3(a1),d1
	and.b	#15,d1
	cmp.b	d1,d0
	bne	.yield
	addq.l	#4,a1
	bra	.cont			; (pc not stored)
.op28:	move.w	vm_pv,d1		; turn towards the player (max step)
	sub.w	E_V(a0),d1
	move.w	vm_pu,d2
	sub.w	E_U(a0),d2
	move.l	a1,-(sp)
	bsr	vm_atan2
	move.l	(sp)+,a1
	moveq	#0,d1
	move.b	1(a1),d1		; lim
	addq.l	#2,a1
	move.b	E_ANGLE(a0),d2		; $F62E: a full step, none when closer
	tst.b	d1
	beq	.o28s
	cmp.b	d2,d0
	beq	.o28n
	bmi	.o28m
	add.b	d1,d2
	cmp.b	d2,d0
	bmi	.o28n
	move.b	d2,d0
	bra	.o28s
.o28m:	sub.b	d1,d2
	cmp.b	d2,d0
	bpl	.o28n
	move.b	d2,d0
.o28s:	move.b	d0,E_ANGLE(a0)
.o28n:	bra	.cont			; (pc not stored)
.op29:	move.w	#1,E_COUNT(a0)		; end the motion
	addq.l	#2,a1
	bra	.cont			; (pc not stored)
.op2a:	tst.b	1(a1)			; yield (stay if 0)
	beq	.yield
	addq.l	#2,a1
	move.l	a1,E_PC(a0)
	bra	.yield
.op2b:	tst.b	1(a1)			; +$1 bit 0 (moves with the floor) = (b == 0)
	seq	d0
	and.b	#1,d0
	and.b	#$FE,E_FLAGS1(a0)
	or.b	d0,E_FLAGS1(a0)
	addq.l	#2,a1
	bra	.next
.op2c:	btst	#VF_RUN,E_VFLAGS(a0)	; wait for the end of the motion
	beq	.o2cs
	tst.w	E_COUNT(a0)
	beq	.yield
	subq.w	#1,E_COUNT(a0)
	bne	.yield
	bclr	#VF_RUN,E_VFLAGS(a0)
.o2cs:	addq.l	#2,a1
	bra	.next
.op2d:	moveq	#7,d0			; variable = value
	and.b	1(a1),d0
	move.b	3(a1),E_VARS(a0,d0.w)
	addq.l	#4,a1
	bra	.next
.op2e:	moveq	#7,d0			; variable += value
	and.b	1(a1),d0
	move.b	3(a1),d1
	add.b	d1,E_VARS(a0,d0.w)
	addq.l	#4,a1
	bra	.next
.op2f:	addq.l	#2,a1			; $DFCE: spawn a record (8 bytes)
	movem.l	d7/a1,-(sp)
	bsr	vm_spawn_record
	movem.l	(sp)+,d7/a1
	addq.l	#8,a1
	cmp.b	#$FF,-1(a1)
	bne	.next
	addq.l	#2,a1
	bra	.next
.op30:	move.b	2(a1),d0		; death path ($F6DC: +$4E), run at the kill
	lsl.w	#8,d0			;  ($CE74, destroy_part)
	move.b	3(a1),d0
	swap	d0
	move.b	4(a1),d0
	lsl.w	#8,d0
	move.b	5(a1),d0
	add.l	vm_rombias,d0
	move.l	d0,E_DEATH(a0)
	addq.l	#6,a1
	bra	.next
.op31:	addq.l	#2,a1			; remove ($F6E8: +$57 bit 6, the next hit
	move.l	a1,E_PC(a0)		;  test, $CECE, removes the object), yield
	bset	#VF_KILL,E_VFLAGS(a0)
	rts
.op33:	move.b	1(a1),d0		; +$1 |= b
	or.b	d0,E_FLAGS1(a0)
	addq.l	#2,a1
	bra	.next
.op34:	move.b	1(a1),d0		; +$1 &= b
	and.b	d0,E_FLAGS1(a0)
	addq.l	#2,a1
	bra	.next
.op35:	addq.l	#2,a1			; $E860: debris of the graphic
	move.l	a1,-(sp)
	bsr	vm_debris
	move.l	(sp)+,a1
	bra	.next
.op32:	moveq	#0,d0			; formation flag op: set, add, or, and, eor
	move.b	2(a1),d0
	lea	form_flags,a2
	add.w	d0,a2
	move.b	3(a1),d1
	move.b	1(a1),d0
	addq.l	#4,a1
	cmp.b	#4,d0
	beq	.o32a
	bhi	.o32b
	move.b	d1,(a2)
	bra	.next
.o32a:	add.b	d1,(a2)
	bra	.next
.o32b:	cmp.b	#12,d0
	beq	.o32n
	bhi	.o32e
	or.b	d1,(a2)
	bra	.next
.o32n:	and.b	d1,(a2)
	bra	.next
.o32e:	cmp.b	#16,d0
	bne	.next
	eor.b	d1,(a2)
	bra	.next
; immediate moves $0E-$16 (pc not stored)
.op0e:	move.b	1(a1),d0		; v += b, u += vel u
	ext.w	d0
	btst	#0,E_MIRROR(a0)
	beq	.o0e
	neg.w	d0
.o0e:	add.w	d0,E_V(a0)
	move.w	E_VELU(a0),d0
	add.w	d0,E_U(a0)
	addq.l	#2,a1
	bra	.cont
.op0f:	move.b	1(a1),d0		; u += b, v += vel v
	ext.w	d0
	btst	#1,E_MIRROR(a0)
	beq	.o0f
	neg.w	d0
.o0f:	add.w	d0,E_U(a0)
	move.w	E_VELV(a0),d0
	add.w	d0,E_V(a0)
	addq.l	#2,a1
	bra	.cont
.op10:	move.b	1(a1),d0		; vel v += b, move
	ext.w	d0
	btst	#0,E_MIRROR(a0)
	beq	.o10
	neg.w	d0
.o10:	add.w	d0,E_VELV(a0)
	bra	.omove
.op11:	move.b	1(a1),d0		; vel u += b, move
	ext.w	d0
	btst	#1,E_MIRROR(a0)
	beq	.o11
	neg.w	d0
.o11:	add.w	d0,E_VELU(a0)
.omove:	move.w	E_VELV(a0),d0
	add.w	d0,E_V(a0)
	move.w	E_VELU(a0),d0
	add.w	d0,E_U(a0)
	addq.l	#2,a1
	bra	.cont
.op12:	move.b	1(a1),d0		; accelerate along an angle (both on v)
	ext.w	d0
	bsr	vm_mirror_angle
	move.l	a1,-(sp)
	bsr	vm_sincos
	move.l	(sp)+,a1
	move.w	2(a1),d2
	muls.w	d2,d1
	muls.w	d2,d0
	swap	d1
	swap	d0
	add.w	E_VELV(a0),d1
	add.w	E_VELU(a0),d0
	move.w	d1,E_VELV(a0)
	move.w	d0,E_VELU(a0)
	add.w	d1,E_V(a0)
	add.w	d0,E_V(a0)
	addq.l	#4,a1
	bra	.cont
.op13:	move.b	1(a1),d0		; v +- b towards the player
	ext.w	d0
	move.w	vm_pv,d1
	cmp.w	E_V(a0),d1
	bge	.o13
	neg.w	d0
.o13:	add.w	d0,E_V(a0)
	addq.l	#2,a1
	bra	.cont
.op14:	move.b	1(a1),d0		; u +- b towards the player
	ext.w	d0
	move.w	vm_pu,d1
	cmp.w	E_U(a0),d1
	bge	.o14
	neg.w	d0
.o14:	add.w	d0,E_U(a0)
	addq.l	#2,a1
	bra	.cont
.op15:	move.w	vm_pv,d1		; move towards the player by w / 256
	sub.w	E_V(a0),d1
	move.w	vm_pu,d2
	sub.w	E_U(a0),d2
	move.l	a1,-(sp)
	bsr	vm_atan2
	bsr	vm_sincos
	move.l	(sp)+,a1
	add.b	1(a1),d0		; (add.b to the sine, as the original)
	move.w	2(a1),d2
	muls.w	d2,d0
	muls.w	d2,d1
	asr.l	#8,d0
	asr.l	#8,d1
	add.w	d1,E_V(a0)
	add.w	d0,E_U(a0)
	addq.l	#4,a1
	bra	.cont
.op16:	addq.l	#2,a1			; target player (one player game)
	bra	.cont
.op17:	move.b	1(a1),d0		; +$43 |= b
	or.b	d0,E_F43(a0)
	addq.l	#2,a1
	bra	.next
.op18:	move.b	1(a1),d0		; +$43 &= ~b
	not.b	d0
	and.b	d0,E_F43(a0)
	addq.l	#2,a1
	bra	.next
.op23:	move.b	1(a1),E_C68(a0)		; +$68 = b (no yield)
	addq.l	#2,a1
	bra	.next
.op25:	moveq	#0,d0			; animation by heading: angle x n / 256 + base
	move.b	E_ANGLE(a0),d0
	lsl.w	#8,d0
	move.b	1(a1),d1
	ext.w	d1
	mulu.w	d1,d0
	swap	d0
	add.w	2(a1),d0
	addq.l	#4,a1
	move.l	a1,-(sp)
	bsr	vm_set_anim
	move.l	(sp)+,a1
	bra	.next
	bra	.next

.test:	cmp.b	#$FF,d0
	bne	.cond
	move.w	2(a1),d0		; $FF: goto
	lea	2(a1,d0.w),a1
	bra	.cont
.cond:	move.l	a1,a3			; a3 = test opcode
	moveq	#0,d1
	move.b	1(a1),d1		; parameter byte
	addq.l	#2,a1
	and.w	#$3F,d0
	bsr	vm_test			; d0 = result, a1 after the test bytes
	btst	#6,(a3)
	beq	.cnn
	eor.b	#1,d0
.cnn:	move.w	(a1),d2			; offset word
	tst.b	d0
	beq	.cfalse
	tst.w	d2
	beq	.c2
	add.w	d2,a1			; true: jump
	bra	.cont
.c2:	addq.l	#2,a1
	bra	.cont
.cfalse:
	addq.l	#2,a1
	tst.w	d2
	bne	.cont
	bsr	vm_insn_len		; false, offset 0: skip the next instruction
	add.w	d0,a1
	bra	.cont

; vm_insn_len: d0.w = skip length of the instruction at a1: the ROM tables
; of $F0D6 (vm_len_*, generated), indexed by the byte & $7F as in the original
vm_insn_len:
	move.l	a2,-(sp)
	moveq	#0,d0
	move.b	(a1),d0
	bpl	.op
	lea	vm_len_tests,a2		; tests (and $FF)
	bra	.tab
.op:	bne	.o1
	lea	vm_len_cmds,a2		; 00 cmd: by motion command
	move.b	1(a1),d0
	bra	.tab
.o1:	lea	vm_len_ops,a2
	cmp.b	#$2F,d0
	bne	.tab
	cmp.b	#$FF,9(a1)		; $2F followed by $FF at +9: 4 more
	bne	.tab
	move.b	(a2,d0.w),d0
	addq.w	#4,d0
	bra	.rts
.tab:	and.w	#$7F,d0
	move.b	(a2,d0.w),d0
.rts:	move.l	(sp)+,a2
	rts

; vm_test: d0.w = test number, d1.b = parameter, a1 -> test bytes; returns
; d0.b = 1 if true, a1 after the test bytes.  Uses d2-d5, a2.
vm_test:
	add.w	d0,d0
	cmp.w	#$17*2,d0
	bhi	.false
	move.w	.tt(pc,d0.w),d0
	jmp	.tt(pc,d0.w)
.tt:	dc.w	.t00-.tt,.t01-.tt,.t02-.tt,.t03-.tt,.t04-.tt,.t05-.tt,.t06-.tt
	dc.w	.t07-.tt,.t08-.tt,.t09-.tt,.t10-.tt,.true-.tt,.false-.tt,.false-.tt
	dc.w	.t0e-.tt,.t0f-.tt,.true-.tt,.t11-.tt,.t12-.tt,.t13-.tt
	dc.w	.t14-.tt,.t15-.tt,.t16-.tt,.t17-.tt
.true:	moveq	#1,d0
	rts
.false:	moveq	#0,d0
	rts
.ge:	sge	d0			; result of the last comparison (d2 >= w)
	and.b	#1,d0
	rts
.le:	sle	d0
	and.b	#1,d0
	rts
.t17:	moveq	#0,d2			; what the player has ($CCFC, $888C: a6+$5B30): bit 0
	tst.b	opt_pool+PO_ACT		;  options, 1 shield, 2-4 a bomb of type 1-3 (the capsules
	beq.s	.t17o			;  go away when he has their item)
	addq.w	#1,d2
.t17o:	tst.b	shield_obj+PO_ACT
	beq.s	.t17s
	addq.w	#2,d2
.t17s:	lea	bomb_types,a2
	move.w	bomb_count,d3
	bra.s	.t17d
.t17b:	move.b	(a2)+,d4
	addq.b	#1,d4
	bset	d4,d2
.t17d:	dbra	d3,.t17b
	and.b	(a1)+,d2		; (flags & b) == b2; b2 = 0: != 0
	move.b	(a1)+,d3
	beq.s	.t17n
	cmp.b	d3,d2
	seq	d0
	and.b	#1,d0
	rts
.t17n:	tst.b	d2
	sne	d0
	and.b	#1,d0
	rts
.t00:	move.w	E_VELV(a0),d2		; |vel v| >= w
	bpl	.t00p
	neg.w	d2
.t00p:	cmp.w	(a1)+,d2
	bra	.ge
.t01:	move.w	E_VELU(a0),d2		; |vel u| >= w
	bpl	.t01p
	neg.w	d2
.t01p:	cmp.w	(a1)+,d2
	bra	.ge
.t02:	move.w	E_VELV(a0),d2		; vel^2 >= b^2
	muls.w	d2,d2
	move.w	E_VELU(a0),d3
	muls.w	d3,d3
	add.w	d3,d2
	move.w	(a1)+,d3
	ext.w	d3
	muls.w	d3,d3
	cmp.w	d3,d2
	bra	.ge
.t03:	move.w	vm_pv,d2		; player.v + w - obj.v <= 0
	add.w	(a1)+,d2
	sub.w	E_V(a0),d2
	tst.w	d2
	bra	.le
.t04:	move.w	vm_pu,d2		; player.u + w <= obj.u
	add.w	(a1)+,d2
	cmp.w	E_U(a0),d2
	bra	.le
.t05:	move.w	vm_pu,d2		; cross product with the player's direction
	sub.w	E_U(a0),d2
	muls.w	E_VELV(a0),d2
	move.w	vm_pv,d3
	sub.w	E_V(a0),d3
	muls.w	E_VELU(a0),d3
	cmp.w	d2,d3
	slt	d0
	and.b	#1,d0
	rts
.t06:	move.w	vm_pv,d2		; |player.v - obj.v| <= w
	sub.w	E_V(a0),d2
	bpl	.t06p
	neg.w	d2
.t06p:	cmp.w	(a1)+,d2
	bra	.le
.t07:	move.w	vm_pu,d2		; |player.u - obj.u| <= w
	sub.w	E_U(a0),d2
	bpl	.t07p
	neg.w	d2
.t07p:	cmp.w	(a1)+,d2
	bra	.le
.t08:	move.w	vm_pv,d2		; player within distance w
	sub.w	E_V(a0),d2
	muls.w	d2,d2
	move.w	vm_pu,d3
	sub.w	E_U(a0),d3
	muls.w	d3,d3
	add.l	d3,d2
	move.w	(a1)+,d3
	muls.w	d3,d3
	cmp.l	d3,d2
	bra	.le
.t09:	move.w	(a1)+,d4		; near the floor side limits ($F8F4)
	bsr	.limits			; d2 = world u, d3 = lo, d5 = hi
	tst.w	d2
	bmi	.t09l
.t09h:	sub.w	d2,d5			; hi - u <= lim: true
	cmp.w	d4,d5
	ble	.true
.t09l:	sub.w	d3,d2			; u - lo <= lim
	cmp.w	d4,d2
	bra	.le
.t10:	move.w	(a1)+,d4		; same, in the direction of the motion ($F938)
	bsr	.limits
	tst.w	E_VELU(a0)
	beq	.t09h
	bmi	.t10m
	sub.w	d2,d5
	cmp.w	d4,d5
	bra	.le
.t10m:	neg.w	d4
	sub.w	d3,d2
	cmp.w	d4,d2
	bra	.le
; limits of the object row (a6+$A7E; -$600..$700 from v >= $1400)
.limits:
	move.w	E_V(a0),d2
	cmp.w	#$1400,d2
	bge	.ldef
	ext.l	d2
	add.l	cam16,d2
	asr.l	#4,d2
	bsr	floor_limits
	move.w	d3,d5
	move.w	d2,d3
	bra	.lu
.ldef:	move.w	#-$600,d3
	move.w	#$700,d5
.lu:	move.w	E_U(a0),d2
	add.w	lat16,d2
	rts
.t11:	move.b	E_OFLAGS(a0),d0		; flags +$0 & param, cleared when set
	and.b	d1,d0
	sne	d0
	beq	.t11f
	move.b	d1,d2
	not.b	d2
	or.b	#$F0,d2
	and.b	d2,E_OFLAGS(a0)
.t11f:	and.b	#1,d0
	rts
.t12:	move.b	E_F43(a0),d0		; +$43 & b == b2
	and.b	(a1)+,d0
	cmp.b	(a1)+,d0
	seq	d0
	and.b	#1,d0
	rts
.t15:	tst.w	E_HP(a0)		; +$78 >= hp: half-health trigger
	beq	.false
	move.w	E_T78(a0),d0
	cmp.w	E_HP(a0),d0
	blo	.false
	lsr.w	E_T78(a0)
	bra	.true
.t16:	moveq	#0,d2			; formation flag a6+$5AB0[b] compare
	move.b	(a1)+,d2
	lea	form_flags,a2
	move.b	(a2,d2.w),d2
	move.b	(a1)+,d3
	tst.b	d1
	bne	.t16e
	cmp.b	d2,d3			; 0: b2 >= flag
	shs	d0
	and.b	#1,d0
	rts
.t16e:	cmp.b	#4,d1
	bne	.t16a
	cmp.b	d2,d3			; 4: b2 == flag
	seq	d0
	and.b	#1,d0
	rts
.t16a:	and.b	d2,d3			; 8: b2 & flag
	sne	d0
	and.b	#1,d0
	rts
.t0e:	tst.b	d1			; timer +$69 (param 0) or +$6A elapsed
	bne	.t0e6
	tst.b	E_T69(a0)
	seq	d0
	and.b	#1,d0
	rts
.t0e6:	tst.w	E_T6A(a0)
	seq	d0
	and.b	#1,d0
	rts
.t0f:	moveq	#VM_DIFFICULTY,d2	; difficulty >= param
	cmp.b	d1,d2
	shs	d0
	and.b	#1,d0
	rts
.t13:	moveq	#7,d2			; variable == byte
	and.b	d1,d2
	move.b	E_VARS(a0,d2.w),d3
	cmp.b	1(a1),d3
	seq	d0
	and.b	#1,d0
	addq.l	#2,a1
	rts
.t14:	moveq	#7,d2			; variable < byte
	and.b	d1,d2
	move.b	E_VARS(a0,d2.w),d3
	cmp.b	1(a1),d3
	slo	d0
	and.b	#1,d0
	addq.l	#2,a1
	rts

; --------------------------------------------------------------------------
; Motion primitives: setup ($FA82) and step ($F23C)
; --------------------------------------------------------------------------

; vm_read_angle_speed ($FC7C): a1 -> angle word, speed word
vm_read_angle_speed:
	move.w	(a1)+,d0
	cmp.w	#$8000,d0
	beq	.spd			; keep the heading
	cmp.w	#$8200,d0
	bhs	.abs
	cmp.w	#$8000,d0
	bls	.abs
	add.b	d0,E_ANGLE(a0)		; $8001-$81FF: relative
	bra	.spd
.abs:	moveq	#3,d1			; absolute, mirrored by +$75 bits 0-1
	and.b	E_MIRROR(a0),d1
	beq	.set
	cmp.b	#2,d1
	beq	.m2
	bhi	.m3
	add.w	#$40,d0			; mirror 1: -(a+$40) - $80
	neg.w	d0
	sub.w	#$80,d0
	bra	.set
.m2:	neg.w	d0
	bra	.set
.m3:	add.b	#$80,d0
.set:	move.b	d0,E_ANGLE(a0)
	clr.b	E_ANGLE+1(a0)
.spd:	move.w	(a1)+,d0
	cmp.w	#$8000,d0
	beq	.rts
	move.b	d0,E_SPEED(a0)
.rts:	rts

; vm_mirror_angle ($FA5A): d0.w angle byte mirrored by +$75 bits 0-1.  Uses d1.
vm_mirror_angle:
	moveq	#3,d1
	and.b	E_MIRROR(a0),d1
	beq	.rts
	cmp.b	#2,d1
	beq	.m2
	bhi	.m3
	add.w	#$40,d0
	neg.w	d0
	sub.w	#$80,d0
	rts
.m2:	neg.w	d0
	rts
.m3:	add.b	#$80,d0
.rts:	rts

; vm_setup: d0.w = motion command, a1 -> parameters; returns a1 after them
vm_setup:
	move.w	d0,d1
	lsl.w	#2,d1
	move.b	d1,E_MOTION(a0)
	tst.w	d0
	bne	.c1
	clr.w	E_COUNT(a0)
	rts
.c1:	cmp.w	#2,d0
	bhi	.c3
	move.w	(a1)+,E_COUNT(a0)	; 1 linear / 2 acceleration: dur dv du
	move.w	(a1)+,d2
	move.w	(a1)+,d3
	btst	#0,E_MIRROR(a0)
	beq	.c1a
	neg.w	d2
.c1a:	btst	#1,E_MIRROR(a0)
	beq	.c1b
	neg.w	d3
.c1b:	cmp.w	#1,d0
	bne	.c2
	move.w	d2,E_VELV(a0)
	move.w	d3,E_VELU(a0)
	rts
.c2:	move.w	d2,E_ACCV(a0)
	move.w	d3,E_ACCU(a0)
	rts
.c3:	cmp.w	#3,d0
	bne	.c4
	move.w	(a1)+,E_COUNT(a0)	; 3: dur v0v v0u av au ($8000 = keep)
	movem.w	(a1)+,d2-d5
	btst	#0,E_MIRROR(a0)
	beq	.c3a
	neg.w	d2
	neg.w	d4
.c3a:	btst	#1,E_MIRROR(a0)
	beq	.c3b
	neg.w	d3
	neg.w	d5
.c3b:	cmp.w	#$8000,d2
	beq	.c3c
	move.w	d2,E_VELV(a0)
.c3c:	cmp.w	#$8000,d3
	beq	.c3d
	move.w	d3,E_VELU(a0)
.c3d:	cmp.w	#$8000,d4
	beq	.c3e
	move.w	d4,E_ACCV(a0)
.c3e:	cmp.w	#$8000,d5
	beq	.c3f
	move.w	d5,E_ACCU(a0)
.c3f:	rts
.c4:	cmp.w	#4,d0
	bne	.c5
	move.w	(a1)+,E_COUNT(a0)	; 4 polar: dur angle speed step target
	bsr	vm_read_angle_speed
	move.w	(a1)+,d2
	move.w	(a1)+,d3
	move.b	d2,E_RAMP(a0)
	move.b	d3,E_RAMPTO(a0)
	tst.b	d2
	bpl	.c4r
	bset	#VF_RAMPEND,E_VFLAGS(a0)
.c4r:	rts
.c5:	cmp.w	#6,d0
	bhi	.c7
	move.w	(a1)+,d2		; 5/6 arc: radius length angle speed step target
	btst	#2,E_MIRROR(a0)
	beq	.c5a
	neg.w	d2
.c5a:	move.w	d2,E_RADIUS(a0)
	move.w	(a1)+,E_ARCL(a0)
	bsr	vm_read_angle_speed
	move.w	(a1)+,d2
	move.w	(a1)+,d3
	move.b	d2,E_RAMP(a0)
	move.b	d3,E_RAMPTO(a0)
	tst.b	d2
	bpl	.c5r
	bset	#VF_RAMPEND,E_VFLAGS(a0)
.c5r:	move.l	#$28BE6,d2		; arc constant / radius
	divs.w	E_RADIUS(a0),d2
	move.w	d2,E_ARCK(a0)
	move.l	a1,-(sp)
	move.b	E_ANGLE(a0),d0
	bsr	vm_sincos
	move.l	(sp)+,a1
	move.w	d0,E_ACCV(a0)
	move.w	d1,E_ACCU(a0)
	clr.w	E_COUNT(a0)
	rts
.c7:	cmp.w	#7,d0			; 7 ($FE0A): towards a point v u ($8000: one axis),
	bne	.c8			;  speed
	movem.w	(a1)+,d2-d3
	move.w	d2,E_TGTV(a0)
	move.w	d3,E_TGTU(a0)
	cmp.w	#$8000,d2
	bne.s	.c7v
	moveq	#$40,d4			; along u: heading $40 / $C0, the speed in vel v
	clr.w	E_VELV(a0)
	move.w	(a1)+,d5
	sub.w	E_U(a0),d3
	bpl.s	.c7s
	neg.w	d5
	move.b	#$C0,d4
	bra.s	.c7s
.c7v:	cmp.w	#$8000,d3
	bne.s	.c7p
	moveq	#0,d4			; along v: heading 0 / $80
	clr.w	E_VELU(a0)
	move.w	(a1)+,d5
	sub.w	E_V(a0),d2
	bpl.s	.c7s
	neg.w	d5
	move.b	#$80,d4
.c7s:	move.b	d4,E_ANGLE(a0)
	move.w	d5,E_VELV(a0)
	bra.s	.c7e
.c7p:	move.w	E_U(a0),d4		; towards the point: heading atan2, velocity =
	add.w	lat16,d4		;  (cos, sin) x speed, asr.w 8
	sub.w	d4,d3
	sub.w	E_V(a0),d2
	movem.l	d2-d3/a1,-(sp)
	move.w	d2,d1
	move.w	d3,d2
	bsr	vm_atan2
	move.b	d0,E_ANGLE(a0)
	bsr	vm_sincos		; d0 sin, d1 cos
	movem.l	(sp)+,d2-d3/a1
	move.w	(a1)+,d5
	muls.w	d5,d1
	muls.w	d5,d0
	asr.w	#8,d1
	asr.w	#8,d0
	move.w	d1,E_VELV(a0)
	move.w	d0,E_VELU(a0)
.c7e:	clr.w	E_COUNT(a0)
	move.b	E_ANGLE(a0),d0		; mostly along u: the u test (motion 8)
	move.b	d0,d1
	add.b	d1,d1
	eor.b	d1,d0
	and.b	#$40,d0
	beq.s	.c7x
	addq.b	#4,E_MOTION(a0)
.c7x:	rts
.c8:	clr.b	E_MOTION(a0)		; (8: not used)
	rts

; vm_speed_ramp ($FEF6): speed towards its target; d0.b = 1 when the ramp
; ends the motion
vm_speed_ramp:
	moveq	#0,d0
	move.b	E_RAMP(a0),d2
	beq	.rts
	ext.w	d2
	move.b	E_RAMPTO(a0),d3
	ext.w	d3
	move.b	E_SPEED(a0),d4
	ext.w	d4
	tst.w	d3
	bmi	.neg
	cmp.w	d3,d4
	bge	.dn
	add.w	d2,d4
	cmp.w	d3,d4
	bge	.done
	bra	.keep
.dn:	sub.w	d2,d4
	cmp.w	d3,d4
	ble	.done
	bra	.keep
.neg:	cmp.w	d3,d4
	blt	.up
	sub.w	d2,d4
	cmp.w	d3,d4
	ble	.done
	bra	.keep
.up:	add.w	d2,d4
	cmp.w	d3,d4
	bge	.done
.keep:	move.b	d4,E_SPEED(a0)
.rts:	rts
.done:	move.b	d3,E_SPEED(a0)
	clr.b	E_RAMP(a0)
	bclr	#VF_RAMPEND,E_VFLAGS(a0)
	beq	.rts
	move.w	#1,E_COUNT(a0)
	moveq	#1,d0
	rts

; vm_step: the current motion primitive moves the object
vm_step:
	moveq	#0,d0
	move.b	E_MOTION(a0),d0
	beq	.rts
	cmp.b	#4,d0
	bne	.acc
	move.w	E_VELV(a0),d1		; linear
	add.w	d1,E_V(a0)
	move.w	E_VELU(a0),d1
	add.w	d1,E_U(a0)
.rts:	rts
.acc:	cmp.b	#12,d0
	bhi	.polar
	moveq	#$40,d3			; acceleration, velocity clamped to +-$40
	move.w	E_ACCV(a0),d1
	add.w	E_VELV(a0),d1
	bsr	.clamp
	move.w	d1,E_VELV(a0)
	add.w	d1,E_V(a0)
	move.w	E_ACCU(a0),d1
	add.w	E_VELU(a0),d1
	bsr	.clamp
	move.w	d1,E_VELU(a0)
	add.w	d1,E_U(a0)
	rts
.clamp:	cmp.w	d3,d1
	ble	.cl1
	move.w	d3,d1
.cl1:	neg.w	d3
	cmp.w	d3,d1
	bge	.cl2
	move.w	d3,d1
.cl2:	neg.w	d3
	rts
.polar:	cmp.b	#16,d0
	bne	.arc
	move.b	E_ANGLE(a0),d0		; velocity = speed x (cos, sin) / 256
	bsr	vm_sincos
	move.b	E_SPEED(a0),d2
	ext.w	d2
	muls.w	d2,d0
	muls.w	d2,d1
	asr.l	#8,d0
	asr.l	#8,d1
	move.w	d1,E_VELV(a0)
	move.w	d0,E_VELU(a0)
	add.w	d1,E_V(a0)
	add.w	d0,E_U(a0)
	tst.b	E_RAMP(a0)
	beq	.plin
	bra	vm_speed_ramp
.plin:	move.b	#4,E_MOTION(a0)
	rts
.arc:	cmp.b	#28,d0			; 7 ($FEB2 / $FEC4): until the target is passed
	blo.s	.arc0
	bne.s	.tu
	move.w	E_V(a0),d2		; (v: by the sign of vel v)
	sub.w	E_TGTV(a0),d2
	tst.w	E_VELV(a0)
	bra.s	.tt
.tu:	move.w	E_U(a0),d2		; (u + lateral camera: by the sign of vel u)
	add.w	lat16,d2
	sub.w	E_TGTU(a0),d2
	tst.w	E_VELU(a0)
.tt:	bmi.s	.tneg
	tst.w	d2
	blt.s	.tmv
	bra.s	.tend
.tneg:	tst.w	d2
	bgt.s	.tmv
.tend:	move.w	#1,E_COUNT(a0)
	rts
.tmv:	move.w	E_VELV(a0),d1
	add.w	d1,E_V(a0)
	move.w	E_VELU(a0),d1
	add.w	d1,E_U(a0)
	rts
.arc0:	move.b	E_SPEED(a0),d2		; heading += speed x k / 256
	ext.w	d2
	muls.w	E_ARCK(a0),d2
	asl.l	#8,d2
	swap	d2
	move.w	d2,d7
	bpl	.a1
	neg.w	d7
.a1:	lsr.w	#4,d7			; d7 = angle travelled (for the length)
	add.w	d2,E_ANGLE(a0)
	move.w	d0,d6			; d6 = motion (20 or 24)
	move.b	E_ANGLE(a0),d0
	bsr	vm_sincos		; d0 sin, d1 cos
	cmp.b	#24,d6
	bne	.a5
	move.b	E_SPEED(a0),d2		; 6: along the heading (rounded)
	ext.w	d2
	muls.w	d2,d1
	muls.w	d2,d0
	add.l	#$80,d1
	add.l	#$80,d0
	asr.l	#8,d1
	asr.l	#8,d0
	bra	.amove
.a5:	move.w	E_ACCV(a0),d2		; 5: around a centre (sin/cos deltas)
	move.w	E_ACCU(a0),d3
	move.w	d0,E_ACCV(a0)
	move.w	d1,E_ACCU(a0)
	sub.w	d2,d0			; d0 = sin - old sin
	neg.w	d1
	add.w	d3,d1			; d1 = old cos - cos
	move.w	E_RADIUS(a0),d2
	muls.w	d2,d0
	muls.w	d2,d1
	asr.l	#4,d0
	asr.l	#4,d1
	exg	d0,d1			; d1 = v delta, d0 = u delta
.amove:	move.w	d1,E_VELV(a0)
	move.w	d0,E_VELU(a0)
	add.w	d1,E_V(a0)
	add.w	d0,E_U(a0)
	bsr	vm_speed_ramp
	tst.b	d0
	bne	.arts
	move.w	E_ARCL(a0),d0
	beq	.arts
	cmp.w	d7,d0
	bls	.aend
	sub.w	d7,E_ARCL(a0)
.arts:	rts
.aend:	sub.w	d7,E_ARCL(a0)
	move.w	#1,E_COUNT(a0)
	rts
