-- The attract's demos in MAME, per original frame (demo_mame.txt, for demo_compare.py):
-- mame viewpoin -rompath emu/mame/roms -video none -sound none -nothrottle -skip_gameinfo
--   -keyboardprovider none -mouseprovider none -joystickprovider none -lightgunprovider none
--   -autoboot_script tools-py/demo_mame.lua   (12000 frames: the three demos, ~10 s)
local cpu=manager.machine.devices[":maincpu"]; local m=cpu.spaces["program"]
local f=io.open("demo_mame.txt","w")
local A=0x108000; local n=0; local last=-1
local function s16(a) local v=m:read_u16(a); if v>32767 then v=v-65536 end; return v end
sub=emu.add_machine_frame_notifier(function()
 n=n+1
 if m:read_u8(A+0x1c)~=0 and m:read_u16(A+0x16)>0 then
  local c=m:read_u16(A+0x16); local p=A+0xd3c
  f:write(string.format("F %d %d %d inp %02x v %d u %d st %x inv %d lives %d cam %d lat %d ce8 %d score %08x\n",n,m:read_u16(0x100092),c,m:read_u8(0x107810),s16(p+0x16),s16(p+0x18),m:read_u16(p+0x3c),m:read_u8(p+0x4c),m:read_u16(p+0x5c),m:read_u16(A+0xa1a),s16(A+0xa1c),s16(A+0xce8),m:read_u32(0x1000a0)))
 end
 if n>12000 then f:close(); manager.machine:exit() end
end)
