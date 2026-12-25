#!/usr/bin/env zsh
set -euo pipefail

task_dir="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$task_dir"

version="$(plutil -extract CFBundleShortVersionString raw -o - Info.plist)"
if ! [[ "$version" =~ '^[0-9]+[.][0-9]+[.][0-9]+$' ]]; then
  echo "Invalid version in Info.plist" >&2
  exit 1
fi
out="${DISCDECK_OUTPUT_DIR:-$task_dir/artifacts/$version}"
scratch="${DISCDECK_SCRATCH:-$task_dir/.build}"
stages="${DISCDECK_STAGE_ROOT:-$scratch/BundleStages}"
app_path="$out/DiscDeck.app"
if [[ -e "$app_path" || -L "$app_path" ]]; then
  echo "Keeping existing $app_path. Set DISCDECK_OUTPUT_DIR to a new directory to rebuild." >&2
  exit 1
fi
mkdir -p "$out" "$stages"
stage_dir="$(mktemp -d "$stages/stage.XXXXXXXX")"

echo "==> Building release binary with SwiftPM..."
swift build --scratch-path "$scratch" -c release --product DiscDeck
bin_path="$(swift build --scratch-path "$scratch" -c release --show-bin-path)/DiscDeck"
candidate="$stage_dir/DiscDeck.app"
mkdir -p "$candidate/Contents/MacOS" "$candidate/Contents/Resources" "$candidate/Contents/Helpers"

cp "$bin_path" "$candidate/Contents/MacOS/DiscDeck"
strip -S -x "$candidate/Contents/MacOS/DiscDeck"
cp "$task_dir/Info.plist" "$candidate/Contents/Info.plist"

# Bundle localized .lproj catalogs into standard macOS Contents/Resources/ so
# Finder, System Settings Per-App Language, and Bundle.main resolve them natively.
lproj_root="$task_dir/Sources/DiscDeckCore/Resources"
if [[ -d "$lproj_root" ]]; then
  for lproj in "$lproj_root"/*.lproj; do
    [[ -d "$lproj" ]] || continue
    for strings_file in "$lproj"/*.strings; do
      [[ -f "$strings_file" ]] || continue
      plutil -lint "$strings_file" >/dev/null
    done
    ditto --norsrc "$lproj" "$candidate/Contents/Resources/$(basename "$lproj")"
  done
fi

# Build from the verified official GNU source archive when provided or requested.
# Homebrew bottles on newer macOS releases may target an OS newer than LSMinimumSystemVersion
# or link against non-system dylibs.
minimum="$(plutil -extract LSMinimumSystemVersion raw -o - Info.plist)"
xorriso_version="1.5.8.pl02"
xorriso_sha256="b1455ecafbf0692ddafe1d71002a96f2ce2d77f4deae602678261ce033f97bc8"
xorriso_url="https://ftp.gnu.org/gnu/xorriso/xorriso-${xorriso_version}.tar.gz"
archive="${DISCDECK_XORRISO_SOURCE:-$task_dir/artifacts/xorriso-${xorriso_version}.tar.gz}"
xorriso_src=""

if [[ ! -f "$archive" && "${DISCDECK_FETCH_XORRISO:-0}" == "1" ]]; then
  echo "==> Downloading GNU xorriso ${xorriso_version} source archive..."
  archive="$stage_dir/xorriso-${xorriso_version}.tar.gz"
  curl -fsSL --retry 3 --connect-timeout 20 -o "$archive" "$xorriso_url" \
    || curl -fsSL --retry 3 --connect-timeout 20 -o "$archive" "https://ftpmirror.gnu.org/gnu/xorriso/xorriso-${xorriso_version}.tar.gz"
fi

if [[ -f "$archive" || -n "${DISCDECK_XORRISO_SOURCE:-}" ]]; then
  if [[ ! -f "$archive" || "$(shasum -a 256 < "$archive" | awk '{print $1}')" != "$xorriso_sha256" ]]; then
    echo "Expected the original GNU xorriso ${xorriso_version} source archive. Checksum failed." >&2
    exit 1
  fi
  echo "==> Building xorriso for macOS $minimum..."
  tar -xzf "$archive" -C "$stage_dir"
  (
    cd "$stage_dir/xorriso-1.5.8"
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin CC=/usr/bin/clang
    export MACOSX_DEPLOYMENT_TARGET="$minimum"
    export CFLAGS="-O2 -g0 -mmacosx-version-min=$minimum" LDFLAGS="-mmacosx-version-min=$minimum"
    ./configure --disable-libreadline --enable-libedit --disable-external-filters
    make -j4 xorriso/xorriso
  ) > "$stage_dir/xorriso-build.log" 2>&1
  xorriso_src="$stage_dir/xorriso-1.5.8/xorriso/xorriso"
else
  for p in /opt/homebrew/bin/xorriso /usr/local/bin/xorriso; do
    if [[ -x "$p" ]]; then
      xorriso_src="$(readlink -f "$p" 2>/dev/null || printf '%s' "$p")"
      break
    fi
  done
fi

if [[ -z "$xorriso_src" || ! -x "$xorriso_src" ]]; then
  if [[ "${DISCDECK_ALLOW_WITHOUT_XORRISO:-0}" != "1" ]]; then
    cat >&2 <<EOF
No bundleable xorriso binary found.
Options:
  1. Download and build GNU xorriso ${xorriso_version} automatically:
     DISCDECK_FETCH_XORRISO=1 ./scripts/build-app.sh
  2. Point to a local verified tarball:
     DISCDECK_XORRISO_SOURCE=/path/to/xorriso-${xorriso_version}.tar.gz ./scripts/build-app.sh
  3. Build without bundled xorriso (runtime will use system/Homebrew xorriso if installed):
     DISCDECK_ALLOW_WITHOUT_XORRISO=1 ./scripts/build-app.sh
EOF
    exit 1
  fi
  echo "==> Warning: Building DiscDeck.app without bundled xorriso (DISCDECK_ALLOW_WITHOUT_XORRISO=1)."
fi

if [[ -n "$xorriso_src" && -x "$xorriso_src" ]]; then
  helper_min="$(xcrun vtool -arch "$(uname -m)" -show-build "$xorriso_src" | awk '$1 == "minos" {print $2}')"
  autoload -Uz is-at-least
  if [[ -z "$helper_min" ]] || ! is-at-least "$helper_min" "$minimum"; then
    echo "Incompatible xorriso for macOS $minimum. Use DISCDECK_FETCH_XORRISO=1 or set DISCDECK_XORRISO_SOURCE to GNU xorriso ${xorriso_version}.tar.gz." >&2
    exit 1
  fi
  if ! otool -L "$xorriso_src" | awk 'NR > 1 && $1 !~ /^\/(usr\/lib|System\/Library)\// { exit 1 }'; then
    echo "A standalone xorriso helper is required for packaging. Use DISCDECK_FETCH_XORRISO=1 or DISCDECK_XORRISO_SOURCE." >&2
    exit 1
  fi
  echo "==> Bundling xorriso helper from $xorriso_src"
  cp "$xorriso_src" "$candidate/Contents/Helpers/xorriso"
  chmod 755 "$candidate/Contents/Helpers/xorriso"

  license_dir="$candidate/Contents/Resources/Licenses/xorriso"
  mkdir -p "$license_dir"
  source_root="$(cd "$(dirname "$xorriso_src")/.." && pwd)"
  for doc in COPYING COPYRIGHT; do
    if [[ -f "$source_root/$doc" ]]; then
      cp "$source_root/$doc" "$license_dir/$doc"
    fi
  done
  cat > "$candidate/Contents/Resources/THIRD_PARTY_NOTICES.txt" <<EOF
DiscDeck bundles GNU xorriso ${xorriso_version} (Contents/Helpers/xorriso) as an independent subprocess helper for cross-platform multi-session ISO 9660/Joliet merging.

License: GNU General Public License v3 or later (GPLv3+).
Full license texts are included in Contents/Resources/Licenses/xorriso/COPYING and COPYRIGHT.

Corresponding Source (GPLv3 §6):
- Upstream archive: ${xorriso_url}
- Verified SHA-256: ${xorriso_sha256}
- Build flags: ./configure --disable-libreadline --enable-libedit --disable-external-filters (MACOSX_DEPLOYMENT_TARGET=${minimum})
- Corresponding source archive is distributed alongside binary releases at https://github.com/cnmmg/DiscDeck/releases
EOF
fi

tmp_iconset="$stage_dir/AppIcon.iconset"
mkdir -p "$tmp_iconset"
xcrun swift "$task_dir/scripts/make-icon.swift" "$tmp_iconset"
iconutil -c icns "$tmp_iconset" -o "$candidate/Contents/Resources/AppIcon.icns"

if [[ -x "$candidate/Contents/Helpers/xorriso" ]]; then
  strip -S -x "$candidate/Contents/Helpers/xorriso"
  codesign --force --sign - "$candidate/Contents/Helpers/xorriso"
  "$candidate/Contents/Helpers/xorriso" -no_rc -version > "$stage_dir/xorriso-version.log" 2>&1
  grep -q '^xorriso version' "$stage_dir/xorriso-version.log"
fi

# Verify no local user directory paths remain embedded in packaged binaries.
for packaged_bin in "$candidate/Contents/MacOS/DiscDeck" "$candidate/Contents/Helpers/xorriso"; do
  [[ -f "$packaged_bin" ]] || continue
  if LC_ALL=C grep -aFq "/Users/" "$packaged_bin" || { [[ -n "${HOME:-}" && "$HOME" != "/" ]] && LC_ALL=C grep -aFq "$HOME" "$packaged_bin"; }; then
    echo "Embedded host user path detected in $packaged_bin; refusing to package." >&2
    exit 1
  fi
done

codesign --force --sign - "$candidate"
codesign --verify --strict --deep "$candidate"
plutil -lint "$candidate/Contents/Info.plist"

# Never replace an existing build, even if a concurrent packager won the race.
mv -n "$candidate" "$out/"
if [[ -e "$candidate" || ! -x "$app_path/Contents/MacOS/DiscDeck" ]]; then
  echo "Destination already populated. Candidate retained at $candidate." >&2
  exit 1
fi
codesign --verify --strict --deep --verbose=2 "$app_path"

echo "==> Built signed app bundle:"
printf '%s\n' "$app_path"
