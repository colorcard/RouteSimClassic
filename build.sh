#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 Tools/OpenForms.py
xcrun swift Tools/DrawSymbols.swift Resources
quick=0
universal=0
for opt in "$@"; do
  case "$opt" in
    --quick) quick=1;;
    --universal) universal=1;;
    *) echo "usage: ./build.sh [--quick] [--universal]" >&2; exit 2;;
  esac
done
cc=(xcrun swiftc -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx14.0")
if (( !quick )); then
  for file in Tests/*Test.swift; do
    case "$file" in
      *Diagram*) model=(Forms Diagram);;
      *Exam*) model=(Forwarding ClassicExam);;
      *Network*) model=(Forwarding);;
      *) model=(Forwarding ClassicCLI);;
    esac
    files=()
    for part in "${model[@]}"; do files+=("Sources/$part.swift"); done
    "${cc[@]}" "${files[@]}" "$file" -o "$work/check"
    "$work/check"
  done
  "${cc[@]}" Sources/{Forms,ChildFrame,ClassicHelp}.swift Tools/HelpPreview.swift -o "$work/help"
  "$work/help"
  if [[ -e Tools/TestLayouts.swift ]]; then
    xcrun swiftc -swift-version 5 Sources/{Forms,Diagram,LessonLayouts}.swift Tools/TestLayouts.swift -o "$work/layouts"
    "$work/layouts"
  fi
  if [[ -e Tools/TestExtraLessons.swift ]]; then
    xcrun swiftc -swift-version 5 Sources/{ClassicCLI,Forwarding}.swift Tools/TestExtraLessons.swift -o "$work/extra"
    "$work/extra"
  fi
fi
bundle="RouteSim Classic.app"
app="$work/$bundle"
out="$app/Contents"
mkdir -p "$out/MacOS" "$out/Resources"
plutil -lint Resources/Info.plist
cp Resources/Info.plist "$out/"
cp Resources/{forms.json,sim.ini} "$out/Resources/"
mkdir -p "$out/Resources/Walkthroughs"
cp Resources/Walkthroughs/{01,04,06,07,13,16,21,22,23,24,25,26,27,28}.txt "$out/Resources/Walkthroughs/"
mkdir -p "$out/Resources/"{Course,Images}
cp Resources/Course/course.json "$out/Resources/Course/"
cp Resources/Images/{app,cloud,firewall,host,l2,l3,rj,router,serial}.png "$out/Resources/Images/"
mkdir -p "$work/RouteSim.iconset"
xcrun swift Tools/Icon.swift "$work/RouteSim.iconset"
iconutil -c icns "$work/RouteSim.iconset" -o "$out/Resources/RouteSim.icns"
compile() {
    xcrun swiftc -swift-version 5 -warnings-as-errors -target "$1-apple-macosx14.0" -whole-module-optimization -O Sources/*.swift -o "$2"
}
binary="$out/MacOS/RouteSimClassic"
if (( universal )); then
    compile arm64 "$work/arm64"
    compile x86_64 "$work/intel"
    xcrun lipo -create "$work/arm64" "$work/intel" -output "$binary"
else
    compile "$(uname -m)" "$binary"
fi
find "$app" -name .DS_Store -delete
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ -e "$bundle" ]]; then
    [[ ! -L "$bundle" && -f "$bundle/Contents/MacOS/RouteSimClassic" ]] || { echo "Unexpected path: $bundle" >&2; exit 1; }
    mv "$bundle" "$work/previous.app"
fi
if ! mv "$app" "$bundle"; then
    if [[ -d "$work/previous.app" ]]; then mv "$work/previous.app" "$bundle"; fi
    exit 1
fi
echo "Built $PWD/$bundle"
