; runall.s - runs the kit's measuring programs one after the other (test tool for a real
; machine; not used by the game). docs/hardware-tests.md (P, B).
;
; RESULTS.TXT (current folder) is emptied, then for each program present: its name, then what the
; program adds itself (its exit message: the measuring programs of vp.s and BLITBNCH.PRG), each
; run with the command line "B" (no key at its end). VPR35.PRG also writes PROF.DAT. At the end:
; a line on the screen, a key. About 25 minutes on a stock Falcon.

	move.l	4(sp),a5		; basepage: keep this program, give the rest back
	lea	stack_top,sp
	move.l	$0c(a5),d0
	add.l	$14(a5),d0
	add.l	$1c(a5),d0
	add.l	#$100,d0
	move.l	d0,-(sp)
	move.l	a5,-(sp)
	clr.w	-(sp)
	move.w	#$4a,-(sp)
	trap	#1
	lea	12(sp),sp
	pea	res_name		; RESULTS.TXT emptied
	move.w	#$41,-(sp)
	trap	#1
	addq.l	#6,sp
	lea	t_head,a0
	bsr	append
	lea	progs,a4
.p:	move.l	(a4)+,a3		; the next program
	tst.l	a3
	beq.s	.done
	clr.w	-(sp)			; Fsfirst: is it there?
	move.l	a3,-(sp)
	move.w	#$4e,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bmi.s	.p
	move.l	a3,-(sp)		; on the screen and in the file: its name
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	pea	t_eol
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	lea	t_sep,a0
	bsr	append
	move.l	a3,a0
	bsr	append
	lea	t_eol,a0
	bsr	append
	pea	env			; Pexec(0, name, "B", our environment)
	pea	cmd
	move.l	a3,-(sp)
	clr.w	-(sp)
	move.w	#$4b,-(sp)
	trap	#1
	lea	16(sp),sp
	bra.s	.p
.done:	pea	t_end
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	move.w	#1,-(sp)		; Cconin: a key
	trap	#1
	addq.l	#2,sp
	clr.w	-(sp)
	trap	#1

; append: the string a0 at the end of RESULTS.TXT.  Uses d0-d2, a0-a1.
append:
	move.l	a0,a1			; its length
.l:	tst.b	(a1)+
	bne.s	.l
	subq.l	#1,a1
	sub.l	a0,a1
	move.l	a0,-(sp)
	move.l	a1,-(sp)
	move.w	#1,-(sp)		; Fopen(name, write), else Fcreate
	pea	res_name
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bpl.s	.o
	clr.w	-(sp)
	pea	res_name
	move.w	#$3c,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bmi.s	.x
.o:	move.w	d0,d2
	move.w	#2,-(sp)		; Fseek(0, handle, end)
	move.w	d2,-(sp)
	clr.l	-(sp)
	move.w	#$42,-(sp)
	trap	#1
	lea	10(sp),sp
	move.l	(sp),d1			; Fwrite(handle, length, text)
	move.l	4(sp),a0
	move.l	a0,-(sp)
	move.l	d1,-(sp)
	move.w	d2,-(sp)
	move.w	#$40,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d2,-(sp)
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
.x:	addq.l	#8,sp
	rts

progs:	dc.l	p1,p2,p5,p7,p8,p9,p10,p11,p13,p14,p12,0
p1:	dc.b	"VPP35.PRG",0		; (the comparison first)
p2:	dc.b	"VPP35H.PRG",0
p5:	dc.b	"VPD36.PRG",0
p7:	dc.b	"VPP35NS.PRG",0
p8:	dc.b	"VPP35C.PRG",0
p9:	dc.b	"VPP20.PRG",0
p10:	dc.b	"VPP50.PRG",0
p11:	dc.b	"VPD21.PRG",0
p12:	dc.b	"SMB.PRG",0		; (last: the batch of 2026-11-29 stopped after it)
p13:	dc.b	"VPR35.PRG",0
p14:	dc.b	"BLITBNCH.PRG",0
cmd:	dc.b	1,"B",0
env:	dc.b	0,0
res_name:	dc.b	"RESULTS.TXT",0
t_head:	dc.b	"RUNALL: the kit's measures (docs/hardware-tests.md P, B)",13,10,0
t_sep:	dc.b	13,10,"== ",0
t_eol:	dc.b	13,10,0
t_end:	dc.b	13,10,"Done: RESULTS.TXT (and PROF.DAT). A key.",13,10,0
	even
	bss
	ds.b	4096
stack_top:
