| crt0.s - start of INSTALL.PRG: the memory given back, a stack, c_main (gas syntax)
	.text
	.globl	__start
__start:
	movel	sp@(4),a5		| basepage
	movel	a5@(12),d0		| text + data + bss
	addl	a5@(20),d0
	addl	a5@(28),d0
	addl	#256+65536,d0		| + basepage + stack
	movel	a5,d1
	addl	d0,d1
	andl	#-4,d1
	movel	d1,sp
	movel	d0,sp@-			| Mshrink
	movel	a5,sp@-
	clrw	sp@-
	movew	#0x4a,sp@-
	trap	#1
	lea	sp@(12),sp
| The machine (as atari-port-kit's machcheck.i, 68000 code: the C is built for the 68030, and an
| ST / STE would crash in it): cookie _MCH, high word 2 (TT) or 3 (Falcon); otherwise (no
| cookie jar: an ST) a TOS message, a key, back to the desktop.
	clrl	sp@-			| Super(0)
	movew	#0x20,sp@-
	trap	#1
	addql	#6,sp
	movel	d0,d7
	moveq	#0,d3			| _MCH high word (0: ST)
	movel	0x5a0:w,d0		| cookie jar
	beqs	2f
	movel	d0,a0
1:	movel	a0@+,d0
	beqs	2f
	cmpl	#0x5F4D4348,d0		| _MCH
	bnes	3f
	movew	a0@,d3
3:	addql	#4,a0
	bras	1b
2:	movel	d7,sp@-			| back to user mode (before any TOS text: TOS 1.62)
	movew	#0x20,sp@-
	trap	#1
	addql	#6,sp
	cmpw	#2,d3
	beqs	4f
	cmpw	#3,d3
	beqs	4f
	pea	mach_msg		| Cconws
	movew	#9,sp@-
	trap	#1
	addql	#6,sp
	movew	#8,sp@-			| Cnecin
	trap	#1
	addql	#2,sp
	clrw	sp@-			| Pterm0
	trap	#1
4:	movel	a5,sp@-
	jsr	_c_main
	clrw	sp@-
	trap	#1

	.data
mach_msg:
	.ascii	"\033E\033f\r\nThe Viewpoint converter needs an Atari\r\n"
	.ascii	"Falcon030 or a TT030.\r\n\r\nPress a key to return to the desktop.\r\n\0"
	.even
