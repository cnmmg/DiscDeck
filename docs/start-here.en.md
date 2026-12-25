# DiscDeck Getting Started & Troubleshooting

**English** | [简体中文](start-here.md)

**Keep power and USB connections steady while writing.** If your drive disconnects, stalls, or the app quits unexpectedly, check the troubleshooting table below first. Keep your original files on your Mac until you verify what was actually written to the disc.

## Your First Burn

1. Connect your optical drive (directly to a native Mac USB port if possible) and insert a blank disc. Wait for the window to display the disc type and free space.
2. Drag in files or folders, or click **Choose Files…**. Review the list and estimated remaining space. Clearing the staging list does not delete files on your Mac.
3. Click **Next…**, double-check the drive and disc label, and pick a mode for your workflow. Only modes supported by the inserted disc are shown.
4. Click **Start Burn**. If the button says **Start Simulation**, check the test-burn toggle under **More Options**—simulation does not write data to the disc.
5. Wait until DiscDeck reports completion. On a mounted writable UDF **`DVD+RW`**, prefer **Check & Eject** when available: it compares Finder's directory tree against the on-disc UDF tree and checks Windows filename compatibility (illegal characters, reserved names, trailing dots/spaces, and case conflicts). For critical archives, always re-insert, test-read the files, and keep a separate backup.

| What You Want to Do | Mode to Choose | Windows / Cross-Platform Access | What Happens Next |
| --- | --- | --- | --- |
| Keep adding files later with broadest compatibility | **Add More Later** (`ISO 9660 + Joliet` multi-session) | Read-only on Windows, macOS & Linux (single file <4 GiB) | Append additional sessions in DiscDeck while space remains; previous files stay intact |
| Rename, move, and hide files later on write-once media (`CD-R / DVD±R / BD-R`) | **USB Drive Mode (Rename & Organize)** — Live File System (`UDF 2.01 + VAT`) | Designed to match Windows Live File System; readable on Windows & macOS (≥4 GiB files supported within disc capacity) | macOS Finder mounts write-once UDF+VAT discs read-only; rename, move, or mark files deleted inside DiscDeck and save a new session (space is not reclaimed on write-once media) |
| Drag and drop read/write directly like a USB flash drive (`DVD+RW / DVD-RW / DVD-RAM / BD-RE` or blank `CD-RW`) | **USB Drive Mode (Direct Read/Write)** (`UDF 2.01` Sparable / Plain / Fixed-Packet + Sparable) | Designed for direct read & write in macOS Finder and Windows Explorer (≥4 GiB files within disc capacity; direct editing requires a compatible drive and writable OS mount, especially for `CD-RW`) | Choose **Initialize & Write** on the next step, or initialize from the toolbar first; deletions reclaim space, and renaming/new folders work directly in Finder or Windows when mounted writable |
| Finalize an archive to store or hand off | **Burn Once** / **Burn Once (Archive)** (`UDF 1.50 + ISO 9660 + Joliet`) | Universal read-only on Windows, macOS & Linux (≥4 GiB files via UDF 1.50 within disc capacity) | Disc is closed after writing and cannot be appended; test-read on the target machine before delivery |

## When Buttons Differ from Above

- **On Disc** and **To Add** separate existing files from newly staged additions. Click **Add Files…**, review under **To Add**, then click **Review Changes…**. Leave finalize unchecked if you plan to append later.
- **Write Files… (USB Drive Mode)** indicates a writable rewritable UDF disc. Navigate into the destination folder first, review target paths and total size, then click **Write to Disc**. Deleting on a mounted writable UDF disc modifies the disc immediately; renaming and creating folders can also be done directly in Finder.
- **"How should this image be used?"** Shown when staging a single `.iso` / `.dmg` / `.cdr` onto a blank writable disc (outside ISO-builder mode): choose **Burn Image Contents** to create an installation or restored disc, or **Add Image as a Regular File** to store the image file itself as a regular file.
- **Read-Only or Recovery Prompt:** Export any readable files to your Mac first. If Finder shows a blank disc or prompts to initialize, stop writing immediately. Never use Erase or Initialize as a way to "re-detect" a disc—both wipe data.

## Disconnects, Stalls & Unexpected Exits

| Situation | What to Do |
| --- | --- |
| No drive found | Confirm no disc operation is active, check USB cable and power (prefer a direct Mac port over an unpowered hub), then press ⌘R. Do not write important data if the drive disconnects repeatedly. |
| Drive disconnected during a write | Leave the cable connected; do not repeatedly replug, eject, or click retry. DiscDeck automatically re-scans ~10 seconds after the last disconnect. Wait if a previous operation still holds the drive. |
| Progress appears stuck | Drives may stop reporting percentages while finalizing, formatting, checking, or erasing. Note the phase and time. Only use **Stop** if you genuinely need to abort—aborting mid-write can render a disc unusable. |
| Window becomes unresponsive | Note your last action and drive state. Do not unplug mid-write to check status; wait for drive activity to settle. If the outcome cannot be confirmed, follow the next row. |
| "Outcome Unconfirmed" or unexpected exit | You cannot assume what was written. Let the drive settle, reopen DiscDeck if needed, re-read the disc, export readable files first, and verify critical contents before attempting any new write, erase, or format. |
| Mac restarted unexpectedly | Stop using that drive/cable/disc combination for irreplaceable data and note the timestamp and system log. |
| Files don't fit despite apparent free space | File system metadata and session overhead require extra blocks. Remove some files or use larger media. Only pick **Burn Once** if you won't need to append later. |
| "Size Pending" after stopping a scan | Earlier size calculations are invalid. Click **Recalculate** to measure staged items again before burning. |

Disconnecting within the same app session preserves your local staged file list, though disc-side renames/moves/deletes must be re-verified if the disc changes. Do not rely on the app to restore staging lists after quitting or crashing, and never delete originals prematurely.

## Capturing Diagnostic Details

Record the timestamp, drive model, media type, whether a USB hub was used, the last button clicked, and the displayed phase/message. While the window is responsive, open **Technical Details…** (`⌘I`) under **More** to inspect recent session logs (in-memory logs clear on quit).

**Copy Diagnostics** writes details to your local clipboard. Before sharing diagnostics publicly, review and remove any drive model, disc label, or local path you prefer not to disclose.
