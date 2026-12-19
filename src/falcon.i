; falcon.i - common system routines (include at the top of the program)
; (atari-port-kit, from Shadow of the Beast: Falcon RGB/VGA, TT, CT60)
;
; The main program defines the label `main`, called once the screen is ready
; (a6 = screen address), in supervisor mode (access to the system variables).
; When `main` returns, the video is restored, the message pointed to by `exit_msg`
; (0-terminated string) is printed if there is one (then a key is awaited if exit_wait),
; and the program quits.
;
; VGA monitor (mon_type = 2): modes are given for an RGB/TV (PAL) screen and converted
; by screen_mode (VGA, doubled lines: 200 -> 240 lines, 400 interlaced -> 480). The picture is
; centred: shown vga_margin bytes before the screen (show_screen), black margins allocated before
; and after (alloc_screen; other screens: mode_margin). In RGB, vga_margin = 0 (nothing changes).
;
; TT (cookie _MCH, machine_tt): no Videl; TT low (320x480, 256 colours, same interleaved
; planes). The program always draws in 320x200; show_screen copies the window, doubling the
; lines, into one of two TT screens (centred: TT_TOP black lines at the top). Palette: written to
; pal_shadow (palette_addr), converted at each VBL (tt_vbl) to the TT registers ($ff8400, 4 bits
; per component). VBL at ~60 Hz: vbl_60 (clock50).

	ifnd	VSETMODE_MODE
VSETMODE_MODE	equ	$24		; BPS16 (4) | PAL (32), 40 columns, RGB screen
	endc
SCR_W		equ	320
	ifnd	SCR_H
SCR_H		equ	200			; (240: rgb_lines in RGB, the whole screen in VGA and on a TT)
	endc
	ifnd	SCR_SIZE		; (size of the screen allocated here: true colour by default)
SCR_SIZE	equ	SCR_W*SCR_H*2
	endc
; Window copied (8 bits: 1 byte = 1 pixel) by fast_to_st and tt_show: WIN_X0 first
; pixel (multiple of 16), WIN_W width (multiple of 4), WIN_H lines. Default: 288 x 200 from
; x 16 (the Amiga window, black borders); full screen: -DWIN_X0=0 -DWIN_W=320.
	ifnd	WIN_X0
WIN_X0		equ	16
	endc
	ifnd	WIN_W
WIN_W		equ	288
	endc
	ifnd	WIN_H
WIN_H		equ	SCR_H
	endc
WIN_BLOCKS	equ	WIN_W/36		; 36-byte copies (movem.l of 9 registers)
WIN_REST	equ	(WIN_W-WIN_BLOCKS*36)/4	; then longwords
WIN_SKIP	equ	320-WIN_W		; bytes skipped at the end of a line

	section	text

start:
	move.l	4(sp),a5		; basepage
	lea	stack_top,sp
	move.l	a5,basepage		; (for a later Mshrink: buffers at the end of the BSS given back)

	; Mshrink: give the unused memory back to the system
	move.l	$0c(a5),d0		; TEXT size
	add.l	$14(a5),d0		; + DATA
	add.l	$1c(a5),d0		; + BSS
	add.l	#$100,d0		; + basepage
	move.l	d0,-(sp)
	move.l	a5,-(sp)
	clr.w	-(sp)
	move.w	#$4a,-(sp)
	trap	#1
	lea	12(sp),sp

	clr.l	-(sp)			; Super(0): supervisor mode
	move.w	#$20,-(sp)
	trap	#1
	addq.l	#6,sp
	move.l	d0,old_ssp
	include	"machcheck.i"		; not a target machine (ST, STE...): TOS message, key, desktop. Up
					;  to here, 68000 code only (machcheck.i: no far bsr = bsr.l)
	dc.w	$a00a			; Line-A: hide the mouse (after the check: TOS 1.62, machcheck.i)
	move.b	$484.w,old_conterm	; the TOS's key click and repeat off from the start (conterm, bits 0, 1): a
	and.b	#$fc,$484.w		;  key held at install_ikbd, its release never seen by the TOS, would repeat
					;  and click for ever (Wing Commander, 2026-11-06); given back at the exit
	ifd	PRE_VIDEO
	bsr	pre_video		; (-DPRE_VIDEO: the game's routine, before any video change, TOS text: a
	beq	quit_super		;  screen of the machine, a first installation; Z = 1 to quit)
	endc

	; save the video state
	move.w	#2,-(sp)		; Physbase
	trap	#14
	addq.l	#2,sp
	move.l	d0,old_phys
	move.w	#3,-(sp)		; Logbase
	trap	#14
	addq.l	#2,sp
	move.l	d0,old_log
	bsr	read_cpu
	move.l	#$ffff9800,palette_addr	; (Videl)
	move.w	#3,old_rez		; (Falcon: VsetScreen, mode)
	tst.w	machine_tt
	beq.s	.falcon
	move.w	#4,-(sp)		; TT: Getrez
	trap	#14
	addq.l	#2,sp
	move.w	d0,old_rez
	move.w	#1,vbl_60
	move.l	#pal_shadow,palette_addr
	bra	.screen
.falcon:
	move.w	#-1,-(sp)		; VsetMode(-1) = read the current mode
	move.w	#88,-(sp)
	trap	#14
	addq.l	#4,sp
	move.w	d0,old_mode
	bsr	save_videl		; the desktop's Videl registers (restore_videl at the exit)
	lea	$ffff9800.w,a0		; the desktop's palettes (Videl, ST), before any video change:
	lea	desk_pal,a1		;  given back last at the exit (desk_pal_restore)
	move.w	#255,d0
.dsk1:	move.l	(a0)+,(a1)+
	dbra	d0,.dsk1
	lea	$ffff8240.w,a0
	moveq	#15,d0
.dsk2:	move.w	(a0)+,(a1)+
	dbra	d0,.dsk2
	move.w	#89,-(sp)		; mon_type: 2 = VGA
	trap	#14
	addq.l	#2,sp
	cmp.w	#2,d0
	bne.s	.rgb
	move.w	#1,vga_monitor
	move.w	#1,vbl_60
.rgb:	move.w	#VSETMODE_MODE,d0
	ifd	OPTION_60		; (the player's choice: RGB / TV at 60 Hz, without the PAL bit; neither
	tst.w	want_60			;  60 nor 50 asked: an NTSC desktop on RGB / TV stays at 60 Hz, desk_60)
	bne.s	.ntsc
	tst.w	want_50
	bne.s	.pal
	tst.w	vga_monitor
	bne.s	.pal
	btst	#5,old_mode+1		; (the desktop's PAL bit)
	bne.s	.pal
	move.w	#1,desk_60
.ntsc:	and.w	#$ffdf,d0
.pal:
	endc
	bsr	screen_mode
	move.w	d0,videl_mode
.screen:
	bsr	alloc_screen
	beq	quit_super
	move.l	d0,screen
	tst.w	machine_tt
	beq.s	.vset
	bsr	tt_init
	beq	quit_super
	bra.s	.main

.vset:	; VsetScreen(log, phys, 3, mode)
	move.w	videl_mode,-(sp)
	move.w	#3,-(sp)
	sub.l	vga_margin,d0
	move.l	d0,-(sp)
	move.l	d0,-(sp)
	move.w	#5,-(sp)
	trap	#14
	lea	14(sp),sp
	move.w	videl_mode,d0
	bsr	set_pal_mode
	ifgt	SCR_H-200
	bsr	rgb_lines
	endc
	bsr	clear_margins
	ifd	VIDDIAG
	moveq	#0,d7
	bsr	vid_diag
	endc
	bsr	screen_settle
	ifd	VIDDIAG
	moveq	#1,d7
	bsr	vid_diag
	endc
	bsr	measure_vbl

.main:	move.l	$70.w,old_vbl70		; exit cleanup (all programs, owner 2026-11-29): the VBL vector,
	tst.w	machine_tt		;  and on a Falcon the crossbar, given back as they were at exit
	bne.s	.mn
	bsr	save_crossbar
.mn:	move.l	screen,a6
	bsr	main

	move.w	sr,-(sp)		; exit cleanup: the VBL vector back; Falcon: DMA playback stopped,
	or.w	#$0700,sr		;  the crossbar back, the DSP unlocked (Dsp_Unlock is XBIOS 105)
	move.l	old_vbl70,$70.w
	move.w	(sp)+,sr
	tst.w	machine_tt
	bne.s	.nosnd
	clr.w	-(sp)			; Buffoper(0)
	move.w	#136,-(sp)
	trap	#14
	addq.l	#4,sp
	bsr	restore_crossbar
	move.w	#105,-(sp)		; Dsp_Unlock
	trap	#14
	addq.l	#2,sp
.nosnd:

	tst.w	machine_tt
	beq.s	.vrest
	bsr	tt_exit
.vrest:	; restore the video: VsetScreen(log, phys, 3, mode); TT: Setscreen(log, phys, rez)
	move.w	old_mode,-(sp)
	move.w	old_rez,-(sp)
	move.l	old_phys,-(sp)
	move.l	old_log,-(sp)
	move.w	#5,-(sp)
	trap	#14
	lea	14(sp),sp
	tst.w	machine_tt
	bne.s	.tt_pr
	move.w	old_mode,d0		; VsetMode(desktop mode) again: VsetScreen(.., 3, mode) of TOS 4.04 keeps
	bsr	set_pal_mode		;  bits of the game's mode (VERTFLAG: an ST medium VGA desktop, $0099,
					;  read back $0199 by VsetMode(-1) after the exit, Hatari 2026-12-06)
	bsr	restore_videl		; Falcon: the desktop's Videl registers, as they were
	bsr	desk_pal_restore	; the desktop's colours once its mode is back
	bra.s	.pr
.tt_pr:	bsr	tt_palette_restore
.pr:
	ifd	VIDDIAG
	bsr	vid_diag_write
	endc
	move.b	old_conterm,$484.w	; (the TOS's key click and repeat as they were)
	move.l	old_ssp,-(sp)		; back to user mode
	move.w	#$20,-(sp)
	trap	#1
	addq.l	#6,sp

	dc.w	$a009			; Line-A: show the mouse

	move.l	exit_msg,d0		; exit message (captured by Hatari --conout 2)
	beq.s	sys_exit
	move.l	d0,-(sp)
	move.w	#9,-(sp)		; Cconws
	trap	#1
	addq.l	#6,sp
	tst.w	exit_wait		; (test tools: time to read it, before the desktop
	beq.s	sys_exit		;  redraws the screen)
	bsr	wait_key
sys_exit:
	clr.w	-(sp)			; Pterm0
	trap	#1
quit_super:				; (leaving before any video change, in supervisor mode)
	move.b	old_conterm,$484.w
	bra.s	sys_exit

; Allocate a screen in ST-RAM, aligned on 256 bytes, with vga_margin black bytes before and after.
; Out: d0 = address (0 on failure, Z flag set)
alloc_screen:
	move.l	#SCR_SIZE,d0
	move.l	vga_margin,d1

; Allocate d0 bytes in ST-RAM, with a black margin of d1 bytes before and after (aligned on 256).
; alloc_margin_tt: the same, in fast RAM if possible on a TT (a screen never shown by the
; video: copied by tt_show). Out: d0 = address after the margin (0 on failure, Z)
alloc_margin_tt:
	tst.w	machine_tt
	beq.s	alloc_margin
	move.w	#3,mx_mode
alloc_margin:
	movem.l	d1/a0,-(sp)
	add.l	d1,d0
	add.l	d1,d0
	move.l	d0,-(sp)
	bsr.s	alloc_stram
	clr.w	mx_mode
	move.l	(sp)+,d1		; (total size)
	tst.l	d0
	beq.s	.f
	move.l	d0,a0			; all black (Mxalloc does not clear it)
	lsr.l	#2,d1
.e:	clr.l	(a0)+
	subq.l	#1,d1
	bne.s	.e
	bsr	flush_caches		; (68040 / 68060, ST-RAM in copyback: the last 8 KB of zeros would stay
					;  in the data cache, the old memory shown below the picture; real CT60,
					;  0.9.5, 2026-12-19: garbage under the 240-line screen until drawn over)
	add.l	(sp),d0
.f:	movem.l	(sp)+,d1/a0
	tst.l	d0
	rts

; d0.w = VsetMode mode meant for an RGB/TV screen -> d1.l = display margin in VGA (0 otherwise):
; (240 - SCR_H) / 2 lines (twice with 400 lines) of the width of the mode.
mode_margin:
	moveq	#0,d1
	tst.w	vga_monitor
	beq.s	.f
	movem.l	d0/d2,-(sp)
	move.l	#320,d1			; bytes per line: 320 or 640 px (COL80) x bits per pixel / 8
	btst	#3,d0
	beq.s	.c
	add.l	d1,d1
.c:	moveq	#7,d2
	and.w	d0,d2
	lsl.l	d2,d1
	lsr.l	#3,d1
	moveq	#(240-SCR_H)/2,d2
	btst	#8,d0			; VERTFLAG (interlaced in RGB: 400 lines)
	beq.s	.l
	add.w	d2,d2
.l:	mulu	d2,d1
	movem.l	(sp)+,d0/d2
.f:	rts

; d0.w = VsetMode mode meant for an RGB/TV screen -> d0.w = mode for the connected monitor, and
; vga_margin (mode_margin). VGA: VGA bit, no PAL, VERTFLAG inverted (in VGA: doubled lines).
screen_mode:
	move.l	d1,-(sp)
	bsr.s	mode_margin
	move.l	d1,vga_margin
	move.l	(sp)+,d1
	tst.w	vga_monitor
	beq.s	.f
	eor.w	#$100,d0
	or.w	#$10,d0
	and.w	#$ffdf,d0
.f:	rts

; Allocate d0 bytes in ST-RAM (Mxalloc mode 0, readable by the video), aligned on 256.
; Out: d0 = address (0 on failure, Z flag set)
alloc_stram:
	add.l	#256,d0
	move.w	mx_mode,-(sp)		; (0: ST-RAM; alloc_margin_tt: 3)
	move.l	d0,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	beq.s	.end
	add.l	#255,d0
	and.l	#$ffffff00,d0
.end:	rts

; Show screen a0 at the next VBL: Setscreen(-1, a0 - vga_margin, -1, -1). In VGA, the
; 1024 bytes before the screen (drawing overflowing above line 0, hidden in RGB) are cleared.
; TT: copied with doubled lines into the hidden TT screen, which is shown (tt_show).
; 68040/68060: data cache pushed to memory first (if ST-RAM is in copyback mode, part of the
; picture would still be in the cache and not in the screen read by the Videl).
; Drawing buffer in fast RAM (fast_active): copied to its ST-RAM screen (fast_to_st).
show_screen:
	tst.w	machine_tt
	bne	tt_show
	bsr.s	fast_to_st
	cmp.w	#40,cpu_type
	blo.s	.v
	nop
	dc.w	$f478			; cpusha dc (not assembled with -m68030)
	nop
.v:	move.l	vga_margin,d0
	beq.s	.a
	move.l	a0,a1
	moveq	#0,d1
	move.w	#1024/16-1,d2
.e:	move.l	d1,-(a1)
	move.l	d1,-(a1)
	move.l	d1,-(a1)
	move.l	d1,-(a1)
	dbra	d2,.e
	sub.l	d0,a0
.a:	move.w	#-1,-(sp)
	move.w	#-1,-(sp)
	move.l	a0,-(sp)
	move.l	#-1,-(sp)
	move.w	#5,-(sp)
	trap	#14
	lea	14(sp),sp
	rts

; Falcon with fast RAM (CT60 FastRAM, TT-RAM; fast_active, set up by the program): it draws
; into two buffers in fast RAM (fast_buf1/2), which the Videl cannot read; each has its own
; ST-RAM screen (fast_st1/2), with the same layout (fast_before bytes before the address,
; fast_total in all). a0 = address to show -> a0 = address in ST-RAM: for a fast buffer, its
; window (WIN_W x WIN_H from x WIN_X0) is copied at the same offset into its screen (the
; borders stay black there); otherwise a0 unchanged. Preserves the other registers.
fast_to_st:
	tst.w	fast_active
	beq	.f
	movem.l	d0-d7/a1-a4,-(sp)
	move.l	a0,d0
	sub.l	fast_buf1,d0
	move.l	fast_st1,a1
	add.l	fast_before,d0
	cmp.l	fast_total,d0
	blo.s	.c
	move.l	a0,d0
	sub.l	fast_buf2,d0
	move.l	fast_st2,a1
	add.l	fast_before,d0
	cmp.l	fast_total,d0
	bhs	.r			; (not a fast buffer)
.c:	sub.l	fast_before,d0
	add.l	d0,a1			; same offset in the ST-RAM screen
	move.l	a1,a2
	lea	WIN_X0(a0),a0
	lea	WIN_X0(a1),a1
	move.w	#WIN_H-1,d0
.l:	rept	WIN_BLOCKS
	movem.l	(a0)+,d1-d7/a3-a4
	movem.l	d1-d7/a3-a4,(a1)
	lea	36(a1),a1
	endr
	rept	WIN_REST
	move.l	(a0)+,(a1)+
	endr
	lea	WIN_SKIP(a0),a0
	lea	WIN_SKIP(a1),a1
	dbra	d0,.l
	move.l	a2,a0
.r:	movem.l	(sp)+,d0-d7/a1-a4
.f:	rts

; Processor (cookie _CPU: 30, 40, 60; 30 without the cookie) -> cpu_type; machine (cookie _MCH:
; $00020000 = TT) -> machine_tt. In supervisor mode.
read_cpu:
	move.w	#30,cpu_type
	move.l	#'_CPU',d1
	bsr.s	cookie
	bmi.s	.m
	move.w	d0,cpu_type
.m:	move.l	#'_MCH',d1
	bsr.s	cookie
	bmi.s	.f
	swap	d0
	cmp.w	#2,d0
	bne.s	.f
	move.w	#1,machine_tt
.f:	rts

; d1.l = cookie name -> d0.l = value (N = 1: missing). Changes a0.
cookie:
	move.l	$5a0.w,d0		; cookie jar
	beq.s	.no
	move.l	d0,a0
.c:	move.l	(a0)+,d0
	beq.s	.no
	cmp.l	d1,d0
	beq.s	.yes
	addq.l	#4,a0
	bra.s	.c
.yes:	move.l	(a0),d0
	and.b	#$f7,ccr		; (N = 0)
	rts
.no:	moveq	#-1,d0
	rts

; ---- TT ----
TT_LINE		equ	320			; bytes per line (TT low: 320 px, 8 planes)
TT_SCREEN	equ	TT_LINE*480
TT_TOP		equ	(480-2*WIN_H)/2		; black lines above the picture
TT_PALETTE	equ	$ffff8400		; 256 words 0000RRRRGGGGBBBB

; Two TT low screens (ST-RAM), TT low shown, palette converted at the VBL. Z = 1 on failure.
tt_init:
	move.l	#2*TT_SCREEN,d0
	moveq	#0,d1
	bsr	alloc_margin
	beq.s	.f
	move.l	d0,tt_visible
	add.l	#TT_SCREEN,d0
	move.l	d0,tt_hidden
	lea	TT_PALETTE.w,a0		; system palette (given back by tt_exit)
	lea	tt_pal_saved,a1
	move.w	#256/2-1,d0
.ps:	move.l	(a0)+,(a1)+
	dbra	d0,.ps
	move.w	#-1,-(sp)		; Setscreen(e, e, 7): TT low
	move.w	#7,-(sp)
	move.l	tt_visible,-(sp)
	move.l	tt_visible,-(sp)
	move.w	#5,-(sp)
	trap	#14
	lea	14(sp),sp
	move.w	sr,-(sp)
	or.w	#$0700,sr
	move.l	$70.w,tt_vbl_old
	move.l	#tt_vbl,$70.w
	move.w	(sp)+,sr
	moveq	#1,d0
.f:	rts

tt_exit:
	move.w	sr,-(sp)
	or.w	#$0700,sr
	move.l	tt_vbl_old,$70.w
	move.w	(sp)+,sr
	rts

; TT: system palette given back (after returning to the original resolution)
tt_palette_restore:
	lea	tt_pal_saved,a0
	lea	TT_PALETTE.w,a1
	move.w	#256/2-1,d0
.p:	move.l	(a0)+,(a1)+
	dbra	d0,.p
	rts

; TT: both TT screens cleared to black (after a wide screen written across the whole width: the
; borders outside the window are not copied any more afterwards)
tt_clear:
	movem.l	d0-d1/a0,-(sp)
	move.l	tt_visible,a0
	move.l	tt_hidden,d0
	cmp.l	a0,d0
	bhs.s	.a
	move.l	d0,a0			; (the first of the two, allocated together)
.a:	moveq	#0,d1
	move.l	#2*TT_SCREEN/16-1,d0
.e:	move.l	d1,(a0)+
	move.l	d1,(a0)+
	move.l	d1,(a0)+
	move.l	d1,(a0)+
	subq.l	#1,d0
	bpl.s	.e
	movem.l	(sp)+,d0-d1/a0
	rts

; TT VBL: pal_shadow (Videl format: RRRRRRxx GGGGGGxx 00000000 BBBBBBxx) -> TT palette
tt_vbl:
	movem.l	d0-d3/a0-a1,-(sp)
	lea	pal_shadow,a0
	lea	TT_PALETTE.w,a1
	move.w	#255,d3
.c:	move.l	(a0)+,d0
	move.l	d0,d1
	swap	d1			; RRRRRRxx GGGGGGxx
	move.w	d1,d2
	lsr.w	#4,d2
	and.w	#$0f00,d2		; R
	and.w	#$00f0,d1		; G
	or.w	d1,d2
	lsr.b	#4,d0			; B
	and.w	#$000f,d0
	or.w	d0,d2
	move.w	d2,(a1)+
	dbra	d3,.c
	movem.l	(sp)+,d0-d3/a0-a1
	move.l	tt_vbl_old,-(sp)
	rts

; a0 = 320x200 screen of the program -> hidden TT screen (doubled lines, from line TT_TOP),
; shown at the next VBL; the two TT screens swap roles.
tt_show:
	movem.l	d3-d7/a3-a4,-(sp)
	move.l	tt_hidden,a1
	lea	TT_TOP*TT_LINE+WIN_X0(a1),a1	; only the window (the borders stay black)
	lea	WIN_X0(a0),a0
	move.w	#WIN_H-1,d0
	tst.w	tt_scanlines
	bne	.b
.l:	rept	WIN_BLOCKS		; each line written twice
	movem.l	(a0)+,d1-d7/a3-a4
	movem.l	d1-d7/a3-a4,(a1)
	movem.l	d1-d7/a3-a4,TT_LINE(a1)
	lea	36(a1),a1
	endr
	rept	WIN_REST
	move.l	(a0),TT_LINE(a1)
	move.l	(a0)+,(a1)+
	endr
	lea	WIN_SKIP(a0),a0
	lea	TT_LINE+WIN_SKIP(a1),a1
	dbra	d0,.l
	bra	.a
.b:	rept	WIN_BLOCKS		; scanlines (SCANLINES mode): one line out of two,
	movem.l	(a0)+,d1-d7/a3-a4	;  the other stays black (copy twice as cheap)
	movem.l	d1-d7/a3-a4,(a1)
	lea	36(a1),a1
	endr
	rept	WIN_REST
	move.l	(a0)+,(a1)+
	endr
	lea	WIN_SKIP(a0),a0
	lea	TT_LINE+WIN_SKIP(a1),a1
	dbra	d0,.b
.a:	movem.l	(sp)+,d3-d7/a3-a4
	move.l	tt_hidden,a0
	move.l	tt_visible,tt_hidden
	move.l	a0,tt_visible
	move.w	#-1,-(sp)		; Setscreen(-1, a0, -1)
	move.w	#-1,-(sp)
	move.l	a0,-(sp)
	move.l	#-1,-(sp)
	move.w	#5,-(sp)
	trap	#14
	lea	14(sp),sp
	rts

; Flush the instruction and data caches (after code was modified). 68030:
; CI/CD bits of the CACR; 68040/68060 (CT60 card...): cpusha bc (the CACR no longer has them);
; 68060: also the branch cache (CABC bit of the CACR), which cpusha does not clear.
; In supervisor mode. Preserves the registers.
flush_caches:
	move.l	d0,-(sp)
	cmp.w	#40,cpu_type
	bhs.s	.c40
	movec	cacr,d0
	or.w	#$0808,d0
	movec	d0,cacr
	bra.s	.f
.c40:	nop
	dc.w	$f4f8			; cpusha bc (not assembled with -m68030)
	nop
	cmp.w	#60,cpu_type
	bne.s	.f
	movec	cacr,d0
	or.l	#$00400000,d0		; CABC
	movec	d0,cacr
.f:	move.l	(sp)+,d0
	rts

; d0.w = mode already set by VsetScreen(.., 3, mode) -> VsetMode(mode) (Falcon). The original
; TOS 4.04 keeps the desktop's PAL bit in VsetScreen (NTSC desktop: mode read back as $0003 after
; VsetScreen($23), 60 Hz); VsetMode honours it (VBLTEST of beast-falcon, 2026-10-23: 50 Hz).
; Destroys d0-d2/a0-a2 (XBIOS).
set_pal_mode:
	move.w	d0,-(sp)
	move.w	#88,-(sp)
	trap	#14
	addq.l	#4,sp
	rts

	ifgt	SCR_H-200
