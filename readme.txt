==============================================================================
              Viewpoint - Atari Falcon030 port
                               version 0.1
==============================================================================

A personal, non-distributed port of Viewpoint ({{ORIGINAL_MACHINE}}, {{PUBLISHER}},
{{YEAR}}) to the Atari Falcon030. Developed and tested under the Hatari
emulator.


------------------------------------------------------------------------------
1. THE GAME
------------------------------------------------------------------------------


------------------------------------------------------------------------------
2. REQUIREMENTS
------------------------------------------------------------------------------

  - Atari Falcon030 (16 MHz), RGB monitor / TV (PAL 50 Hz) or VGA monitor;
  - memory: ;
  - also runs on: Atari TT030, Falcon with an accelerator card (CT60).

Installation: copy VP.PRG and the .DAT files into the same folder, then
run VP.PRG from the desktop.


------------------------------------------------------------------------------
3. CONTROLS
------------------------------------------------------------------------------

  Esc                 quit


------------------------------------------------------------------------------
4. FEATURES OF THE PORT
------------------------------------------------------------------------------

  - Game logic at a fixed 50 Hz, like the original: speeds, timers and
    animations kept as they are, whatever the number of frames displayed.
  - RGB / TV and VGA monitors, TT030 and fast RAM detected at startup.
  - Clean return to the desktop.


------------------------------------------------------------------------------
5. CREDITS
------------------------------------------------------------------------------

Viewpoint ({{ORIGINAL_MACHINE}}, {{YEAR}})
  Publisher ............. {{PUBLISHER}}
  (developer, programming, graphics, music, cover art)

All graphics, music, sounds, texts and game design are those of the
original and belong to their authors and rights holders. This port is a
personal learning project, non-commercial and not distributed.

Third-party code the port directly relies on
  - (original code run or transcribed, players, decompressors...)

Tools used (not included in the program)
  - vasm and vlink (Volker Barthelmann, Frank Wille): 68030 assembler;
  - a56 (Quinn Jensen): DSP56001 assembler;
  - Hatari: Atari emulator; EmuTOS: free TOS;
  - Python, NumPy, Pillow, Capstone.
