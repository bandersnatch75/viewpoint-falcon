; vp.s - Viewpoint tile viewer prototype (8-bit, 256 colours)
;
; Displays a grid of Neo Geo sprite tiles (20x12 per page) in Falcon 8-bit
; interleaved planes mode (320x200, BPS8).  Left/Right = change page, Esc = quit.

VSETMODE_MODE	equ	$23		; BPS8 (3) | PAL (32)
SCR_SIZE	equ	320*200

	include	"falcon.i"
	include	"ikbd.i"
	include	"lzb.i"
	include	"vp.i"			; (generated: VP_SIZE, VP_TILES, VP_NTILES...)

TILE_W		equ	16		; pixels
TILE_H		equ	16
TILE_BYTES	equ	16*16		; 256 bytes per tile in 8 planes (16 bytes/row)
LINE_BYTES	equ	320		; bytes per screen line (8 planes: 320 bytes)
MAX_TICKS	equ	4

PLAYER_SPEED	equ	2		; px/tick (orig ~1.2 at 50Hz; 2 for prototype)

PROJ_MAX	equ	8		; max simultaneous projectiles
SHOT_DX		equ	6		; px per original frame (orig +96 v units: x+6, y-3)
SHOT_DY		equ	-3
SHOT_SPAWN_X	equ	VP_SHIP_AX+8	; from the ship box (orig: ship anchor + 8,-4 px)
SHOT_SPAWN_Y	equ	VP_SHIP_AY-4
SHOT_IMPACT	equ	18		; original frames of the impact (frames 2-7, 3 each)
PROJ_COOL	equ	12		; ticks between shots (orig 14 at 59Hz)
PROJ_ENTRY	equ	6		; x.w y.w (anchor), state.w (0 free, -1 flying, n impact)

TILT_MAX	equ	1024		; ship roll (orig +$46)
TILT_ACCEL	equ	4		; per original frame: 4 x lateral speed
TILT_DECAY	equ	32		; per original frame without lateral move
SHIP_DU		equ	15		; orig lateral speed per frame (21 on diagonals)

ENEMY_MAX	equ	8
; enemy slot: x.w y.w (sprite top-left on screen), active.w (0 free, 1 not yet
; seen, 2 seen), kind.w (0 disc, 1 saucer), u.w v.w (1/16 px, camera-relative,
; as the original +$18/+$16), path.l (next run), run.w (frames left, -1 = for
; ever), du.b dv.b (current velocity), age.w
ENEMY_ENTRY	equ	24
E_U		equ	8
E_V		equ	10
E_PATH		equ	12
E_RUN		equ	16
E_DU		equ	18
E_DV		equ	19
E_AGE		equ	20
E_ANIM		equ	22		; animation frame (byte)
ENEMY_LIFE	equ	3000		; ticks before a slot is reclaimed anyway
NG_RATE		equ	59185		; original frames per 1000 s (59.185 Hz)
CAMERA_DV	equ	8		; camera moves +8 v units per original frame
HIT_MARGIN	equ	4		; shot centre may miss the sprite box by this much
WAVE_ENTRY	equ	10		; tick.w, u.w, v.w, kind.w, path.w (generated, VP_WAVES)
WAVE_PAUSE	equ	250		; ticks after the last spawn before the stage loops

EXPL_MAX	equ	8
EXPL_TIME	equ	20		; ticks for the 12 frames (orig ~2 frames each at 59 Hz)
EXPL_ENTRY	equ	6		; x.w, y.w (anchor), timer.w

INIT_LIVES	equ	3		; orig default (DIP: 2-4)
MAX_LIVES	equ	99		; orig cap
INVULN_TIME	equ	85		; after death (orig 100 at 59Hz)
INVULN_ENTRY	equ	54		; after fly-in (orig 64 at 59Hz)
SCORE_INC	equ	100		; basic enemy (orig 10 BCD; kept 100 for prototype)
EXTRA_LIFE_1	equ	50000		; first extra life threshold (orig default)
EXTRA_LIFE_N	equ	30000		; then every N (orig default)
CHARGE_TIME	equ	64		; charge shot threshold (orig 75 at 59Hz)
HUD_Y		equ	193

main:
	bsr	install_ikbd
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

	move.w	#3,-(sp)
	move.l	#VP_SIZE,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	beq	.memory
	move.l	d0,buffer

	lea	name_dat,a0
	move.l	buffer,a1
	bsr	lzb_load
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
	move.w	#VP_PL_OX,player_x
	move.w	#VP_PL_OY,player_y
	bsr	stage_start
	move.w	#INIT_LIVES,lives
	clr.l	score
	move.l	#EXTRA_LIFE_1,next_life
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
	cmp.l	#MAX_TICKS,d1
	bls.s	.nt
	moveq	#MAX_TICKS,d1