; RGB / TV, SCR_H = 240: the 200-line mode opened by 20 lines above and below, as the TOS's
; overscan modes (VDB, VDE: $7f-$20f -> $57-$237 at 50 Hz, $4d-$1dd -> $25-$205 at 60 Hz, TOS
; 4.04), without their 384 pixels a line.  At 60 Hz two lines higher: the last two would be in the
; vertical blank (VBB $201).  The frequency is the one obtained (VFT; EmuTOS: 50 Hz even when asked
; for 60).  Written just after a VBL; restore_videl gives the desktop's back.
; Changes d0-d2/a0-a2 (XBIOS).
rgb_lines:
	tst.w	vga_monitor
	bne.s	.x
	move.w	#37,-(sp)		; Vsync
	trap	#14
	addq.l	#2,sp
	moveq	#SCR_H-200,d0		; (half lines: 20 lines on each side)
	moveq	#0,d1
	cmp.w	#600,$ffff82a2.w
	bhs.s	.pal
	moveq	#4,d1
.pal:	move.w	$ffff82a8.w,d2		; VDB
	sub.w	d0,d2
	sub.w	d1,d2
	move.w	d2,$ffff82a8.w
	move.w	$ffff82aa.w,d2		; VDE
	add.w	d0,d2
	sub.w	d1,d2
	move.w	d2,$ffff82aa.w
