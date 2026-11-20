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
PROJ_DX		equ	-2		; pixels/tick leftward (matches enemy drift)
PROJ_DY		equ	-5		; pixels/tick upward (isometric forward)
PROJ_COOL	equ	12		; ticks between shots (orig 14 at 59Hz)
PROJ_ENTRY	equ	6		; bytes per projectile (x.w, y.w, active.w)

ENEMY_MAX	equ	8
ENEMY_DX	equ	-2		; pixels/tick leftward
ENEMY_DY	equ	1		; pixels/tick downward (isometric towards player)
ENEMY_RATE	equ	50		; ticks between spawns (orig varies; 1/s at 50Hz)
ENEMY_SIZE	equ	16		; 16x16 tile
ENEMY_ENTRY	equ	6		; x.w, y.w, active.w

EXPL_MAX	equ	8
EXPL_TIME	equ	6		; ticks visible (~120ms)
EXPL_ENTRY	equ	6		; x.w, y.w, timer.w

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
	move.w	$4ba.w,enemy_seed
	move.w	#INIT_LIVES,lives
	clr.l	score
	move.l	#EXTRA_LIFE_1,next_life
	move.w	#$7FFF,tile1_end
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
	; Move active projectiles diagonally (right+up = isometric forward)
	lea	proj_data,a0
	moveq	#PROJ_MAX-1,d1
.pmov:	tst.w	4(a0)
	beq.s	.pnxt
	add.w	#PROJ_DX,(a0)
	add.w	#PROJ_DY,2(a0)
	cmp.w	#SCR_W,(a0)
	bge.s	.pkill
	cmp.w	#-16,2(a0)
	bgt.s	.pnxt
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
	add.w	#14,d1
	move.w	d1,(a0)			; proj x = ship center
	move.w	player_y,d1
	subq.w	#4,d1
	move.w	d1,2(a0)		; proj y = ship top (isometric forward)
	move.w	#-1,4(a0)		; active
	move.w	#PROJ_COOL,fire_cool
.fend:

	; --- Enemy logic ---
	; Move active enemies diagonally (left+down = isometric towards player)
	lea	enemy_data,a0
	moveq	#ENEMY_MAX-1,d1
.emov:	tst.w	4(a0)
	beq.s	.enxt
	add.w	#ENEMY_DX,(a0)
	add.w	#ENEMY_DY,2(a0)
	cmp.w	#-16,(a0)
	blt.s	.ekill
	cmp.w	#SCR_H,2(a0)
	blt.s	.enxt
.ekill:	clr.w	4(a0)
.enxt:	addq.l	#ENEMY_ENTRY,a0
	dbra	d1,.emov

	; Spawn enemy at regular intervals
	addq.w	#1,enemy_tick
	cmp.w	#ENEMY_RATE,enemy_tick
	blo.s	.espd
	clr.w	enemy_tick
	lea	enemy_data,a0
	moveq	#ENEMY_MAX-1,d1
.efnd:	tst.w	4(a0)
	beq.s	.espn
	addq.l	#ENEMY_ENTRY,a0
	dbra	d1,.efnd
	bra.s	.espd			; no free slot
.espn:	; pseudo-random position in upper screen (within firing range)
	move.w	enemy_seed,d1
	mulu.w	#5,d1
	addq.w	#1,d1
	move.w	d1,enemy_seed
	lsr.w	#3,d1
	and.w	#$7F,d1			; 0..127
	add.w	#80,d1			; x = 80..207 (centered on ship column)
	cmp.w	#SCR_W,d1
	blt.s	.exok
	move.w	#SCR_W-17,d1
.exok:	move.w	d1,(a0)			; x
	; random y in upper quarter: use upper bits of seed
	move.w	enemy_seed,d1
	lsr.w	#7,d1
	and.w	#$3F,d1			; 0..63
	move.w	d1,2(a0)		; y = 0..63 (visible, in firing range)
	move.w	#-1,4(a0)		; active
.espd:

	; --- Projectile-enemy collision ---
	lea	proj_data,a0
	moveq	#PROJ_MAX-1,d1
.pcol:	tst.w	4(a0)
	beq	.pcnx
	lea	enemy_data,a1
	moveq	#ENEMY_MAX-1,d0
.ecol:	tst.w	4(a1)
	beq.s	.ecnx
	; bbox: proj vs enemy (32px hitbox)
	move.w	(a0),d2			; proj x
	move.w	(a1),d3			; enemy x
	sub.w	d3,d2			; dx = proj_x - enemy_x
	cmp.w	#-32,d2
	blt.s	.ecnx
	cmp.w	#32,d2
	bge.s	.ecnx
	move.w	2(a0),d2		; proj y
	move.w	2(a1),d3		; enemy y
	sub.w	d3,d2			; dy = proj_y - enemy_y
	cmp.w	#-32,d2
	blt.s	.ecnx
	cmp.w	#32,d2
	bge.s	.ecnx
	; hit: deactivate both, spawn explosion, score + extra life
	clr.w	4(a0)
	movem.l	d0-d1/a0-a2,-(sp)
	move.w	(a1),d0
	move.w	2(a1),d1
	bsr	spawn_expl
	movem.l	(sp)+,d0-d1/a0-a2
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
.ecnx:	addq.l	#ENEMY_ENTRY,a1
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
	move.w	(a0),d2
	move.w	player_x,d3
	sub.w	d3,d2
	cmp.w	#-ENEMY_SIZE,d2
	blt.s	.penx
	cmp.w	#32,d2
	bge.s	.penx
	move.w	2(a0),d2
	move.w	player_y,d3
	sub.w	d3,d2
	cmp.w	#-ENEMY_SIZE,d2
	blt.s	.penx
	cmp.w	#32,d2
	bge.s	.penx
	clr.w	4(a0)
	subq.w	#1,lives
	bne.s	.nogo
	move.w	#1,quit
	bra.s	.dinv
