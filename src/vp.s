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
PL_V0		equ	1280		; player start v (u = 0), measured in MAME
PL_V_MIN	equ	$80		; player v range ($98D2)
PL_V_MAX	equ	$1180
PL_LIMIT_STEP	equ	$40		; floor side limits: at most $40 per frame
PL_BOX_X0	equ	$300		; camera box ($9AB0): x16 = u+v
PL_BOX_X1	equ	$1100
PL_BOX_Y0	equ	(VP_SCREEN_Y0+12-PLAY_H)*16	; y8 = (v-u)/2; orig -$100, raised
PL_BOX_Y1	equ	$900		; so the ship stays above the HUD band
ESHOT_MAX	equ	32		; enemy shot slots (orig pool a6+$4CFE, 32 x $40)
PROJ_ENTRY	equ	6		; x.w y.w (anchor), state.w (0 free, -1 flying, n impact)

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
KT_SHIFT	equ	6		; 64 bytes per kind
KIND_GROUND	equ	1
KIND_SCENERY	equ	2
NG_RATE		equ	59185		; original frames per 1000 s (59.185 Hz)
CAMERA_DV	equ	8		; camera moves +8 v units per original frame
HIT_MARGIN	equ	4		; shot centre may miss the sprite box by this much
WAVE_ENTRY	equ	16		; tick.w u.w v.w kind.w param.w flags.w angle.w pad.w (VP_WAVES)
WF_MIRROR	equ	0		; wave flag: record u bit 2 (mirrored on the player side)
REC_A		equ	1		; record conditions: a6+$A (difficulty), a6+$3 (MAME)
REC_3		equ	1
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
FLOOR_LINE	equ	52*16		; ring line: 32 groups + 20 repeated (copies stay contiguous)
FLOOR_SHIFT	equ	FLOOR_LINE*256	; one pre-shifted ring buffer (256 lines)
FLOOR_TILE	equ	16*VP_NPLANES*2	; bytes per floor tile (planes only)
FLOOR_BUDGET	equ	3		; floor cells built per tick while scrolling
PLAY_H		equ	184		; lines 0-183: game; 184-199: opaque HUD band
HUD_Y		equ	189

	include	"pathvm.i"		; original object scripts (enemy slots: E_*)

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

	ifd	RENDER_MODE
	move.w	#3,-(sp)		; 16 pre-shifted floor ring buffers
	move.l	#FLOOR_SHIFT*16,-(sp)
	move.w	#$44,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	beq	.memory
	move.l	d0,floor_buf
	endc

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
	move.w	#PL_V0,pl_v		; player start (measured in MAME)
	clr.w	pl_u
	move.l	buffer,d0
	add.l	#VP_FLOOR_MAP,d0
	move.l	d0,floor_map_ptr
	move.l	buffer,d0
	add.l	#VP_FLOOR_TILES,d0
	move.l	d0,floor_tiles_ptr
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
.plfr:	bsr	player_frame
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
.nolat:	bsr	floor_view
	move.l	d3,cam_fy16
	move.l	d2,cam_fx16
	bsr	floor_update
	move.l	(sp)+,d0		; (d0: controls, still needed by the fire button)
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

	; Run the objects once per original frame: each first part, then its parts
	; (composites, state 3 $D3B4: parts kept at an offset from the first part)
	lea	enemy_data,a0
	moveq	#ENEMY_MAX-1,d1
.emov:	tst.w	E_ACT(a0)
	beq	.enxt
	tst.l	E_PARENT(a0)
	bne	.enxt
	move.w	d5,d3
	bra.s	.ein
.estp:	bsr	vm_frame
	tst.l	E_CHILD(a0)
	beq.s	.ein
	bsr	run_parts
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
	lea	enemy_data,a0		; end of table: wait for the end of the boss
	moveq	#ENEMY_MAX-1,d1
