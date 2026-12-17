; --------------------------------------------------------------------------
; The ranking and the name entry ($7300, $7784, $7A56, $7C96).
; The ranking: 5 entries (score, area, name of 4 characters), at power on the
; table $10C56 (rank_default).  A score above one of them (game over, the
; ending) is entered: ENTER YOUR INITIALS over the picture of the game, the
; rows of the ranking, the player's in yellow, his name chosen character by
; character from the table $7A08 (up/left: the previous one, down/right: the
; next one, fire: chosen; $1E rubs out the last one, $1F ends; after 3 only
; those two): the current one in red, shown 24 frames, hidden 12, over a red
; bar.  Every 61 frames ($D39) two counts: 10 since the last action, 60 in
; all; the entry ends when one runs out, then 90 frames.  The attract shows
; TOP RANKING, a row every 31 frames, the last entry blinking.
; Texts: the big font of the fix layer (font_map, overlay glyphs), at the
; Neo Geo fix positions measured in MAME (- Y_CROP).
; --------------------------------------------------------------------------

GS_NAME		equ	14		; game_state: the name entry
GS_RANKING	equ	15		; game_state: TOP RANKING (attract)
RK_ENTRY	equ	12		; score.l, area.w, name (4), pad
RK_AREA		equ	4
RK_NAME		equ	6
RK_N		equ	5
RK_TITLE_Y	equ	24-VP_Y_CROP	; ENTER YOUR INITIALS, TOP RANKING (top line)
RK_HEAD_Y	equ	56-VP_Y_CROP	; RANK SCORE AREA NAME
RK_ROW_Y	equ	72-VP_Y_CROP	; the first row, then every 24 lines
RK_ROW_DY	equ	24
RK_RANK_C	equ	5		; columns (8 px): rank, score (its last digit),
RK_SCORE_C	equ	19		;  area ("ALL", or a digit after a space),
RK_AREA_C	equ	21		;  name
RK_NAME_C	equ	28
NE_CHARS	equ	38		; the characters of $7A08
NE_RUB		equ	36		; $1E: rub out
NE_END		equ	37		; $1F: the end
NE_ON		equ	24		; the current character: shown, hidden ($78C6)
NE_OFF		equ	12
NE_SECOND	equ	61		; $D39
NE_IDLE		equ	10		; $D3A: counts since the last action
NE_ALL		equ	60		; $D3B
NE_HOLD		equ	90		; after the entry ($7C38)
RK_ROWWAIT	equ	31		; TOP RANKING: a row every 31 frames ($7CC0)
RK_HOLDN	equ	39*14		; then $26 + 1 times 7 + 7 frames ($7CF4)
RK_BLINK	equ	7
RK_AFTER	equ	600		; the title, then TOP RANKING (frames)

; rank_init: the ranking at power on.  Preserves all registers.
rank_init:
	movem.l	d0/a0-a1,-(sp)
	lea	rank_default,a0
	lea	rank_tab,a1
	moveq	#RK_N-1,d0
.e:	move.l	(a0)+,(a1)+		; score
	move.w	(a0)+,(a1)+		; area
	move.l	(a0)+,(a1)+		; name
	clr.w	(a1)+
	dbra	d0,.e
	move.w	#-1,rk_new
	movem.l	(sp)+,d0/a0-a1
	rts

