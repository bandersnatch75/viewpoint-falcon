; vp.s - Viewpoint tile viewer prototype (8-bit, 256 colours)
;
; Displays a grid of Neo Geo sprite tiles (20x12 per page) in Falcon 8-bit
; interleaved planes mode (320x200, BPS8).  Left/Right = change page, Esc = quit.

VSETMODE_MODE	equ	$23		; BPS8 (3) | PAL (32)
	ifd	BENCH
NEED_PRINT	equ	1		; (print_dec)
SKIP_TITLE	equ	1		; (test variants start the game at once)
	endc
	ifd	STICKTEST
SKIP_TITLE	equ	1
	endc
	ifd	AUTOTEST
SKIP_TITLE	equ	1
	endc
	ifd	STILLTEST
SKIP_TITLE	equ	1
	endc
	ifd	NAMETEST
	ifnd	SKIP_TITLE
SKIP_TITLE	equ	1
	endc
	endc
	ifd	ENDTEST
	ifnd	SKIP_TITLE
SKIP_TITLE	equ	1
	endc
	endc
	ifd	FREEZE
	ifnd	SKIP_TITLE
SKIP_TITLE	equ	1
	endc
	endc
	ifd	DRAWBENCH
NEED_PRINT	equ	1
	endc
	ifd	SMBENCH			; (test: the Sammy intro's drawing timed at SMFREEZE)
NEED_PRINT	equ	1
	endc
	ifd	PERF
NEED_PRINT	equ	1
PERF_LEN	equ	500		; measure window (ticks from stage tick PERF)
PROF_BUCKETS	equ	$10000/16	; -DPROFILE: 16-byte buckets of the text (64 KB at most)
PROF_HEAD	equ	20		; PROF.DAT's header
	endc
	include	"vp.i"			; (generated: VP_SIZE, VP_TILES, VP_NTILES...)
SCR_H		equ	VP_PLAY_H+16		; 6 planes: 240 lines, the original's 224 and the HUD band below;
SCR_SIZE	equ	320*SCR_H		;  4 planes: 200 (falcon.i: rgb_lines)

PRE_VIDEO	equ	1		; (pre_video: the first installation)
OPTION_60	equ	1		; (falcon.i: want_60, RGB / TV at 60 Hz)

MACH_TARGETS	equ	12		; machcheck.i: Falcon and TT; other machines: TOS message, desktop
MACH_MSG	equ	1
	section	data
mach_msg:	dc.b	"Viewpoint needs an Atari Falcon030",13,10,"or a TT030.",13,10,0
	even
	section	text
	include	"falcon.i"
	include	"ikbd.i"
	include	"lzb.i"

TILE_W		equ	16		; pixels
TILE_H		equ	16
TILE_BYTES	equ	16*16		; 256 bytes per tile in 8 planes (16 bytes/row)
LINE_BYTES	equ	320		; bytes per screen line (8 planes: 320 bytes)
MAX_TICKS	equ	4


PL_V0		equ	1280		; player start v (u = 0), measured in MAME
PL_V_MIN	equ	$80		; player v range ($98D2)
PL_V_MAX	equ	$1180
PL_LIMIT_STEP	equ	$40		; floor side limits: at most $40 per frame
PL_BOX_X0	equ	$300		; camera box ($9AB0): x16 = u+v
PL_BOX_X1	equ	$1100
	ifgt	VP_PLAY_H-200
PL_BOX_Y0	equ	-$100		; y8 = (v-u)/2
	else
PL_BOX_Y0	equ	(VP_SCREEN_Y0+12-PLAY_H)*16	; y8 = (v-u)/2; orig -$100, raised
	endc
PL_BOX_Y1	equ	$900		; so the ship stays above the HUD band
ESHOT_MAX	equ	32		; enemy shot slots (orig pool a6+$4CFE, 32 x $40)

TILT_MAX	equ	1024		; ship roll (orig +$46)
TILT_ACCEL	equ	4		; per original frame: 4 x lateral speed
TILT_DECAY	equ	32		; per original frame without lateral move
SHIP_DU		equ	15		; orig lateral speed per frame (21 on diagonals)

ENEMY_MAX	equ	40		; slot layout: E_* in pathvm.i
; kind_table entry (generated, vpkinds.i, 64 bytes): one per op-0 script part,
; see KT_* below
KT_SET		equ	0
KT_BX		equ	4
KT_BY		equ	6
KT_BW		equ	8
KT_BH		equ	10
KT_CLASS	equ	12
KT_HP		equ	14
KT_ATAB		equ	16		; animation table (ROM address, 0 none)
KT_BEH		equ	20		; behaviour (+$1B / 4)
KT_FIELD	equ	21		; frame field at the start (+$3)
KT_PATH		equ	22		; path (ROM address, 0 none)
KT_PIDX		equ	26		; path table indexed by the record param
KT_FLAGS	equ	27		; object flags (+$1)
KT_NEXT		equ	28		; next part of a composite (-1 none)
KT_OFFV		equ	30		; its offset v, u from the first part
KT_OFFU		equ	32
KT_STATE	equ	34		; state handler (+$42 / 4)
KT_UCHK		equ	35		; removal: world u range checked
KT_VMIN		equ	36		; removal: v range
KT_VMAX		equ	38
KT_NFR		equ	40		; frames of the graphic (set size)
KT_BOXT		equ	42		; .l hit box lists per frame field (kbox_*)
KT_BIG		equ	46		; .b +$75 bit 7: damage x2
KT_GID		equ	47		; .b graphic id (+$2)
KT_SHIFT	equ	6		; 64 bytes per kind
KIND_GROUND	equ	1
KIND_SCENERY	equ	2
NG_RATE		equ	59185		; original frames per 1000 s (59.185 Hz)
CAMERA_DV	equ	8		; camera moves +8 v units per original frame
WAVE_ENTRY	equ	16		; tick.w u.w v.w kind.w param.w flags.w angle.w pad.w (VP_WAVES)
WF_MIRROR	equ	0		; wave flag: record u bit 2 (mirrored on the player side)
WF_GATE		equ	1		; wave flag: $FF gate (pad = index in gate_table)
WF_CAPSULE	equ	2		; wave flag: $FF capsule (pad = item param.b, kind.b)
REC_A		equ	1		; record conditions: a6+$A (difficulty), a6+$3 (MAME)
REC_3		equ	1
WAVE_PAUSE	equ	250		; ticks after the last spawn before the stage loops
JOY_BOMB	equ	4		; controls bit: button B (bomb)
KEY_ALT		equ	$38
KEY_LSHIFT	equ	$2a
ITEM_HELD	equ	8		; E_SUB of an item (+$3C): held by its capsule
ITEM_FREE	equ	$C		; released
ITEM_BONUS	equ	$10		; showing the bonus score
BONUS_TIME	equ	128		; original frames of the bonus score ($DDFC: 32 x 4)
BONUS_FRAME	equ	$4B		; frame field of bonus 1 (graphic $56), +2 per bonus
BOMB_MAX	equ	3		; bomb stock (a6+$D8E)
BONUS_MAX	equ	8		; bonus count (+$56)

EXPL_MAX	equ	8
DECOR_MAX	equ	32		; decor objects (a6+$BA0, 32 x 10 bytes)
DC_POS		equ	0		; pos.w (image x), height.w, set.l, frame.w
DC_H		equ	2
DC_SET		equ	4		; (0: free)
DC_FRAME	equ	8
DC_ENTRY	equ	10
DECOR_WRAP	equ	400		; draw_decor: Neo Geo lines >= this: - 512
EXPL_TIME	equ	20		; ticks for the 12 frames (orig ~2 frames each at 59 Hz)
EXPL_ENTRY	equ	6		; x.w, y.w (anchor), timer.w
	ifd	VP_DEBRIS
; the debris of the objects ($E860, 6 planes and more): the original's explosion
; objects (pool a6+$54FE, 32 x $2A, $E976), from its table ($20008) by graphic
DB_MAX		equ	32
DB_STATE	equ	0		; .b 0 free, 4 explosion ($E99E), 8 sequence ($E9E0)
DB_TIME		equ	1		; .b frames left (+$20 / +$1B)
DB_FRAME	equ	2		; .w gid:frame shown (1-based, 0 none: +$2)
DB_V		equ	4		; .w v, u (+$16, +$18)
DB_U		equ	6
DB_PTR		equ	8		; .l animation step (+$22) / sequence entry (+$1C)
DB_X		equ	12		; .w anchor on the screen
DB_Y		equ	14
DB_ENTRY	equ	16
	endc
DL_NEXT		equ	0		; display list entry: .l next of the bucket
DL_LIST		equ	4		; .l command list
DL_KEY		equ	8		; .w line of its anchor, 1/16 px
DL_X		equ	10		; .w anchor
DL_Y		equ	12
DL_WHITE	equ	14		; .w drawn white (a hit enemy flashing)
DL_ENTRY	equ	16
DL_MAX		equ	192
WH_MAX		equ	160
FRONT_BANDS	equ	(PLAY_H+15)/16+1	; front_dirty (the last: below the play area)		; draw_white: tiles of one entry
DL_SHIFT	equ	6		; buckets of 4 px, from line -DL_BIAS * 4
DL_BIAS		equ	28
DL_BUCKETS	equ	112

INIT_LIVES	equ	3		; orig default (DIP: 2-4)
MAX_LIVES	equ	99		; orig cap
INVULN_TIME	equ	85		; after death (orig 100 at 59Hz)
INVULN_ENTRY	equ	54		; after fly-in (orig 64 at 59Hz)
SCORE_INC	equ	100		; basic enemy (orig 10 BCD; kept 100 for prototype)
EXTRA_LIFE_1	equ	50000		; first extra life threshold (orig default)
EXTRA_LIFE_N	equ	30000		; then every N (orig default)
FLOOR_GROUP	equ	VP_NPLANES*2	; ring group: planes 0-5 only (6 and 7 always 0; 4 planes: 0-3)
FLOOR_LINE	equ	52*FLOOR_GROUP	; ring line: 32 groups + 20 repeated (copies stay contiguous)
FLOOR_SHIFT	equ	FLOOR_LINE*256	; one pre-shifted ring buffer (256 lines)
FLOOR_TILE	equ	16*VP_NPLANES*2	; bytes per floor tile (planes only)
	ifne	(VP_NPLANES-4)*(VP_NPLANES-6)
	fail	"4 or 6 planes"
	endc
; GROUP_CLR reg, An: the planes of a 16-pixel group = reg (long), An to the next group
GROUP_CLR	macro
	rept	VP_NPLANES/2
	move.l	\1,(\2)+
	endr
	addq.l	#16-2*VP_NPLANES,\2
	endm
; GROUP_CPY As, Ad: the planes of a group copied (As: VP_NPLANES words), Ad to the next group
GROUP_CPY	macro
	rept	VP_NPLANES/2
	move.l	(\1)+,(\2)+
	endr
	addq.l	#16-2*VP_NPLANES,\2
	endm
	if VP_NPLANES=4			; floor cells built per tick while scrolling, at most (only those
FLOOR_BUDGET	equ	4		;  needed: 3 was too few with the camera at full speed sideways)
	else				; (224 lines, columns of 16 cells: 5 left a few images with holes)
FLOOR_BUDGET	equ	6
	endc
FLOOR_ABUDGET	equ	32		; animated cells built again per image
SCROLL_START16	equ	160*16		; a6+$A12 at a stage start (x16): fixed floors
FRONT_GROUP	equ	VP_NPLANES*2+2	; front layer ring group: planes 0-5, mask
FRONT_LINE	equ	32*FRONT_GROUP	; (no repeated groups: draw_front wraps)
FRONT_SHIFT	equ	FRONT_LINE*256
FRONT_BUDGET	equ	FLOOR_BUDGET	; front cells built per tick
LC_CLO		equ	0		; layer context (layer_init, layer_update):
LC_CHI		equ	2		;  built cells clo..chi x rlo..rhi, the job,
LC_RLO		equ	4		;  the view and cell routines
LC_RHI		equ	6
LC_JOB		equ	8
LC_JC		equ	10
LC_JR		equ	12
LC_JEND		equ	14
LC_VIEW		equ	16
LC_CELL		equ	20
PLAY_H		equ	VP_PLAY_H	; lines 0 to PLAY_H - 1: game; then 16: opaque HUD band
HUD_ROW1	equ	PLAY_H		; HUD rows (fix map rows 26, 27), columns of 8 px
HUD_ROW2	equ	PLAY_H+8
HUD_LIVES_COL	equ	8		; spare lives (5 at most)
HUD_SCORE_COL	equ	10		; score: last digit
HUD_BOMB_COL	equ	12		; bomb stock
HUD_HISCORE_COL	equ	23		; high score: last digit
HISCORE_INIT	equ	50000		; (shown by the original at start)
HUD_CREDIT_COL	equ	27		; CREDIT nn: columns 27-35 (fix row 28 in the MVS)
CREDITS_INIT	equ	0		; credits at start
CREDITS_MAX	equ	99
KEY_COIN	equ	$06		; key "5" (as MAME): a coin

	include	"pathvm.i"		; original object scripts (enemy slots: E_*)
	include	"weapons.i"		; player weapons (PO_*)
	include	"gameover.i"		; continue, game over scene
	include	"stageclr.i"		; end of a stage: fly-away, bonus, next stage
	include	"ending.i"		; the ending (stage 8)
	include	"ranking.i"		; the ranking, the name entry
	include	"intro.i"		; title screens, launch level
	include	"attract.i"
	include	"sammy.i"		; the Sammy intro (attract)
	include	"snd.i"			; sound: Z80 driver (snddrv.i), YM2610 on the DSP, requests

; pre_video (falcon.i, before any video change, in text mode): the data files are there,
; made for this program?  Else INSTALL.PRG makes them (the converter of the player's ROM
; set), then the game starts.  -> Z = 1: quit.
pre_video:
	ifd	DIRTY_ST		; (test: the free ST-RAM filled with a pattern first, as a real machine
	move.w	#0,-(sp)		;  after another program; Hatari starts with zeros)
	move.l	#-1,-(sp)
	move.w	#$44,-(sp)		; Mxalloc(-1, 0): the largest ST-RAM block
	trap	#1
	addq.l	#8,sp
	sub.l	#4096,d0
	ble.s	.dz
	move.l	d0,d3
	clr.w	-(sp)
	move.l	d3,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	beq.s	.dz
	move.l	d0,a0
	move.l	d0,a1
	lsr.l	#2,d3
	move.l	#$5a3c96e1,d1
.df:	move.l	d1,(a0)+
	rol.l	#3,d1
	subq.l	#1,d3
	bne.s	.df
	move.l	a1,-(sp)		; Mfree
	move.w	#$49,-(sp)
	trap	#1
	addq.l	#6,sp
.dz:
	endc
	move.l	basepage,a0		; command line: a "6" / "5" (VP.PRG's choice, or the player's): 60 / 50
	lea	$80(a0),a0		;  Hz; neither: the desktop's (falcon.i: desk_60)
	moveq	#0,d0
	move.b	(a0)+,d0
	bra.s	.cl
.cn:	move.b	(a0)+,d1
	cmp.b	#'5',d1
	bne.s	.c6
	move.w	#1,want_50
.c6:	cmp.b	#'6',d1
	bne.s	.cl
	move.w	#1,want_60
.cl:	dbra	d0,.cn
	bsr	data_check
	tst.w	d0
	bgt.s	.ok
	lea	install_g,a5		; its command line: G (no data), V (other version)
	beq.s	.run
	lea	install_v,a5
.run:	move.l	old_ssp,-(sp)		; user mode for the program run
	move.w	#$20,-(sp)
	trap	#1
	addq.l	#6,sp
	clr.l	-(sp)			; Pexec(0, INSTALL.PRG, command line, our environment)
	move.l	a5,-(sp)
	pea	install_name
	clr.w	-(sp)
	move.w	#$4b,-(sp)
	trap	#1
	lea	16(sp),sp
	move.l	d0,d7
	clr.l	-(sp)			; supervisor again
	move.w	#$20,-(sp)
	trap	#1
	addq.l	#6,sp
	move.l	d0,old_ssp
	tst.l	d7
	bpl.s	.ran
	pea	msg_noinst		; (no INSTALL.PRG: how to make the data)
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	move.w	#7,-(sp)
	trap	#1
	addq.l	#2,sp
	bra.s	.no
.ran:	bsr	data_check		; (it says by itself what went wrong)
	tst.w	d0
	bgt.s	.ok
.no:	moveq	#0,d0
	rts
.ok:	moveq	#1,d0
	rts

; data_check: d0.w = 1 the data files are those of this program, 0 no data, -1 of another
; version (DATA\VPID.DAT, 4 planes DATA\P4\VPID.DAT, written last: VP_ID).  Uses d0-d2/a0-a2, d6-d7.
data_check:
	clr.w	-(sp)			; Fopen
	pea	id_name
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bmi.s	.none
	move.w	d0,d7
	clr.l	id_read
	pea	id_read			; Fread
	move.l	#4,-(sp)
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d7,-(sp)		; Fclose
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	moveq	#1,d0
	cmp.l	#VP_ID,id_read
	beq.s	.x
	moveq	#-1,d0
.x:	rts
.none:	moveq	#0,d0
	rts

; tick_rate: one tick per VBL at 60 Hz (tick60): one original frame per tick and per image, no
; double step (59.185 original frames on 50 ticks: one tick in five moved by two); 1.4 % faster
; than the original.  For a display at 60 Hz (measured) and a machine that follows: a 68040 /
; 68060, or asked for (want_60).  Else 50 Hz ticks, as before.  Not on a TT.  Uses d0-d2.
tick_rate:
	tst.w	machine_tt
	bne.s	.x
	tst.w	vbl_60
	beq.s	.x
	tst.w	want_60
	bne.s	.m
	if VP_NPLANES=6			; (an NTSC desktop kept: VP6 at 60 ticks, VP4 at 50 ticks, as in VGA)
	tst.w	desk_60
	bne.s	.m
	endc
	cmp.w	#40,cpu_type
	blo.s	.x
.m:	move.l	vbl_measured,d0		; (RGB: measured by falcon.i; not in VGA)
	bne.s	.t
	move.l	$462.w,d1		; 25 VBLs on the 200 Hz counter: 83 at 60 Hz
.a:	cmp.l	$462.w,d1
	beq.s	.a
	move.l	$4ba.w,d2
	move.l	$462.w,d1
	add.l	#25,d1
.b:	cmp.l	$462.w,d1
	bhi.s	.b
	move.l	$4ba.w,d0
	sub.l	d2,d0
.t:	cmp.l	#81,d0			; (another rate, an SVGA mode: the 200 Hz counter's ticks)
	blo.s	.x
	cmp.l	#86,d0
	bhi.s	.x
	move.w	#1,tick60
.x:	rts

	section	data
	if VP_NPLANES=4			; (INSTALL.PRG's command line: 4 the 4-plane files)
id_name:	dc.b	"DATA",92,"P4",92,"VPID.DAT",0
install_g:	dc.b	2,"G4",13,0
install_v:	dc.b	2,"V4",13,0
	else
id_name:	dc.b	"DATA",92,"VPID.DAT",0
install_g:	dc.b	1,"G",13,0
install_v:	dc.b	1,"V",13,0
	endc
install_name:	dc.b	"INSTALL.PRG",0
msg_noinst:	dc.b	27,"EThe game data (folder DATA) are missing",13,10
		dc.b	"and INSTALL.PRG, which makes them from",13,10
		dc.b	"your own MAME ROM set, is not here.",13,10
		dc.b	"See README.TXT.   Press a key.",13,10,0
	even
	section	bss
id_read:	ds.l	1
	section	text

main:
	bsr	tick_rate
	ifd	CACHES_ON		; (test: the 68030's instruction and data caches on, data
	cmp.w	#40,cpu_type		;  with write allocation; given back at the end)
	bhs.s	.cno
	movec	cacr,d0
	move.l	d0,cacr_saved
	or.w	#$2101|$0808,d0
	movec	d0,cacr
.cno:
	endc
	bsr	install_ikbd
	bsr	ikbd_resync		; (the joysticks' state from the start: ikbd.i)
	move.l	#vp_controls,cmd_poll
	ifd	START_PAL
	move.w	#START_PAL,cur_pal
	endc
	move.l	palette_addr,a0
	lea	pal_saved,a1
	move.w	#255,d0
.ps:	move.l	(a0)+,(a1)+
	dbra	d0,.ps

	move.l	a6,screen_front
	move.l	#SCR_SIZE,d0
	move.l	vga_margin,d1
	bsr	alloc_margin_tt
	beq	.memory
	move.l	d0,screen_back
	move.l	#SCR_SIZE,d0		; triple buffering: a third screen
	move.l	vga_margin,d1
	bsr	alloc_margin_tt
	beq	.memory
	move.l	d0,screen_shown		; (not shown: free at the first image)
	lea	screen_front,a1		; clear them: planes 6-7 are never drawn
	moveq	#2,d2
.clr:	move.l	(a1)+,a0
	move.w	#SCR_SIZE/16-1,d1
	moveq	#0,d0
.clr2:	move.l	d0,(a0)+
	move.l	d0,(a0)+
	move.l	d0,(a0)+
	move.l	d0,(a0)+
	dbra	d1,.clr2
	dbra	d2,.clr
	move.l	$466.w,d0
	subq.l	#1,d0
	move.l	d0,show_vbl

	move.w	#3,-(sp)
	move.l	#VP_SIZE,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	beq	.memory
	move.l	d0,buffer

	ifd	RENDER_MODE
	move.w	#3,-(sp)		; 16 pre-shifted floor ring buffers
	move.l	#FLOOR_SHIFT*16,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	beq	.memory
	move.l	d0,floor_buf
	move.w	#3,-(sp)		; 16 pre-shifted front layer ring buffers
	move.l	#FRONT_SHIFT*16,-(sp)	;  (area 6)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	beq	.memory
	move.l	d0,front_buf
	endc

	lea	name_dat,a0		; the common data, after the stage area
	move.l	buffer,a1
	add.l	#VP_STG_MAX,a1
	bsr	lzb_load
	bmi	.file
	ifd	RENDER_MODE
	move.l	buffer,a0		; the tables of the original (vptab.i), made for
	add.l	#VP_TABLES,a0		;  this program?
	lea	vp_tables,a1
	move.w	#VP_TABLES_SIZE/2-1,d0
.tab:	move.w	(a0)+,(a1)+
	dbra	d0,.tab
	cmp.l	#VP_ID,vp_id
	bne	.ident
	endc
	moveq	#1,d0			; stage 1 (the title screens show its floor)
	ifd	STAGE
	moveq	#STAGE,d0		; (test: the game starts at stage STAGE)
	endc
	bsr	stage_load
	bmi	.file

	; set the palette from the data
	bsr	vsync
	move.l	buffer,a0
	add.l	#VP_PAL,a0
	move.l	palette_addr,a1
	move.w	#255,d0
.pp:	move.l	(a0)+,(a1)+
	dbra	d0,.pp

	clr.l	cur_page
	bsr	set_palette
	ifd	RENDER_MODE
	move.w	#PL_V0,pl_v		; player start (measured in MAME)
	clr.w	pl_u
	bsr	stage_floor
	move.l	#VP_FLOOR_Y0*16,floor_y0_16
	move.w	#FLOOR_BUDGET,floor_budget
	move.l	buffer,d0
	add.l	#VP_ROM-VP_ROM_BASE,d0
	move.l	d0,vm_rombias
	move.l	buffer,d0
	add.l	#VP_TRIG,d0
	move.l	d0,vm_trig
	ifd	VMTEST
	bsr	vm_selftest
	bra	.end
	endc
	bsr	pal_vbl_on		; (the palette changed at the VBL of its picture)
	ifnd	NOSOUND
	bsr	snd_init		; (the original's sound: DSP, driver; Falcon only)
	endc
	bsr	rank_init		; (the ranking at power on: its first score)
	ifnd	SKIP_TITLE
	ifnd	LAUNCHTEST
	bsr	sm_build		; (the Sammy intro's logo, pre-shifted: after the sound's memory)
	endc
	endc
	move.l	rank_tab,hiscore
	move.w	#CREDITS_INIT,credits
	ifd	CONTTEST
	move.w	#1,credits
	endc
	ifd	LAUNCHTEST		; (test: the launch at once)
	bsr	launch_begin
	else
	ifd	SKIP_TITLE		; (test variants: the game at once)
	bsr	new_game		; (READY, the ship flies in)
	else
	bsr	title_begin
	endc
	endc
	ifd	BENCH			; (bench: the game picture at once)
	sf	blackout
	clr.w	game_state
	endc
	ifd	PROFILE			; (the sampling of the real machine: Timer A, ~2 kHz)
	pea	prof_irq		; Xbtimer(A, /64, 19, vector): 2457600 / 64 / 19 = 2021 Hz
	move.w	#19,-(sp)
	move.w	#5,-(sp)
	clr.w	-(sp)
	move.w	#31,-(sp)
	trap	#14
	lea	12(sp),sp
	endc
	endc
	bsr	clock50
	move.l	d0,last

	ifd	BENCH
	move.l	$4ba.w,bench_start
	moveq	#99,d7
.bl:	move.l	screen_front,a0
	bsr	draw
	dbra	d7,.bl
	move.l	$4ba.w,d0
	sub.l	bench_start,d0
	move.l	d0,bench_ticks
	bsr	bench_print
	bra	.end
	endc

.loop:
	ifd	FREEZE
	addq.l	#1,frames
	cmp.l	#FREEZE,frames
	bls.s	.fg
	ifd	DRAWBENCH		; (frozen: 50 draws of this image timed)
	move.l	$4ba.w,d0
	moveq	#49,d7
.dbl:	move.l	screen_back,a6
	ifd	FLOORONLY
	bsr	draw_floor
	else
	move.l	a6,a0
	bsr	draw
	endc
	ifd	DRAWLOOP
	moveq	#49,d7
	endc
	dbra	d7,.dbl
	move.l	$4ba.w,d1
	sub.l	d0,d1
	move.l	d1,bench_ticks
	bra	.end
	endc
.frozen:	bsr	vsync
	tst.b	keys+KEY_ESC
	beq.s	.frozen
	bra	.end
.fg:	moveq	#1,d1
	else
	bsr	clock50
	move.l	d0,d1
	sub.l	last,d1
	move.l	d0,last
	moveq	#MAX_TICKS,d2
	add.w	tick60,d2		; (as long at 60 Hz)
	cmp.l	d2,d1
	bls.s	.nt
	move.l	d2,d1
.nt:
	endc
	subq.w	#1,d1
	bmi.s	.render
	ifd	PERF
	move.l	$4ba.w,perf_mark
	endc
.tick:	bsr	logic
	dbra	d1,.tick
	ifd	PERF
	lea	perf_logic,a0
	bsr	perf_add
	endc
	tst.w	quit
	bne	.end

.render:
	ifd	PERF
	move.l	$4ba.w,perf_mark
	endc
	move.l	screen_back,a0
	bsr	draw
	ifd	PERF
	lea	perf_draw,a0
	bsr	perf_add
	bsr	perf_frame
	endc
	; triple buffering: screen_front was queued last; once a VBL has shown it
	; (wait only when none has passed yet), the image drawn is queued and the
	; screen shown before screen_front becomes free for the next one
	move.l	$466.w,d0
	cmp.l	show_vbl,d0
	bne.s	.shown
	bsr	vsync
.shown:	move.l	screen_back,a0
	bsr	show_screen
	move.l	$466.w,show_vbl
	bsr	pal_queue		; (a new palette: shown with this picture)
	move.l	screen_shown,d0		; free: the one shown until now
	move.l	screen_front,screen_shown
	move.l	screen_back,screen_front
	move.l	d0,screen_back
	bra	.loop

.memory:
	move.l	#msg_memory,exit_msg
	bra.s	.fail
.ident:
	move.l	#msg_ident,exit_msg
	bra.s	.fail
.file:
	move.l	#msg_file,exit_msg
.fail:	move.w	#1,exit_wait		; (a key, before the desktop redraws the screen)
.end:
	ifd	PROFILE			; the sampling stopped (Jdisint 13), its histogram -> PROF.DAT
	sf	prof_on
	move.w	#13,-(sp)
	move.w	#26,-(sp)
	trap	#14
	addq.l	#4,sp
	bsr	prof_write
	endc
	ifd	NEED_PRINT		; measures: shown on the desktop after the exit, then a key
	ifd	PERF			;  (real machine: time to read them; Hatari: --conout 2)
	bsr	perf_print
	endc
	ifd	SMBENCH
	lea	smbench_hdr,a0
	bsr	out_str
	move.l	bench_ticks,d0		; 50 drawings: ms per drawing x 10 = ticks of 5 ms
	bsr	out_fix1
	lea	ms_img,a0
	bsr	out_str
	endc
	ifd	DRAWBENCH
	lea	drawbench_hdr,a0
	bsr	out_str
	move.l	bench_ticks,d0		; (the same)
	bsr	out_fix1
	lea	ms_img,a0
	bsr	out_str
	endc
	tst.l	msg_end
	beq.s	.nomsg
	move.l	#msg_out,exit_msg
	bsr	res_append		; (also added to RESULTS.TXT)
	bsr	res_batch		; run by RUNALL.PRG (command line "B"): no key
	bne.s	.nomsg
	move.w	#1,exit_wait
.nomsg:
	endc
	ifnd	NOSOUND
	bsr	snd_exit
	endc
	bsr	pal_vbl_off
	lea	pal_saved,a0
	move.l	palette_addr,a1
	move.w	#255,d0
.pr:	move.l	(a0)+,(a1)+
	dbra	d0,.pr
	bsr	remove_ikbd
	ifd	CACHES_ON
	cmp.w	#40,cpu_type
	bhs.s	.cnx
	move.l	cacr_saved,d0
	or.w	#$0808,d0
	movec	d0,cacr
.cnx:
	endc
	rts

; --------------------------------------------------------------------------
; Logic: one tick.  Left/Right = page, Up/Down = palette, Esc = quit.
; --------------------------------------------------------------------------
logic:
	movem.l	d0-d1,-(sp)
	ifd	AUTOTEST
	moveq	#0,d0
	move.l	tick,d1
	cmp.l	#50,d1
	blo.s	.cmd
	bset	#JOY_RIGHT,d0
	bset	#JOY_FIRE,d0
	else
	ifd	STILLTEST		; (test: still ship, no fire, as the MAME
	moveq	#0,d0			;  captures: their fire field was never found)
	ifd	STILLFIRE		; (fire on 4 original frames / off 4, as the
	move.w	ng_count,d1		;  MAME scripts)
	btst	#2,d1
	beq.s	.cmd
	bset	#JOY_FIRE,d0
	endc
	else
	bsr	controls_read
	endc
	endc
	ifd	STICKTEST
	move.l	tick,d1			; scripted stick (test of the camera)
	lea	stick_script,a1
.sts:	cmp.w	(a1),d1
	blo.s	.stg
	addq.l	#4,a1
	bra.s	.sts
.stg:	move.w	2(a1),d1
	and.w	#$FFF0,d0
	or.w	d1,d0
	move.l	tick,d1		; fire: pressed every other 2 ticks, held
	cmp.l	#STICK_CHARGE0,d1	; (charge) in [STICK_CHARGE0, STICK_CHARGE1)
	blo.s	.stp
	cmp.l	#STICK_CHARGE1,d1
	blo.s	.stf
.stp:	btst	#1,d1
	beq.s	.stb
.stf:	bset	#JOY_FIRE,d0
.stb:	lea	stick_bombs,a1		; bomb button at given ticks
.stbl:	move.w	(a1)+,d2
	bmi.s	.stbe
	cmp.w	d2,d1
	bne.s	.stbl
	bset	#JOY_BOMB,d0
.stbe:
	ifd	ITEMTEST
	moveq	#5,d2
	cmp.l	#ITEMTEST_SHIELD,d1	; (test: a shield, the options)
	beq.s	.itg
	moveq	#4,d2
	cmp.l	#ITEMTEST_OPT,d1
	bne.s	.itt
.itg:	movem.l	d0-d1,-(sp)
	move.w	d2,d1
	bsr	give_item
	movem.l	(sp)+,d0-d1
.itt:
	endc
	endc
.cmd:
	ifd	QUITTEST		; (test: quits by itself after QUITTEST ticks)
	addq.l	#1,qt_count
	cmp.l	#QUITTEST,qt_count
	blo.s	.qt
	move.w	#1,quit
.qt:
	endc
	tst.b	keys+KEY_ESC
	beq.s	.noesc
	move.w	#1,quit
.noesc:	move.b	keys+KEY_COIN,d1	; a coin: one credit more
	beq.s	.nocoin
	tst.b	coin_key
	bne.s	.nocoin
	cmp.w	#CREDITS_MAX,credits
	bhs.s	.nocoin
	addq.w	#1,credits
	st	snd_coin		; (the coin jingle: $100109)
.nocoin:	move.b	d1,coin_key
	ifd	RENDER_MODE
	; Original frames to run this tick (59.185 Hz values on 50 Hz ticks)
	st	tick_50
	tst.w	tick60			; 60 Hz ticks: one each; the 50 Hz counts (the waves' ticks,
	beq.s	.ng50			;  invulnerability, explosions) at their rate by tick_50
	move.l	tick_acc,d2
	add.l	#50000,d2
	cmp.l	#NG_RATE,d2
	scc	tick_50
	blo.s	.ta
	sub.l	#NG_RATE,d2
.ta:	move.l	d2,tick_acc
	moveq	#1,d5
	move.l	ng_acc,d2		; (constant: launch_lerp)
	bra.s	.ngd
.ng50:	move.l	ng_acc,d2
	add.l	#NG_RATE,d2
	moveq	#0,d5
.ngl:	cmp.l	#50000,d2
	blo.s	.ngd
	sub.l	#50000,d2
	addq.w	#1,d5
	bra.s	.ngl
.ngd:	move.l	d2,ng_acc
	move.w	d5,ng_frames
	add.w	d5,ng_count
	move.w	d5,d2			; the sound requests: one sender step per original frame
	bra.s	.sndd
.snd:	bsr	snd_tick
.sndd:	dbra	d2,.snd
	tst.b	pl_dead			; (dead: no control; but the name entry after
	beq.s	.alive			;  the last ship lost takes them)
	cmp.w	#GS_NAME,game_state
	beq.s	.alive
	moveq	#0,d0
.alive:
	ifd	CLEARTEST		; (test: the stage cleared at a given stage tick)
	cmp.w	#CLEARTEST,stage_tick
	bne.s	.nct
	tst.w	game_state
	bne.s	.nct
	st	stage_clear
.nct:
	endc
	ifd	DIETEST			; (test: a death at a given stage tick)
	cmp.w	#DIETEST,stage_tick
	bne.s	.ndt
	tst.w	game_state
	bne.s	.ndt
	bsr	weapons_death
	bsr	death_start
.ndt:
	endc
	tst.b	demo_on			; (a demo: its own controls)
	beq.s	.nodm
	moveq	#0,d0
.nodm:	bsr	game_flow		; end of game: the game frozen?
	bne	.gfskip

	; --- Ship roll (orig +$46): driven by the lateral (u) component of the stick ---
	moveq	#0,d3			; lateral direction: right/down +1, left/up -1
	btst	#JOY_RIGHT,d0
	beq.s	.tl1
	addq.w	#1,d3
.tl1:	btst	#JOY_DOWN,d0
	beq.s	.tl2
	addq.w	#1,d3
.tl2:	btst	#JOY_LEFT,d0
	beq.s	.tl3
	subq.w	#1,d3
.tl3:	btst	#JOY_UP,d0
	beq.s	.tl4
	subq.w	#1,d3
.tl4:	add.w	d3,d3
	lea	tilt_step,a1
	move.w	4(a1,d3.w),d3		; 4 x lateral speed (0, +-60, +-84)
	move.w	d5,d4
	bra.s	.tlin
.tlfr:	tst.b	demo_on			; (a demo: the controls of each frame)
	beq.s	.tlnd
	bsr	demo_tilt
.tlnd:	move.w	tilt,d2
	tst.w	d3
	bne.s	.tlacc
	tst.w	d2			; no lateral move: back towards level
	beq.s	.tlset
	bmi.s	.tlneg
	sub.w	#TILT_DECAY,d2
	bpl.s	.tlset
	moveq	#0,d2
	bra.s	.tlset
.tlneg:	add.w	#TILT_DECAY,d2
	bmi.s	.tlset
	moveq	#0,d2
	bra.s	.tlset
.tlacc:	add.w	d3,d2
	cmp.w	#TILT_MAX,d2
	ble.s	.tlc1
	move.w	#TILT_MAX,d2
.tlc1:	cmp.w	#-TILT_MAX,d2
	bge.s	.tlset
	move.w	#-TILT_MAX,d2
.tlset:	move.w	d2,tilt
	addq.b	#1,ship_anim		; engine cycle (orig +$48): 0..11
	cmp.b	#12,ship_anim
	blo.s	.tlin
	clr.b	ship_anim
.tlin:	dbra	d4,.tlfr
	; frame: roll band (tilt+128)/256 in -4..4; level and full bands cycle the engine
	move.w	tilt,d2
	add.w	#128,d2
	asr.w	#8,d2
	lea	ship_tilt_frames+4,a1
	moveq	#0,d3
	move.b	(a1,d2.w),d3
	bpl.s	.tlfix
	and.w	#$7F,d3
	moveq	#0,d2
	move.b	ship_anim,d2
	lsr.w	#2,d2
	addq.w	#2,d3
	sub.w	d2,d3			; base + 2 - anim/4
.tlfix:	move.w	d3,ship_frame

	; --- Player motion and camera, per original frame (tools-py/vp_camera.py) ---
	move.w	lat16,lat_tick		; lateral camera at the start of the tick
	moveq	#0,d2			; stick -> index in pl_stick ($95F2 / $9602)
	btst	#JOY_UP,d0
	beq.s	.su
	bset	#0,d2
.su:	btst	#JOY_DOWN,d0
	beq.s	.sd
	bset	#1,d2
.sd:	btst	#JOY_LEFT,d0
	beq.s	.sl
	bset	#2,d2
.sl:	btst	#JOY_RIGHT,d0
	beq.s	.sr
	bset	#3,d2
.sr:	lea	pl_stick_idx,a1
	move.b	(a1,d2.w),d2
	lea	pl_stick,a1
	movem.w	(a1,d2.w),d6-d7		; d6 = dv, d7 = du
	move.l	d0,-(sp)
	move.w	ng_frames,d4
	bra	.plin
.plfr:	tst.b	demo_on			; (a demo: the controls of each frame)
	beq.s	.plnd
	move.w	ng_frames,d1
	subq.w	#1,d1
	sub.w	d4,d1
	bsr	demo_controls
	bsr	stick_index
	movem.w	(a1,d2.w),d6-d7
.plnd:	cmp.w	#GS_ENDING,game_state	; the ending: its scene, no weapons
	bne.s	.plnen
	bsr	ending_frame
	bra.s	.plin
.plnen:	cmp.w	#GS_FLYOUT,game_state	; flying away, flying in: no control,
	bne.s	.plnfo			;  no camera follow
	bsr	flyout_frame
	bra.s	.plw
.plnfo:	cmp.w	#GS_CLEAR,game_state
	beq.s	.plnf
	cmp.w	#GS_RESTART,game_state
	blo.s	.plnf
	bsr	flyin_frame
	bra.s	.plw
.plnf:	bsr	player_frame
.plw:	bsr	weapons_frame		; (d0: controls)
.plin:	dbra	d4,.plfr
	move.w	pl_u,d2			; ship anchor X = (u+v)/16, Y = Y0 - (v-u)/32
	move.w	pl_v,d3
	move.w	d3,vm_pv
	move.w	d2,vm_pu
	move.w	d3,d4
	add.w	d2,d4
	asr.w	#4,d4
	sub.w	#VP_SHIP_AX,d4
	move.w	d4,player_x
	sub.w	d2,d3
	asr.w	#1,d3
	neg.w	d3
	add.w	#VP_SCREEN_Y0*16,d3
	asr.w	#4,d3
	sub.w	#VP_SHIP_AY,d3
	move.w	d3,player_y
	; objects follow the lateral camera (u += a6+$A0C each frame)
	ifd	DEMOLOG
	bsr	demolog_tick
	endc
	move.w	lat_tick,d2
	sub.w	lat16,d2
	beq.s	.nolat
	lea	enemy_data,a1
	moveq	#ENEMY_MAX-1,d3
.latc:	add.w	d2,E_U(a1)
	lea	ENEMY_ENTRY(a1),a1
	dbra	d3,.latc
	lea	eshot_data,a1
	moveq	#ESHOT_MAX-1,d3
.lats:	add.w	d2,E_U(a1)
	lea	ENEMY_ENTRY(a1),a1
	dbra	d3,.lats
	ifd	VP_DEBRIS
	lea	debris_pool,a1		; explosions (a6+$A0C; not the sequences)
	moveq	#DB_MAX-1,d3
.latd:	cmp.b	#4,DB_STATE(a1)
	bne.s	.latdn
	add.w	d2,DB_U(a1)
.latdn:	lea	DB_ENTRY(a1),a1
	dbra	d3,.latd
	endc
	lea	shot_pool,a1		; shots, bomb links, missiles (not bomb W)
	moveq	#SHOT_MAX+BOMB_SLOTS-1,d3
.latw:	tst.b	PO_LAT(a1)
	beq.s	.latn
	add.w	d2,PO_U(a1)
.latn:	lea	PO_ENTRY(a1),a1
	dbra	d3,.latw
.nolat:	bsr	cam_view
	move.l	d3,cam_fy16
	move.l	d2,cam_fx16
	bsr	floor_update
	tst.l	front_ptr
	beq.s	.nfu
	bsr	front_update
.nfu:
	move.w	ng_frames,d0
	bsr	floor_animate
	move.l	(sp)+,d0		; (d0: controls, still needed by the fire button)

	; --- Enemy logic ---
	move.b	hit_tnext,hit_toggle	; ($CD2A: the alternate tests start on the other
	btst	#0,ng_frames+1		;  parity each original frame, whatever the
	beq.s	.htev			;  objects' count; two frames: each object runs
	eori.b	#$81,hit_tnext		;  both in a row, one of them tested)
.htev:
	ifd	OPT_HIT			; (variant: the colliders' box, for obj_hit)
	bsr	hit_union
	endc
	move.w	ng_frames,d5

	; Run the objects once per original frame: each first part, then its parts
	; (composites, state 3 $D3B4: parts kept at an offset from the first part)
	lea	enemy_data,a0
	moveq	#ENEMY_MAX-1,d1
.emov:	tst.w	E_ACT(a0)
	beq	.enxt
	tst.l	E_PARENT(a0)
	bne	.enxt
	cmp.w	#ITEM_HELD,E_SUB(a0)	; item held by its capsule: placed by it
	beq	.enxt
	cmp.w	#ITEM_BONUS,E_SUB(a0)	; bonus score shown ($DDEA): no motion
	bne.s	.enob
	sub.w	d5,E_SPIN(a0)
	bgt	.enxt
	clr.w	E_ACT(a0)
	bra	.enxt
.enob:	move.w	d5,d3
	bra.s	.ein
.estp:	btst	#VF_KILL,E_VFLAGS(a0)	; removed by its script (op $31, at the
	beq.s	.enk			;  hit test $CDC6 -> $CF62)
	bsr	kill_chain
	bra	.enxt
.enk:	movem.l	d1/d3/d5,-(sp)		; (free item, $DCBC: its v += a6+$A0A is
	bsr	vm_frame_raw		; overwritten by the floor motion)
	movem.l	(sp)+,d1/d3/d5
	tst.l	E_CHILD(a0)
	beq.s	.estat
	bsr	run_parts
.estat:	bsr	obj_state
	ifd	KILLTEST		; (test: each object with hit points is
	tst.w	E_HP(a0)		;  destroyed left of column KILLTEST: death
	beq.s	.nokt			;  paths, debris)
	btst	#VF_DYING,E_VFLAGS(a0)
	bne.s	.nokt
	cmp.w	#KILLTEST,E_X(a0)
	bgt.s	.nokt
	cmp.w	#16,E_X(a0)
	blt.s	.nokt
	cmp.w	#16,E_Y(a0)
	blt.s	.nokt
	cmp.w	#PLAY_H-14,E_Y(a0)
	bgt.s	.nokt
	move.l	a1,-(sp)
	move.l	a0,a1
	bsr	destroy_part
	move.l	(sp)+,a1
	tst.w	E_ACT(a0)
	beq	.enxt
.nokt:
	endc
	bsr	obj_hit_chain		; hits ($CDC6), the parts too
	tst.w	E_ACT(a0)
	beq	.enxt
.ein:	dbra	d3,.estp
	move.w	E_KIND(a0),d2		; removal ($CF62): v range of the state handler,
	lsl.w	#KT_SHIFT,d2		; world u in -$1000..$1000 (states 1, 3)
	lea	kind_table,a2
	add.w	d2,a2
	move.w	E_V(a0),d2
	cmp.w	KT_VMIN(a2),d2
	blt.s	.ekill
	cmp.w	KT_VMAX(a2),d2
	bge.s	.ekill
	tst.b	KT_UCHK(a2)
	beq.s	.enxt
	move.w	E_U(a0),d2
	add.w	lat16,d2
	cmp.w	#-$1000,d2
	blt.s	.ekill
	cmp.w	#$1000,d2
	blt.s	.enxt
.ekill:	bsr	kill_chain
.enxt:	lea	ENEMY_ENTRY(a0),a0
	dbra	d1,.emov
	ifd	VP_DEBRIS		; the debris, once per original frame ($E976)
	move.w	ng_frames,d3
	bra.s	.dbin
.dbfr:	moveq	#-CAMERA_DV,d0		; (a6+$A0A: they move with the floor)
	bsr	debris_frame
.dbin:	dbra	d3,.dbfr
	bsr	debris_place
	endc

	; Display of every part: frame (set index; frames outside the graphic keep
	; the last one) and anchor X = (u+v)/16, Y = Y0 - (v-u)/32, rounded relative
	; to the floor camera ((pos16 + floor16) / 16 - floor16 / 16): a still object
	; keeps the same offset in pixels from the floor
	lea	enemy_data,a0
	moveq	#ENEMY_MAX-1,d1
.edsp:	tst.w	E_ACT(a0)
	beq	.ednx
	move.w	E_KIND(a0),d2
	lsl.w	#KT_SHIFT,d2
	lea	kind_table,a2
	add.w	d2,a2
	bsr	vm_shown		; frame field (1-based, 0 none)
	subq.w	#1,d0
	bmi.s	.enof
	cmp.w	KT_NFR(a2),d0
	bhs.s	.epos
	move.b	d0,E_FRAME(a0)
	bra.s	.epos
.enof:	st	E_FRAME(a0)
.epos:	move.w	E_U(a0),d2
	move.w	E_V(a0),d3
	move.w	d3,d4
	add.w	d2,d4			; x16 = u+v
	ext.l	d4
	move.l	cam_fx16,d6
	add.l	d6,d4
	asr.l	#4,d4
	asr.l	#4,d6
	sub.l	d6,d4
	sub.w	d2,d3			; y16 = 16 Y0 - (v-u)/2
	asr.w	#1,d3
	neg.w	d3
	add.w	#VP_SCREEN_Y0*16,d3
	ext.l	d3
	move.l	cam_fy16,d6
	add.l	d6,d3
	asr.l	#4,d3
	asr.l	#4,d6
	sub.l	d6,d3
	move.w	d4,E_X(a0)
	move.w	d3,E_Y(a0)
.ednx:	lea	ENEMY_ENTRY(a0),a0
	dbra	d1,.edsp

	; Stage waves: spawn every entry whose tick has come (orig: $DF5E)
	move.l	wave_ptr,a1
.wnext:	move.w	(a1),d2
	cmp.w	#$7FFF,d2
	bne.s	.wlive
	bra	.wdone			; end of the table (the end: stageclr.i)
.wlive:	cmp.w	stage_tick,d2
	bhi	.wdone
	bsr	spawn_wave
	lea	WAVE_ENTRY(a1),a1
	bra	.wnext
.wdone:	move.l	a1,wave_ptr
	tst.l	secw_ptr		; a stage with sections: the B list of the
	beq.s	.wbx			;  section, ticks from its start ($DF84)
	move.l	secw_ptr,a1
	move.w	stage_tick,d3
	sub.w	secw_base,d3
.wbn:	move.w	(a1),d2
	cmp.w	#$7FFF,d2
	beq.s	.wbd
	cmp.w	d3,d2
	bhi.s	.wbd
	bsr	spawn_wave
	lea	WAVE_ENTRY(a1),a1
	bra.s	.wbn
.wbd:	move.l	a1,secw_ptr
.wbx:	tst.b	tick_50
	beq.s	.wend
	addq.w	#1,stage_tick
.wend:

.dinv:	tst.w	invuln
	beq.s	.iend
	tst.b	tick_50
	beq.s	.iend
	subq.w	#1,invuln
.iend:
	; --- Items: contact with the player ($BACE), then $AA00 ---
	lea	enemy_data,a0
	moveq	#ENEMY_MAX-1,d1
.itm:	tst.w	E_ACT(a0)
	beq.s	.itnx
	cmp.w	#ITEM_FREE,E_SUB(a0)
	bne.s	.itnx
	tst.b	pl_dead
	bne.s	.itnx
	bsr	item_touch
	beq.s	.itnx
	bsr	item_take
.itnx:	lea	ENEMY_ENTRY(a0),a0
	dbra	d1,.itm
	; --- Enemy shots (orig $ECA6), once per original frame ---
	lea	eshot_data,a0
	moveq	#ESHOT_MAX-1,d1
.sht:	tst.w	E_ACT(a0)
	beq.s	.shnx
	move.w	ng_frames,d3
	bra.s	.shin
.shst:	bsr	eshot_frame
	tst.w	E_ACT(a0)
	beq.s	.shnx
.shin:	dbra	d3,.shst
	move.b	E_FIELD(a0),d0		; frame field (1-based) -> set index
	subq.b	#1,d0
	move.b	d0,E_FRAME(a0)
	move.w	E_U(a0),d2		; anchor X = (u+v)/16, Y = Y0 - (v-u)/32
	move.w	E_V(a0),d3
	move.w	d3,d4
	add.w	d2,d4
	asr.w	#4,d4
	move.w	d4,E_X(a0)
	sub.w	d2,d3
	asr.w	#1,d3
	neg.w	d3
	add.w	#VP_SCREEN_Y0*16,d3
	asr.w	#4,d3
	move.w	d3,E_Y(a0)
.shnx:	lea	ENEMY_ENTRY(a0),a0
	dbra	d1,.sht

	; --- Explosion timers ---
	tst.b	tick_50
	beq.s	.gfskip
	lea	expl_data,a0
	moveq	#EXPL_MAX-1,d1
.xtck:	tst.w	4(a0)
	beq.s	.xnxt
	subq.w	#1,4(a0)
.xnxt:	addq.l	#EXPL_ENTRY,a0
	dbra	d1,.xtck
.gfskip:

	else
	; --- Page / palette navigation ---
	btst	#JOY_RIGHT,d0
	beq.s	.nr
	tst.w	nav_delay
	bne	.dec
	move.l	cur_page,d1
	addq.l	#1,d1
	cmp.l	#VP_PAGES,d1
	blo.s	.sp
	moveq	#0,d1
.sp:	move.l	d1,cur_page
	move.w	#10,nav_delay
	bra	.dec
.nr:
	btst	#JOY_LEFT,d0
	beq.s	.nol
	tst.w	nav_delay
	bne	.dec
	move.l	cur_page,d1
	subq.l	#1,d1
	bpl.s	.sp2
	move.l	#VP_PAGES-1,d1
.sp2:	move.l	d1,cur_page
	move.w	#10,nav_delay
	bra	.dec
.nol:
	ifnd	SPRITE_MODE
	btst	#JOY_UP,d0
	beq.s	.nou
	tst.w	nav_delay
	bne	.dec
	move.w	cur_pal,d1
	addq.w	#1,d1
	cmp.w	#VP_NPALS,d1
	blo.s	.pu
	moveq	#0,d1
.pu:	move.w	d1,cur_pal
	bsr	set_palette
	move.w	#10,nav_delay
	bra	.dec
.nou:
	btst	#JOY_DOWN,d0
	beq.s	.nod
	tst.w	nav_delay
	bne	.dec
	move.w	cur_pal,d1
	subq.w	#1,d1
	bpl.s	.pd
	move.w	#VP_NPALS-1,d1
.pd:	move.w	d1,cur_pal
	bsr	set_palette
	move.w	#10,nav_delay
	bra.s	.dec
.nod:
	endc
	endc
	clr.w	nav_delay
	bra.s	.done
.dec:
	tst.w	nav_delay
	beq.s	.done
	subq.w	#1,nav_delay
.done:
	addq.l	#1,tick
	movem.l	(sp)+,d0-d1
	rts

; vp_controls (cmd_poll): controls_now + JOY_BOMB (button B: joypad B, Alt or
; Left Shift)
vp_controls:
	bsr	controls_now
	btst	#PAD_B,pad_buttons
	bne.s	.b
	tst.b	keys+KEY_ALT
	bne.s	.b
	tst.b	keys+KEY_LSHIFT
	beq.s	.n
.b:	bset	#JOY_BOMB,d0
.n:	rts

; set_palette: copy cur_pal palette (1024 bytes) to Videl
set_palette:
	movem.l	d0/a0-a1,-(sp)
	move.w	cur_pal,d0
	mulu	#1024,d0
	move.l	buffer,a0
	add.l	#VP_PAL,a0
	add.l	d0,a0
	move.l	palette_addr,a1
	move.w	#255,d0
.cp:	move.l	(a0)+,(a1)+
	dbra	d0,.cp
	ifd	VP_HUD_RASTER		; (the HUD band's entries)
	lea	hud_pal,a0
	move.l	palette_addr,a1
	lea	HR_BASE*4(a1),a1
	moveq	#15,d0
.hp:	move.l	(a0)+,(a1)+
	dbra	d0,.hp
	endc
	movem.l	(sp)+,d0/a0-a1
	rts

	ifd	VP_SECTIONS
; sec_check: palettes per section of the stage (4 planes, tools-py/make_vp.py PAL_SECTIONS): the
; section of the camera (the last whose floor x16 threshold, SH_SECTAB, is reached; the floor at half
; speed: half the camera) has its palette copied into the game palette (VP_PAL), faded again at the
; level applied when it is the one faded (pal_base).  Preserves all registers.
sec_check:
	movem.l	d0-d2/a0-a1,-(sp)
	move.l	buffer,a0
	move.l	SH_NSEC(a0),d1
	subq.l	#2,d1
	bmi.s	.x			; (one palette)
	move.l	cam16,d0
	tst.w	floor_half
	beq.s	.f
	asr.l	#1,d0
.f:	move.l	SH_SECTAB(a0),a1
	add.l	a0,a1
	moveq	#0,d2
.n:	addq.l	#8,a1
	cmp.l	(a1),d0
	blt.s	.got
	addq.w	#1,d2
	dbra	d1,.n
.got:	cmp.w	sec_cur,d2
	beq.s	.x
	move.w	d2,sec_cur
	move.l	SH_SECTAB(a0),a1
	add.l	a0,a1
	lsl.w	#3,d2
	move.l	4(a1,d2.w),a1
	add.l	a0,a1
	add.l	#VP_PAL,a0
	move.w	#256-1,d0
.c:	move.l	(a1)+,(a0)+
	dbra	d0,.c
	sub.l	#1024,a0
	cmp.l	pal_base,a0
	bne.s	.x
	move.w	fade_level,d0
	bmi.s	.x
	move.w	#-1,fade_level		; (made again)
	bsr	fade_to
.x:	movem.l	(sp)+,d0-d2/a0-a1
	rts
	endc

; --------------------------------------------------------------------------
; Rendering: a0 = screen.
; --------------------------------------------------------------------------
draw:
	movem.l	d0-d7/a0-a6,-(sp)
	move.l	a0,a6

	ifd	RENDER_MODE
	cmp.w	#GS_SCENE,game_state	; game over scene: its own picture
	bne.s	.game
	bsr	draw_scene
	bsr	draw_hud
	bra	.rdone
.game:	cmp.w	#GS_RANKING,game_state
	beq.s	.rank
	cmp.w	#GS_SAMMY,game_state	; the Sammy intro
	bne.s	.nosm
	bsr	sm_draw
	bra	.rdone
.nosm:
	cmp.w	#GS_TITLE,game_state	; title screens
	beq.s	.title
	cmp.w	#GS_TSTART,game_state
	bne.s	.notit
.title:	bsr	draw_title
	bra	.rdone
.rank:	bsr	draw_black		; TOP RANKING (attract)
	bsr	draw_ranking
	bra	.rdone
.notit:	cmp.w	#GS_LAUNCH,game_state	; launch level
	bne.s	.nolch
	bsr	draw_launch
	bsr	draw_hud
	bra	.rdone
.nolch:
	ifd	VP_SECTIONS		; (the floor section's palette)
	bsr	sec_check
	endc
	tst.b	blackout		; black play area (death, restart)
	beq.s	.noblk
	bsr	draw_black
	cmp.w	#GS_RESTART,game_state
	bne.s	.nordb
	bsr	draw_ready
.nordb:	cmp.w	#GS_BONUS,game_state	; the bonus screen
	bne.s	.nobn
	cmp.w	#BN_TEXT,gf_timer
	blo.s	.nobn
	bsr	draw_bonus
.nobn:	bsr	draw_hud
	bra	.rdone
.noblk:
	; Pass 1: the floor, copied from the pre-shifted ring buffers (covers the
	; whole play area: no clear needed)
	bsr	draw_floor

	move.l	buffer,a5		; tile bank for the sprite passes
	add.l	#VP_BANK,a5
	tst.l	front_ptr		; Pass 1b: the front layer (area 6)
	beq.s	.nofr
	tst.w	front_over
	bne.s	.nofr
	bsr	draw_front
.nofr:

	; Pass 2: the display list a6+$1D8: the ship (roll frame), flashing while
	; invulnerable (flying in: blinking, with its shadow), options, shield (2 px
	; to the left), shots and charge glows, missiles, enemies, their shots,
	; explosions: all drawn from the top of the screen down, the parts of the
	; compound graphics one by one (the list is kept sorted by +8, descending:
	; $5CC4, $5F46)
	bsr	dl_begin
	cmp.w	#GS_FLYIN,game_state
	bne.s	.nofly
	bsr	draw_flyin_shadow
	btst	#0,ng_count+1
	bne	.pflash
	bra.s	.pvis
.nofly:	tst.b	pl_dead
	bne	.pflash
	tst.b	pl_gone			; (flown away)
	bne	.pflash
	cmp.w	#GS_FLYOUT,game_state	; flying away: its trail
	bne.s	.nofo
	lea	fo_trail,a4
	moveq	#0,d6
	bsr	dl_po
	bra.s	.pvis
.nofo:
	tst.w	invuln
	beq.s	.pvis
	move.l	tick,d0
	btst	#1,d0
	bne.s	.pflash
.pvis:	move.w	player_x,d0
	add.w	#VP_SHIP_AX,d0
	move.w	d0,render_ox
	move.w	player_y,d0
	add.w	#VP_SHIP_AY,d0
	move.w	d0,render_oy
	move.l	buffer,a3
	add.l	#VP_SHIP,a3
	move.w	ship_frame,d2
	move.w	pl_u,d0
	move.w	pl_v,d1
	bsr	dl_setkey
	bsr	dl_add
.pflash:
	cmp.w	#GS_ENDING,game_state	; the ending: the planet, the ship
	bne.s	.noend
	bsr	draw_ending
.noend:
	lea	opt_pool,a4
	moveq	#1,d6
	bsr	dl_po
	move.w	#-2,po_dx
	lea	shield_obj,a4
	moveq	#0,d6
	bsr	dl_po
	clr.w	po_dx
	lea	shot_pool,a4
	moveq	#SHOT_MAX-1,d6
	bsr	dl_po
	lea	glow_pool,a4
	moveq	#1,d6
	bsr	dl_po
	cmp.b	#4,bomb_on		; missiles (the others: the second list)
	bne.s	.nomis
	lea	bomb_pool,a4
	moveq	#BOMB_SLOTS-1,d6
	bsr	dl_po
.nomis:
	lea	enemy_data,a4
	moveq	#ENEMY_MAX-1,d6
.edr:	tst.w	E_ACT(a4)
	beq.s	.eskp
	cmp.w	#ITEM_BONUS,E_SUB(a4)	; (the bonus score: the second list)
	beq.s	.eskp
	bsr	dl_enemy
.eskp:	lea	ENEMY_ENTRY(a4),a4
	dbra	d6,.edr

	lea	eshot_data,a4		; enemy shots
	moveq	#ESHOT_MAX-1,d6
.sdr:	tst.w	E_ACT(a4)
	beq.s	.sskp
	moveq	#0,d2
	move.b	E_FRAME(a4),d2
	cmp.b	#$FF,d2
	beq.s	.sskp
	move.w	E_X(a4),render_ox
	move.w	E_Y(a4),render_oy
	move.w	E_U(a4),d0
	move.w	E_V(a4),d1
	bsr	dl_setkey
	move.l	E_LINK(a4),d0		; the set of its type
	move.l	d0,a3
	bne.s	.sset
	move.l	buffer,a3
	add.l	#VP_ESHOT,a3
.sset:	bsr	dl_add
.sskp:	lea	ENEMY_ENTRY(a4),a4
	dbra	d6,.sdr

	lea	expl_data,a4		; explosions (12-frame animation)
	moveq	#EXPL_MAX-1,d6
.xdr:	move.w	4(a4),d0
	beq.s	.xskp
	moveq	#EXPL_TIME,d2
	sub.w	d0,d2			; age 0..EXPL_TIME-1
	mulu.w	#VP_EXPL_FRAMES,d2
	divu.w	#EXPL_TIME,d2		; frame
	move.w	(a4),render_ox
	move.w	2(a4),d0
	move.w	d0,render_oy
	asl.w	#4,d0
	addq.w	#8,d0
	move.w	d0,dl_key
	move.l	buffer,a3
	add.l	#VP_EXPL,a3
	bsr	dl_add
.xskp:	addq.l	#EXPL_ENTRY,a4
	dbra	d6,.xdr
	ifd	VP_DEBRIS
	bsr	debris_draw
	endc
	bsr	dl_flush

	; Pass 3: the decor objects, over all these objects ($1E0, $5492)
	bsr	draw_decor

	; Pass 4: the second list (a6+$1DC, $6066), over them: the bombs W and F,
	; the bonus scores
	bsr	dl_begin
	cmp.b	#4,bomb_on
	beq.s	.nobmb
	lea	bomb_pool,a4
	moveq	#BOMB_SLOTS-1,d6
	bsr	dl_po
.nobmb:	lea	enemy_data,a4
	moveq	#ENEMY_MAX-1,d6
.e2:	tst.w	E_ACT(a4)
	beq.s	.e2n
	cmp.w	#ITEM_BONUS,E_SUB(a4)
	bne.s	.e2n
	bsr	dl_enemy
.e2n:	lea	ENEMY_ENTRY(a4),a4
	dbra	d6,.e2
	bsr	dl_flush

	; Pass 5: the second floor layer of stages 1-4, over all the sprites (its
	; sprites from $EB, after the objects': $62DC, config 2): the statues of
	; stage 2, the trees of stage 3 (also in the floor: drawn again)
	tst.w	front_over
	beq.s	.nfo
	bsr	draw_front_over
.nfo:

	cmp.w	#GS_CONTINUE,game_state	; countdown over the frozen game
	bne.s	.nocont
	bsr	draw_continue
.nocont:	cmp.w	#GS_NAME,game_state	; the name entry over it
	bne.s	.nonam
	bsr	draw_name
.nonam:	tst.b	demo_on			; a demo: the title over it
	beq.s	.nodem
	bsr	draw_demo
	bra.s	.nordy
.nodem:	cmp.w	#GS_RESTART,game_state	; READY until the ship is there
	blo.s	.nordy
	cmp.w	#GS_FLYIN,game_state
	bhi.s	.nordy
	bsr	draw_ready
.nordy:
	; Pass 6: HUD band, opaque (no sprite reaches it)
	bsr	draw_hud

.rdone:

	else
	ifd	SPRITE_MODE
	; --- full-screen copy of the current page (64000 bytes) ---
	move.l	buffer,a1
	add.l	#VP_SCREENS,a1
	move.l	cur_page,d0
	mulu	#SCR_SIZE,d0
	add.l	d0,a1
	move.l	a6,a0
	move.w	#SCR_SIZE/40-1,d0
.cp:	movem.l	(a1)+,d1-d7/a2-a4
	movem.l	d1-d7/a2-a4,(a0)
	lea	40(a0),a0
	dbra	d0,.cp

	else
	; --- tile grid mode: clear + blit tiles ---
	moveq	#0,d1
	move.l	d1,d2
	move.l	d1,d3
	move.l	d1,d4
	move.l	d1,d5
	move.l	d1,d6
	move.l	d1,d7
	move.l	d1,a1
	move.l	d1,a2
	move.l	d1,a3
	move.l	a6,a0
	move.w	#SCR_SIZE/40-1,d0
.cls2:	movem.l	d1-d7/a1-a3,(a0)
	lea	40(a0),a0
	dbra	d0,.cls2

	move.l	cur_page,d0
	mulu	#VP_PER_PAGE,d0

	move.l	buffer,a4
	add.l	#VP_TILES,a4
	move.l	d0,d1
	lsl.l	#8,d1
	add.l	d1,a4

	move.l	#VP_NTILES,d5
	sub.l	d0,d5
	cmp.l	#VP_PER_PAGE,d5
	bls.s	.ok
	move.l	#VP_PER_PAGE,d5
.ok:
	moveq	#0,d3
.row:
	cmp.w	#VP_ROWS,d3
	bge	.gdone
	moveq	#0,d2
.col:
	cmp.w	#VP_COLS,d2
	bge.s	.cnext
	tst.l	d5
	beq	.gdone

	move.w	d3,d0
	lsl.w	#4,d0
	addq.w	#4,d0
	mulu	#LINE_BYTES,d0
	move.w	d2,d1
	lsl.w	#4,d1
	add.l	d1,d0
	move.l	a6,a0
	add.l	d0,a0

	move.l	a4,a1
	moveq	#15,d0
.blit:
	movem.l	(a1)+,d6-d7/a2-a3
	movem.l	d6-d7/a2-a3,(a0)
	lea	LINE_BYTES(a0),a0
	dbra	d0,.blit

	lea	TILE_BYTES(a4),a4
	subq.l	#1,d5
	addq.w	#1,d2
	bra.s	.col
.cnext:
	addq.w	#1,d3
	bra	.row
.gdone:
	endc
	endc

	movem.l	(sp)+,d0-d7/a0-a6
	rts

	ifd	BENCH
bench_print:
	lea	bench_hdr,a0
	bsr	out_str
	move.l	bench_ticks,d0
	bsr	print_dec
	lea	bench_tail,a0
	bra	out_str
	endc

	ifd	NEED_PRINT
print_dec:
	lea	dec_buf+11,a0
	clr.b	(a0)
.pd:	subq.l	#1,a0
	divu	#10,d0
	swap	d0
	add.b	#'0',d0
	move.b	d0,(a0)
	swap	d0
	ext.l	d0
	bne.s	.pd
	bra	out_str

; res_append: the exit message (msg_out) added at the end of RESULTS.TXT (created if missing),
; in the current folder.  Uses d0-d2, a0-a1.
res_append:
	move.w	#1,-(sp)		; Fopen(name, write)
	pea	res_name
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bpl.s	.o
	clr.w	-(sp)			; Fcreate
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
	lea	msg_out,a0		; its length
	move.l	a0,a1
.l:	tst.b	(a1)+
	bne.s	.l
	subq.l	#1,a1
	sub.l	a0,a1
	pea	msg_out			; Fwrite
	move.l	a1,-(sp)
	move.w	d2,-(sp)
	move.w	#$40,-(sp)
	trap	#1
	lea	12(sp),sp
	pea	res_eol
	move.l	#2,-(sp)
	move.w	d2,-(sp)
	move.w	#$40,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d2,-(sp)		; Fclose
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
.x:	rts

; res_batch: Z clear when the command line starts with "B" (run by RUNALL.PRG).  Uses d0, a0.
res_batch:
	moveq	#0,d0
	move.l	basepage,a0
	lea	$80(a0),a0
	tst.b	(a0)+
	beq.s	.x
	cmp.b	#"B",(a0)
	bne.s	.x
	moveq	#1,d0
.x:	tst.w	d0
	rts
res_name:	dc.b	"RESULTS.TXT",0
res_eol:	dc.b	13,10
	even

; out_str: the string a0 added to the exit message (msg_out).  Uses a0-a1.
out_str:
	move.l	msg_end,a1
	tst.l	msg_end
	bne.s	.c
	lea	msg_out,a1
.c:	move.b	(a0)+,(a1)+
	bne.s	.c
	subq.l	#1,a1
	move.l	a1,msg_end
	rts

; out_fix1: d0.l = a value x 10, added as "n.d".  Uses d0-d1, a0-a1.
out_fix1:
	divu	#10,d0
	move.l	d0,d1
	and.l	#$FFFF,d0
	bsr	print_dec
	lea	dec_buf,a0
	move.b	#".",(a0)
	swap	d1
	add.b	#"0",d1
	move.b	d1,1(a0)
	clr.b	2(a0)
	bra	out_str
	endc

	ifd	PERF
	ifd	PROFILE
; prof_irq (Timer A): the interrupted PC counted in its 16-byte bucket of the program's text
; (from start); elsewhere (TOS, other memory): prof_other.
prof_irq:
	tst.b	prof_on
	beq.s	.x
	movem.l	d0/a0,-(sp)
	move.l	8+2(sp),d0		; (frame: SR, PC)
	sub.l	#start,d0
	lsr.l	#4,d0
	cmp.l	#PROF_BUCKETS,d0
	bhs.s	.o
	lea	prof_hist,a0
	addq.l	#1,(a0,d0.l*4)
	bra.s	.d
.o:	addq.l	#1,prof_other
.d:	movem.l	(sp)+,d0/a0
.x:	bclr	#5,$fffffa0f.w		; (MFP: software end of interrupt, ISRA bit 5)
	rte

; prof_write: PROF.DAT: "PROF", the text's address, buckets, bucket bytes, others, then the
; counts (longs); its sample count in the exit message.
prof_write:
	movem.l	d0-d3/a0-a1,-(sp)
	move.l	#"PROF",prof_head
	move.l	#start,prof_head+4
	move.l	#PROF_BUCKETS,prof_head+8
	move.l	#16,prof_head+12
	move.l	prof_other,prof_head+16
	clr.w	-(sp)			; Fcreate("PROF.DAT", 0)
	pea	prof_name
	move.w	#$3c,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bmi.s	.x
	move.w	d0,d3
	pea	prof_head		; Fwrite(handle, all, header)
	move.l	#PROF_HEAD+4*PROF_BUCKETS,-(sp)
	move.w	d3,-(sp)
	move.w	#$40,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d3,-(sp)		; Fclose
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
	lea	prof_s0,a0		; "PROF.DAT: n samples"
	bsr	out_str
	move.l	prof_other,d0
	lea	prof_hist,a0
	move.w	#PROF_BUCKETS-1,d1
.s:	add.l	(a0)+,d0
	dbra	d1,.s
	bsr	print_dec
	lea	prof_s1,a0
	bsr	out_str
.x:	movem.l	(sp)+,d0-d3/a0-a1
	rts
prof_name:	dc.b	"PROF.DAT",0
prof_s0:	dc.b	13,10,"PROF.DAT: ",0
prof_s1:	dc.b	" samples",13,10,0
	even
	endc

; perf_add: in the measure window, (a0).l += 200 Hz ticks since perf_mark
perf_add:
	move.w	stage_tick,d0
	cmp.w	#PERF,d0
	blo.s	.out
	move.l	$4ba.w,d0
	sub.l	perf_mark,d0
	add.l	d0,(a0)
.out:	rts

; perf_frame: one image shown: counted in the window (with the objects alive),
; the game quits at its end
perf_frame:
	move.w	stage_tick,d0
	cmp.w	#PERF,d0
	blo.s	.out
	cmp.w	#PERF+PERF_LEN,d0
	blo.s	.in
	move.w	#1,quit
	ifd	PROFILE
	sf	prof_on
	endc
	rts
.in:
	ifd	PROFILE
	st	prof_on
	endc
	tst.l	perf_frames
	bne.s	.n
	move.w	d0,perf_tick0
.n:	addq.l	#1,perf_frames
	lea	enemy_data,a0
	moveq	#ENEMY_MAX-1,d0
.e:	tst.w	E_ACT(a0)
	beq.s	.en
	addq.l	#1,perf_objs
.en:	lea	ENEMY_ENTRY(a0),a0
	dbra	d0,.e
.out:	rts

; perf_print: PERF t0 images ticks logic draw objects (200 Hz units, sums)
perf_print:
	lea	perf_list,a3
.l:	move.l	(a3)+,d0
	beq.s	.done
	move.l	d0,a0
	bsr	out_str
	move.l	(a3)+,a0
	move.l	(a0),d0
	cmp.l	#perf_tick0,a0
	bne.s	.lg
	move.w	(a0),d0
	ext.l	d0
.lg:	move.l	a3,-(sp)
	bsr	print_dec
	move.l	(sp)+,a3
	bra.s	.l
.done:	lea	perf_s5,a0		; the same per second, tick, image (PERF_LEN = 10 s)
	bsr	out_str
	move.l	perf_frames,d0		; images/s x 10 = images in 10 s
	bsr	out_fix1
	lea	perf_s6,a0
	bsr	out_str
	move.l	perf_logic,d0		; ms per tick x 10 = 5 ms units x 50 / 500 ticks
	divu	#10,d0
	and.l	#$FFFF,d0
	bsr	out_fix1
	lea	perf_s7,a0
	bsr	out_str
	move.l	perf_frames,d1
	beq.s	.x
	move.l	perf_draw,d0		; ms per image x 10
	mulu.l	#50,d0
	divu.l	d1,d0
	bsr	out_fix1
	lea	perf_s8,a0
	bsr	out_str
	move.l	perf_objs,d0		; objects alive per image x 10
	mulu.l	#10,d0
	divu.l	perf_frames,d0
	bsr	out_fix1
.x:	tst.l	perf_svbl		; the sound per VBL: all, its sending (ms x 10)
	beq.s	.nos
	lea	perf_s10,a0
	bsr	out_str
	move.l	perf_snd,d0
	mulu.l	#50,d0
	divu.l	perf_svbl,d0
	bsr	out_fix1
	lea	perf_s13,a0
	bsr	out_str
	move.l	perf_sdrv,d0
	mulu.l	#50,d0
	divu.l	perf_svbl,d0
	bsr	out_fix1
	lea	perf_s11,a0
	bsr	out_str
	move.l	perf_send,d0
	mulu.l	#50,d0
	divu.l	perf_svbl,d0
	bsr	out_fix1
	lea	perf_s12,a0
	bsr	out_str
.nos:	lea	perf_s9,a0		; the 68030's caches (CACR: bit 0 instructions, bit 8 data)
	bsr	out_str
	moveq	#0,d0
	cmp.w	#40,cpu_type
	bhs.s	.nc
	movec	cacr,d0
.nc:	bsr	out_hex
	lea	perf_eol,a0
	bra	out_str

; out_hex: d0.w in hexadecimal (4 digits) added to the exit message.  Uses d0-d2, a0-a1.
out_hex:
	lea	dec_buf,a0
	moveq	#3,d2
.h:	rol.w	#4,d0
	moveq	#15,d1
	and.w	d0,d1
	move.b	.dig(pc,d1.w),(a0)+
	dbra	d2,.h
	clr.b	(a0)
	lea	dec_buf,a0
	bra	out_str
.dig:	dc.b	"0123456789ABCDEF"
perf_list:	dc.l	perf_s0,perf_tick0,perf_s1,perf_frames,perf_s2,perf_logic
		dc.l	perf_s3,perf_draw,perf_s4,perf_objs,0
perf_s0:	dc.b	"PERF t0 ",0
perf_s1:	dc.b	" images ",0
perf_s2:	dc.b	" logic ",0
perf_s3:	dc.b	" draw ",0
perf_s4:	dc.b	" objects ",0
perf_s5:	dc.b	13,10,"images/s ",0
perf_s6:	dc.b	", logic ",0
perf_s7:	dc.b	" ms/tick",13,10,"draw ",0
perf_s8:	dc.b	" ms/image, objects ",0
perf_s9:	dc.b	13,10,"CACR $",0
perf_s10:	dc.b	13,10,"sound ",0
perf_s13:	dc.b	" ms/VBL: driver+YM regs ",0
perf_s11:	dc.b	", sending ",0
perf_s12:	dc.b	" ms/VBL",0
perf_eol:	dc.b	13,10,0
	even
	endc

	ifd	RENDER_MODE
; --------------------------------------------------------------------------
; draw_tiles: render tiles from command list with offset.
; a4 = command list, a5 = tile bank base, a6 = screen base.
; render_ox/render_oy = offset applied to each tile position.
; --------------------------------------------------------------------------
	ifne	VP_NPLANES&1
	fail	"draw_tiles: planes handled two by two"
	endc
; DRAW_TILES n: the body of draw_tiles for tiles of n planes (+ mask); the 4-plane mode has a
; 6-plane copy for the game over scene (draw_tiles6)
DRAW_TILES	macro
.cmd:	move.w	(a4)+,d0
	cmp.w	#$7FFF,d0
	beq	.done
	move.w	(a4)+,d1
	move.w	(a4)+,d2

	add.w	render_ox,d0
	add.w	render_oy,d1

	cmp.w	#SCR_W,d0
	bge.s	.cmd
	cmp.w	#-15,d0
	blt.s	.cmd
	cmp.w	#PLAY_H,d1
	bge.s	.cmd
	cmp.w	#-15,d1
	blt.s	.cmd

	move.w	d2,d3
	ext.l	d3
	mulu.w	#16*(\1+1)*2,d3
	lea	(a5,d3.l),a0

	moveq	#16,d7
	tst.w	d1
	bge.s	.yt
	add.w	d1,d7
	ble.s	.cmd
	move.w	d1,d2
	neg.w	d2
	mulu.w	#(\1+1)*2,d2
	add.l	d2,a0
	moveq	#0,d1
.yt:	move.w	d1,d2
	add.w	d7,d2
	cmp.w	#PLAY_H,d2
	ble.s	.yb
	move.w	#PLAY_H,d7
	sub.w	d1,d7
	ble.s	.cmd
.yb:	move.w	d1,d2			; its groups in the bands of 16 lines
	lsr.w	#4,d2			;  (front_dirty: draw_front_over)
	lea	front_dirty,a1
	lea	(a1,d2.w*4),a1
	move.w	d0,d4
	add.w	#15,d4
	asr.w	#4,d4
	moveq	#0,d3
	bset	d4,d3
	move.w	d0,d4
	bmi.s	.dm
	asr.w	#4,d4
	bset	d4,d3
.dm:	or.l	d3,(a1)
	move.w	d1,d4
	add.w	d7,d4
	subq.w	#1,d4
	lsr.w	#4,d4
	cmp.w	d2,d4
	beq.s	.dn
	or.l	d3,4(a1)
.dn:
	tst.w	d0
	bmi	.left

	move.w	d1,d2
	mulu.w	#LINE_BYTES,d2
	move.w	d0,d3
	and.w	#$F,d3
	move.w	d0,d4
	asr.w	#4,d4
	lsl.w	#4,d4
	ext.l	d4
	add.l	d4,d2
	lea	(a6,d2.l),a3

	move.w	d0,d4
	add.w	#16,d4
	cmp.w	#SCR_W,d4
	bgt	.nr

	tst.w	d3
	beq	.align

	; Row loops: a0 = tile row (plane words + mask), a3 = screen row, d7 =
	; rows - 1; fully transparent rows skipped.  Small loops: unrolled, they
	; share i-cache lines with the code of each tile and run slower.
	; --- Shifted, both groups: two planes per long.  Each 16-bit lane of
	; a long is shifted: left = (long >> s) & M, right = (long << (16 - s))
	; & ~M, with M = $FFFF >> s in both lanes; rows counted in a2 ---
	move.w	d7,a2
	moveq	#16,d7
	sub.w	d3,d7			; d7: 16 - s
	moveq	#-1,d6
	lsr.w	d3,d6
	move.w	d6,d0
	swap	d6
	move.w	d0,d6			; d6: M
	move.l	a4,-(sp)		; (a4: end of the row's pairs)
.srow:	move.w	\1*2(a0),d4	; mask -> d4 left, d5 right (inverted)
	beq.s	.sskip
	move.w	d4,d0
	swap	d4
	move.w	d0,d4
	move.l	d4,d5
	lsr.l	d3,d4
	and.l	d6,d4
	not.l	d4
	lsl.l	d7,d5
	or.l	d6,d5
	eor.l	d6,d5
	not.l	d5
	move.l	a3,a1			; (small loop: it stays in the i-cache)
	lea	\1*2(a3),a4
.spr:	move.l	(a0)+,d0		; planes 2k, 2k+1
	move.l	d0,d1
	lsr.l	d3,d0
	and.l	d6,d0			; d0: left parts
	lsl.l	d7,d1
	or.l	d6,d1
	eor.l	d6,d1			; d1: right parts
	move.l	(a1),d2
	and.l	d4,d2
	or.l	d0,d2
	move.l	d2,(a1)
	move.l	16(a1),d2
	and.l	d5,d2
	or.l	d1,d2
	move.l	d2,16(a1)
	addq.l	#4,a1
	cmp.l	a4,a1
	blo.s	.spr
	addq.l	#2,a0
	lea	LINE_BYTES(a3),a3
	subq.l	#1,a2
	tst.l	a2
	bne.s	.srow
	move.l	(sp)+,a4
	bra	.cmd
.sskip:	lea	(\1+1)*2(a0),a0
	lea	LINE_BYTES(a3),a3
	subq.l	#1,a2
	tst.l	a2
	bne.s	.srow
	move.l	(sp)+,a4
	bra	.cmd

.nr:	; --- Left group only ---
	tst.w	d3
	beq.s	.align
	subq.w	#1,d7
.nrs:	move.w	\1*2(a0),d4
	beq.s	.nrsk
	lsr.w	d3,d4
	not.w	d4
	move.l	a3,a1
	moveq	#\1-1,d6
.nrp:	move.w	(a0)+,d0
	lsr.w	d3,d0
	move.w	(a1),d2
	and.w	d4,d2
	or.w	d0,d2
	move.w	d2,(a1)+
	dbra	d6,.nrp
	addq.l	#2,a0
	lea	LINE_BYTES(a3),a3
	dbra	d7,.nrs
	bra	.cmd
.nrsk:	lea	(\1+1)*2(a0),a0
	lea	LINE_BYTES(a3),a3
	dbra	d7,.nrs
	bra	.cmd

.align:	; --- Aligned: one group, two planes per long; opaque rows written ---
	subq.w	#1,d7
.arow:	move.w	\1*2(a0),d4
	beq.s	.ask
	move.l	a3,a1
	moveq	#\1/2-1,d6
	not.w	d4
	beq.s	.aop
	move.w	d4,d0
	swap	d4
	move.w	d0,d4
.ap:	move.l	(a0)+,d0
	move.l	(a1),d2
	and.l	d4,d2
	or.l	d0,d2
	move.l	d2,(a1)+
	dbra	d6,.ap
	addq.l	#2,a0
	lea	LINE_BYTES(a3),a3
	dbra	d7,.arow
	bra	.cmd
.aop:	move.l	(a0)+,(a1)+
	dbra	d6,.aop
	addq.l	#2,a0
	lea	LINE_BYTES(a3),a3
	dbra	d7,.arow
	bra	.cmd
.ask:	lea	(\1+1)*2(a0),a0
	lea	LINE_BYTES(a3),a3
	dbra	d7,.arow
	bra	.cmd

.left:	; --- Left-edge clipping: x in [-15, -1], draw right part at column 0 ---
	move.w	d0,d3
	neg.w	d3		; d3 = pixels to clip (1 to 15)
	move.w	d1,d2
	mulu.w	#LINE_BYTES,d2
	lea	(a6,d2.l),a3	; screen at (0, y)
	subq.w	#1,d7
.lrow:	move.w	\1*2(a0),d4
	lsl.w	d3,d4		; shift mask left: clipped bits become 0
	beq.s	.lsk
	not.w	d4
	move.l	a3,a1
	moveq	#\1-1,d6
.lp:	move.w	(a0)+,d0
	lsl.w	d3,d0
	move.w	(a1),d2
	and.w	d4,d2
	or.w	d0,d2
	move.w	d2,(a1)+
	dbra	d6,.lp
	addq.l	#2,a0		; skip mask word
	lea	LINE_BYTES(a3),a3
	dbra	d7,.lrow
	bra	.cmd
.lsk:	lea	(\1+1)*2(a0),a0
	lea	LINE_BYTES(a3),a3
	dbra	d7,.lrow
	bra	.cmd

.done:	rts
	endm

draw_tiles:
	DRAW_TILES	VP_NPLANES
	ifd	VP_GO_NPLANES
draw_tiles6:
	DRAW_TILES	VP_GO_NPLANES
	endc

; draw_black: play area in black (planes 0-5), screen a6
draw_black:
	movem.l	d0-d1/a0,-(sp)
	move.l	a6,a0
	moveq	#0,d1
	move.w	#PLAY_H*20-1,d0
.g:	GROUP_CLR	d1,a0
	dbra	d0,.g
	movem.l	(sp)+,d0-d1/a0
	rts

; --------------------------------------------------------------------------
; draw_hud: the HUD band (the 16 lines under PLAY_H) laid out as the fix layer of the
; original (rows 26-27 of $7000, 8 x 8 glyphs, see make_vp.py): "1UP", spare
; lives, "HIGH SCORE" / score, bomb stock ($AAC2), high score.  Drawn in each
; of the 3 screens after a change only.  a6 = screen.
; --------------------------------------------------------------------------
draw_hud:
	movem.l	d0-d7/a0-a3,-(sp)
	lea	hud_shown,a0		; changed? (score, high score, lives,
	move.l	score,d0		; bombs)
	move.l	hiscore,d1
	move.w	lives,d2
	swap	d2
	move.w	bomb_count,d2
	move.l	bomb_types,d3
	move.b	credits+1,d3		; (types: 3 bytes used)
	sf	hud_p2			; 2P side: during the countdown and the
	tst.b	demo_on			; (not in a demo)
	bne.s	.p2s
	cmp.w	#GS_CONTINUE,game_state	; scene, else blinking (MVS BIOS)
	beq.s	.p2on
	cmp.w	#GS_SCENE,game_state
	beq.s	.p2on
	move.w	ng_count,d4
	divu	#P2_BLINK,d4
	btst	#0,d4
	beq.s	.p2s
.p2on:	st	hud_p2
.p2s:	move.b	hud_p2,d4
	lsl.w	#8,d4
	or.w	d4,d3
	cmp.l	(a0),d0
	bne.s	.chg
	cmp.l	4(a0),d1
	bne.s	.chg
	cmp.l	8(a0),d2
	bne.s	.chg
	cmp.l	12(a0),d3
	beq.s	.same
.chg:	movem.l	d0-d3,(a0)
	move.w	#3,hud_dirty
.same:	tst.w	hud_dirty
	beq	.out
	subq.w	#1,hud_dirty
	move.l	a6,a0			; background
	add.l	#PLAY_H*LINE_BYTES,a0
	movem.l	hud_bg_group,d1-d4
	move.w	#(SCR_H-PLAY_H)*LINE_BYTES/16-1,d0
.hbg:	movem.l	d1-d4,(a0)
	lea	16(a0),a0
	dbra	d0,.hbg
	lea	hud_text,a2		; "1UP", "HIGH SCORE"
	move.w	#HUD_ROW1,d2
.t:	moveq	#0,d0
	move.b	(a2)+,d0
	bmi.s	.td
	moveq	#0,d1
	move.b	(a2)+,d1
	bsr	hud_glyph
	bra.s	.t
.td:	move.w	lives,d3		; spare lives (at most 5)
	subq.w	#1,d3
	ble.s	.nol
	cmp.w	#5,d3
	bls.s	.l5
	moveq	#5,d3
.l5:	moveq	#HUD_LIVES_COL,d0
	moveq	#HG_LIFE,d1
	subq.w	#1,d3
.lv:	bsr	hud_glyph
	addq.w	#1,d0
	dbra	d3,.lv
.nol:	move.w	#HUD_ROW2,d2
	move.l	score,d4		; score, ending on column 10
	moveq	#HUD_SCORE_COL,d0
	bsr	hud_number
	move.w	bomb_count,d3		; bombs: balls $3A0 + type
	beq.s	.nob
	lea	bomb_types,a3
	moveq	#HUD_BOMB_COL,d0
	subq.w	#1,d3
.bb:	moveq	#0,d1
	move.b	(a3)+,d1
	add.w	#HG_BALL1-1,d1
	bsr	hud_glyph
	addq.w	#1,d0
	dbra	d3,.bb
.nob:	tst.b	hud_p2			; INSERT COIN / PUSH START (2P side)
	beq.s	.nop2
	bsr	draw_p2_side
.nop2:	move.l	hiscore,d4		; high score, ending on column 23
	moveq	#HUD_HISCORE_COL,d0
	bsr	hud_number
	moveq	#HUD_CREDIT_COL,d0	; CREDIT nn (fix row 28, on row 27 here)
	moveq	#HG_CR0,d1
	moveq	#4,d3
.cr:	bsr	hud_glyph
	addq.w	#1,d0
	addq.w	#1,d1
	dbra	d3,.cr
	moveq	#0,d4			; two digits
	move.w	credits,d4
	divu	#10,d4
	moveq	#HG_C0,d1
	add.w	d4,d1
	moveq	#HUD_CREDIT_COL+7,d0
	bsr	hud_glyph
	swap	d4
	moveq	#HG_C0,d1
	add.w	d4,d1
	addq.w	#1,d0
	bsr	hud_glyph
.out:	movem.l	(sp)+,d0-d7/a0-a3
	rts

; hud_number: decimal d4.l (at least two digits) ending on column d0, line d2.
; Uses d0-d1, d4-d5, a0-a1.
hud_number:
	moveq	#0,d5			; digits shown
.d:	divul.l	#10,d1:d4		; d1 = digit, d4 = the rest
	add.w	#HG_D0,d1
	bsr	hud_glyph
	subq.w	#1,d0
	addq.w	#1,d5
	tst.l	d4
	bne.s	.d
	cmp.w	#2,d5
	blo.s	.d
	rts

; hud_glyph: glyph d1 at column d0 (8 px), line d2 of the screen a6 (planes
; 0-5: byte of the column in each plane word).  Uses a0-a1.
hud_glyph:
	movem.l	d0-d1,-(sp)
	move.w	d2,d1
	mulu.w	#LINE_BYTES,d1
	move.l	a6,a1
	add.l	d1,a1
	move.w	d0,d1
	lsr.w	#1,d1
	lsl.w	#4,d1
	add.w	d1,a1
	and.w	#1,d0
	add.w	d0,a1
	move.w	2+4(sp),d1		; (glyph from the stack: d1.w)
	mulu.w	#HG_BYTES,d1
	move.l	hud_glyph_tab,a0
	add.l	d1,a0
	moveq	#7,d1
.r:
	move.b	(a0)+,(a1)
FO	set	2
	rept	VP_NPLANES-1
	move.b	(a0)+,FO(a1)
FO	set	FO+2
	endr
	lea	LINE_BYTES(a1),a1
	dbra	d1,.r
	movem.l	(sp)+,d0-d1
	rts

; HUD texts: column.b, glyph.b ... -1 (row 26 of the fix map)
hud_text:	dc.b	4,HG_Y1,5,HG_YU,6,HG_YP
		dc.b	15,HG_RH,16,HG_RI,17,HG_RG,18,HG_RH
		dc.b	20,HG_RS,21,HG_RC,22,HG_RO,23,HG_RR,24,HG_RE,-1
	even

; --- Display list ---------------------------------------------------------
; Entries by the height of their anchor (dl_key: screen line in 1/16 px, the
; original's -+8): drawn from the top of the screen down; the equal ones in the
; order they are added (a part after its parent, as in MAME: the tank of stage 1,
; type $0F).  Buckets of 4 px, sorted chains.

; dl_begin: empty list (the buckets are: dl_flush).
dl_begin:
	move.l	#dl_entries,dl_free
	rts

; dl_setkey: dl_key of an object at u d0.w, v d1.w.  Uses d1.
dl_setkey:
	sub.w	d0,d1
	asr.w	#1,d1
	neg.w	d1
	add.w	#VP_SCREEN_Y0*16,d1
	move.w	d1,dl_key
	rts

; dl_add: frame d2 of the set a3 at render_ox/oy, dl_key: an entry, or one per
; part (compound).  Uses d0-d2/a0-a3.
dl_add:
	add.w	d2,d2
	add.w	(a3,d2.w),a3
	move.w	dl_key,d0
	cmp.w	#SET_PARTS,(a3)
	bne.s	dl_put
	movem.l	d4/a4,-(sp)
	lea	4(a3),a4
	move.w	2(a3),d4
	bra.s	.pn
.p:	move.w	dl_key,d0
	sub.w	(a4)+,d0
	move.l	a4,a3
	add.w	(a4)+,a3
	bsr.s	dl_put
.pn:	dbra	d4,.p
	movem.l	(sp)+,d4/a4
	rts

; dl_put: the command list a3 at render_ox/oy, key d0.  Uses d1/a0-a2.
dl_put:	cmp.w	#$7FFF,(a3)		; nothing in it
	beq.s	.x
	move.l	dl_free,a0
	cmp.l	#dl_end,a0
	bhs.s	.x
	move.l	a3,DL_LIST(a0)
	move.w	d0,DL_KEY(a0)
	move.w	render_ox,DL_X(a0)
	move.w	render_oy,DL_Y(a0)
	move.w	dl_white,DL_WHITE(a0)
	move.w	d0,d1
	asr.w	#DL_SHIFT,d1
	add.w	#DL_BIAS,d1
	bpl.s	.b0
	moveq	#0,d1
.b0:	cmp.w	#DL_BUCKETS,d1
	blo.s	.b1
	moveq	#DL_BUCKETS-1,d1
.b1:	lea	dl_buckets,a1
	lea	(a1,d1.w*4),a1
.w:	move.l	(a1),d1			; (DL_NEXT = 0: a1 the cell before)
	beq.s	.ins
	move.l	d1,a2
	cmp.w	DL_KEY(a2),d0
	blt.s	.ins
	move.l	a2,a1
	bra.s	.w
.ins:	move.l	d1,(a0)
	move.l	a0,(a1)
	lea	DL_ENTRY(a0),a0
	move.l	a0,dl_free
.x:	rts

; dl_flush: the list drawn on the screen a6, tile bank a5, then emptied.
; Preserves a5-a6.
dl_flush:
	cmp.l	#dl_entries,dl_free
	beq.s	.x
	lea	dl_buckets,a1
	moveq	#DL_BUCKETS-1,d6
.b:	move.l	(a1)+,d0
	beq.s	.n
	clr.l	-4(a1)
	movem.l	d6/a1/a5,-(sp)
.e:	move.l	d0,a0
	move.w	DL_X(a0),render_ox
	move.w	DL_Y(a0),render_oy
	move.l	DL_LIST(a0),a4
	move.l	a0,-(sp)
	tst.w	DL_WHITE(a0)
	bne.s	.w
	bsr	draw_tiles
.wd:	move.l	(sp)+,a0
	move.l	(a0),d0
	bne.s	.e
	movem.l	(sp)+,d6/a1/a5
.n:	dbra	d6,.b
.x:	rts
.w:	bsr	draw_white
	bra.s	.wd

; draw_white: the command list a4 as a silhouette in the brightest colour of the
; game palette: a hit enemy flashing (the original's palette $FB, $CEBA).  Its
; tiles whitened into wh_bank (up to WH_MAX), then drawn as usual.  Bank a5,
; screen a6; preserves a5-a6.
draw_white:
	move.l	a5,-(sp)
	move.l	buffer,a0		; the brightest entry (r + g + b) -> d5
	add.l	#VP_PAL,a0
	moveq	#0,d5
	moveq	#-1,d4
	moveq	#1,d3
.pal:	move.l	(a0,d3.w*4),d0		; RRGG00BB
	moveq	#0,d1
	move.b	d0,d1
	swap	d0
	moveq	#0,d2
	move.b	d0,d2
	add.w	d2,d1
	lsr.w	#8,d0
	add.w	d0,d1
	cmp.w	d4,d1
	ble.s	.pn
	move.w	d1,d4
	move.w	d3,d5
.pn:	addq.w	#1,d3
	cmp.w	#1<<VP_NPLANES,d3
	blo.s	.pal
	lea	wh_cmds,a1
	lea	wh_bank,a2
	moveq	#0,d4			; tiles made
.c:	move.w	(a4)+,d0
	cmp.w	#$7FFF,d0
	beq.s	.go
	cmp.w	#WH_MAX,d4
	bhs.s	.go
	move.w	d0,(a1)+
	move.w	(a4)+,(a1)+
	move.w	(a4)+,d2
	move.w	d4,(a1)+
	mulu.w	#16*(VP_NPLANES+1)*2,d2
	lea	(a5,d2.l),a0
	moveq	#15,d3
.r:	move.w	VP_NPLANES*2(a0),d1	; mask: in the planes of the colour's bits
	move.w	d5,d7
	moveq	#VP_NPLANES-1,d6
.p:	lsr.w	#1,d7
	scs	d0
	ext.w	d0
	and.w	d1,d0
	move.w	d0,(a2)+
	dbra	d6,.p
	move.w	d1,(a2)+
	lea	(VP_NPLANES+1)*2(a0),a0
	dbra	d3,.r
	addq.w	#1,d4
	bra.s	.c
.go:	move.w	#$7FFF,(a1)
	lea	wh_cmds,a4
	lea	wh_bank,a5
	bsr	draw_tiles
	move.l	(sp)+,a5
	rts

; dl_enemy: the object a4 (a gate wall: its posts shown, one by one).  Uses
; d0-d5/a0-a3.
dl_enemy:
	moveq	#0,d2
	move.b	E_FRAME(a4),d2
	cmp.b	#$FF,d2
	beq	.x
	move.w	E_KIND(a4),d0
	lsl.w	#KT_SHIFT,d0
	lea	kind_table,a2
	add.w	d0,a2
	move.l	KT_SET(a2),a3
	add.l	buffer,a3
	move.w	E_U(a4),d0
	move.w	E_V(a4),d1
	bsr	dl_setkey
	cmp.b	#6,KT_STATE(a2)
	beq.s	.wall
	move.w	E_X(a4),render_ox
	move.w	E_Y(a4),render_oy
	moveq	#0,d0			; hit flash: white every other picture
	tst.b	E_FLASH(a4)		;  while it lasts (or was hit since the
	bne.s	.fl			;  last one)
	btst	#0,E_FBITS(a4)
	bne.s	.fl
	bclr	#1,E_FBITS(a4)
	bra.s	.fd
.fl:	bclr	#0,E_FBITS(a4)
	bchg	#1,E_FBITS(a4)
	seq	d0
.fd:	move.w	d0,dl_white
	bsr	dl_add
	clr.w	dl_white
	rts
.wall:	move.w	dl_key,d3
	move.l	a3,d5
	lea	wall_posts,a2
	moveq	#0,d4
.p:	move.w	E_MASK(a4),d0
	btst	d4,d0
	beq.s	.n
	move.w	E_X(a4),d0
	add.w	(a2),d0
	move.w	d0,render_ox
	move.w	2(a2),d0
	move.w	d0,d1
	add.w	E_Y(a4),d0
	move.w	d0,render_oy
	asl.w	#4,d1
	add.w	d3,d1
	move.w	d1,dl_key
	move.w	4(a2),d2
	move.l	d5,a3
	move.l	a2,-(sp)
	bsr	dl_add
	move.l	(sp)+,a2
.n:	addq.l	#6,a2
	addq.w	#1,d4
	cmp.w	stg_nwall_posts,d4
	blo.s	.p
.x:	rts

; dl_po: as draw_po, into the display list.  Preserves d4-d5/d7/a5-a6.
dl_po:
.p:	tst.b	PO_ACT(a4)
	beq.s	.nx
	moveq	#0,d2
	move.b	PO_FIELD(a4),d2
	beq.s	.nx
	subq.w	#1,d2
	moveq	#0,d0
	move.b	PO_FLIP(a4),d0
	add.w	d0,d2
	move.w	PO_U(a4),d0
	move.w	PO_V(a4),d1
	move.w	d1,d3
	add.w	d0,d3
	asr.w	#4,d3
	add.w	po_dx,d3
	move.w	d3,render_ox
	bsr	dl_setkey
	asr.w	#4,d1
	move.w	d1,render_oy
	move.l	PO_SET(a4),a3
	add.l	buffer,a3
	bsr	dl_add
.nx:	lea	PO_ENTRY(a4),a4
	dbra	d6,.p
	rts

; draw_po: the player objects a4 (d6 + 1 of them) with a frame field: set
; PO_SET, frame field - 1 (+ PO_FLIP), anchor X = (u+v)/16 + po_dx, Y = Y0 -
; (v-u)/32.
draw_po:
.p:	tst.b	PO_ACT(a4)
	beq.s	.nx
	moveq	#0,d2
	move.b	PO_FIELD(a4),d2
	beq.s	.nx
	subq.w	#1,d2
	moveq	#0,d0
	move.b	PO_FLIP(a4),d0
	add.w	d0,d2
	move.w	PO_U(a4),d0
	move.w	PO_V(a4),d1
	move.w	d1,d3
	add.w	d0,d3
	asr.w	#4,d3
	add.w	po_dx,d3
	move.w	d3,render_ox
	sub.w	d0,d1
	asr.w	#1,d1
	neg.w	d1
	add.w	#VP_SCREEN_Y0*16,d1
	asr.w	#4,d1
	move.w	d1,render_oy
	move.l	PO_SET(a4),a3
	add.l	buffer,a3
	bsr	draw_set
.nx:	lea	PO_ENTRY(a4),a4
	dbra	d6,.p
	rts

; draw_set: frame d2 of the sprite set a3 (offset table + command lists) at
; render_ox/oy.  Preserves d6, a4, a5.
draw_set:
	movem.l	d6/a4-a5,-(sp)
	add.w	d2,d2
	add.w	(a3,d2.w),a3
	cmp.w	#SET_PARTS,(a3)
	beq.s	.parts
	move.l	a3,a4
	bsr	draw_tiles
	bra.s	.x
.parts:	move.w	2(a3),d6		; compound: its parts in the list's order
	addq.l	#6,a3
	bra.s	.pn
.p:	movem.l	d6/a3,-(sp)
	move.l	a3,a4
	add.w	(a3),a4
	bsr	draw_tiles
	movem.l	(sp)+,d6/a3
	addq.l	#4,a3
.pn:	dbra	d6,.p
.x:	movem.l	(sp)+,d6/a4-a5
	rts

; stage_load: the stage d0.w (STGn.DAT at the start of the buffer): its pointers
; relocated, its tables copied into the program (stage_copy), its values -> N set
; when the file cannot be read.  Preserves all registers.
stage_load:
	movem.l	d0-d3/a0-a3,-(sp)
	move.w	d0,stage_num
	add.b	#'0',d0
	move.b	d0,stg_digit
	lea	stg_name,a0
	move.l	buffer,a1
	bsr	lzb_load
	bmi	.x
	move.l	buffer,a1
	move.l	a1,d3
	move.l	SH_RELOC(a1),a0		; the pointers: + buffer
	add.l	d3,a0
	move.l	SH_NRELOC(a1),d1
	bra.s	.rd
.r:	move.l	(a0)+,d2
	add.l	d3,(a1,d2.l)
.rd:	subq.l	#1,d1
	bpl.s	.r
	move.l	SH_COPY(a1),a0		; the tables (offset.l, length.l each)
	add.l	d3,a0
	lea	stage_copy,a2
.c:	move.l	(a2)+,d0
	beq.s	.cd
	move.l	d0,a3
	move.l	(a0)+,d1
	add.l	d3,d1
	move.l	(a0)+,d2
	move.l	d1,a1
	bra.s	.cbd
.cb:	move.b	(a1)+,(a3)+
.cbd:	subq.l	#1,d2
	bpl.s	.cb
	bra.s	.c
.cd:	move.l	buffer,a1
	move.l	SH_WAVES(a1),d0
	add.l	d3,d0
	move.l	d0,stg_waves
	move.w	SH_WAVE_LAST+2(a1),stg_wave_last
	move.w	SH_BOSS_KIND+2(a1),stg_boss_kind
	move.w	SH_ITEM_BOMB+2(a1),stg_item_bomb
	move.w	SH_ITEM_OPT+2(a1),stg_item_opt
	move.w	SH_NRESTARTS+2(a1),stg_nrestarts
	move.w	SH_NWALL_POSTS+2(a1),stg_nwall_posts
	move.w	SH_NSECW+2(a1),stg_nsecw
	move.l	SH_SHOTS(a1),d0
	add.l	d3,d0
	move.l	d0,shot_tab
	move.l	SH_SHOTBOX(a1),d0
	add.l	d3,d0
	move.l	d0,shotbox_tab
	ifd	VP_SECTIONS
	clr.w	sec_cur			; (VP_PAL: section 0's palette)
	endc
	moveq	#0,d0			; (N clear)
.x:	movem.l	(sp)+,d0-d3/a0-a3
	rts

; stage_floor: the floor of the stage loaded (map, tiles, size, loop).  Preserves
; all registers.
stage_floor:
	movem.l	d0/a0,-(sp)
	move.l	buffer,a0
	move.l	SH_FLOOR_MAP(a0),d0
	add.l	a0,d0
	move.l	d0,floor_map_ptr
	move.l	SH_FLOOR_TILES(a0),d0
	add.l	a0,d0
	move.l	d0,floor_tiles_ptr
	move.w	SH_FLOOR_COLS+2(a0),floor_cols
	move.w	SH_FLOOR_LOOP+2(a0),floor_loop
	move.w	SH_FLOOR_LOOPW+2(a0),d0
	subq.w	#1,d0
	move.w	d0,floor_loopm
	move.l	SH_FLOOR_ANIM(a0),d0	; the tile animation
	add.l	a0,d0
	move.l	d0,floor_anim_ptr
	move.l	SH_FLOOR_AMASK(a0),d0
	add.l	a0,d0
	move.l	d0,floor_amask_ptr
	move.w	SH_FLOOR_ASTEP+2(a0),floor_astep
	move.w	SH_FLOOR_APM+2(a0),floor_apm
	move.w	SH_FLOOR_STATIC+2(a0),floor_static
	move.w	SH_FLOOR_HALF+2(a0),floor_half	; (a half speed back layer:
	move.l	SH_FRONT(a0),d0			;  the front layer drawn over it)
	beq.s	.nfr
	add.l	a0,d0
.nfr:	move.l	d0,front_ptr
	move.w	SH_FRONT_OVER+2(a0),front_over	; (over the objects: stages 1-4)
	ifd	NOFRONTOVER		; (test: not drawn again, as before 0.9.8)
	tst.w	front_over
	beq.s	.nfo
	clr.w	front_over
	clr.l	front_ptr
.nfo:
	endc
	ifd	NOFANIM			; (test: no tile animation)
	clr.w	floor_astep
	endc
	movem.l	(sp)+,d0/a0
	rts

;
; Decor objects ($6B6E, $6C26): graphics fixed on the floor (area descriptor
; +2 list: pos.w = image x, height.w, set.l, frame.w).  Each original frame
; creates the next one when the image x of screen column 0 + $150 reaches its
; pos (one per frame, 31 at most); one is freed when it is 160 px left of the
; screen.  Drawn after all the objects (the $1E0 list follows the $1D8 one,
; $5492) at X = pos - A20, Y = Y0 - height + A1E (A20 = image x on column 0,
; A1E = the floor row offset).
;
; decor_rewind: the list from its start, the pool empty.  Preserves all
; registers.
decor_rewind:
	movem.l	d0/a0,-(sp)
	move.l	buffer,a0
	move.l	SH_DECOR(a0),d0
	add.l	a0,d0
	move.l	d0,decor_ptr
	clr.w	decor_add
	lea	decor_pool,a0
	moveq	#DECOR_MAX-1,d0
.c:	clr.l	DC_SET(a0)
	lea	DC_ENTRY(a0),a0
	dbra	d0,.c
	movem.l	(sp)+,d0/a0
	rts

; decor_frame: one original frame of the decor objects.  Preserves all
; registers.
decor_frame:
	movem.l	d0-d2/a0-a1,-(sp)
	move.l	cam_fx16,d2		; d2: A20
	asr.l	#4,d2
	lea	decor_pool,a0		; free the ones far left
	moveq	#DECOR_MAX-1,d1
.f:	tst.l	DC_SET(a0)
	beq.s	.fn
	move.w	DC_POS(a0),d0
	sub.w	d2,d0
	cmp.w	#-160,d0
	bgt.s	.fn
	clr.l	DC_SET(a0)
.fn:	lea	DC_ENTRY(a0),a0
	dbra	d1,.f
	move.l	decor_ptr,a1		; the next one: A20 + $150 >= pos (A20 of the
	add.w	#$150,d2		;  original: ours - decor_add)
	sub.w	decor_add,d2
	sub.w	(a1),d2
	bmi.s	.x
	cmp.w	#-$7FFF,DC_H(a1)	; a jump ($8001): A20 -= pos - new pos, the list
	bne.s	.ent			;  goes on at the target
	move.w	(a1),d0
	sub.w	DC_SET(a1),d0
	add.w	d0,decor_add
	move.w	DC_SET+2(a1),d0
	mulu	#DC_ENTRY,d0
	move.l	buffer,a1
	move.l	SH_DECOR(a1),d1
	add.l	d1,a1
	add.l	d0,a1
	move.l	a1,decor_ptr
	bra.s	.x
.ent:	lea	decor_pool,a0
	moveq	#DECOR_MAX-2,d1		; (31 at most, $6B66)
.s:	tst.l	DC_SET(a0)
	beq.s	.new
	lea	DC_ENTRY(a0),a0
	dbra	d1,.s
	bra.s	.x
.new:	move.w	(a1)+,d0		; pos (ours: + decor_add), height
	add.w	decor_add,d0
	move.w	d0,(a0)+
	move.w	(a1)+,(a0)+
	move.l	(a1)+,d0		; set
	add.l	buffer,d0
	move.l	d0,(a0)+
	move.w	(a1)+,(a0)
	move.l	a1,decor_ptr
.x:	movem.l	(sp)+,d0-d2/a0-a1
	rts

; draw_decor: the decor objects (the Neo Geo sprite lines wrap at 512: an
; anchor at line DECOR_WRAP or below is above the screen).  Preserves a5.
draw_decor:
	ifd	NODECOR			; (test: no decor objects)
	rts
	endc
	move.l	cam_fx16,d4		; d4: A20
	asr.l	#4,d4
	move.l	floor_y0_16,d5		; d5: 180 + A1E
	sub.l	cam_fy16,d5
	asr.l	#4,d5
	add.w	#180,d5
	lea	decor_pool,a4
	moveq	#DECOR_MAX-1,d6
.d:	move.l	DC_SET(a4),d0
	beq.s	.n
	move.l	d0,a3
	move.w	DC_POS(a4),d0
	sub.w	d4,d0
	move.w	d0,render_ox
	move.w	d5,d0		; Neo Geo line 180 - (height - A1E), mod 512
	sub.w	DC_H(a4),d0
	and.w	#511,d0
	cmp.w	#DECOR_WRAP,d0
	blo.s	.yw
	sub.w	#512,d0
.yw:	add.w	#VP_SCREEN_Y0-180,d0
	move.w	d0,render_oy
	move.w	DC_FRAME(a4),d2
	movem.l	d4-d5,-(sp)
	bsr	draw_set
	movem.l	(sp)+,d4-d5
.n:	lea	DC_ENTRY(a4),a4
	dbra	d6,.d
	rts

; section_next ($DF10): a stage with sections (several counted objects): the
; next section's B list, its ticks from now.  Preserves all registers.
section_next:
	tst.l	secw_ptr
	beq.s	.x
	movem.l	d0/a0,-(sp)
	move.w	sec_index,d0
	addq.w	#1,d0
	cmp.w	stg_nsecw,d0
	bhs.s	.n
	move.w	d0,sec_index
	bsr.s	section_set
.n:	movem.l	(sp)+,d0/a0
.x:	rts

; section_set: the B list of section d0.w from stage_tick on.  Uses a0.
section_set:
	move.l	buffer,a0
	add.l	SH_SECW(a0),a0
	move.w	d0,-(sp)
	lsl.w	#2,d0
	move.l	(a0,d0.w),a0
	add.l	buffer,a0
	move.l	a0,secw_ptr
	move.w	stage_tick,secw_base
	move.w	(sp)+,d0
	rts

; stage_start: rewind the stage wave table and the camera, rebuild the floor
stage_start:
	moveq	#0,d0

; stage_restart: the stage from the restart point d0.w (restart_table: 0 =
; start, then after each checkpoint, $6360/$638E): objects and shots gone,
; camera at its scroll position, the waves of its section next ($DEAA).
stage_restart:
	move.l	a0,-(sp)		; counted objects ($CB56): for a count > 1,
	move.l	buffer,a0		;  minus the section (a6+$12)
	move.b	SH_COUNTED+3(a0),stg_count
	cmp.b	#1,stg_count
	beq.s	.cnt1
	sub.b	d0,stg_count
.cnt1:	sf	stage_clear
	move.l	(sp)+,a0
	move.w	d0,sec_index		; (sections: the restart point is the section)
	lea	restart_table,a0
	mulu	#6,d0
	add.w	d0,a0
	move.w	(a0)+,d1		; scroll position
	move.w	(a0)+,stage_tick
	move.w	(a0),d0
	lsl.w	#4,d0			; (WAVE_ENTRY)
	move.l	stg_waves,a0
	add.w	d0,a0
	move.l	a0,wave_ptr
	clr.l	secw_ptr		; sections: the B list of the restart point
	tst.w	stg_nsecw		;  (= counted objects destroyed, $DEAA)
	beq.s	.nsec
	move.w	sec_index,d0
	bsr	section_set
.nsec:
	ext.l	d1
	lsl.l	#4,d1
	move.l	d1,cam16
	bsr	decor_rewind
	lea	expl_data,a0		; no explosion left
	moveq	#EXPL_MAX*EXPL_ENTRY/2-1,d0
.cx:	clr.w	(a0)+
	dbra	d0,.cx
	ifd	VP_DEBRIS
	lea	debris_pool,a0
	move.w	#DB_MAX*DB_ENTRY/2-1,d0
.cdb:	clr.w	(a0)+
	dbra	d0,.cdb
	endc
	lea	form_flags,a0		; ($FF at a stage start, MAME)
	moveq	#256/4-1,d0
.cff:	move.l	#-1,(a0)+
	dbra	d0,.cff
	lea	enemy_data,a0		; no object left
	move.w	#ENEMY_MAX*ENEMY_ENTRY/2-1,d0
.cle:	clr.w	(a0)+
	dbra	d0,.cle
	lea	eshot_data,a0
	move.w	#ESHOT_MAX*ENEMY_ENTRY/2-1,d0
.clr:	clr.w	(a0)+
	dbra	d0,.clr
	clr.w	ce8
	clr.w	lat16
	clr.w	lat_tick
	bsr	cam_view
	move.l	d3,cam_fy16
	move.l	d2,cam_fx16
	bsr	floor_init
	tst.l	front_ptr
	beq.s	.nfi
	bsr	front_init
.nfi:	rts

; cam_view: floor_view at the normal speed (the objects, the decor and the
; front layer follow it; a half speed back layer does not).
cam_view:
	move.w	floor_half,-(sp)
	clr.w	floor_half
	bsr	floor_view
	move.w	(sp)+,floor_half
	rts

; draw_front: the front layer of a stage with a half speed floor (area 6) over
; the floor on the screen a6: from its ring buffer of the current fine shift
; (the objects' view: cam_fx16, cam_fy16), each group masked: empty ones
; skipped, opaque ones copied.  Preserves d6, a5, a6.
draw_front:
	movem.l	d6/a5,-(sp)
	move.l	cam_fx16,d0		; image x on column 0
	asr.l	#4,d0
	move.w	d0,d2			; buffer of the fine shift
	and.w	#15,d2
	mulu.w	#FRONT_LINE,d2
	lsl.l	#8,d2
	move.l	front_buf,a2
	add.l	d2,a2
	asr.w	#4,d0			; first ring group: the groups up to the end
	and.w	#31,d0			;  of the ring line (d4), then from its start
	moveq	#32,d4
	sub.w	d0,d4
	cmp.w	#20,d4
	bls.s	.g1
	moveq	#20,d4
.g1:	mulu.w	#FRONT_GROUP,d0
	add.w	d0,a2
	move.l	cam_fy16,d6		; ring line of screen line 0
	asr.l	#4,d6
	move.l	a6,a1
	move.w	#PLAY_H-1,d7
.line:	move.w	d6,d0
	and.w	#255,d0
	mulu.w	#FRONT_LINE,d0
	lea	(a2,d0.l),a0
	move.w	d4,d3			; d3: groups before the wrap
	moveq	#19,d5
.grp:	subq.w	#1,d3			; the end of the ring line: back to its start
	bpl.s	.gin
	lea	-32*FRONT_GROUP(a0),a0
	moveq	#127,d3
.gin:	move.w	VP_NPLANES*2(a0),d0	; mask
	beq.s	.skip
	cmp.w	#-1,d0
	beq.s	.copy
	not.w	d0
	move.w	(a1),d1
	and.w	d0,d1
	or.w	(a0),d1
	move.w	d1,(a1)
FO	set	2
	rept	VP_NPLANES-1
	move.w	FO(a1),d1
	and.w	d0,d1
	or.w	FO(a0),d1
	move.w	d1,FO(a1)
FO	set	FO+2
	endr
	bra.s	.skip
.copy:	move.l	(a0),(a1)
FO	set	4
	rept	VP_NPLANES/2-1
	move.l	FO(a0),FO(a1)
FO	set	FO+4
	endr
.skip:	lea	FRONT_GROUP(a0),a0
	lea	16(a1),a1
	dbra	d5,.grp
	addq.w	#1,d6
	dbra	d7,.line
	movem.l	(sp)+,d6/a5
	rts

; draw_front_over: the front layer of stages 1-4 over the sprites: as
; draw_front, only in the groups of the bands of 16 lines where tiles were drawn
; (front_dirty, set by DRAW_TILES; there the floor shows that layer already),
; the table then cleared.  Preserves d6, a5, a6.
draw_front_over:
	movem.l	d6/a5,-(sp)
	move.l	cam_fx16,d0		; (as draw_front)
	asr.l	#4,d0
	move.w	d0,d2
	and.w	#15,d2
	mulu.w	#FRONT_LINE,d2
	lsl.l	#8,d2
	move.l	front_buf,a2
	add.l	d2,a2
	asr.w	#4,d0
	and.w	#31,d0
	moveq	#32,d4
	sub.w	d0,d4
	cmp.w	#20,d4
	bls.s	.g1
	moveq	#20,d4
.g1:	mulu.w	#FRONT_GROUP,d0
	add.w	d0,a2
	move.l	cam_fy16,d6
	asr.l	#4,d6
	move.l	a6,a1
	lea	front_dirty,a3
	moveq	#0,d7			; screen line
.line:	move.w	d7,d0
	lsr.w	#4,d0
	move.l	(a3,d0.w*4),d2		; bit g: group g
	beq	.lnx
	move.l	a1,a4
	move.w	d6,d0
	and.w	#255,d0
	mulu.w	#FRONT_LINE,d0
	lea	(a2,d0.l),a0
	move.w	d4,d3
	moveq	#19,d5
.grp:	subq.w	#1,d3
	bpl.s	.gin
	lea	-32*FRONT_GROUP(a0),a0
	moveq	#127,d3
.gin:	lsr.l	#1,d2
	bcs.s	.do
	beq	.ldone			; (no group left on the line)
	bra	.skip
.do:	move.w	VP_NPLANES*2(a0),d0	; mask
	beq.s	.skip
	cmp.w	#-1,d0
	beq.s	.copy
	not.w	d0
	move.w	(a1),d1
	and.w	d0,d1
	or.w	(a0),d1
	move.w	d1,(a1)
FO	set	2
	rept	VP_NPLANES-1
	move.w	FO(a1),d1
	and.w	d0,d1
	or.w	FO(a0),d1
	move.w	d1,FO(a1)
FO	set	FO+2
	endr
	bra	.skip
.copy:	move.l	(a0),(a1)
FO	set	4
	rept	VP_NPLANES/2-1
	move.l	FO(a0),FO(a1)
FO	set	FO+4
	endr
.skip:	lea	FRONT_GROUP(a0),a0
	lea	16(a1),a1
	dbra	d5,.grp
.ldone:	move.l	a4,a1
.lnx:	lea	LINE_BYTES(a1),a1
	addq.w	#1,d6
	addq.w	#1,d7
	cmp.w	#PLAY_H,d7
	blo	.line
	moveq	#FRONT_BANDS-1,d0
.clr:	clr.l	(a3)+
	dbra	d0,.clr
	movem.l	(sp)+,d6/a5
	rts

; front_cell: build cell (column d0.w, row d1.w) of the front layer in its 16
; shifted buffers, from the bank tiles (planes + mask) of map columns d0 and
; d0+1 (empty: front_zero).  Preserves all registers.
front_cell:
	movem.l	d0-d7/a0-a6,-(sp)
	move.w	d1,d2			; map row * 2
	and.w	#VP_FLOOR_ROWS-1,d2
	add.w	d2,d2
	move.l	front_ptr,a5
	move.l	buffer,a6
	add.l	#VP_BANK,a6
	move.w	d0,d3			; tile of column c
	bsr	floor_mapcol
	mulu.w	#VP_FLOOR_ROWS*2,d3
	lea	(a5,d3.l),a0
	move.w	(a0,d2.w),d4
	lea	front_zero,a1
	beq.s	.t1
	subq.w	#1,d4
	mulu.w	#VP_TILE_BYTES,d4
	lea	(a6,d4.l),a1
.t1:	move.w	d0,d3			; tile of column c+1
	addq.w	#1,d3
	bsr	floor_mapcol
	mulu.w	#VP_FLOOR_ROWS*2,d3
	lea	(a5,d3.l),a0
	move.w	(a0,d2.w),d4
	lea	front_zero,a2
	beq.s	.t2
	subq.w	#1,d4
	mulu.w	#VP_TILE_BYTES,d4
	lea	(a6,d4.l),a2
.t2:	move.w	d0,d7			; ring group of column c
	and.w	#31,d7
	move.w	d7,d3
	mulu.w	#FRONT_GROUP,d3
	move.l	front_buf,a4
	add.w	d3,a4
	move.l	#FRONT_SHIFT,a3
	move.w	d1,d5			; first line of the cell
	lsl.w	#4,d5
	moveq	#15,d6
.row:	move.w	d5,d0
	and.w	#255,d0
	mulu.w	#FRONT_LINE,d0
	lea	(a4,d0.l),a6
	moveq	#VP_NPLANES,d4		; 6 planes, then the mask
.pl:	move.w	(a1)+,d0		; d0 = tile c << 16 | tile c+1
	swap	d0
	move.w	(a2)+,d0
	move.l	a6,a0
	moveq	#15,d3
.sg:	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	dbra	d3,.sg
.pln:	addq.l	#2,a6
	dbra	d4,.pl
	addq.w	#1,d5
	dbra	d6,.row
	movem.l	(sp)+,d0-d7/a0-a6
	rts

; --------------------------------------------------------------------------
; Floor: the stage floor image (VP_FLOOR_MAP of 16x16 cells, wrapping every 512
; lines) is kept in 16 ring buffers, one per horizontal fine shift s: in buffer s,
; ring group c & 31 of line R & 255 holds image pixels 16c+s .. 16c+s+15 of row R
; (groups 0-19 are repeated at 32-51).  Cells are built as the camera moves;
; each frame copies 320 x PLAY_H pixels of the buffer of the current shift.
; --------------------------------------------------------------------------

; floor_view: d0.l = image x on screen column 0, d1.l = image row on line 0
; (not wrapped), d2.l = that x in 1/16 px, d3.l = that row in 1/16 px:
; x16 = cam16 + lat16, row16 = 16 Y0 - (cam16 - lat16) / 2.
floor_view:
	move.w	lat16,d2			; lateral camera a6+$A1C (1/16 px of u)
	ext.l	d2
	move.l	cam16,d0
	move.l	d0,d3
	sub.l	d2,d3
	add.l	d2,d0
	tst.w	floor_static		; (layer mode $10: fixed, at its start)
	beq.s	.mov
	move.l	#SCROLL_START16,d0
	move.l	d0,d3
.mov:	tst.w	floor_half		; (layer mode 8: half speed)
	beq.s	.full
	asr.l	#1,d0
	asr.l	#1,d3
.full:	move.l	d0,d2
	asr.l	#4,d0
	asr.l	#1,d3
	neg.l	d3
	add.l	floor_y0_16,d3
	move.l	d3,d1
	asr.l	#4,d1
	rts

; floor_mapcol: d3.w = column of the floor map for image column d3.w (the end
; of the area loops)
floor_mapcol:
	cmp.w	floor_cols,d3
	blo.s	.ok
	sub.w	floor_loop,d3
	and.w	floor_loopm,d3		; (loop width: a power of two)
	add.w	floor_loop,d3
.ok:	rts

; floor_cell: build cell (column d0.w, row d1.w) in the 16 shifted buffers,
; from the floor tiles of columns d0 and d0+1.  Preserves all registers.
floor_cell:
	movem.l	d0-d7/a0-a6,-(sp)
	tst.w	floor_astep		; (tile animation: the cell at the current phase
	beq.s	.nph			;  in the 16 buffers)
	lea	fl_cphase,a0
	move.w	d0,d2
	and.w	#31,d2
	lsl.w	#4,d2
	move.w	d1,d3
	and.w	#15,d3
	add.w	d3,d2
	add.w	d2,a0
	move.b	floor_aphase+1,d2
	moveq	#15,d3
.ph:	move.b	d2,(a0)
	lea	512(a0),a0
	dbra	d3,.ph
.nph:
	move.w	d1,d2			; map row * 2
	and.w	#VP_FLOOR_ROWS-1,d2
	add.w	d2,d2
	move.l	floor_map_ptr,a5
	move.l	floor_tiles_ptr,a6
	move.w	d0,d3			; tile of column c
	bsr	floor_mapcol
	mulu.w	#VP_FLOOR_ROWS*2,d3
	lea	(a5,d3.l),a1
	moveq	#0,d4
	move.w	(a1,d2.w),d4
	bpl.s	.t1
	bsr	floor_atile
.t1:	mulu.w	#FLOOR_TILE,d4
	lea	(a6,d4.l),a1
	move.w	d0,d3			; tile of column c+1
	addq.w	#1,d3
	bsr	floor_mapcol
	mulu.w	#VP_FLOOR_ROWS*2,d3
	lea	(a5,d3.l),a2
	moveq	#0,d4
	move.w	(a2,d2.w),d4
	bpl.s	.t2
	bsr	floor_atile
.t2:	mulu.w	#FLOOR_TILE,d4
	lea	(a6,d4.l),a2
	move.w	d0,d3			; ring group of column c
	and.w	#31,d3
	move.w	d3,d7			; d7: repeated at +32 groups when < 20
	mulu.w	#FLOOR_GROUP,d3
	move.l	floor_buf,a4
	add.w	d3,a4
	move.l	#FLOOR_SHIFT,a3
	move.w	d1,d5			; first line of the cell
	lsl.w	#4,d5
	moveq	#15,d6
.row:	move.w	d5,d0
	and.w	#255,d0
	mulu.w	#FLOOR_LINE,d0
	lea	(a4,d0.l),a6
	moveq	#VP_NPLANES-1,d4
.pl:	move.w	(a1)+,d0		; d0 = tile c << 16 | tile c+1 (plane word)
	swap	d0
	move.w	(a2)+,d0
	move.l	a6,a0
	cmp.w	#20,d7
	bhs	.single
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*FLOOR_GROUP(a0)
	add.l	d0,d0
	add.l	a3,a0
	bra	.pln
.single:
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
.pln:	addq.l	#2,a6
	dbra	d4,.pl
	addq.w	#1,d5
	dbra	d6,.row
	movem.l	(sp)+,d0-d7/a0-a6
	rts

; The ring holds the built cells [fl_clo, fl_chi] x [fl_rlo, fl_rhi] (at most
; 32 columns x 16 rows); the view needs columns col0..col0+20 and rows
; row0-1..row0+12.

; floor_init: build the whole window
; floor_atile: d4.l = $8000 | animated cell entry -> its tile at the current
; phase (floor_aphase).  Uses a0.
floor_atile:
	and.w	#$7FFF,d4
	lsl.l	#4,d4
	add.w	floor_aphase,d4
	add.w	floor_aphase,d4
	move.l	floor_anim_ptr,a0
	move.w	(a0,d4.l),d4
	rts

; floor_animate: the tile animation (LSPC auto-animation): a phase every
; floor_astep original frames (d0.w frames this tick).  Each pre-shifted buffer
; keeps the phase of each of its cells (fl_cphase); floor_fresh brings the cells
; in view of the buffer shown to the current phase, FLOOR_ABUDGET per image (all
; of them would cost ~20 ms an image on a 16 MHz Falcon: a cell may show the
; previous phase a few images).  Preserves all registers.
floor_animate:
	tst.w	floor_astep
	beq.s	.x
	move.l	d0,-(sp)
	add.w	d0,floor_acount
	move.w	floor_acount,d0
	cmp.w	floor_astep,d0
	blo.s	.out
	sub.w	floor_astep,d0
	move.w	d0,floor_acount
	move.w	floor_aphase,d0
	addq.w	#1,d0
	and.w	floor_apm,d0
	move.w	d0,floor_aphase
.out:	move.l	(sp)+,d0
.x:	rts

; floor_fresh: the animated cells in view (d0.l, d1.l: image x, row of the screen's
; top left, floor_view) of the buffer of shift d2.w (0-15) not at the current
; phase built again (floor_cell1), at most FLOOR_ABUDGET, the columns from a
; rotating start.  Preserves all registers.
floor_fresh:
	tst.w	floor_astep
	beq	.x
	movem.l	d0-d7/a0-a3,-(sp)
	lea	fl_cphase,a0		; the phases of the buffer: 32 x 16 cells
	move.w	d2,d3
	lsl.w	#8,d3
	add.w	d3,d3
	add.w	d3,a0
	move.b	floor_aphase+1,d3
	asr.l	#4,d0			; columns col0..col0+20, rows row0-1..row0+12
	asr.l	#4,d1
	subq.w	#1,d1
	move.w	d0,a2			; a2: col0, a3: first row
	move.w	d1,a3
	move.l	floor_amask_ptr,a1
	moveq	#FLOOR_ABUDGET-1,d7
	moveq	#20,d6			; 21 columns from fl_scan
	move.w	fl_scan,d5
.c:	move.w	d5,d0
	add.w	a2,d0
	move.w	d0,d4			; rows with an animated tile
	exg	d3,d4
	bsr	floor_mapcol
	exg	d3,d4
	add.w	d4,d4
	add.w	d4,d4
	move.l	(a1,d4.w),d4
	beq.s	.nc
	move.w	a3,d1
	moveq	#13,d2			; (14 rows; d2: the shift again below)
.r:	move.w	d1,-(sp)
	and.w	#31,d1
	btst	d1,d4
	movem.w	(sp)+,d1		; (flags kept)
	beq.s	.nr
	move.w	d0,-(sp)		; its phase: buffer + (c & 31) x 16 + (r & 15)
	and.w	#31,d0
	lsl.w	#4,d0
	move.w	d1,-(sp)
	and.w	#15,d1
	add.w	d1,d0
	move.w	(sp)+,d1
	cmp.b	(a0,d0.w),d3
	beq.s	.same
	move.b	d3,(a0,d0.w)
	move.w	(sp)+,d0
	move.w	d2,-(sp)
	move.w	fl_shift,d2
	bsr	floor_cell1
	move.w	(sp)+,d2
	subq.w	#1,d7
	bmi.s	.full
	bra.s	.nr
.same:	move.w	(sp)+,d0
.nr:	addq.w	#1,d1
	dbra	d2,.r
.nc:	addq.w	#1,d5
	cmp.w	#21,d5
	blo.s	.nw
	moveq	#0,d5
.nw:	dbra	d6,.c
	bra.s	.out
.full:	move.w	d5,fl_scan		; (budget spent: start there next image)
.out:	movem.l	(sp)+,d0-d7/a0-a3
.x:	rts

; floor_cell1: cell (column d0.w, row d1.w) in the buffer of shift d2.w only (the
; tile animation).  Preserves all registers.
floor_cell1:
	movem.l	d0-d7/a0-a6,-(sp)
	move.w	d2,d7			; d7: shift
	move.w	d1,d2			; map row * 2
	and.w	#VP_FLOOR_ROWS-1,d2
	add.w	d2,d2
	move.l	floor_map_ptr,a5
	move.l	floor_tiles_ptr,a6
	move.w	d0,d3			; tile of column c
	bsr	floor_mapcol
	mulu.w	#VP_FLOOR_ROWS*2,d3
	lea	(a5,d3.l),a1
	moveq	#0,d4
	move.w	(a1,d2.w),d4
	bpl.s	.t1
	bsr	floor_atile
.t1:	mulu.w	#FLOOR_TILE,d4
	lea	(a6,d4.l),a1
	move.w	d0,d3			; tile of column c+1
	addq.w	#1,d3
	bsr	floor_mapcol
	mulu.w	#VP_FLOOR_ROWS*2,d3
	lea	(a5,d3.l),a2
	moveq	#0,d4
	move.w	(a2,d2.w),d4
	bpl.s	.t2
	bsr	floor_atile
.t2:	mulu.w	#FLOOR_TILE,d4
	lea	(a6,d4.l),a2
	move.w	d0,d3			; ring group of column c, in the buffer of the shift
	and.w	#31,d3
	move.w	d3,d6			; d6: repeated at +32 groups when < 20
	mulu.w	#FLOOR_GROUP,d3
	move.l	floor_buf,a4
	add.w	d3,a4
	move.w	d7,d3
	mulu.w	#FLOOR_LINE,d3		; (FLOOR_SHIFT = FLOOR_LINE x 256)
	lsl.l	#8,d3
	add.l	d3,a4
	move.w	d1,d0			; first line of the cell (a cell never wraps:
	lsl.w	#4,d0			;  16 lines from a multiple of 16)
	and.w	#255,d0
	mulu.w	#FLOOR_LINE,d0
	lea	(a4,d0.l),a0
	move.w	#FLOOR_LINE,a3
	moveq	#15,d3
	cmp.w	#20,d6
	bhs	.sgl
.rrow:
FO	set	0
	rept	VP_NPLANES
	move.w	(a1)+,d0
	swap	d0
	move.w	(a2)+,d0
	lsl.l	d7,d0
	swap	d0
	move.w	d0,FO(a0)
	move.w	d0,32*FLOOR_GROUP+FO(a0)
FO	set	FO+2
	endr
	add.l	a3,a0
	dbra	d3,.rrow
	bra	.done
.sgl:
FO	set	0
	rept	VP_NPLANES
	move.w	(a1)+,d0
	swap	d0
	move.w	(a2)+,d0
	lsl.l	d7,d0
	swap	d0
	move.w	d0,FO(a0)
FO	set	FO+2
	endr
	add.l	a3,a0
	dbra	d3,.sgl
.done:
	movem.l	(sp)+,d0-d7/a0-a6
	rts

; floor_init / floor_update: the floor layer (layer_init, layer_update with
; the floor's context; FLOOR_BUDGET cells a tick).
floor_init:
	move.l	a4,-(sp)
	lea	fl_clo,a4
	move.l	#floor_view,LC_VIEW(a4)
	move.l	#floor_cell,LC_CELL(a4)
	bsr	layer_init
	move.l	(sp)+,a4
	rts
floor_update:
	movem.l	d3/a4,-(sp)
	lea	fl_clo,a4
	move.w	floor_budget,d3
	bsr	layer_update
	movem.l	(sp)+,d3/a4
	rts

; front_init / front_update: the front layer of area 6 (its own ring buffers
; with a mask, at the normal speed view).
front_init:
	move.l	a4,-(sp)
	lea	fr_clo,a4
	move.l	#cam_view,LC_VIEW(a4)
	move.l	#front_cell,LC_CELL(a4)
	bsr	layer_init
	move.l	(sp)+,a4
	rts
front_update:
	movem.l	d3/a4,-(sp)
	lea	fr_clo,a4
	moveq	#FRONT_BUDGET,d3
	bsr	layer_update
	movem.l	(sp)+,d3/a4
	rts

	ifgt	PLAY_H-200
LAYER_ROWS	equ	16			; rows built by layer_init, from the one above the view
	else
LAYER_ROWS	equ	14
	endc
layer_init:
	movem.l	d0-d7/a0,-(sp)
	move.l	LC_VIEW(a4),a0
	jsr	(a0)
	asr.l	#4,d0
	asr.l	#4,d1
	move.w	d0,LC_CLO(a4)
	move.w	d0,d6
	add.w	#20,d6
	move.w	d6,LC_CHI(a4)
	subq.w	#1,d1
	move.w	d1,LC_RLO(a4)
	add.w	#LAYER_ROWS-1,d1
	move.w	d1,LC_RHI(a4)
	clr.w	LC_JOB(a4)
	move.w	LC_CLO(a4),d0
	move.w	d0,d4			; d4: column, d5: row
.col:	move.w	LC_RLO(a4),d5
	moveq	#LAYER_ROWS-1,d7
.r:	move.w	d4,d0
	move.w	d5,d1
	move.l	LC_CELL(a4),a0
	jsr	(a0)
	addq.w	#1,d5
	dbra	d7,.r
	addq.w	#1,d4
	cmp.w	d6,d4
	ble.s	.col
	movem.l	(sp)+,d0-d7/a0
	rts

; layer_update: build up to d3.w cells of the next column (right or left) or
; row (top or bottom) the view of the layer a4 needs.
layer_update:
	movem.l	d0-d7/a0,-(sp)
	move.w	d3,-(sp)
	move.l	LC_VIEW(a4),a0
	jsr	(a0)
	move.w	(sp)+,d3
	asr.l	#4,d0
	ifgt	PLAY_H-200
	moveq	#15,d2			; (the view's first line in its row)
	and.w	d1,d2
	endc
	asr.l	#4,d1
	move.w	d0,d4			; d4..d5: columns needed, d6..d7: rows
	ble.s	.c0			; one column ahead on the left too, as on the right: without it, the
	subq.w	#1,d4			;  camera swinging back to the left (the ship against a side) showed
.c0:	move.w	d0,d5			;  the new column before it was built (CT60 tester, 2026-12-17)
	add.w	#20,d5
	move.w	d1,d6
	ifgt	PLAY_H-200		; 224 lines: 14 rows and a line or more of the 15th, in a ring of 16:
	move.w	d1,d7			;  the one ahead is above or below, the nearer (none in the middle:
	add.w	#14,d7			;  a view that hesitates does not build them again and again)
	cmp.w	#6,d2
	bhs.s	.r0
	subq.w	#1,d6
.r0:	cmp.w	#10,d2
	blo.s	.r1
	addq.w	#1,d7
.r1:
	else
	subq.w	#1,d6
	move.w	d1,d7
	add.w	#12,d7
	endc
	subq.w	#1,d3
.cell:	tst.w	LC_JOB(a4)
	bne	.run
	cmp.w	LC_CHI(a4),d5		; column on the right?
	ble.s	.left
	bsr	.rows_fit
	move.w	LC_CHI(a4),d0
	addq.w	#1,d0
	move.w	d0,LC_CHI(a4)
	sub.w	#31,d0
	cmp.w	LC_CLO(a4),d0
	ble.s	.cjob
	move.w	d0,LC_CLO(a4)
	bra.s	.cjob
.left:	cmp.w	LC_CLO(a4),d4		; column on the left?
	bge.s	.top
	bsr	.rows_fit
	move.w	LC_CLO(a4),d0
	subq.w	#1,d0
	move.w	d0,LC_CLO(a4)
	add.w	#31,d0
	cmp.w	LC_CHI(a4),d0
	bge.s	.cjobl
	move.w	d0,LC_CHI(a4)
.cjobl:	move.w	LC_CLO(a4),LC_JC(a4)
	bra.s	.cj2
.cjob:	move.w	LC_CHI(a4),LC_JC(a4)		; column job: rows rlo..rhi
.cj2:	move.w	LC_RLO(a4),LC_JR(a4)
	move.w	LC_RHI(a4),LC_JEND(a4)
	move.w	#1,LC_JOB(a4)
	bra	.run
.top:	cmp.w	LC_RLO(a4),d6		; row at the top?
	bge.s	.bottom
	bsr	.cols_fit
	move.w	LC_RLO(a4),d0
	subq.w	#1,d0
	move.w	d0,LC_RLO(a4)
	move.w	d0,LC_JR(a4)
	add.w	#15,d0
	cmp.w	LC_RHI(a4),d0
	bge.s	.rjob
	move.w	d0,LC_RHI(a4)
	bra.s	.rjob
.bottom:	cmp.w	LC_RHI(a4),d7		; row at the bottom?
	ble	.done
	bsr	.cols_fit
	move.w	LC_RHI(a4),d0
	addq.w	#1,d0
	move.w	d0,LC_RHI(a4)
	move.w	d0,LC_JR(a4)
	sub.w	#15,d0
	cmp.w	LC_RLO(a4),d0
	ble.s	.rjob
	move.w	d0,LC_RLO(a4)
.rjob:	move.w	LC_CLO(a4),LC_JC(a4)		; row job: columns clo..chi
	move.w	LC_CHI(a4),LC_JEND(a4)
	move.w	#2,LC_JOB(a4)
.run:	move.w	LC_JC(a4),d0
	move.w	LC_JR(a4),d1
	move.l	LC_CELL(a4),a0
	jsr	(a0)
	cmp.w	#1,LC_JOB(a4)
	bne.s	.rj
	move.w	LC_JR(a4),d0		; column job: next row
	cmp.w	LC_JEND(a4),d0
	bge.s	.jdone
	addq.w	#1,LC_JR(a4)
	bra.s	.next
.rj:	move.w	LC_JC(a4),d0		; row job: next column
	cmp.w	LC_JEND(a4),d0
	bge.s	.jdone
	addq.w	#1,LC_JC(a4)
	bra.s	.next
.jdone:	clr.w	LC_JOB(a4)
.next:	dbra	d3,.cell
.done:	movem.l	(sp)+,d0-d7/a0
	rts
; keep only the rows (columns) the view needs before a column (row) job
.rows_fit:
	cmp.w	LC_RLO(a4),d6
	ble.s	.rf1
	move.w	d6,LC_RLO(a4)
.rf1:	cmp.w	LC_RHI(a4),d7
	bge.s	.rf2
	move.w	d7,LC_RHI(a4)
.rf2:	rts
.cols_fit:
	cmp.w	LC_CLO(a4),d4
	ble.s	.cf1
	move.w	d4,LC_CLO(a4)
.cf1:	cmp.w	LC_CHI(a4),d5
	bge.s	.cf2
	move.w	d5,LC_CHI(a4)
.cf2:	rts

; draw_floor: copy the play area from the buffer of the current shift to the
; screen a6.  Preserves all registers.
draw_floor:
	movem.l	d0-d7/a0-a6,-(sp)
	bsr	floor_view
	move.w	d0,d2			; buffer of the fine shift: s * FLOOR_SHIFT
	and.w	#15,d2
	move.w	d2,fl_shift
	bsr	floor_fresh		; (its animated cells at the current phase)
	mulu.w	#FLOOR_LINE,d2		; (FLOOR_SHIFT = FLOOR_LINE x 256)
	lsl.l	#8,d2
	move.l	floor_buf,a2
	add.l	d2,a2
	asr.l	#4,d0			; first ring group
	and.w	#31,d0
	mulu.w	#FLOOR_GROUP,d0
	add.w	d0,a2
	move.l	a6,a1
	move.w	d1,d6			; ring line of screen line 0
	move.w	#PLAY_H-1,d7
.line:	move.w	d6,d0			; planes 0-5 of the 20 groups (planes 6-7
	and.w	#255,d0			; of the screens stay 0)
	mulu.w	#FLOOR_LINE,d0
	lea	(a2,d0.l),a0
	ifeq	VP_NPLANES-6
	rept	6
	movem.l	(a0)+,d0-d5/a3-a5
	movem.l	d0-d2,(a1)
	movem.l	d3-d5,16(a1)
	movem.l	a3-a5,32(a1)
	lea	48(a1),a1
	endr
	movem.l	(a0)+,d0-d5
	movem.l	d0-d2,(a1)
	movem.l	d3-d5,16(a1)
	lea	32(a1),a1
	else				; (4 planes: 4 groups of 8 bytes a movem)
	rept	5
	movem.l	(a0)+,d0-d5/a3-a4
	movem.l	d0-d1,(a1)
	movem.l	d2-d3,16(a1)
	movem.l	d4-d5,32(a1)
	movem.l	a3-a4,48(a1)
	lea	64(a1),a1
	endr
	endc
	addq.w	#1,d6
	dbra	d7,.line
	movem.l	(sp)+,d0-d7/a0-a6
	rts


; spawn_wave: spawn the wave entry a1 ($E000 + $E10C, then the parts of a
; composite, $E49E).  Preserves all registers.
spawn_wave:
	movem.l	d0-d6/a0/a2,-(sp)
	move.w	2(a1),d2		; u (mirrored when the player is on the left side)
	moveq	#0,d5
	btst	#WF_MIRROR,11(a1)
	beq.s	.nom
	tst.w	pl_u
	bpl.s	.nom
	neg.w	d2
	moveq	#6,d5
.nom:	sub.w	lat16,d2		; relative to the lateral camera (a6+$A1C)
	move.w	4(a1),d3
	move.w	6(a1),d0
	move.w	8(a1),d1
	move.w	12(a1),d4
	bsr	spawn_kind
	move.l	spawned,d6
	beq	.out
	move.l	d6,a0
	btst	#WF_GATE,11(a1)
	beq.s	.nogate
	; $FF gate ($E24A): this is the wall; the fan (parent) at + (dv, du) holds it
	move.w	14(a1),d0
	lsl.w	#4,d0
	lea	gate_table,a2
	add.w	d0,a2
	move.l	6(a2),E_LO(a0)		; +$2A: lo, hi
	move.w	10(a2),E_LIM(a0)	; +$34
	move.w	(a2),d0
	add.w	2(a2),d3
	add.w	4(a2),d2
	moveq	#0,d4
	bsr	spawn_kind
	move.l	spawned,d0
	beq.s	.out
	move.l	d0,a2
	move.l	a0,E_LINK(a2)
	bra.s	.out
.nogate:	btst	#WF_CAPSULE,11(a1)
	beq.s	.out
	; $FF capsule ($E2E2): the item (param.b type.b) is held, animation [param]
	moveq	#0,d0
	move.b	15(a1),d0
	moveq	#0,d1
	move.b	14(a1),d1
	moveq	#0,d4
	bsr	spawn_kind
	move.l	spawned,d0
	beq.s	.out
	move.l	d0,a2
	move.l	a2,E_LINK(a0)
	exg	a0,a2
	move.w	d1,d0
	bsr	obj_anim
	move.w	#8,E_SUB(a0)
.out:	movem.l	(sp)+,d0-d6/a0/a2
	rts

; obj_anim ($E4F2): animation d0.w of the table +$1C of the object a0 (none
; when its entry is 0).  Preserves all registers.
obj_anim:
	movem.l	d0-d1/a1,-(sp)
	move.l	E_ATAB(a0),a1
	add.w	d0,a1
	add.w	d0,a1
	tst.w	(a1)
	beq.s	.no
	bsr	vm_set_anim
.no:	movem.l	(sp)+,d0-d1/a1
	rts

; spawn_kind: spawn the object of first part d0.w (kind): record param d1.w,
; u d2.w, v d3.w (camera-relative), heading d4.w, mirror bits d5.b, then the
; other parts of a composite ($E49E).  spawned = its slot (0: none, the
; spawn is lost).  Preserves all registers.
spawn_kind:
	movem.l	d0-d7/a0-a4,-(sp)
	clr.l	spawned
	bsr	free_slot
	beq	.out			; no free slot: this spawn is lost
	bsr	part_init
	move.l	a0,spawned
	move.l	a0,a3			; a3: first part, a4: previous part
	move.l	a0,a4
.part:	move.w	E_KIND(a4),d0
	lsl.w	#KT_SHIFT,d0
	lea	kind_table,a2
	add.w	d0,a2
	move.w	KT_NEXT(a2),d0
	bmi.s	.out
	bsr	free_slot
	beq.s	.out
	lsl.w	#KT_SHIFT,d0
	lea	kind_table,a2
	add.w	d0,a2
	lsr.w	#KT_SHIFT,d0
	move.w	E_U(a3),d2
	move.w	E_V(a3),d3
	cmp.b	#$FF,KT_STATE(a2)	; (a segment of a chain, op 1 $E456: at the
	beq.s	.seg			;  first part; offsets: distance, delay)
	add.w	KT_OFFU(a2),d2
	add.w	KT_OFFV(a2),d3
.seg:	bsr	part_init
	move.l	a3,E_PARENT(a0)
	move.l	a0,E_CHILD(a4)
	bset	#VF_CHILD,E_VFLAGS(a0)
	move.w	KT_OFFV(a2),E_OFFV(a0)
	move.w	KT_OFFU(a2),E_OFFU(a0)
	btst	#3,KT_FLAGS(a2)		; parts without +$1 bit 3 are not destroyed
	bne.s	.dest			; on their own
	clr.w	E_HP(a0)
.dest:	move.l	a0,a4
	bra.s	.part
.out:	movem.l	(sp)+,d0-d7/a0-a4
	rts

; run_chain: one original frame of the segments of the chain whose head is a0
; (state 4, $D4FC): the first frame they are put in a line behind it ($D5C0),
; then each one moves along its heading at the speed of the one before, turns
; to it and is put at its distance (E_OFFV, +$2A) from it ($D716); its
; animation starts after E_OFFU frames (+$2C).  Preserves all registers.
run_chain:
	movem.l	d0-d7/a0-a2,-(sp)
	move.l	a0,a1			; a1: the one before
	move.l	E_CHILD(a0),d0
	beq	.out
	move.l	d0,a0
	tst.w	E_SUB(a1)		; the first frame ($D5C0)
	bne.s	.run
	move.w	#1,E_SUB(a1)
	move.w	E_V(a1),d1		; heading from the first segment to the head
	sub.w	E_V(a0),d1
	move.w	E_U(a1),d2
	sub.w	E_U(a0),d2
	bsr	vm_atan2
	move.b	d0,d7
	add.b	#$80,d0
	bsr	vm_sincos		; d0 sin, d1 cos
	move.w	d0,d4
	move.w	d1,d5
.ini:	move.b	d7,E_ANGLE(a0)
	move.w	E_OFFV(a0),d6
	move.w	d4,d0
	move.w	d5,d1
	muls	d6,d0
	muls	d6,d1
	asr.l	#8,d0
	asr.l	#8,d1
	add.w	E_V(a1),d1
	add.w	E_U(a1),d0
	move.w	d1,E_V(a0)
	move.w	d0,E_U(a0)
	move.l	a0,a1
	move.l	E_CHILD(a0),d0
	beq	.out
	move.l	d0,a0
	bra.s	.ini
.run:	moveq	#0,d0			; move along its heading at the speed of the
	move.b	E_ANGLE(a0),d0		; one before ($D75C)
	bsr	vm_sincos
	move.b	E_SPEED(a1),d2
	move.b	d2,E_SPEED(a0)
	ext.w	d2
	muls	d2,d0
	muls	d2,d1
	asr.l	#8,d0
	asr.l	#8,d1
	add.w	d1,E_V(a0)
	add.w	d0,E_U(a0)
	move.w	E_V(a1),d1		; turn to the one before, at its distance
	sub.w	E_V(a0),d1
	move.w	E_U(a1),d2
	sub.w	E_U(a0),d2
	bsr	vm_atan2
	move.b	d0,E_ANGLE(a0)
	add.b	#$80,d0
	bsr	vm_sincos
	move.w	E_OFFV(a0),d2
	muls	d2,d0
	muls	d2,d1
	asr.l	#8,d0
	asr.l	#8,d1
	add.w	E_V(a1),d1
	add.w	E_U(a1),d0
	move.w	d1,E_V(a0)
	move.w	d0,E_U(a0)
	move.b	E_RATE(a1),E_RATE(a0)	; ($D7EA)
	tst.w	E_OFFU(a0)		; its animation after a delay ($D81E)
	beq.s	.beh
	subq.w	#1,E_OFFU(a0)
	bra.s	.nx
.beh:	bsr	vm_frame
.nx:	move.l	a0,a1
	move.l	E_CHILD(a0),d0
	beq.s	.out
	move.l	d0,a0
	bra	.run
.out:	movem.l	(sp)+,d0-d7/a0-a2
	rts

; free_slot: a0 = a free enemy slot (Z set when none).  Uses d7.
free_slot:
	lea	enemy_data,a0
	moveq	#ENEMY_MAX-1,d7
.f:	tst.w	E_ACT(a0)
	beq.s	.got
	lea	ENEMY_ENTRY(a0),a0
	dbra	d7,.f
	moveq	#0,d7
	rts
.got:	moveq	#1,d7
	rts

; part_init: start the part d0.w (kind) in the slot a0: record param d1.w,
; u d2.w, v d3.w (camera-relative), heading d4.w, mirror bits d5.b ($E3A2;
; path: + param x 2 + relative word when indexed).  Preserves all registers.
part_init:
	movem.l	d0-d7/a1-a4,-(sp)
	move.l	a0,a1
	moveq	#ENEMY_ENTRY/2-1,d6
.clr:	clr.w	(a1)+
	dbra	d6,.clr
	move.w	d0,E_KIND(a0)
	addq.w	#1,obj_serial		; (never 0)
	bne.s	.ser
	addq.w	#1,obj_serial
.ser:	move.w	obj_serial,E_SERIAL(a0)
	lsl.w	#KT_SHIFT,d0
	lea	kind_table,a2
	add.w	d0,a2
	move.w	KT_HP(a2),E_HP(a0)
	move.w	d2,E_U(a0)
	move.w	d3,E_V(a0)
	move.w	d1,E_PARAM(a0)
	move.b	d5,E_MIRROR(a0)
	move.l	KT_PATH(a2),d6
	beq.s	.nop
	add.l	vm_rombias,d6
	move.l	d6,a1
	tst.b	KT_PIDX(a2)
	beq.s	.pset
	add.w	d1,a1
	add.w	d1,a1
	add.w	(a1),a1
.pset:	move.l	a1,d6
.nop:	move.l	d6,E_PC(a0)
	move.l	KT_ATAB(a2),d6
	beq.s	.noa
	add.l	vm_rombias,d6
.noa:	move.l	d6,E_ATAB(a0)
	bsr	vm_init
	move.w	d4,E_ANGLE(a0)
	st	E_FRAME(a0)		; nothing shown until its first frame
	move.w	#-1000,E_X(a0)
	move.w	#-1000,E_Y(a0)
	move.w	#1,E_ACT(a0)
	movem.l	(sp)+,d0-d7/a1-a4
	rts

; run_parts: one original frame of the parts of the first part a0 ($D460):
; each is placed at the first part + its offset, runs its scripts, and keeps
; its new offset (a chain, state 4: run_chain).  Preserves all registers.
run_parts:
	move.l	a2,-(sp)
	move.w	E_KIND(a0),-(sp)
	move.w	(sp),d0
	lsl.w	#KT_SHIFT,d0
	lea	kind_table,a2
	cmp.b	#4,KT_STATE(a2,d0.w)
	movem.w	(sp)+,d0		; (flags kept)
	move.l	(sp)+,a2
	beq	run_chain
	movem.l	d0/a0-a1,-(sp)
	move.l	a0,a1
.p:	move.l	E_CHILD(a0),d0
	beq.s	.out
	move.l	d0,a0
	move.w	E_V(a1),d0
	add.w	E_OFFV(a0),d0
	move.w	d0,E_V(a0)
	move.w	E_U(a1),d0
	add.w	E_OFFU(a0),d0
	move.w	d0,E_U(a0)
	bsr	vm_frame
	move.w	E_V(a0),d0
	sub.w	E_V(a1),d0
	move.w	d0,E_OFFV(a0)
	move.w	E_U(a0),d0
	sub.w	E_U(a1),d0
	move.w	d0,E_OFFU(a0)
	bra.s	.p
.out:	movem.l	(sp)+,d0/a0-a1
	rts

; obj_state: the state handler work of the object a0 after its scripts, one
; original frame: gate fan ($D9CA: spin -> wall push, frame, friction), gate
; wall ($DA98: push, shown posts), capsule ($DC50: its item follows it and
; runs its behaviour).  Preserves all registers.
obj_state:
	movem.l	d0/a2,-(sp)		; (only states 5-7 do something)
	moveq	#0,d0
	move.w	E_KIND(a0),d0
	lsl.w	#KT_SHIFT,d0
	lea	kind_table+KT_STATE,a2
	move.b	(a2,d0.l),d0
	subq.b	#5,d0
	cmp.b	#2,d0
	movem.l	(sp)+,d0/a2		; (movem: flags kept)
	bls.s	.work
	rts
.work:
	movem.l	d0-d7/a1-a4,-(sp)
	move.w	E_KIND(a0),d0
	lsl.w	#KT_SHIFT,d0
	lea	kind_table,a2
	add.w	d0,a2
	move.b	KT_STATE(a2),d0
	cmp.b	#5,d0
	beq.s	.fan
	cmp.b	#6,d0
	beq	.wall
	cmp.b	#7,d0
	beq	.cap
	bra	.out

	; fan: +$1C = frames.w, push.w (per hit), motion.w, frame table
.fan:	move.l	E_ATAB(a0),a3
	move.w	E_SPIN(a0),d0
	beq	.out
	move.w	d0,d1			; d1: wall motion = spin x motion / 65536
	muls	4(a3),d1
	swap	d1
	move.l	E_LINK(a0),d2
	beq	.fang
	move.l	d2,a1
	move.l	E_ATAB(a1),a2		; wall extent: u + table words 0, 1
	add.w	(a2),a2
	move.w	E_U(a1),d2
	move.w	d2,d3
	add.w	(a2)+,d2
	add.w	(a2)+,d3
	moveq	#-$40,d4		; the fan blade on the side of the motion
	tst.w	d1
	bpl.s	.f1
	neg.w	d4
.f1:	add.w	E_U(a0),d4
	cmp.w	d4,d2
	bgt.s	.fang
	cmp.w	d4,d3
	blt.s	.fang
	move.w	E_LIM(a1),d2		; +$34: limit of the wall world u (its
	bmi.s	.fneg			; sign: the side it may be pushed to)
	tst.w	d1
	ble.s	.f2
	asr.w	#1,d1			; pushed towards the limit: half speed
	asr.w	E_SPIN(a0)
.f2:	move.w	d1,E_PUSH(a1)
	add.w	E_U(a1),d1
	add.w	lat16,d1
	add.w	d2,d2
	asr.w	#1,d2
	cmp.w	d2,d1
	ble.s	.fang
	bra.s	.fclmp
.fneg:	tst.w	d1
	bge.s	.f3
	asr.w	#1,d1
	asr.w	E_SPIN(a0)
.f3:	move.w	d1,E_PUSH(a1)
	add.w	E_U(a1),d1
	add.w	lat16,d1
	add.w	d2,d2
	asr.w	#1,d2
	cmp.w	d2,d1
	bge.s	.fang
.fclmp:	sub.w	E_U(a1),d2		; stopped at the limit
	sub.w	lat16,d2
	move.w	d2,E_PUSH(a1)
	clr.w	E_SPIN(a0)
.fang:	add.w	E_ANGLE(a0),d0		; angle += spin, frame from the table
	move.w	d0,E_ANGLE(a0)
	add.w	d0,d0
	add.w	d0,d0
	mulu	(a3),d0
	swap	d0
	move.b	6(a3,d0.w),E_FIELD(a0)
	move.w	E_SPIN(a0),d0		; friction: spin -= (spin + 15) / 16,
	beq	.out			; 0 when it changes sign
	move.w	d0,d1
	add.w	#$F,d1
	asr.w	#4,d1
	beq.s	.fz
	add.w	#$8000,d0
	sub.w	d1,d0
	bvs.s	.fz
	sub.w	#$8000,d0
	bra.s	.fs
.fz:	moveq	#0,d0
.fs:	move.w	d0,E_SPIN(a0)
	bra.s	.out

	; wall: pushed by its fan, posts shown where their world u is in [lo, hi)
.wall:	move.w	E_PUSH(a0),d0
	add.w	d0,E_U(a0)
	clr.w	E_PUSH(a0)
	move.l	E_ATAB(a0),a2		; table: first post u, ?, then frame.w, du.w
	add.w	(a2),a2
	move.w	E_U(a0),d0
	add.w	lat16,d0
	add.w	(a2),d0
	addq.l	#4,a2
	moveq	#0,d1
	moveq	#0,d2
	move.w	stg_nwall_posts,d3
	subq.w	#1,d3
.wp:	cmp.w	E_LO(a0),d0
	blt.s	.wh
	cmp.w	E_HI(a0),d0
	bge.s	.wh
	bset	d2,d1
.wh:	addq.w	#1,d2
	addq.l	#2,a2
	add.w	(a2)+,d0
	dbra	d3,.wp
	move.w	d1,E_MASK(a0)
	bra.s	.out

	; capsule: the held item is placed on it and runs its behaviour
.cap:
	ifd	ITEMTEST
	addq.w	#1,E_SPIN(a0)		; (test: broken after 40 frames)
	cmp.w	#40,E_SPIN(a0)
	bne.s	.capt
	move.l	a0,a1
	bsr	destroy_part
	bra	.out
.capt:
	endc
	move.l	E_LINK(a0),d0
	beq	.out
	move.l	d0,a1
	move.w	E_V(a0),E_V(a1)
	move.w	E_U(a0),E_U(a1)
	move.l	a0,-(sp)
	move.l	a1,a0
	bsr	vm_beh
	move.l	(sp)+,a0
.out:	movem.l	(sp)+,d0-d7/a1-a4
	rts

; item_touch ($BACE): Z clear when the item a0 touches the player (boxes of
; $18200).  Uses d0.
item_touch:
	movem.l	d1-d7/a1-a3,-(sp)
	move.w	E_KIND(a0),d0
	lsl.w	#KT_SHIFT,d0
	lea	kind_table,a2
	add.w	d0,a2
	bsr	obj_boxes
	beq.s	.no
	move.w	(a3)+,d0
	subq.w	#1,d0
	move.w	d0,hit_nbox
	move.l	a3,hit_boxes
	move.w	pl_v,d4
	move.w	pl_u,d5
	move.w	#VP_BOX_PLAYER_V,d6
	move.w	#VP_BOX_PLAYER_U,d7
	bsr	hit_boxes_test
	move.w	d4,d0
	bra.s	.out
.no:	moveq	#0,d0
.out:	movem.l	(sp)+,d1-d7/a1-a3
	tst.w	d0
	rts

; item_take ($DD52): the player takes the item a0: code by item type and frame,
; $AA00; the bonus score shows its value, the others vanish.  Preserves all
; registers.
item_take:
	movem.l	d0-d2/a1,-(sp)
	moveq	#4,d1			; type $02: options
	move.w	E_KIND(a0),d2
	cmp.w	stg_item_opt,d2
	beq.s	.give
	bsr	vm_shown
	move.w	E_KIND(a0),d2
	sub.w	stg_item_bomb,d2
	exg	d0,d2			; (d2 = frame, d0 = 0 for type $01; exg keeps the flags)
	bne.s	.t3e
	moveq	#1,d1			; type $01: W 1, H 3, F 2, star 6
	cmp.w	#$F,d2
	blo.s	.give
	moveq	#3,d1
	cmp.w	#$1D,d2
	blo.s	.give
	moveq	#2,d1
	cmp.w	#$3D,d2
	blo.s	.give
	moveq	#6,d1
	bra.s	.give
.t3e:	moveq	#7,d1			; type $3E: extra life on frame $19,
	cmp.w	#$19,d2			; else shield
	beq.s	.give
	moveq	#5,d1
.give:	bsr	give_item
	tst.w	d0
	beq.s	.gone
	move.w	#ITEM_BONUS,E_SUB(a0)	; bonus n: its score, 16 px higher
	move.w	#BONUS_TIME,E_SPIN(a0)
	add.w	d0,d0
	add.w	#BONUS_FRAME-2,d0
	move.b	d0,E_FIELD(a0)
	bclr	#VF_DIR,E_VFLAGS(a0)
	clr.b	E_BEH(a0)
	add.w	#$100,E_V(a0)
	sub.w	#$100,E_U(a0)
	bra.s	.out
.gone:	clr.w	E_ACT(a0)
.out:	movem.l	(sp)+,d0-d2/a1
	rts

; give_item ($AA00): item code d1 (1-3 bomb, 4 options, 5 shield, 6 bonus,
; 7 extra life); d0 = bonus count shown (0 none).  Preserves d1-d7/a0-a6.
give_item:
	movem.l	d1-d2/a1,-(sp)
	moveq	#0,d0
	cmp.w	#3,d1
	bhi.s	.nbomb
	lea	bomb_types,a1		; bombs: the oldest is dropped when full
	move.w	bomb_count,d2
	cmp.w	#BOMB_MAX,d2
	blo.s	.badd
	move.b	1(a1),(a1)
	move.b	2(a1),1(a1)
	move.b	d1,2(a1)
	bra.s	.bsnd
.badd:	move.b	d1,(a1,d2.w)
	addq.w	#1,bomb_count
.bsnd:	move.w	#$DC,d0			; the pickup ($AA6C)
	bsr	snd_req
	moveq	#0,d0
	bra.s	.out
.nbomb:	cmp.w	#4,d1
	bne.s	.nopt
	bsr	options_add		; d0 = bonus count when already there
	bra.s	.out
.nopt:	cmp.w	#5,d1
	bne.s	.nshd
	bsr	shield_add
	bra.s	.out
.nshd:	cmp.w	#6,d1
	bne.s	.nbon
	bsr	bonus_add
	bra.s	.out
.nbon:	cmp.w	#MAX_LIVES,lives	; 7: extra life ($AB80)
	bhs.s	.lsnd
	addq.w	#1,lives
.lsnd:	move.w	#$DA,d0			; (also at the maximum: $ABA6)
	bsr	snd_req
	moveq	#0,d0
.out:	movem.l	(sp)+,d1-d2/a1
	rts

; bonus_add ($AB2C): next score bonus (count max 8, BCD table $B234); d0 =
; the count.  Preserves the other registers.
bonus_add:
	move.l	a1,-(sp)
	move.w	bonus_count,d0
	cmp.w	#BONUS_MAX,d0
	bhs.s	.add
	addq.w	#1,d0
	move.w	d0,bonus_count
.add:	lea	bonus_scores-4,a1
	add.w	d0,a1
	add.w	d0,a1
	add.w	d0,a1
	add.w	d0,a1
	move.l	(a1),d0
	bsr	score_add
	move.w	#$DD,d0			; ($AB72)
	bsr	snd_req
	move.w	bonus_count,d0
	move.l	(sp)+,a1
	rts

; score_add: score += d0.l, extra lives at the thresholds.  Preserves all.
score_add:
	movem.l	d0-d1,-(sp)
	tst.b	demo_on			; (none in a demo)
	bne.s	.out
	add.l	d0,score
	move.l	score,d1
	cmp.l	hiscore,d1
	bls.s	.nhi
	move.l	d1,hiscore
.nhi:
	cmp.l	next_life,d1
	blo.s	.out
	cmp.w	#MAX_LIVES,lives
	bge.s	.out
	addq.w	#1,lives
	move.w	#$DA,d0			; extra life ($7242 -> $AB80: $ABA6)
	bsr	snd_req
	move.l	next_life,d1
	add.l	#EXTRA_LIFE_N,d1
	move.l	d1,next_life
.out:	movem.l	(sp)+,d0-d1
	rts


bonus_scores:	dc.l	500,1000,3310,5000,10000,33100,50000,81560	; $B234 (BCD there)

; obj_hit_chain: obj_hit for the first part a0 and each of its parts.
; Preserves all registers.
obj_hit_chain:
	movem.l	d0/a0/a2,-(sp)
.o:	move.l	E_CHILD(a0),-(sp)	; (a destroyed part leaves the chain)
	move.w	E_KIND(a0),d0
	lsl.w	#KT_SHIFT,d0
	lea	kind_table,a2
	add.w	d0,a2
	bsr	obj_hit
	move.l	(sp)+,d0
	move.l	4(sp),a2		; (first part)
	tst.w	E_ACT(a2)
	beq.s	.out
	move.l	d0,a0
	tst.l	d0
	bne.s	.o
.out:	movem.l	(sp)+,d0/a0/a2
	rts

; kill_chain: remove the first part a0 and its parts.  Preserves all registers.
kill_chain:
	movem.l	d0/a0,-(sp)
	btst	#2,E_FLAGS1(a0)		; ($CF62 also counts a counted object removed)
	beq.s	.ncnt
	bsr	section_next
	subq.b	#1,stg_count
	bgt.s	.ncnt
	st	stage_clear
.ncnt:	move.l	E_LINK(a0),d0		; a capsule takes its held item ($DBF8),
	beq.s	.k			; a fan drops its wall ($D99A)
	clr.l	E_LINK(a0)
	exg	d0,a0
	cmp.w	#ITEM_HELD,E_SUB(a0)
	bne.s	.kl
	clr.w	E_ACT(a0)
.kl:	exg	d0,a0
.k:	clr.w	E_ACT(a0)
	move.l	E_CHILD(a0),d0
	clr.l	E_CHILD(a0)
	clr.l	E_PARENT(a0)
	move.l	d0,a0
	tst.l	d0
	bne.s	.k
	movem.l	(sp)+,d0/a0
	rts

; destroy_part: the part a1 is destroyed: explosion; a first part takes its
; parts with it, a part leaves the chain.  A part with a death path (op $30)
; runs it instead ($CE74): no more hits, its script makes the debris and
; removes it (op $31), counted then.  Preserves all registers.
destroy_part:
	movem.l	d0/a0-a2,-(sp)
	move.l	E_DEATH(a1),d0
	beq.s	.nodp
	move.l	d0,E_PC(a1)
	clr.l	E_DEATH(a1)
	bset	#VF_DYING,E_VFLAGS(a1)	; (+$57 |= $20, +$1 |= 2)
	bset	#1,E_FLAGS1(a1)
	bra	.out
.nodp:	btst	#2,E_FLAGS1(a1)		; a counted object ($CF64, $CFBC): the last one
	beq.s	.ncnt			;  clears the stage ($CF86)
	bsr	section_next
	subq.b	#1,stg_count
	bgt.s	.ncnt
	st	stage_clear
.ncnt:	move.l	E_LINK(a1),d0		; capsule ($DC2C): its item is released,
	beq.s	.nolink			; animation [param + 1]
	clr.l	E_LINK(a1)
	move.l	d0,a0
	cmp.w	#ITEM_HELD,E_SUB(a0)
	bne.s	.nolink
	move.w	#ITEM_FREE,E_SUB(a0)
	move.w	E_PARAM(a0),d0
	addq.w	#1,d0
	bsr	obj_anim
.nolink:	move.l	E_PARENT(a1),d0
	bne.s	.child
.all:	bsr	expl_enemy		; first part: all the parts explode
	clr.w	E_ACT(a1)
	move.l	E_CHILD(a1),d0
	clr.l	E_CHILD(a1)
	move.l	d0,a1
	tst.l	d0
	bne.s	.all
	bra.s	.out
.child:	move.l	d0,a0			; unlink from the chain of its first part
.find:	move.l	E_CHILD(a0),d0
	beq.s	.gone
	cmp.l	d0,a1
	beq.s	.unl
	move.l	d0,a0
	bra.s	.find
.unl:	move.l	E_CHILD(a1),E_CHILD(a0)
.gone:	bsr	expl_enemy
	clr.w	E_ACT(a1)
	clr.l	E_CHILD(a1)
	clr.l	E_PARENT(a1)
.out:	movem.l	(sp)+,d0/a0-a2
	rts

; remove_part: the part a1 (not a first part) removed by its script (op $31:
; $CECE, then $CF62): it leaves the chain, without debris.  Preserves all
; registers.
remove_part:
	movem.l	d0/a0,-(sp)
	btst	#2,E_FLAGS1(a1)		; (a counted part)
	beq.s	.ncnt
	bsr	section_next
	subq.b	#1,stg_count
	bgt.s	.ncnt
	st	stage_clear
.ncnt:	move.l	E_PARENT(a1),a0
.find:	move.l	E_CHILD(a0),d0
	beq.s	.gone
	cmp.l	d0,a1
	beq.s	.unl
	move.l	d0,a0
	bra.s	.find
.unl:	move.l	E_CHILD(a1),E_CHILD(a0)
.gone:	clr.w	E_ACT(a1)
	clr.l	E_CHILD(a1)
	clr.l	E_PARENT(a1)
	movem.l	(sp)+,d0/a0
	rts

; vm_spawn_record ($2F -> $DFCE, $E000): spawn the record a1 (flags.w u.w v.w
; param.b type.b) for the object a0; u & 3 = 3: relative to it ($E0B6, then
; mode 0 of $E10C).  Preserves all registers.
vm_spawn_record:
	ifnd	VMTEST
	movem.l	d0-d5/a2,-(sp)
	move.w	(a1),d0			; condition (difficulty 1, a6+$3 = 1)
	move.w	d0,d1
	and.w	#3,d1
	move.w	d0,d2
	lsr.w	#4,d2
	and.w	#15,d2
	tst.w	d0
	bmi.s	.exact
	cmp.w	#REC_A,d1
	bhi.s	.out
	tst.w	d2
	beq.s	.ok
	cmp.w	#REC_3,d2
	bhi.s	.out
	bra.s	.ok
.exact:	cmp.w	#REC_A,d1
	bne.s	.out
	tst.w	d2
	beq.s	.ok
	cmp.w	#REC_3,d2
	bne.s	.out
.ok:	move.w	2(a1),d2		; u
	move.w	4(a1),d3		; v
	move.w	d2,d0
	and.w	#3,d0
	beq.s	.m0
	cmp.w	#3,d0
	bne.s	.out			; (modes 1, 2: not used by these records)
	move.w	E_U(a0),d0		; relative to the object
	add.w	lat16,d0
	and.w	#$FFF0,d0
	asr.w	#1,d0
	add.w	d0,d2
	move.w	E_V(a0),d0
	lsr.w	#4,d0
	add.w	d0,d3
.m0:	and.w	#$FFF8,d2		; mode 0: u = 2 u - a6+$A1C, v = 16 v
	add.w	d2,d2
	sub.w	lat16,d2
	lsl.w	#4,d3
	moveq	#0,d0
	move.b	7(a1),d0
	lea	type_kind,a2
	move.b	(a2,d0.w),d0
	cmp.b	#$FF,d0
	beq.s	.out			; type not handled
	moveq	#0,d1
	move.b	6(a1),d1
	moveq	#0,d4
	moveq	#0,d5
	bsr	spawn_kind
.out:	movem.l	(sp)+,d0-d5/a2
	endc
	rts

; vm_debris ($E860, opcode $35): debris of the object a0: an explosion
vm_debris:
	ifnd	VMTEST
	movem.l	d0-d2/a1-a2,-(sp)
	move.l	a0,a1
	bsr	expl_enemy
	movem.l	(sp)+,d0-d2/a1-a2
	endc
	rts

; player_frame: one original frame of the player and the camera (d6 = dv, d7 =
; du of the stick), see tools-py/vp_camera.py: $66AC (a6+$A1C = $CE8 / 2, scroll
; +0.5 px), $979E/$98D2 (move, floor side limits, v range), $9AB0 + $9968
; (camera follow).  Preserves all registers.
player_frame:
	movem.l	d0-d5,-(sp)
	move.w	ce8,d0
	asr.w	#1,d0
	move.w	d0,lat16
	add.l	#CAMERA_DV,cam16
	move.w	pl_u,d4			; d4: u at the frame start (+$64)
	move.w	pl_v,d0
	add.w	d6,d0
	move.w	d4,d1
	add.w	d7,d1
	add.w	lat16,d1		; d1: world u
	move.w	d0,d2			; floor row of the new v
	ext.l	d2
	add.l	cam16,d2
	asr.l	#4,d2
	bsr	floor_limits
	cmp.w	d2,d1
	bge.s	.lo_ok
	move.w	d2,d5			; below lo: at most +$40
	sub.w	d1,d5
	cmp.w	#PL_LIMIT_STEP,d5
	ble.s	.lo_set
	add.w	#PL_LIMIT_STEP,d1
	bra.s	.lim_ok
.lo_set:	move.w	d2,d1
	bra.s	.lim_ok
.lo_ok:	cmp.w	d3,d1
	ble.s	.lim_ok
	move.w	d1,d5			; above hi: at most -$40
	sub.w	d3,d5
	cmp.w	#PL_LIMIT_STEP,d5
	ble.s	.hi_set
	sub.w	#PL_LIMIT_STEP,d1
	bra.s	.lim_ok
.hi_set:	move.w	d3,d1
.lim_ok:	cmp.w	#PL_V_MIN,d0
	bge.s	.v1
	move.w	#PL_V_MIN,d0
.v1:	cmp.w	#PL_V_MAX,d0
	ble.s	.v2
	move.w	#PL_V_MAX,d0
.v2:	sub.w	lat16,d1
	move.w	d0,pl_v
	move.w	d1,pl_u
	; camera follow ($9AB0): d0 = v, d1 = u, d4 = u at the frame start
	move.w	d0,d2			; y8 = (v-u)/2, x16 = u+v
	sub.w	d1,d2
	asr.w	#1,d2
	move.w	d0,d3
	add.w	d1,d3
	moveq	#0,d5			; excess y8
	cmp.w	#PL_BOX_Y0,d2
	bge.s	.y1
	sub.w	#PL_BOX_Y0,d2
	move.w	d2,d5
	bra.s	.y2
.y1:	cmp.w	#PL_BOX_Y1,d2
	ble.s	.y2
	sub.w	#PL_BOX_Y1,d2
	move.w	d2,d5
.y2:	moveq	#0,d2			; excess x16
	cmp.w	#PL_BOX_X0,d3
	bge.s	.x1
	sub.w	#PL_BOX_X0,d3
	move.w	d3,d2
	bra.s	.x2
.x1:	cmp.w	#PL_BOX_X1,d3
	ble.s	.x2
	sub.w	#PL_BOX_X1,d3
	move.w	d3,d2
.x2:	move.w	d2,d3
	or.w	d5,d3
	beq.s	.inside
	add.w	d5,d5			; outside: the excess along u pushes the
	sub.w	d5,d2			; player back and moves the camera
	sub.w	d2,pl_u
	add.w	d1,d2
	sub.w	d4,d2
	add.w	d2,ce8
	bra.s	.done
.inside:	move.w	d1,d3		; d3 = u motion
	sub.w	d4,d3
	beq.s	.done
	move.w	ce8,d2
	add.w	d3,d2			; d2 = $CE8 + du
	move.w	d1,d5
	sub.w	d2,d5			; d5 = u - d2
	tst.w	d3
	bmi.s	.neg
	tst.w	d5
	ble.s	.follow
	cmp.w	d3,d5
	bge.s	.frz
	bra.s	.part
.neg:	tst.w	d5
	bge.s	.follow
	cmp.w	d3,d5
	ble.s	.frz
.part:	move.w	d3,d1			; partial: u moves by du - d5
	sub.w	d5,d1
	move.w	d5,d3
	bra.s	.catch
.frz:	moveq	#0,d1			; the player stays, the camera catches up
.catch:	add.w	d3,d3
	add.w	d3,d2
	add.w	d4,d1
	move.w	d1,pl_u
.follow:	move.w	d2,ce8		; $CE8 += d2 - $CE8
.done:	bsr	decor_frame
	movem.l	(sp)+,d0-d5
	rts

; floor_limits: d2.w = floor row (scroll position units) -> d2.w lo, d3.w hi:
; side limits of world u (area limit list, a6+$A7E rows of 8)
floor_limits:
	move.l	a1,-(sp)
	and.w	#$FFF8,d2
	lea	floor_limit_list,a1
	move.w	#-$4000,d3
	swap	d3
	move.w	#$3FFF,d3		; d3 = lo << 16 | hi
.next:	cmp.w	(a1),d2
	blo.s	.end
	move.l	2(a1),d3
	addq.l	#6,a1
	bra.s	.next
.end:	move.l	d3,d2
	swap	d2
	move.l	(sp)+,a1
	rts

; vm_spawn_shot ($EA0A): shot spawns of the scripts (opcode 6, animation $F5)
; for the object a0: d0.w = type << 8 | count, d1.w = offset (v.b u.b, x 16),
; d2.w = distance, d3.w = spread (start angle.b, step.b).  Definitions: table
; at ($2000C), per type: sound.w, kind.b, flags.b, speed.b x 4 (difficulty),
; acceleration.b, frames.b, offset v.w u.w (kind 4) or muzzle.w (kind $10 at +$A),
; animation (relative word at +$C).  Kinds 4 (aimed at the player, $EA50) and
; $10 (along the object heading, $EBF2) are handled.  Preserves d4-d7/a0-a6.
vm_spawn_shot:
	ifd	VMTEST
	tst.w	vmt_spawn
	bne.s	.rts
	move.w	d0,vmt_spawn
	addq.w	#1,vmt_spawn	; (+1: type 0 count 0 is not 0)
.rts:	rts
	else
	movem.l	d4-d7/a1-a4,-(sp)
	move.w	d1,sh_off		; (kind 8: the raw offset and distance words)
	move.w	d2,sh_raw
	move.w	d0,d7
	and.w	#$FF,d7
	move.w	d7,sh_cnt
	move.w	d0,d7			; the set of the type (0: ESHOT)
	lsr.w	#8,d7
	lsl.w	#2,d7
	move.l	shotbox_tab,a2		; its hit boxes
	move.l	(a2,d7.w),sh_box
	move.l	shot_tab,a2
	move.l	(a2,d7.w),d7
	beq.s	.set0
	add.l	buffer,d7
.set0:	move.l	d7,sh_set
	move.l	vm_rombias,a2		; definition: (($2000C) + type * 2).w + 2
	add.l	#$2000C,a2
	move.l	(a2),d4
	add.l	vm_rombias,d4
	move.l	d4,a2
	lsr.w	#8,d0
	add.w	d0,d0
	add.w	d0,a2
	add.w	(a2),a2
	addq.l	#2,a2
	move.l	a2,sh_def
	move.w	d2,sh_dist
	move.w	d3,d4			; step: low byte as angle byte
	lsl.w	#8,d4
	move.w	d4,sh_step
	moveq	#0,d4
	move.b	2+VM_DIFFICULTY(a2),d4
	lsl.w	#8,d4
	move.w	d4,sh_spd
	and.w	#$FF00,d3
	move.w	d3,sh_ang
	move.w	d1,d5			; origin = object + offset (v.b, u.b) x 16
	and.w	#$FF00,d5
	asr.w	#4,d5
	ext.w	d1
	lsl.w	#4,d1
	add.w	E_V(a0),d5
	add.w	E_U(a0),d1
	move.b	(a2),d0
	cmp.b	#4,d0
	beq.s	.aim
	cmp.b	#8,d0
	beq	.att
	cmp.b	#$0C,d0
	beq.s	.fix
	cmp.b	#$10,d0
	bne	.out
	move.b	E_ANGLE(a0),d0		; kind $10: heading & $F8, muzzle offset
	and.w	#$F8,d0
	add.b	d0,sh_ang
	move.w	d1,d6
	bsr	vm_sincos		; d0 sin, d1 cos
	move.l	sh_def,a2
	move.w	10(a2),d2
	muls.w	d2,d1
	muls.w	d2,d0
	asr.l	#4,d1
	asr.l	#4,d0
	add.w	d1,d5
	add.w	d6,d0
	move.w	d0,d1
	bra.s	.org
.fix:	add.w	6(a2),d5		; kind $C ($EBAA): offset, angle of the script
	add.w	8(a2),d1
	bra.s	.org
.aim:	add.w	8(a2),d5		; kind 4: fixed offset, aimed at the player
	add.w	10(a2),d1
	move.w	d1,d6
	move.w	vm_pv,d1
	sub.w	d5,d1
	move.w	vm_pu,d2
	sub.w	d6,d2
	bsr	vm_atan2
	add.b	d0,sh_ang
	move.w	d6,d1
.org:	move.w	d5,sh_v
	move.w	d1,sh_u
.one:	lea	eshot_data,a1		; a free slot
	moveq	#ESHOT_MAX-1,d0
.find:	tst.w	E_ACT(a1)
	beq.s	.got
	lea	ENEMY_ENTRY(a1),a1
	dbra	d0,.find
	bra	.out
.got:	move.l	a1,a2
	moveq	#ENEMY_ENTRY/2-1,d0
.clr:	clr.w	(a2)+
	dbra	d0,.clr
	move.w	sh_ang,E_ANGLE(a1)
	move.b	sh_ang,d0
	bsr	vm_sincos		; d0 sin, d1 cos
	move.w	d0,d4
	move.w	d1,d5
	move.w	sh_spd,d2		; velocity = (cos, sin) x speed.w / 65536
	muls.w	d2,d1
	muls.w	d2,d0
	swap	d1
	swap	d0
	move.w	d1,E_VELV(a1)
	move.w	d0,E_VELU(a1)
	move.w	sh_dist,d2		; position = origin + (cos, sin) x distance / 16
	muls.w	d2,d5
	muls.w	d2,d4
	asr.l	#4,d5
	asr.l	#4,d4
	add.w	sh_v,d5
	add.w	sh_u,d4
	move.w	d5,E_V(a1)
	move.w	d4,E_U(a1)
	move.w	sh_spd,E_RADIUS(a1)	; speed.w
	move.l	sh_def,a2
	move.l	a2,E_ATAB(a1)		; definition
	moveq	#0,d0
	move.b	7(a2),d0
	move.w	d0,E_COUNT(a1)		; acceleration frames
	lea	12(a2),a3		; animation: graphic.w then the script
	add.w	(a3),a3
	addq.l	#2,a3
	move.l	a3,E_APTR(a1)
	move.b	#1,E_TIMER(a1)
	move.b	#1,E_RATE(a1)
	st	E_FRAME(a1)
	move.l	sh_set,E_LINK(a1)
	move.l	sh_box,E_BOXT(a1)
	move.w	#-1000,E_X(a1)
	move.w	#1,E_ACT(a1)
	move.w	sh_step,d0
	add.w	d0,sh_ang
	subq.w	#1,sh_cnt
	bgt	.one
	bra	.out
.att:	lea	eshot_data,a1		; kind 8 ($EB80): one shot attached to a0
	moveq	#ESHOT_MAX-1,d0		;  (its screen position + offsets), state 1
.afind:	tst.w	E_ACT(a1)
	beq.s	.agot
	lea	ENEMY_ENTRY(a1),a1
	dbra	d0,.afind
	bra	.out
.agot:	move.l	a1,a3
	moveq	#ENEMY_ENTRY/2-1,d0
.aclr:	clr.w	(a3)+
	dbra	d0,.aclr
	move.w	sh_off,E_OFFV(a1)	; +$32, +$34
	move.w	sh_raw,E_OFFU(a1)
	move.l	a0,E_PARENT(a1)		; +$2A, +$29 = the parent's +$74
	move.w	E_SERIAL(a0),E_SERIAL(a1)
	move.l	sh_def,E_ATAB(a1)	; +$1C
	move.l	sh_set,E_LINK(a1)
	move.l	sh_box,E_BOXT(a1)
	move.w	#1,E_SUB(a1)		; +$3D: 4 (init)
	st	E_FRAME(a1)
	move.w	#-1000,E_X(a1)
	move.w	#1,E_ACT(a1)
.out:	move.l	sh_def,a2		; the sound of the type, after the shots
	move.w	-2(a2),d0		; ($EA30)
	beq.s	.ns
	bsr	snd_req
.ns:	movem.l	(sp)+,d4-d7/a1-a4
	rts
	endc

; eshot_frame ($ED36): one original frame of the enemy shot a0: acceleration,
; motion (no camera motion along v: shots keep their screen course), floor side
; limits and screen limits, player hit ($BB46/$BD02), animation ($5AC0).
; Preserves all registers.
eshot_frame:
	movem.l	d0-d7/a1-a4,-(sp)
	tst.w	E_SUB(a0)
	bne	att_frame
	tst.w	E_COUNT(a0)
	beq.s	.mv
	subq.w	#1,E_COUNT(a0)		; speed += acceleration << 8
	move.b	E_ANGLE(a0),d0
	bsr	vm_sincos
	move.l	E_ATAB(a0),a2
	move.b	6(a2),d2
	ext.w	d2
	lsl.w	#8,d2
	add.w	E_RADIUS(a0),d2
	move.w	d2,E_RADIUS(a0)
	muls.w	d2,d0
	muls.w	d2,d1
	swap	d0
	swap	d1
	move.w	d0,E_VELU(a0)
	move.w	d1,E_VELV(a0)
.mv:	move.w	E_V(a0),d0
	add.w	E_VELV(a0),d0
	move.w	d0,E_V(a0)
	move.w	E_U(a0),d1
	add.w	E_VELU(a0),d1
	move.w	d1,E_U(a0)
	cmp.w	#-$600,d1		; floor side limits (default bounds)
	ble	.kill
	cmp.w	#$700,d1
	bge	.kill
	move.w	d0,d2			; screen: (v-u)/2 + $300 < $E00, u+v + $80 < $1500
	sub.w	d1,d2
	asr.w	#1,d2
	add.w	#$300,d2
	cmp.w	#$E00,d2
	bhs	.kill
	move.w	d0,d2
	add.w	d1,d2
	add.w	#$80,d2
	cmp.w	#$1500,d2
	bhs	.kill
	bsr	eshot_block		; ($BB46) player, options, bombs, walls
	bne	.kill
.anim:	bsr	vm_anim_tick
	btst	#OF_ANIMEND,E_OFLAGS(a0)
	bne.s	.kill
	tst.w	d1
	beq.s	.done
	move.b	d1,E_FIELD(a0)
.done:	movem.l	(sp)+,d0-d7/a1-a4
	rts
.kill:	clr.w	E_ACT(a0)
	bra.s	.done

; att_frame ($EEB8): one original frame of an attached shot a0 (kind 8): state
; 1 ($EED0) takes its speed, its first position and its animation; state 2
; ($EF28) follows the parent's screen anchor + (+$32 + +$34, (+$32 - +$34) / 2)
; + the definition's offset (+8, +$A) while the parent keeps its serial, and
; animates; the end of the animation (or a move) lets it go: state 3 ($EFC2)
; drifts by its speed along v (the lateral camera moves it like the other
; shots) until v <= -$200.  Player hit as the other shots.  (Called inside
; eshot_frame's register save.)
att_frame:
	move.l	E_ATAB(a0),a2
	cmp.w	#1,E_SUB(a0)
	bne.s	.s2
	move.w	#2,E_SUB(a0)		; state 1
	move.b	2+VM_DIFFICULTY(a2),d0
	ext.w	d0
	move.w	d0,E_TGTV(a0)		; +$2E: speed
	lea	12(a2),a3		; animation: graphic.w then the script
	add.w	(a3),a3
	addq.l	#2,a3
	move.l	a3,E_APTR(a0)
	move.b	#1,E_TIMER(a0)
	move.b	#1,E_RATE(a0)
	move.l	E_PARENT(a0),a1
	bsr	att_anchor		; d0 = x16, d1 = y16 of the parent
	add.w	E_OFFV(a0),d0		; (x += +$32, y += +$34 here, $EEF4)
	add.w	E_OFFU(a0),d1
	bra	.uv
.s2:	cmp.w	#2,E_SUB(a0)
	bne	.s3
	tst.w	E_SERIAL(a0)		; state 2: attached?
	beq.s	.an2
	move.l	E_PARENT(a0),a1
	tst.w	E_ACT(a1)
	beq	.kill
	move.w	E_SERIAL(a1),d0
	cmp.w	E_SERIAL(a0),d0
	bne	.kill
	bsr	att_anchor
	move.w	E_OFFV(a0),d2		; + (+$32 + +$34, (+$32 - +$34) / 2) + def
	move.w	E_OFFU(a0),d3
	add.w	d2,d0
	add.w	d3,d0
	sub.w	d3,d2
	asr.w	#1,d2
	add.w	d2,d1
	add.w	8(a2),d0
	add.w	10(a2),d1
	bsr	.uvset
.an2:	bsr	vm_anim_tick
	tst.w	d1
	beq.s	.nf2
	move.b	d1,E_FIELD(a0)
.nf2:	tst.b	d4			; end or move: let it go
	beq.s	.hit
	cmp.w	#1,d2
	bne.s	.go3
	clr.w	E_SERIAL(a0)
.go3:	move.w	#3,E_SUB(a0)
	bra.s	.hit
.s3:	move.w	E_V(a0),d0		; state 3: drift
	add.w	E_TGTV(a0),d0
	move.w	d0,E_V(a0)
	cmp.w	#-$200,d0
	ble.s	.kill
	bsr	vm_anim_tick
	btst	#OF_ANIMEND,E_OFLAGS(a0)
	bne.s	.kill
	tst.w	d1
	beq.s	.hit
	move.b	d1,E_FIELD(a0)
.hit:	bsr	eshot_block		; ($BB46)
	bne.s	.kill
.done:	movem.l	(sp)+,d0-d7/a1-a4
	rts
.kill:	clr.w	E_ACT(a0)
	bra.s	.done
.uv:	bsr.s	.uvset
	bra.s	.done
.uvset:	move.w	d0,d2			; v = y + x / 2, u = x / 2 - y
	asr.w	#1,d2
	move.w	d1,d3
	add.w	d2,d3
	move.w	d3,E_V(a0)
	sub.w	d1,d2
	move.w	d2,E_U(a0)
	rts

; att_anchor: d0 = x16 (u + v), d1 = y16 ((v - u) / 2) of the object a1.
att_anchor:
	move.w	E_U(a1),d2
	move.w	E_V(a1),d1
	move.w	d1,d0
	add.w	d2,d0
	sub.w	d2,d1
	asr.w	#1,d1
	rts

; player_hit: the ship is destroyed (explosion), a life is lost.  Preserves all
; registers.
player_hit:
	tst.b	demo_on
	beq.s	.nodemo
	addq.w	#1,demo_hits
	tst.b	pl_dead
	bne.s	.dead
.nodemo:
	movem.l	d0-d2/a2,-(sp)
	move.w	player_x,d0
	add.w	#VP_SHIP_AX,d0
	move.w	player_y,d1
	add.w	#VP_SHIP_AY,d1
	bsr	spawn_expl
	ifd	INVULN
	bra.s	.live
	endc
	bsr	weapons_death
	tst.b	demo_on			; a demo (stage 2's at its frame 818): the explosion, the
	beq.s	.game			;  rest goes on to its end
	st	pl_dead
	move.w	#$D4,d0
	bsr	snd_req
	bra.s	.out
.game:	bsr	death_start		; the game freezes, then restart or game over
	bra.s	.out
.live:	move.w	#INVULN_TIME,invuln
.out:	movem.l	(sp)+,d0-d2/a2
.dead:	rts

	ifd	VMTEST
; vm_selftest: run the VM on the cases of vmt.i and write per original frame
; v.w u.w vel_v.w vel_u.w field.w spawn.w (+1) to VMT.OUT (tools-py/vmt_compare.py)
vm_selftest:
	move.w	#3,-(sp)
	move.l	#VMT_RECORDS*12+4,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	beq	.rts
	move.l	d0,a5
	move.l	d0,a4
	move.l	$4ba.w,vmt_time
	lea	vmt_cases,a3
	move.w	#VMT_NCASES-1,d7
.case:	lea	form_flags,a0		; ($FF at a stage start, MAME)
	moveq	#256/4-1,d0
.cff:	move.l	#-1,(a0)+
	dbra	d0,.cff
	lea	enemy_data,a0
	movem.w	(a3)+,d0-d4		; kind, param, u, v, angle
	moveq	#0,d5
	bsr	part_init
	move.w	(a3)+,vm_pv
	move.w	(a3)+,vm_pu
	move.w	(a3)+,d6
	move.l	(a3)+,cam16		; camera (a6+$A1A) at the spawn
	subq.w	#1,d6
.fr:	clr.w	vmt_spawn
	add.l	#CAMERA_DV,cam16		; the camera moves first ($66AC)
	bsr	vm_frame
	move.w	E_V(a0),(a4)+
	move.w	E_U(a0),(a4)+
	move.w	E_VELV(a0),(a4)+
	move.w	E_VELU(a0),(a4)+
	bsr	vm_shown
	move.w	d0,(a4)+
	move.w	vmt_spawn,(a4)+
	dbra	d6,.fr
	dbra	d7,.case
	move.l	$4ba.w,d0		; 200 Hz ticks of the run, at the end
	sub.l	vmt_time,d0
	move.l	d0,(a4)+
	clr.w	-(sp)			; Fcreate
	pea	vmt_name(pc)
	move.w	#$3C,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.w	d0
	bmi.s	.rts
	move.w	d0,d6
	move.l	a5,-(sp)		; Fwrite
	move.l	a4,d0
	sub.l	a5,d0
	move.l	d0,-(sp)
	move.w	d6,-(sp)
	move.w	#$40,-(sp)
	trap	#1
	lea	12(sp),sp
	move.w	d6,-(sp)		; Fclose
	move.w	#$3E,-(sp)
	trap	#1
	addq.l	#4,sp
.rts:	rts
vmt_name:	dc.b	"VMT.OUT",0
	even
	include	"vmt.i"
	even
vmt_spawn:	dc.w	0
vmt_time:	dc.l	0
	endc

; spawn_expl: d0=x, d1=y.  Finds a free explosion slot and sets it up.
spawn_expl:
	lea	expl_data,a2
	moveq	#EXPL_MAX-1,d2
.xfnd:	tst.w	4(a2)
	beq.s	.xset
	addq.l	#EXPL_ENTRY,a2
	dbra	d2,.xfnd
	rts
.xset:	move.w	d0,(a2)
	move.w	d1,2(a2)
	move.w	#EXPL_TIME,4(a2)
	rts

; expl_enemy: explosion at the anchor of enemy a1.  Preserves all registers.
	ifd	VP_DEBRIS
; (6 planes and more: the debris of its graphic, debris_spawn)
expl_enemy:
	bra	debris_spawn
	else
expl_enemy:
	movem.l	d0-d2/a2,-(sp)
	move.w	E_X(a1),d0
	move.w	E_Y(a1),d1
	bsr	spawn_expl
	move.w	E_KIND(a1),d0		; the debris of its graphic ($E860): table
	lsl.w	#KT_SHIFT,d0		; ($20008) of the ROM copy, per gid: 0 none,
	lea	kind_table,a2		; else a relative word to kind.w (1: an
	move.b	KT_GID(a2,d0.w),d0	; explosion object: its sound.w, $E8CE)
	ext.w	d0
	add.w	d0,d0
	move.l	vm_rombias,a2
	move.l	$20008(a2),d1
	add.l	vm_rombias,d1
	move.l	d1,a2
	add.w	d0,a2
	move.w	(a2),d0
	beq.s	.out
	add.w	d0,a2
	cmp.w	#1,(a2)+
	bne.s	.out
	move.w	(a2),d0
	beq.s	.out
	bsr	snd_req
.out:	movem.l	(sp)+,d0-d2/a2
	rts
	endc

	ifd	VP_DEBRIS
; debris_spawn ($E860): the debris of the object a1, by its graphic: table
; ($20008) of the ROM copy, per gid a relative word to kind.w, 0 none; kind 1:
; one explosion (db_one), 2: a sequence of them ($E890).  Preserves all
; registers.
debris_spawn:
	movem.l	d0-d3/a0/a2,-(sp)
	move.w	E_KIND(a1),d0
	lsl.w	#KT_SHIFT,d0
	lea	kind_table,a2
	move.b	KT_GID(a2,d0.w),d0
	ext.w	d0
	add.w	d0,d0
	move.l	vm_rombias,a2
	move.l	$20008(a2),d1
	add.l	vm_rombias,d1
	move.l	d1,a2
	add.w	d0,a2
	move.w	(a2),d0
	beq.s	.out
	add.w	d0,a2
	move.w	E_V(a1),d2
	move.w	E_U(a1),d3
	move.w	(a2)+,d0
	cmp.w	#1,d0
	bne.s	.seq
	bsr	db_one
	bra.s	.out
.seq:	cmp.w	#2,d0
	bne.s	.out
	bsr	db_slot
	beq.s	.out
	move.b	#8,DB_STATE(a0)
	move.b	#1,DB_TIME(a0)
	move.w	d2,DB_V(a0)
	move.w	d3,DB_U(a0)
	move.l	a2,DB_PTR(a0)
.out:	movem.l	(sp)+,d0-d3/a0/a2
	rts

; db_slot: a free slot a0 ($E938), Z set when none.  Uses d0.
db_slot:
	lea	debris_pool,a0
	moveq	#DB_MAX-1,d0
.f:	tst.b	DB_STATE(a0)
	beq.s	.ok
	lea	DB_ENTRY(a0),a0
	dbra	d0,.f
	moveq	#0,d0			; (Z)
	rts
.ok:	clr.w	DB_FRAME(a0)
	moveq	#1,d0			; (not Z)
	rts

; db_one ($E8BA): one explosion at v d2, u d3 + the entry a2 (sound.w, relative
; word to its animation, dv.w, du.w), a2 moved past it; Z set when no slot was
; free (a2 kept).  Uses d0/a0.
db_one:
	bsr	db_slot
	beq.s	.out
	move.b	#4,DB_STATE(a0)
	move.b	#1,DB_TIME(a0)		; (+$20 = 1: the first step at the next frame)
	move.w	(a2)+,d0
	beq.s	.ns
	bsr	snd_req
.ns:	move.l	a2,DB_PTR(a0)
	move.w	(a2)+,d0
	ext.l	d0
	add.l	d0,DB_PTR(a0)
	move.w	(a2)+,d0
	add.w	d2,d0
	move.w	d0,DB_V(a0)
	move.w	(a2)+,d0
	add.w	d3,d0
	move.w	d0,DB_U(a0)
	moveq	#1,d0			; (not Z)
.out:	rts

; debris_frame: one original frame of the debris ($E976); d0: their motion
; along v (a6+$A0A).  Preserves all registers.
debris_frame:
	movem.l	d0-d4/a0-a2,-(sp)
	move.w	d0,d4
	lea	debris_pool,a1
	moveq	#DB_MAX-1,d1
.l:	move.b	DB_STATE(a1),d0
	beq	.n
	cmp.b	#4,d0
	bne.s	.seq
	add.w	d4,DB_V(a1)		; explosion ($E99E): the floor motion, its
	subq.b	#1,DB_TIME(a1)		;  animation ($5AC0)
	bne	.n
	move.l	DB_PTR(a1),a2
	move.w	(a2)+,d0
	beq.s	.end			; (0: holds; not in these animations)
	cmp.w	#$F000,d0
	bhs.s	.end			; $F000: the end (no other command in them)
	move.b	d0,DB_TIME(a1)
	move.w	(a2)+,DB_FRAME(a1)
	move.l	a2,DB_PTR(a1)
	bra.s	.n
.end:	clr.b	DB_STATE(a1)
	bra.s	.n
.seq:	subq.b	#1,DB_TIME(a1)		; sequence ($E9E0): its explosions at its
	bne.s	.n			;  v, u (fixed), then delay.w (0: the next one
	move.l	DB_PTR(a1),a2		;  now, $FFFF the end)
	move.w	DB_V(a1),d2
	move.w	DB_U(a1),d3
.sq:	bsr	db_one
	beq.s	.full
	move.w	(a2)+,d0
	beq.s	.sq
	cmp.w	#$FFFF,d0
	beq.s	.end
	move.b	d0,DB_TIME(a1)
	move.l	a2,DB_PTR(a1)
	bra.s	.n
.full:	move.b	#1,DB_TIME(a1)		; (no free slot: again at the next frame)
	move.l	a2,DB_PTR(a1)
.n:	lea	DB_ENTRY(a1),a1
	dbra	d1,.l
	movem.l	(sp)+,d0-d4/a0-a2
	rts

; debris_place: the anchors of the explosions on the screen, as the objects'
; (relative to the floor camera).  Preserves all registers.
debris_place:
	movem.l	d1-d6/a1,-(sp)
	lea	debris_pool,a1
	moveq	#DB_MAX-1,d1
.l:	cmp.b	#4,DB_STATE(a1)
	bne.s	.n
	move.w	DB_U(a1),d2
	move.w	DB_V(a1),d3
	move.w	d3,d4
	add.w	d2,d4			; x16 = u+v
	ext.l	d4
	move.l	cam_fx16,d6
	add.l	d6,d4
	asr.l	#4,d4
	asr.l	#4,d6
	sub.l	d6,d4
	sub.w	d2,d3			; y16 = 16 Y0 - (v-u)/2
	asr.w	#1,d3
	neg.w	d3
	add.w	#VP_SCREEN_Y0*16,d3
	ext.l	d3
	move.l	cam_fy16,d6
	add.l	d6,d3
	asr.l	#4,d3
	asr.l	#4,d6
	sub.l	d6,d3
	move.w	d4,DB_X(a1)
	move.w	d3,DB_Y(a1)
.n:	lea	DB_ENTRY(a1),a1
	dbra	d1,.l
	movem.l	(sp)+,d1-d6/a1
	rts

; debris_draw: the explosions shown into the display list (by their anchor
; line, as the small explosions).  Uses d0-d2/d6/a0-a4.
debris_draw:
	lea	debris_pool,a4
	moveq	#DB_MAX-1,d6
.l:	cmp.b	#4,DB_STATE(a4)
	bne.s	.n
	move.w	DB_FRAME(a4),d0
	moveq	#0,d2
	move.b	d0,d2
	subq.w	#1,d2
	bmi.s	.n			; (frame 0: none yet)
	lsr.w	#8,d0
	lea	db_sets,a3		; the set of its graphic
.s:	move.w	(a3)+,d1
	bmi.s	.n
	cmp.w	d1,d0
	beq.s	.g
	addq.l	#4,a3
	bra.s	.s
.g:	move.l	buffer,d1
	add.l	(a3),d1
	move.l	d1,a3
	move.w	DB_X(a4),render_ox
	move.w	DB_Y(a4),d0
	move.w	d0,render_oy
	asl.w	#4,d0
	addq.w	#8,d0
	move.w	d0,dl_key
	bsr	dl_add
.n:	lea	DB_ENTRY(a4),a4
	dbra	d6,.l
	rts
	endc
	endc

	section	data
	ifd	RENDER_MODE
	include	"vpkinds.i"
; the stage tables (make_vp.py STG_COPY order): destination, 0 at the end
stage_copy:	dc.l	kind_table,type_kind,restart_table,gate_table,wall_posts
		dc.l	floor_limit_list,hud_glyphs,overlay_glyphs,0
; one 16-pixel group of the HUD background colour on the 8 planes
	ifd	VP_DEBRIS
; the graphics of the debris animations: gid.w, offset of its set in the data
db_sets:	dc.w	$4E
		dc.l	VP_EXPL
		dc.w	$37
		dc.l	VP_EXPL37
		dc.w	$21
		dc.l	VP_EXPL21
		dc.w	$4D
		dc.l	VP_EXPL4D
		dc.w	-1
	endc
; the HUD band's background, one group of planes. 4 planes (VP_HUD_RASTER): entry HR_BASE (plane 6
; set), the glyphs' 4 planes over it: the band in entries HR_BASE + 0..15, hud_pal (fade_to,
; set_palette); no other screen of the 4-plane game uses them (the game over scene and the Sammy
; intro: 0-63).  No palette written during the frame (2026-12-05: the Timer B raster, right,
; made noise on the band's first and last lines on the real Falcon: the Videl's palette written
; while it shows).
	ifd	VP_HUD_RASTER
HR_BASE		equ	64
hud_bg_group:	dc.w	0,0,0,0,0,0,-1,0
	else
hud_bg_group:	dc.w	-(VP_HUD_BG&1),-((VP_HUD_BG>>1)&1),-((VP_HUD_BG>>2)&1)
		dc.w	-((VP_HUD_BG>>3)&1),-((VP_HUD_BG>>4)&1),-((VP_HUD_BG>>5)&1)
		dc.w	-((VP_HUD_BG>>6)&1),-((VP_HUD_BG>>7)&1)
	endc
	ifd	STICKTEST
; tick limit.w, stick bits.w (up 1, down 2, left 4, right 8) until it
ITEMTEST_SHIELD	equ	700
ITEMTEST_OPT	equ	200
STICK_CHARGE0	equ	520
STICK_CHARGE1	equ	620
stick_bombs:	dc.w	900,2050,2900,-1
	ifd	STICKSIDE		; (test: to the side STICKSIDE (4 left, 8 right) and stay)
stick_script:	dc.w	300,0,360,STICKSIDE,$7FFF,0
	else
stick_script:	dc.w	0,0,300,0,450,8,750,4,900,8,1000,1,1100,2,1200,9,1300,6,$7FFF,0
	endc
	endc
tilt_step:	dc.w	-TILT_ACCEL*21,-TILT_ACCEL*SHIP_DU,0
		dc.w	TILT_ACCEL*SHIP_DU,TILT_ACCEL*21
; ship frame per roll band -4..4 ($80 + base: base..base+2 engine cycle)
ship_tilt_frames:	dc.b	$80+12,11,10,9,$80+6,5,4,3,$80+0
	even
	endc
; (the 4-plane game: its own files in DATA\P4\, the sounds in DATA\ as the 6-plane one's)
	if VP_NPLANES=4
name_dat:	dc.b	"DATA",92,"P4",92,"VP.DAT",0
stg_name:	dc.b	"DATA",92,"P4",92,"STG"
	else
name_dat:	dc.b	"DATA",92,"VP.DAT",0
stg_name:	dc.b	"DATA",92,"STG"
	endc
stg_digit:	dc.b	"1.DAT",0		; (the digit patched)
msg_memory:	dc.b	"Not enough memory: 14 MB are needed.",13,10,0
msg_file:	dc.b	"The game data (folder DATA) cannot be",13,10	; (40 columns: the desktop)
		dc.b	"read: delete them and run VP.PRG again",13,10
		dc.b	"to make them (see README.TXT).",13,10,0
msg_ident:	dc.b	"The game data (folder DATA) are those",13,10
		dc.b	"of another version: delete them and",13,10
		dc.b	"run VP.PRG again (see README.TXT).",13,10,0
	ifd	BENCH
bench_hdr:	dc.b	"MESURE: ",0
	endc
	ifd	NEED_PRINT
bench_tail:	dc.b	" ticks / 100 images/s",13,10,0
drawbench_hdr:	dc.b	"DRAWBENCH: draw ",0
smbench_hdr:	dc.b	"SMBENCH: draw ",0
ms_img:		dc.b	" ms per image",13,10,0
	endc
	even

	section	bss
	ifd	RENDER_MODE
; the stage loaded (stage_load): its tables and values
kind_table:	ds.b	VP_KIND_TABLE_SIZE
type_kind:	ds.b	VP_TYPE_KIND_SIZE
restart_table:	ds.b	VP_RESTART_TABLE_SIZE
gate_table:	ds.b	VP_GATE_TABLE_SIZE+2
wall_posts:	ds.b	VP_WALL_POSTS_SIZE+2
floor_limit_list:	ds.b	VP_FLOOR_LIMIT_LIST_SIZE
hud_glyphs:	ds.b	VP_HUD_GLYPHS_SIZE
overlay_glyphs:	ds.b	VP_OVERLAY_GLYPHS_SIZE
	even
stg_waves:	ds.l	1
stage_num:	ds.w	1
stg_wave_last:	ds.w	1
stg_boss_kind:	ds.w	1
stg_item_bomb:	ds.w	1
stg_item_opt:	ds.w	1
stg_nrestarts:	ds.w	1
stg_nwall_posts:	ds.w	1
	endc
	section	bss
screen_front:	ds.l	1
screen_back:	ds.l	1		; drawn
screen_shown:	ds.l	1		; shown (screen_front: queued, shown at the next VBL)
show_vbl:	ds.l	1		; frame counter ($466) when screen_front was queued
buffer:		ds.l	1
last:		ds.l	1
frames:		ds.l	1
tick:		ds.l	1
quit:		ds.w	1
	ifd	QUITTEST
qt_count:	ds.l	1
	endc
cur_page:	ds.l	1
cur_pal:	ds.w	1
nav_delay:	ds.w	1
pal_saved:	ds.l	256
	ifd	RENDER_MODE
	include	"vptab.i"		; tables of the original (VP.DAT)
sh_off:		ds.w	1		; vm_spawn_shot: raw offset, distance words
sh_raw:		ds.w	1
sh_set:		ds.l	1		; vm_spawn_shot: the set of the type (0: ESHOT)
shotbox_tab:	ds.l	1		; the stage's hit boxes per shot type (SH_SHOTBOX)
sh_box:		ds.l	1		; vm_spawn_shot: the hit boxes of the type
shot_tab:	ds.l	1		; the stage's set per shot type (SH_SHOTS)
obj_serial:	ds.w	1
secw_ptr:	ds.l	1		; sections: next entry of the B list (0: none)
secw_base:	ds.w	1		; sections: stage_tick at the section's start
sec_index:	ds.w	1		; sections: current section (a6+$12)
stg_nsecw:	ds.w	1		; sections of the stage (0: one list)		; spawn serial (a6+$5AAC)
dl_free:	ds.l	1		; display list: next free entry
dl_key:		ds.w	1		; dl_add: the key (screen line, 1/16 px)
dl_white:	ds.w	1		; dl_put: entries drawn white (dl_enemy)
wh_cmds:	ds.w	3*WH_MAX+1	; draw_white: the command list, its tiles
wh_bank:	ds.b	WH_MAX*16*(VP_NPLANES+1)*2
dl_buckets:	ds.l	DL_BUCKETS
dl_entries:	ds.b	DL_MAX*DL_ENTRY
dl_end:
decor_ptr:	ds.l	1
decor_add:	ds.w	1		; the decor jumps so far: pos - new pos		; the next decor object of the list
decor_pool:	ds.b	DECOR_MAX*DC_ENTRY	; decor objects shown (a6+$BA0)
cam16:		ds.l	1		; camera: scroll position in 1/16 px
cam_fy16:	ds.l	1		; floor image row on line 0, 1/16 px (not wrapped)
floor_buf:	ds.l	1		; 16 pre-shifted floor ring buffers
floor_map_ptr:	ds.l	1		; floor of the area shown: map, tiles,
floor_cols:	ds.w	1		; columns, loop start, loop width - 1,
floor_loop:	ds.w	1		; image row on line 0 (x 16)
floor_loopm:	ds.w	1
floor_y0_16:	ds.l	1
floor_half:	ds.w	1
floor_static:	ds.w	1		; floor layer fixed (mode $10: the ending)
front_dirty:	ds.l	FRONT_BANDS	; DRAW_TILES: groups drawn per band of 16 lines
front_over:	ds.w	1		; the front layer is over the objects (stages 1-4)
front_ptr:	ds.l	1		; front layer map (0: none; area 6)		; floor layer at half speed (mode 8)
floor_budget:	ds.w	1		; floor cells built per tick
ti_frames:	ds.w	1		; title: frames shown (blink), countdown
ti_count:	ds.w	1
ti_timer:	ds.w	1
ti_ship:	ds.b	PO_ENTRY	; title ship (graphic $20)
l_ship:		ds.b	PO_ENTRY	; launch: ship, sled, trail
l_sled:		ds.b	PO_ENTRY
l_trail:	ds.b	PO_ENTRY
l_state:	ds.w	1		; launch: player state ($28-$34), timer (+$4C),
l_timer:	ds.w	1		; ship boost speed (+$2E), scroll speed (16.16)
l_vel:		ds.w	1
l_speed:	ds.l	1
l_endset:	ds.b	1
	even
floor_tiles_ptr:	ds.l	1
floor_anim_ptr:	ds.l	1		; animated cells: 8 tile words each (phases)
floor_astep:	ds.w	1		; original frames per phase (0: none)
floor_acount:	ds.w	1
floor_aphase:	ds.w	1
floor_apm:	ds.w	1		; phase mask (3: 4 phases, 7: 8)
floor_amask_ptr:	ds.l	1	; per map column: rows with an animated cell
fl_cphase:	ds.b	16*32*16	; the phase of each cell of each buffer
fl_scan:	ds.w	1		; floor_fresh: the column it starts from
fl_shift:	ds.w	1
fl_clo:		ds.w	1		; built cells: columns clo..chi, rows rlo..rhi
fl_chi:		ds.w	1
fl_rlo:		ds.w	1
fl_rhi:		ds.w	1
fl_job:		ds.w	1		; 0 none, 1 column, 2 row being built
fl_jc:		ds.w	1
fl_jr:		ds.w	1
fl_jend:	ds.w	1
fl_view:	ds.l	1		; (LC_VIEW, LC_CELL)
fl_cell:	ds.l	1
fr_clo:		ds.w	8		; front layer context (as fl_clo..)
fr_view:	ds.l	2
front_buf:	ds.l	1		; 16 pre-shifted front ring buffers (area 6)
front_zero:	ds.b	VP_TILE_BYTES	; an empty front tile
pl_v:		ds.w	1		; player v, u (1/16 px, camera-relative: +$16, +$18)
pl_u:		ds.w	1
ce8:		ds.w	1		; camera accumulator (a6+$CE8)
lat16:		ds.w	1		; lateral camera (a6+$A1C = $CE8 / 2)
lat_tick:	ds.w	1		; lat16 at the start of the tick
cam_fx16:	ds.l	1		; floor image x on column 0, 1/16 px
player_x:	ds.w	1
player_y:	ds.w	1
render_ox:	ds.w	1
render_oy:	ds.w	1
enemy_data:	ds.b	ENEMY_MAX*ENEMY_ENTRY	; see E_* (pathvm.i)
vm_rombias:	ds.l	1		; buffer + VP_ROM - VP_ROM_BASE: ROM address -> copy
vm_trig:	ds.l	1		; buffer + VP_TRIG
vm_pv:		ds.w	1		; player v, u (path tests)
vm_pu:		ds.w	1
spawned:	ds.l	1		; slot of the last spawn_kind (0 none)
opt_pool:	ds.b	2*PO_ENTRY	; options (player +$F2, +$13C)
shot_pool:	ds.b	SHOT_MAX*PO_ENTRY	; player shots (a6+$1848)
bomb_pool:	ds.b	BOMB_SLOTS*PO_ENTRY	; bombs (a6+$13E6)
glow_pool:	ds.b	2*PO_ENTRY	; charge glows (player +$6E, +$B0)
shield_obj:	ds.b	PO_ENTRY	; shield (player +$24C)
wp_end:
shot_free:	ds.w	1		; free shot slots (a6+$1846)
charge_lvl:	ds.w	1		; charge level (+$5A)
missiles:	ds.w	1		; missiles of a bomb H (a6+$13E5)
shield_hits:	ds.w	1		; hits left (+$28A)
hit_nbox:	ds.w	1		; obj_hit: boxes of the object - 1, list
hit_boxes:	ds.l	1
hit_dmg:	ds.w	1		; damage summed, flags ($8000 | nibbles)
hit_flags:	ds.w	1
hit_last:	ds.l	1		; last hitter
hit_other:	ds.w	4
fire_arm:	ds.b	1		; button armed (+$44 bit 4, bit 5)
bomb_arm:	ds.b	1
charge:		ds.b	1		; charge counter (+$4B)
charge_unit:	ds.b	1		; (+$57)
fast_charge:	ds.b	1		; (+$59 bit 5)
glow_release:	ds.b	1
charge_beep:	ds.b	1		; frames to the next full-charge sound (+$6C)
opt_fire:	ds.b	1		; options fire this frame (+$49 bit 7)
bomb_on:	ds.b	1		; bomb running: 1 W, 2 F, 4 H (a6+$13E4)
hit_toggle:	ds.b	1		; alternate tests (a6+$5AAE)
hit_tnext:	ds.b	1		; its start next frame (a6+$5AAF)
	even
po_dx:		ds.w	1		; draw_po: x offset (px)
hud_shown:	ds.l	4		; HUD drawn for: score, high score, lives/bombs, types
hud_dirty:	ds.w	1		; screens still to draw it in
hud_glyph_tab:	ds.l	1		; HUD glyphs (game or game over palette)
game_state:	ds.w	1		; GS_* (gameover.i)
gf_timer:	ds.w	1		; original frames left (end of game states)
gf_count:	ds.w	1		; countdown / letters running (>= 0)
go_state:	ds.b	8*GO_LETTER_ENTRY	; game over letters
pl_dead:	ds.b	1		; no ship (lost, restarting, flying in)
blackout:	ds.b	1		; play area black
rs_dec:		ds.b	1		; a life less at the restart
hud_p2:		ds.b	1		; HUD shows the 2P side message
mus_keep:	ds.b	1		; the launch's music goes on into stage 1 ($25 bit 7)
	even
rs_point:	ds.w	1		; restart point (restart_table)
fade_level:	ds.w	1		; palette level applied (0..16)
	ifd	VP_SECTIONS
sec_cur:	ds.w	1		; the palette's section (sec_check)
	endc
gf_fade:	ds.w	1		; frames of the scene fade in
	ifd	OPT_HIT
hu_vmin:	ds.w	1		; hit_union: the colliders' box
hu_vmax:	ds.w	1
hu_umin:	ds.w	1
hu_umax:	ds.w	1
	endc
pal_base:	ds.l	1		; palette faded (game / game over scene)
gf_arm:		ds.b	1		; button armed (countdown)
	even
hiscore:	ds.l	1
credits:	ds.w	1		; coins inserted (MVS credit count, $10FDB6 ...)
coin_key:	ds.b	1		; key held last tick
	even
	ifd	PERF
perf_mark:	ds.l	1		; PERF: 200 Hz counter at the start of a part
perf_logic:	ds.l	1		; sums in the window: logic, draw (200 Hz)
perf_draw:	ds.l	1
perf_frames:	ds.l	1		; images shown, objects alive (sum per image)
perf_objs:	ds.l	1
perf_tick0:	ds.w	1
	ifd	PROFILE
prof_head:	ds.b	PROF_HEAD	; (written with the counts: they follow)
prof_hist:	ds.l	PROF_BUCKETS
prof_other:	ds.l	1
prof_on:	ds.b	1
	even
	endc
perf_smark:	ds.l	1		; the sound (VBL): its time, its sending, its VBLs
perf_snd:	ds.l	1
perf_send:	ds.l	1
perf_sdrv:	ds.l	1
perf_svbl:	ds.l	1
	endc
	even
bomb_count:	ds.w	1		; bomb stock (a6+$D8E) and types (a6+$D8F)
bomb_types:	ds.b	4
bonus_count:	ds.w	1		; score bonuses taken (+$56)
eshot_data:	ds.b	ESHOT_MAX*ENEMY_ENTRY	; enemy shots (E_* fields)
form_flags:	ds.b	256		; formation flags (a6+$5AB0)
sh_def:		ds.l	1		; vm_spawn_shot: definition, origin, distance,
sh_v:		ds.w	1		; angle, step, speed, count
sh_u:		ds.w	1
sh_dist:	ds.w	1
sh_ang:		ds.w	1
sh_step:	ds.w	1
sh_spd:		ds.w	1
sh_cnt:		ds.w	1
tick_acc:	ds.l	1		; 60 Hz ticks: 50 Hz ones accumulated (1/NG_RATE units)
tick_50:	ds.w	1		; .b: this tick counts as a 50 Hz one
ng_acc:		ds.l	1		; original-frame accumulator (1/50000 units)
ng_frames:	ds.w	1		; original frames run by this tick (1 or 2)
ng_count:	ds.w	1		; original frames since start (animation phase)
tilt:		ds.w	1		; ship roll, -TILT_MAX..TILT_MAX
ship_frame:	ds.w	1
ship_anim:	ds.b	1		; engine cycle 0..11
	even
wave_ptr:	ds.l	1		; next entry of the stage wave table
stage_tick:	ds.w	1		; ticks since the stage (re)start
expl_data:	ds.b	EXPL_MAX*EXPL_ENTRY	; x.w, y.w, timer.w per slot
	ifd	VP_DEBRIS
debris_pool:	ds.b	DB_MAX*DB_ENTRY		; see DB_*
	endc
score:		ds.l	1
next_life:	ds.l	1
lives:		ds.w	1
invuln:		ds.w	1
	endc
	ifd	BENCH
bench_start:	ds.l	1
	endc
	ifd	NEED_PRINT
bench_ticks:	ds.l	1
	endc
	ifd	BENCH

	even
	endc
	ifd	CACHES_ON
cacr_saved:	ds.l	1		; (the TOS's caches, given back)
	endc
	ifd	NEED_PRINT
dec_buf:	ds.b	12
	ifd	NEED_PRINT
msg_out:	ds.b	512		; the exit message of the measures (out_str)
msg_end:	ds.l	1
	endc
	endc