.nt:
	endc
	subq.w	#1,d1
	bmi.s	.render
.tick:	bsr	logic
	dbra	d1,.tick
	tst.w	quit
	bne.s	.end

.render:
	move.l	screen_back,a0
	bsr	draw
	move.l	screen_back,a0
	bsr	show_screen
	bsr	vsync
	move.l	screen_front,d0
	move.l	screen_back,screen_front
	move.l	d0,screen_back
	bra	.loop

.memory:
	move.l	#msg_memory,exit_msg
	bra.s	.end
.file:
	move.l	#msg_file,exit_msg
.end:
	lea	pal_saved,a0
	move.l	palette_addr,a1
	move.w	#255,d0
.pr:	move.l	(a0)+,(a1)+
	dbra	d0,.pr
	bsr	remove_ikbd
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
	bsr	controls_read
	endc
.cmd:
	tst.b	keys+KEY_ESC
	beq.s	.noesc
	move.w	#1,quit
.noesc:
	ifd	RENDER_MODE
	; Original frames to run this tick (59.185 Hz values on 50 Hz ticks)
	move.l	ng_acc,d2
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
.tlfr:	move.w	tilt,d2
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

	; --- Player movement + auto-scroll (RENDER_MODE) ---
	btst	#JOY_RIGHT,d0
	beq.s	.pnr
	addq.w	#PLAYER_SPEED,player_x
.pnr:	btst	#JOY_LEFT,d0
	beq.s	.pnl
	subq.w	#PLAYER_SPEED,player_x
.pnl:	btst	#JOY_UP,d0
	beq.s	.pnu
	subq.w	#PLAYER_SPEED,player_y
.pnu:	btst	#JOY_DOWN,d0
	beq.s	.pnd
	addq.w	#PLAYER_SPEED,player_y
.pnd:
	; Clamp player to screen (ship is ~80x64 tiles)
	tst.w	player_x
	bge.s	.pxok
	clr.w	player_x
.pxok:	cmp.w	#SCR_W-80,player_x
	ble.s	.pxok2
	move.w	#SCR_W-80,player_x
.pxok2:	tst.w	player_y
	bge.s	.pyok
	clr.w	player_y
.pyok:	cmp.w	#SCR_H-64,player_y
	ble.s	.pyok2
	move.w	#SCR_H-64,player_y
.pyok2:
	; Auto-scroll background left+down (isometric forward)
	addq.w	#1,scroll_tick
	cmp.w	#3,scroll_tick
	blo.s	.nscr
	clr.w	scroll_tick
	subq.w	#1,cam_x
	addq.w	#1,cam_y
	cmp.w	#-VP_BG_PX,cam_x
	bge.s	.wxok
	add.w	#VP_BG_PX,cam_x
.wxok:	cmp.w	#VP_BG_PY,cam_y
	blt.s	.nscr
	sub.w	#VP_BG_PY,cam_y
.nscr:
	; --- Projectile logic ---
	; Shots fly along +v (isometric forward); after a hit they play the impact
	lea	proj_data,a0
	moveq	#PROJ_MAX-1,d1
	move.w	ng_frames,d3
.pmov:	move.w	4(a0),d2
	beq.s	.pnxt
	bpl.s	.pimp
	move.w	d3,d4			; flying: one step per original frame
	bra.s	.pstin
.pst:	addq.w	#SHOT_DX,(a0)
	subq.w	#-SHOT_DY,2(a0)
.pstin:	dbra	d4,.pst
	cmp.w	#SCR_W+16,(a0)
	bge.s	.pkill
	cmp.w	#-16,2(a0)
	bgt.s	.pnxt
	bra.s	.pkill
.pimp:	add.w	d3,d2			; impact: count original frames
	move.w	d2,4(a0)
	cmp.w	#SHOT_IMPACT,d2
	bls.s	.pnxt
.pkill:	clr.w	4(a0)
.pnxt:	addq.l	#PROJ_ENTRY,a0
	dbra	d1,.pmov

	; Fire button: spawn projectile if cooldown expired
	tst.w	fire_cool
	beq.s	.fchk
	subq.w	#1,fire_cool
	bra.s	.fend
.fchk:	btst	#JOY_FIRE,d0
	beq.s	.fend
	lea	proj_data,a0
	moveq	#PROJ_MAX-1,d1
.ffind:	tst.w	4(a0)
	beq.s	.fspn
	addq.l	#PROJ_ENTRY,a0
	dbra	d1,.ffind
	bra.s	.fend			; no free slot
.fspn:	move.w	player_x,d1
	add.w	#SHOT_SPAWN_X,d1
	move.w	d1,(a0)
	move.w	player_y,d1
	add.w	#SHOT_SPAWN_Y,d1
	move.w	d1,2(a0)
	move.w	#-1,4(a0)		; flying
	move.w	#PROJ_COOL,fire_cool
.fend:

	; --- Enemy logic ---
	move.w	ng_frames,d5

	; Play each enemy's path: velocity runs (count, du, dv) per original frame
	lea	enemy_data,a0
	moveq	#ENEMY_MAX-1,d1
.emov:	tst.w	4(a0)
	beq	.enxt
	move.w	d5,d3
	bra.s	.ein
.estp:	tst.w	E_RUN(a0)
	bne.s	.erun
	move.l	E_PATH(a0),a1		; next run
	moveq	#0,d2
	move.b	(a1)+,d2
	move.b	(a1)+,E_DU(a0)
	move.b	(a1)+,E_DV(a0)
	move.l	a1,E_PATH(a0)
	tst.w	d2
	bne.s	.ecnt
	moveq	#-1,d2			; count 0: keep this velocity for ever
.ecnt:	move.w	d2,E_RUN(a0)
.erun:	move.b	E_DU(a0),d2
	ext.w	d2
	add.w	d2,E_U(a0)
	move.b	E_DV(a0),d2
	ext.w	d2
	subq.w	#CAMERA_DV,d2
	add.w	d2,E_V(a0)
	move.w	6(a0),d2		; spin animation, one frame per original frame
	add.w	d2,d2
	lea	enemy_frames,a2
	addq.b	#1,E_ANIM(a0)
	move.b	E_ANIM(a0),d4
	cmp.b	(a2,d2.w),d4
	blo.s	.eanok
	clr.b	E_ANIM(a0)
.eanok:	tst.w	E_RUN(a0)
	bmi.s	.ein
	subq.w	#1,E_RUN(a0)
.ein:	dbra	d3,.estp

	; screen anchor X = (u+v)/16, Y = Y0 - (v-u)/32; sprite top-left = anchor - offset
	move.w	E_U(a0),d2
	move.w	E_V(a0),d3
	move.w	d3,d4
	add.w	d2,d4
	asr.w	#4,d4
	sub.w	d2,d3
	asr.w	#5,d3
	neg.w	d3
	add.w	#VP_SCREEN_Y0,d3
	move.w	6(a0),d2
	lsl.w	#2,d2
	lea	enemy_anchor,a2
	sub.w	(a2,d2.w),d4
	sub.w	2(a2,d2.w),d3
	move.w	d4,(a0)
	move.w	d3,2(a0)
	; mark seen once on screen; reclaim once it has left it (or too old)
	move.w	6(a0),d2
	add.w	d2,d2
	lea	enemy_size,a2
	move.w	(a2,d2.w),d2
	cmp.w	#SCR_W,d4
	bge.s	.eoff
	add.w	d2,d4
	ble.s	.eoff
	cmp.w	#SCR_H,d3
	bge.s	.eoff
	add.w	d2,d3
	ble.s	.eoff
	move.w	#2,4(a0)
	bra.s	.eage
.eoff:	cmp.w	#2,4(a0)
	beq.s	.ekill
.eage:	addq.w	#1,E_AGE(a0)
	cmp.w	#ENEMY_LIFE,E_AGE(a0)
	blo.s	.enxt
.ekill:	clr.w	4(a0)
.enxt:	lea	ENEMY_ENTRY(a0),a0
	dbra	d1,.emov

	; Stage waves: spawn every entry whose tick has come (orig: $DF5E)
	move.l	wave_ptr,a1
.wnext:	move.w	(a1),d2
	cmp.w	#$7FFF,d2
	bne.s	.wlive
	move.w	stage_tick,d2		; end of table: loop the stage after a pause
	cmp.w	#VP_WAVE_LAST+WAVE_PAUSE,d2
	blo.s	.wdone
	bsr	stage_start
	bra.s	.wend
.wlive:	cmp.w	stage_tick,d2
	bhi.s	.wdone
	lea	enemy_data,a0
	moveq	#ENEMY_MAX-1,d1
.efnd:	tst.w	4(a0)
	beq.s	.espn
	lea	ENEMY_ENTRY(a0),a0
	dbra	d1,.efnd
	bra.s	.wskip			; no free slot: this spawn is lost