.x:	rts
	endc

; After VsetScreen(.., 3, mode): the whole screen cleared again, the cache pushed, and its address
; given again by Setscreen and written into the Videl at the start of a VBL. Real CT60 (TOS 4.04 of
; 2019), 0.9.5 and 0.9.6: VP6 in RGB showed old memory on its lines 200-239 (240-line screen) from the
; mode change to the first picture shown, not seen under Hatari (EmuTOS or TOS 4.04, memory filled
; with a pattern first: VPDIRTY). Falcon only. Changes nothing else.
screen_settle:
	movem.l	d0-d2/a0-a2,-(sp)
	move.l	screen,a0
	move.l	#SCR_SIZE/16,d1
	moveq	#0,d0
.c:	move.l	d0,(a0)+
	move.l	d0,(a0)+
	move.l	d0,(a0)+
	move.l	d0,(a0)+
	subq.l	#1,d1
	bne.s	.c
	bsr	flush_caches
	move.l	screen,d0
	sub.l	vga_margin,d0
	move.l	d0,-(sp)
	move.w	#-1,-(sp)		; Setscreen(-1, screen, -1, -1)
	move.w	#-1,-(sp)
	move.l	d0,-(sp)
	move.l	#-1,-(sp)
	move.w	#5,-(sp)
	trap	#14
	lea	14(sp),sp
	move.w	#37,-(sp)		; Vsync: then the Videl's base, at the start of the blank
	trap	#14
	addq.l	#2,sp
	move.l	(sp)+,d0
	move.l	d0,d1
	swap	d1
	move.b	d1,$ffff8201.w		; (high, middle, then low: else the low byte is reset)
	move.l	d0,d1
	lsr.w	#8,d1
	move.b	d1,$ffff8203.w
	move.b	d0,$ffff820d.w
	move.w	#37,-(sp)		; Vsync
	trap	#14
	addq.l	#2,sp
	movem.l	(sp)+,d0-d2/a0-a2
	rts

	ifd	VIDDIAG
; Test (-DVIDDIAG, kit VPVID.PRG): the video state after the mode change, d7 = 0 before
; screen_settle, 1 after: 8 longs each in vid_diag_buf, written to VIDDIAG.TXT at the exit.
; screen, Physbase, the Videl's base ($ff8201/03/0d), its counter ($ff8205/07/09: the line
; being read), VDB.VDE, VWRAP.$ff820e (line offset), VsetMode(-1), the OR of the longs of the
; lines 200 to SCR_H-1 of the screen as the CPU reads them (0: zeros in memory, cache pushed first).
vid_diag:
	movem.l	d0-d7/a0-a6,-(sp)
	lea	vid_diag_buf,a3
	lsl.w	#5,d7
	add.w	d7,a3
	move.w	#37,-(sp)		; Vsync
	trap	#14
	addq.l	#2,sp
	move.l	screen,(a3)+
	move.w	#2,-(sp)		; Physbase
	trap	#14
	addq.l	#2,sp
	move.l	d0,(a3)+
	moveq	#0,d0
	move.b	$ffff8201.w,d0
	lsl.l	#8,d0
	move.b	$ffff8203.w,d0
	lsl.l	#8,d0
	move.b	$ffff820d.w,d0
	move.l	d0,(a3)+
	moveq	#0,d0
	move.b	$ffff8205.w,d0
	lsl.l	#8,d0
	move.b	$ffff8207.w,d0
	lsl.l	#8,d0
	move.b	$ffff8209.w,d0
	move.l	d0,(a3)+
	move.w	$ffff82a8.w,d0
	swap	d0
	move.w	$ffff82aa.w,d0
	move.l	d0,(a3)+
	move.w	$ffff8210.w,d0
	swap	d0
	move.w	$ffff820e.w,d0
	move.l	d0,(a3)+
	move.w	#-1,-(sp)		; VsetMode(-1)
	move.w	#88,-(sp)
	trap	#14
	addq.l	#4,sp
	move.l	d0,(a3)+
	bsr	flush_caches
	move.l	screen,a0
	add.l	#320*200,a0
	move.l	#(SCR_SIZE-320*200)/4,d1
	moveq	#0,d0
