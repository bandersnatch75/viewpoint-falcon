; hudras.i - VP_HUD_RASTER (the 4-plane mode): the HUD band (lines PLAY_H to SCR_H - 1) in a
; palette of its own (hud_pal, VP.DAT: its 15 colours exact), the play area in the stage's 15.
; Timer B counts the line ends (MFP event mode, armed at each VBL by pal_vbl); as in tempest-falcon
; (planar.i, real Falcon 2026-11-28): the interrupt comes one line early, gets ready, waits for the
; end of the line (the counter changes) and writes in the border. A second one after the band's last
; line gives the play area's 16 entries back (pal_q: the palette last applied; also at each VBL, a
; missed event costs one frame): Hatari, which draws a frame with one palette, shows the play area
; right (and the HUD in its colours). Its own VBL routine, installed after the sound's: it runs first. VGA: doubled lines (Timer B
; counts both), the window vga_margin bytes lower; an empty event first when the count passes 255.
; Off on the TT and on the screens whose band shows the title's glyphs (title, start, ranking,
; the Sammy intro).

HR_EMPTY	equ	0		; events
HR_HUD		equ	1
HR_PLAY		equ	2

; hr_init: Timer B (vector $120, stopped, enabled) and the frame's events.  All registers.
hr_init:
	movem.l	d0-d3/a0-a2,-(sp)
	sf	hr_ok
	tst.w	machine_tt
	bne	.x
	moveq	#1,d2			; f: line ends per screen line
	moveq	#0,d3			; margin lines above the window
	tst.w	vga_monitor
	beq.s	.rgb
	moveq	#2,d2
	move.l	vga_margin,d3
	divu	#LINE_BYTES,d3
.rgb:	moveq	#0,d0			; d0: first count (one line early)
	move.w	#PLAY_H,d0
	add.w	d3,d0
	mulu.w	d2,d0
	subq.w	#1,d0
	lea	hr_ev,a0
	cmp.w	#255,d0
	bls.s	.one
	move.b	#200,(a0)+		; (an empty event: Timer B has 8 bits)
	move.b	#HR_EMPTY,(a0)+
	sub.w	#200,d0
.one:	move.b	d0,(a0)+		; the HUD's palette
	move.b	#HR_HUD,(a0)+
	moveq	#SCR_H-PLAY_H,d0	; the play area's back after the band's last line
	mulu.w	d2,d0
	addq.w	#1,d0
	move.b	d0,(a0)+
	move.b	#HR_PLAY,(a0)+
	clr.b	(a0)+			; (no reload after the last one)
	clr.b	(a0)+
	clr.b	$fffffa1b.w		; Timer B stopped
	pea	hr_irq			; Xbtimer(B, stopped, 0, vector): vector $120, enabled
	clr.w	-(sp)
	clr.w	-(sp)
	move.w	#1,-(sp)
	move.w	#31,-(sp)
	trap	#14
	lea	12(sp),sp
	move.w	sr,-(sp)		; our VBL routine first
	or.w	#$0700,sr
	move.l	$70.w,hr_vbl_old
	move.l	#hr_vbl,$70.w
	move.w	(sp)+,sr
	st	hr_ok
.x:	movem.l	(sp)+,d0-d3/a0-a2
	rts

; hr_exit: Timer B stopped, its interrupt off (Jdisint 8)
hr_exit:
	tst.b	hr_ok
	beq.s	.x
	sf	hr_ok
	clr.b	$fffffa1b.w
	move.w	sr,-(sp)
	or.w	#$0700,sr
	move.l	hr_vbl_old,$70.w
	move.w	(sp)+,sr
	move.w	#8,-(sp)
	move.w	#26,-(sp)
	trap	#14
	addq.l	#4,sp
.x:	rts

; hr_vbl: the play area's 16 entries (pal_q), Timer B armed, then the other VBL routines
hr_vbl:
	bsr.s	hr_arm
	move.l	hr_vbl_old,-(sp)
	rts

; hr_arm: the first event's count, then the reload of the second.  Keeps all.
hr_arm:
	tst.b	hr_ok
	beq.s	.x
	clr.b	$fffffa1b.w		; (stopped)
	move.w	game_state,-(sp)	; the band with the title's glyphs: no raster
	cmp.w	#GS_TITLE,(sp)
	beq.s	.no
	cmp.w	#GS_TSTART,(sp)
	beq.s	.no
	cmp.w	#GS_RANKING,(sp)
	beq.s	.no
	cmp.w	#GS_SAMMY,(sp)		; (the Sammy intro: its band shows the title's glyphs too)
	beq.s	.no
	addq.l	#2,sp
	move.l	a0,-(sp)
	move.l	a1,-(sp)
	lea	pal_q,a0		; (the play area's entries, in the vertical blank)
	lea	$ffff9800.w,a1
	rept	16
	move.l	(a0)+,(a1)+
	endr
	move.l	(sp)+,a1
	lea	hr_ev,a0
	move.l	a0,hr_p
	move.b	(a0),$fffffa21.w	; (stopped: counter and reload)
	move.b	#8,$fffffa1b.w		; counting the line ends
	move.b	2(a0),$fffffa21.w	; reload only: the next event's
	ifd	DEBUG_MEM
	addq.l	#1,$3ec.w
	endc
	move.l	(sp)+,a0
.x:	rts
.no:	addq.l	#2,sp
	rts

; Timer B: the current event (hr_p: count, type), then the next one's reload armed
hr_irq:
	movem.l	d0-d1/a0-a2,-(sp)
	move.b	$fffffa21.w,d1		; counter (just reloaded)
	move.l	hr_p,a1
	move.b	4(a1),$fffffa21.w	; reload for the event after the next one (its count)
	move.b	1(a1),d0
	ifd	DEBUG_MEM		; (test: interrupts per type at $3E0 + 4 x type, VBLs armed $3EC)
	ext.w	d0
	lsl.w	#2,d0
	lea	$3e0.w,a0
	addq.l	#1,(a0,d0.w)
	move.b	1(a1),d0
	endc
	beq	.nx			; (empty)
	lea	$ffff9800.w,a2
	cmp.b	#HR_HUD,d0
	bne	.play
	lea	hud_pal,a0		; the HUD's 16 entries
	move.w	#2000,d0		; the end of the line (the counter changes), then the border
.w:	cmp.b	$fffffa21.w,d1
	dbne	d0,.w
	rept	16
	move.l	(a0)+,(a2)+
	endr
	bra.s	.nx
.play:	lea	pal_q,a0		; after the band: the play area's back, Timer B stopped
	rept	16
	move.l	(a0)+,(a2)+
	endr
	clr.b	$fffffa1b.w
.nx:	addq.l	#2,a1
	move.l	a1,hr_p
	movem.l	(sp)+,d0-d1/a0-a2
	bclr	#0,$fffffa0f.w		; (MFP: software end of interrupt, ISRA bit 0)
	rte

	section	bss
hr_ev:		ds.b	8		; events: count before it, type
hr_p:		ds.l	1		; the current one
hr_vbl_old:	ds.l	1
hr_ok:		ds.b	1
	even
	section	text