.espn:	move.w	2(a1),E_U(a0)
	move.w	4(a1),E_V(a0)
	move.w	6(a1),6(a0)		; kind
	moveq	#0,d2
	move.w	8(a1),d2		; path stream offset
	add.l	buffer,d2
	add.l	#VP_PATHS,d2
	move.l	d2,E_PATH(a0)
	clr.w	E_RUN(a0)
	clr.w	E_AGE(a0)
	clr.b	E_ANIM(a0)
	move.w	#-100,(a0)		; off screen until its first move
	move.w	#-100,2(a0)
	move.w	#1,4(a0)		; active, not yet seen
.wskip:	lea	WAVE_ENTRY(a1),a1
	bra	.wnext
.wdone:	move.l	a1,wave_ptr
	addq.w	#1,stage_tick
.wend:

	; --- Projectile-enemy collision ---
	lea	proj_data,a0
	moveq	#PROJ_MAX-1,d1
.pcol:	cmp.w	#-1,4(a0)
	bne	.pcnx
	lea	enemy_data,a1
	moveq	#ENEMY_MAX-1,d0
.ecol:	tst.w	4(a1)
	beq	.ecnx
	; shot anchor inside the enemy box, widened by HIT_MARGIN
	move.w	6(a1),d4
	add.w	d4,d4
	lea	enemy_size,a2
	move.w	(a2,d4.w),d4
	add.w	#HIT_MARGIN*2,d4	; d4 = box size + margins
	move.w	(a0),d2			; proj x
	sub.w	(a1),d2			; dx = proj_x - enemy_x
	add.w	#HIT_MARGIN,d2
	cmp.w	d4,d2
	bhs.s	.ecnx			; unsigned: dx < 0 or dx >= size
	move.w	2(a0),d2		; proj y
	sub.w	2(a1),d2		; dy = proj_y - enemy_y
	add.w	#HIT_MARGIN,d2
	cmp.w	d4,d2
	bhs.s	.ecnx
	; hit: shot plays its impact, enemy explodes, score + extra life
	move.w	#1,4(a0)
	bsr	expl_enemy
	clr.w	4(a1)
	add.l	#SCORE_INC,score
	move.l	score,d2
	cmp.l	next_life,d2
	blo.s	.pcnx
	cmp.w	#MAX_LIVES,lives
	bge.s	.pcnx
	addq.w	#1,lives
	move.l	next_life,d2
	add.l	#EXTRA_LIFE_N,d2
	move.l	d2,next_life
	bra.s	.pcnx
.ecnx:	lea	ENEMY_ENTRY(a1),a1
	dbra	d0,.ecol
.pcnx:	addq.l	#PROJ_ENTRY,a0
	dbra	d1,.pcol

	; --- Player-enemy collision ---
	tst.w	invuln
	bne.s	.dinv
	lea	enemy_data,a0
	moveq	#ENEMY_MAX-1,d1
.pecl:	tst.w	4(a0)
	beq.s	.penx
	; enemy box [e, e+size) overlaps the ship box [p+4, p+28)
	move.w	6(a0),d4
	add.w	d4,d4
	lea	enemy_size,a2
	move.w	(a2,d4.w),d4		; size
	move.w	d4,d3
	add.w	#24,d3			; overlap when 0 <= e - p - 4 + size < size + 24
	move.w	(a0),d2
	sub.w	player_x,d2
	add.w	d4,d2
	subq.w	#4,d2
	cmp.w	d3,d2
	bhs.s	.penx
	move.w	2(a0),d2
	sub.w	player_y,d2
	add.w	d4,d2
	subq.w	#4,d2
	cmp.w	d3,d2
	bhs.s	.penx
	move.l	a0,a1
	bsr	expl_enemy
	clr.w	4(a0)
	subq.w	#1,lives
	bne.s	.nogo
	move.w	#1,quit
	bra.s	.dinv
.nogo:	move.w	#INVULN_TIME,invuln
	bra.s	.dinv
.penx:	lea	ENEMY_ENTRY(a0),a0
	dbra	d1,.pecl
.dinv:	tst.w	invuln
	beq.s	.iend
	subq.w	#1,invuln
.iend:
	; --- Explosion timers ---
	lea	expl_data,a0
	moveq	#EXPL_MAX-1,d1
.xtck:	tst.w	4(a0)
	beq.s	.xnxt
	subq.w	#1,4(a0)
.xnxt:	addq.l	#EXPL_ENTRY,a0
	dbra	d1,.xtck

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
	movem.l	(sp)+,d0/a0-a1
	rts