.wboss:	tst.w	E_ACT(a0)
	beq.s	.wbn
	cmp.w	#VP_BOSS_KIND,E_KIND(a0)
	bne.s	.wbn
	move.w	#VP_WAVE_LAST,stage_tick
	bra	.wdone
.wbn:	lea	ENEMY_ENTRY(a0),a0
	dbra	d1,.wboss
	move.w	stage_tick,d2		; then loop the stage after a pause
	cmp.w	#VP_WAVE_LAST+WAVE_PAUSE,d2
	blo	.wdone
	bsr	stage_start
	bra	.wend
.wlive:	cmp.w	stage_tick,d2
	bhi	.wdone
	bsr	spawn_wave
	lea	WAVE_ENTRY(a1),a1
	bra	.wnext
.wdone:	move.l	a1,wave_ptr
	addq.w	#1,stage_tick
.wend:

	; --- Projectile-enemy collision ---
	; shots hit air and ground enemies (box from the anchor, widened by HIT_MARGIN)
	lea	proj_data,a0
	moveq	#PROJ_MAX-1,d1
.pcol:	cmp.w	#-1,4(a0)
	bne	.pcnx
	lea	enemy_data,a1
	moveq	#ENEMY_MAX-1,d0
.ecol:	tst.w	E_ACT(a1)
	beq	.ecnx
	move.w	E_KIND(a1),d4
	lsl.w	#KT_SHIFT,d4
	lea	kind_table,a2
	add.w	d4,a2
	cmp.w	#KIND_SCENERY,KT_CLASS(a2)
	beq	.ecnx
	move.w	(a0),d2			; shot x - (anchor x + box x) + margin
	sub.w	E_X(a1),d2
	sub.w	KT_BX(a2),d2
	add.w	#HIT_MARGIN,d2
	move.w	KT_BW(a2),d4
	add.w	#HIT_MARGIN*2,d4
	cmp.w	d4,d2
	bhs.s	.ecnx			; unsigned: outside on either side
	move.w	2(a0),d2
	sub.w	E_Y(a1),d2
	sub.w	KT_BY(a2),d2
	add.w	#HIT_MARGIN,d2
	move.w	KT_BH(a2),d4
	add.w	#HIT_MARGIN*2,d4
	cmp.w	d4,d2
	bhs.s	.ecnx
	; hit: the shot plays its impact; the enemy loses a hit point
	move.w	#1,4(a0)
	tst.w	E_HP(a1)		; 0: not destroyed by shots
	beq.s	.pcnx
	subq.w	#1,E_HP(a1)
	bne.s	.pcnx
	bsr	destroy_part		; destroyed: explosion, score + extra life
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

	; --- Player-enemy collision (air enemies only) ---
	tst.w	invuln
	bne	.dinv
	lea	enemy_data,a0
	moveq	#ENEMY_MAX-1,d1
.pecl:	tst.w	E_ACT(a0)
	beq.s	.penx
	move.w	E_KIND(a0),d4
	lsl.w	#KT_SHIFT,d4
	lea	kind_table,a2
	add.w	d4,a2
	tst.w	KT_CLASS(a2)
	bne.s	.penx
	; enemy box overlaps the ship box [p+4, p+28)
	move.w	E_X(a0),d2		; box left - (p+4) + width
	add.w	KT_BX(a2),d2
	sub.w	player_x,d2
	subq.w	#4,d2
	move.w	KT_BW(a2),d4
	add.w	d4,d2
	add.w	#24,d4			; overlap when 0 <= d2 < width + 24
	cmp.w	d4,d2
	bhs.s	.penx
	move.w	E_Y(a0),d2
	add.w	KT_BY(a2),d2
	sub.w	player_y,d2
	subq.w	#4,d2
	move.w	KT_BH(a2),d4
	add.w	d4,d2
	add.w	#24,d4
	cmp.w	d4,d2
	bhs.s	.penx
	move.l	a0,a1
	cmp.w	#1,E_HP(a0)		; small enemies are destroyed by the contact
	bne.s	.pebig
	bsr	destroy_part
