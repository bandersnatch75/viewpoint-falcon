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
	movel	a5,sp@-
	jsr	_c_main
	clrw	sp@-
	trap	#1
