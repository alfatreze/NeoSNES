#!/bin/bash
# Builds NeoSNES.app here. FFmpeg from Homebrew is optional and adds hq2x, hq4x, and xBR
# ./build.sh release makes the download in dist/, always without FFmpeg
set -e
cd "$(dirname "$0")"
MIN=14.0; O=build/core; mkdir -p "$O"
# core
export O CF="-O3 -fPIC -fno-exceptions -fno-rtti -DHAVE_STRINGS_H -DHAVE_STDINT_H -DRIGHTSHIFT_IS_SAR -D__LIBRETRO__ -DALLOW_CPU_OVERCLOCK -mmacosx-version-min=$MIN -w -Icore -Icore/libretro -Icore/libretro/libretro-common/include -Icore/apu -Icore/apu/bapu"
one() { o=$O/$(echo "${1#core/}" | tr / _).o
  if [ -f "$o" ] && [ -z "$(find core -maxdepth 4 \( -name '*.h' -o -path "$1" \) -newer "$o" -print -quit)" ]; then return; fi
  case $1 in *.c) clang $CF -c "$1" -o "$o";; *) clang++ -std=c++17 $CF -c "$1" -o "$o";; esac; }
export -f one
printf 'include core/libretro/Makefile.common\nall:\n\t@echo $(SOURCES_C) $(SOURCES_CXX)\n' | make -s -f - CORE_DIR=core | tr ' ' '\n' | xargs -P 8 -n 1 bash -c 'one "$0"'
rm -f build/libsnes9x.a; ar rcs build/libsnes9x.a $O/*.o
# app
FF=$(brew --prefix 2>/dev/null || true); INC=; LIB=
if [ "$1" = release ]; then echo "Release: no FFmpeg"; elif [ -f "$FF/include/libavfilter/avfilter.h" ]; then INC="-I$FF/include"; LIB="-L$FF/lib -Xlinker -weak-lavfilter -Xlinker -weak-lavutil"; else echo "FFmpeg not found, building without hq2x, hq4x, and xBR"; fi
clang -O2 -fobjc-arc -mmacosx-version-min=$MIN -Wno-everything $INC -c app/Engine.m -o build/Engine.o
if [ "$1" = tests ]; then clang -O2 -fobjc-arc -mmacosx-version-min=$MIN -Wno-everything $INC tests/check.m build/libsnes9x.a -lc++ ${LIB//-Xlinker /} -framework Cocoa -framework Metal -framework MetalKit -framework AVFoundation -framework QuartzCore -o build/check
  swiftc -swift-version 5 -suppress-warnings -target "$(uname -m)-apple-macosx$MIN" -parse-as-library app/Input.swift tests/mapping.swift -framework GameController -framework Carbon -o build/mapping; echo "Built build/check and build/mapping"; exit; fi
swiftc -O -swift-version 5 -suppress-warnings -target "$(uname -m)-apple-macosx$MIN" -import-objc-header app/Engine.h app/*.swift build/Engine.o build/libsnes9x.a -lc++ $LIB -framework AVFoundation -framework GameController -framework QuartzCore -lz -lsqlite3 -o build/NeoSNES
APP=NeoSNES.app; if [ "$1" = release ]; then rm -rf build/dmg; mkdir -p build/dmg; APP=build/dmg/NeoSNES.app; fi; C=$APP/Contents; mkdir -p "$C/MacOS" "$C/Resources"
mv -f build/NeoSNES "$C/MacOS/NeoSNES"; cp app/Looks.metal app/Looks.txt app/Genres.txt art/NeoSNES.icns art/pocket.webp LICENSE "$C/Resources/"; cp app/Info.plist "$C/Info.plist"
codesign -f -s - "$APP" 2>/dev/null; echo "Built $APP"
if [ "$1" = release ]; then
  V=$(plutil -extract CFBundleShortVersionString raw app/Info.plist); D=NeoSNES_${V}_macOS_arm64.dmg; mkdir -p dist
  codesign --verify --strict "$APP"; ln -s /Applications build/dmg/Applications; cp LICENSE build/dmg/LICENSE.txt
  hdiutil create -quiet -ov -volname NeoSNES -srcfolder build/dmg -format UDZO "dist/$D"; hdiutil verify -quiet "dist/$D"
  (cd dist && shasum -a 256 "$D" > SHA256SUMS.txt); echo "Built dist/$D"
fi