; --------------------------------------------------------------------------
; Rendering: a0 = screen.
; --------------------------------------------------------------------------
draw:
	movem.l	d0-d7/a0-a6,-(sp)
	move.l	a0,a6

	ifd	RENDER_MODE
	; --- render mode: clear screen, then draw tiles from command list ---

	; Clear screen to black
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
.cls:	movem.l	d1-d7/a1-a3,(a0)
	lea	40(a0),a0
	dbra	d0,.cls

	; Set up tile bank base (shared by both passes)
	move.l	buffer,a5
	add.l	#VP_BANK,a5

	; Draw background tiles (2x3 tiled copies for seamless scroll)
	moveq	#2,d6
	move.w	cam_y,bg_vy
.bgvl:	move.w	cam_x,render_ox
	move.w	bg_vy,render_oy
	move.w	d6,-(sp)
	move.l	buffer,a4
	add.l	#VP_BG_CMDS,a4
	bsr	draw_tiles
	move.w	cam_x,d0
	add.w	#VP_BG_PX,d0
	move.w	d0,render_ox
	move.l	buffer,a4
	add.l	#VP_BG_CMDS,a4
	bsr	draw_tiles
	move.w	(sp)+,d6
	sub.w	#VP_BG_PY,bg_vy
	dbra	d6,.bgvl

	; Pass 2: draw the ship (roll frame), flashing while invulnerable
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
	bsr	draw_set
.pflash:

	; Pass 3: draw shots (flight frames 0/1 alternate, impact frames 2-7)
	lea	proj_data,a4
	moveq	#PROJ_MAX-1,d6
.pdr:	move.w	4(a4),d2
	beq.s	.pskp
	bpl.s	.pdimp
	moveq	#1,d2
	and.w	ng_count,d2
	bra.s	.pddr
.pdimp:	subq.w	#1,d2
	ext.l	d2
	divu.w	#3,d2
	addq.w	#2,d2
	cmp.w	#VP_SHOT_FRAMES-1,d2
	bls.s	.pddr
	moveq	#VP_SHOT_FRAMES-1,d2
.pddr:	move.w	(a4),render_ox
	move.w	2(a4),render_oy
	move.l	buffer,a3
	add.l	#VP_SHOT,a3
	bsr	draw_set
.pskp:	addq.l	#PROJ_ENTRY,a4
	dbra	d6,.pdr

	; Pass 4: draw enemies (spinning frames around their anchor)
	lea	enemy_data,a4
	moveq	#ENEMY_MAX-1,d6
.edr:	tst.w	4(a4)
	beq.s	.eskp
	move.w	6(a4),d2
	lsl.w	#2,d2
	lea	enemy_anchor,a2
	move.w	(a4),d0
	add.w	(a2,d2.w),d0
	move.w	d0,render_ox
	move.w	2(a4),d0
	add.w	2(a2,d2.w),d0
	move.w	d0,render_oy
	lea	enemy_sets,a2
	move.l	(a2,d2.w),a3
	add.l	buffer,a3
	moveq	#0,d2
	move.b	E_ANIM(a4),d2
	bsr	draw_set
.eskp:	lea	ENEMY_ENTRY(a4),a4
	dbra	d6,.edr

	; Pass 5: draw explosions (12-frame animation around the anchor)
	lea	expl_data,a4
	moveq	#EXPL_MAX-1,d6
.xdr:	move.w	4(a4),d0
	beq.s	.xskp
	moveq	#EXPL_TIME,d2
	sub.w	d0,d2			; age 0..EXPL_TIME-1
	mulu.w	#VP_EXPL_FRAMES,d2
	divu.w	#EXPL_TIME,d2		; frame
	move.w	(a4),render_ox
	move.w	2(a4),render_oy
	move.l	buffer,a3
	add.l	#VP_EXPL,a3
	bsr	draw_set
.xskp:	addq.l	#EXPL_ENTRY,a4
	dbra	d6,.xdr

	; Pass 6: HUD (score + lives)
	bsr	draw_score
	bsr	draw_lives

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
	pea	bench_hdr(pc)
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	move.l	bench_ticks,d0
	bsr	print_dec
	pea	bench_tail(pc)
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	rts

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
	move.l	a0,-(sp)
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	rts
	endc

	ifd	RENDER_MODE
; --------------------------------------------------------------------------
; draw_tiles: render tiles from command list with offset.
; a4 = command list, a5 = tile bank base, a6 = screen base.
; render_ox/render_oy = offset applied to each tile position.
; --------------------------------------------------------------------------
draw_tiles:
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
	cmp.w	#SCR_H,d1
	bge.s	.cmd
	cmp.w	#-15,d1
	blt.s	.cmd

	move.w	d2,d3
	ext.l	d3
	mulu.w	#VP_TILE_BYTES,d3
	lea	(a5,d3.l),a0

	moveq	#16,d7
	tst.w	d1
	bge.s	.yt
	add.w	d1,d7
	ble.s	.cmd
	move.w	d1,d2
	neg.w	d2
	mulu.w	#VP_ROW_BYTES,d2
	add.l	d2,a0
	moveq	#0,d1