.o:	or.l	(a0)+,d0
	subq.l	#1,d1
	bgt.s	.o
	move.l	d0,(a3)+
	movem.l	(sp)+,d0-d7/a0-a6
	rts

; VIDDIAG.TXT: the 16 longs in hex, one a line (GEMDOS, supervisor mode is fine).
vid_diag_write:
	movem.l	d0-d7/a0-a6,-(sp)
	lea	vid_diag_buf,a0
	lea	vid_diag_txt,a1
	moveq	#16-1,d3
.l:	move.l	(a0)+,d0
	moveq	#8-1,d2
.h:	rol.l	#4,d0
	move.w	d0,d1
	and.w	#15,d1
	move.b	.hex(pc,d1.w),(a1)+
	dbra	d2,.h
	move.b	#13,(a1)+
	move.b	#10,(a1)+
	dbra	d3,.l
	clr.w	-(sp)			; Fcreate
	pea	vid_diag_name
	move.w	#$3c,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bmi.s	.x
	move.w	d0,d7
	pea	vid_diag_txt		; Fwrite
	move.l	#16*10,-(sp)
	move.w	d7,-(sp)
	move.w	#$40,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d7,-(sp)		; Fclose
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
.x:	movem.l	(sp)+,d0-d7/a0-a6
	rts
.hex:	dc.b	"0123456789ABCDEF"
vid_diag_name:	dc.b	"VIDDIAG.TXT",0
	even
	endc

; VGA: the mode change clears the whole shown screen (margins included) with the desktop's
; background colour (EmuTOS: white); the margins of the screen are made black again.
clear_margins:
	movem.l	d0-d1/a0-a1,-(sp)
	move.l	vga_margin,d1
	beq.s	.f
	lsr.l	#2,d1
	move.l	screen,a1
	move.l	a1,a0
	sub.l	vga_margin,a0
	add.l	#SCR_SIZE,a1
	moveq	#0,d0
.c:	move.l	d0,(a0)+
	move.l	d0,(a1)+
	subq.l	#1,d1
	bne.s	.c
	bsr	flush_caches		; (68040 / 68060: the zeros in memory, not in the cache)
.f:	movem.l	(sp)+,d0-d1/a0-a1
	rts

; The desktop's Videl state (Falcon only, supervisor mode), saved at startup before any video
; change; restore_videl writes it back at the exit, after the TOS's VsetMode / VsetScreen (which
; set the TOS's own variables: mode, addresses, line-A). Saved: the screen address, $ff820a,
; $ff820e, $ff8210, $ff8265, the horizontal ($ff8282-$ff8290: HHT HBB HBE HDB HDE HSS HFS HEE)
; and vertical ($ff82a2-$ff82ac: VFT VBB VBE VDB VDE VSS) timings, $ff82c0 (VCO), $ff82c2 (VDM:
; line doubling, interlace) and the shift mode ($ff8260 ST, $ff8266 Falcon). Order and waits of
; the Videl save / restore of Miro Kropacek's (mikrosk) ScummVM Atari backend
; (backends/graphics/atari/atari-graphics-asm.S, 2023), after FreeMiNT: the registers just after
; a VBL; a mode of the ST shifter (HHT <= $b0, ScummVM's test: ST low, ST medium and the Falcon's
; 4-colour modes, whose shift mode is $ff8260): $ff8266, then $ff8260, then $ff82c2, $ff8210 and
; $ff820e again (writing $ff8260 changes them); a Falcon mode (2, 16, 256 colours, true colour, ST
; high): $ff8266 cleared at a VBL and written at the next one (otherwise monochrome sync errors on
; a real Falcon: Draco / Yescrew). Also gives back SVGA modes (Screenblaster, Blowup) that
; VsetMode(-1) does not describe. (Until 2026-12-06: 17 words at shifted offsets: $ff82a0, the
; read-only VFC counter, written back; HSS and $ff82c2 never; $ff8266 written last, outside a VBL,
; $ff8260 never: from a 4-colour desktop (ST medium, Falcon 4 colours) the Videl was left reading
; 4 planes, the desktop scrambled, seen under Hatari too; testers 2026-12-06: the desktop's
; resolution not given back on a real Falcon, even booted with Control.)
VS_BASE		equ	0			; 3 bytes: $ff8201, $ff8203, $ff820d
VS_SYNC		equ	3			; $ff820a (byte)
VS_OFF		equ	4			; $ff820e
VS_WRAP		equ	6			; $ff8210
VS_HSCR		equ	8			; $ff8265 (byte)
VS_ST		equ	9			; $ff8260 (byte)
VS_SP		equ	10			; $ff8266
VS_H		equ	12			; $ff8282-$ff8290 (8 words)
VS_V		equ	28			; $ff82a2-$ff82ac (6 words)
VS_VCO		equ	40			; $ff82c0
VS_VDM		equ	42			; $ff82c2
VS_STM		equ	44			; -1: a mode of the ST shifter (HHT <= $b0), 0: a Falcon mode
VS_SIZE		equ	46
; Changes d0, a0-a2.
save_videl:
	lea	videl_saved,a1
	move.b	$ffff8201.w,VS_BASE(a1)
	move.b	$ffff8203.w,VS_BASE+1(a1)
	move.b	$ffff820d.w,VS_BASE+2(a1)
	move.b	$ffff820a.w,VS_SYNC(a1)
	move.w	$ffff820e.w,VS_OFF(a1)
	move.w	$ffff8210.w,VS_WRAP(a1)
	move.b	$ffff8265.w,VS_HSCR(a1)
	move.b	$ffff8260.w,VS_ST(a1)
	move.w	$ffff8266.w,VS_SP(a1)
	lea	$ffff8282.w,a0
	lea	VS_H(a1),a2
	moveq	#8-1,d0