.nogo:	move.w	#INVULN_TIME,invuln
	bra.s	.dinv
.penx:	addq.l	#ENEMY_ENTRY,a0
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

	; Pass 2: draw player tiles (flash if invulnerable)
	tst.w	invuln
	beq.s	.pvis
	move.l	tick,d0
	btst	#1,d0
	bne.s	.pflash
.pvis:	move.w	player_x,render_ox
	move.w	player_y,render_oy
	move.l	buffer,a4
	add.l	#VP_PL_CMDS,a4
	bsr	draw_tiles
.pflash:

	; Pass 3: draw projectiles (tile-based)
	lea	proj_data,a4
	moveq	#PROJ_MAX-1,d6
.pdr:	tst.w	4(a4)
	beq.s	.pskp
	move.w	(a4),tile1_cmd
	move.w	2(a4),tile1_cmd+2
	move.w	#VP_PROJ_TILE,tile1_cmd+4
	clr.w	render_ox
	clr.w	render_oy
	movem.l	a4-a5/d6,-(sp)
	lea	tile1_cmd,a4
	bsr	draw_tiles
	movem.l	(sp)+,a4-a5/d6
.pskp:	addq.l	#PROJ_ENTRY,a4
	dbra	d6,.pdr

	; Pass 4: draw enemies (tile-based)
	lea	enemy_data,a4
	moveq	#ENEMY_MAX-1,d6
.edr:	tst.w	4(a4)
	beq.s	.eskp
	move.w	(a4),tile1_cmd
	move.w	2(a4),tile1_cmd+2
	move.w	#VP_ENEMY_TILE,tile1_cmd+4
	clr.w	render_ox
	clr.w	render_oy
	movem.l	a4-a5/d6,-(sp)
	lea	tile1_cmd,a4
	bsr	draw_tiles
	movem.l	(sp)+,a4-a5/d6
.eskp:	addq.l	#ENEMY_ENTRY,a4
	dbra	d6,.edr

	; Pass 5: draw explosions (tile-based)
	lea	expl_data,a4
	moveq	#EXPL_MAX-1,d6
.xdr:	tst.w	4(a4)
	beq.s	.xskp
	move.w	(a4),tile1_cmd
	move.w	2(a4),tile1_cmd+2
	move.w	#VP_EXPL_TILE,tile1_cmd+4
	clr.w	render_ox
	clr.w	render_oy
	movem.l	a4-a5/d6,-(sp)
	lea	tile1_cmd,a4
	bsr	draw_tiles
	movem.l	(sp)+,a4-a5/d6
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
; draw_enemy: 8x8 green block (color 24 = b11000, planes 3+4) at d0=x, d1=y
; on screen a6.  Uses AND+OR like draw_proj.
; --------------------------------------------------------------------------
draw_enemy:
	tst.w	d0
	bmi.s	.rts
	cmp.w	#SCR_W-ENEMY_SIZE,d0
	bgt.s	.rts
	tst.w	d1
	bmi.s	.rts
	cmp.w	#SCR_H-ENEMY_SIZE,d1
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
	cmp.w	#9,d2
	bge.s	.rts		; skip if 8-pixel block crosses group boundary
	move.w	#$FF00,d3
	lsr.w	d2,d3		; 8-pixel mask at bit position
	move.w	d3,d4
	not.w	d4		; d4 = inverse mask
	moveq	#ENEMY_SIZE-1,d2
.row:	and.w	d4,(a0)		; clear plane 0
	and.w	d4,2(a0)	; clear plane 1
	and.w	d4,4(a0)	; clear plane 2
	and.w	d4,6(a0)	; clear plane 3
	and.w	d4,8(a0)	; clear plane 4
	or.w	d3,6(a0)	; set plane 3 (bit 3)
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
	endc

	section	data
	ifd	RENDER_MODE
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
tile1_cmd:	ds.w	3		; x, y, tile_idx (1-tile command list)
tile1_end:	ds.w	1		; terminator ($7FFF, set at init)
proj_data:	ds.b	PROJ_MAX*PROJ_ENTRY	; x.w, y.w, active.w per slot
fire_cool:	ds.w	1
enemy_data:	ds.b	ENEMY_MAX*ENEMY_ENTRY	; x.w, y.w, active.w per slot
enemy_tick:	ds.w	1
enemy_seed:	ds.w	1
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
