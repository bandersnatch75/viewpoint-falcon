#!/bin/bash
# The release archive ("bring your own ROM"): build/release/viewpoint-falcon-VERSION.zip: VIEWPT/ = VP.PRG (it starts
# VP4.PRG or VP6.PRG), INSTALL.PRG (the converter on the Falcon), README.TXT; PC/ = the same converter for Windows,
# Mac and Linux.
# Nothing of the ROM in it: audited (32 bytes) against the ROM files and the program ROM byte-swapped.
# Usage: scripts/release.sh VERSION      (e.g. 0.9.0)
cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." || exit 1
VERSION="$1"; [ -n "$VERSION" ] || { echo "usage: scripts/release.sh VERSION" >&2; exit 1; }
grep -q "VERSION $VERSION\"" src/hardware.i \
  || { echo "another version in src/hardware.i (the screen of the machine)" >&2; exit 1; }
make -s && scripts/conv-build.sh >/dev/null && scripts/conv_test.sh || exit 1
PY=tools/venv/bin/python
R=build/release; D="$R/zip"; rm -rf "$R"; mkdir -p "$D/VIEWPT" "$D/PC"
cp build/VP.PRG build/VP4.PRG build/VP6.PRG build/conv/INSTALL.PRG "$D/VIEWPT/"
sed "s/{{VERSION}}/$VERSION/; s/$/"$'\r'"/" readme.txt > "$D/VIEWPT/README.TXT"
cp build/conv/vpconv.exe build/conv/vpconv-mac build/conv/vpconv-linux "$D/PC/"
O="$(mktemp -d)"; cp emu/mame/roms/viewpoin/* "$O/"
$PY -c "import sys; sys.path.insert(0, 'tools-py'); import vp_waves; open('$O/p1.swapped', 'wb').write(vp_waves.load_prom())"
$PY tools-py/audit_release.py --orig "$O" "$D" || { echo "audit failed" >&2; rm -rf "$O"; exit 1; }
rm -rf "$O"
(cd "$D" && zip -qr -X "../viewpoint-falcon-$VERSION.zip" VIEWPT PC) && ls -la "$R"/*.zip && unzip -l "$R"/*.zip
