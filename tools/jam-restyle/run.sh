#!/bin/sh
# 앱의 말투 고치기가 실험 결과와 같은지 맥에서 맞춰 본다. 쓰는 법: sh tools/jam-restyle/run.sh <실험 data 폴더>
set -e
here=$(cd "$(dirname "$0")" && pwd)
jam="$here/../../BingsuApp/Bingsu/Jam"
out="${TMPDIR:-/tmp}/jam-restyle"
swiftc -O -D DEBUG -o "$out" "$here/main.swift" "$jam/JamKorean.swift" "$jam/JamKoreanCases.swift" "$jam/JamTone.swift" "$jam/JamMarshal.swift"
"$out" "$1" "$here/../../BingsuApp/Bingsu/Resources/Translate/tone-en.json" $2 $3
