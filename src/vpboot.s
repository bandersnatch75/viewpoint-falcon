; vpboot.s - VP.PRG: starts the version of the game made for this machine (docs/decisions.md,
; 2026-11-30): VP6.PRG (6 planes: 61 colours per stage, the debris of the objects) on an
; accelerated machine - a 68040 / 68060 (cookie _CPU), a TT (cookie _MCH), or fast RAM (Mxalloc
; mode 1: a block of 1 MB or more: CT2, Centurbo 2...) -; else VP4.PRG (4 planes: 15 colours per
; stage), the stock Falcon's.  Its command line is passed on.  The player may run either one
; himself.  Each finds its data files (DATA\, DATA\P4\) or runs INSTALL.PRG to make them.
; First the screen of the machine (hardware.i: machine, processor, TOS, monitor, memories, the
; game chosen; a machine that does not fit: what it needs, a key, back to the desktop).

	move.l	4(sp),a5		; basepage: keep this program, give the rest back
	lea	stack_top,sp
	move.l	$0c(a5),d0
	add.l	$14(a5),d0
	add.l	$1c(a5),d0
	add.l	#$100,d0
	move.l	d0,-(sp)
	move.l	a5,-(sp)
	clr.w	-(sp)
	move.w	#$4a,-(sp)		; Mshrink
	trap	#1
	lea	12(sp),sp
MACH_USER	equ	1		; machcheck.i, in user mode: an ST / STE gets a TOS message and the
MACH_TARGETS	equ	12		;  desktop again (the screen of the machine below needs a Falcon or a
MACH_MSG	equ	1		;  TT). Up to here, 68000 code only
	include	"machcheck.i"
	pea	cookies			; Supexec: _CPU, _MCH
	move.w	#38,-(sp)
	trap	#14
	addq.l	#6,sp
	lea	name6,a4
	cmp.l	#40,cpu			; 68040, 68060
	bge.s	.run
	cmp.w	#2,mch			; (_MCH: its high word 2: a TT)
	beq.s	.run
	move.w	#1,-(sp)		; Mxalloc(-1, 1): the largest block of fast RAM
	move.l	#-1,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	cmp.l	#$100000,d0
	bge.s	.run
	lea	name4,a4
.run:	lea	name6,a0		; the screen of the machine (it shows the game chosen)
	cmp.l	a0,a4
	seq	d0
	and.w	#1,d0
	move.w	d0,mt_game
	bsr	cfg_read
	pea	hardware		; (Supexec)
	move.w	#38,-(sp)
	trap	#14
	addq.l	#6,sp
	tst.w	hw_ok
	bne.s	.go
	moveq	#1,d0			; (it does not fit: the screen said why)
	bra.s	.quit
.go:	bsr	cfg_write
	lea	$80(a5),a3		; the command line: ours, or "5" / "6" (the rate chosen, vp.s: pre_video)
	tst.w	mt_hz_line
	beq.s	.cl
	lea	cmd_50,a3
	tst.w	mt_60
	beq.s	.cl
	lea	cmd_60,a3
.cl:	clr.l	-(sp)			; Pexec(0, the game, the command line, our environment)
	move.l	a3,-(sp)
	move.l	a4,-(sp)
	clr.w	-(sp)
	move.w	#$4b,-(sp)
	trap	#1
	lea	16(sp),sp
	tst.l	d0
	bpl.s	.quit
	pea	msg_missing		; not there: say which
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	move.l	a4,-(sp)
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	pea	msg_key
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	move.w	#7,-(sp)		; Crawcin
	trap	#1
	addq.l	#2,sp
	moveq	#1,d0
.quit:	move.w	d0,-(sp)		; Pterm
	move.w	#$4c,-(sp)
	trap	#1

; VP.CFG: one character, "5" or "6" (RGB / TV at 50 or 60 Hz) -> mt_60, cfg_60.  Without the file:
; the desktop's rate (a Falcon on RGB / TV, VsetMode(-1) without the PAL bit: NTSC, 60 Hz; tester,
; 2026-12-18: an NTSC desktop must not be switched back to 50 Hz)
cfg_read:
	cmp.w	#3,mch			; (_MCH: its high word 3: a Falcon)
	bne.s	.f
	move.w	#89,-(sp)		; mon_type: 2 = VGA
	trap	#14
	addq.l	#2,sp
	cmp.w	#2,d0
	beq.s	.f
	move.w	#-1,-(sp)		; VsetMode(-1)
	move.w	#88,-(sp)
	trap	#14
	addq.l	#4,sp
	btst	#5,d0			; (PAL)
	bne.s	.f
	move.w	#1,mt_60
	move.w	#1,cfg_60
.f:
	clr.w	-(sp)			; Fopen
	pea	cfg_name
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bmi.s	.x
	move.w	d0,d7
	pea	cfg_char		; Fread
	move.l	#1,-(sp)
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	bsr.s	cfg_close
	moveq	#0,d0
	cmp.b	#'5',cfg_char
	beq.s	.c
	moveq	#1,d0
	cmp.b	#'6',cfg_char
	bne.s	.x
.c:	move.w	d0,mt_60
	move.w	d0,cfg_60
.x:	rts
cfg_close:
	move.w	d7,-(sp)		; Fclose
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	rts

; written when the choice has changed (a protected disk: no matter)
cfg_write:
	move.w	mt_60,d0
	cmp.w	cfg_60,d0
	beq.s	.x
	add.b	#'5',d0
	move.b	d0,cfg_char
	clr.w	-(sp)			; Fcreate
	pea	cfg_name
	move.w	#$3c,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bmi.s	.x
	move.w	d0,d7
	pea	cfg_char		; Fwrite
	move.l	#1,-(sp)
	move.w	d7,-(sp)
	move.w	#$40,-(sp)
	trap	#1
	lea	12(sp),sp
	bsr.s	cfg_close
.x:	rts

; (supervisor) the screen of the machine -> hw_ok (0: it does not fit)
hardware:
	bsr	screen_hardware
	sne	d0
	ext.w	d0
	move.w	d0,hw_ok
	rts

	include	"hardware.i"

; (supervisor) the cookie jar: cpu, mch
cookies:
	move.l	$5a0.w,d0
	beq.s	.x
	move.l	d0,a0
.l:	move.l	(a0)+,d0
	beq.s	.x
	move.l	(a0)+,d1
	cmp.l	#'_CPU',d0
	bne.s	.m
	move.l	d1,cpu
.m:	cmp.l	#'_MCH',d0
	bne.s	.l
	move.l	d1,mch
	bra.s	.l
.x:	rts

	section	data
cpu:		dc.l	30		; (no cookie: a 68000-68030)
mch:		dc.l	0
hw_ok:		dc.w	0
mach_msg:	dc.b	"Viewpoint needs an Atari Falcon030",13,10,"or a TT030.",13,10,0
name6:		dc.b	"VP6.PRG",0
name4:		dc.b	"VP4.PRG",0
cfg_name:	dc.b	"VP.CFG",0
cmd_50:		dc.b	1,"5",13,0
cmd_60:		dc.b	1,"6",13,0
msg_missing:	dc.b	27,"EVP.PRG starts VP4.PRG (stock Falcon) or",13,10
		dc.b	"VP6.PRG (accelerated); not found:",13,10,0
msg_key:	dc.b	13,10,"Press a key.",13,10,0
	even

	section	bss
cfg_60:		ds.w	1		; the choice in VP.CFG
cfg_char:	ds.w	1
		ds.b	1024
stack_top:
