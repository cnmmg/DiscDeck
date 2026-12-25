#!/usr/bin/env zsh
set -euo pipefail
task_dir="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$task_dir"
scratch="${DISCDECK_SCRATCH:-$task_dir/.build}"
swift build --scratch-path "$scratch" --product DiscDeck
bin="$(swift build --scratch-path "$scratch" --show-bin-path)"
out="$bin/StateChecks"
mkdir -p "$out"
cat Sources/DiscDeckApp/AppState.swift Tests/DiscDeckAppTests/AppStateChecks.swift > "$out/AppStateChecks.swift"
grep -E '/(DiscDeckCore|CSCSITaskBridge)\.build/' "$bin/DiscDeck.product/Objects.LinkFileList" > "$out/core-objects"
swiftc -parse-as-library -swift-version 6 -target "$(uname -m)-apple-macosx14.0" \
  -I "$bin/Modules" -I "$bin/CSCSITaskBridge.build" \
  "$out/AppStateChecks.swift" -Xlinker -filelist -Xlinker "$out/core-objects" \
  -framework DiscRecording -framework IOKit -framework DiskArbitration -o "$out/Check"
"$out/Check"