.h:	move.w	(a0)+,(a2)+
	dbra	d0,.h
	lea	$ffff82a2.w,a0
	moveq	#6-1,d0
.v:	move.w	(a0)+,(a2)+
	dbra	d0,.v
	move.w	$ffff82c0.w,VS_VCO(a1)
	move.w	$ffff82c2.w,VS_VDM(a1)
	cmp.w	#$b0,$ffff8282.w	; HHT <= $b0: a mode of the ST shifter
	sle	d0
	ext.w	d0
	move.w	d0,VS_STM(a1)
	rts

; Write back the Videl state saved by save_videl (Falcon only, supervisor mode, interrupts on:
; Vsync). Preserves the registers.
restore_videl:
	movem.l	d0-d2/a0-a2,-(sp)
	bsr	.vbl			; just after a VBL (ScummVM: "avoid flickering")
	lea	videl_saved,a1
	move.b	VS_BASE(a1),$ffff8201.w	; screen address (high, middle, then low)
	move.b	VS_BASE+1(a1),$ffff8203.w
	move.b	VS_BASE+2(a1),$ffff820d.w
	lea	VS_H(a1),a2
	lea	$ffff8282.w,a0
	moveq	#8-1,d0
.h:	move.w	(a2)+,(a0)+
	dbra	d0,.h
	lea	$ffff82a2.w,a0
	moveq	#6-1,d0
.v:	move.w	(a2)+,(a0)+
	dbra	d0,.v
	move.w	VS_VCO(a1),$ffff82c0.w
	move.w	VS_VDM(a1),$ffff82c2.w
	move.w	VS_OFF(a1),$ffff820e.w
	move.w	VS_WRAP(a1),$ffff8210.w
	move.b	VS_SYNC(a1),$ffff820a.w
	move.b	VS_HSCR(a1),$ffff8265.w
	tst.w	VS_STM(a1)
	beq.s	.falc
	move.w	VS_SP(a1),$ffff8266.w	; ST shifter: Falcon shift, ST shift, then what it changed
	move.b	VS_ST(a1),$ffff8260.w
	move.w	VS_VDM(a1),$ffff82c2.w
	move.w	VS_OFF(a1),$ffff820e.w
	move.w	VS_WRAP(a1),$ffff8210.w
	bra.s	.f
.falc:	bsr.s	.vbl			; Falcon mode: $ff8266 cleared at a VBL, written at the next
	clr.w	$ffff8266.w
	bsr.s	.vbl
	move.w	videl_saved+VS_SP,$ffff8266.w
.f:	movem.l	(sp)+,d0-d2/a0-a2
	rts
.vbl:	move.w	#37,-(sp)		; Vsync
	trap	#14
	addq.l	#2,sp
	rts

; The desktop's palettes saved at startup (Falcon), written back last at the exit, once its mode
; is back (a palette saved by the game in its own mode is not the desktop's: in true colour,
; colour 0 is the border). Changes d0, a0-a1.
desk_pal_restore:
	lea	desk_pal,a0
	lea	$ffff9800.w,a1
	move.w	#255,d0
.c:	move.l	(a0)+,(a1)+
	dbra	d0,.c
	lea	$ffff8240.w,a1
	moveq	#15,d0
.c2:	move.w	(a0)+,(a1)+
	dbra	d0,.c2
	rts

; Exit cleanup: the crossbar (sound matrix, clocks, DMA modes) saved at start-up, given back at exit
save_crossbar:
	lea	old_crossbar,a0
	move.w	$ffff8930.w,(a0)+
	move.w	$ffff8932.w,(a0)+
	move.w	$ffff8934.w,(a0)+
	move.w	$ffff8936.w,(a0)+
	move.w	$ffff8938.w,(a0)+
	move.w	$ffff893a.w,(a0)+
	move.w	$ffff8920.w,(a0)+
	rts
restore_crossbar:
	lea	old_crossbar,a0
	move.w	(a0)+,$ffff8930.w
	move.w	(a0)+,$ffff8932.w
	move.w	(a0)+,$ffff8934.w
	move.w	(a0)+,$ffff8936.w
	move.w	(a0)+,$ffff8938.w
	move.w	(a0)+,$ffff893a.w
	move.w	(a0)+,$ffff8920.w
	rts

; Actual VBL rate after the first mode change (Falcon on RGB/TV; in VGA, vbl_60 is already
; set): the TOS 4.04 of a real Falcon may give 60 Hz despite the PAL bit (beast-falcon,
; 2026-10-23); logic and music would run at 60 ticks per second. 25 VBLs counted on Timer C
; (200 Hz: 100 at 50 Hz, 83 at 60 Hz): at 60 Hz, vbl_60 = 1, as in VGA (clock50, vsync). ~0.5 s
; at startup. -DVBL_60: (test) vbl_60 forced; -DNO_VBL_MEASURE: no measure.
measure_vbl:
	ifd	NO_VBL_MEASURE		; (test: former behaviour)
	rts
	endif
	ifd	VBL_60
	move.w	#1,vbl_60
	endif
	ifd	TEST_VBL_MEASURE		; (test in VGA under Hatari: the measure must find 60 Hz)
	clr.w	vbl_60
	endif
	tst.w	vbl_60
	bne.s	.f
	movem.l	d0-d1,-(sp)
	move.l	$462.w,d0
.a:	cmp.l	$462.w,d0		; start of a VBL
	beq.s	.a
	move.l	$4ba.w,d1
	move.l	$462.w,d0
	add.l	#25,d0
