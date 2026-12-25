#!/bin/zsh
set -euo pipefail
task_dir="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$task_dir"
out="${DISCDECK_BRIDGE_SCRATCH:-$task_dir/.build/BridgeChecks}"
mkdir -p "$out"
xcrun clang -std=gnu11 -Wall -Wextra -Wconversion -Wshadow -Werror -O1 -g \
  -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer \
  -ISources/CSCSITaskBridge/include Tests/CSCSITaskBridgeTests/BridgeChecks.c \
  -framework CoreFoundation -framework IOKit -o "$out/BridgeChecks"
"$out/BridgeChecks"