; name_begin: d0.w = what follows (0: the continue, 1: the title screens):
; the player's score entered in the ranking ($76C6: above one of the 5) and its
; name entry started -> Z clear; Z set when the score is not high enough.
name_begin:
	bsr	ikbd_resync		; (a joystick's event lost on the way here: ikbd.i)
	movem.l	d0-d2/a0-a1,-(sp)
	move.w	d0,ne_after
	move.l	score,d1
	lea	rank_tab,a0
	moveq	#0,d2
.f:	cmp.l	(a0),d1
	bhi.s	.in
	lea	RK_ENTRY(a0),a0
	addq.w	#1,d2
	cmp.w	#RK_N,d2
	blo.s	.f
	moveq	#0,d0			; (Z set: no entry)
	bra	.x
.in:	move.w	d2,ne_rank		; the rows below go down ($798A)
	move.w	d2,rk_new
	lea	rank_tab+RK_N*RK_ENTRY,a1
	move.w	#RK_N-1,d0
	sub.w	d2,d0
	mulu	#RK_ENTRY/2,d0
	bra.s	.md
.m:	move.w	-RK_ENTRY-2(a1),-(a1)
.md:	dbra	d0,.m
	move.l	d1,(a0)			; score, area (the stage), no name yet
	move.w	stage_num,RK_AREA(a0)
	move.l	#$20202020,RK_NAME(a0)
	move.w	#GS_NAME,game_state
	clr.w	ne_pos
	clr.w	ne_idx
	clr.w	ne_min
	move.w	#NE_END,ne_max
	move.w	#NE_ON,ne_on
	move.w	#NE_OFF,ne_off
	move.w	#NE_SECOND,ne_sec
	move.w	#NE_IDLE,ne_idle
	move.w	#NE_ALL,ne_all
	clr.w	ne_hold
	st	ne_keys			; (keys held now are not pressed)
	moveq	#1,d0			; (Z clear)
.x:	movem.l	(sp)+,d0-d2/a0-a1
	rts

; name_flow: one tick of the name entry (game_flow: d0 = controls, d7 =
; original frames).  Uses d1-d3/a0.
name_flow:
	ifd	NAMESCRIPT		; (test: scripted controls, per original frame)
	moveq	#0,d0
	lea	ne_script,a0
	move.w	ng_count,d1
.sc:	move.w	(a0)+,d2
	bmi.s	.scd
	move.w	(a0)+,d3
	cmp.w	d2,d1
	blo.s	.scd
	cmp.w	(a0),d1			; (held until the next entry's frame)
	bhs.s	.sc
	move.w	d3,d0
.scd:
	endc
	tst.w	ne_hold			; the entry over: a wait, then what follows
	beq.s	.in
	sub.w	d7,ne_hold
	bgt	.x
	tst.w	ne_after
	beq.s	.cont
	bra	scene_end
.cont:	bra	continue_start
.in:	move.w	d7,d2			; the counts, the blink, per original frame
	bra.s	.fin
.fr:	subq.w	#1,ne_sec
	bgt.s	.blk
	move.w	#NE_SECOND,ne_sec
	subq.w	#1,ne_all
	bmi	.over
	subq.w	#1,ne_idle
	bmi	.over
.blk:	tst.w	ne_on			; $78C6
	beq.s	.boff
	subq.w	#1,ne_on
	bra.s	.fin
.boff:	subq.w	#1,ne_off
	bne.s	.fin
	move.w	#NE_ON,ne_on
	move.w	#NE_OFF,ne_off
.fin:	dbra	d2,.fr
	moveq	#0,d1			; new presses: up/left, down/right, fire
	moveq	#0,d3
	btst	#JOY_UP,d0
	sne	d3
	or.b	d3,d1
	btst	#JOY_LEFT,d0
	sne	d3
	or.b	d3,d1
	and.b	#1,d1
	btst	#JOY_DOWN,d0
	beq.s	.nd
	or.b	#2,d1
.nd:	btst	#JOY_RIGHT,d0
	beq.s	.nr
	or.b	#2,d1
.nr:	btst	#JOY_FIRE,d0
	beq.s	.nf
	or.b	#4,d1
.nf:	move.b	ne_keys,d3
	move.b	d1,ne_keys
	not.b	d3
	and.b	d3,d1
	beq	.x
	move.w	#NE_ON,ne_on		; an action: the character shown, the idle
	move.w	#NE_OFF,ne_off		;  count again ($77AA)
	move.w	#NE_IDLE,ne_idle
	btst	#2,d1
	bne.s	.fire
	move.w	ne_idx,d2
	btst	#0,d1
	beq.s	.next
	subq.w	#1,d2			; the previous one (to the last at the start)
	cmp.w	ne_min,d2
	bge.s	.set
	move.w	ne_max,d2
	bra.s	.set
.next:	addq.w	#1,d2
	cmp.w	ne_max,d2
	ble.s	.set
	move.w	ne_min,d2
.set:	move.w	d2,ne_idx
	bra	.x
.fire:	bsr	ne_name			; a0: the name
	move.w	ne_idx,d2
	cmp.w	#NE_END,d2
	beq	.done
	cmp.w	#NE_RUB,d2
	beq.s	.rub
	lea	name_chars,a1		; a character: chosen ($783C)
	move.w	ne_pos,d3
	move.b	(a1,d2.w),(a0,d3.w)
	move.w	#$D0,d0
	bsr	snd_req
	addq.w	#1,ne_pos
	cmp.w	#3,ne_pos		; 3 of them: only rub out or end
	bne	.x
	move.w	#NE_END,ne_idx
	move.w	#NE_RUB,ne_min
	bra	.x
.rub:	move.w	ne_pos,d3		; rub out ($7882): back to the last one
	beq.s	.r0
	subq.w	#1,d3
	move.w	d3,ne_pos
.r0:	clr.w	ne_min
	move.b	(a0,d3.w),d1		; its character again (A when none)
	move.b	#$20,(a0,d3.w)
	lea	name_chars,a1
	moveq	#NE_CHARS-1,d2
.rf:	cmp.b	(a1,d2.w),d1
	beq.s	.rs
	dbra	d2,.rf
	moveq	#0,d2
.rs:	cmp.w	#NE_CHARS-3,d2		; (a space: A)
	bne.s	.rs2
	moveq	#0,d2
.rs2:	move.w	d2,ne_idx
	bra.s	.x
.over:
.done:	move.w	#NE_HOLD,ne_hold	; the entry over ($78B8, $7C38)
	move.w	#-1,ne_pos
.x:	rts

; ne_name: a0 = the name being entered.  Uses nothing else.
ne_name:
	move.l	d0,-(sp)
	lea	rank_tab+RK_NAME,a0
	move.w	ne_rank,d0
	mulu	#RK_ENTRY,d0
	add.w	d0,a0
	move.l	(sp)+,d0
	rts

; rank_show: TOP RANKING (the attract, $7C96), in the stage's palette.
rank_show:
	movem.l	d0/a0,-(sp)
	move.w	#GS_RANKING,game_state
	clr.w	gf_timer
	move.l	buffer,a0
	add.l	#VP_PAL,a0
	move.l	a0,pal_base
	move.w	#-1,fade_level
	moveq	#16,d0
	bsr	fade_to
	movem.l	(sp)+,d0/a0
	rts

; rank_flow: one tick of TOP RANKING (intro_flow, d7 = frames): then the
; title again.
rank_flow:
	add.w	d7,gf_timer
	cmp.w	#RK_ROWWAIT*RK_N+RK_ROWWAIT+RK_HOLDN,gf_timer
	blo.s	.x
	addq.b	#1,sm_cycle		; an attract cycle more ($2A80: $100092 + 1, modulo 3)
	cmp.b	#3,sm_cycle
	blo.s	.c
	sf	sm_cycle
.c:	bra	title_begin
.x:	rts

; draw_ranking: TOP RANKING on the screen a6 (black play area): the title,
; then the rows as they come, the last entry blinking.
draw_ranking:
	movem.l	d0-d7/a0-a2,-(sp)
	lea	tx_toprank,a2
	moveq	#9,d0
	moveq	#RK_TITLE_Y,d2
	moveq	#1,d3
	bsr	ftext
	bsr	rk_head
	move.w	gf_timer,d5		; rows shown: (timer - 31) / 31 + 1
	ext.l	d5
	divu	#RK_ROWWAIT,d5
	cmp.w	#RK_N,d5
	bls.s	.n
	moveq	#RK_N,d5
.n:	moveq	#0,d7
.r:	cmp.w	d5,d7
	bhs.s	.x
	moveq	#0,d6			; the last entry blinks once all are there
	cmp.w	rk_new,d7
	bne.s	.d
	cmp.w	#RK_N,d5
	blo.s	.d
	move.w	gf_timer,d0
	ext.l	d0
	divu	#RK_BLINK,d0
	and.w	#1,d0
	move.w	d0,d6
.d:	moveq	#-1,d4			; (no cursor)
	bsr	rk_row
	addq.w	#1,d7
	bra.s	.r
.x:	movem.l	(sp)+,d0-d7/a0-a2
	rts

; draw_name: the name entry over the picture of the game (screen a6).
draw_name:
	movem.l	d0-d7/a0-a2,-(sp)
	lea	tx_enter,a2
	moveq	#2,d0
	moveq	#RK_TITLE_Y,d2
	moveq	#0,d3
	bsr	ftext
	bsr	rk_head
	moveq	#0,d7
.r:	moveq	#0,d6
	moveq	#-1,d4
	cmp.w	ne_rank,d7
	bne.s	.d
	moveq	#1,d6			; the player's row, its cursor
	move.w	ne_pos,d4
.d:	bsr	rk_row
	addq.w	#1,d7
	cmp.w	#RK_N,d7
	blo.s	.r
	movem.l	(sp)+,d0-d7/a0-a2
	rts

; rk_head: RANK SCORE AREA NAME (small, yellow).  Uses d0-d2/a2.
rk_head:
	lea	tx_head,a2
	moveq	#6,d0
	moveq	#RK_HEAD_Y,d2
.c:	moveq	#0,d1
	move.b	(a2)+,d1
	bmi.s	.x
	beq.s	.sp
	subq.w	#1,d1
	bsr	ov_glyph
.sp:	addq.w	#1,d0
	bra.s	.c
.x:	rts

; rk_row: row d7 of the ranking ($7300): d6 = 1 the player's (yellow), d4 =
; the cursor's position in the name (-1 none).  Uses d0-d3/a0-a2.
rk_row:
	movem.l	d4-d7,-(sp)
	move.w	d7,d2			; y
	mulu	#RK_ROW_DY,d2
	add.w	#RK_ROW_Y,d2
	moveq	#0,d3			; palette: white, the player's yellow
	tst.w	d6
	beq.s	.p
	moveq	#2,d3
.p:	lea	tx_ranks,a2		; 1ST .. 5TH
	move.w	d7,d0
	lsl.w	#2,d0
	add.w	d0,a2
	moveq	#RK_RANK_C,d0
	bsr	ftext
	lea	rank_tab,a1
	move.w	d7,d0
	mulu	#RK_ENTRY,d0
	add.w	d0,a1
	move.l	(a1),d1			; the score: narrow digits, ending at its
	moveq	#RK_SCORE_C,d0		;  column, no leading zeros
.sd:	moveq	#0,d5
	divul.l	#10,d5:d1		; (d1 / 10, d5 the digit)
	move.l	d1,-(sp)
	move.w	d5,d1
	add.w	#$80,d1
	bsr	fchar1
	move.l	(sp)+,d1
	subq.w	#1,d0
	tst.l	d1
	bne.s	.sd
	move.w	RK_AREA(a1),d1		; the area: ALL after the last stage
	cmp.w	#VP_STAGES,d1
	bls.s	.dig
	lea	tx_all,a2
	moveq	#RK_AREA_C,d0
	bsr	ftext
	bra.s	.name
.dig:	add.w	#'0',d1
	moveq	#RK_AREA_C+2,d0
	bsr	fchar
.name:	lea	RK_NAME(a1),a0		; the name: white; the cursor red
	moveq	#RK_NAME_C,d0
	moveq	#0,d3
	moveq	#0,d5
.nc:	moveq	#0,d1
	move.b	(a0,d5.w),d1
	cmp.w	d4,d5
	bne.s	.ndraw
	moveq	#1,d3			; the cursor: its bar, the character when shown
	movem.l	d0-d2/a0-a1,-(sp)
	add.w	#16,d2
	moveq	#OG_UL,d1
	bsr	ov_glyph
	addq.w	#1,d0
	bsr	ov_glyph
	movem.l	(sp)+,d0-d2/a0-a1
	tst.w	ne_on
	beq.s	.nskip
	lea	name_chars,a2
	move.w	ne_idx,d1
	move.b	(a2,d1.w),d1
.ndraw:	bsr	fchar
	bra.s	.nn
.nskip:	addq.w	#2,d0
.nn:	moveq	#0,d3
	addq.w	#1,d5
	cmp.w	#4,d5
	blo.s	.nc
	movem.l	(sp)+,d4-d7
	rts

; ftext: the string a2 (codes of the big font, $0F half a space, 0 end) at
; column d0, line d2, fix palette d3 -> d0 after it.  Uses d1, a2.
ftext:
	moveq	#0,d1
	move.b	(a2)+,d1
	beq.s	.x
	cmp.b	#$0F,d1
	bne.s	.c
	addq.w	#1,d0
	bra.s	ftext
.c:	bsr.s	fchar
	bra.s	ftext
.x:	rts

; fchar: code d1 of the big font at column d0, line d2, palette d3 -> d0
; after it (+ its width).  fchar1: the same, d0 not moved.  Preserves d1-d3.
fchar1:
	move.w	d0,-(sp)
	bsr.s	fchar
	move.w	(sp)+,d0
	rts
fchar:
	movem.l	d1-d5/a0-a1,-(sp)
	and.w	#$FF,d1
	add.w	d1,d1
	lea	font_map,a0
	move.w	(a0,d1.w),d1
	beq.s	.x
	move.w	d1,d4			; d4: width
	lsr.w	#8,d4
	lsr.w	#4,d4
	and.w	#$FFF,d1
	mulu	#FONT_STRIDE,d3
	add.w	d3,d1
	move.w	d4,d5			; top row, then bottom row
	subq.w	#1,d5
.t:	bsr	ov_glyph
	addq.w	#1,d0
	addq.w	#1,d1
	dbra	d5,.t
	sub.w	d4,d0
	addq.w	#8,d2
	move.w	d4,d5
	subq.w	#1,d5
.b:	bsr	ov_glyph
	addq.w	#1,d0
	addq.w	#1,d1
	dbra	d5,.b
	subq.w	#8,d2
	bra.s	.y
.x:	addq.w	#2,d0
.y:	movem.l	(sp)+,d1-d5/a0-a1
	rts

	ifd	NAMESCRIPT		; frame.w, controls.w (from it to the next)
ne_script:	dc.w	60,1<<JOY_DOWN,70,0,120,1<<JOY_DOWN,130,0,180,1<<JOY_FIRE,190,0
		dc.w	240,1<<JOY_UP,250,0,300,1<<JOY_FIRE,310,0,360,1<<JOY_FIRE,370,0
		dc.w	420,1<<JOY_FIRE,430,0,$7FFF,0,-1
	endc
tx_enter:	dc.b	"ENTER",$0F,"YOUR",$0F,"INITIALS",0
tx_toprank:	dc.b	"TOP RANKING",0
tx_all:		dc.b	"ALL",0
tx_ranks:	dc.b	"1ST",0,"2ND",0,"3RD",0,"4TH",0,"5TH",0
tx_head:	dc.b	OG_OR+1,OG_OA+1,OG_ON+1,OG_OK+1,0,0,0,0
		dc.b	OG_OS+1,OG_OC+1,OG_OO+1,OG_OR+1,OG_OE+1,0,0,0
		dc.b	OG_OA+1,OG_OR+1,OG_OE+1,OG_OA+1,0,0,0
		dc.b	OG_ON+1,OG_OA+1,OG_OM+1,OG_OE+1,-1
	even

	section	bss
rank_tab:	ds.b	RK_N*RK_ENTRY	; the ranking
rk_new:		ds.w	1		; the last entry's row (-1 none)
ne_after:	ds.w	1		; after the entry: 0 continue, 1 title
ne_rank:	ds.w	1		; the row entered
ne_pos:		ds.w	1		; the character being chosen (-1: over)
ne_idx:		ds.w	1		; its index in name_chars
ne_min:		ds.w	1		; the indices chosen from
ne_max:		ds.w	1
ne_on:		ds.w	1		; blink counts
ne_off:		ds.w	1
ne_sec:		ds.w	1		; frames to the next count
ne_idle:	ds.w	1
ne_all:		ds.w	1
ne_hold:	ds.w	1		; frames after the entry
ne_keys:	ds.b	1		; the keys of the last tick
	even
	section	text
