#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/native.sh
export MACOSX_DEPLOYMENT_TARGET=15.0
flags=(-arch arm64 -std=c++20 -O3 -gline-tables-only "-fdebug-prefix-map=$PWD=." -fobjc-arc -fblocks -fvisibility=hidden -Wall -Wextra -Wno-unused-parameter -fno-omit-frame-pointer -I.build -ISource)
dir=.build/app
app=".build/bloodCSV.app"
sources=(Source/*.mm)
if [[ "${1:-}" == "--tests" ]]; then
    flags+=(-DBLOODCSV_TESTS=1)
    dir=.build/integration
    app=".build/bloodCSV Tests.app"
    sources+=(Tests/Integration.mm)
fi
destination="$app"
stage=$(mktemp -d "${TMPDIR:-/tmp}/bloodcsv-sign.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/$(basename "$destination")"
mkdir -p "$dir" "$app/Contents/MacOS" "$app/Contents/Resources"
objects=()
pids=()
for file in "${sources[@]}"; do
    obj="$dir/$(basename "$file").o"
    objects+=("$obj")
    if [[ ( "$file" == Tests/Integration.mm && Tests/PreferencesQA.inc -nt "$obj" ) || ! -e "$obj" || "$file" -nt "$obj" || .build/bloodCSVCore.h -nt "$obj" || Scripts/build.sh -nt "$obj" || -n "$(find Source -name '*.h*' -newer "$obj" -print -quit)" ]]; then
        xcrun clang++ "${flags[@]}" -c "$file" -o "$obj" &
        pids+=("$!")
    fi
done
if [[ ${#pids[@]} -gt 0 ]]; then
    for pid in "${pids[@]}"; do wait "$pid"; done
fi
xcrun clang++ -arch arm64 -Wl,-dead_strip "${objects[@]}" .build/*.cpp.o .build/libbloodCSV.a -licucore -liconv -framework Cocoa -framework WebKit -framework QuartzCore -framework UniformTypeIdentifiers -o "$dir/bloodCSV"
cp "$dir/bloodCSV" "$app/Contents/MacOS/"
if [[ "${1:-}" != "--tests" ]]; then
    xcrun dsymutil "$dir/bloodCSV" -o "$dir/bloodCSV.app.dSYM"
    xcrun strip -S -x "$app/Contents/MacOS/bloodCSV"
fi
cp Resources/Info.plist "$app/Contents/"
if [[ "${1:-}" == "--tests" ]]; then
    plutil -replace CFBundleIdentifier -string app.bloodcsv.integration "$app/Contents/Info.plist"
    plutil -replace CFBundleName -string 'bloodCSV Tests' "$app/Contents/Info.plist"
    plutil -replace CFBundleDisplayName -string 'bloodCSV Tests' "$app/Contents/Info.plist"
    plutil -remove CFBundleDocumentTypes "$app/Contents/Info.plist"
fi
icon=Resources/bloodCSV.icns
if [[ ! -s "$icon" || "${REGENERATE_ICON:-0}" == 1 ]]; then
    icon=.build/bloodCSV.icns
    xcrun swift Scripts/Icon.swift .build
    iconutil --convert icns .build/bloodCSV.iconset -o "$icon"
fi
cp "$icon" Resources/PrivacyInfo.xcprivacy Resources/*.csv Resources/*.txt Resources/*.md "$app/Contents/Resources/"
cp Resources/Журнал.csv "$app/Contents/Resources/Log.csv"
for localization in Resources/*.lproj; do
    ditto --noextattr --norsrc "$localization" "$app/Contents/Resources/${localization##*/}"
done
ditto --noextattr --norsrc Resources/Studio "$app/Contents/Resources/Studio"
xattr -d com.apple.FinderInfo "$app" 2>/dev/null || true
codesign --force --sign - --options runtime --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
ditto --noextattr --norsrc "$app" "$destination"
python3 Scripts/archive.py "$app" "$dir/bloodCSV.zip"
echo "$destination"
