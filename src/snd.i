; snd.i - the sound of Viewpoint on the Falcon: the original Z80 driver ported to the 68030
; (snddrv.i) writes the YM2610's registers; ymhost.i turns them into values for the DSP, which
; synthesises the chip (build/ym.a56, 24 585 Hz). All in the VBL interrupt (snd_vbl): one frame of
; sound per VBL, its length taken from the DSP (the samples it has played), the events at their
; time in the frame:
; - the commands of the game (snd_cmd: the bytes the 68000 sent to the Z80), at the frame's start;
; - the YM2610's timers A and B (the driver's two interrupts: effects, music tempo), at their exact
;   sample (periods from the registers $24-$26, flags reset by $27).
; -DSND_REPLAY: no driver; the writes of a capture (SNDP.IN: time in 1/256 samples, port, register,
; value) are replayed at their time (src/sndp.s, the real-time path against MAME's recording).
; Falcon only (the TT has no DSP: no sound).

	include	"ym_dsp.i"
	include	"loader_dsp.i"
	if	DSP_YM_END_P>DSP_LOADER_LD_START
	fail	"ym.a56 reaches the loader (loader.a56, LD)"
	endif

SND_HOST_ISR	equ	$ffffa202
SND_HOST_DATA	equ	$ffffa204

; HI_SETTLE: after a write to the host port or a read of it, before its flags are tested again. A
; 68040 / 68060 (CT60) can read the ISR again before the DSP's host interface has taken the access
; (its flags change in DSP cycles): TXDE or RXDF still set from before, a word written over the one
; not yet taken, or one read twice; the protocol lost its step and the game froze (tester, 90 MHz;
; never with the DSP at 50 MHz). There: the write finished on the bus (nop), then two reads of the
; ISR, each a Falcon bus cycle, before the flags count.  The 68030 needs none: not done.
HI_SETTLE	macro
	tst.b	snd_hi_wait
	beq.s	.hs\@
	nop
	tst.b	SND_HOST_ISR.w
	tst.b	SND_HOST_ISR.w
.hs\@:
	endm
SND_LEAD	equ	1500		; samples ahead of the DAC (61 ms: its ring of 1024 full before a VBL)
SND_NOMINAL	equ	491		; samples per 50 Hz VBL (the report is one VBL old)
SND_CMD_MAX	equ	64
SND_K_A		equ	29003		; timer A: (1024 - TA) x 144 / 8 MHz in 1/256 samples (x 256: 8.8)
SND_K_B		equ	464041		; timer B: (256 - TB) x 16 x 144 / 8 MHz (8.8)

	section	text

; the sound started: DSP program, matrix, V ROM, driver; -> snd_on (0: no sound)
snd_init:
	movem.l	d0-d7/a0-a6,-(sp)
	clr.w	snd_on
	tst.w	machine_tt
	bne	.x
	move.w	#3,-(sp)		; (the largest free block, for the message below)
	move.l	#-1,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	move.l	d0,d6
	lea	snd_vrom_name(pc),a0	; the samples (SNDV.DAT, 2.9 MB, any RAM)
	bsr	ym_vrom_load
	tst.l	d0
	beq.s	.vr
	bmi	.x			; (missing: no sound)
	lea	snd_msg_kb,a0		; no room: no sound, and why (shown on exit: a real Falcon
	add.l	#1023,d0		;  with its TOS and drivers may have less ST-RAM free than
	moveq	#10,d1			;  Hatari, seen 2026-11-28: sound only with the CT60's FastRAM)
	lsr.l	d1,d0
	bsr	utoa
	lea	snd_msg_mid(pc),a1
.m1:	move.b	(a1)+,(a0)+
	bne.s	.m1
	subq.l	#1,a0
	move.l	d6,d0
	lsr.l	d1,d0
	bsr	utoa
	lea	snd_msg_end(pc),a1
.m:	move.b	(a1)+,(a0)+
	bne.s	.m
	tst.l	exit_msg
	bne	.x
	move.l	#snd_msg,exit_msg
	move.w	#1,exit_wait
	bra	.x
.vr:
	ifnd	SND_REPLAY
	lea	snd_m1_name(pc),a0	; the driver's Z80 image (M1 ROM)
	lea	snd_rom,a1
	bsr	lzb_load
	bmi	.x
	lea	snd_q_name(pc),a0	; the 68000's table of the codes
	lea	snd_qblob,a1
	move.l	a1,snd_qtab
	clr.w	-(sp)
	move.l	a0,-(sp)
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.w	d0
	bmi	.x
	move.w	d0,d7
	pea	snd_qblob
	move.l	#SNDQ_SIZE,-(sp)
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d7,-(sp)
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	endc
	lea	snd_matrix,a0		; the matrix saved (given back by snd_exit), set before the
	move.w	$ffff8930.w,(a0)+	;  DSP starts: it locks onto the serial port's frames
	move.w	$ffff8932.w,(a0)+
	move.w	$ffff8934.w,(a0)+
	move.w	$ffff8936.w,(a0)+
	move.w	$ffff8938.w,(a0)+
	move.w	$ffff893a.w,(a0)+
	move.w	$ffff8920.w,(a0)+
	move.w	#$0091,$ffff8930.w	; source: the DSP's transmitter, 25 MHz, no handshake
	move.w	#$2000,$ffff8932.w	; destination: the DAC <- the DSP
	move.b	#3,$ffff8935.w		; 25.175 MHz / 256 / 4 = 24 585 Hz
	move.b	#2,$ffff8937.w
	clr.w	$ffff8920.w
	clr.b	$ffff8939.w
	clr.w	$ffff893a.w
	clr.w	-(sp)			; Dsp_ExecBoot(loader, 512 words): DSP reset, then the loader
	move.l	#512,-(sp)		;  (Dsp_ExecProg assumes the TOS loader in the DSP: it hung or
	pea	snd_dsp_loader		;  crashed at the restart, our program still running there;
	move.w	#110,-(sp)		;  padded to 512 words: the 56001's boot reads 512, the TOS
	trap	#14			;  4.04 does not pad)
	lea	12(sp),sp
	cmp.w	#40,cpu_type		; (HI_SETTLE: a 68040 / 68060)
	shs	snd_hi_wait
	and.b	#$fc,$ffffa200.w	; (no interrupt of the host port on the 68030's side: a handler
	lea	snd_dsp_code,a0		;  of the TOS would read the DSP's answers)
	move.w	#DSP_YM_WORDS-1,d1	; Dsp_ExecProg's binary as it is, through the loader, then
.ld:	moveq	#0,d0			;  type 3 (end: P:0)
	move.b	(a0)+,d0
	lsl.l	#8,d0
	move.b	(a0)+,d0
	lsl.l	#8,d0
	move.b	(a0)+,d0
	bsr	snd_dsp_put
	dbra	d1,.ld
	moveq	#3,d0
	bsr	snd_dsp_put
	bsr	ym_host_init
	clr.l	snd_sent
	clr.l	snd_played
	clr.w	snd_reported
	clr.w	snd_q_rd
	clr.w	snd_q_wr
	clr.b	snd_trun
	clr.w	snd_busy
	ifd	SND_LOG
	move.l	#snd_log,snd_log_p
	endc
	ifd	SND_REPLAY
	clr.l	snd_t256
	else
	bsr	snd_req_init
	bsr	snd_drv_reset		; (ym_host_init cleared the registers' shadow)
	endc
	move.w	#1,snd_on
	move.w	sr,-(sp)
	or.w	#$0700,sr
	move.l	$70.w,snd_vbl_old
	move.l	#snd_vbl,$70.w
	move.w	(sp)+,sr
.x:	movem.l	(sp)+,d0-d7/a0-a6
	rts

; d0.l: one word for the DSP's loader (waits for the host port)
snd_dsp_put:
	btst	#1,SND_HOST_ISR.w
	beq.s	snd_dsp_put
	move.l	d0,SND_HOST_DATA.w
	HI_SETTLE
	rts

; the sound stopped: the VBL and the matrix given back, the DAC silent
snd_exit:
	tst.w	snd_on
	beq.s	.x
	move.w	sr,-(sp)
	or.w	#$0700,sr
	move.l	snd_vbl_old,$70.w
	move.w	(sp)+,sr
	clr.w	snd_on
	lea	snd_matrix,a0
	move.w	(a0)+,$ffff8930.w
	move.w	(a0)+,$ffff8932.w
	move.w	(a0)+,$ffff8934.w
	move.w	(a0)+,$ffff8936.w
	move.w	(a0)+,$ffff8938.w
	move.w	(a0)+,$ffff893a.w
	move.w	(a0)+,$ffff8920.w
.x:	rts

; d0.b: a command byte of the game (what the 68000 wrote to $320000), played at the next VBL
snd_cmd:
	movem.l	d1/a0,-(sp)
	move.w	snd_q_wr,d1
	lea	snd_q,a0
	move.b	d0,(a0,d1.w)
	addq.w	#1,d1
	and.w	#SND_CMD_MAX-1,d1
	cmp.w	snd_q_rd,d1		; (full: the byte lost)
	beq.s	.x
	move.w	d1,snd_q_wr
.x:	movem.l	(sp)+,d1/a0
	rts

snd_vbl:
	tst.w	snd_busy		; (a frame longer than a VBL: not twice at once)
	bne.s	.x
	move.w	#1,snd_busy
	movem.l	d0-d7/a0-a6,-(sp)
	ifd	PERF			; (the sound's time in the measure window)
	move.l	$4BA.w,perf_smark
	endc
	bsr	snd_frame
	ifd	PERF
	cmp.w	#PERF,stage_tick
	blo.s	.np
	cmp.w	#PERF+PERF_LEN,stage_tick
	bhs.s	.np
	move.l	$4BA.w,d0
	sub.l	perf_smark,d0
	add.l	d0,perf_snd
	addq.l	#1,perf_svbl
.np:
	endc
	movem.l	(sp)+,d0-d7/a0-a6
	clr.w	snd_busy
.x:	move.l	snd_vbl_old,-(sp)
	rts

; --- one frame of sound -----------------------------------------------------------------------------
snd_frame:
	; its length: the samples the DSP has played (its last report, one VBL old)
	moveq	#31,d7			; (no report yet: 31 blocks)
	btst	#0,SND_HOST_ISR.w
	beq.s	.nr
	move.l	SND_HOST_DATA.w,d0
	HI_SETTLE
	move.w	#1,snd_reported
	add.l	#SND_NOMINAL,d0
	move.l	d0,snd_played
.nr:	tst.w	snd_reported
	beq.s	.n
	move.l	snd_sent,d0		; lead = sent - played (24 bits)
	sub.l	snd_played,d0
	lsl.l	#8,d0
	asr.l	#8,d0
	move.l	#SND_LEAD+SND_NOMINAL+8,d7	; blocks = (LEAD + NOMINAL - lead) / 16, 8 to 48
	sub.l	d0,d7
	asr.l	#4,d7
	cmp.l	#8,d7
	bge.s	.b1
	moveq	#8,d7
.b1:	cmp.l	#48,d7
	ble.s	.n
	moveq	#48,d7
.n:	move.w	d7,snd_nb
	ifd	SND_LOG			; (tests: the lead and the blocks of each frame)
	move.l	snd_log_p,a0
	cmp.l	#snd_log+4*SND_LOG,a0
	bhs.s	.lg
	move.l	snd_sent,d1
	sub.l	snd_played,d1
	move.w	d1,(a0)+
	move.w	d7,(a0)+
	move.l	a0,snd_log_p
.lg:
	endc
	moveq	#0,d6			; the frame's length in 1/256 samples: blocks x 16 x 256
	move.w	d7,d6
	lsl.l	#8,d6
	lsl.l	#4,d6
	move.l	d6,snd_flen
	ifd	SND_REPLAY
	bsr	snd_replay
	else
	; the game's commands, at the start
	clr.w	ym_stamp
	move.w	snd_q_rd,d1
.q:	cmp.w	snd_q_wr,d1
	beq.s	.qd
	lea	snd_q,a0
	move.b	(a0,d1.w),d0
	addq.w	#1,d1
	and.w	#SND_CMD_MAX-1,d1
	move.w	d1,snd_q_rd
	bsr	snd_drv_nmi
	move.w	snd_q_rd,d1
	bra.s	.q
.qd:	bsr	snd_drv_main
	bsr	snd_timers
	endc
	ifd	PERF			; (the driver and its timers up to here)
	move.l	$4BA.w,d0
	sub.l	perf_smark,d0
	cmp.w	#PERF,stage_tick
	blo.s	.nd
	add.l	d0,perf_sdrv
.nd:
	endc
	move.w	snd_nb,d0
	moveq	#0,d1
	bsr	ym_frame
	ifd	PERF
	move.l	$4BA.w,-(sp)
	endc
	bsr	snd_send
	ifd	PERF
	move.l	$4BA.w,d0
	sub.l	(sp)+,d0
	cmp.w	#PERF,stage_tick
	blo.s	.np
	add.l	d0,perf_send
.np:
	endc
	moveq	#0,d0
	move.w	snd_nb,d0
	lsl.l	#4,d0
	add.l	d0,snd_sent
	rts

	ifnd	SND_REPLAY
; the timers' events of the frame, in order: the driver's interrupt while a flag is up
snd_timers:
	bsr	snd_tupdate		; (started by the commands)
.ev:	move.l	#$7fffffff,d2		; the next event: min of the running timers
	btst	#0,snd_trun
	beq.s	.e1
	move.l	snd_ta,d2
.e1:	btst	#1,snd_trun
	beq.s	.e2
	cmp.l	snd_tb,d2
	ble.s	.e2
	move.l	snd_tb,d2
.e2:	cmp.l	snd_flen,d2
	bge	.done
	move.l	d2,d0			; its block in the frame
	lsr.l	#8,d0
	lsr.l	#4,d0
	move.w	d0,ym_stamp
	btst	#0,snd_trun
	beq.s	.f1
	cmp.l	snd_ta,d2
	bne.s	.f1
	bset	#0,ym_tflags
	bsr	snd_period_a
	add.l	d1,snd_ta
.f1:	btst	#1,snd_trun
	beq.s	.f2
	cmp.l	snd_tb,d2
	bne.s	.f2
	bset	#1,ym_tflags
	bsr	snd_period_b
	add.l	d1,snd_tb
.f2:	moveq	#4-1,d7			; the interrupt while a flag is up (4 at most)
.irq:	move.b	ym_tflags,d0
	and.b	#3,d0
	beq	.ev
	bsr	ym_port6
	move.b	d0,d1
	move.b	ym_tflags,d0
	and.b	#3,d0
	bsr	snd_drv_irq
	bsr	snd_drv_main
	bsr	snd_tupdate
	dbra	d7,.irq
	clr.b	ym_tflags
	bra	.ev
.done:	move.l	snd_flen,d0		; times from the next frame's start
	sub.l	d0,snd_ta
	sub.l	d0,snd_tb
	rts
; timers started (from now: the current block) or stopped by the driver's last writes of $27
snd_tupdate:
	move.b	ym_tstop,d0
	beq.s	.s
	not.b	d0
	and.b	d0,snd_trun
	clr.b	ym_tstop
.s:	moveq	#0,d2			; now, 1/256 samples from the frame's start
	move.w	ym_stamp,d2
	lsl.l	#8,d2
	lsl.l	#4,d2
	btst	#0,ym_tstart
	beq.s	.b
	bsr	snd_period_a
	add.l	d2,d1
	move.l	d1,snd_ta
	bset	#0,snd_trun
.b:	btst	#1,ym_tstart
	beq.s	.x
	bsr	snd_period_b
	add.l	d2,d1
	move.l	d1,snd_tb
	bset	#1,snd_trun
.x:	clr.b	ym_tstart
	rts
; -> d1.l: timer A's period in 1/256 samples ((1024 - TA) x 144 / 8 MHz)
snd_period_a:
	moveq	#0,d1
	move.b	ym_regs_a+$24,d1
	lsl.w	#2,d1
	moveq	#3,d0
	and.b	ym_regs_a+$25,d0
	or.w	d0,d1
	neg.w	d1
	add.w	#1024,d1
	mulu.l	#SND_K_A,d1
	lsr.l	#8,d1
	rts
; -> d1.l: timer B's period ((256 - TB) x 16 x 144 / 8 MHz)
snd_period_b:
	moveq	#0,d1
	move.b	ym_regs_a+$26,d1
	neg.w	d1
	add.w	#256,d1
	mulu.l	#SND_K_B,d1
	lsr.l	#8,d1
	rts
	endc

	ifd	SND_REPLAY
; the capture's writes of the frame (snd_rp: time.l in 1/256 samples, port.b, reg.b, value.b, 0)
snd_replay:
	move.l	snd_rp,a0
	move.l	snd_t256,d6		; the frame: [t, t + length)
	move.l	d6,d5
	add.l	snd_flen,d5
.l:	cmp.l	snd_rp_end,a0
	bhs.s	.x
	move.l	(a0),d0
	cmp.l	d5,d0
	bhs.s	.x
	sub.l	d6,d0
	bpl.s	.t
	moveq	#0,d0
.t:	lsr.l	#8,d0
	lsr.l	#4,d0
	move.w	d0,ym_stamp
	moveq	#0,d0
	move.b	5(a0),d0
	moveq	#0,d1
	move.b	6(a0),d1
	tst.b	4(a0)
	bne.s	.b
	bsr	ym_wa
	bra.s	.n
.b:	bsr	ym_wb
.n:	addq.l	#8,a0
	bra.s	.l
.x:	move.l	a0,snd_rp
	move.l	d5,snd_t256
	rts
	endc

; the frame to the DSP: header, length, its items (the ADPCM data from the V ROM)
snd_send:
	lea	SND_HOST_ISR.w,a1
	move.l	ym_fhead,d0
	bsr.s	.put
	move.l	ym_flen,d0
	bsr.s	.put
	lea	ym_items,a3
	move.w	ym_nitem,d3
	bra.s	.id
.it:	move.l	(a3)+,d0		; kind
	move.l	(a3)+,a0		; address
	move.l	(a3)+,d1		; words
	tst.l	d0
	bne.s	.b3d
	bra.s	.ld
.l:	move.l	(a0)+,d0
	bsr.s	.put
.ld:	subq.l	#1,d1
	bpl.s	.l
	bra.s	.id
.b3:	btst	#1,(a1)			; 3 bytes: the last one sends the word
	beq.s	.b3
	move.b	(a0)+,SND_HOST_DATA+1.w
	move.b	(a0)+,SND_HOST_DATA+2.w
	move.b	(a0)+,SND_HOST_DATA+3.w
	HI_SETTLE
.b3d:	subq.l	#1,d1
	bpl.s	.b3
.id:	dbra	d3,.it
	bra	ym_frame_done
.put:	btst	#1,(a1)
	beq.s	.put
	move.l	d0,SND_HOST_DATA.w
	HI_SETTLE
	rts

snd_vrom_name:	dc.b	"DATA",92,"SNDV.DAT",0
snd_msg_mid:	dc.b	" KB needed,",13,10,"largest free block ",0
snd_msg_end:	dc.b	" KB).",13,10,0
	even
	section	data
snd_msg:	dc.b	13,10,"Viewpoint: no sound, not enough memory",13,10	; (lines of 40 characters at most:
		dc.b	"for DATA",92,"SNDV.DAT ("	;  the desktop in 40 columns)
snd_msg_kb:	ds.b	64
	even
	section	text
snd_m1_name:	dc.b	"DATA",92,"SNDM1.DAT",0
snd_q_name:	dc.b	"DATA",92,"SNDQ.DAT",0
	even

	section	data
snd_dsp_loader:	incbin	"loader.boot"
	dcb.b	(512-DSP_LOADER_BOOT_WORDS)*3,0
snd_dsp_code:	incbin	"ym.dsp"
	even

	section	bss
snd_on:		ds.w	1
snd_busy:	ds.w	1
snd_hi_wait:	ds.b	1		; HI_SETTLE: a 68040 / 68060
	even
snd_reported:	ds.w	1
snd_nb:		ds.w	1
snd_q_rd:	ds.w	1
snd_q_wr:	ds.w	1
snd_trun:	ds.b	1		; timers started (bit 0 A, bit 1 B)
	even
snd_sent:	ds.l	1		; samples sent (24 bits)
snd_played:	ds.l	1
snd_flen:	ds.l	1
snd_ta:		ds.l	1		; next timer events, 1/256 samples from the frame's start
snd_tb:		ds.l	1
snd_vbl_old:	ds.l	1
snd_matrix:	ds.w	7
snd_q:		ds.b	SND_CMD_MAX
	ifnd	SND_REPLAY
SNDQ_SIZE	equ	$24+512
snd_qblob:	ds.b	SNDQ_SIZE
	even
	endc
	ifd	SND_LOG
snd_log_p:	ds.l	1
snd_log:	ds.l	SND_LOG
	endc
	ifd	SND_REPLAY
snd_t256:	ds.l	1
snd_rp:		ds.l	1
snd_rp_end:	ds.l	1
	endc
	section	text

	include	"ymhost.i"
	ifnd	SND_REPLAY
	include	"sndq.i"
	include	"snddrv.i"
	endc
