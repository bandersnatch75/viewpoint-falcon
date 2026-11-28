; ymhost.i - the YM2610's registers on the 68030's side: what tools-py/ym_light.py's Host does, to the
; bit (checked by tools-py/test_ym.py --host with YMH.PRG). The driver's writes (ym_wa, ym_wb) become
; ready values for the DSP (build/ym.a56): phase increments, envelope rates, gains, keys; the ADPCM
; samples are streamed from the V ROM (ym_vrom: the samples of SNDV.DAT, ym_vrom_load) into the DSP's rings; the end flags of the
; samples (port 6) are found by the same computation as the DSP's.
; A frame (one VBL): the events call ym_wa / ym_wb with ym_stamp = their block in the frame, then
; ym_frame builds the frame: header and length (ym_fhead, ym_flen), then items (ym_items: the ADPCM
; data read from the V ROM where it is, the messages); ym_frame_done empties them.
; Needs: ym_host.i (make_ym.py), YMTAB.BIN (tables), ym_vrom_load done (SNDV.DAT).

	include	"ym_host.i"

YM_MSG_MAX	equ	2048		; timed messages per frame (12 bytes: block, word, value)
YM_HDR_MAX	equ	256		; DATA chunks per frame
YM_ITEM_MAX	equ	1024		; items of a frame (12 bytes: kind, address, words)
YM_TB_MAX	equ	64		; last partial words of samples in a frame
YM_VPAGES	equ	4096		; SNDV.DAT (tools-py/make_sndv.py): 1 KB pages of the 4 MB V ROM,
YM_VMAP_BYTES	equ	YM_VPAGES*4	;  a long each (V ROM offset - data offset; -1: not kept)

; an ADPCM channel's state (7: 0-5 A, 6 B)
CH_ON		equ	0		; b
CH_REM		equ	1		; b: length mod 3
CH_RMASK	equ	2		; w: the ring's size - 1
CH_WP		equ	6		; w: write position in the DSP's ring (words)
CH_SRC		equ	8		; l: start (address in the V ROM)
CH_LEN		equ	12		; l: length (bytes)
CH_SENT		equ	16		; l: words sent
CH_NIB		equ	20		; l: nibbles decoded by the DSP at block CH_T
CH_FRAC		equ	24		; l: its phase (23 bits A, 21 bits B)
CH_T		equ	28		; l: block of that count
CH_HDR		equ	32		; l: its DATA chunks' header, $04cc00
CH_WHOLE	equ	36		; l: whole words of the sample (length / 3)
CH_SIZE		equ	64

	section	text

; --- the frame's messages ------------------------------------------------------------------------
; d0.w = address, d1.l = value; X / Y; f: forced (always sent). Keep all registers but the flags.
ym_store_x:
	movem.l	d0-d2/a0,-(sp)
	and.l	#$ffffff,d1
	lea	ym_xsent,a0
	bra.s	ym_st_c
ym_store_y:
	movem.l	d0-d2/a0,-(sp)
	and.l	#$ffffff,d1
	lea	ym_ysent,a0
ym_st_c:
	and.l	#$ff,d0
	cmp.l	(a0,d0.w*4),d1
	beq.s	ym_st_x
	move.l	d1,(a0,d0.w*4)
	cmp.l	#ym_xsent,a0
	beq.s	.x
	or.l	#$030000,d0
	bra.s	.a
.x:	or.l	#$020000,d0
.a:	moveq	#0,d2
	move.w	ym_stamp,d2
	bsr	ym_append
ym_st_x:
	movem.l	(sp)+,d0-d2/a0
	rts
ym_store_xf:
	movem.l	d0-d2/a0,-(sp)
	and.l	#$ffffff,d1
	lea	ym_xsent,a0
	bra.s	ym_stf_c
ym_store_yf:
	movem.l	d0-d2/a0,-(sp)
	and.l	#$ffffff,d1
	lea	ym_ysent,a0
ym_stf_c:
	and.l	#$ff,d0
	move.l	d1,(a0,d0.w*4)
	cmp.l	#ym_xsent,a0
	beq.s	.x
	or.l	#$030000,d0
	bra.s	.a
.x:	or.l	#$020000,d0
.a:	moveq	#0,d2
	move.w	ym_stamp,d2
	bsr	ym_append
	movem.l	(sp)+,d0-d2/a0
	rts
; d0.l = first word, d1.l = value, d2.l = block (in the frame)
ym_append:
	movem.l	d3/a0,-(sp)
	move.w	ym_nmsg,d3
	cmp.w	#YM_MSG_MAX,d3
	bhs.s	.full
	mulu.w	#12,d3
	lea	ym_msgs,a0
	add.l	d3,a0
	move.l	d2,(a0)+
	move.l	d0,(a0)+
	move.l	d1,(a0)
	addq.w	#1,ym_nmsg
.full:	movem.l	(sp)+,d3/a0
	rts
; d0.w = address, d1.l = value, d2.l = block in the frame: X, forced
ym_store_xf_at:
	movem.l	d0-d2/a0,-(sp)
	and.l	#$ffffff,d1
	and.l	#$ff,d0
	lea	ym_xsent,a0
	move.l	d1,(a0,d0.w*4)
	or.l	#$020000,d0
	bsr	ym_append
	movem.l	(sp)+,d0-d2/a0
	rts

; --- the registers --------------------------------------------------------------------------------
; d0.b = register, d1.b = value; all registers kept. Most registers only make deduplicated values:
; written again unchanged, they send nothing and are skipped; some are only stored (ym_seen: bit 0
; written once, bit 6 only stored, bit 7 never skipped: an action at each write; ym_host_init).
ym_wa:	movem.l	d0/a0,-(sp)
	lea	ym_regs_a,a0
	and.w	#$ff,d0
	cmp.b	(a0,d0.w),d1
	bne.s	.w
	tst.b	ym_seen-ym_regs_a(a0,d0.w)
	bgt.s	ym_wq
.w:	btst	#6,ym_seen-ym_regs_a(a0,d0.w)
	bne.s	ym_wst
	cmp.b	#$27,d0
	beq.s	ym_w27
	cmp.b	#$10,d0			; ADPCM-B control without start (7) nor reset (0)
	bne.s	.f
	btst	#7,d1
	bne.s	.f
	btst	#0,d1
	beq.s	ym_wst
.f:	movem.l	(sp)+,d0/a0
	movem.l	d0-d7/a0-a2,-(sp)
	moveq	#0,d2
	bra	ym_write
ym_wb:	movem.l	d0/a0,-(sp)
	lea	ym_regs_b,a0
	and.w	#$ff,d0
	cmp.b	(a0,d0.w),d1
	bne.s	.w
	tst.b	ym_seen-ym_regs_a(a0,d0.w)
	bgt.s	ym_wq
.w:	btst	#6,ym_seen-ym_regs_a(a0,d0.w)
	bne.s	ym_wst
	movem.l	(sp)+,d0/a0
	movem.l	d0-d7/a0-a2,-(sp)
	moveq	#1,d2
	bra	ym_write
ym_wst:	move.b	d1,(a0,d0.w)
ym_wq:	movem.l	(sp)+,d0/a0
	rts
; $27, the timers (for src/snd.i): flags reset (bits 4, 5), started / stopped (load bits 0, 1)
ym_w27:	move.b	d1,(a0,d0.w)
	movem.l	d1/d3,-(sp)
	move.w	d1,d3
	lsr.w	#4,d3
	and.b	#3,d3
	not.b	d3
	and.b	d3,ym_tflags
	move.b	ym_r27,d3
	move.b	d1,ym_r27
	move.b	d3,d0
	not.b	d0
	and.b	d1,d0			; 0 -> 1
	and.b	#3,d0
	or.b	d0,ym_tstart
	not.b	d1
	and.b	d1,d3			; 1 -> 0
	and.b	#3,d3
	or.b	d3,ym_tstop
	movem.l	(sp)+,d1/d3
	bra.s	ym_wq
ym_write:
	and.l	#$ff,d0
	and.l	#$ff,d1
	lea	ym_regs_a,a0
	tst.w	d2
	beq.s	.p
	lea	ym_regs_b,a0
.p:	move.b	d1,(a0,d0.w)
	bset	#0,ym_seen-ym_regs_a(a0,d0.w)
	tst.w	d2
	bne.s	.b
	cmp.w	#$10,d0
	blo	ym_ssg
	cmp.w	#$20,d0
	blo	ym_adb
	bra.s	.lo
.b:	cmp.w	#$30,d0
	blo	ym_ada
.lo:	cmp.w	#$30,d0
	bhs	.fm
	tst.w	d2
	bne	ym_wx
.n27:	cmp.w	#$28,d0
	bne	ym_wx
	; key on / off: bits 4-7 the operators, 0-2 the channel (1, 2, 5, 6)
	move.w	d1,d3
	and.w	#7,d3
	cmp.w	#1,d3
	beq.s	.k
	cmp.w	#2,d3
	beq.s	.k
	cmp.w	#5,d3
	beq.s	.k
	cmp.w	#6,d3
	bne	ym_wx
.k:	move.w	d3,d4			; ch = (c & 3) - 1 + (c & 4 ? 2 : 0)
	and.w	#3,d4
	subq.w	#1,d4
	btst	#2,d3
	beq.s	.k1
	addq.w	#2,d4
.k1:	moveq	#0,d5			; operator i
	lea	ym_keys,a1
.ko:	move.w	d4,d6			; o = ch * 4 + i
	lsl.w	#2,d6
	add.w	d5,d6
	moveq	#4,d7
	add.w	d5,d7
	btst	d7,d1
	sne	d7
	and.b	#1,d7
	cmp.b	(a1,d6.w),d7
	beq.s	.kn
	move.b	d7,(a1,d6.w)
	move.w	d6,d0			; state: 0 (attack) or 3 (release)
	lsl.w	#3,d0
	add.w	#YM_EGB+1,d0
	moveq	#3,d2
	tst.b	d7
	beq.s	.k2
	moveq	#0,d2
.k2:	exg	d1,d2
	bsr	ym_store_yf
	exg	d1,d2
	tst.b	d7
	beq.s	.kn
	move.w	d4,d0			; phase 0
	lsl.w	#4,d0
	add.w	d5,d0
	add.w	d5,d0
	add.w	#YM_XC+2,d0
	moveq	#0,d2
	exg	d1,d2
	bsr	ym_store_xf
	exg	d1,d2
.kn:	addq.w	#1,d5
	cmp.w	#4,d5
	blo.s	.ko
	bra	ym_wx

.fm:	move.w	d0,d3			; the channel: reg & 3 = 1, 2 (0, 3: none)
	and.w	#3,d3
	beq	ym_wx
	cmp.w	#3,d3
	beq	ym_wx
	subq.w	#1,d3
	tst.w	d2
	beq.s	.f1
	addq.w	#2,d3			; d3 = ch 0-3
.f1:	cmp.w	#$a0,d0
	bhs.s	.f2
	move.w	d0,d4			; operator: [0, 2, 1, 3][(reg >> 2) & 3]
	lsr.w	#2,d4
	and.w	#3,d4
	move.b	ym_opmap(pc,d4.w),d4
	bsr	ym_fm_op
	bra	ym_wx
.f2:	lea	ym_fm,a1
	lea	(a1,d3.w*4),a1		; fnum.w, block.b, latch.b
	cmp.w	#$a4,d0
	bhs.s	.f3
	moveq	#7,d4			; F-number: low bits, the latch's high bits and block
	and.b	3(a1),d4
	lsl.w	#8,d4
	or.w	d1,d4
	move.w	d4,(a1)
	move.b	3(a1),d4
	lsr.b	#3,d4
	and.b	#7,d4
	move.b	d4,2(a1)
	moveq	#0,d4
.f4:	bsr	ym_fm_op
	addq.w	#1,d4
	cmp.w	#4,d4
	blo.s	.f4
	bra	ym_wx
.f3:	cmp.w	#$a8,d0
	bhs.s	.f5
	move.b	d1,d4
	and.b	#$3f,d4
	move.b	d4,3(a1)
	bra	ym_wx
.f5:	cmp.w	#$b0,d0
	blo	ym_wx
	cmp.w	#$b4,d0
	bhs.s	.f6
	move.w	d3,d0			; algorithm, feedback
	lsl.w	#4,d0
	add.w	#YM_XC+10,d0
	move.l	d1,d5
	and.l	#7,d1
	bsr	ym_store_x
	move.l	d5,d1
	lsr.w	#3,d1
	and.w	#7,d1
	beq.s	.fb0
	addq.w	#3,d1
	moveq	#1,d2
	lsl.l	d1,d2
	move.l	d2,d1
.fb0:	move.w	d3,d0
	lsl.w	#3,d0
	add.w	#YM_YC,d0
	bsr	ym_store_y
	bra	ym_wx
.f6:	cmp.w	#$b8,d0
	bhs	ym_wx
	move.w	d3,d0			; pan: the FM channel's gains in the mix
	add.w	d0,d0
	add.w	#YM_GLR,d0
	move.l	d1,d5
	moveq	#0,d1
	btst	#7,d5
	beq.s	.g1
	move.l	#YM_G_FM,d1
.g1:	bsr	ym_store_y
	addq.w	#1,d0
	moveq	#0,d1
	btst	#6,d5
	beq.s	.g2
	move.l	#YM_G_FM,d1
.g2:	bsr	ym_store_y
ym_wx:	movem.l	(sp)+,d0-d7/a0-a2
	rts
ym_opmap:	dc.b	0,2,1,3

; one FM operator's values: d3 = channel (0-3), d4 = operator (0-3); keeps d3, d4
ym_fm_op:
	movem.l	d0-d7/a0-a2,-(sp)
	lea	ym_regs_a,a0		; its registers: port A ch 1, 2; port B ch 1, 2
	move.w	d3,d0
	addq.w	#1,d0
	cmp.w	#2,d3
	blo.s	.p
	lea	ym_regs_b,a0
	subq.w	#2,d0
.p:	add.w	d0,a0
	move.b	ym_opoff(pc,d4.w),d0
	ext.w	d0
	add.w	d0,a0			; a0 + $30: its DT/MUL
	lea	ym_fm,a1
	lea	(a1,d3.w*4),a1
	moveq	#0,d5			; kc = block << 2 | FKT[fnum >> 7]
	move.b	2(a1),d5
	lsl.w	#2,d5
	move.w	(a1),d0
	lsr.w	#7,d0
	lea	ym_tables+YMT_FKT,a2
	or.b	(a2,d0.w),d5		; d5 = kc
	; inc: step = ((fnum << 1 << block) >> 2) & $1ffff, + / - DT[dt & 3][kc], x MUL
	moveq	#0,d0
	move.w	(a1),d0
	add.l	d0,d0
	moveq	#0,d1
	move.b	2(a1),d1
	lsl.l	d1,d0
	lsr.l	#2,d0
	and.l	#$1ffff,d0
	moveq	#0,d6
	move.b	$30(a0),d6		; DT, MUL
	move.w	d6,d1
	lsr.w	#4,d1
	moveq	#3,d2
	and.w	d1,d2
	lsl.w	#5,d2
	add.w	d5,d2
	lea	ym_tables+YMT_DT,a2
	moveq	#0,d7
	move.b	(a2,d2.w),d7
	btst	#2,d1
	beq.s	.dp
	neg.l	d7
.dp:	add.l	d7,d0
	and.l	#$1ffff,d0
	and.w	#15,d6
	add.w	d6,d6
	bne.s	.m
	moveq	#1,d6
.m:	mulu.l	d6,d0
	lsr.l	#1,d0			; sm
	move.l	d0,d1
	lsl.l	#2,d1
	mulu.l	#YM_FM_K,d0
	lsr.l	#8,d0
	lsr.l	#4,d0
	add.l	d0,d1
	move.w	d3,d0
	lsl.w	#3,d0
	add.w	#YM_YC+1,d0
	add.w	d4,d0
	bsr	ym_store_y
	; the envelope: rates with the key scaling, sustain level, total level
	move.w	d3,d7			; b = EGB + 8 x (ch x 4 + op)
	lsl.w	#2,d7
	add.w	d4,d7
	lsl.w	#3,d7
	add.w	#YM_EGB,d7
	moveq	#0,d6			; ks: kc >> (3 - ks)
	move.b	$50(a0),d6
	lsr.w	#6,d6
	moveq	#3,d0
	sub.w	d6,d0
	move.w	d5,d6
	lsr.w	d0,d6			; d6 = rate's key scaling
	lea	ym_tables+YMT_ATTK,a2
	moveq	#31,d0			; attack: ATTK[rate(2 x AR)]
	and.b	$50(a0),d0
	add.w	d0,d0
	bsr	.rate
	move.l	(a2,d0.w*4),d1
	move.w	d7,d0
	addq.w	#2,d0
	bsr	ym_store_y
	lea	ym_tables+YMT_DECK,a2
	moveq	#31,d0			; decay: DECK[rate(2 x D1R)]
	and.b	$60(a0),d0
	add.w	d0,d0
	bsr	.rate
	move.l	(a2,d0.w*4),d1
	move.w	d7,d0
	addq.w	#3,d0
	bsr	ym_store_y
	moveq	#31,d0			; sustain: DECK[rate(2 x D2R)]
	and.b	$70(a0),d0
	add.w	d0,d0
	bsr	.rate
	move.l	(a2,d0.w*4),d1
	move.w	d7,d0
	addq.w	#4,d0
	bsr	ym_store_y
	moveq	#15,d0			; release: DECK[rate(4 x RR + 2)]
	and.b	$80(a0),d0
	lsl.w	#2,d0
	addq.w	#2,d0
	bsr	.rate
	move.l	(a2,d0.w*4),d1
	move.w	d7,d0
	addq.w	#5,d0
	bsr	ym_store_y
	moveq	#0,d1			; sustain level: (SL = 15 ? 31 : SL) << 17
	move.b	$80(a0),d1
	lsr.w	#4,d1
	cmp.w	#15,d1
	bne.s	.sl
	moveq	#31,d1
.sl:	swap	d1
	add.l	d1,d1
	move.w	d7,d0
	addq.w	#6,d0
	bsr	ym_store_y
	moveq	#$7f,d1			; total level << 3
	and.b	$40(a0),d1
	lsl.w	#3,d1
	move.w	d7,d0
	addq.w	#7,d0
	bsr	ym_store_y
	movem.l	(sp)+,d0-d7/a0-a2
	rts
.rate:	tst.w	d0			; d0 = r -> r ? min(63, r + d6) : 0
	beq.s	.r0
	add.w	d6,d0
	cmp.w	#63,d0
	bls.s	.r0
	moveq	#63,d0
.r0:	rts
ym_opoff:	dc.b	0,8,4,12

; --- SSG: tones only -------------------------------------------------------------------------------
ym_ssg:	lea	ym_regs_a,a0
	cmp.w	#6,d0
	bhs.s	.v
	lsr.w	#1,d0			; tone c: inc = K_SSG / TP
	move.w	d0,d3
	moveq	#15,d4
	and.b	1(a0,d3.w*2),d4
	lsl.w	#8,d4
	move.b	(a0,d3.w*2),d4
	tst.w	d4
	bne.s	.t
	moveq	#1,d4
.t:	move.l	#YM_K_SSG,d1
	divu.l	d4,d1
	add.w	#YM_XS,d0
	bsr	ym_store_x
	bra	ym_wx
.v:	cmp.w	#7,d0
	beq.s	.all
	cmp.w	#8,d0
	blo	ym_wx
	cmp.w	#11,d0
	bhs	ym_wx
.all:	moveq	#0,d3			; c
.c:	moveq	#0,d4
	move.b	8(a0,d3.w),d4		; lev = v & 16 ? 31 : (v & 15 ? (v & 15) x 2 + 1 : 0)
	moveq	#31,d5
	btst	#4,d4
	bne.s	.l
	moveq	#0,d5
	and.w	#15,d4
	beq.s	.l
	move.w	d4,d5
	add.w	d5,d5
	addq.w	#1,d5
.l:	moveq	#0,d1
	move.b	7(a0),d6
	btst	d3,d6			; tone on: bit c clear
	seq	d7
	moveq	#3,d4
	add.w	d3,d4
	btst	d4,d6			; noise on: bit c + 3 clear
	beq.s	.n			; tone on or noise off: SSG_G[lev]
	bra.s	.g
.n:	tst.b	d7
	beq.s	.s
.g:	lea	ym_tables+YMT_SSG,a1
	move.l	(a1,d5.w*4),d1
.s:	move.w	d3,d0
	add.w	#YM_XS+3,d0
	bsr	ym_store_x
	moveq	#0,d1
	tst.b	d7
	beq.s	.s2
	moveq	#1,d1
.s2:	addq.w	#3,d0
	bsr	ym_store_x
	addq.w	#1,d3
	cmp.w	#3,d3
	blo.s	.c
	bra	ym_wx

; --- ADPCM-A -----------------------------------------------------------------------------------------
ym_ada:	lea	ym_regs_b,a0
	tst.w	d0
	bne.s	.lev
	moveq	#0,d3			; key on / dump: channels of the bits 0-5
.k:	btst	d3,d1
	beq.s	.kn
	tst.b	d1
	bmi.s	.dump
	moveq	#0,d4			; start = (r[$18+a] << 8 | r[$10+a]) << 8
	move.b	$18(a0,d3.w),d4
	lsl.w	#8,d4
	move.b	$10(a0,d3.w),d4
	lsl.l	#8,d4
	moveq	#0,d5			; end = ((r[$28+a] << 8 | r[$20+a]) << 8) + $100
	move.b	$28(a0,d3.w),d5
	lsl.w	#8,d5
	move.b	$20(a0,d3.w),d5
	lsl.l	#8,d5
	add.l	#$100,d5
	move.w	d3,d0
	bsr	ym_start
	bra.s	.kn
.dump:	move.w	d3,d0
	bsr	ym_stop
.kn:	addq.w	#1,d3
	cmp.w	#6,d3
	blo.s	.k
	bra	ym_wx
.lev:	cmp.w	#1,d0			; total level: the 6 channels
	bne.s	.l1
	moveq	#0,d3
.l2:	bsr.s	ym_ada_gain
	addq.w	#1,d3
	cmp.w	#6,d3
	blo.s	.l2
	bra	ym_wx
.l1:	cmp.w	#8,d0
	blo	ym_wx
	cmp.w	#$0e,d0
	bhs	ym_wx
	move.w	d0,d3
	subq.w	#8,d3
	bsr.s	ym_ada_gain
	bra	ym_wx
; channel d3: its gains (level, pan, total level)
ym_ada_gain:
	moveq	#0,d4
	move.b	8(a0,d3.w),d4
	moveq	#31,d5
	and.w	d4,d5
	eor.w	#31,d5
	moveq	#63,d6
	and.b	1(a0),d6
	eor.w	#63,d6
	add.w	d6,d5
	lea	ym_tables+YMT_ADAG,a1
	move.l	(a1,d5.w*4),d5
	move.w	d3,d0
	lsl.w	#3,d0
	add.w	#YM_XA+6,d0
	moveq	#0,d1
	btst	#7,d4
	beq.s	.l
	move.l	d5,d1
.l:	bsr	ym_store_x
	addq.w	#1,d0
	moveq	#0,d1
	btst	#6,d4
	beq.s	.r
	move.l	d5,d1
.r:	bra	ym_store_x

; --- ADPCM-B -----------------------------------------------------------------------------------------
ym_adb:	lea	ym_regs_a,a0
	cmp.w	#$10,d0
	bne.s	.dn
	tst.b	d1
	bpl.s	.c1
	moveq	#0,d4
	move.b	$13(a0),d4
	lsl.w	#8,d4
	move.b	$12(a0),d4
	lsl.l	#8,d4
	moveq	#0,d5
	move.b	$15(a0),d5
	lsl.w	#8,d5
	move.b	$14(a0),d5
	lsl.l	#8,d5
	add.l	#$100,d5
	moveq	#6,d0
	bsr	ym_start
.c1:	btst	#0,d1
	beq	ym_wx
	moveq	#6,d0
	bsr	ym_stop
	bra	ym_wx
.dn:	cmp.w	#$19,d0
	beq.s	.d
	cmp.w	#$1a,d0
	bne.s	.g
.d:	bsr	ym_now
	move.l	d0,d1
	moveq	#6,d0
	bsr	ym_account
	bsr	ym_check_end
	moveq	#0,d1			; step = (delta-N x STEPB_M) >> 9
	move.b	$1a(a0),d1
	lsl.w	#8,d1
	move.b	$19(a0),d1
	mulu.l	#YM_STEPB_M,d1
	lsr.l	#8,d1
	lsr.l	#1,d1
	move.l	d1,ym_stepb
	cmp.l	#$7fffffff,ym_chk+6*4	; (on: its end moves, computed again)
	beq.s	.d1
	clr.l	ym_chk+6*4
.d1:	move.w	#YM_YB+2,d0
	bsr	ym_store_y
	bra	ym_wx
.g:	cmp.w	#$11,d0
	beq.s	.g1
	cmp.w	#$1b,d0
	bne	ym_wx
.g1:	moveq	#0,d4
	move.b	$1b(a0),d4
	lea	ym_tables+YMT_ADBG,a1
	move.l	(a1,d4.w*4),d5
	move.b	$11(a0),d4
	move.w	#YM_XA+8*6+6,d0
	moveq	#0,d1
	btst	#7,d4
	beq.s	.gl
	move.l	d5,d1
.gl:	bsr	ym_store_x
	addq.w	#1,d0
	moveq	#0,d1
	btst	#6,d4
	beq.s	.gr
	move.l	d5,d1
.gr:	bsr	ym_store_x
	bra	ym_wx

; --- ADPCM streaming ----------------------------------------------------------------------------------
ym_now:	moveq	#0,d0			; -> d0.l: the current block
	move.w	ym_stamp,d0
	add.l	ym_base,d0
	rts
; d0.w = channel -> a1 its state, d4 = inc, d5 = shift (23 A, 21 B)
ym_chan:
	lea	ym_ch,a1
	move.w	d0,d4
	lsl.w	#6,d4
	add.w	d4,a1
	move.l	#YM_INCA,d4
	moveq	#23,d5
	cmp.w	#6,d0
	bne.s	.a
	move.l	ym_stepb,d4
	moveq	#21,d5
.a:	rts