.pebig:
	ifd	INVULN
	bra.s	.nogo
	endc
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
	; Pass 1: the floor, copied from the pre-shifted ring buffers (covers the
	; whole play area: no clear needed)
	bsr	draw_floor

	move.l	buffer,a5		; tile bank for the sprite passes
	add.l	#VP_BANK,a5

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

	; Pass 4: draw enemies, ground and scenery first, then air enemies on top
	moveq	#1,d5			; d5: 1 = ground pass, 0 = air pass
.edpass:
	lea	enemy_data,a4
	moveq	#ENEMY_MAX-1,d6
.edr:	tst.w	E_ACT(a4)
	beq.s	.eskp
	moveq	#0,d2
	move.b	E_FRAME(a4),d2
	cmp.b	#$FF,d2
	beq.s	.eskp
	move.w	E_KIND(a4),d0
	lsl.w	#KT_SHIFT,d0
	lea	kind_table,a2
	add.w	d0,a2
	tst.w	KT_CLASS(a2)
	sne	d0
	and.w	#1,d0
	cmp.w	d5,d0
	bne.s	.eskp
	move.w	E_X(a4),render_ox
	move.w	E_Y(a4),render_oy
	move.l	KT_SET(a2),a3
	add.l	buffer,a3
	move.w	d5,-(sp)
	bsr	draw_set
	move.w	(sp)+,d5
.eskp:	lea	ENEMY_ENTRY(a4),a4
	dbra	d6,.edr
	dbra	d5,.edpass

	; Pass 4b: enemy shots, over the enemies
	lea	eshot_data,a4
	moveq	#ESHOT_MAX-1,d6
.sdr:	tst.w	E_ACT(a4)
	beq.s	.sskp
	moveq	#0,d2
	move.b	E_FRAME(a4),d2
	cmp.b	#$FF,d2
	beq.s	.sskp
	move.w	E_X(a4),render_ox
	move.w	E_Y(a4),render_oy
	move.l	buffer,a3
	add.l	#VP_ESHOT,a3
	bsr	draw_set
.sskp:	lea	ENEMY_ENTRY(a4),a4
	dbra	d6,.sdr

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

	; Pass 6: HUD band, opaque in its own colours (no sprite reaches it)
	move.l	a6,a0
	add.l	#PLAY_H*LINE_BYTES,a0
	movem.l	hud_bg_group,d1-d4
	move.w	#(SCR_H-PLAY_H)*LINE_BYTES/16-1,d0
.hbg:	movem.l	d1-d4,(a0)
	lea	16(a0),a0
	dbra	d0,.hbg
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
	cmp.w	#PLAY_H,d1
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
	cmp.w	#PLAY_H,d2
	ble.s	.yb
	move.w	#PLAY_H,d7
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
; draw_proj: 4x4 block in the HUD colour at d0=x, d1=y on screen a6.
; AND+OR on every plane forces the exact colour regardless of the background.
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
.row:	bsr.s	hud_pixels
	lea	LINE_BYTES(a0),a0
	dbra	d2,.row
.rts:	rts

; hud_pixels: write the pixels d3 (inverse mask d4) of the plane group a0 in
; the HUD colour, on every plane.  Preserves all registers.
hud_pixels:
	movem.l	d6-d7/a0,-(sp)
	move.w	#VP_HUD_COLOR,d7
	moveq	#VP_NPLANES-1,d6
.pl:	and.w	d4,(a0)
	lsr.w	#1,d7
	bcc.s	.pn
	or.w	d3,(a0)
.pn:	addq.l	#2,a0
	dbra	d6,.pl
	movem.l	(sp)+,d6-d7/a0
	rts

; --------------------------------------------------------------------------
; draw_digit: draw digit d0 (0-9) at d1=x, d2=y in the HUD colour on screen a6.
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
	movem.w	d3-d4,-(sp)		; shift and row counter
	move.w	d0,d3
	move.w	d0,d4
	not.w	d4
	bsr	hud_pixels
	movem.w	(sp)+,d3-d4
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

