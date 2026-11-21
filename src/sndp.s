; sndp.s - the real-time sound path (src/snd.i -DSND_REPLAY) on a capture of the original: the
; YM2610 writes of SNDP.IN (made by tools-py/test_ym.py --replay: time.l in 1/256 samples, port.b,
; register.b, value.b, 0.b) are replayed at their time, frame by frame at each VBL, for SNDP_SECONDS;
; scripts/sound.sh records the result, to compare with MAME's recording of the same capture.

	include	"falcon.i"

	ifnd	SNDP_SECONDS
SNDP_SECONDS	equ	82
	endc

main:
	move.w	#3,-(sp)		; Mxalloc(1 MB): the capture
	move.l	#1024*1024,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	move.l	d0,a3
	clr.w	-(sp)			; Fopen(SNDP.IN)
	pea	in_name(pc)
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.w	d0
	bmi.s	.x
	move.w	d0,d7
	move.l	a3,-(sp)
	move.l	#1024*1024,-(sp)
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	move.l	a3,snd_rp
	add.l	d0,a3
	move.l	a3,snd_rp_end
	move.w	d7,-(sp)
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	bsr	snd_init
	move.w	#SNDP_SECONDS*50-1,d7
.w:	move.w	#37,-(sp)		; Vsync
	trap	#14
	addq.l	#2,sp
	dbra	d7,.w
	bsr	snd_exit
	ifd	SND_LOG
	clr.w	-(sp)			; Fcreate(SNDLOG.OUT): lead.w, blocks.w per frame
	pea	log_name(pc)
	move.w	#$3c,-(sp)
	trap	#1
	addq.l	#8,sp
	move.w	d0,d7
	pea	snd_log
	move.l	snd_log_p,d0
	sub.l	#snd_log,d0
	move.l	d0,-(sp)
	move.w	d7,-(sp)
	move.w	#$40,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d7,-(sp)
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	endc
.x:	rts
log_name:	dc.b	"SNDLOG.OUT",0
	even

in_name:	dc.b	"SNDP.IN",0
	even

	include	"snd.i"
