#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
out="${DISCDECK_BRIDGE_SCRATCH:-$PWD/.build/BridgeChecks}"
mkdir -p "$out"
xcrun clang -std=gnu11 -Wall -Wextra -Wconversion -Wshadow -Werror -O1 -g \
  -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer \
  -ISources/CSCSITaskBridge/include Tests/CSCSITaskBridgeTests/BridgeChecks.c \
  -framework CoreFoundation -framework IOKit -o "$out/BridgeChecks"
"$out/BridgeChecks"