; stage_start: rewind the stage wave table and the camera, rebuild the floor
stage_start:
	lea	form_flags,a0
	moveq	#256/4-1,d0
.cff:	clr.l	(a0)+
	dbra	d0,.cff
	lea	enemy_data,a0		; no object left
	move.w	#ENEMY_MAX*ENEMY_ENTRY/2-1,d0
.cle:	clr.w	(a0)+
	dbra	d0,.cle
	lea	eshot_data,a0
	move.w	#ESHOT_MAX*ENEMY_ENTRY/2-1,d0
.clr:	clr.w	(a0)+
	dbra	d0,.clr
	move.l	buffer,a0
	add.l	#VP_WAVES,a0
	move.l	a0,wave_ptr
	clr.w	stage_tick
	move.l	#VP_SCROLL_START*16,cam16
	clr.w	ce8
	clr.w	lat16
	clr.w	lat_tick
	bsr	floor_view
	move.l	d3,cam_fy16
	move.l	d2,cam_fx16
	bra	floor_init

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
	move.l	d0,d2
	asr.l	#4,d0
	asr.l	#1,d3
	neg.l	d3
	add.l	#VP_FLOOR_Y0*16,d3
	move.l	d3,d1
	asr.l	#4,d1
	rts

; floor_mapcol: d3.w = column of the floor map for image column d3.w (the end
; of the area loops)
floor_mapcol:
	cmp.w	#VP_FLOOR_COLS,d3
	blo.s	.ok
	sub.w	#VP_FLOOR_LOOP,d3
	and.w	#VP_FLOOR_LOOPW-1,d3	; (loop width: a power of two)
	add.w	#VP_FLOOR_LOOP,d3
.ok:	rts

; floor_cell: build cell (column d0.w, row d1.w) in the 16 shifted buffers,
; from the floor tiles of columns d0 and d0+1.  Preserves all registers.
floor_cell:
	movem.l	d0-d7/a0-a6,-(sp)
	move.w	d1,d2			; map row * 2
	and.w	#VP_FLOOR_ROWS-1,d2
	add.w	d2,d2
	move.l	floor_map_ptr,a5
	move.l	floor_tiles_ptr,a6
	move.w	d0,d3			; tile of column c
	bsr.s	floor_mapcol
	mulu.w	#VP_FLOOR_ROWS*2,d3
	lea	(a5,d3.l),a1
	moveq	#0,d4
	move.w	(a1,d2.w),d4
	mulu.w	#FLOOR_TILE,d4
	lea	(a6,d4.l),a1
	move.w	d0,d3			; tile of column c+1
	addq.w	#1,d3
	bsr.s	floor_mapcol
	mulu.w	#VP_FLOOR_ROWS*2,d3
	lea	(a5,d3.l),a2
	moveq	#0,d4
	move.w	(a2,d2.w),d4
	mulu.w	#FLOOR_TILE,d4
	lea	(a6,d4.l),a2
	move.w	d0,d3			; ring group of column c
	and.w	#31,d3
	move.w	d3,d7			; d7: repeated at +32 groups when < 20
	lsl.w	#4,d3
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
	rept	16
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	move.w	d1,32*16(a0)
	add.l	d0,d0
	add.l	a3,a0
	endr
	bra	.pln
.single:
	rept	16
	move.l	d0,d1
	swap	d1
	move.w	d1,(a0)
	add.l	d0,d0
	add.l	a3,a0
	endr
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
floor_init:
	movem.l	d0-d7,-(sp)
	bsr	floor_view
	asr.l	#4,d0
	asr.l	#4,d1
	move.w	d0,fl_clo
	move.w	d0,d6
	add.w	#20,d6
	move.w	d6,fl_chi
	subq.w	#1,d1
	move.w	d1,fl_rlo
	add.w	#13,d1
	move.w	d1,fl_rhi
	clr.w	fl_job
	move.w	d0,d4			; d4: column, d5: row
.col:	move.w	fl_rlo,d5
	moveq	#13,d7
.r:	move.w	d4,d0
	move.w	d5,d1
	bsr	floor_cell
	addq.w	#1,d5
	dbra	d7,.r
	addq.w	#1,d4
	cmp.w	d6,d4
	ble.s	.col
	movem.l	(sp)+,d0-d7
	rts

; floor_update: build up to FLOOR_BUDGET cells of the next column (right or
; left) or row (top or bottom) the view needs.
floor_update:
	movem.l	d0-d7,-(sp)
	bsr	floor_view
	asr.l	#4,d0
	asr.l	#4,d1
	move.w	d0,d4			; d4..d5: columns needed, d6..d7: rows
	move.w	d0,d5
	add.w	#20,d5
	move.w	d1,d6
	subq.w	#1,d6
	move.w	d1,d7
	add.w	#12,d7
	moveq	#FLOOR_BUDGET-1,d3
.cell:	tst.w	fl_job
	bne	.run
	cmp.w	fl_chi,d5		; column on the right?
	ble.s	.left
	bsr	.rows_fit
	move.w	fl_chi,d0
	addq.w	#1,d0
	move.w	d0,fl_chi
	sub.w	#31,d0
	cmp.w	fl_clo,d0
	ble.s	.cjob
	move.w	d0,fl_clo
	bra.s	.cjob
.left:	cmp.w	fl_clo,d4		; column on the left?
	bge.s	.top
	bsr	.rows_fit
	move.w	fl_clo,d0
	subq.w	#1,d0
	move.w	d0,fl_clo
	add.w	#31,d0
	cmp.w	fl_chi,d0
	bge.s	.cjobl
	move.w	d0,fl_chi
.cjobl:	move.w	fl_clo,fl_jc
	bra.s	.cj2
.cjob:	move.w	fl_chi,fl_jc		; column job: rows rlo..rhi
.cj2:	move.w	fl_rlo,fl_jr
	move.w	fl_rhi,fl_jend
	move.w	#1,fl_job
	bra	.run
.top:	cmp.w	fl_rlo,d6		; row at the top?
	bge.s	.bottom
	bsr	.cols_fit
	move.w	fl_rlo,d0
	subq.w	#1,d0
	move.w	d0,fl_rlo
	move.w	d0,fl_jr
	add.w	#15,d0
	cmp.w	fl_rhi,d0
	bge.s	.rjob
	move.w	d0,fl_rhi
	bra.s	.rjob
.bottom:	cmp.w	fl_rhi,d7		; row at the bottom?
	ble	.done
	bsr	.cols_fit
	move.w	fl_rhi,d0
	addq.w	#1,d0
	move.w	d0,fl_rhi
	move.w	d0,fl_jr
	sub.w	#15,d0
	cmp.w	fl_rlo,d0
	ble.s	.rjob
	move.w	d0,fl_rlo
.rjob:	move.w	fl_clo,fl_jc		; row job: columns clo..chi
	move.w	fl_chi,fl_jend
	move.w	#2,fl_job
.run:	move.w	fl_jc,d0
	move.w	fl_jr,d1
	bsr	floor_cell
	cmp.w	#1,fl_job
	bne.s	.rj
	move.w	fl_jr,d0		; column job: next row
	cmp.w	fl_jend,d0
	bge.s	.jdone
	addq.w	#1,fl_jr
	bra.s	.next
.rj:	move.w	fl_jc,d0		; row job: next column
	cmp.w	fl_jend,d0
	bge.s	.jdone
	addq.w	#1,fl_jc
	bra.s	.next
.jdone:	clr.w	fl_job
.next:	dbra	d3,.cell
.done:	movem.l	(sp)+,d0-d7
	rts
; keep only the rows (columns) the view needs before a column (row) job
.rows_fit:
	cmp.w	fl_rlo,d6
	ble.s	.rf1
	move.w	d6,fl_rlo
.rf1:	cmp.w	fl_rhi,d7
	bge.s	.rf2
	move.w	d7,fl_rhi
.rf2:	rts
.cols_fit:
	cmp.w	fl_clo,d4
	ble.s	.cf1
	move.w	d4,fl_clo
.cf1:	cmp.w	fl_chi,d5
	bge.s	.cf2
	move.w	d5,fl_chi
.cf2:	rts

; draw_floor: copy the play area from the buffer of the current shift to the
; screen a6.  Preserves all registers.
draw_floor:
	movem.l	d0-d7/a0-a6,-(sp)
	bsr	floor_view
	move.w	d0,d2			; buffer of the fine shift: s * FLOOR_SHIFT
	and.w	#15,d2
	mulu.w	#FLOOR_SHIFT/$4000,d2
	lsl.l	#8,d2
	lsl.l	#6,d2
	move.l	floor_buf,a2
	add.l	d2,a2
	asr.l	#4,d0			; first ring group
	and.w	#31,d0
	lsl.w	#4,d0
	add.w	d0,a2
	move.l	a6,a1
	move.w	d1,d6			; ring line of screen line 0
	move.w	#PLAY_H-1,d7
.line:	move.w	d6,d0
	and.w	#255,d0
	mulu.w	#FLOOR_LINE,d0
	lea	(a2,d0.l),a0
	rept	8
	movem.l	(a0)+,d0-d5/a3-a6
	movem.l	d0-d5/a3-a6,(a1)
	lea	40(a1),a1
	endr
	addq.w	#1,d6
	dbra	d7,.line
	movem.l	(sp)+,d0-d7/a0-a6
	rts

; spawn_wave: spawn the wave entry a1 ($E000 + $E10C, then the parts of a
; composite, $E49E).  Preserves all registers.
spawn_wave:
	movem.l	d0-d5,-(sp)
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
	movem.l	(sp)+,d0-d5
	rts

; spawn_kind: spawn the object of first part d0.w (kind): record param d1.w,
; u d2.w, v d3.w (camera-relative), heading d4.w, mirror bits d5.b, then the
; other parts of a composite ($E49E).  Preserves all registers.
spawn_kind:
	movem.l	d0-d7/a0-a4,-(sp)
	bsr	free_slot
	beq	.out			; no free slot: this spawn is lost
	bsr	part_init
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
	add.w	KT_OFFU(a2),d2
	move.w	E_V(a3),d3
	add.w	KT_OFFV(a2),d3
	bsr	part_init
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
	lsl.w	#KT_SHIFT,d0
	lea	kind_table,a2
	add.w	d0,a2
	move.w	KT_HP(a2),E_HP(a0)
	move.w	d2,E_U(a0)
	move.w	d3,E_V(a0)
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
; its new offset.  Preserves all registers.
run_parts:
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

; kill_chain: remove the first part a0 and its parts.  Preserves all registers.
kill_chain:
	movem.l	d0/a0,-(sp)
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
; parts with it, a part leaves the chain.  Preserves all registers.
destroy_part:
	movem.l	d0/a0-a2,-(sp)
	move.l	E_PARENT(a1),d0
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
.done:	movem.l	(sp)+,d0-d5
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
	move.w	d0,d7
	and.w	#$FF,d7
	move.w	d7,sh_cnt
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
	move.w	#-1000,E_X(a1)
	move.w	#1,E_ACT(a1)
	move.w	sh_step,d0
	add.w	d0,sh_ang
	subq.w	#1,sh_cnt
	bgt	.one
.out:	movem.l	(sp)+,d4-d7/a1-a4
	rts
	endc