; channel d0.w: nibbles decoded up to block d1.l (exactly the DSP's phase); keeps all
ym_account:
	movem.l	d0-d7/a1,-(sp)
	bsr.s	ym_chan
	bsr.s	ym_acc
	movem.l	(sp)+,d0-d7/a1
	rts
; the same with a1, d4, d5 of ym_chan; changes d2, d3, d6, d7
ym_acc:	move.l	d1,d2
	sub.l	CH_T(a1),d2
	ble.s	.x
	move.l	d1,CH_T(a1)
	tst.b	CH_ON(a1)
	beq.s	.x
	moveq	#1,d7
	lsl.l	d5,d7
	subq.l	#1,d7			; mask of the fraction
.l:	moveq	#31,d3			; by 31 blocks at most (31 x 16 x inc + fraction: 32 bits)
	cmp.l	d3,d2
	bhs.s	.c
	move.l	d2,d3
.c:	sub.l	d3,d2
	lsl.l	#4,d3			; samples
	mulu.l	d4,d3
	add.l	CH_FRAC(a1),d3
	move.l	d3,d6
	lsr.l	d5,d6
	add.l	d6,CH_NIB(a1)
	and.l	d7,d3
	move.l	d3,CH_FRAC(a1)
	tst.l	d2
	bne.s	.l
.x:	rts

; channel d0.w: stopped at its end if that is at block d1.l or before; keeps all
; (quick: ym_chk[channel] = a block before which it cannot end: $7fffffff off, 0 to compute)
ym_check_end:
	move.l	a1,-(sp)
	lea	ym_chk,a1
	cmp.l	(a1,d0.w*4),d1
	movea.l	(sp)+,a1		; (flags kept)
	blt	ym_ce_rts
	movem.l	d0-d7/a1,-(sp)
	bsr	ym_chan
	tst.b	CH_ON(a1)
	beq	.off
	move.l	CH_LEN(a1),d6		; left = 2 x length - nibbles
	add.l	d6,d6
	sub.l	CH_NIB(a1),d6
	ble.s	.e0
	tst.l	d4
	beq	.x
	move.l	d1,d7			; quick: not decoded by block d1 (up to 31 blocks: 32 bits)
	sub.l	CH_T(a1),d7
	ble	.x
	cmp.l	#31,d7
	bhi.s	.slow
	lsl.l	#4,d7
	mulu.l	d4,d7
	add.l	CH_FRAC(a1),d7
	lsr.l	d5,d7
	cmp.l	d6,d7
	blo.s	.ne
.slow:	move.l	CH_T(a1),d7		; block by block from CH_T up to d1 (each: + 16 x inc)
	move.l	CH_FRAC(a1),d2
	move.l	d4,d3
	lsl.l	#4,d3
.l:	cmp.l	d1,d7
	bge.s	.ne1
	addq.l	#1,d7
	add.l	d3,d2
	bcs.s	.e			; (beyond 32 bits: decoded)
	move.l	d2,d0
	lsr.l	d5,d0
	cmp.l	d6,d0
	blo.s	.l
	bra.s	.e
.e0:	move.l	CH_T(a1),d7
.e:	move.l	(sp),d0			; (the channel: the saved d0)
	move.l	d7,d1			; topup up to the end, stop at that block
	bsr	ym_topup
	move.l	d7,d2			; x:XA + 8a = 0 at block max(e, base) - base
	cmp.l	ym_base,d2
	bge.s	.b
	move.l	ym_base,d2
.b:	sub.l	ym_base,d2
	move.w	d0,d3
	lsl.w	#3,d3
	add.w	#YM_XA,d3
	exg	d0,d3
	moveq	#0,d1
	bsr	ym_store_xf_at
	exg	d0,d3
	clr.b	CH_ON(a1)
	moveq	#-128,d1		; flags6 |= bit (A: 1 << a, B: $80)
	cmp.w	#6,d0
	beq.s	.f
	moveq	#0,d1
	bset	d0,d1
.f:	or.b	d1,ym_flags6
.off:	move.l	#$7fffffff,d6
	bra.s	.chk
.ne1:	move.l	d0,d7			; (the loop's last count)
.ne:	sub.l	d7,d6			; not ended at d1, d7 nibbles decoded since CH_T: at most
	subq.l	#1,d6			;  npb = (16 x inc >> shift) + 1 a block, so none before
	lsl.l	#4,d4			;  d1 + (left - d7 - 1) / npb + 1
	lsr.l	d5,d4
	addq.l	#1,d4
	divu.l	d4,d6
	add.l	d1,d6
	addq.l	#1,d6
.chk:	move.l	(sp),d0
	lea	ym_chk,a1
	move.l	d6,(a1,d0.w*4)
.x:	movem.l	(sp)+,d0-d7/a1
ym_ce_rts:
	rts

; channel d0.w: whole words up to what it decodes at block d1.l, plus the margin: items of the
; frame's DATA (the sample's words from the V ROM, its last partial word, then PAD); keeps all
ym_topup:
	move.l	a1,-(sp)
	lea	ym_chk,a1
	cmp.l	#$7fffffff,(a1,d0.w*4)	; (off)
	movea.l	(sp)+,a1
	beq	ym_ce_rts
	movem.l	d0-d7/a0-a1,-(sp)
	bsr	ym_chan
	bsr	ym_acc
	tst.b	CH_ON(a1)
	beq	.x
	move.l	CH_NIB(a1),d6		; need = ((nibbles + 1) / 2 + MARGIN + 2) / 3 words
	addq.l	#1,d6
	lsr.l	#1,d6
	addq.l	#YM_MARGIN+2,d6
	divu.l	#3,d6
	move.l	CH_SENT(a1),d7		; (words)
	cmp.l	d6,d7
	bhs	.x
	move.l	d6,CH_SENT(a1)
	move.l	CH_WHOLE(a1),d5		; the sample's words: [sent, min(need, whole))
	cmp.l	d5,d7
	bhs.s	.t
	move.l	d6,d1
	cmp.l	d5,d1
	bls.s	.r1
	move.l	d5,d1
.r1:	sub.l	d7,d1
	move.l	CH_SRC(a1),a0
	add.l	d7,a0
	lea	(a0,d7.l*2),a0
	add.l	d1,d7
	bsr	ym_run
.t:	cmp.l	d6,d7			; its partial last word (length not a multiple of 3)
	bhs.s	.x
	cmp.l	d5,d7
	bne.s	.p
	tst.b	CH_REM(a1)
	beq.s	.p
	lea	ym_tail,a0		; (copied: the item is read when the frame is sent, and
	move.w	d0,d1			;  the channel may start another sample before)
	lsl.w	#2,d1
	add.w	d1,a0
	move.w	ym_ntb,d1
	cmp.w	#YM_TB_MAX,d1
	bhs.s	.p
	addq.w	#1,ym_ntb
	mulu.w	#3,d1
	lea	ym_tbuf,a2
	add.w	d1,a2
	move.b	(a0)+,(a2)+
	move.b	(a0)+,(a2)+
	move.b	(a0)+,(a2)+
	lea	-3(a2),a0
	moveq	#1,d1
	bsr.s	ym_run
	addq.l	#1,d7
.p:	move.l	d6,d1			; PAD
	sub.l	d7,d1
	ble.s	.x
	lea	ym_pad,a0
	bsr.s	ym_run
.x:	movem.l	(sp)+,d0-d7/a0-a1
	rts

; d1.l (> 0) words of channel d0.w (a1) at a0 (3 bytes each) -> items, in chunks of 255 words;
; keeps d0, a1, d4-d7. The items: 12 bytes (kind: 0 longs, 1 words of 3 bytes; address; words)
; at ym_iptr.
ym_run:
	movem.l	d1-d3/a0/a2-a3,-(sp)
	move.w	CH_WP(a1),d2		; the ring's position
	add.w	d1,d2
	and.w	CH_RMASK(a1),d2
	move.w	d2,CH_WP(a1)
	move.l	ym_iptr,a3
	move.l	ym_dchunk,a2		; the current chunk: this channel's?
	cmp.w	ym_dch,d0
	bne.s	.new
.l:	moveq	#0,d3			; m = min(words, room)
	move.b	3(a2),d3
	not.b	d3
	beq.s	.new
	cmp.l	d1,d3
	bls.s	.m
	move.l	d1,d3
.m:	cmp.l	#ym_items_end,a3
	bhs.s	.x
	add.b	d3,3(a2)
	moveq	#1,d2			; item: m words of 3 bytes (at a0)
	move.l	d2,(a3)+
	move.l	a0,(a3)+
	move.l	d3,(a3)+
	add.l	d3,ym_nwords
	add.l	d3,a0
	lea	(a0,d3.l*2),a0
	sub.l	d3,d1
	bne.s	.new
.x:	move.l	a3,ym_iptr
	movem.l	(sp)+,d1-d3/a0/a2-a3
	rts
.new:	move.w	ym_nhdr,d2		; a chunk: its header $04ccnn (nn: counted), an item of 1 long
	cmp.w	#YM_HDR_MAX,d2
	bhs.s	.x
	cmp.l	#ym_items_end,a3
	bhs.s	.x
	addq.w	#1,ym_nhdr
	lea	ym_hdr,a2
	lea	(a2,d2.w*4),a2
	move.l	CH_HDR(a1),(a2)
	move.l	a2,ym_dchunk
	move.w	d0,ym_dch
	clr.l	(a3)+
	move.l	a2,(a3)+
	moveq	#1,d2
	move.l	d2,(a3)+
	addq.l	#1,ym_nwords
	bra	.l

; channel d0.w: a sample from d4.l to d5.l (bytes of the V ROM)
ym_start:
	movem.l	d0-d7/a0-a1,-(sp)
	move.l	d4,d2			; (ym_chan sets d4, d5)
	move.l	d5,d3
	move.w	d0,d6
	move.l	d2,d1			; V ROM offsets -> the data's (SNDV.DAT keeps the samples
	moveq	#10,d0			;  only: the page of the start gives the delta of the sample)
	lsr.l	d0,d1
	cmp.l	#YM_VPAGES,d1
	bhs.s	.none
	move.l	ym_vmap,a0
	move.l	(a0,d1.l*4),d1
	cmp.l	#-1,d1
	beq.s	.none
	sub.l	d1,d2
	sub.l	d1,d3
	bra.s	.mapped
.none:	moveq	#0,d2			; (a page not kept: nothing to play)
	moveq	#0,d3
.mapped:
	bsr	ym_now
	move.l	d0,d7			; t
	move.w	d6,d0
	move.l	d7,d1
	bsr	ym_check_end
	bsr	ym_chan
	tst.b	CH_ON(a1)
	beq.s	.n
	bsr	ym_topup
.n:	move.b	#1,CH_ON(a1)
	move.l	ym_vrom,a0
	add.l	d2,a0
	move.l	a0,CH_SRC(a1)
	sub.l	d2,d3
	bpl.s	.len
	moveq	#0,d3
.len:	move.l	d3,CH_LEN(a1)
	move.l	d3,d1
	divul.l	#3,d4:d1
	move.l	d1,CH_WHOLE(a1)
	move.b	d4,CH_REM(a1)
	clr.l	CH_SENT(a1)
	clr.l	CH_NIB(a1)
	clr.l	CH_FRAC(a1)
	move.l	d7,CH_T(a1)
	lea	ym_chk,a0
	clr.l	(a0,d0.w*4)
	lea	ym_tail,a0		; its partial last word: the bytes after length / 3 x 3, PAD
	move.w	d0,d1
	lsl.w	#2,d1
	add.w	d1,a0
	move.l	d3,d1
	divul.l	#3,d4:d1
	mulu.l	#3,d1
	move.l	ym_vrom,a2
	add.l	d2,a2
	add.l	d1,a2
	moveq	#2,d5
.tl:	moveq	#YM_PAD,d1
	subq.l	#1,d4
	bmi.s	.tp
	move.b	(a2)+,d1
.tp:	move.b	d1,(a0)+
	dbra	d5,.tl
	moveq	#-128,d1		; flags6 &= ~bit
	cmp.w	#6,d0
	beq.s	.f
	moveq	#0,d1
	bset	d0,d1
.f:	not.b	d1
	and.b	d1,ym_flags6
	move.w	d0,d6			; the DSP's channel: ring position, phase, accumulator...
	lsl.w	#3,d6
	add.w	#YM_XA,d6
	moveq	#0,d1
	move.w	CH_WP(a1),d1
	lea	ym_ring_base,a0
	add.l	(a0,d0.w*4),d1
	move.w	d6,d0
	addq.w	#4,d0
	bsr	ym_store_xf
	moveq	#0,d1
	move.w	d6,d0
	addq.w	#1,d0
	bsr	ym_store_xf
	addq.w	#1,d0
	bsr	ym_store_xf
	move.l	(sp),d0			; (the channel: the saved d0)
	cmp.w	#6,d0
	beq.s	.b
	move.w	d6,d0			; A: row 0, position in the word 0
	addq.w	#3,d0
	move.l	#YM_ADTAB,d1
	bsr	ym_store_xf
	move.l	(sp),d0
	add.w	d0,d0
	add.w	#YM_YA+1,d0
	moveq	#0,d1
	bsr	ym_store_yf
	bra.s	.on
.b:	move.w	#YM_YB,d0		; B: step 127, prev 0, position 0
	move.l	#127*256,d1
	bsr	ym_store_yf
	moveq	#0,d1
	addq.w	#1,d0
	bsr	ym_store_yf
	move.w	#YM_YB+4,d0
	bsr	ym_store_yf
.on:	move.w	d6,d0
	moveq	#1,d1
	bsr	ym_store_xf
	movem.l	(sp)+,d0-d7/a0-a1
	rts

; channel d0.w: stopped (key off of the driver)
ym_stop:
	movem.l	d0-d7/a0-a1,-(sp)
	move.w	d0,d6
	bsr	ym_now
	move.l	d0,d1
	move.w	d6,d0
	bsr	ym_check_end
	bsr	ym_chan
	tst.b	CH_ON(a1)
	beq.s	.x
	bsr	ym_topup
	lsl.w	#3,d0
	add.w	#YM_XA,d0
	moveq	#0,d1
	bsr	ym_store_xf
	clr.b	CH_ON(a1)
	move.l	(sp),d0
	lea	ym_chk,a0
	move.l	#$7fffffff,(a0,d0.w*4)
.x:	movem.l	(sp)+,d0-d7/a0-a1
	rts

; -> d0.b: the ADPCM end flags (port 6) now
ym_port6:
	movem.l	d1/a0,-(sp)
	bsr	ym_now
	move.l	d0,d1
	lea	ym_chk,a0		; (quick: no channel may have ended)
	moveq	#7-1,d0
.q:	cmp.l	(a0)+,d1
	bge.s	.s
	dbra	d0,.q
	bra.s	.x
.s:	moveq	#0,d0
.c:	bsr	ym_check_end
	addq.w	#1,d0
	cmp.w	#7,d0
	blo.s	.c
.x:	move.b	ym_flags6,d0
	movem.l	(sp)+,d1/a0
	rts

; --- the frame -----------------------------------------------------------------------------------
; d0.w = blocks of the frame, d1.w: 0 to the DAC, 1 render (tests) -> ym_items (ym_nitem items of
; 12 bytes: kind 0 longs / 1 words of 3 bytes, address, words), ym_nwords words in all
ym_frame:
	movem.l	d0-d7/a0-a3,-(sp)
	move.w	d0,d7
	move.w	d1,d6
	move.l	#$f00000,d0		; the header (its length: at the end)
	tst.w	d6
	beq.s	.h
	move.l	#$f10000,d0
.h:	or.w	d7,d0
	move.l	d0,ym_fhead
	moveq	#0,d1			; end = base + blocks
	move.w	d7,d1
	add.l	ym_base,d1
	moveq	#0,d0
	lea	ym_chk,a0
.c:	move.l	(a0)+,d2		; check_end(a, end - 1), topup(a, end) (quick: off, no end)
	cmp.l	#$7fffffff,d2
	beq.s	.cn
	subq.l	#1,d1
	cmp.l	d2,d1
	blt.s	.c1
	bsr	ym_check_end
.c1:	addq.l	#1,d1
	bsr	ym_topup
.cn:	addq.w	#1,d0
	cmp.w	#7,d0
	blo.s	.c
	move.l	d1,ym_base		; (the next frame's start)
	; the messages by block (stable insertion sort: they are almost in order)
	lea	ym_msgs,a0
	move.w	ym_nmsg,d2
	moveq	#1,d3
.s:	cmp.w	d2,d3
	bhs.s	.sd
	move.w	d3,d4
	mulu.w	#12,d4
	lea	(a0,d4.l),a1
	move.l	(a1),d0
	cmp.l	-12(a1),d0
	bge.s	.sn
	movem.l	(a1),d0/d1/d5		; the entry moved down to its place
.sm:	move.l	-12(a1),(a1)
	move.l	-8(a1),4(a1)
	move.l	-4(a1),8(a1)
	lea	-12(a1),a1
	cmp.l	a0,a1
	beq.s	.sp
	cmp.l	-12(a1),d0
	blt.s	.sm
.sp:	movem.l	d0/d1/d5,(a1)
.sn:	addq.w	#1,d3
	bra.s	.s
.sd:	lea	ym_mout,a2		; the messages' words: TIME s at each new block
	move.w	ym_nmsg,d2
	moveq	#-1,d3
	bra.s	.md
.m:	move.l	(a0)+,d0
	cmp.l	d3,d0
	beq.s	.m1
	move.l	d0,d3
	or.l	#$010000,d0
	move.l	d0,(a2)+
.m1:	move.l	(a0)+,(a2)+
	move.l	(a0)+,(a2)+
.md:	dbra	d2,.m
	move.l	a2,d2			; item: the messages
	lea	ym_mout,a2
	sub.l	a2,d2
	lsr.l	#2,d2
	move.l	ym_iptr,a3
	cmp.l	#ym_items_end,a3
	bhs.s	.ni
	clr.l	(a3)+
	move.l	a2,(a3)+
	move.l	d2,(a3)+
	add.l	d2,ym_nwords
	move.l	a3,ym_iptr
.ni:	move.l	ym_iptr,d0		; their count
	sub.l	#ym_items,d0
	divu.w	#12,d0
	move.w	d0,ym_nitem
	move.l	ym_nwords,ym_flen	; the frame's length (after the header's 2 words)
	clr.w	ym_nmsg
	clr.w	ym_stamp
	clr.w	ym_nhdr
	move.w	#-1,ym_dch
	movem.l	(sp)+,d0-d7/a0-a3
	rts
; after ym_frame: its words; then the items are emptied for the next frame
; ym_fhead, ym_flen, then the items: ym_items[0 .. ym_nitem)
ym_frame_done:
	clr.w	ym_ntb
	clr.w	ym_nitem
	move.l	#ym_items,ym_iptr
	clr.l	ym_nwords
	rts

; --- start -------------------------------------------------------------------------------------------
; ym_vrom_load: the samples (a0: the name of SNDV.DAT, tools-py/make_sndv.py) into one block of any RAM:
; ym_vmap, ym_vrom set; -> d0.l = 0, or the bytes needed if there is no room for them, or -1 (the file
; missing or not of this format)
ym_vrom_load:
	movem.l	d1-d7/a0-a3,-(sp)
	clr.w	-(sp)			; Fopen
	move.l	a0,-(sp)
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bmi	.bad
	move.w	d0,d7
	pea	ym_vhead		; 'SNDV', the bytes of data
	pea	8.w
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	cmp.l	#8,d0
	bne	.close
	cmp.l	#'SNDV',ym_vhead
	bne	.close
	move.l	ym_vhead+4,d6		; the table and the data
	add.l	#YM_VMAP_BYTES,d6
	move.w	#3,-(sp)		; Mxalloc
	ifd	SND_NOMEM		; (test: -DSND_NOMEM, the allocation refused)
	move.l	#$7ffffff0,-(sp)
	else
	move.l	d6,-(sp)
	endc
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bne.s	.got
	bsr.s	.fclose
	move.l	d6,d0
	bra.s	.x
.got:	move.l	d0,a3
	move.l	a3,-(sp)		; Fread
	move.l	d6,-(sp)
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	cmp.l	d6,d0
	beq.s	.ok
	move.l	a3,-(sp)		; Mfree
	move.w	#$49,-(sp)
	trap	#1
	addq.l	#6,sp
	bra.s	.close
.ok:	move.l	a3,ym_vmap
	add.l	#YM_VMAP_BYTES,a3
	move.l	a3,ym_vrom
	bsr.s	.fclose
	moveq	#0,d0
	bra.s	.x
.close:	bsr.s	.fclose
.bad:	moveq	#-1,d0
.x:	movem.l	(sp)+,d1-d7/a0-a3
	rts
.fclose:
	move.w	d7,-(sp)
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	rts

; the state as at the chip's reset (ym_vrom set before)
ym_host_init:
	movem.l	d0-d2/a0-a1,-(sp)
	lea	ym_regs_a,a0		; (and ym_seen)
	move.w	#1024/4-1,d0
.r:	clr.l	(a0)+
	dbra	d0,.r
	lea	ym_seen+$30,a0		; only stored: FM $30-$b7 of no channel (reg & 3 = 0, 3), $b8-$ff
	move.w	#$30,d0
.o:	moveq	#3,d1
	and.w	d0,d1
	beq.s	.o1
	cmp.w	#3,d1
	beq.s	.o1
	cmp.w	#$b8,d0
	blo.s	.o2
.o1:	move.b	#$40,(a0)
	move.b	#$40,256(a0)
.o2:	addq.l	#1,a0
	addq.w	#1,d0
	cmp.w	#$100,d0
	blo.s	.o
	lea	ym_seen,a0
	lea	ym_seen_t(pc),a1
.t:	moveq	#0,d0			; (register.w, count, class)
	move.w	(a1)+,d0
	bmi.s	.td
	move.b	(a1)+,d1
	move.b	(a1)+,d2
.t1:	move.b	d2,(a0,d0.l)
	addq.l	#1,d0
	subq.b	#1,d1
	bne.s	.t1
	bra.s	.t
.td:
	lea	ym_xsent,a0		; (nothing sent yet)
	move.w	#512-1,d0
.s:	move.l	#-1,(a0)+
	dbra	d0,.s
	lea	ym_keys,a0
	moveq	#16+16-1,d0		; keys, FM channels
.k:	clr.b	(a0)+
	dbra	d0,.k
	lea	ym_ch,a0
	move.w	#7*CH_SIZE/4-1,d0
.c:	clr.l	(a0)+
	dbra	d0,.c
	lea	ym_chk,a0
	moveq	#7-1,d0
.ck:	move.l	#$7fffffff,(a0)+
	dbra	d0,.ck
	lea	ym_ch,a0		; the rings' sizes, the chunks' headers
	moveq	#0,d0
.ch:	move.w	#YM_RING_A-1,CH_RMASK(a0)
	cmp.w	#6,d0
	bne.s	.ch1
	move.w	#YM_RING_B-1,CH_RMASK(a0)
.ch1:	move.l	d0,d1
	lsl.l	#8,d1
	or.l	#$040000,d1
	move.l	d1,CH_HDR(a0)
	lea	CH_SIZE(a0),a0
	addq.l	#1,d0
	cmp.w	#7,d0
	blo.s	.ch
	lea	ym_pad,a0
	move.w	#255*3-1,d0
.p:	move.b	#YM_PAD,(a0)+
	dbra	d0,.p
	clr.l	ym_stepb
	clr.b	ym_flags6
	clr.b	ym_tflags
	clr.b	ym_tstart
	clr.b	ym_tstop
	clr.b	ym_r27
	clr.l	ym_base
	clr.w	ym_stamp
	clr.w	ym_nmsg
	clr.w	ym_nhdr
	clr.w	ym_nitem
	move.l	#ym_items,ym_iptr
	clr.w	ym_ntb
	clr.l	ym_nwords
	clr.l	ym_dchunk
	move.w	#-1,ym_dch
	movem.l	(sp)+,d0-d2/a0-a1
	rts

; the registers' classes (ym_seen): $40 only stored, $80 never skipped (an action at each write)
ym_seen_t:
	dc.w	$006
	dc.b	1,$40			; A: SSG noise; $0b-$0f
	dc.w	$00b
	dc.b	5,$40
	dc.w	$010			; ADPCM-B: start / reset; addresses (used at the start), $16-$18
	dc.b	1,$80
	dc.w	$012
	dc.b	7,$40
	dc.w	$019			; delta-N (the end checked then)
	dc.b	2,$80
	dc.w	$01c			; flags, $1d-$26 (the timers' values: read by src/snd.i)
	dc.b	11,$40
	dc.w	$027			; the timers' flags, start, stop
	dc.b	1,$80
	dc.w	$029
	dc.b	7,$40
	dc.w	$0a1			; the F-numbers with their latch
	dc.b	2,$80
	dc.w	$100			; B: ADPCM-A starts; $02-$07, $0e-$2f (addresses: used at the start)
	dc.b	1,$80
	dc.w	$102
	dc.b	6,$40
	dc.w	$10e
	dc.b	34,$40
	dc.w	$1a1
	dc.b	2,$80
	dc.w	-1
	even
ym_ring_base:	dc.l	YM_RING0,YM_RING1,YM_RING2,YM_RING3,YM_RING4,YM_RING5,YM_RING6

; tables of make_ym.py (YMTAB.BIN): longs ATTK[64], DECK[64], ADA_G[96], SSG_G[32], ADB_G[256],
; bytes DT[4][32], FKT[16]
YMT_ATTK	equ	0
YMT_DECK	equ	64*4
YMT_ADAG	equ	128*4
YMT_SSG		equ	224*4
YMT_ADBG	equ	256*4
YMT_DT		equ	512*4
YMT_FKT		equ	512*4+128
	section	data
ym_tables:	incbin	"YMTAB.BIN"
	even

	section	bss
ym_regs_a:	ds.b	256		; (= ym_shadow_a for the driver: port 5)
ym_regs_b:	ds.b	256
ym_seen:	ds.b	512		; registers written once (A, B: just after ym_regs_a, b)
ym_shadow_a	equ	ym_regs_a
ym_xsent:	ds.l	256
ym_ysent:	ds.l	256
ym_keys:	ds.b	16
ym_fm:		ds.b	16		; 4 x fnum.w, block.b, latch.b
ym_ch:		ds.b	7*CH_SIZE
ym_chk:		ds.l	7		; per channel: no end before this block (ym_check_end)
ym_tail:	ds.b	7*4		; each channel's partial last word (3 bytes)
ym_pad:		ds.b	255*3
ym_tbuf:	ds.b	3*YM_TB_MAX
	even
ym_ntb:		ds.w	1
ym_stepb:	ds.l	1
ym_flags6:	ds.b	1
ym_tflags:	ds.b	1		; the timers' flags (port 4: bit 0 A, bit 1 B), src/snd.i
ym_tstart:	ds.b	1		; timers started / stopped since snd.i looked (bits 0 A, 1 B)
ym_tstop:	ds.b	1
ym_r27:		ds.b	1
	even
ym_base:	ds.l	1
ym_stamp:	ds.w	1
ym_nmsg:	ds.w	1
ym_nhdr:	ds.w	1
ym_nitem:	ds.w	1
ym_dch:		ds.w	1
ym_dchunk:	ds.l	1
ym_nwords:	ds.l	1
ym_fhead:	ds.l	1		; the frame: header, length
ym_flen:	ds.l	1
ym_vrom:	ds.l	1		; the samples (SNDV.DAT's data)
ym_vmap:	ds.l	1		; its table: a long per 1 KB page of the V ROM
ym_vhead:	ds.l	2		; (ym_vrom_load: its header)
ym_msgs:	ds.b	12*YM_MSG_MAX
ym_mout:	ds.l	2*YM_MSG_MAX+YM_MSG_MAX
ym_hdr:		ds.l	YM_HDR_MAX
ym_items:	ds.b	12*YM_ITEM_MAX
ym_items_end:
ym_iptr:	ds.l	1
	section	text