.yt:	move.w	d1,d2
	add.w	d7,d2
	cmp.w	#SCR_H,d2
	ble.s	.yb
	move.w	#SCR_H,d7
	sub.w	d1,d7
	ble.s	.cmd
.yb:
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
	bgt.s	.nr

	tst.w	d3
	beq	.align

	; --- Shifted, both groups ---
	moveq	#16,d6
	sub.w	d3,d6
	subq.w	#1,d7
.srow:	move.w	d7,-(sp)
	move.w	VP_NPLANES*2(a0),d0
	move.w	d0,d4
	move.w	d0,d5
	lsr.w	d3,d4
	not.w	d4
	lsl.w	d6,d5
	not.w	d5
	move.l	a3,a1
	lea	16(a3),a2
	moveq	#VP_NPLANES-1,d7
.sp:	move.w	(a0)+,d0
	move.w	d0,d1
	lsr.w	d3,d0
	lsl.w	d6,d1
	move.w	(a1),d2
	and.w	d4,d2
	or.w	d0,d2
	move.w	d2,(a1)+
	move.w	(a2),d2
	and.w	d5,d2
	or.w	d1,d2
	move.w	d2,(a2)+
	dbra	d7,.sp
	addq.l	#2,a0
	lea	LINE_BYTES(a3),a3
	move.w	(sp)+,d7
	dbra	d7,.srow
	bra	.cmd

.nr:	; --- Left group only ---
	tst.w	d3
	beq.s	.nra
	moveq	#16,d6
	sub.w	d3,d6
	subq.w	#1,d7
.nrs:	move.w	d7,-(sp)
	move.w	VP_NPLANES*2(a0),d0
	lsr.w	d3,d0
	not.w	d0
	move.w	d0,d4
	move.l	a3,a1
	moveq	#VP_NPLANES-1,d7
.nrp:	move.w	(a0)+,d0
	lsr.w	d3,d0
	move.w	(a1),d2
	and.w	d4,d2
	or.w	d0,d2
	move.w	d2,(a1)+
	dbra	d7,.nrp
	addq.l	#2,a0
	lea	LINE_BYTES(a3),a3
	move.w	(sp)+,d7
	dbra	d7,.nrs
	bra	.cmd

.nra:	subq.w	#1,d7
.nraa:	move.w	d7,-(sp)
	move.w	VP_NPLANES*2(a0),d4
	not.w	d4
	move.l	a3,a1
	moveq	#VP_NPLANES-1,d7
.nrap:	move.w	(a0)+,d0
	move.w	(a1),d2
	and.w	d4,d2
	or.w	d0,d2
	move.w	d2,(a1)+
	dbra	d7,.nrap
	addq.l	#2,a0
	lea	LINE_BYTES(a3),a3
	move.w	(sp)+,d7
	dbra	d7,.nraa
	bra	.cmd

.align:	; --- Aligned, both groups ---
	subq.w	#1,d7
.arow:	move.w	d7,-(sp)
	move.w	VP_NPLANES*2(a0),d4
	not.w	d4
	move.l	a3,a1
	moveq	#VP_NPLANES-1,d7
.ap:	move.w	(a0)+,d0
	move.w	(a1),d2
	and.w	d4,d2
	or.w	d0,d2
	move.w	d2,(a1)+
	dbra	d7,.ap
	addq.l	#2,a0
	lea	LINE_BYTES(a3),a3
	move.w	(sp)+,d7
	dbra	d7,.arow
	bra	.cmd

.left:	; --- Left-edge clipping: x in [-15, -1], draw right part at column 0 ---
	move.w	d0,d3
	neg.w	d3		; d3 = pixels to clip (1 to 15)
	move.w	d1,d2
	mulu.w	#LINE_BYTES,d2
	lea	(a6,d2.l),a3	; screen at (0, y)
	subq.w	#1,d7
.lrow:	move.w	d7,-(sp)
	move.w	VP_NPLANES*2(a0),d0
	lsl.w	d3,d0		; shift mask left: clipped bits become 0
	not.w	d0
	move.w	d0,d4
	move.l	a3,a1
	moveq	#VP_NPLANES-1,d7