.b:	cmp.l	$462.w,d0
	bhi.s	.b
	move.l	$4ba.w,d0
	sub.l	d1,d0
	move.l	d0,vbl_measured
	cmp.l	#92,d0
	bhs.s	.r
	move.w	#1,vbl_60
.r:
	ifd	TEST_VBL_MEASURE		; (result at $3e0: measure.l, vbl_60.w; scripts/memtrace.sh)
	move.l	vbl_measured,$3e0.w
	move.w	vbl_60,$3e4.w
	endif
	movem.l	(sp)+,d0-d1
.f:	rts

; Wait for the VBL (Vsync). In VGA (60 Hz): one more VBL if no 50 Hz tick (clock50) has
; elapsed since the previous return: 50 returns per second, always on a VBL (loops that count
; vsyncs keep their duration; one VBL in 6 is skipped).
vsync:
	move.w	#37,-(sp)
	trap	#14
	addq.l	#2,sp
	tst.w	tick60			; (a tick per VBL: none skipped)
	bne.s	.f
	tst.w	vbl_60
	beq.s	.f
	bsr.s	clock50
	cmp.l	vsync_tick,d0
	bne.s	.t
	move.w	#37,-(sp)
	trap	#14
	addq.l	#2,sp
	bsr.s	clock50
.t:	move.l	d0,vsync_tick
.f:	rts

; d0.l = game clock at 50 Hz: VBL counter ($462) on RGB/TV (PAL: 50 Hz); in VGA
; (60 Hz), the system 200 Hz counter ($4ba, Timer C) / 4. (Changes d0 only.)
; tick60 (set by the game, vp.s): the ticks are the 60 Hz VBLs themselves.
clock50:
	tst.w	tick60
	bne.s	.vbl
	tst.w	vbl_60
	bne.s	.vga
.vbl:
	move.l	$462.w,d0
	rts
.vga:	move.l	$4ba.w,d0
	lsr.l	#2,d0
	rts

; Key available? (Cconis) -> d0 = -1 if so, 0 otherwise
key_pressed:
	move.w	#11,-(sp)
	trap	#1
	addq.l	#2,sp
	tst.w	d0
	rts

; Convert d0.w (0..65535) to decimal ASCII at a0 (advances a0)
utoa:
	movem.l	d1-d2/a1,-(sp)
	lea	.tmp+6,a1
	and.l	#$ffff,d0
.div:	divu	#10,d0
	swap	d0
	add.b	#'0',d0
	move.b	d0,-(a1)
	clr.w	d0
	swap	d0
	tst.w	d0
	bne.s	.div
.cpy:	move.b	(a1)+,(a0)+
	cmp.l	#.tmp+6,a1
	bne.s	.cpy
	movem.l	(sp)+,d1-d2/a1
	rts
.tmp:	ds.b	6

; Wait for a key (Crawcin)
wait_key:
	move.w	#7,-(sp)
	trap	#1
	addq.l	#2,sp
	rts

	section	bss

old_phys:	ds.l	1
old_log:	ds.l	1
screen:		ds.l	1
old_ssp:	ds.l	1
old_conterm:	ds.w	1		; (a byte) the TOS's conterm ($484) at the start
exit_msg:	ds.l	1
exit_wait:	ds.w	1		; 1: wait for a key after the exit message
vsync_tick:	ds.l	1		; (vsync in VGA) clock50 at the previous return
vga_margin:	ds.l	1		; bytes shown before the screen (VGA: centred picture), else 0
old_mode:	ds.w	1
videl_saved:	ds.b	VS_SIZE		; the desktop's Videl state (save_videl)
desk_pal:	ds.l	256+8		; (Falcon) the desktop's Videl palette, then its ST palette
videl_mode:	ds.w	1		; mode of the program (VSETMODE_MODE adapted to the monitor)
vga_monitor:	ds.w	1		; 1: VGA monitor (mon_type = 2)
vbl_measured:	ds.l	1		; Timer C (200 Hz) during 25 VBLs at startup (measure_vbl; 0 in VGA)
	ifd	VIDDIAG
vid_diag_buf:	ds.l	16
vid_diag_txt:	ds.b	16*10
	endc
vbl_60:		ds.w	1		; 1: VBL at ~60 Hz (VGA, TT): clock50 on Timer C
tick60:		ds.w	1		; 1: the game's ticks are the 60 Hz VBLs (clock50, vsync)
want_60:	ds.w	1		; 1: 60 Hz asked in RGB / TV (OPTION_60)
want_50:	ds.w	1		; 1: 50 Hz asked in RGB / TV (OPTION_60: not the NTSC desktop's 60)
desk_60:	ds.w	1		; 1: an NTSC desktop on RGB / TV, kept at 60 Hz (OPTION_60)
machine_tt:	ds.w	1		; 1: TT (cookie _MCH)
basepage:	ds.l	1
mx_mode:	ds.w	1		; Mxalloc mode of alloc_stram (0, except alloc_margin_tt)
old_rez:	ds.w	1		; (restore: 3 = Falcon, else the TT resolution)
palette_addr:	ds.l	1		; colour registers (Falcon: $ff9800; TT: pal_shadow)
tt_scanlines:	ds.w	1		; 1: scanlines (one line out of two: SCANLINES mode)
fast_active:	ds.w	1		; 1: drawing into buffers in fast RAM (fast_to_st)
fast_buf1:	ds.l	1		; buffers in fast RAM
fast_buf2:	ds.l	1
fast_st1:	ds.l	1		; their screens in ST-RAM
fast_st2:	ds.l	1
fast_before:	ds.l	1		; bytes before the address of a buffer (margins)
fast_total:	ds.l	1		; size of a buffer, margins included
tt_visible:	ds.l	1		; TT low screens (shown, hidden)
tt_hidden:	ds.l	1
tt_vbl_old:	ds.l	1
pal_shadow:	ds.l	256		; TT: palette in Videl format (converted by tt_vbl)
tt_pal_saved:	ds.w	256		; TT: system palette
cpu_type:	ds.w	1		; 30, 40 or 60 (read_cpu)
old_vbl70:	ds.l	1		; (exit cleanup)
old_crossbar:	ds.w	7
		ds.b	4096
stack_top:

	section	text