; eshot_frame ($ED36): one original frame of the enemy shot a0: acceleration,
; motion (no camera motion along v: shots keep their screen course), floor side
; limits and screen limits, player hit ($BB46/$BD02), animation ($5AC0).
; Preserves all registers.
eshot_frame:
	movem.l	d0-d7/a1-a4,-(sp)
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
	tst.w	invuln			; player hit: boxes of the player and the shot
	bne.s	.anim
	tst.w	quit
	bne.s	.anim
	move.w	vm_pu,d2
	sub.w	d1,d2
	bmi.s	.un
	cmp.w	#VP_HIT_U,d2
	bge.s	.anim
	bra.s	.uv
.un:	cmp.w	#VP_HIT_UN,d2
	ble.s	.anim
.uv:	move.w	vm_pv,d2
	sub.w	d0,d2
	bpl.s	.vp
	neg.w	d2
.vp:	cmp.w	#VP_HIT_V,d2
	bge.s	.anim
	bsr	player_hit
	bra.s	.kill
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

; player_hit: the ship is destroyed (explosion), a life is lost.  Preserves all
; registers.
player_hit:
	movem.l	d0-d2/a2,-(sp)
	move.w	player_x,d0
	add.w	#VP_SHIP_AX,d0
	move.w	player_y,d1
	add.w	#VP_SHIP_AY,d1
	bsr	spawn_expl
	ifd	INVULN
	bra.s	.live
	endc
	subq.w	#1,lives
	bne.s	.live
	move.w	#1,quit
	bra.s	.out
.live:	move.w	#INVULN_TIME,invuln
.out:	movem.l	(sp)+,d0-d2/a2
	rts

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
.case:	lea	form_flags,a0
	moveq	#256/4-1,d0
.cff:	clr.l	(a0)+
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
expl_enemy:
	movem.l	d0-d2/a2,-(sp)
	move.w	E_X(a1),d0
	move.w	E_Y(a1),d1
	bsr	spawn_expl
	movem.l	(sp)+,d0-d2/a2
	rts
	endc

	section	data
	ifd	RENDER_MODE
	include	"vpkinds.i"
; one 16-pixel group of the HUD background colour on the 8 planes
hud_bg_group:	dc.w	-(VP_HUD_BG&1),-((VP_HUD_BG>>1)&1),-((VP_HUD_BG>>2)&1)
		dc.w	-((VP_HUD_BG>>3)&1),-((VP_HUD_BG>>4)&1),-((VP_HUD_BG>>5)&1)
		dc.w	-((VP_HUD_BG>>6)&1),-((VP_HUD_BG>>7)&1)
	ifd	STICKTEST
; tick limit.w, stick bits.w (up 1, down 2, left 4, right 8) until it
stick_script:	dc.w	0,0,300,0,450,8,750,4,900,8,1000,1,1100,2,1200,9,1300,6,$7FFF,0
	endc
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
cam16:		ds.l	1		; camera: scroll position in 1/16 px
cam_fy16:	ds.l	1		; floor image row on line 0, 1/16 px (not wrapped)
floor_buf:	ds.l	1		; 16 pre-shifted floor ring buffers
floor_map_ptr:	ds.l	1
floor_tiles_ptr:	ds.l	1
fl_clo:		ds.w	1		; built cells: columns clo..chi, rows rlo..rhi
fl_chi:		ds.w	1
fl_rlo:		ds.w	1
fl_rhi:		ds.w	1
fl_job:		ds.w	1		; 0 none, 1 column, 2 row being built
fl_jc:		ds.w	1
fl_jr:		ds.w	1
fl_jend:	ds.w	1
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
proj_data:	ds.b	PROJ_MAX*PROJ_ENTRY	; x.w, y.w, active.w per slot
fire_cool:	ds.w	1
enemy_data:	ds.b	ENEMY_MAX*ENEMY_ENTRY	; see E_* (pathvm.i)
vm_rombias:	ds.l	1		; buffer + VP_ROM - VP_ROM_BASE: ROM address -> copy
vm_trig:	ds.l	1		; buffer + VP_TRIG
vm_pv:		ds.w	1		; player v, u (path tests)
vm_pu:		ds.w	1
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