.lp:	move.w	(a0)+,d0
	lsl.w	d3,d0		; shift plane data left
	move.w	(a1),d2
	and.w	d4,d2
	or.w	d0,d2
	move.w	d2,(a1)+
	dbra	d7,.lp
	addq.l	#2,a0		; skip mask word
	lea	LINE_BYTES(a3),a3
	move.w	(sp)+,d7
	dbra	d7,.lrow
	bra	.cmd

.done:	rts

; --------------------------------------------------------------------------
; draw_proj: 4x4 bright block (color 17 = near-white) at d0=x, d1=y
; on screen a6.  Uses AND+OR to force exact color regardless of background.
; Color 17 = b10001 = planes 0 and 4 set.
; --------------------------------------------------------------------------
draw_proj:
	tst.w	d0
	bmi.s	.rts
	cmp.w	#SCR_W-4,d0
	bgt.s	.rts
	tst.w	d1
	bmi.s	.rts
	cmp.w	#SCR_H-4,d1
	bgt.s	.rts
	move.w	d1,d2
	mulu.w	#LINE_BYTES,d2
	move.w	d0,d3
	asr.w	#4,d3
	lsl.w	#4,d3
	ext.l	d3
	add.l	d3,d2
	lea	(a6,d2.l),a0
	move.w	d0,d2
	and.w	#$F,d2
	cmp.w	#13,d2
	bge.s	.rts		; skip if crossing group boundary
	move.w	#$F000,d3
	lsr.w	d2,d3		; 4-pixel mask at bit position
	move.w	d3,d4
	not.w	d4		; d4 = inverse mask (for AND clear)
	moveq	#3,d2
.row:	and.w	d4,(a0)		; clear plane 0
	and.w	d4,2(a0)	; clear plane 1
	and.w	d4,4(a0)	; clear plane 2
	and.w	d4,6(a0)	; clear plane 3
	and.w	d4,8(a0)	; clear plane 4
	or.w	d3,(a0)		; set plane 0 (bit 0)
	or.w	d3,8(a0)	; set plane 4 (bit 4)
	lea	LINE_BYTES(a0),a0
	dbra	d2,.row
.rts:	rts

; --------------------------------------------------------------------------
; draw_digit: draw digit d0 (0-9) at d1=x, d2=y in color 17 on screen a6.
; Font is 4x5 pixels.  Trashes d0-d5, a0-a1.
; --------------------------------------------------------------------------
draw_digit:
	lea	digit_font,a1
	mulu	#5,d0
	add.l	d0,a1
	move.w	d2,d3
	mulu.w	#LINE_BYTES,d3
	move.w	d1,d4
	asr.w	#4,d4
	lsl.w	#4,d4
	ext.l	d4
	add.l	d4,d3
	lea	(a6,d3.l),a0
	move.w	d1,d3
	and.w	#$F,d3
	cmp.w	#13,d3
	bge.s	.rts
	moveq	#4,d4
.row:	moveq	#0,d0
	move.b	(a1)+,d0
	lsl.w	#8,d0
	lsr.w	d3,d0
	move.w	d0,d5
	not.w	d5
	and.w	d5,(a0)
	and.w	d5,2(a0)
	and.w	d5,4(a0)
	and.w	d5,6(a0)
	and.w	d5,8(a0)
	or.w	d0,(a0)
	or.w	d0,8(a0)
	lea	LINE_BYTES(a0),a0
	dbra	d4,.row
.rts:	rts

; --------------------------------------------------------------------------
; draw_score: 6-digit score at bottom-left.  Uses a6 = screen.
; --------------------------------------------------------------------------
draw_score:
	movem.l	d0-d6/a0-a2,-(sp)
	move.l	score,d6
	lea	score_xpos,a2
	add.w	#6*2,a2
	moveq	#5,d5
.dig:	divu	#10,d6
	swap	d6
	move.w	d6,d0
	swap	d6
	ext.l	d6
	move.w	-(a2),d1
	move.w	#HUD_Y,d2
	movem.l	d5-d6/a2,-(sp)
	bsr	draw_digit
	movem.l	(sp)+,d5-d6/a2
	dbra	d5,.dig
	movem.l	(sp)+,d0-d6/a0-a2
	rts

; --------------------------------------------------------------------------
; draw_lives: life indicators (4x4 cream blocks) at bottom-right.
; --------------------------------------------------------------------------
draw_lives:
	movem.l	d0-d4/a0,-(sp)
	move.w	lives,d4
	beq.s	.done
	subq.w	#1,d4
	move.w	#SCR_W-8,d3
.life:	move.w	d3,d0
	move.w	#HUD_Y,d1
	movem.l	d3-d4,-(sp)
	bsr	draw_proj
	movem.l	(sp)+,d3-d4
	subq.w	#6,d3
	dbra	d4,.life
