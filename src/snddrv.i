; snddrv.i - the Viewpoint sound driver: the Z80 program of 051-m1.m1 (Mr.Pac's driver,
; version 2.0, SNK standard driver family) translated routine by routine to the 68030.
; Model and reference: tools-py/vp_snd.py (same routine names: z_XXXX = s_XXXX = Z80 address);
; check: tools-py/test_snd.py, src/sndt.s; documentation: docs/sound.md.
;
; Interface (the caller saves its registers: every entry point may change d0-d7/a0-a5; a6 is
; never used, a7 only as the stack):
;   snd_drv_reset          the Z80 reset ($0000/$00D0)
;   snd_drv_nmi            d0.b = byte from the 68000 ($0066: queued; $03 = soft reset)
;   snd_drv_main           the main loop body ($013B) until the queue is empty (a system command
;                          waiting for its parameter byte goes on at the next call)
;   snd_drv_irq            d0.b = port 4 (timer flags: bit 1 = timer B, else timer A),
;                          d1.b = port 6 (ADPCM end flags: bit 7 = B, bits 5-0 = A channels)
; Provided by the caller (they preserve all registers): ym_wa / ym_wb (d0.b = register,
; d1.b = value; YM2610 part A / part B), ym_shadow_a (256 bytes: part A as written by ym_wa,
; read for the Z80's 'in a,($05)' = SSG register 7).
; Data: snd_rom = the M1 ROM $0000-$9FFF (SNDM1.DAT, tools-py/make_snd.py; load it with
; lzb_load into snd_rom, SNDM1_BUF bytes are available there), snd_ram = the Z80 RAM
; $F800-$FFFF (2 KB, same layout as the Z80's).
; Left out: BIOS slot switch ($01), RAM/ROM self-test ($10), YM write delays (rst $08/$10), the
; R-register random reply ($15/$16, port $0C replies), bank switching (unused), the polling loop,
; the track command $41 ('di / halt', not in the data).
;
; Inside: a5 = snd_z80+Z, so that every Z80 address x is the displacement x-Z(a5) (16 bits);
; a Z80 pointer p (word) becomes a 68030 one with 'eor.w #Z,dn / lea (a5,dn.w),an'. Z80 words
; are little-endian (read with move.w + ror.w #8: the 68030 accepts odd addresses). IX = a4,
; IY = a3 (68030 addresses), kept between the events like the Z80 registers (snd_ix, snd_iy;
; the interrupt restores them), D' in snd_altd (read by $0A80). d0/d1: arguments of ym_wa/ym_wb.

Z		equ	$8000

	section	text

; ---------------------------------------------------------------------------------------------
; entry points

snd_drv_reset:
	lea	snd_z80+Z,a5
	bra	z_reset

snd_drv_nmi:
	lea	snd_z80+Z,a5
	cmp.b	#$03,d0
	beq	z_0d26
	tst.b	d0			; $00 nothing, $01 slot switch, $10 self-test: left out
	beq	.r
	cmp.b	#$01,d0
	beq	.r
	cmp.b	#$10,d0
	beq	.r
	moveq	#0,d1
	move.b	$FE47-Z(a5),d1
	addq.b	#1,$FE47-Z(a5)
	and.b	#$3f,d1
	lea	$FE48-Z(a5),a0
	move.b	d0,(a0,d1.w)
.r:	rts

snd_drv_main:
	lea	snd_z80+Z,a5
	move.l	snd_ix,a4
	move.l	snd_iy,a3
.loop:	move.b	$FE46-Z(a5),d0
	cmp.b	$FE47-Z(a5),d0
	beq	.done			; queue empty
	move.l	snd_wait,d0
	beq	.byte
	clr.l	snd_wait		; a command was waiting for its parameter
	move.l	d0,a0
	bsr	z_01d8
	jsr	(a0)
	bra	.loop
.byte:	moveq	#0,d2			; $0146
	move.b	$FE46-Z(a5),d2
	addq.b	#1,$FE46-Z(a5)
	and.b	#$3f,d2
	lea	$FE48-Z(a5),a0
	move.b	(a0,d2.w),d2
	beq	.loop
	move.b	d2,$FE39-Z(a5)		; $0170
	bsr	z_0189
	bra	.loop
.done:	move.l	a4,snd_ix
	move.l	a3,snd_iy
	rts

snd_drv_irq:
	lea	snd_z80+Z,a5
	move.l	snd_ix,a4
	move.l	snd_iy,a3
	move.l	sp,snd_irqsp		; 'ld ($fe20),sp': a track command can leave from any depth
	bsr	z_1f1d
snd_irq_end:				; $22BB (the stack is back at snd_irqsp)
	tst.b	$FE2E-Z(a5)
	bne	z_1680
	bra	z_1687

z_ret:	rts

; leave the interrupt from a track command ('ld sp,($fe20) / jp $22bb')
irq_leave:
	move.l	snd_irqsp,sp
	bra	snd_irq_end

; $01D8: next queue byte (the caller checked there is one) -> d2.l (and $FE39)
z_01d8:	moveq	#0,d2
	move.b	$FE46-Z(a5),d2
	addq.b	#1,$FE46-Z(a5)
	and.b	#$3f,d2
	lea	$FE48-Z(a5),a1
	move.b	(a1,d2.w),d2
	move.b	d2,$FE39-Z(a5)
	rts

; ---------------------------------------------------------------------------------------------
; reset

z_reset:				; $00D0
	clr.l	snd_wait
	tst.l	snd_ix			; (first call: IX/IY at Z80 address 0)
	bne	.c
	lea	-Z(a5),a0
	move.l	a0,snd_ix
	move.l	a0,snd_iy
.c:	lea	$F800-Z(a5),a0
	move.w	#$800/4-1,d0
.clr:	clr.l	(a0)+
	dbra	d0,.clr
	st	$FE2C-Z(a5)
	st	$FE30-Z(a5)
	st	$FE31-Z(a5)
	move.b	#$03,$FE25-Z(a5)
	bsr	z_09dc
	bsr	z_0a0e
	bsr	z_09f5
	moveq	#$27,d0
	moveq	#$30,d1
	bsr	ym_wa
	moveq	#$10,d0
	moveq	#$01,d1
	bsr	ym_wa
	moveq	#$1c,d0
	moveq	#$00,d1
	bsr	ym_wa
	moveq	#3,d2			; ($FE95 $FC33 $FE2F $FE29 $FE28 = 0: cleared above)
	bsr	z_297c
	move.b	#$0a,$FE1E-Z(a5)
	bra	z_1664

; ---------------------------------------------------------------------------------------------
; dispatch

; d2.w = code ($FE39 set)
z_0189:	lea	$9E47-Z(a5),a0
	move.b	(a0,d2.w),d0
	move.b	d0,$FE3B-Z(a5)
	beq	.r
	subq.b	#1,d0
	beq	z_0b44
	subq.b	#1,d0
	beq	.song
	subq.b	#1,d0
	beq	z_01f9
	subq.b	#1,d0
	beq	z_04c7
	subq.b	#1,d0
	beq	z_08b3
	clr.b	$FE3B-Z(a5)
	clr.b	$FE39-Z(a5)
.r:	rts
.song:	clr.b	$FE23-Z(a5)		; $01BA
	bra	z_0f21

z_0b44:	moveq	#0,d0			; system commands, jump table $0B51
	move.b	$FE39-Z(a5),d0
	cmp.b	#$19,d0
	bhi	.r
	add.w	d0,d0
	lea	.tab(pc),a0
	move.w	(a0,d0.w),d0
	jmp	(a0,d0.w)
.r:	rts
.tab:	dc.w	.r-.tab,.r-.tab,z_0bc7-.tab,z_0d26-.tab,z_0d4a-.tab,z_0d87-.tab
	dc.w	z_0d9c-.tab,z_0dad-.tab,z_0db9-.tab,z_0dc3-.tab,p_0dcc-.tab,z_0dfc-.tab
	dc.w	z_0e08-.tab,z_0e32-.tab,p_0e55-.tab,z_0e46-.tab,.r-.tab,z_0deb-.tab
	dc.w	z_0e02-.tab,z_0e0d-.tab,p_0cd6-.tab,.r-.tab,.r-.tab,z_0cbe-.tab
	dc.w	p_0c66-.tab,p_0ca1-.tab

; system commands with a parameter: 'call $01d8' first (wait for the byte if needed)
p_0dcc:	lea	z_0dcf(pc),a0
	bra	z_param
p_0e55:	lea	z_0e58(pc),a0
	bra	z_param
p_0cd6:	lea	z_0cd9(pc),a0
	bra	z_param
p_0c66:	lea	z_0c69(pc),a0
	bra	z_param
p_0ca1:	lea	z_0ca4(pc),a0
z_param:
	move.b	$FE46-Z(a5),d0
	cmp.b	$FE47-Z(a5),d0
	bne	.now
	move.l	a0,snd_wait
	rts
.now:	bsr	z_01d8
	jmp	(a0)

z_0dcf:	tst.b	d2			; $0A nn: fade out the music, speed nn
	beq	z_0189
	lea	$FABE-Z(a5),a3
	move.b	$FE39-Z(a5),2(a3)
	move.b	#1,$FE23-Z(a5)
	move.b	#2,$FE36-Z(a5)
	move.b	#2,$FE37-Z(a5)
	rts

z_0e58:	tst.b	d2			; $0E nn: timer B
	beq	z_0189
	move.b	$FE39-Z(a5),d2
	bra	z_296a

z_0cd9:	cmp.b	#$10,d2			; $14 nn: stop the effect channels playing sample nn
	bcs	z_0189
	lea	$90C5-Z(a5),a0
	bsr	z_0c8a
	beq	.r
	lea	$FBEC-Z(a5),a3
	moveq	#$0b,d4
.l:	tst.b	(a3)
	beq	.1
	bsr	z_0d0f
.1:	tst.b	7(a3)
	beq	.2
	bsr	z_0d0f
.2:	lea	9(a3),a3
	addq.b	#1,d4
	cmp.b	#$0e,d4
	bne	.l
.r:	rts
z_0d0f:	move.b	$FE39-Z(a5),d0		; a3 = slot, d4 = $0B-$0D
	cmp.b	1(a3),d0
	bne	.r
	clr.b	(a3)
	clr.b	7(a3)
	movem.l	d4/a3,-(sp)
	moveq	#0,d2
	move.b	d4,d2
	bsr	z_15ad
	movem.l	(sp)+,d4/a3
.r:	rts

; bit d2 of the bitmap a0 (bit 7 first): Z = 0 if set
z_0c8a:	moveq	#0,d0
	move.b	d2,d0
	lsr.w	#3,d0
	move.b	(a0,d0.w),d0
	moveq	#7,d1
	and.b	d2,d1
	eor.b	#7,d1
	btst	d1,d0
	rts

z_0c69:	cmp.b	#$10,d2			; $18 nn: ADPCM-A sample
	bcs	z_0189
	lea	$90C5-Z(a5),a0
	bsr	z_0c8a
	beq	.r
	move.b	#$18,$FE3A-Z(a5)
	moveq	#0,d2
	move.b	$FE39-Z(a5),d2
	bra	z_0203
.r:	rts

z_0ca4:	cmp.b	#$10,d2			; $19 nn: ADPCM-B sample
	bcs	z_0189
	lea	$961D-Z(a5),a0
	bsr	z_0c8a
	beq	.r
	moveq	#0,d2
	move.b	$FE39-Z(a5),d2
	bra	z_04d1
.r:	rts

z_0dfc:	move.b	#1,$FC33-Z(a5)
	rts
z_0e08:	clr.b	$FC33-Z(a5)
	rts
z_0e02:	move.b	#1,$FC34-Z(a5)
	rts
z_0e0d:	clr.b	$FC34-Z(a5)
	rts
z_0deb:	clr.b	$FE23-Z(a5)
	and.b	#$c7,$FABE-Z(a5)
	rts
z_0cbe:	not.b	$FE3E-Z(a5)
	clr.b	$FE3F-Z(a5)
	rts
z_0e32:	lea	$FC07-Z(a5),a0		; clear $FC07-$FC30
	moveq	#$2a-1,d0
.c:	clr.b	(a0)+
	dbra	d0,.c
	rts
z_0e46:	cmp.b	#4,$FE40-Z(a5)
	beq	.r
	clr.b	$FE18-Z(a5)
	bra	z_09f5
.r:	rts

z_0bc7:	clr.b	$FE95-Z(a5)		; $02: song $5F
	clr.b	$FE23-Z(a5)
	moveq	#$5f,d2
	bra	z_0f39

z_0d26:	move.b	#1,$FE98-Z(a5)		; $03: soft reset
	bsr	z_b5b6
	bra	z_reset

z_b5b6:	move.b	#$b5,d0			; regs $B5, $B6 = 0 on both parts
	moveq	#0,d1
	bsr	ym_wa
	bsr	ym_wb
	addq.b	#1,d0
	bsr	ym_wa
	bra	ym_wb

z_0d4a:	clr.b	$FE95-Z(a5)		; $04: stop everything
	clr.b	$FE2F-Z(a5)
	clr.b	$FE29-Z(a5)
	clr.b	$FE28-Z(a5)
	clr.b	$FCD0-Z(a5)
	bsr	z_b5b6
	move.b	#$b6,d3			; register d after the writes above
	bsr	z_0a80
	bsr	z_09dc
	bsr	z_0a0e
	bsr	z_09f5
	bsr	z_1679
	st	$FE31-Z(a5)
	st	$FE30-Z(a5)
	rts				; ('push de' + ret: to $0004 = nops, $0008 = ret)

z_0d87:	clr.b	$FE95-Z(a5)		; $05: music off
	bsr	z_09dc
	st	$FE30-Z(a5)
	bsr	z_1679
	clr.b	$FE29-Z(a5)
	rts

z_0d9c:	clr.b	$FE95-Z(a5)		; $06: effects off
	moveq	#0,d3			; register d = 0 from $0B44
	bsr	z_0a80
	bsr	z_09f5
	st	$FE31-Z(a5)
	rts

z_0dad:	bsr	z_1664			; $07: enable
	clr.b	$FE30-Z(a5)
	clr.b	$FE31-Z(a5)
	rts
z_0db9:	clr.b	$FE30-Z(a5)		; $08: music on
	bra	z_1664
z_0dc3:	clr.b	$FE31-Z(a5)		; $09: effects on
	bra	z_1664

; ---------------------------------------------------------------------------------------------
; chip helpers

z_09dc:	moveq	#$28,d0			; key off FM 1, 2, 4, 5
	moveq	#1,d1
	bsr	ym_wa
	moveq	#2,d1
	bsr	ym_wa
	moveq	#5,d1
	bsr	ym_wa
	moveq	#6,d1
	bra	ym_wa

z_09f5:	cmp.b	#4,$FE40-Z(a5)		; SSG volumes 0
	beq	.r
	moveq	#8,d0
	moveq	#0,d1
	bsr	ym_wa
	moveq	#9,d0
	bsr	ym_wa
	moveq	#$0a,d0
	bra	ym_wa
.r:	rts

z_0a0e:	move.b	#$1c,snd_altd		; ADPCM stop (d' = $1C)
	moveq	#0,d0
	move.b	#$87,d1
	bsr	ym_wb
	moveq	#$1c,d0
	moveq	#$07,d1
	bsr	ym_wa
	tst.b	$FE42-Z(a5)
	bne	.1
	moveq	#0,d0
	move.b	#$88,d1
	bsr	ym_wb
	moveq	#$1c,d0
	moveq	#$08,d1
	bsr	ym_wa
.1:	tst.b	$FE43-Z(a5)
	bne	.2
	moveq	#0,d0
	move.b	#$90,d1
	bsr	ym_wb
	moveq	#$1c,d0
	moveq	#$10,d1
	bsr	ym_wa
.2:	tst.b	$FE44-Z(a5)
	bne	.3
	moveq	#0,d0
	move.b	#$a0,d1
	bsr	ym_wb
	moveq	#$1c,d0
	moveq	#$20,d1
	bsr	ym_wa
.3:	cmp.b	#3,$FE40-Z(a5)
	beq	.4
	bsr	z_bstop
.4:	moveq	#$1c,d0
	moveq	#0,d1
	bsr	ym_wa
	moveq	#1,d0
	moveq	#$3f,d1
	bra	ym_wb

z_bstop:	moveq	#$10,d0			; $10 = 1, $10 = 0, $1C = $80
	moveq	#1,d1
	bsr	ym_wa
	moveq	#0,d1
	bsr	ym_wa
	moveq	#$1c,d0
	move.b	#$80,d1
	bra	ym_wa

; stop the effects; d3.b = register d (the key off writes use d and d' as they are)
z_0a80:	tst.b	$FE2F-Z(a5)
	bne	.a
	tst.b	$FC35-Z(a5)
	beq	.slots
.a:	cmp.b	#3,$FE40-Z(a5)
	beq	.slots
	bsr	z_bstop
	moveq	#0,d1
	bsr	ym_wa
	clr.b	$FC35-Z(a5)
	clr.b	$FE2F-Z(a5)
	clr.b	$FCD0-Z(a5)
	moveq	#$1c,d3
.slots:	lea	$FBEC-Z(a5),a0
	lea	$FE42-Z(a5),a1
	moveq	#$08,d2
.l:	tst.b	(a1)+
	bne	.n
	tst.b	(a0)
	bne	.k
	tst.b	7(a0)
	beq	.n
.k:	clr.b	(a0)
	clr.b	7(a0)
	move.b	d3,d0
	move.b	d2,d1
	or.b	#$80,d1
	bsr	ym_wb
	move.b	snd_altd,d0
	move.b	d2,d1
	bsr	ym_wa
.n:	lea	9(a0),a0
	add.b	d2,d2
	cmp.b	#$40,d2
	bne	.l
	rts

z_1664:	moveq	#$27,d0
	moveq	#$3f,d1
	bra	ym_wa
z_1679:	moveq	#$27,d0
	moveq	#$35,d1
	bra	ym_wa
z_1680:	moveq	#$27,d0
	moveq	#$1f,d1
	bra	ym_wa
z_1687:	moveq	#$27,d0
	moveq	#$2f,d1
	bra	ym_wa

z_296a:	moveq	#$26,d0			; timer B = d2.b
	move.b	d2,d1
	bsr	ym_wa
	move.b	d2,$FAD4-Z(a5)
	rts

z_297c:	and.w	#$0f,d2			; timer A from the table $2A8A
	add.w	d2,d2
	lea	$2A8A-Z(a5),a0
	add.w	d2,a0
	moveq	#$25,d0
	move.b	(a0)+,d1
	bsr	ym_wa
	move.b	d1,$FAD3-Z(a5)
	moveq	#$24,d0
	move.b	(a0),d1
	bsr	ym_wa
	move.b	d1,$FAD2-Z(a5)
	rts

z_2958:	and.b	#7,d3			; quantize of track d2.w = d3 (no address register used)
	move.b	d3,($FCD9-Z,a5,d2.w)
	rts

; ---------------------------------------------------------------------------------------------
; ADPCM-A effects

z_01f9:	move.b	$FE39-Z(a5),$FE3A-Z(a5)	; type 3: effect
	moveq	#0,d2
	move.b	$FE39-Z(a5),d2
	sub.b	#$c0,d2
	lea	$9F87-Z(a5),a0
	move.b	(a0,d2.w),d2

; start sample d2.w on an effect channel
z_0203:	move.b	$FE3A-Z(a5),d0
	cmp.b	$9FC7-Z(a5),d0
	beq	.ok
	tst.b	$FE31-Z(a5)
	bne	.r
.ok:	cmp.b	#$c0,d2
	bcc	z_03df
	move.w	d2,d0
	mulu.w	#11,d0
	lea	$90E5-Z(a5),a4
	add.w	d0,a4
	move.b	d2,d7			; (A' = sample number)
	bsr	z_037a
	bmi	.r
	subq.b	#8,d3
	moveq	#8,d0
	add.b	d3,d0
	move.b	10(a4),d1
	bsr	ym_wb
	bra	z_0232
.r:	rts

; key off, flags, start/end, key on of ADPCM-A channel d3.w (a4 = sample entry)
z_0232:	and.w	#$ff,d3
	lea	$2AD8-Z(a5),a0
	move.b	(a0,d3.w),d7		; d7 = channel bit
	moveq	#0,d0
	move.b	d7,d1
	or.b	#$80,d1
	bsr	ym_wb
	moveq	#$1c,d0
	move.b	d7,d1
	bsr	ym_wa
	moveq	#0,d1
	bsr	ym_wa
	move.w	d3,d0			; $FC07 + 7 * channel
	lsl.w	#3,d0
	sub.w	d3,d0
	lea	$FC07-Z(a5),a0
	add.w	d0,a0
	move.b	5(a4),(a0)
	beq	.norep
	move.b	6(a4),1(a0)
	move.b	7(a4),2(a0)
	move.b	8(a4),3(a0)
	move.b	9(a4),4(a0)
	move.b	3(a4),5(a0)
	move.b	4(a4),6(a0)
	move.b	8(a4),d5
	move.b	9(a4),d6
	bra	.go
.norep:	move.b	3(a4),d5
	move.b	4(a4),d6
.go:	move.b	2(a4),d4
	lsl.w	#8,d4
	move.b	1(a4),d4
	bsr	z_02ab
	tst.b	$FE28-Z(a5)
	bne	.k
	moveq	#1,d0
	moveq	#$3f,d1
	bsr	ym_wb
.k:	moveq	#0,d0
	move.b	d7,d1
	bra	ym_wb

; ADPCM-A channel d3: start d4.w, end d6:d5
z_02ab:	moveq	#$10,d0
	add.b	d3,d0
	move.b	d4,d1
	bsr	ym_wb
	addq.b	#8,d0
	move.w	d4,d1
	lsr.w	#8,d1
	bsr	ym_wb
	addq.b	#8,d0
	move.b	d5,d1
	bsr	ym_wb
	addq.b	#8,d0
	move.b	d6,d1
	bra	ym_wb

; effect slot ($FBEC, 3 x 9 bytes) for the sample a4: a0 = slot, d3 = $0B-$0D; d3 = -1 (N) if none
slot_search:
	move.b	(a4),d5			; priority
	lea	$FBEC-Z(a5),a0
	moveq	#$0b,d3
.l1:	tst.b	(a0)
	bne	.n1
	tst.b	7(a0)
	beq	.found
.n1:	lea	9(a0),a0
	addq.b	#1,d3
	cmp.b	#$0e,d3
	bne	.l1
	lea	$FBEC-Z(a5),a0
	moveq	#$0b,d3
.l2:	tst.b	(a0)
	beq	.c7
	cmp.b	2(a0),d5
	bhi	.n2			; busy with a lower priority value: next
.c7:	tst.b	7(a0)
	beq	.found
	cmp.b	8(a0),d5
	bls	.found
.n2:	lea	9(a0),a0
	addq.b	#1,d3
	cmp.b	#$0e,d3
	bne	.l2
	moveq	#-1,d3
	rts
.found:	tst.b	d3
	rts

z_037a:	bsr	slot_search
	bmi	.r
	clr.b	7(a0)
	clr.b	8(a0)
	st	(a0)
	move.b	(a4),2(a0)
	move.b	d7,1(a0)
	tst.b	d3
.r:	rts

z_045f:	bsr	slot_search
	bmi	.r
	st	7(a0)
	move.b	(a4),8(a0)
	clr.b	(a0)
	move.b	$FE39-Z(a5),1(a0)
	clr.b	2(a0)
	tst.b	d3
.r:	rts

; effect sequence (sample number d2 >= $C0): a track on ADPCM-A channel 3-5
z_03df:	sub.b	#$c0,d2
	add.w	d2,d2
	lea	$95F7-Z(a5),a0
	move.w	(a0,d2.w),d0
	ror.w	#8,d0
	eor.w	#Z,d0
	lea	(a5,d0.w),a4
	tst.b	$FE31-Z(a5)
	bne	.r
	bsr	z_045f
	bmi	.r
	cmp.b	#$0c,d3
	beq	.c
	cmp.b	#$0d,d3
	beq	.d
	lea	$FDE8-Z(a5),a3
	clr.b	$F947-Z(a5)
	clr.b	$FA77-Z(a5)
	moveq	#$0b,d2
	bra	.go
.c:	lea	$FDF8-Z(a5),a3
	clr.b	$F937-Z(a5)
	clr.b	$FA67-Z(a5)
	moveq	#$0c,d2
	bra	.go
.d:	lea	$FE08-Z(a5),a3
	clr.b	$F917-Z(a5)
	clr.b	$FA47-Z(a5)
	moveq	#$0d,d2
.go:	moveq	#7,d3
	bsr	z_2958
	clr.b	(a3)
	move.b	3(a4),d0
	or.b	#$c0,d0
	move.b	d0,1(a3)
	lea	1(a4),a0
	bra	track_ptr
.r:	rts

; track a3: pointer and loop point = the little-endian word at a0
track_ptr:
	move.b	(a0)+,d0
	move.b	d0,9(a3)
	move.b	d0,11(a3)
	move.b	(a0),d0
	move.b	d0,10(a3)
	move.b	d0,12(a3)
	rts

; IRQ: end flag of ADPCM-A channel d2.w (repeat or free the effect slot)
z_02cd:	lea	$2AD8-Z(a5),a0
	move.b	(a0,d2.w),d7		; d7 = channel bit
	moveq	#$1c,d0
	move.b	d7,d1
	bsr	ym_wa
	moveq	#0,d1
	bsr	ym_wa
	move.w	d2,d0
	lsl.w	#3,d0
	sub.w	d2,d0
	lea	$FC07-Z(a5),a0
	add.w	d0,a0
	move.b	(a0),d1
	beq	.free
	cmp.b	#$ff,d1
	beq	.rep
	subq.b	#1,(a0)
	beq	.last
.rep:	move.b	2(a0),d4
	lsl.w	#8,d4
	move.b	1(a0),d4
	move.b	3(a0),d5
	move.b	4(a0),d6
	bra	.go
.last:	move.b	4(a0),d4
	lsl.w	#8,d4
	move.b	3(a0),d4
	addq.w	#1,d4
	move.b	5(a0),d5
	move.b	6(a0),d6
	move.b	d6,d0
	lsl.w	#8,d0
	move.b	d5,d0
	move.w	d4,d1
	sub.w	d0,d1
	beq	.go
	bpl	.free
.go:	move.b	d2,d3
	bsr	z_02ab
	moveq	#0,d0
	move.b	d7,d1
	bra	ym_wb
.free:	move.b	d2,d6			; $0323
	bsr	z_0331
	bmi	.r
	clr.b	(a4)
	clr.b	2(a4)
.r:	rts

; a4 = effect slot of ADPCM-A channel d6.b (3-5); d0 < 0 (N) for the channels 0-2
z_0331:	moveq	#0,d0
	move.b	d6,d0
	subq.w	#3,d0
	bmi	.r
	move.w	d0,d1
	lsl.w	#3,d1
	add.w	d0,d1
	lea	$FBEC-Z(a5),a4
	add.w	d1,a4
	moveq	#0,d0
.r:	rts

; ---------------------------------------------------------------------------------------------
; ADPCM-B

z_04c7:	move.b	$FE39-Z(a5),$FE3A-Z(a5)	; type 4 (no code of the game)
	moveq	#0,d2
	move.b	$FE39-Z(a5),d2
	sub.b	#$80,d2
	lea	$9F47-Z(a5),a0
	move.b	(a0,d2.w),d2

; ADPCM-B sample d2.w
z_04d1:	cmp.b	#$c0,d2
	bcc	z_0821
	move.w	d2,d0
	mulu.w	#26,d0
	lea	$963D-Z(a5),a4
	add.w	d0,a4
	lea	$FCD0-Z(a5),a3
	clr.b	$FE40-Z(a5)
	move.b	$FE3A-Z(a5),d0
	cmp.b	$9FC7-Z(a5),d0
	bne	.n
	move.b	#3,$FE40-Z(a5)
	bra	.ok
.n:	tst.b	$FE31-Z(a5)
	bne	.r
.ok:	tst.b	(a3)
	beq	.1
	move.b	2(a3),d0
	cmp.b	(a4),d0
	bcs	.r
.1:	tst.b	$FC35-Z(a5)
	beq	.2
	move.b	$FC36-Z(a5),d0
	cmp.b	(a4),d0
	bcs	.r
.2:	clr.b	$FC35-Z(a5)
	move.b	d2,1(a3)
	st	$FE2F-Z(a5)
	clr.b	$FC3E-Z(a5)
	st	(a3)
	move.b	(a4),2(a3)
	lea	$FC80-Z(a5),a3
	move.b	14(a4),d1
	and.b	#$30,d1
	lsl.b	#2,d1
	move.b	d1,1(a3)
	moveq	#$11,d0
	bsr	ym_wa
	move.b	12(a4),d1
	move.b	d1,11(a3)
	moveq	#$1b,d0
	bsr	ym_wa
	bsr	z_07c2
	move.b	12(a4),d2
	bsr	z_1ce2
	bsr	z_1e75
	move.b	11(a4),d4
	lsl.w	#8,d4
	move.b	10(a4),d4
	bsr	z_bstart
	bsr	z_05ee
	move.b	#$80,(a3)
	moveq	#$10,d0
	move.b	#$80,d1
	bra	ym_wa
.r:	rts

; $10 = 1, $1C = $80, $1C = 0, $10 = 0 (a3 = $FC80)
z_bstart:
	moveq	#$10,d0
	moveq	#1,d1
	bsr	ym_wa
	moveq	#$1c,d0
	move.b	#$80,d1
	bsr	ym_wa
	clr.b	12(a3)
	moveq	#0,d1
	bsr	ym_wa
	clr.b	(a3)
	moveq	#$10,d0
	bra	ym_wa

; delta-N d4.w, start, end, repeat of the ADPCM-B sample a4 (a3 = $FC80)
z_05ee:	move.b	d4,9(a3)
	moveq	#$19,d0
	move.b	d4,d1
	bsr	ym_wa
	move.w	d4,d1
	lsr.w	#8,d1
	move.b	d1,10(a3)
	moveq	#$1a,d0
	bsr	ym_wa
	move.b	d4,$FA8A-Z(a5)
	move.b	d1,$FA8B-Z(a5)
	moveq	#$12,d0
	move.b	1(a4),d1
	move.b	d1,2(a3)
	bsr	ym_wa
	moveq	#$13,d0
	move.b	2(a4),d1
	move.b	d1,3(a3)
	bsr	ym_wa
	moveq	#$14,d0
	move.b	3(a4),d1
	move.b	d1,4(a3)
	bsr	ym_wa
	moveq	#$15,d0
	move.b	4(a4),d1
	move.b	d1,5(a3)
	bsr	ym_wa
	move.b	3(a4),$FC43-Z(a5)
	move.b	4(a4),$FC44-Z(a5)
	move.b	5(a4),d0
	beq	.r
	move.b	d0,$FC3E-Z(a5)
	move.b	6(a4),$FC3F-Z(a5)
	move.b	7(a4),$FC40-Z(a5)
	move.b	8(a4),$FC41-Z(a5)
	move.b	9(a4),$FC42-Z(a5)
	move.b	2(a4),d4
	lsl.w	#8,d4
	move.b	1(a4),d4
	move.b	9(a4),d5
	lsl.w	#8,d5
	move.b	8(a4),d5
	bra	z_076c
.r:	rts

; ADPCM-B note: restart the sample a4 with delta-N d4.w (a3 = $FC80)
z_05f8:	moveq	#$11,d0
	moveq	#0,d1
	bsr	ym_wa
	moveq	#$14,d0
	bsr	ym_wa
	moveq	#$15,d0
	bsr	ym_wa
	bsr	z_bstart
	bsr	z_05ee
	move.b	$FA88-Z(a5),d0
	tst.b	$FC38-Z(a5)
	beq	.1
	move.b	$FA89-Z(a5),d0
.1:	tst.b	d0
	bne	.2
	moveq	#$1b,d0
	move.b	11(a3),d1
	bsr	ym_wa
.2:	move.b	#$80,(a3)
	moveq	#$10,d0
	move.b	#$80,d1
	bra	ym_wa

; ADPCM-B tie: delta-N d4.w only (a3 = $FC80)
z_06c0:	move.b	d4,$FA8A-Z(a5)
	move.w	d4,d1
	lsr.w	#8,d1
	move.b	d1,$FA8B-Z(a5)
	move.b	$FA88-Z(a5),d0
	tst.b	$FC38-Z(a5)
	beq	.1
	move.b	$FA89-Z(a5),d0
.1:	tst.b	d0
	bne	.2
	moveq	#$1b,d0
	move.b	11(a3),d1
	bsr	ym_wa
.2:	move.b	d4,9(a3)
	moveq	#$19,d0
	move.b	d4,d1
	bsr	ym_wa
	move.w	d4,d1
	lsr.w	#8,d1
	move.b	d1,10(a3)
	moveq	#$1a,d0
	bra	ym_wa

; IRQ: ADPCM-B end flag (repeat, or end of the effect)
z_06f2:	move.l	a3,-(sp)
	move.b	$FC3E-Z(a5),d0
	beq	.end
	cmp.b	#$ff,d0
	beq	.rep
	subq.b	#1,d0
	move.b	d0,$FC3E-Z(a5)
	bne	.rep
	move.w	$FC41-Z(a5),d4
	ror.w	#8,d4
	addq.w	#1,d4
	move.w	$FC43-Z(a5),d5
	ror.w	#8,d5
	cmp.w	d5,d4
	beq	.end
	bra	.go
.rep:	move.w	$FC3F-Z(a5),d4
	ror.w	#8,d4
	move.w	$FC41-Z(a5),d5
	ror.w	#8,d5
.go:	moveq	#$10,d0
	moveq	#0,d1
	bsr	ym_wa
	moveq	#$1c,d0
	move.b	#$80,d1
	bsr	ym_wa
	moveq	#0,d1
	bsr	ym_wa
	bsr	z_076c
	moveq	#$10,d0
	move.b	#$80,d1
	bsr	ym_wa
	bra	.out
.end:	moveq	#$10,d0
	moveq	#0,d1
	bsr	ym_wa
	clr.b	$FCD0-Z(a5)
	tst.b	$FC35-Z(a5)
	bne	.out
	tst.b	$FE2F-Z(a5)
	beq	.z
	lea	$FAA4-Z(a5),a0		; $074D
	lea	$FA8A-Z(a5),a1
	moveq	#26-1,d0
.cp:	move.b	(a0)+,(a1)+
	dbra	d0,.cp
.z:	clr.b	$FE2F-Z(a5)
.out:	move.l	(sp)+,a3
	rts

; ADPCM-B start d4.w, end d5.w (a3 = $FC80)
z_076c:	lea	$FC80-Z(a5),a3
	moveq	#$12,d0
	move.b	d4,d1
	move.b	d1,2(a3)
	bsr	ym_wa
	moveq	#$13,d0
	move.w	d4,d1
	lsr.w	#8,d1
	move.b	d1,3(a3)
	bsr	ym_wa
	moveq	#$14,d0
	move.b	d5,d1
	move.b	d1,4(a3)
	bsr	ym_wa
	moveq	#$15,d0
	move.w	d5,d1
	lsr.w	#8,d1
	move.b	d1,5(a3)
	bra	ym_wa

z_07c2:	lea	$FA8A-Z(a5),a0
	lea	$FAA4-Z(a5),a1
	moveq	#26-1,d0
.cp:	move.b	(a0)+,(a1)+
	dbra	d0,.cp

; sweep/ramp parameters of the ADPCM-B sample a4
z_07cf:	move.b	13(a4),$FA90-Z(a5)
	move.b	14(a4),d0
	and.b	#$0f,d0
	move.b	d0,$FA8F-Z(a5)
	move.b	15(a4),$FA92-Z(a5)
	move.b	16(a4),$FA93-Z(a5)
	move.b	17(a4),$FA94-Z(a5)
	move.b	18(a4),$FA95-Z(a5)
	move.b	19(a4),$FA96-Z(a5)
	move.b	20(a4),$FA97-Z(a5)
	clr.b	$FA8C-Z(a5)
	clr.b	$FA8D-Z(a5)
	move.b	21(a4),$FA9C-Z(a5)
	move.b	22(a4),$FAA1-Z(a5)
	move.b	23(a4),$FA9D-Z(a5)
	move.b	24(a4),$FA9E-Z(a5)
	move.b	25(a4),$FA9F-Z(a5)
	rts

; ADPCM-B effect sequence (d2 >= $C0): the track $FDD8
z_0821:	sub.b	#$c0,d2
	add.w	d2,d2
	lea	$9BB9-Z(a5),a0
	move.w	(a0,d2.w),d0
	ror.w	#8,d0
	eor.w	#Z,d0
	lea	(a5,d0.w),a4
	move.b	$FE3A-Z(a5),d0
	cmp.b	$9FC7-Z(a5),d0
	beq	.ok
	tst.b	$FE31-Z(a5)
	bne	.r
.ok:	lea	$FCD0-Z(a5),a3
	move.b	(a4),d5
	tst.b	(a3)
	beq	.1
	cmp.b	2(a3),d5
	bhi	.r
.1:	tst.b	$FC35-Z(a5)
	beq	.2
	cmp.b	$FC36-Z(a5),d5
	bhi	.r
.2:	clr.b	(a3)
	move.b	d5,$FC36-Z(a5)
	st	$FC35-Z(a5)
	st	$FE2F-Z(a5)
	clr.b	$F927-Z(a5)
	clr.b	$FA57-Z(a5)
	lea	$FDD8-Z(a5),a3
	moveq	#$0e,d2
	moveq	#7,d3
	bsr	z_2958
	clr.b	(a3)
	move.b	4(a4),d0
	or.b	#$c0,d0
	move.b	d0,1(a3)
	lea	1(a4),a0
	bsr	track_ptr
	lea	$FAC6-Z(a5),a3
	move.b	3(a4),7(a3)
.r:	rts

; ---------------------------------------------------------------------------------------------
; SSG jingle

z_08b3:	move.b	$FE39-Z(a5),$FE3A-Z(a5)	; type 5: SSG jingle ($7F coin)
	moveq	#0,d2
	move.b	$FE39-Z(a5),d2

z_08ba:	clr.b	$F806-Z(a5)		; d2.b = jingle code
	clr.b	$F811-Z(a5)
	clr.b	$F81C-Z(a5)
	sub.b	#$60,d2
	and.w	#$ff,d2
	add.w	d2,d2
	lea	$416C-Z(a5),a0
	move.w	(a0,d2.w),d0
	ror.w	#8,d0
	eor.w	#Z,d0
	lea	(a5,d0.w),a4
	lea	$FD98-Z(a5),a3
	move.b	$FE3A-Z(a5),d0
	cmp.b	$9FC7-Z(a5),d0
	bne	.n
	move.b	#4,$FE40-Z(a5)
	bra	.ok
.n:	tst.b	$FE31-Z(a5)
	bne	.r
.ok:	move.b	(a4),d5
	tst.b	$FE18-Z(a5)
	beq	.1
	cmp.b	$FE19-Z(a5),d5
	bhi	.r
.1:	move.b	d5,$FE19-Z(a5)
	st	$FE18-Z(a5)
	bsr	z_09f5
	clr.b	$F827-Z(a5)
	clr.b	$F877-Z(a5)
	clr.b	$F887-Z(a5)
	clr.b	$F897-Z(a5)
	clr.b	$F957-Z(a5)
	clr.b	$F9A7-Z(a5)
	clr.b	$F9B7-Z(a5)
	clr.b	$F9C7-Z(a5)
	lea	.tr(pc),a2
.l:	move.w	(a2)+,d2
	bmi	.e
	move.w	(a2)+,d0
	lea	(a5,d0.w),a3
	moveq	#7,d3
	bsr	z_2958
	clr.b	(a3)
	move.w	(a2)+,d0
	move.b	(a4,d0.w),1(a3)
	move.w	(a2)+,d0
	lea	(a4,d0.w),a0
	bsr	track_ptr
	bra	.l
.e:	move.b	13(a4),$FE1A-Z(a5)
.r:	rts
.tr:	dc.w	5,$FD98-Z,9,1, 6,$FDA8-Z,10,3, 7,$FDB8-Z,11,5, 0,$FDC8-Z,12,7, -1

; ---------------------------------------------------------------------------------------------
; song start

z_0f21:	moveq	#0,d2			; type 2: song $FE39
	move.b	$FE39-Z(a5),d2
z_0f25:	tst.b	$FE30-Z(a5)		; song d2.b
	bne	z_ret
	tst.b	$FE2F-Z(a5)
	bne	z_0f49
	tst.b	$FC35-Z(a5)
	bne	z_0f49
z_0f39:	clr.b	$FC3E-Z(a5)
	moveq	#$10,d0
	moveq	#1,d1
	bsr	ym_wa
	moveq	#0,d1
	bsr	ym_wa
z_0f49:	st	$FE29-Z(a5)
	st	$FE28-Z(a5)
	sub.b	#$20,d2			; (bank table $2B40: all 0, no switching)
	and.w	#$ff,d2
	add.w	d2,d2
	lea	$40EC-Z(a5),a0
	move.w	(a0,d2.w),d0
	ror.w	#8,d0
	eor.w	#Z,d0
	lea	(a5,d0.w),a4
	lea	$FCE8-Z(a5),a3
	bsr	z_09dc
	lea	.clr(pc),a0
.c:	move.w	(a0)+,d0
	beq	.c2
	clr.b	(a5,d0.w)
	bra	.c
.c2:	move.b	23(a4),d2
	move.b	d2,$FE2B-Z(a5)
	bsr	z_296a
	lea	.tr(pc),a2
	lea	1(a4),a1		; track pointers in the header
.l:	move.w	(a2)+,d2
	bmi	.e
	move.w	(a2)+,d0
	lea	(a5,d0.w),a3
	moveq	#7,d3
	bsr	z_2958
	clr.b	(a3)
	move.w	(a2)+,d0
	move.b	(a4,d0.w),d1
	or.b	#$c0,d1
	move.b	d1,1(a3)
	move.w	(a2)+,d0
	beq	.nf
	move.b	#$c0,(a5,d0.w)
.nf:	move.l	a1,a0
	bsr	track_ptr
	addq.l	#2,a1
	bra	.l
.e:	tst.b	$FE23-Z(a5)
	bne	.f
	lea	$FABE-Z(a5),a3
	move.b	24(a4),$FABF-Z(a5)
	move.b	26(a4),$FAC5-Z(a5)
	moveq	#1,d0
	move.b	25(a4),d1
	move.b	d1,$FAC4-Z(a5)
	bsr	ym_wb
	clr.b	$FE34-Z(a5)
	clr.b	$FE35-Z(a5)
.f:	bra	z_1687
.r:	rts
.clr:	dc.w	$F837-Z,$F847-Z,$F857-Z,$F867-Z,$F8A7-Z,$F8B7-Z,$F8C7-Z,$F8D7-Z,$F8E7-Z,$F8F7-Z
	dc.w	$F907-Z,$F967-Z,$F977-Z,$F987-Z,$F997-Z,$F9D7-Z,$F9E7-Z,$F9F7-Z,$FA07-Z,$FA17-Z
	dc.w	$FA27-Z,$FA37-Z,0
.tr:	dc.w	1,$FCE8-Z,27,$FB63-Z, 2,$FCF8-Z,29,$FB64-Z, 3,$FD08-Z,31,$FBEA-Z
	dc.w	4,$FD18-Z,33,$FBEB-Z, 8,$FD28-Z,35,0, 9,$FD38-Z,37,0, 10,$FD48-Z,39,0
	dc.w	11,$FD58-Z,41,0, 12,$FD68-Z,43,0, 13,$FD78-Z,45,0, 14,$FD88-Z,47,0, -1

; ---------------------------------------------------------------------------------------------
; timer interrupt

z_1f1d:	st	$FE2D-Z(a5)		; d0 = port 4, d1 = port 6
	st	$FE2E-Z(a5)
	move.b	#$ee,$FE20-Z(a5)	; saved SP ($FFEE: the IRQ taken in the main loop)
	st	$FE21-Z(a5)
	move.w	d0,-(sp)
	move.b	d1,$FE33-Z(a5)
	bpl	.a
	bsr	z_06f2
.a:	moveq	#5,d2
.l:	btst	d2,$FE33-Z(a5)
	beq	.n
	move.w	d2,-(sp)
	bsr	z_02cd
	move.w	(sp)+,d2
.n:	subq.w	#1,d2
	bpl	.l
	move.w	(sp)+,d0
	move.b	d0,$FE32-Z(a5)
	btst	#1,d0
	bne	z_2035
	clr.b	$FE2D-Z(a5)		; timer A ($1F85)
	move.b	#1,$FC38-Z(a5)
	bsr	z_11f4
	bsr	z_1d1d
	bsr	z_1c61
	bsr	z_1e8c
	moveq	#1,d2
	bsr	z_1a80
	moveq	#2,d2
	bsr	z_1a80
	moveq	#3,d2
	bsr	z_1a80
	moveq	#4,d2
	bsr	z_1a80			; d4 = register E
	tst.b	$FE18-Z(a5)
	beq	.seq
	; register E goes from one SSG track to the next: a key off ($133C with d = 0) writes
	; the period of the 'note' left in e by the previous routine
	move.b	#5,$FE38-Z(a5)
	lea	$FD98-Z(a5),a4
	bsr	z_2126
	move.b	#6,$FE38-Z(a5)
	lea	$FDA8-Z(a5),a4
	bsr	z_2126
	move.b	#7,$FE38-Z(a5)
	lea	$FDB8-Z(a5),a4
	bsr	z_2126
	clr.b	$FE38-Z(a5)
	lea	$FDC8-Z(a5),a4
	bsr	z_2126
.seq:	tst.b	$FBF3-Z(a5)
	beq	.s2
	move.b	#$0b,$FE38-Z(a5)
	lea	$FDE8-Z(a5),a4
	bsr	z_2126
.s2:	tst.b	$FBFC-Z(a5)
	beq	.s3
	move.b	#$0c,$FE38-Z(a5)
	lea	$FDF8-Z(a5),a4
	bsr	z_2126
.s3:	tst.b	$FC05-Z(a5)
	beq	.s4
	move.b	#$0d,$FE38-Z(a5)
	lea	$FE08-Z(a5),a4
	bsr	z_2126
.s4:	tst.b	$FC35-Z(a5)
	beq	.r
	lea	$FAC6-Z(a5),a3
	move.b	#$0e,$FE38-Z(a5)
	lea	$FDD8-Z(a5),a4
	bra	z_2126
.r:	rts

z_2035:	clr.b	$FE2E-Z(a5)		; timer B: the music tracks
	clr.b	$FC38-Z(a5)
	tst.b	$FE29-Z(a5)
	beq	.r
	lea	$FCE8-Z(a5),a4
	lea	$FABE-Z(a5),a3
	tst.b	$FE23-Z(a5)
	beq	.f0
	bsr	z_18ee
.f0:	moveq	#1,d2			; FM 1-4
.fm:	move.w	d2,-(sp)
	move.b	d2,$FE38-Z(a5)
	lsl.w	#4,d2
	lea	$FCE8-16-Z(a5),a4
	add.w	d2,a4
	bsr	z_2126
	tst.b	$FE23-Z(a5)
	beq	.f1
	bsr	z_19d7
.f1:	move.w	(sp)+,d2
	addq.w	#1,d2
	cmp.w	#5,d2
	bne	.fm
	moveq	#8,d2			; ADPCM-A 0-5
.aa:	move.w	d2,-(sp)
	move.b	d2,$FE38-Z(a5)
	lsl.w	#4,d2
	lea	$FD28-$80-Z(a5),a4
	add.w	d2,a4
	bsr	z_2126
	tst.b	$FE23-Z(a5)
	beq	.a1
	bsr	z_19f9
.a1:	move.w	(sp)+,d2
	addq.w	#1,d2
	cmp.w	#14,d2
	bne	.aa
	move.b	#$0e,$FE38-Z(a5)	; ADPCM-B
	lea	$FD88-Z(a5),a4
	bsr	z_2126
	tst.b	$FE23-Z(a5)
	beq	.r
	bra	z_1a38
.r:	rts

; ---------------------------------------------------------------------------------------------
; timer A: SSG sweeps

z_11f4:	tst.b	$FE31-Z(a5)
	beq	.run
	bsr	z_09f5
	cmp.b	#4,$FE40-Z(a5)
	beq	.r
	clr.b	$FE18-Z(a5)
.r:	rts
.run:	move.l	a4,-(sp)
	lea	$F806-Z(a5),a4
	moveq	#0,d6
	moveq	#2,d7
.l:	tst.b	(a4)
	beq	.n
	bsr	z_1229
.n:	addq.b	#2,d6
	lea	11(a4),a4
	dbra	d7,.l
	move.l	(sp)+,a4
	rts

z_1229:	subq.b	#1,8(a4)		; a4 = sweep, d6 = register (d6/d7/a4 kept)
	bne	.r
	move.b	2(a4),d2
	lsl.w	#8,d2
	move.b	1(a4),d2
	move.b	4(a4),d3
	lsl.w	#8,d3
	move.b	3(a4),d3
	sub.w	d3,d2
	cmp.w	#$70,d2
	bcc	.1
	move.b	#1,$FE3F-Z(a5)
	moveq	#$70,d2
.1:	move.b	d6,d0
	move.b	d2,d1
	bsr	ym_wa
	addq.b	#1,d0
	move.w	d2,d1
	lsr.w	#8,d1
	bsr	ym_wa
	move.b	7(a4),8(a4)
	move.b	4(a4),d2
	lsl.w	#8,d2
	move.b	3(a4),d2
	tst.b	$FE3E-Z(a5)
	beq	.up
	cmp.w	#3,d2
	bcc	.2
	clr.b	(a4)
	bsr	z_09f5
	clr.b	$FE18-Z(a5)
.2:	subq.w	#3,d2
	bra	.st
.up:	tst.b	$FE3F-Z(a5)
	bne	.r
	addq.w	#3,d2
.st:	move.b	d2,3(a4)
	lsr.w	#8,d2
	move.b	d2,4(a4)
.r:	rts

; ---------------------------------------------------------------------------------------------
; timer A: ADPCM-B pitch sweep

z_1d1d:	tst.b	$FE2F-Z(a5)
	beq	.a
	tst.b	$FC34-Z(a5)
	beq	.r
	bra	.b
.a:	tst.b	$FC33-Z(a5)
	beq	.r
.b:	tst.b	$FA8E-Z(a5)
	bne	.r
	tst.w	$FA96-Z(a5)
	beq	.r
	tst.b	$FA90-Z(a5)
	beq	.c
	tst.b	$FA91-Z(a5)
	beq	.c
	subq.b	#1,$FA91-Z(a5)
	rts
.c:	move.w	$FA8C-Z(a5),d4		; hl
	ror.w	#8,d4
	move.w	$FA8A-Z(a5),d2
	ror.w	#8,d2
	add.w	d4,d2
	moveq	#$19,d0
	move.b	d2,d1
	bsr	ym_wa
	moveq	#$1a,d0
	move.w	d2,d1
	lsr.w	#8,d1
	bsr	ym_wa
	move.w	$FA96-Z(a5),d5		; bc
	ror.w	#8,d5
	clr.b	$FA99-Z(a5)
	tst.b	$FA95-Z(a5)
	bpl	.d
	neg.w	d5
	move.b	#1,$FA99-Z(a5)
.d:	move.b	$FA8F-Z(a5),d0
	beq	z_1db3
	cmp.b	#1,d0
	beq	.m1
	cmp.b	#3,d0
	beq	.m3
	cmp.b	#2,d0
	beq	.m2
	cmp.b	#4,d0
	beq	.m4
	cmp.b	#5,d0
	beq	.m5
	tst.b	$FA98-Z(a5)
	bne	.r
	bra	z_1db3
.m1:	tst.b	$FA98-Z(a5)
	beq	z_1db3
	bra	z_1e13
.m3:	move.b	$FA9B-Z(a5),d0		; a = (($FA9A)), then inc e
	lsl.w	#8,d0
	move.b	$FA9A-Z(a5),d0
	eor.w	#Z,d0
	move.b	(a5,d0.w),d1
	addq.b	#1,$FA9A-Z(a5)
	btst	#1,d1
	bne	.r
	tst.b	$FA98-Z(a5)
	beq	z_1db3
	bra	z_1e13
.m2:	tst.b	$FA98-Z(a5)
	bne	z_1dcb
	move.b	#1,$FA98-Z(a5)
	move.w	$FA94-Z(a5),$FA8C-Z(a5)
	rts
.m4:	tst.b	$FA98-Z(a5)
	beq	z_1db3
	bra	z_1de4
.m5:	tst.b	$FA98-Z(a5)
	bne	z_1dcb
	bra	z_1db3
.r:	rts

z_1db3:	add.w	d5,d4			; up to the limit $FA94
	move.w	$FA94-Z(a5),d0
	ror.w	#8,d0
	move.w	d4,d1
	sub.w	d0,d1
	tst.b	$FA99-Z(a5)
	beq	.1
	neg.w	d1
.1:	tst.w	d1
	bmi	.st
	move.b	#1,$FA98-Z(a5)
	move.w	d0,d4
.st:	ror.w	#8,d4
	move.w	d4,$FA8C-Z(a5)
	rts

z_1dcb:	sub.w	d5,d4			; down to the limit $FA92
	move.w	$FA92-Z(a5),d0
	ror.w	#8,d0
	move.w	d4,d1
	sub.w	d0,d1
	tst.b	$FA99-Z(a5)
	beq	.1
	neg.w	d1
.1:	tst.w	d1
	bmi	z_1de4
	ror.w	#8,d4
	move.w	d4,$FA8C-Z(a5)
	rts
z_1de4:	move.b	#1,$FA8E-Z(a5)
	move.w	$FA92-Z(a5),$FA8C-Z(a5)
	rts

z_1e13:	sub.w	d5,d4
	move.w	$FA92-Z(a5),d0
	ror.w	#8,d0
	move.w	d4,d1
	sub.w	d0,d1
	tst.b	$FA99-Z(a5)
	beq	.1
	neg.w	d1
.1:	tst.w	d1
	bmi	.m
	ror.w	#8,d4
	move.w	d4,$FA8C-Z(a5)
	rts
.m:	clr.b	$FA98-Z(a5)		; $1E62 (no store)
	rts

; ---------------------------------------------------------------------------------------------
; timer A: ADPCM-B volume ramp

z_1c61:	move.b	$FA88-Z(a5),d0
	tst.b	$FE2F-Z(a5)
	beq	.1
	move.b	$FA89-Z(a5),d0
.1:	tst.b	d0
	beq	.r
	tst.b	$FAA2-Z(a5)
	bne	.r
	move.b	$FA9C-Z(a5),d2
	beq	.r
	subq.b	#1,$FAA3-Z(a5)
	bne	.r
	move.b	$FA9E-Z(a5),d3		; c
	move.b	$FAA1-Z(a5),$FAA3-Z(a5)
	move.b	$FAA0-Z(a5),d1
	cmp.b	#2,d2
	beq	.up
	sub.b	$FA9F-Z(a5),d1
	bcs	z_1cd3
	cmp.b	d3,d1
	bcs	z_1cd3
	bra	.st
.up:	add.b	$FA9F-Z(a5),d1
	bcs	z_1cd3
	cmp.b	d3,d1
	bcc	z_1cd3
.st:	move.b	d1,$FAA0-Z(a5)
	moveq	#$1b,d0
	bra	ym_wa
.r:	rts
z_1cd3:	moveq	#$1b,d0
	move.b	$FA9E-Z(a5),d1
	bsr	ym_wa
	move.b	#1,$FAA2-Z(a5)
	rts

; ADPCM-B ramp start, level d2.b; d3 = 1 if it wrote (register d becomes $1B)
z_1ce2:	moveq	#0,d3
	move.b	$FA88-Z(a5),d0
	tst.b	$FC35-Z(a5)
	bne	.a
	tst.b	$FE2F-Z(a5)
	beq	.1
.a:	move.b	$FA89-Z(a5),d0
.1:	tst.b	d0
	beq	.r
	move.b	$FA9C-Z(a5),d0
	beq	.r
	cmp.b	#2,d0
	bne	.2
	moveq	#$1b,d0
	move.b	$FA9D-Z(a5),d1
	move.b	d1,d2
	bsr	ym_wa
	moveq	#1,d3
.2:	move.b	d2,$FAA0-Z(a5)
	clr.b	$FAA2-Z(a5)
	move.b	$FAA1-Z(a5),$FAA3-Z(a5)
.r:	rts

z_1e75:	move.b	$FA90-Z(a5),d0
	beq	.r
	subq.b	#1,d0
	move.b	d0,$FA91-Z(a5)
	clr.b	$FA8C-Z(a5)
	clr.b	$FA8D-Z(a5)
	clr.b	$FA98-Z(a5)
	clr.b	$FA8E-Z(a5)
.r:	rts

; timer A: ADPCM-B fade of the music note
z_1e8c:	tst.b	$FE2F-Z(a5)
	bne	.r
	tst.b	$FE1D-Z(a5)
	beq	.r
	move.b	$FE1F-Z(a5),d1
	sub.b	$FE1E-Z(a5),d1
	bcc	.1
	moveq	#0,d1
.1:	move.b	d1,$FE1F-Z(a5)
	move.b	d1,$FC8B-Z(a5)
	moveq	#$1b,d0
	bra	ym_wa
.r:	rts

; ---------------------------------------------------------------------------------------------
; timer A: FM software vibrato (no patch of the game has one)

; d2.w = FM channel 1-4 -> d4.b = register E
z_1a80:	lea	$FC3A-1-Z(a5),a0
	tst.b	(a0,d2.w)
	beq	.go
	move.b	d2,d4
	subq.b	#1,d4
	rts
.go:	move.w	d2,d0
	lsl.w	#4,d0
	lea	$FC80-Z(a5),a3
	add.w	d0,a3
	move.b	4(a3),d4
	move.b	5(a3),d6
	lsl.w	#8,d6
	move.b	d4,d6			; d6 = de
	tst.w	d6
	beq	.r
	btst	#2,8(a3)
	bne	.r
	btst	#4,8(a3)
	bne	.h
	btst	#3,8(a3)
	bne	.h
	subq.b	#1,14(a3)
	bne	.r
	move.b	3(a3),14(a3)
.h:	bset	#4,8(a3)
	bclr	#0,8(a3)
	subq.b	#1,10(a3)
	bne	.r
	move.b	15(a3),10(a3)
	move.b	1(a3),d5		; bc
	lsl.w	#8,d5
	move.b	(a3),d5
	tst.w	d6
	bpl	.p
	neg.w	d5
	bset	#0,8(a3)
.p:	move.b	7(a3),d7		; hl
	lsl.w	#8,d7
	move.b	6(a3),d7
	move.b	2(a3),d0
	beq	.m0
	cmp.b	#1,d0
	beq	.m1
	cmp.b	#2,d0
	beq	.m2
	cmp.b	#3,d0
	beq	.m3
	cmp.b	#4,d0
	beq	.m4
	btst	#1,8(a3)		; 5+
	beq	.v50
	bsr	z_1b67
	btst	#1,8(a3)
	bne	.out
	bset	#2,8(a3)
	bra	.out
.m0:	bsr	z_1b10
	bra	.out
.m1:	btst	#1,8(a3)
	bne	.m1b
	bsr	z_1b50
	btst	#1,8(a3)
	bne	.zero
.lim:	move.b	5(a3),d5
	lsl.w	#8,d5
	move.b	4(a3),d5
	bra	.out
.m1b:	bsr	z_1b67
	btst	#1,8(a3)
	beq	.lim
.zero:	moveq	#0,d5
	bra	.out
.m2:	btst	#1,8(a3)
	beq	.v50
	bsr	z_1b67
	bra	.out
.v50:	bsr	z_1b50
	bra	.out
.m3:	moveq	#0,d0
	move.b	9(a3),d0
	addq.b	#1,9(a3)
	eor.w	#Z,d0
	btst	#1,(a5,d0.w)
	bne	.zero
	btst	#1,8(a3)
	beq	.v50
	bsr	z_1b67
	bra	.out
.m4:	btst	#1,8(a3)
	beq	.m4b
	bsr	z_1b67
	btst	#1,8(a3)
	bne	.out
	bset	#2,8(a3)
	bra	.out
.m4b:	bsr	z_1bd0
	move.b	d5,6(a3)
	move.w	d5,d0
	lsr.w	#8,d0
	move.b	d0,7(a3)
.out:	lea	$FADE-Z(a5),a0		; $1BE3: F-number of the channel + offset d5
	lea	ym_wa,a2
	move.w	d2,d0
	cmp.b	#3,d2
	bcs	.k
	lea	$FB65-2-Z(a5),a0
	lea	ym_wb,a2
	subq.b	#2,d0
.k:	add.w	d2,a0
	move.b	$74(a0),d7
	lsl.w	#8,d7
	move.b	$70(a0),d7
	add.w	d5,d7
	add.b	#$a4,d0
	move.w	d7,d1
	lsr.w	#8,d1
	jsr	(a2)
	subq.b	#4,d0
	move.b	d7,d1
	move.b	d7,d4
	jmp	(a2)
.r:	rts

; vibrato steps: d7 = hl, d5 = bc, d6 = de (a3 = IY) -> d5 = offset
z_1b10:	add.w	d5,d7
	move.w	d7,d5
	move.w	d7,d1
	sub.w	d6,d1
	btst	#0,8(a3)
	beq	.1
	neg.w	d1
.1:	tst.w	d1
	bmi	z_st67
	bsr	z_1bdb
	bra	z_st67
z_1b50:	add.w	d5,d7
	move.w	d7,d5
	move.w	d7,d1
	sub.w	d6,d1
	btst	#0,8(a3)
	beq	.1
	neg.w	d1
.1:	tst.w	d1
	bmi	z_st67
	bsr	z_1bd0
	bra	z_st67
z_1b67:	sub.w	d5,d7			; (carry of this subtraction enters the next one)
	scs	d0
	move.w	d7,d5
	move.w	d7,d1
	btst	#0,8(a3)
	beq	.1
	neg.w	d1
.1:	tst.b	d0
	beq	.2
	subq.w	#1,d1
.2:	tst.w	d1
	bpl	z_st67
	bsr	z_1bdb
z_st67:	move.b	d5,6(a3)
	move.w	d5,d0
	lsr.w	#8,d0
	move.b	d0,7(a3)
	rts
z_1bd0:	bset	#1,8(a3)
	move.b	5(a3),d5
	lsl.w	#8,d5
	move.b	4(a3),d5
	rts
z_1bdb:	bclr	#1,8(a3)
	moveq	#0,d5
	rts

; vibrato restart at a key on (track $FE38 = 1-4)
z_1c2f:	moveq	#0,d0
	move.b	$FE38-Z(a5),d0
	lsl.w	#4,d0
	lea	$FC80-Z(a5),a0
	add.w	d0,a0
	move.b	3(a0),d0
	beq	.z
	move.b	d0,14(a0)
	clr.b	8(a0)
	move.b	15(a0),10(a0)
	rts
.z:	bset	#3,8(a0)
	rts

; ---------------------------------------------------------------------------------------------
; music fade (timer B, $FE23), a3 = IY = $FABE

z_18ee:	move.b	2(a3),d0
	add.b	d0,$FE34-Z(a5)
	bcc	.r
	add.b	#$ff,$FE35-Z(a5)
	bcc	.r
	move.b	(a3),d0			; $1908
	and.b	#$28,d0
	cmp.b	#$28,d0
	beq	z_1a71
	addq.b	#1,1(a3)
	move.b	1(a3),d0
	cmp.b	#$3c,d0
	bls	.1
	clr.b	$FD29-Z(a5)
	clr.b	$FD39-Z(a5)
	clr.b	$FD49-Z(a5)
	clr.b	$FD59-Z(a5)
	clr.b	$FD69-Z(a5)
	clr.b	$FD79-Z(a5)
.1:	cmp.b	#$5a,d0
	bls	.2
	move.b	#$7e,1(a3)
	bset	#3,(a3)
.2:	lea	$FD28-Z(a5),a0
	moveq	#6-1,d1
.l:	subq.b	#1,2(a0)
	beq	.c
	bpl	.n
.c:	clr.b	2(a0)
	clr.b	1(a0)
.n:	lea	16(a0),a0
	dbra	d1,.l
	move.b	$FD8A-Z(a5),d0
	subq.b	#5,d0
	bpl	.3
	moveq	#0,d0
.3:	move.b	d0,$FD8A-Z(a5)
	move.b	7(a3),d0
	subq.b	#6,d0
	bcc	.4
	moveq	#0,d0
	bset	#5,(a3)
.4:	move.b	d0,7(a3)
.r:	rts

z_1a71:	and.b	#$c7,(a3)		; end of the fade: stop the song
	clr.b	$FE23-Z(a5)
	bra	z_27e9

z_19d7:	btst	#0,1(a4)		; FM volume during the fade
	beq	.r
	move.b	1(a3),d5
	add.b	2(a4),d5
	add.b	3(a4),d5
	bcs	.o
	cmp.b	#$7f,d5
	bcs	.k
.o:	clr.b	1(a4)
	moveq	#$78,d5
.k:	moveq	#0,d2
	move.b	$FE38-Z(a5),d2
	bra	z_29b8
.r:	rts

z_19f9:	btst	#0,1(a4)		; ADPCM-A level during the fade
	beq	.r
	move.b	2(a4),d5
	sub.b	3(a4),d5
	bcc	.1
	moveq	#1,d5
.1:	move.l	a4,-(sp)
	move.b	$FE38-Z(a5),d6
	subq.b	#8,d6
	bsr	z_0331
	bmi	.2
	tst.b	7(a4)
	bne	.s
	tst.b	(a4)
	bne	.s
.2:	move.l	(sp)+,a4
	move.b	1(a4),d1
	and.b	#$c0,d1
	or.b	d5,d1
	moveq	#0,d3
	move.b	$FE38-Z(a5),d3
	subq.b	#8,d3
	bra	z_2a51
.s:	move.l	(sp)+,a4
.r:	rts

z_1a38:	btst	#0,1(a4)		; ADPCM-B level during the fade
	beq	.r
	move.b	7(a3),d1
	move.b	2(a4),d0
	bmi	.neg
	add.b	d0,d1
	bcs	.bad
	bra	.sub
.neg:	add.b	d0,d1
	bmi	.bad
.sub:	sub.b	3(a4),d1
	bcs	.bad
	sub.b	3(a4),d1
	bcs	.bad
	sub.b	3(a4),d1
	bcc	.ok
.bad:	clr.b	1(a4)
	moveq	#0,d1
.ok:	tst.b	$FE2F-Z(a5)
	bne	.r
	bra	z_2a6e
.r:	rts

; ---------------------------------------------------------------------------------------------
; tracks ($2126): a4 = track, a3 = IY, $FE38 = id; d4.b = register E in/out (SSG key off)

z_2126:	btst	#0,1(a4)
	beq	.r
	btst	#0,(a4)
	beq	z_213e
	btst	#1,(a4)
	bne	z_2263
	bra	z_227f
.r:	rts

z_213e:	move.b	(a4),d0			; parse the next event, then play it
	and.b	#$08,d0
	or.b	#$f3,d0
	move.b	d0,(a4)
	move.b	10(a4),d0
	lsl.w	#8,d0
	move.b	9(a4),d0
	eor.w	#Z,d0
	lea	(a5,d0.w),a0
	bsr	z_22d5
	move.l	a0,d0
	sub.l	a5,d0
	eor.w	#Z,d0
	move.b	d0,9(a4)
	lsr.w	#8,d0
	move.b	d0,10(a4)
	moveq	#0,d2
	move.b	$FE38-Z(a5),d2
	beq	.noise
	cmp.b	#8,d2
	bcc	.adpcm
	bsr	z_224b
	cmp.b	#5,d2
	bcc	.ssg
	move.b	1(a3),d5		; FM
	add.b	2(a4),d5
	add.b	3(a4),d5
	bcs	.x
	cmp.b	#$7f,d5
	bcs	.y
.x:	moveq	#$7f,d5
.y:	bsr	z_29b8
	btst	#3,(a4)
	bne	z_12a6
	movem.l	d2-d4,-(sp)
	moveq	#0,d3
	bsr	z_159b
	movem.l	(sp)+,d2-d4
	bra	z_12a6
.ssg:	move.b	3(a4),d1
	bsr	z_2a44
	bra	z_133c
.noise:	move.b	(a4),d3
	and.b	#$f0,d3
	move.b	13(a4),d4
	bra	z_13cd
.adpcm:	cmp.b	#$0e,d2
	beq	z_21dc
	move.b	(a4),d3
	and.b	#$f0,d3
	move.b	13(a4),d4
	move.b	2(a4),d5
	sub.b	3(a4),d5
	bcc	.k
	moveq	#0,d5
.k:	move.b	1(a4),d0
	and.b	#$c0,d0
	or.b	d0,d5
	bra	z_1422

z_21dc:	cmp.b	#1,8(a4)		; ADPCM-B track event
	bne	.n
	move.b	(a4),d3
	and.b	#$f0,d3
	move.b	6(a4),d4
	or.b	13(a4),d4
	bra	.v
.n:	bsr	z_224b
.v:	move.b	7(a3),d5
	add.b	2(a4),d5
	sub.b	3(a4),d5
	bcs	.0
	sub.b	3(a4),d5
	bcs	.0
	sub.b	3(a4),d5
	bcc	.1
.0:	moveq	#0,d5
.1:	tst.b	$FE1D-Z(a5)
	beq	.2
	move.b	d5,$FE1F-Z(a5)
.2:	moveq	#$0e,d2
	btst	#2,(a4)
	bne	.a
	btst	#3,(a4)
	bne	.tie
.a:	bsr	z_1476
	btst	#2,(a4)
	bne	.r
	bra	.pan
.tie:	moveq	#5,d3
	bsr	z_1476
.pan:	moveq	#$11,d0
	move.b	1(a4),d1
	and.b	#$c0,d1
	bra	ym_wa
.r:	rts

; note -> d3.b = key flags, d4.b = note (transpose, tables $1EDD / $1F05)
z_224b:	moveq	#0,d0
	move.b	6(a4),d0
	lea	$1EDD-Z(a5),a0
	move.b	(a0,d0.w),d0
	add.b	7(a4),d0
	ext.w	d0
	lea	$1F05-Z(a5),a0
	move.b	(a0,d0.w),d4
	move.b	(a4),d3
	and.b	#$f0,d3
	add.b	14(a4),d4
	add.b	13(a4),d4
	rts

z_2263:	subq.b	#1,4(a4)		; gate counter
	bne	.r
	bclr	#1,(a4)
	tst.b	5(a4)
	beq	z_2283
	btst	#3,(a4)
	bne	.r
	moveq	#0,d2
	move.b	$FE38-Z(a5),d2
	moveq	#0,d3
	bra	z_159b
.r:	rts

z_227f:	subq.b	#1,5(a4)		; rest counter
	bne	z_ret
z_2283:	bclr	#0,(a4)
	btst	#3,(a4)
	bne	z_213e
	moveq	#0,d2
	move.b	$FE38-Z(a5),d2
	beq	.k
	cmp.b	#5,d2
	bcs	z_213e
	cmp.b	#8,d2
	bcs	.k
	cmp.b	#$0e,d2
	bls	z_213e
.k:	moveq	#0,d3
	bsr	z_159b
	bra	z_213e
.r:	rts

; ---------------------------------------------------------------------------------------------
; track parser ($22D5): a0 = track data -> a0 after the event

z_22d5:	moveq	#0,d0
	move.b	(a0),d0
	beq	.long
	cmp.b	#$31,d0
	bcs	z_2362
	cmp.b	#$60,d0
	bcs	.cmd
	tst.b	d0
	bmi	.instr
	bra	z_22d5			; ($60-$7F: the Z80 loops here too; not in the data)
.long:	addq.l	#1,a0
	move.b	(a0),d0
	bra	z_2362
.cmd:	addq.l	#1,a0
	clr.b	snd_altd		; ($23DC: the jump goes through the other register set)
	sub.b	#$31,d0
	add.w	d0,d0
	lea	.tab(pc),a1
	move.w	(a1,d0.w),d0
	jsr	(a1,d0.w)
	bra	z_22d5
.instr:	sub.b	#$80,d0			; instrument
	move.l	a0,-(sp)
	move.b	d0,d2
	moveq	#0,d3
	move.b	$FE38-Z(a5),d3
	bsr	z_1696
	moveq	#0,d2
	move.b	$FE38-Z(a5),d2
	bsr	z_187e
	move.l	(sp)+,a0
	addq.l	#1,a0
	btst	#7,(a0)
	beq	.e1
	bsr	c_2314
.e1:	btst	#7,(a0)
	beq	.e2
	bsr	c_2344
.e2:	btst	#7,(a0)
	beq	z_22d5
	bsr	c_233c
	bra	z_22d5
.tab:	dc.w	c_2830-.tab,c_2830-.tab,c_2612-.tab,c_2888-.tab,c_28a4-.tab,c_28bd-.tab
	dc.w	c_261b-.tab,c_2888-.tab,c_282a-.tab,c_290d-.tab,c_28d5-.tab,c_247c-.tab
	dc.w	c_28f7-.tab,c_247c-.tab,c_2901-.tab,c_27e8-.tab,c_247c-.tab,c_281c-.tab
	dc.w	c_28e6-.tab,c_2744-.tab,c_273e-.tab,c_26f7-.tab,c_26eb-.tab,c_247c-.tab
	dc.w	c_247c-.tab,c_247c-.tab,c_268c-.tab,c_267e-.tab,c_272f-.tab,c_2675-.tab
	dc.w	c_2661-.tab,c_2658-.tab,c_2651-.tab,c_2685-.tab,c_2639-.tab,c_2601-.tab
	dc.w	c_25e7-.tab,c_25de-.tab,c_2591-.tab,c_257e-.tab,c_255d-.tab,c_2507-.tab
	dc.w	c_24fd-.tab,c_24f6-.tab,c_24ef-.tab,c_24e8-.tab,c_247e-.tab

; note event: d0 = duration byte, a0 on it
z_2362:	moveq	#0,d2
	move.b	$FE38-Z(a5),d2
	bsr	z_2916
	move.b	d5,4(a4)
	move.b	d0,5(a4)
	addq.l	#1,a0
	move.b	(a0),d1			; flags
	btst	#6,d1
	bne	.rest
	btst	#7,d1
	beq	.tie
	bclr	#3,(a4)
	bra	.f
.tie:	bset	#3,(a4)
.f:	cmp.b	#$0e,d2
	bne	.g
	clr.b	$FE1D-Z(a5)
	btst	#5,d1
	beq	.g
	st	$FE1D-Z(a5)
.g:	and.b	#$1f,d1
	move.b	d1,3(a4)
	addq.l	#1,a0
	tst.b	d2
	beq	.one
	cmp.b	#8,d2
	bcs	.two
	cmp.b	#$0e,d2
	bne	.one
.two:	move.b	(a0)+,d1
	move.b	d1,d0
	and.b	#$0f,d0
	move.b	d0,6(a4)
	and.b	#$f0,d1
	move.b	d1,13(a4)
	rts
.one:	move.b	(a0)+,13(a4)
	rts
.rest:	cmp.b	#$0e,d2
	bne	.r
	clr.b	$FE1D-Z(a5)
.r:	move.b	(a4),d1
	and.b	#$0f,d1
	or.b	#$04,d1
	move.b	d1,(a4)
	addq.l	#2,a0
	rts

; duration d0.b -> gate d5.b, rest d0.b (quantize of track d2.w)
z_2916:	move.b	d0,d6
	lsr.b	#3,d0
	lea	$FCD9-Z(a5),a1
	moveq	#0,d5
	move.b	(a1,d2.w),d5
	cmp.b	#7,d5
	bne	.1
	move.b	d6,d5
	moveq	#0,d0
	rts
.1:	tst.b	d0
	beq	.2
	addq.w	#1,d5
	mulu.w	d0,d5
	bra	.3
.2:	lea	$2A98-Z(a5),a1
	add.w	d5,a1
	moveq	#0,d1
	move.b	d6,d1
	lsl.b	#3,d1
	move.b	(a1,d1.w),d5
.3:	move.b	d6,d0
	sub.b	d5,d0
	rts

c_2314:	moveq	#0,d0			; instrument extra byte: volume
	move.b	$FE38-Z(a5),d0
	cmp.b	#8,d0
	bcs	.1
	cmp.b	#$0e,d0
	beq	.2
	tst.b	$FE23-Z(a5)
	bne	.r
	move.b	(a0)+,d0
	sub.b	#$80,d0
	move.b	d0,2(a4)
.r:	rts
.1:	move.b	(a0)+,d0
	sub.b	#$88,d0
	move.b	d0,2(a4)
	rts
.2:	move.b	(a0)+,d0
	sub.b	#$b8,d0
	move.b	d0,2(a4)
	rts

c_2344:	move.b	(a0)+,d0		; detune (coarse)
	and.b	#$0f,d0
	btst	#0,d0
	beq	.p
	and.b	#$0e,d0
	neg.b	d0
	bra	.s
.p:	and.b	#$0e,d0
.s:	lsl.b	#4,d0
	move.b	d0,14(a4)
	rts

c_233c:	move.b	(a0)+,d0		; fine pitch
	sub.b	#$b8,d0
	move.b	d0,15(a4)
	rts

; ---------------------------------------------------------------------------------------------
; track commands $31-$5F (table $23EF): a0 = data after the command byte -> a0

; $2849: a1 += stack offset of the current track
loop_base:
	moveq	#0,d0
	move.b	$FE38-Z(a5),d0
	tst.b	$FC38-Z(a5)
	beq	.1
	cmp.b	#$0d,d0
	bne	.a
	moveq	#$0f,d0
	bra	.1
.a:	cmp.b	#$0c,d0
	bne	.b
	moveq	#$11,d0
	bra	.1
.b:	cmp.b	#$0b,d0
	bne	.1
	moveq	#$12,d0
.1:	lsl.b	#4,d0
	add.w	d0,a1
	rts

; a2 = a1 + (3 x (a1)) & $FF
loop_entry:
	moveq	#0,d0
	move.b	(a1),d0
	move.w	d0,d1
	add.w	d0,d0
	add.w	d1,d0
	and.w	#$ff,d0
	lea	(a1,d0.w),a2
	rts

; 68030 pointer a0 -> Z80 address d1.w
z80addr:
	move.l	a0,d1
	sub.l	a5,d1
	eor.w	#Z,d1
	rts

c_2830:	lea	$F827-Z(a5),a1		; $31/$32 loop start
	bsr	loop_base
	move.b	(a0)+,d3
	addq.b	#1,(a1)
	bsr	loop_entry
	move.b	d3,(a2)+
	bsr	z80addr
	move.b	d1,(a2)+
	lsr.w	#8,d1
	move.b	d1,(a2)
	move.b	d1,snd_altd
	rts

c_2888:	lea	$F827-Z(a5),a1		; $34/$38 loop end
	bsr	loop_base
	bsr	loop_entry
	subq.b	#1,(a2)
	bne	.back
	subq.b	#1,(a1)
	clr.b	snd_altd
	rts
.back:	move.b	2(a2),d0
	move.b	d0,snd_altd
	lsl.w	#8,d0
	move.b	1(a2),d0
	eor.w	#Z,d0
	lea	(a5,d0.w),a0
	rts

c_28a4:	lea	$F957-Z(a5),a1		; $35 call
	bsr	loop_base
	addq.b	#1,(a1)
	bsr	loop_entry
	move.b	1(a0),d3
	lsl.w	#8,d3
	move.b	(a0),d3
	addq.l	#2,a0
	bsr	z80addr
	move.b	d1,(a2)
	lsr.w	#8,d1
	move.b	d1,1(a2)
	move.b	d1,snd_altd
	eor.w	#Z,d3
	lea	(a5,d3.w),a0
	rts

c_28bd:	lea	$F957-Z(a5),a1		; $36 return
	bsr	loop_base
	tst.b	(a1)
	beq	.r
	bsr	loop_entry
	subq.b	#1,(a1)
	move.b	1(a2),d0
	lsl.w	#8,d0
	move.b	(a2),d0
	eor.w	#Z,d0
	lea	(a5,d0.w),a0
.r:	rts

c_2612:	move.b	(a0)+,d2		; $33 timer B
	bsr	z_296a
	move.b	#$26,snd_altd
	rts

c_261b:	moveq	#$25,d0			; $37 timer A
	move.b	(a0)+,d1
	bsr	ym_wa
	move.b	d1,$FAD3-Z(a5)
	moveq	#$24,d0
	move.b	(a0)+,d1
	bsr	ym_wa
	move.b	d1,$FAD2-Z(a5)
	rts

c_282a:	move.b	1(a0),d0		; $39 jump
	lsl.w	#8,d0
	move.b	(a0),d0
	eor.w	#Z,d0
	lea	(a5,d0.w),a0
	rts

c_290d:	move.b	(a0)+,d0		; $3A transpose
	sub.b	#$88,d0
	move.b	d0,7(a4)
c_247c:	rts				; $3C $3E $48 $49 $4A ($41 'halt': not in the data)

c_28d5:	movem.l	a0/a3/a4,-(sp)		; $3B ADPCM-A sample
	moveq	#0,d2
	move.b	(a0),d2
	bsr	z_0203
	movem.l	(sp)+,a0/a3/a4
	addq.l	#1,a0
	rts

c_28f7:	moveq	#0,d2			; $3D quantize
	move.b	$FE38-Z(a5),d2
	move.b	(a0)+,d3
	bra	z_2958

c_2901:	move.b	#1,$FE23-Z(a5)		; $3F fade
	move.b	(a0)+,d0
	lea	$F800-Z(a5),a1
	cmp.l	a1,a3			; (IY in the RAM: a Z80 write to the ROM does nothing)
	bcs	.r
	move.b	d0,2(a3)
.r:	rts

c_27e8:					; $40 end of song
z_27e9:	clr.b	$FE29-Z(a5)
	clr.b	$FE28-Z(a5)
	bsr	z_09dc
	tst.b	$FE2F-Z(a5)
	bne	.1
	moveq	#$10,d0
	moveq	#1,d1
	bsr	ym_wa
	moveq	#0,d1
	bsr	ym_wa
	moveq	#0,d0
	move.b	#$87,d1
	bsr	ym_wb
.1:	moveq	#1,d0
	moveq	#$3f,d1
	bsr	ym_wb
	bra	irq_leave

c_281c:	move.b	11(a4),d0		; $42 jump to the loop point
	move.b	d0,9(a4)
	move.b	12(a4),d1
	move.b	d1,10(a4)
	lsl.w	#8,d1
	move.b	d0,d1
	eor.w	#Z,d1
	lea	(a5,d1.w),a0
	rts

c_28e6:	movem.l	a0/a3/a4,-(sp)		; $43 ADPCM-B sample
	moveq	#0,d2
	move.b	(a0),d2
	bsr	z_04d1
	movem.l	(sp)+,a0/a3/a4
	addq.l	#1,a0
	rts

c_2744:	moveq	#0,d2			; $44 pan
	move.b	$FE38-Z(a5),d2
	cmp.b	#5,d2
	bcc	.ns
	move.b	(a0)+,d1
	and.b	#3,d1
	ror.b	#2,d1
	or.b	d1,1(a4)
	moveq	#0,d3
	cmp.b	#3,d2
	bcc	.b
	move.b	#$b4,d0
	add.b	d2,d0
	move.b	d0,d3
	lea	$FAAE-Z(a5),a1
	add.w	d3,a1
	lea	ym_wa,a2
	bra	.w
.b:	move.b	#$b2,d0
	add.b	d2,d0
	move.b	d0,d3
	lea	$FB35-Z(a5),a1
	add.w	d3,a1
	lea	ym_wb,a2
.w:	and.b	#$3f,(a1)
	or.b	d1,(a1)
	move.b	(a1),d1
	move.b	d0,snd_altd
	jmp	(a2)
.ns:	cmp.b	#8,d2
	bcs	.skip
	cmp.b	#$0e,d2
	bcc	.b14
	subq.b	#8,d2
	move.b	d2,d0
	addq.b	#8,d0
	move.b	d0,snd_altd
	lea	$FC58-Z(a5),a1
	add.w	d2,a1
	move.b	(a1),d3
	and.b	#$1f,d3
	move.b	(a0)+,d1
	lsl.b	#6,d1
	move.b	1(a4),d0
	and.b	#$3f,d0
	or.b	d1,d0
	move.b	d0,1(a4)
	or.b	d3,d1
	move.b	d1,(a1)
	rts
.b14:	move.b	(a0)+,d1
	lsl.b	#6,d1
	move.b	1(a4),d0
	and.b	#$3f,d0
	or.b	d1,d0
	move.b	d0,1(a4)
	rts
.skip:	addq.l	#1,a0
	rts

c_273e:	clr.b	$FC3E-Z(a5)		; $45
	rts

c_26f7:	move.b	(a0)+,d0		; $46 ADPCM-B sample mode
	cmp.b	#$40,d0
	bcs	.1
	cmp.b	#$80,d0
	bcs	.2
	cmp.b	#$c0,d0
	bcc	.r
	moveq	#$7f,d1
	and.b	d0,d1
	lsl.w	#3,d1
	add.w	#$9c97,d1
	move.b	d1,$FE3C-Z(a5)
	lsr.w	#8,d1
	move.b	d1,$FE3D-Z(a5)
	clr.b	8(a4)
.r:	rts
.1:	move.b	#1,8(a4)
	rts
.2:	sub.b	#$40,d0
	and.w	#$ff,d0
	lea	$9BD7-Z(a5),a1
	move.b	(a1,d0.w),$FE3C-Z(a5)
	move.b	#2,8(a4)
	rts

c_26eb:	moveq	#0,d2			; $47 start a song
	move.b	(a0),d2
	bsr	z_0f25
	bra	irq_leave

c_268c:	lea	$FA90-Z(a5),a1		; $4B ADPCM-B pitch sweep
	lea	$FA8F-Z(a5),a2
	tst.b	$FC38-Z(a5)
	bne	.t
	move.b	#1,$FC31-Z(a5)
	tst.b	$FC35-Z(a5)
	beq	.n
	lea	$FAAA-Z(a5),a1
	lea	$FAA9-Z(a5),a2
	move.b	(a0)+,(a1)
	move.b	(a0)+,(a2)
	lea	$FAAC-Z(a5),a1
	bra	.w
.t:	move.b	#1,$FC32-Z(a5)
.n:	move.b	(a0)+,(a1)
	move.b	(a0)+,(a2)
	lea	$FA92-Z(a5),a1
.w:	moveq	#6-1,d0
.c:	move.b	(a0)+,(a1)+
	dbra	d0,.c
	rts

c_267e:	move.b	(a0)+,$FC33-Z(a5)	; $4C
	rts

c_272f:	lea	$FC07-Z(a5),a1		; $4D
	moveq	#6-1,d0
.c:	clr.b	(a1)
	addq.l	#7,a1
	dbra	d0,.c
	clr.b	snd_altd
	rts

c_2675:	moveq	#$22,d0			; $4E LFO
	move.b	(a0)+,d1
	bra	ym_wa

c_2661:	moveq	#0,d0			; $4F vibrato off/on
	move.b	$FE38-Z(a5),d0
	subq.b	#1,d0
	lea	$FC3A-Z(a5),a1
	move.b	(a0)+,(a1,d0.w)
	clr.b	snd_altd
	rts

c_2658:	move.b	(a0)+,d0		; $50 any part A register
	move.b	(a0)+,d1
	bra	ym_wa

c_2651:	move.b	(a0)+,$FE1A-Z(a5)	; $51 SSG mixer bits
	rts

c_2685:	move.b	(a0)+,$FC34-Z(a5)	; $52
	rts

c_2639:	moveq	#$0d,d0			; $53 SSG envelope
	move.b	(a0)+,d1
	bsr	ym_wa
	moveq	#$0b,d0
	move.b	(a0)+,d1
	bsr	ym_wa
	moveq	#$0c,d0
	move.b	(a0)+,d1
	bra	ym_wa

c_2601:	movem.l	a0/a3/a4,-(sp)		; $54 SSG jingle
	moveq	#0,d2
	move.b	(a0),d2
	bsr	z_08ba
	movem.l	(sp)+,a0/a3/a4
	addq.l	#1,a0
	rts

c_25e7:	cmp.b	#4,$FE40-Z(a5)		; $55 end of the SSG jingle
	bne	.1
	clr.b	$FE40-Z(a5)
.1:	clr.b	$FE18-Z(a5)
	bsr	z_09f5
	bra	irq_leave

c_25de:	move.b	(a0)+,d0		; $56 volume
	sub.b	#$80,d0
	move.b	d0,2(a4)
	rts

c_2591:	lea	.n(pc),a1		; $57 ADPCM-B volume ramp
	tst.b	$FC38-Z(a5)
	bne	.t
	move.b	#1,$FC31-Z(a5)
	tst.b	$FC35-Z(a5)
	beq	.w
	lea	.a(pc),a1
	bra	.w
.t:	move.b	#1,$FC32-Z(a5)
.w:	moveq	#5-1,d1
.c:	move.w	(a1)+,d0
	move.b	(a0)+,(a5,d0.w)
	dbra	d1,.c
	rts
.n:	dc.w	$FA9C-Z,$FAA1-Z,$FA9D-Z,$FA9E-Z,$FA9F-Z
.a:	dc.w	$FAB6-Z,$FABB-Z,$FAB7-Z,$FAB8-Z,$FAB9-Z

c_257e:	tst.b	$FC35-Z(a5)		; $58
	bne	.1
	move.b	(a0)+,$FC31-Z(a5)
	rts
.1:	move.b	(a0)+,$FC32-Z(a5)
	rts

c_255d:	clr.b	$FC35-Z(a5)		; $59 ADPCM-B effect off
	clr.b	$FE2F-Z(a5)
	moveq	#$10,d0
	moveq	#1,d1
	bsr	ym_wa
	moveq	#$1c,d0
	move.b	#$80,d1
	bsr	ym_wa
	moveq	#0,d1
	bsr	ym_wa
	moveq	#$10,d0
	bra	ym_wa

c_2507:	move.b	$FE38-Z(a5),d0		; $5A ADPCM-A effect track off
	cmp.b	#$0c,d0
	beq	.c
	cmp.b	#$0d,d0
	beq	.d
	clr.b	$FBF3-Z(a5)
	moveq	#$08,d2
	bra	.w
.c:	clr.b	$FBFC-Z(a5)
	moveq	#$10,d2
	bra	.w
.d:	clr.b	$FC05-Z(a5)
	moveq	#$20,d2
.w:	moveq	#0,d0
	move.b	d2,d1
	or.b	#$80,d1
	bsr	ym_wb
	moveq	#$1c,d0
	move.b	d2,d1
	bsr	ym_wa
	moveq	#0,d1
	bra	ym_wa

c_24fd:	move.b	(a0),$FC39-Z(a5)	; $5B
	move.b	(a0)+,$FA88-Z(a5)
	rts
c_24f6:	move.b	(a0)+,$FA89-Z(a5)	; $5C
	rts
c_24ef:	move.b	(a0)+,$FC34-Z(a5)	; $5D
	rts
c_24e8:	move.b	(a0)+,$FE1E-Z(a5)	; $5E
	rts

c_247e:	move.b	$FE38-Z(a5),d0		; $5F SSG sweep
	cmp.b	#5,d0
	bne	.6
	lea	$F806-Z(a5),a1
	lea	$F800-Z(a5),a2
	bra	.go
.6:	cmp.b	#6,d0
	bne	.7
	lea	$F811-Z(a5),a1
	lea	$F802-Z(a5),a2
	bra	.go
.7:	cmp.b	#7,d0
	bne	.r
	lea	$F81C-Z(a5),a1
	lea	$F804-Z(a5),a2
.go:	tst.b	(a1)
	beq	.s
	addq.l	#1,a0
.r:	rts
.s:	clr.b	$FE3E-Z(a5)
	clr.b	$FE3F-Z(a5)
	st	(a1)
	move.b	(a2)+,1(a1)
	move.b	(a2),2(a1)
	move.b	(a0),7(a1)
	move.b	(a0)+,8(a1)
	clr.b	3(a1)
	clr.b	4(a1)
	rts

; ---------------------------------------------------------------------------------------------
; FM

; FM channel d2.w (1-4): key bits d3.b, note d4.b (detune of the track a4)
z_12a6:	cmp.b	#3,d2
	bcc	.b
	move.b	d2,d5			; k
	moveq	#0,d6
	lea	$FADE-Z(a5),a1
	lea	ym_wa,a2
	bra	.c
.b:	move.b	d2,d5
	subq.b	#2,d5
	moveq	#4,d6
	lea	$FB65-2-Z(a5),a1
	lea	ym_wb,a2
.c:	add.w	d2,a1
	clr.b	snd_altd
	move.b	d5,d1
	or.b	d6,d1
	or.b	d3,d1
	moveq	#$28,d0
	bsr	ym_wa
	move.b	d1,$FAD6-Z(a5)
	and.b	#$f0,d1
	beq	.r
	moveq	#$1f,d0
	and.b	d4,d0
	add.w	d0,d0
	lea	$2B80-Z(a5),a0
	move.w	(a0,d0.w),d1
	ror.w	#8,d1
	move.b	15(a4),d0		; + detune
	ext.w	d0
	add.w	d0,d1
	move.w	d1,d6
	lsr.w	#8,d6
	move.b	d4,d0
	lsr.b	#2,d0
	and.b	#$38,d0
	or.b	d0,d6			; hi = block | F-number high
	move.b	d1,d3			; lo
	move.b	#$a4,d0
	add.b	d5,d0
	move.b	d6,d1
	jsr	(a2)
	subq.b	#4,d0
	move.b	d3,d1
	jsr	(a2)
	move.b	d3,$70(a1)
	move.b	d6,$74(a1)
	move.b	d6,snd_altd
	bra	z_1c2f
.r:	rts

; FM volume d5.b on the carrier operators of channel d2.w (d2-d4 kept)
z_29b8:	cmp.b	#3,d2
	bcc	.b
	lea	$FADE-Z(a5),a1
	lea	ym_wa,a2
	move.b	d2,d6
	bra	.c
.b:	lea	$FB65-2-Z(a5),a1
	lea	ym_wb,a2
	move.b	d2,d6
	subq.b	#2,d6
.c:	add.w	d2,a1
	and.b	#$7f,d5
	moveq	#7,d0
	and.b	$80(a1),d0
	lea	$2A82-Z(a5),a0
	move.b	(a0,d0.w),d7		; carrier mask
	moveq	#$40,d0
	add.b	d6,d0
	move.b	d5,d1
	btst	#0,d7
	beq	.1
	move.b	d1,$10(a1)
	jsr	(a2)
.1:	btst	#1,d7
	beq	.2
	addq.b	#8,d0
	move.b	d1,$18(a1)
	jsr	(a2)
	subq.b	#8,d0
.2:	btst	#2,d7
	beq	.3
	addq.b	#4,d0
	move.b	d1,$14(a1)
	jsr	(a2)
	subq.b	#4,d0
.3:	btst	#3,d7
	beq	.r
	add.b	#12,d0
	move.b	d1,$1c(a1)
	jmp	(a2)
.r:	rts

; load FM patch d2.b into the register shadow of channel d3.w (a0, a3, a4 kept)
z_1696:	cmp.b	#5,d3
	bcc	.r
	tst.b	d3
	beq	.r
	moveq	#0,d0
	move.b	d2,d0
	mulu.w	#52,d0
	lea	$2C00-Z(a5),a2
	add.l	d0,a2
	lea	$FADE-Z(a5),a1
	cmp.b	#3,d3
	bcs	.1
	lea	$FB65-2-Z(a5),a1
.1:	add.w	d3,a1
	move.l	a1,d6			; base
	moveq	#0,d1
	lea	.dt(pc),a0		; DT/MUL
	moveq	#4-1,d7
.l1:	move.b	(a0)+,d1
	move.b	(a2,d1.w),d0
	cmp.b	#4,d0
	bcs	.p
	neg.b	d0
	or.b	#4,d0
.p:	ror.b	#4,d0
	move.b	(a0)+,d1
	or.b	(a2,d1.w),d0
	move.b	d0,(a1)
	addq.l	#4,a1
	dbra	d7,.l1
	moveq	#0,d0			; TL (not the carriers)
	move.b	1(a2),d0
	lea	$2A82-Z(a5),a0
	move.b	(a0,d0.w),d7
	btst	#0,d7
	bne	.t1
	move.b	10(a2),(a1)
.t1:	btst	#2,d7
	bne	.t2
	move.b	12(a2),4(a1)
.t2:	btst	#1,d7
	bne	.t3
	move.b	11(a2),8(a1)
.t3:	btst	#3,d7
	bne	.t4
	move.b	13(a2),12(a1)
.t4:	lea	16(a1),a1
	lea	.ks(pc),a0		; KS/AR
	moveq	#4-1,d7
.l2:	move.b	(a0)+,d1
	move.b	(a2,d1.w),d0
	ror.b	#2,d0
	move.b	(a0)+,d1
	or.b	(a2,d1.w),d0
	move.b	d0,(a1)
	addq.l	#4,a1
	dbra	d7,.l2
	lea	.dr(pc),a0		; AM/DR
	moveq	#4-1,d7
.l3:	move.b	(a0)+,d1
	moveq	#0,d0
	btst	d1,51(a2)
	beq	.m
	move.b	#$80,d0
.m:	move.b	(a0)+,d1
	or.b	(a2,d1.w),d0
	move.b	d0,(a1)
	addq.l	#4,a1
	dbra	d7,.l3
	move.b	26(a2),(a1)		; SR
	move.b	28(a2),4(a1)
	move.b	27(a2),8(a1)
	move.b	29(a2),12(a1)
	lea	16(a1),a1
	lea	.sl(pc),a0		; SL/RR
	moveq	#4-1,d7
.l4:	move.b	(a0)+,d1
	move.b	(a2,d1.w),d0
	ror.b	#4,d0
	move.b	(a0)+,d1
	or.b	(a2,d1.w),d0
	move.b	d0,(a1)
	addq.l	#4,a1
	dbra	d7,.l4
	move.b	38(a2),(a1)		; SSG-EG
	move.b	40(a2),4(a1)
	move.b	39(a2),8(a1)
	move.b	41(a2),12(a1)
	move.l	d6,a1
	move.b	(a2),d0			; FB/AL
	rol.b	#3,d0
	or.b	1(a2),d0
	move.b	d0,$80(a1)
	move.b	$84(a1),d0
	and.b	#$c0,d0
	or.b	50(a2),d0
	move.b	d0,$84(a1)
	moveq	#0,d0			; $181E: vibrato parameters
	move.b	$FE38-Z(a5),d0
	lsl.w	#4,d0
	lea	$FC80-Z(a5),a1
	add.w	d0,a1
	move.b	42(a2),2(a1)
	move.b	43(a2),3(a1)
	move.b	44(a2),(a1)
	move.b	45(a2),1(a1)
	clr.b	8(a1)
	moveq	#0,d0
	move.b	46(a2),d0
	move.b	47(a2),d1
	ext.w	d1
	muls.w	d1,d0
	move.b	d0,4(a1)
	lsr.w	#8,d0
	move.b	d0,5(a1)
	move.b	48(a2),15(a1)
.r:	rts
.dt:	dc.b	2,6,4,8,3,7,5,9
.ks:	dc.b	14,18,16,20,15,19,17,21
.dr:	dc.b	0,22,2,24,1,23,3,25
.sl:	dc.b	30,34,32,36,31,35,33,37
	even

; write the shadow of FM channel d2.w to the chip ($30-$9C, $B0, $B4)
z_187e:	cmp.b	#5,d2
	bcc	.r
	tst.b	d2
	beq	.r
	cmp.b	#3,d2
	bcc	.b
	lea	$FADE-Z(a5),a1
	lea	ym_wa,a2
	moveq	#$30,d0
	add.b	d2,d0
	bra	.c
.b:	lea	$FB65-2-Z(a5),a1
	lea	ym_wb,a2
	moveq	#$30-2,d0
	add.b	d2,d0
.c:	add.w	d2,a1
	moveq	#28-1,d7
.l:	move.b	(a1),d1
	jsr	(a2)
	addq.l	#4,a1
	addq.b	#4,d0
	dbra	d7,.l
	add.b	#$b0-$a0,d0
	move.b	$10(a1),d1
	jsr	(a2)
	addq.b	#4,d0
	move.b	$14(a1),d1
	jsr	(a2)
	clr.b	snd_altd
.r:	rts

; ---------------------------------------------------------------------------------------------
; SSG

; SSG tone channel d2.w (5-7): key flags d3.b, note d4.b -> d4.b = register E after
z_133c:	lea	$F81C-Z(a5),a1
	cmp.b	#5,d2
	bne	.1
	lea	$F806-Z(a5),a1
	bra	.2
.1:	cmp.b	#6,d2
	bne	.2
	lea	$F811-Z(a5),a1
.2:	tst.b	(a1)			; $13FF: sweep running
	bne	.r
	moveq	#0,d5
	move.b	d2,d5
	subq.b	#5,d5			; channel
	move.b	d4,d6			; c = note
	move.b	d3,$FE45-Z(a5)
	moveq	#0,d1
	tst.b	d3
	beq	.3
	lea	$2AD8-Z(a5),a1
	move.b	(a1,d5.w),d1
.3:	not.b	d1			; mixer: 'in a,($05)' after selecting register 7
	and.b	ym_shadow_a+7,d1
	moveq	#7,d0
	bsr	ym_wa
	moveq	#$1f,d0
	and.b	d6,d0
	add.w	d0,d0
	lea	$2BC0-Z(a5),a1
	move.w	(a1,d0.w),d4
	ror.w	#8,d4			; period
	move.b	d6,d0
	lsr.b	#5,d0
	lsr.w	d0,d4
	tst.b	$FE38-Z(a5)
	beq	.w
	tst.b	$FE45-Z(a5)
	beq	.w
	lea	$F804-Z(a5),a1
	move.b	$FE38-Z(a5),d0
	cmp.b	#5,d0
	bne	.4
	lea	$F800-Z(a5),a1
	bra	.5
.4:	cmp.b	#6,d0
	bne	.5
	lea	$F802-Z(a5),a1
.5:	move.b	d4,(a1)
	move.w	d4,d0
	lsr.w	#8,d0
	move.b	d0,1(a1)
.w:	move.b	d5,d0
	add.b	d0,d0
	move.b	d4,d1
	bsr	ym_wa
	addq.b	#1,d0
	move.w	d4,d1
	lsr.w	#8,d1
	bra	ym_wa
.r:	rts

; SSG noise (track 0): key flags d3.b, period d4.b
z_13cd:	move.b	ym_shadow_a+7,d2
	not.b	d2
	and.b	#$c7,d2
	tst.b	d3
	beq	.off
	moveq	#6,d0
	move.b	d4,d1
	bsr	ym_wa
	or.b	$FE1A-Z(a5),d2
.off:	not.b	d2
	moveq	#7,d0
	move.b	d2,d1
	bra	ym_wa

; SSG volume: register id + 3 (A' = track id after the parser), d1.b
z_2a44:	move.b	d2,d0
	addq.b	#3,d0
	bra	ym_wa

; ---------------------------------------------------------------------------------------------
; ADPCM-A

; ADPCM-A music channel d2-8: level/pan d5.b, key d3.b, sample d4.b (a4 track kept)
z_1422:	move.l	a4,-(sp)
	move.b	d2,d6
	subq.b	#8,d6			; c
	bsr	z_0331
	bmi	.free
	tst.b	$FC38-Z(a5)
	beq	.music
	tst.b	7(a4)			; timer A: the effect sequence track of this channel
	beq	.out
	tst.b	d3
	beq	.off
	bsr	z_2a51c
	bra	.play
.music:	tst.b	(a4)			; effect playing: no music key on
	bne	.out
	tst.b	7(a4)
	bne	.out
.free:	tst.b	d3
	beq	.off
	tst.b	$FE23-Z(a5)
	bne	.play
	bsr	z_2a51c
.play:	move.l	(sp),a4
	btst	#3,(a4)
	bne	.out
	moveq	#0,d0
	move.b	d4,d0
	mulu.w	#11,d0
	lea	$90E5-Z(a5),a4
	add.w	d0,a4
	moveq	#0,d3
	move.b	d6,d3
	bsr	z_0232
	bra	.out
.off:	bsr	z_15c4
.out:	move.l	(sp)+,a4
	rts
z_2a51c:
	moveq	#0,d3
	move.b	d6,d3
	move.b	d5,d1

; ADPCM-A level/pan d1.b of channel d3.w
z_2a51:	lea	$FC58-Z(a5),a0
	move.b	d1,(a0,d3.w)
	moveq	#8,d0
	add.b	d3,d0
	bra	ym_wb

; ADPCM-A channel d6.b key off
z_15c4:	moveq	#0,d0
	move.b	d6,d0
	lea	$2AD8-Z(a5),a0
	move.b	(a0,d0.w),d7
	moveq	#0,d0
	move.b	d7,d1
	or.b	#$80,d1
	bsr	ym_wb
	moveq	#$1c,d0
	move.b	d7,d1
	bsr	ym_wa
	moveq	#0,d1
	bra	ym_wa

; ---------------------------------------------------------------------------------------------
; key off dispatch: track d2.w, d3 = 0, d4.b = register E (in/out for the SSG)

z_159b:	tst.b	d2
	beq	.noise
	cmp.b	#5,d2
	bcs	z_12a6
	cmp.b	#8,d2
	bcs	z_133c
	bra	z_15ad
.noise:	moveq	#0,d3
	bra	z_13cd

z_15ad:	cmp.b	#$0e,d2
	beq	z_15e9
	move.l	a4,-(sp)
	move.b	d2,d6
	subq.b	#8,d6
	bsr	z_0331
	bmi	.off
	tst.b	(a4)
	bne	.out
.off:	bsr	z_15c4
.out:	move.l	(sp)+,a4
	rts

z_15e9:	tst.b	$FC38-Z(a5)
	bne	.w
	tst.b	$FE2F-Z(a5)
	bne	.r
.w:	moveq	#$11,d0
	moveq	#0,d1
	bra	ym_wa
.r:	rts

; ---------------------------------------------------------------------------------------------
; ADPCM-B music note: volume d5.b, key d3.b (5 = tie), note d4.b (a4 track, a3 kept)

z_1476:	movem.l	a3/a4,-(sp)
	move.b	d5,$FC37-Z(a5)
	tst.b	$FC38-Z(a5)
	beq	.a
	tst.b	$FC35-Z(a5)
	beq	.out
	bra	.b
.a:	tst.b	$FE2F-Z(a5)
	bne	.out
.b:	move.b	$FA88-Z(a5),d0
	tst.b	$FC35-Z(a5)
	beq	.c
	move.b	$FA89-Z(a5),d0
.c:	tst.b	d0
	bne	.d
	move.b	d5,$FC8B-Z(a5)
.d:	tst.b	d3
	bne	.on
	moveq	#$11,d0			; $15FD
	moveq	#0,d1
	bsr	ym_wa
	bra	.out
.on:	move.b	d3,snd_altd
	move.b	8(a4),d6		; sample mode of the track
	beq	.m0
	cmp.b	#1,d6
	beq	.m1
	bsr	z_1649			; mode 2: pitch table, sample $FE3C
	move.w	d0,d7
	move.b	$FE3C-Z(a5),d0
	bra	.s
.m0:	bsr	z_1623			; mode 0: sample per octave from ($FE3C)
	move.w	d0,d7
	move.b	d1,d0
	bra	.s
.m1:	move.b	d4,d0			; mode 1: the note is the sample
.s:	and.w	#$ff,d0
	mulu.w	#26,d0
	lea	$963D-Z(a5),a4
	add.w	d0,a4
	cmp.b	#1,d6
	bne	.h
	move.b	11(a4),d7
	lsl.w	#8,d7
	move.b	10(a4),d7
.h:	lea	$FC80-Z(a5),a3
	move.b	$FC31-Z(a5),d0
	tst.b	$FC35-Z(a5)
	beq	.e
	move.b	$FC32-Z(a5),d0
.e:	tst.b	d0
	bne	.f
	bsr	z_07cf
.f:	move.w	d7,d4
	cmp.b	#5,d3
	bne	.g
	bsr	z_06c0
	bra	.out
.g:	bsr	z_1e75
	move.b	$FC37-Z(a5),d2
	bsr	z_1ce2
	tst.b	d3
	beq	.i
	move.b	#$1b,snd_altd
.i:	bsr	z_05f8
.out:	movem.l	(sp)+,a3/a4
	rts

; note d4.b -> delta-N d0.w (table $9C17)
z_1649:	move.b	d4,d0
	and.b	#$e0,d0
	sub.b	#$40,d0
	lsr.b	#1,d0
	and.b	#$70,d0
	moveq	#$0f,d1
	and.b	d4,d1
	or.b	d1,d0
	and.w	#$ff,d0
	add.w	d0,d0
	lea	$9C17-Z(a5),a0
	move.w	(a0,d0.w),d0
	ror.w	#8,d0
	rts

; note d4.b -> delta-N d0.w (table $9D47), sample d1.b from the table at ($FE3C)
z_1623:	move.b	$FE3D-Z(a5),d0
	lsl.w	#8,d0
	move.b	$FE3C-Z(a5),d0
	moveq	#0,d1
	move.b	d4,d1
	lsr.b	#5,d1
	add.w	d1,d0
	eor.w	#Z,d0
	move.b	(a5,d0.w),d1
	move.b	d4,d0
	and.b	#$e0,d0
	lsr.b	#1,d0
	moveq	#$0f,d2
	and.b	d4,d2
	or.b	d2,d0
	and.w	#$ff,d0
	add.w	d0,d0
	lea	$9D47-Z(a5),a0
	move.w	(a0,d0.w),d0
	ror.w	#8,d0
	rts

z_2a6e:	move.b	d1,$FC8B-Z(a5)		; ADPCM-B level d1.b
	moveq	#$1b,d0
	bra	ym_wa

; ---------------------------------------------------------------------------------------------

	section	bss
	even
snd_z80:	ds.b	$10000		; the Z80 address space: ROM image, then the RAM at $F800
snd_rom		equ	snd_z80
snd_ram		equ	snd_z80+$F800
snd_ix:		ds.l	1		; IX, IY (68030 addresses)
snd_iy:		ds.l	1
snd_wait:	ds.l	1		; system command waiting for its parameter byte, or 0
snd_irqsp:	ds.l	1		; stack at the start of the interrupt
snd_altd:	ds.b	1		; D' (alternate register set)
	even
	section	text
