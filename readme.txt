==============================================================================
                    VIEWPOINT - Atari Falcon030 port
                             version {{VERSION}}
==============================================================================

An unofficial, non-commercial port of Viewpoint (Neo Geo, Sammy / Aicom,
1992) to the Atari Falcon030: the game logic, the 68030 renderer and the
sound are rewritten for the Falcon; the objects run the original's scripts.

BRING YOUR OWN ROM: the programs contain nothing of the original game. Its
graphics, scripts and sounds are read in your own MAME ROM set, once, by a
converter run on the Falcon, or on a PC or a Mac (see 3). Developed and tested
under the Hatari emulator.


------------------------------------------------------------------------------
1. THE GAME
------------------------------------------------------------------------------

An isometric shoot'em up in six stages. The whole of the original game: the
Sammy intro, the title screens, the launch, the six stages and their bosses, the bombs, the
options and the shield, the continues, the ending, the ranking and the name
entry, the music and the sounds, the demos of the attract mode.
The ranking is not kept when the machine is switched off.


------------------------------------------------------------------------------
2. REQUIREMENTS
------------------------------------------------------------------------------

  - Atari Falcon030, 14 MB of ST-RAM, RGB monitor / TV (PAL 50 Hz) or VGA
    monitor; free on the hard disk or memory card: 20 MB on a stock Falcon,
    27 MB with an accelerator card (14 MB when the conversion is made on a
    PC or a Mac); the game needs about 12.4 MB of free memory: without an
    accelerator card, keep the AUTO programs and accessories few (if too
    little is free, the game plays without sound and says so when you quit);
  - your own MAME ROM set "viewpoin" (viewpoin.zip, not included).


------------------------------------------------------------------------------
3. INSTALLATION
------------------------------------------------------------------------------

On the Falcon (about 4 minutes):

  1. copy the folder VIEWPT to the Falcon, and your viewpoin.zip into it;
  2. run VP.PRG. The first time, the game starts the converter (INSTALL.PRG):
     press Return; it checks the ROMs, makes the folder DATA, then the game
     starts. It shows its steps, the first one takes about a minute.

  After that VP.PRG starts the game at once; viewpoin.zip is not needed any
  more. The files of the set also do, without the zip: next to VP.PRG or in a
  folder VIEWPOIN.

Or on a PC, a Mac or Linux (a few seconds; the files are compressed):

  1. put viewpoin.zip into the folder PC and run the converter there
     (vpconv.exe, vpconv-mac or vpconv-linux). A Mac may ask to allow a
     program that was downloaded: right click, Open;
  2. copy the folder VIEWPT to the Falcon, and the folder DATA that was made
     into it;
  3. run VP.PRG.

     From a terminal: vpconv-mac my/viewpoin.zip my/DATA

The ROM set is the parent set "viewpoin" of MAME; the files are recognised by
their size and CRC32, whatever their names:

  051-p1.p1  1048576  17aa899d        051-v2.v1  2097152  019978b6
  051-s1.s1   131072  9fea5758        051-v4.v2  2097152  5758f38c
  051-m1.m1   131072  8e69f29a        051-c1.c1  2097152  d624c132
                                      051-c2.c2  2097152  40d69f1e

The data files go with their version of VP.PRG: with a new version, VP.PRG
starts the converter again if it must (keep viewpoin.zip for that).

  VP.PRG         the only program to run: it shows the machine found, then
                 starts the game made for the
                 machine, VP4.PRG on a stock Falcon, VP6.PRG with an
                 accelerator card (a 68040 or 68060, fast RAM) or on a TT
  VP4.PRG        the game in 16 colours (4 planes): fast enough for a stock
                 Falcon; its data files in DATA\P4
  VP6.PRG        the game in 64 colours (6 planes), with the original's big
                 explosions, craters and ruins; its data files in DATA
  INSTALL.PRG    the converter, started by the game when needed: it makes the
                 data files of that game only (run alone: those of the game
                 VP.PRG starts on this machine)
  DATA           the data files (the sounds: both games)

VP6.PRG on an RGB monitor or a TV: 50 Hz, or 60 Hz for a smoother scrolling
(a monitor that accepts it): press 5 or 6 on the screen of the machine; the
choice is kept (VP.CFG). It needs a fast machine. VGA is always at 60 Hz.
With EmuTOS, RGB may stay at 50 Hz. A desktop in NTSC (60 Hz) stays at 60 Hz
unless 5 is chosen; the game keeps its usual speed (VP4.PRG: 50 Hz inside).

Either game can also be run by itself: VP6.PRG on a stock Falcon is the
whole picture, slower.


------------------------------------------------------------------------------
4. CONTROLS
------------------------------------------------------------------------------

  Joystick, arrows, joypad (port A)   move
  Fire, Space, joypad A               fire (hold: charged shot)
  Alt, left Shift, joypad B           bomb
  5                                   insert a coin
  1, Return, joypad Option            start, continue
  Esc                                 quit


------------------------------------------------------------------------------
5. FEATURES OF THE PORT
------------------------------------------------------------------------------

  - The rules, the speeds and the scripts of the original, at its own rate
    (59 frames a second), whatever the number of images displayed; at 60 Hz
    (a 68060 in VGA, or 60 Hz chosen in RGB), one frame per image: 1.4 %
    faster, and no jerk.
  - Original music and sounds: the sound driver on the 68030, the YM2610
    played by the DSP56001.
  - VP6.PRG: 320x240 in 64 colours chosen for each stage, the whole picture
    of the original (224 lines) with the score below; VP4.PRG (the stock
    Falcon's): 320x200 in 16, 15 per stage, the score band in its own.
  - RGB / TV and VGA monitors; clean return to the desktop.


------------------------------------------------------------------------------
6. CREDITS
------------------------------------------------------------------------------

Viewpoint (Neo Geo, 1992): Sammy, Aicom. All graphics, music, sounds, texts
and game design belong to their authors and rights holders. This port is a
personal, non-commercial project, not affiliated with them.

Return to the desktop (its screen mode given back exactly on exit): the order
and the waits of the Videl save / restore of Miro Kropacek's (mikrosk) ScummVM
Atari backend (backends/graphics/atari/atari-graphics-asm.S, 2023,
https://github.com/mikrosk/scummvm), itself after FreeMiNT; our own code.

Tools used (not included in the program)
  - vasm (Volker Barthelmann, Frank Wille): 68030 assembler;
  - gcc for m68k-atari-mint (Thorsten Otto): INSTALL.PRG;
  - a56 (Quinn Jensen): DSP56001 assembler;
  - Hatari: Atari emulator; EmuTOS: free TOS; MAME: the original, measured;
  - Python, NumPy, Pillow, Capstone.