.done:	movem.l	(sp)+,d0-d4/a0
	rts

; draw_set: frame d2 of the sprite set a3 (offset table + command lists) at
; render_ox/oy.  Preserves d6, a4, a5.
draw_set:
	movem.l	d6/a4-a5,-(sp)
	add.w	d2,d2
	add.w	(a3,d2.w),a3
	move.l	a3,a4
	bsr	draw_tiles
	movem.l	(sp)+,d6/a4-a5
	rts

; stage_start: rewind the stage wave table
stage_start:
	move.l	buffer,a0
	add.l	#VP_WAVES,a0
	move.l	a0,wave_ptr
	clr.w	stage_tick
	rts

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
expl_enemy:
	movem.l	d0-d2/a1-a2,-(sp)
	move.w	6(a1),d2
	lsl.w	#2,d2
	lea	enemy_anchor,a2
	move.w	(a1),d0
	add.w	(a2,d2.w),d0
	move.w	2(a1),d1
	add.w	2(a2,d2.w),d1
	bsr	spawn_expl
	movem.l	(sp)+,d0-d2/a1-a2
	rts
	endc

	section	data
	ifd	RENDER_MODE
enemy_size:	dc.w	16,32		; sprite box per enemy kind (disc, saucer)
enemy_anchor:	dc.w	VP_DISC_AX,VP_DISC_AY,VP_SAUCER_AX,VP_SAUCER_AY
enemy_sets:	dc.l	VP_DISC,VP_SAUCER	; sprite sets per kind (offsets in buffer)
enemy_frames:	dc.b	VP_DISC_FRAMES,0,VP_SAUCER_FRAMES,0	; indexed by kind*2
tilt_step:	dc.w	-TILT_ACCEL*21,-TILT_ACCEL*SHIP_DU,0
		dc.w	TILT_ACCEL*SHIP_DU,TILT_ACCEL*21
; ship frame per roll band -4..4 ($80 + base: base..base+2 engine cycle)
ship_tilt_frames:	dc.b	$80+12,11,10,9,$80+6,5,4,3,$80+0
	even
digit_font:
	dc.b	$60,$90,$90,$90,$60	; 0
	dc.b	$20,$60,$20,$20,$70	; 1
	dc.b	$60,$90,$30,$40,$F0	; 2  (adjusted for readability: .@@. @..@ ..@@ .@.. @@@@)
	dc.b	$E0,$10,$60,$10,$E0	; 3
	dc.b	$90,$90,$F0,$10,$10	; 4
	dc.b	$F0,$80,$E0,$10,$E0	; 5
	dc.b	$60,$80,$E0,$90,$60	; 6
	dc.b	$F0,$10,$20,$40,$40	; 7
	dc.b	$60,$90,$60,$90,$60	; 8
	dc.b	$60,$90,$70,$10,$60	; 9
	even
score_xpos:
	dc.w	2,7,18,23,34,39		; x for each digit (avoid group boundaries)
	endc
name_dat:	dc.b	"VP.DAT",0
msg_memory:	dc.b	"Not enough memory",13,10,0
msg_file:	dc.b	"VP.DAT unreadable (make, then emu/hd/)",13,10,0
	ifd	BENCH
bench_hdr:	dc.b	"MESURE: ",0
bench_tail:	dc.b	" ticks / 100 images/s",13,10,0
	endc
	even

	section	bss
screen_front:	ds.l	1
screen_back:	ds.l	1
buffer:		ds.l	1
last:		ds.l	1
frames:		ds.l	1
tick:		ds.l	1
quit:		ds.w	1
cur_page:	ds.l	1
cur_pal:	ds.w	1
nav_delay:	ds.w	1
pal_saved:	ds.l	256
	ifd	RENDER_MODE
cam_x:		ds.w	1
cam_y:		ds.w	1
scroll_tick:	ds.w	1
bg_vy:		ds.w	1
player_x:	ds.w	1
player_y:	ds.w	1
render_ox:	ds.w	1
render_oy:	ds.w	1
proj_data:	ds.b	PROJ_MAX*PROJ_ENTRY	; x.w, y.w, active.w per slot
fire_cool:	ds.w	1
enemy_data:	ds.b	ENEMY_MAX*ENEMY_ENTRY	; see ENEMY_ENTRY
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
score:		ds.l	1
next_life:	ds.l	1
lives:		ds.w	1
invuln:		ds.w	1
	endc
	ifd	BENCH
bench_start:	ds.l	1
bench_ticks:	ds.l	1
dec_buf:	ds.b	12
	even
	endc
