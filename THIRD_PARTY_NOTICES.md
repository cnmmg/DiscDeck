# Third-Party Notices

## GNU xorriso

DiscDeck optionally bundles **GNU xorriso 1.5.8.pl02** (`Contents/Helpers/xorriso`) and invokes it as an independent subprocess for cross-platform multi-session ISO 9660 / Joliet merging.

- **License**: GNU General Public License v3.0 or later (GPLv3+)
- **Upstream Homepage**: https://www.gnu.org/software/xorriso/
- **Official Source Archive**: https://ftp.gnu.org/gnu/xorriso/xorriso-1.5.8.pl02.tar.gz
- **Expected SHA-256**: `b1455ecafbf0692ddafe1d71002a96f2ce2d77f4deae602678261ce033f97bc8`
- **Build Configuration** (see `scripts/build-app.sh`):
  ```sh
  MACOSX_DEPLOYMENT_TARGET=14.0 \
  CFLAGS="-O2 -g0 -mmacosx-version-min=14.0" \
  LDFLAGS="-mmacosx-version-min=14.0" \
  ./configure --disable-libreadline --enable-libedit --disable-external-filters
  make -j4 xorriso/xorriso
  ```

When prebuilt `DiscDeck.app` bundles containing `Contents/Helpers/xorriso` are distributed via GitHub Releases, the exact corresponding `xorriso-1.5.8.pl02.tar.gz` source archive is published alongside the release assets in compliance with GPLv3 Section 6, and `COPYING` / `COPYRIGHT` are included inside `DiscDeck.app/Contents/Resources/Licenses/xorriso/`.
