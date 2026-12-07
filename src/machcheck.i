; machcheck.i - target machine check at startup (atari-port-kit, 2026-12)
;
; Included INLINE by falcon.i in `start`, just after Mshrink and Super(0) (old_ssp saved), before
; any other call and before the Line-A that hides the mouse: on a machine that is not a target,
; it goes back to user mode, prints a TOS text message, waits for a key and quits (Pterm0). On a
; target, it falls through.
; TOS 1.62 (STE, Hatari, 2026-12-06): after Mshrink, a Line-A $a00a / $a009 (mouse hidden, shown)
; or Cconws / Cnecin called in supervisor mode end in a double bus error in the desktop after
; Pterm. Hence: no Line-A before the check, the message in user mode.
;
; 68000 ONLY, up to the end of the check: the program is assembled with -m68030, and a plain
; ST / STE crashes on the first 68020+ instruction (address error: `bsr` to a far label becomes
; `bsr.l`, opcode $61ff, read by the 68000 as a short branch to an odd address: Dangerous Racing
; and Velocity on an ST, 2026-12-06). So, between `start` and the end of this file: no `bsr` /
; `bra` to a far label (only local short branches), no 68020+ instruction or addressing mode,
; no word access at an odd address, no Videl / DSP / TT register.
;
; Project settings (equ before `include "falcon.i"`, or in the project's falcon.i):
;   MACH_TARGETS  machines accepted, sum of: 1 ST, 2 STE / Mega STE, 4 TT, 8 Falcon (numbers:
;                 the MACH_ names are defined here, after the program's settings); default
;                 12 = Falcon and TT (the skeleton runs on both)
;   MACH_CPU      lowest _CPU cookie accepted (40: 68040, 60: 68060 / CT60); default 0
;   MACH_MSG      if defined: the program's own message, label mach_msg (0-terminated, TOS
;                 text, lines of 38 characters at most: ST low resolution); otherwise a message
;                 built from MACH_TARGETS / MACH_CPU
;   MACH_USER     if defined: included in user mode (a launcher without falcon.i, after its
;                 Mshrink): the cookies are read in a Super(0) of its own (no old_ssp needed)
;   MACH_FORCE    -DMACH_FORCE=n (test): behave as if _MCH's high word were n (0 ST ... 3 Falcon)
;
; Cookie _MCH (high word): 0 ST, 1 STE (low word $10: Mega STE), 2 TT, 3 Falcon; other values
; (clones, emulators such as ARAnyM = 5) are refused. No cookie jar ($5a0 = 0: TOS < 1.06) =
; an ST. Cookie _CPU: 0, 10, 20, 30, 40, 60; missing on a TT / Falcon = 30.

MACH_ST		equ	1
MACH_STE	equ	2		; STE and Mega STE
MACH_TT		equ	4
MACH_FALCON	equ	8
	ifnd	MACH_TARGETS
MACH_TARGETS	equ	MACH_FALCON|MACH_TT
	endc
	ifnd	MACH_CPU
MACH_CPU	equ	0
	endc

	ifd	MACH_USER
	clr.l	-(sp)			; Super(0) (d3-d7 kept by the GEMDOS)
	move.w	#$20,-(sp)
	trap	#1
	addq.l	#6,sp
	move.l	d0,d7
	endc
	moveq	#0,d3			; d3 = _MCH high word (0: ST), d4 = low word, d5 = _CPU
	moveq	#0,d4
	moveq	#-1,d5			;  (-1: no _CPU cookie)
	move.l	$5a0.w,d0		; cookie jar (0: none)
	beq.s	.mc_got
	move.l	d0,a0
.mc_next:
	move.l	(a0)+,d0
	beq.s	.mc_got
	cmp.l	#'_MCH',d0
	bne.s	.mc_cpu
	move.w	(a0),d3
	move.w	2(a0),d4
.mc_cpu:
	cmp.l	#'_CPU',d0
	bne.s	.mc_skip
	move.l	(a0),d5
.mc_skip:
	addq.l	#4,a0
	bra.s	.mc_next
.mc_got:
	ifd	MACH_USER
	move.l	d7,-(sp)		; back to user mode
	move.w	#$20,-(sp)
	trap	#1
	addq.l	#6,sp
	endc
	ifd	MACH_FORCE
	moveq	#MACH_FORCE,d3
	moveq	#0,d4
	moveq	#-1,d5
	endc
	tst.l	d5			; no _CPU cookie: 30 on a TT / Falcon, 0 otherwise
	bpl.s	.mc_cpuok
	moveq	#0,d5
	cmp.w	#2,d3
	blo.s	.mc_cpuok
	moveq	#30,d5
.mc_cpuok:
	cmp.w	#3,d3			; d6 = this machine's bit in MACH_TARGETS (0: unknown)
	bhi.s	.mc_unknown
	moveq	#1,d6		; (1 << d3: ST 1, STE 2, TT 4, Falcon 8 = the MACH_ bits)
	lsl.b	d3,d6
	bra.s	.mc_test
.mc_unknown:
	moveq	#0,d6
.mc_test:
	and.b	#MACH_TARGETS,d6
	beq.s	.mc_refuse
	cmp.l	#MACH_CPU,d5
	bhs	.mc_end			; (target: the program goes on)

.mc_refuse:
	ifnd	MACH_USER
	move.l	old_ssp,-(sp)		; back to user mode FIRST: TOS 1.62 (STE), after the Mshrink of
	move.w	#$20,-(sp)		;  `start`, with Cconws / Cnecin called in supervisor mode: double
	trap	#1			;  bus error in the desktop after Pterm (Hatari, 2026-12-06)
	addq.l	#6,sp
	endc
	pea	.mc_cls			; clear the screen, cursor off
	move.w	#9,-(sp)		; Cconws (d3-d7 / a3-a6 kept by the GEMDOS)
	trap	#1
	addq.l	#6,sp
	ifd	MACH_MSG
	pea	mach_msg		; (the program's own message)
	else
	pea	.mc_msg
	endc
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	pea	.mc_found
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	lea	.mc_names,a0		; "Machine found: ..." (string number d0 of .mc_names)
	moveq	#0,d0
	cmp.w	#3,d3
	bhi.s	.mc_name
	move.w	d3,d0
	addq.w	#1,d0
	cmp.w	#1,d3
	bne.s	.mc_name
	cmp.w	#$10,d4			; (Mega STE)
	bne.s	.mc_name
	moveq	#6,d0
.mc_name:
	tst.w	d0
	beq.s	.mc_print
.mc_skip0:
	tst.b	(a0)+
	bne.s	.mc_skip0
	subq.w	#1,d0
	bne.s	.mc_skip0
.mc_print:
	move.l	a0,-(sp)
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	pea	.mc_key
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	move.w	#8,-(sp)		; Cnecin: wait for a key
	trap	#1
	addq.l	#2,sp
	clr.w	-(sp)			; Pterm0
	trap	#1

				; (texts here, in the text section with local labels: a global label would
				;  end the scope of start's local labels)
.mc_cls:	dc.b	27,"E",27,"f",13,10,0
.mc_found:	dc.b	13,10,"Machine found: ",0
.mc_key:	dc.b	".",13,10,13,10,"Press a key to return to the desktop.",13,10,0
.mc_names:	dc.b	"an unknown machine",0,"an Atari ST",0,"an Atari STE",0,"an Atari TT030",0
		dc.b	"an Atari Falcon030",0,"",0,"an Atari Mega STE",0
	ifnd	MACH_MSG
.mc_msg:	dc.b	"This program needs an Atari"
	ifne	MACH_TARGETS&MACH_FALCON
		dc.b	13,10,"Falcon030"
	ifne	MACH_CPU>=60
		dc.b	" with a 68060 (CT60)"
	else
	ifne	MACH_CPU>=40
		dc.b	" with a 68040 or 68060"
	endc
	endc
	endc
	ifne	MACH_TARGETS&MACH_TT
		dc.b	13,10
	ifne	MACH_TARGETS&MACH_FALCON
		dc.b	"or a "
	endc
		dc.b	"TT030"
	endc
	ifne	MACH_TARGETS&MACH_STE
		dc.b	13,10
	ifne	MACH_TARGETS&(MACH_FALCON|MACH_TT)
		dc.b	"or an "
	endc
		dc.b	"STE / Mega STE"
	endc
	ifne	MACH_TARGETS&MACH_ST
		dc.b	13,10
	ifne	MACH_TARGETS&(MACH_FALCON|MACH_TT|MACH_STE)
		dc.b	"or an "
	endc
		dc.b	"ST"
	endc
		dc.b	".",13,10,0
	endc
	even
.mc_end:
