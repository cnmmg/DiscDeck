# DiscDeck

**English** | [简体中文](README.zh-CN.md)

[![CI](https://github.com/cnmmg/DiscDeck/actions/workflows/ci.yml/badge.svg)](https://github.com/cnmmg/DiscDeck/actions/workflows/ci.yml)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/License-GPL--3.0--or--later-blue.svg)](LICENSE)
![Platform: macOS 14+](https://img.shields.io/badge/macOS-14%2B-black.svg)
![Swift 6](https://img.shields.io/badge/Swift-6.0-orange.svg)
![Languages: 10](https://img.shields.io/badge/Languages-10-green.svg)

**Free, open-source native macOS app for burning Windows-compatible CD, DVD & Blu-ray data discs** — with Windows **Live File System ("USB Drive Mode")** UDF 2.01, cross-platform multi-session discs, ISO image authoring & burning, and damaged-session recovery. Written in Swift 6 & SwiftUI. **No kernel extensions (kexts), no disabling SIP, no ads, no telemetry.**

<table>
  <tr>
    <td width="46%" align="center">
      <img src="docs/screenshots/discdeck-burn-modes-en.png" alt="DiscDeck burn mode selection showing Add More Later, USB Drive Mode (Rename & Organize), and Burn Once" width="100%">
      <br><sub><b>Blank disc modes:</b> Add More Later · USB Drive Mode (UDF 2.01 + VAT) · Burn Once</sub>
    </td>
    <td width="54%" align="center">
      <img src="docs/screenshots/discdeck-usb-mode-en.png" alt="DiscDeck DVD+RW Direct USB Drive Mode with Check & Eject Windows compatibility check" width="100%">
      <br><sub><b>Rewritable DVD+RW USB Drive Mode:</b> Direct read/write &amp; pre-eject Windows Check &amp; Eject</sub>
    </td>
  </tr>
</table>

---

## Why DiscDeck?

macOS Finder can only burn simple one-shot discs, and most commercial macOS burning tools are closed-source, paid, or outdated. DiscDeck focuses on reliable **macOS ↔ Windows cross-platform data disc workflows** using modern, native macOS APIs:

- **Designed to work with Windows' "Like a USB flash drive" discs (Live File System / UDF 2.01 + VAT)**
  - Pure-Swift ECMA-167 / OSTA **UDF 2.01 + VAT** engine for write-once media (`CD-R`, `DVD-R`, `DVD+R`, `BD-R`).
  - Supports **≥4 GiB single files** (subject to disc capacity), incremental additions, overwrite, zero-copy rename/move, mark-deleted, and volume relabeling—all managed inside DiscDeck. *(macOS Finder mounts write-once UDF+VAT discs read-only; edits are performed in DiscDeck and written as new incremental sessions designed to match Windows Live File System layout.)*
- **Direct Read/Write "USB Drive Mode" for Rewritable Media**
  - Uses user-space IOKit / `SCSITaskLib` MMC commands to initialize cross-platform Overwrite **UDF 2.01** without Mirrored Metadata Partitions:
    - **Sparable** UDF 2.01 for `DVD+RW` and `DVD-RW`
    - **Plain** UDF 2.01 for `DVD-RAM` and `BD-RE`
    - **Fixed-Packet + Sparable** UDF 2.01 for blank / erased `CD-RW`
  - Designed so both **macOS Finder** and **Windows Explorer** can mount and read/write files directly. *(Direct editing requires a compatible drive and writable OS mount, especially for `CD-RW`; verify read/write access on both systems before relying on it.)*
- **Pre-Eject Windows Compatibility Check (`DVD+RW`)**
  - Before ejecting a mounted writable UDF `DVD+RW`, DiscDeck's **Check & Eject** compares Finder's directory tree against the on-disc UDF tree and catches Windows-incompatible filenames (`CON`, `PRN`, `AUX`, `NUL`, `COM1`–`9`, `LPT1`–`9`, illegal characters `<>:"/\|?*`, trailing dots/spaces, and case-insensitive collisions).
- **Universal Archival & Multi-Session Discs**
  - **Burn Once** / **Burn Once (Archive)**: `UDF 1.50 + ISO 9660 + Joliet` (readable on Windows, macOS, and Linux, supporting ≥4 GiB single files via UDF 1.50 within disc capacity), plus an optional pure `ISO 9660 + Joliet` mode for older players and embedded systems.
  - **Add More Later (Multi-Session)**: cross-platform `ISO 9660 + Joliet` multi-session appending powered by GNU `xorriso` (single file limit: <4 GiB per ISO 9660 / Joliet).
- **ISO / DMG / CDR Image Authoring, Burning & Backup**
  - When staging a single `.iso`, `.dmg`, or `.cdr` onto a blank writable disc (outside ISO-builder mode), DiscDeck asks whether to **Burn Image Contents** or **Add Image as a Regular File**.
  - Create cross-platform `.iso` images offline without a disc inserted, or back up existing discs to `.iso` / extract individual files and folders.
- **Built for Unreliable USB External Drives**
  - Isolated child-process scanning and probing with timeouts keeps the UI responsive even when a slow USB drive stalls or disconnects.
  - Verifies disc identity and source file versions before writing; clearly distinguishes *cancelled*, *failed*, and *unconfirmed write* states instead of silently retrying.
  - Read-only fallback and backup for discs with a damaged last session from an interrupted burn, followed by guided in-place revival where safe.
- **10 Native Languages**
  - English, 简体中文, 繁體中文（台灣）, 日本語, 한국어, Deutsch, Français, Español, Português (Brasil), and Русский.

For step-by-step usage and troubleshooting, see [docs/start-here.en.md](docs/start-here.en.md) ([中文指南](docs/start-here.md)).

---

## Which Mode Should I Pick?

| Goal | Supported Media | Mode in DiscDeck | Windows / macOS / Linux | ≥4 GiB Single File* | Where Files Are Edited |
| :--- | :--- | :--- | :--- | :---: | :--- |
| Archive or share finalized files with any PC | CD-R/RW, DVD±R/RW, BD-R/RE | **Burn Once** / **Burn Once (Archive)** (`UDF 1.50 + ISO 9660 + Joliet`) | Read-only on Windows, macOS & Linux | Yes (UDF 1.50) | Finalized (read-only after burn) |
| Append files across sessions for max OS compatibility | CD-R, DVD±R, BD-R | **Add More Later** (`ISO 9660 + Joliet` multi-session via `xorriso`) | Read-only on Windows, macOS & Linux | No (<4 GiB) | Append new sessions in DiscDeck |
| Rename, move, delete & append on write-once discs (like Windows *"Like a USB flash drive"*) | CD-R, DVD±R, BD-R | **USB Drive Mode (Rename & Organize)** (`UDF 2.01 + VAT`) | Designed for Windows Live File System & macOS readback | Yes | Organized & saved inside DiscDeck *(deletions hide entries; write-once space is not reclaimed)* |
| Drag-and-drop read/write directly like a flash drive | DVD+RW, DVD-RW, DVD-RAM, BD-RE, blank CD-RW | **USB Drive Mode (Direct Read/Write)** (`UDF 2.01` Sparable / Plain / Fixed-Packet + Sparable) | Designed for direct read/write in macOS Finder & Windows Explorer *(requires compatible drive & writable OS mount, especially for CD-RW)* | Yes | Directly in Finder / Explorer, or via DiscDeck (`DVD+RW` adds pre-eject Windows check) |

*\*Subject to the physical capacity of the inserted disc (e.g., DVD/BD).*

> **Compatibility & Verification Note:** Core UDF, ISO 9660, SCSI MMC, and Windows Live File System session layouts are covered by automated offline test suites (`DiscDeckSelfTest`, `DiscDeckRWLab`, and ASan/UBSan C-bridge checks). For critical archives, always keep a local backup and verify readability on your target Windows/macOS machine after burning.

---

## What DiscDeck Does Not Support (Yet)

DiscDeck is strictly a **data disc and image utility**:
- Does **not** author Audio CDs (`CD-DA`)
- Does **not** author Video DVDs (`VIDEO_TS`) or Blu-ray Video (`BDMV`)
- Does **not** bypass DRM or disc copy protection

---

## Frequently Asked Questions

**Can Windows read CDs, DVDs, and Blu-rays burned on a Mac with DiscDeck?**
Yes. Use **Burn Once** / **Burn Once (Archive)** (`UDF 1.50 + ISO 9660 + Joliet`) for universal read-only archives, **Add More Later** (`ISO 9660 + Joliet`) for cross-platform multi-session discs, or **USB Drive Mode** (`UDF 2.01`) for Live File System / direct read-write exchange. On `DVD+RW`, DiscDeck's **Check & Eject** also flags Windows-illegal filenames before you unplug the disc.

**Why can't I drag files onto a write-once "USB Drive Mode" disc directly in macOS Finder?**
macOS Finder mounts write-once `UDF 2.01 + VAT` discs as read-only. Open the disc in DiscDeck to add, overwrite, rename, move, or mark files deleted, then save the incremental session. For direct drag-and-drop in Finder and Windows Explorer, use a rewritable disc (`DVD+RW`, `DVD-RW`, `DVD-RAM`, `BD-RE`, or blank `CD-RW`, subject to drive and OS writable mount support).

**Do I need to disable SIP or install kernel extensions (kexts)?**
No. DiscDeck runs entirely in user space using Apple's `DiscRecording`, `DiskArbitration`, and `IOKit` / `SCSITaskLib` frameworks.

**Why does macOS Gatekeeper warn on first launch?**
Local builds and CI artifacts use ad-hoc signing (`codesign --sign -`) rather than a paid Apple Developer notarization certificate. You can allow the app under **System Settings → Privacy & Security → Open Anyway**, or build directly from source below.

---

## System Requirements & Installation

- **OS:** macOS 14.0 (Sonoma) or later (Apple Silicon & Intel Macs)
- **Build toolchain (from source):** Xcode 16+ / Swift 6.0
- **Optional helper:** GNU `xorriso` (only needed for `ISO 9660 + Joliet` multi-session appending; `./scripts/build-app.sh` can fetch, SHA-256 verify, and compile a standalone macOS 14+ `xorriso` binary directly into `DiscDeck.app`, or DiscDeck will use a Homebrew-installed `xorriso` at runtime)

### Download

- Prebuilt `.app` bundles will be published on the [Releases](https://github.com/cnmmg/DiscDeck/releases) page (alongside SHA-256 checksums and GNU `xorriso` corresponding source per GPLv3).
- Signed macOS builds (for the runner's native architecture) are also produced on `main` pushes, `main` pull requests, and manual dispatches via [GitHub Actions CI](https://github.com/cnmmg/DiscDeck/actions/workflows/ci.yml) (requires a GitHub login to download workflow artifacts).

### Build from Source

```sh
# 1. Build the release binary directly
swift build -c release --product DiscDeck

# 2. Package a self-contained, ad-hoc signed DiscDeck.app (recommended: fetches & builds verified GNU xorriso 1.5.8.pl02)
DISCDECK_FETCH_XORRISO=1 ./scripts/build-app.sh

# Alternative: use a local verified GNU xorriso tarball
DISCDECK_XORRISO_SOURCE=/path/to/xorriso-1.5.8.pl02.tar.gz ./scripts/build-app.sh

# Alternative: bundle without xorriso (uses system/Homebrew xorriso at runtime if present)
DISCDECK_ALLOW_WITHOUT_XORRISO=1 ./scripts/build-app.sh
```

Output defaults to `artifacts/<version>/DiscDeck.app` (override with `DISCDECK_OUTPUT_DIR`).

### Built-In CLI

The `DiscDeck` executable also exposes diagnostic and UDF commands: `--scan`, `--scsi-probe`, `--inspect-iso`, `--udf-inspect`, `--udf-init`, and `--udf-append`.

```sh
/path/to/DiscDeck.app/Contents/MacOS/DiscDeck --scan
/path/to/DiscDeck.app/Contents/MacOS/DiscDeck --udf-inspect /path/to/disc.img
```

---

## Localization (10 Languages)

DiscDeck automatically follows your macOS language and supports **System Settings → General → Language & Region → Applications** per-app language selection.

| Code | Language | Native Name |
| :--- | :--- | :--- |
| `en` | English (default fallback) | English |
| `zh-Hans` | Simplified Chinese | 简体中文 |
| `zh-Hant` | Traditional Chinese (Taiwan) | 繁體中文（台灣） |
| `ja` | Japanese | 日本語 |
| `ko` | Korean | 한국어 |
| `de` | German | Deutsch |
| `fr` | French | Français |
| `es` | Spanish | Español |
| `pt-BR` | Portuguese (Brazil) | Português (Brasil) |
| `ru` | Russian | Русский |

Override DiscDeck's UI/CLI language for testing via `DISCDECK_LANG` (macOS system sheets still follow macOS per-app/system locale):

```sh
DISCDECK_LANG=ja swift run -c release DiscDeckSelfTest
DISCDECK_LANG=de /path/to/DiscDeck.app/Contents/MacOS/DiscDeck --scan
```

All string catalogs live under `Sources/DiscDeckCore/Resources/<lang>.lproj/`. Running `DiscDeckSelfTest` and `scripts/check-app-state.sh` automatically validates key parity, format specifiers, and syntax across all 10 locales.

---

## Running Tests

DiscDeck uses standalone test executables and scripts (not an XCTest target; run these commands instead of `swift test`):

```sh
# 1. Core UDF / ISO / SCSI MMC / localization offline test suite (zero physical drive access)
swift run -c release DiscDeckSelfTest

# 2. SwiftUI AppState & lifecycle regression checks
zsh scripts/check-app-state.sh

# 3. C SCSI Task Bridge memory & UB checks (ASan + UBSan)
zsh scripts/check-bridge.sh

# 4. Offline rewritable virtual-media fault-injection simulation (writes temporary images/reports locally; zero physical drive access)
swift run -c release DiscDeckRWLab --profile dvd+rw --cycles 5 --seed 1
```

---

## Project Structure

```text
.
├── Package.swift                  # SwiftPM manifest (Swift 6 / macOS 14+)
├── Info.plist                     # macOS bundle metadata
├── Sources/
│   ├── CSCSITaskBridge/           # IOKit / SCSITaskLib C bridge
│   ├── DiscDeckCore/              # Drive probe, DiscRecording, SCSI MMC, ISO/UDF 2.01, recovery & Resources/*.lproj
│   └── DiscDeckApp/               # SwiftUI interface, AppState & CLI entry points
├── Tests/
│   ├── DiscDeckCoreTests/         # Offline core self-test suite (DiscDeckSelfTest)
│   ├── DiscDeckAppTests/          # AppState interaction & guard checks
│   ├── CSCSITaskBridgeTests/      # C bridge mock & sanitizer checks
│   └── DiscDeckRWLab/             # Virtual rewritable media stress lab
├── scripts/                       # Packaging, verification & icon generation scripts
├── docs/                          # User guides (English & Chinese)
├── DONATE.md                      # Voluntary crypto donation details (10 languages)
├── THIRD_PARTY_NOTICES.md         # GNU xorriso license & corresponding source notice
└── LICENSE                        # GNU General Public License v3.0 or later
```

---

## Hardware & Data Safety Tips

- Connect external USB optical drives directly to a native Mac USB port when writing, formatting, or erasing—avoid underpowered unpowered hubs.
- Always keep a local backup of important files before burning or erasing, and verify critical files after writing.

---

## License

Licensed under the **GNU General Public License v3.0 or later (GPL-3.0-or-later)**. See [LICENSE](LICENSE).

The bundled/invoked GNU `xorriso` helper is likewise licensed under GPLv3+; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

## Support Development

Optical discs and specialized desktop workflows still matter for long-term archiving and cross-platform data exchange, yet reliable native open-source tools for them have largely disappeared. **DiscDeck** is completely free and open source under **GPLv3** — with no ads, no subscriptions, and no telemetry.

Voluntary support directly funds real test drives and blank media (`CD-RW`, `DVD±R/RW`, `DVD-RAM`, `BD-R/RE`), Windows ↔ macOS compatibility verification, and ongoing development of focused open-source utilities for overlooked niche needs. Even without donating, starring the repository, reporting bugs, or sharing it with someone who needs it helps just as much.

<table>
  <tr>
    <td>
      <b>Crypto Donation (EVM · EIP-55 Checksummed Address)</b><br><br>
      <code>0x3dEDdeC1a2b8C07c4D4f89Ac45a28De82beF4d2A</code><br><br>
      <b>Recommended low-fee networks:</b> BNB Smart Chain (<code>BEP-20</code>), <code>Arbitrum One</code>, <code>Polygon</code>, <code>Base</code>, <code>Optimism</code> (also supports <code>Ethereum ERC-20</code>)<br>
      <b>Suggested assets:</b> <code>USDT</code> · <code>USDC</code> · <code>ETH</code> · <code>BNB</code><br><br>
      <sub>⚠️ <b>EVM networks only</b> — do not send via TRON (TRC-20), Solana, or Bitcoin. On-chain transfers are irreversible; always verify <code>0x3dED...4d2A</code> and the selected network. Donations are strictly voluntary and non-refundable.</sub>
    </td>
    <td width="200" align="center" valign="middle">
      <img src="docs/donate-evm-qr.svg" alt="EVM Donation QR Code (0x3dEDdeC1a2b8C07c4D4f89Ac45a28De82beF4d2A)" width="180">
    </td>
  </tr>
</table>

<sub>More languages (繁體中文 · 日本語 · 한국어 · Deutsch · Français · Español · Português · Русский): <a href="DONATE.md">DONATE.md</a></sub>
