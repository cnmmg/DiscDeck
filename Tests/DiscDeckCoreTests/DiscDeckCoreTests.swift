import CryptoKit
import DiscDeckCore
import DiscRecording
import Foundation
import os

struct AssertionFailure: Error, CustomStringConvertible {
    let description: String
}

func assertTrue(_ condition: Bool, _ message: String = "Assertion failed", file: String = #fileID, line: Int = #line) throws {
    if !condition {
        throw AssertionFailure(description: "[\(file):\(line)] \(message)")
    }
}

func assertEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: String = #fileID, line: Int = #line) throws {
    if actual != expected {
        let suffix = message.isEmpty ? "" : " (\(message))"
        throw AssertionFailure(description: "[\(file):\(line)] Expected \(expected), got \(actual)\(suffix)")
    }
}

@main
enum DiscDeckSelfTest {
    static func main() async {
        let tests: [(String, () async throws -> Void)] = [
            ("UDF partition bitmaps, descriptor budgets and the last addressable block", testDescriptorBounds),
            ("UDF and ISO accept nonzero Data indices and reject partial or impossible sector ranges", testSectorBounds),
            ("A stale mount is not a disc and a failed final identity check preserves the old backup", testMountedReadGuards),
            ("Native staging protects track content, cancellation, capacity, duplicates and recursive sources", testNativeSnapshot),
            ("Image staging rejects replacements and preserves metadata with and without cloning", testImageSnapshot),
            ("UDF 3,000-file round trip with replacement, deletion, case rename and move", testLargeUDFDirectory),
            ("UDF cancellation, oversized input and malformed geometry preserve output", testUDFOutputGuards),
            ("Late recording preflight, disconnection and ordered cancellation off the main thread", testRecordingLaunch),
            ("DiscRecording accepts only valid single and multi-session track layouts", testRecordingLayouts),
            ("Concurrent sector delivery and replacing the track before verification", testConcurrentProducerReads),
            ("Changed BSD disk ownership, timeout, late and duplicate Disk Arbitration callbacks", testDiskBindingsAndLateCallbacks),
            ("Cancellable UDF traversal rejects missing files, type changes and excessive nesting", testStagingTraversal),
            ("SCSI write stops on a media change between packets", testStaleSCSIWrite),
            ("A failed or incomplete capacity reply never submits a BD-RE format", testIncompleteFormatReply),
            ("Abnormal media geometry, drive speeds and oversized staged batches fail safely", testUnreliableDriveValues),
            ("Write preflight checks newly appeared, lost, zero and changed media identity", testMediaSelectionChanges),
            ("10,000 duplicate staged names, mixed case and Unicode normalization", testBatchNameAllocation),
            ("Recording progress, transient missing state, stalled firmware and disconnection", testRecordingLiveness),
            ("Missed completion is recovered once for burn and erase without releasing early", testMissedRecordingNotification),
            ("Isolated worker validates replies, drive identity and truncated output", testReadWorkerProtocol),
            ("Isolated worker timeout, exit, startup failure, cancellation and drive lease", testReadWorkerProcess),
            ("Disconnect and probe reset discard superseded tickets", testProbeGenerations),
            ("Mounted import rejects a changing source and rolls back the batch", testChangingSource),
            ("Mounted UDF import, duplicate names, cancellation and media changes", testMountedAdditions),
            ("Mounted UDF deletion checks selection, media and directory boundaries", testMountedDeletion),
            ("DVD+RW exchange checks names, directory changes and incomplete writes", testDVDExchange),
            ("UDF metadata at partition block zero", testMetadataAtPartitionStart),
            ("UDF staged conflicts, scoped replacement, keep both and label-only save", testUDFConflictChoices),
            ("Converted DVD-RW writable mount takes priority over erase or append", testConvertedRW),
            ("DVD+R closed padding, corruption and consecutive saves", testClosedPadding),
            ("Real cross-platform ISO generation & binary inspection", testRealCrossPlatformISORoundTrip),
            ("Windows Live File System (UDF 2.01 + VAT) detection", testDetectWindowsUDFVATSignature),
            ("Diagnosis scenarios (Blank / Appendable / Finalized)", testDiagnosisScenarios),
            ("Failed ISO tool launch, fallback and metadata-only detection", testXorrisoAvailability),
            ("drutil trackinfo parser & xorriso multi-session args", testDrutilTrackInfoAndXorrisoArgs),
            ("Merged Joliet session preserves Chinese names and rejects path collisions", testMergedJolietSession),
            ("DRTrack producer writes and verifies track-relative sectors", testTrackProducer),
            ("Missing sources fail and preserve the previous ISO", testMissingSource),
            ("Inserted disc identity survives mounting and rejects replacement", testInsertedDiscIdentity),
            ("Unified DiscState classification (all 12 edge states & VAT priority)", testDiscStateClassification),
            ("Single-file 4 GiB limit, case conflicts & image size guard", testV2SafetyGuards),
            ("Staging planner capacity, dedup & label sanitization", testStagingPlannerMath),
            ("ISOSessionReader Joliet ;1 stripping, latest-session read & extraction", testISOSessionReaderAndExtraction),
            ("Finder-style subfolder listing, multi-item batch export & clipboard materialization", testSubfolderAndBatchClipboard),
            ("APFS sparse metadata mirror multi-session merge (Session 1 -> 2 -> 3)", testSparseMetadataMirrorMerge),
            ("SubprocessTracker timeout/pipe-drain & DriveIOGate exclusion", testSubprocessTrackerAndDriveGate),
            ("OpticalFormatInspector rejects random 0x0200 payload bytes as UDF", testUDFFalsePositiveGuard),
            ("ISO/UDF regression guards (Joliet-long/Emoji, EA/Associated/Interleave, El Torito, UDF Bridge, Degraded Multi-Session)", testISOAndUDFRegressionGuards),
            ("UDF 2.01 Spec codecs, CRC-ITU-T & strict tag verification", testUDFSpecCodecsAndStrictVerification),
            ("Live UDF 2.01 + VAT 3-session CoW chain, Windows 11 257-sector headers, history & fsck_udf", testLiveUDFVATMultiSessionChainAndHistory),
            ("Live UDF external multi-sector directory & external multi-sector VAT (> 480 entries) + fsck_udf", testLiveUDFExternalDirectoryAndMultiSectorVAT),
            ("DVD+RW stale root packet, empty disc and directory readback", testStaleOverwriteRoot),
            ("Overwrite UDF 2.01 Plain/Sparable, sparse write plan, fsck_udf & appendable VAT diagnosis", testOverwriteUDFPlainAndSparablePlanAndDiagnosis),
            ("Native SCSI MMC-5/6 session lifecycle & profile helpers", testSCSIMMCEngineSmoke),
            ("Strict 2048B-aligned UDF block reader & multi-sector (8 KiB) Sparing Table remapping", testAlignedBlockReaderAndMultiSectorSparingTable),
            ("Mixed Track 1 closed + Track 2 open geometry, open-packet 3-gen VAT & corrupt FID rejection", testMixedTrackGeometryOpenPacketAndCorruptFIDGuard),
            ("Overwrite UDF ECC-aligned sparse plans (DVD Sparable 16-ECC & BD-RE 32-ECC) + fsck_udf", testOverwriteUDFPlanECCAlignmentAndFsck),
            ("UDF mutation hardening (case-insensitive, NFD->NFC, >254B CS0, delete collapse, rename, symlink & atomic export)", testUDFMutationHardeningSymlinkAndAtomicExport),
            ("Large file >4 GiB multi-LongAD encoding & single-sector FE inline AD guard", testLargeFileLongADEncodingAndInlineLimitGuard),
            ("SCSI MMC offline fault-injection (CHECK CONDITION, short transfer, LBA wrap, busy retry) & strict drive matching", testSCSIMMCFaultInjectionAndDriveMatching),
            ("ISOFileTrackProducer strict prepare/verify accounting & BurnEngineError multi-line friendlySummary", testTrackProducerStrictPrepareAndFriendlySummary),
            ("Erased DVD+RW identity and first-write guards", testErasedDVDPlusRW),
            ("MMC deferred re-issue, swapped-disc zero-destructive-CDB guard & CD Mode1/Mode2Form1 ioctl args", testMMCDeferredRetrySwapGuardsAndCDReadArgs),
            ("UDF hard-links, stale VAT rejection, corrupt/short-CRC FID, Sparable all-corrupt/seqNum & 255B CS0", testUDFHardLinksStaleVATCorruptFIDAndSparableFailure),
            ("Non-multiple ECC Overwrite plan + fsck_udf, symlink-onto-dir guard & DiscBrowserIdentity sync", testNonMultipleECCOverwriteSymlinkExportAndBrowserIdentity),
            ("Hardware scanner blank probe & mount read-only flags", testHardwareScannerSmoke),
            ("Revival S1 bounded UDF recovery, external VAT history and Apple fsck_udf", testReviveUDFAcrossDamagedSession),
            ("Revival per-session evidence, metadata partition and bounded I/O", testRevivalEvidencePerSession),
            ("Revival S2 real xorriso empty and nonempty sessions, Joliet and boot guards", testReviveISOAcrossDamagedSession),
            ("Revival S3 pinned VAT generation and complete external payload hash", testRevivalPinnedVAT),
            ("Revival S3/S4 lock timing, registry, TUR and media transitions", testRevivalLockInstanceGuards),
            ("Revival S3/S4 MMC profile, disc state and capacity guards", testRevivalMMCLimits),
            ("Revival S3 writes and verifies the packet, then preserves appendability", testRevivalOpenPacketStateMachine),
            ("Revival S4 repair sense, MODE SELECT readback and close state machine", testRevivalDamagedTrackStateMachine),
            ("Revival S4 rescans bounded LRA with no proof carried between locks", testRevivalSealRescan),
            ("DRBurn pre-write refusal, lost status, write, Done and readback error", testDRBurnFailureStates),
            ("Revival S1/S2 planner boundaries and strict DiskRecording target validation", testRevivalDRTrackGuards),
            ("Revival API early guards, legacy models, recovery policy and browse epoch", testRevivalPolicyAndEarlyGuards),
            ("Revival regressions (missing-session gap, ISO+UDF bridge, offline pin, erase guard, probe queue & browser freeze)", testRevivalExtendedRegressions),
            ("Localization catalogs across all 10 languages: key/placeholder parity, CJK guard and live switching", testLocalizationCatalogs)
        ]

        var passed = 0
        var failed = 0
        for (name, body) in tests {
            do {
                try await body()
                print("PASS  \(name)")
                passed += 1
            } catch {
                fputs("FAIL  \(name): \(error)\n", stderr)
                failed += 1
            }
        }
        print("\nSummary: \(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }

    static func testRealCrossPlatformISORoundTrip() async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("DiscDeckTest-\(UUID().uuidString)", isDirectory: true)
        let inputDir = workDir.appendingPathComponent("项目资料", isDirectory: true)
        try fm.createDirectory(at: inputDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        try "你好 DiscDeck 跨平台光盘测试".write(
            to: inputDir.appendingPathComponent("中文说明.txt"),
            atomically: true,
            encoding: .utf8
        )
        try "mac junk".write(
            to: inputDir.appendingPathComponent(".DS_Store"),
            atomically: true,
            encoding: .utf8
        )
        try "appledouble".write(
            to: inputDir.appendingPathComponent("._中文说明.txt"),
            atomically: true,
            encoding: .utf8
        )
        let preservedHiddenFile = Data("*.cache\n".utf8)
        try preservedHiddenFile.write(to: inputDir.appendingPathComponent(".gitignore"))
        let metadataDirectory = inputDir.appendingPathComponent("__MACOSX", isDirectory: true)
        try fm.createDirectory(at: metadataDirectory, withIntermediateDirectories: false)
        try Data("zip metadata".utf8).write(to: metadataDirectory.appendingPathComponent("metadata.txt"))

        // Direct junk URLs must be ignored before staging
        let skippedDS = try StagingPlanner.makeStagedItem(from: inputDir.appendingPathComponent(".DS_Store"))
        let skippedAD = try StagingPlanner.makeStagedItem(from: inputDir.appendingPathComponent("._中文说明.txt"))
        try assertTrue(skippedDS == nil, ".DS_Store must be ignored before staging")
        try assertTrue(skippedAD == nil, "._* AppleDouble must be ignored before staging")

        guard let staged = try StagingPlanner.makeStagedItem(from: inputDir) else {
            throw AssertionFailure(description: "Expected valid directory StagedItem")
        }
        // Directory size should only count 中文说明.txt, excluding .DS_Store and ._中文说明.txt
        let txtBytes = UInt64("你好 DiscDeck 跨平台光盘测试".utf8.count + preservedHiddenFile.count)
        try assertEqual(staged.sizeBytes, txtBytes, "Directory measurement must exclude macOS metadata junk")

        let outputISO = workDir.appendingPathComponent("CrossPlatformArchive.iso")
        try Data("original file".utf8).write(to: outputISO)
        let config = BurnConfiguration(volumeName: "TEST_ARCHIVE", preset: .crossPlatformArchive)
        try assertTrue(config.ignoreMacOSMetadata, "ignoreMacOSMetadata must default to true")

        let analysis = try await BurnEngine.buildCrossPlatformISO(
            items: [staged],
            config: config,
            destinationURL: outputISO
        ) { _ in }

        try assertTrue(fm.fileExists(atPath: outputISO.path), "Output ISO must exist")
        try assertTrue(analysis.inspectionError == nil, "No inspection error: \(analysis.inspectionError ?? "")")
        try assertTrue(analysis.hasISO9660, "ISO 9660 must be detected")
        try assertTrue(analysis.hasJoliet, "Joliet must be detected")
        try assertTrue(analysis.hasUDF, "UDF must be detected")
        try assertEqual(analysis.udfVersion, "1.50", "UDF version")
        try assertTrue(!analysis.hasUDFVAT, "Standard archive ISO should not have VAT")
        try assertTrue(analysis.windowsReadable, "Must be Windows readable")
        try assertTrue(analysis.macReadable, "Must be macOS readable")
        try assertEqual(analysis.bestVolumeLabel, "TEST_ARCHIVE", "Volume label")

        let archiveMedia = MediaInfo(
            state: .present, mediaType: "DVD-R", mediaClass: .dvd, volumeFormat: "cd9660",
            volumeIsReadOnly: true, formatAnalysis: analysis
        )
        let archiveDiagnosis = DiscDiagnosisEngine.diagnose(media: archiveMedia, toolchain: ToolchainStatus())
        try assertEqual(archiveDiagnosis.state, .readOnly, "A read-only ISO/UDF archive without VAT is a finalized read-only data disc")

        let root = try BurnEngine.buildDRFolderTree(items: [staged], volumeName: "TEST_ARCHIVE", preset: .crossPlatformArchive, ignoreMacOSMetadata: true)
        try assertEqual(root.property(forKey: DRUDFWriteVersion, inFilesystem: DRUDF, mergeWithOtherFilesystems: false) as? String, DRUDFVersion150, "Native UDF burn must pin DRUDFVersion150")
        let stagedFolder = (root.children() as? [DRFolder])?.first
        let nativeNames = (stagedFolder?.children() as? [DRFSObject])?.compactMap { $0.baseName() }.sorted()
        try assertEqual(nativeNames, [".gitignore", "中文说明.txt"], "Native layout must preserve user files and omit metadata")

        let backupISO = workDir.appendingPathComponent("OpticalBackup.iso")
        _ = try await BurnEngine.backupDiscToISO(
            media: MediaInfo(state: .present, volumeName: "BACKUP", volumePath: inputDir.path),
            destinationURL: backupISO
        ) { _ in }

        // Verify produced ISO actually stripped .DS_Store and ._* and kept Chinese Joliet names
        if let xorrisoPath = ToolchainDetector.detect().xorrisoPath {
            for iso in [outputISO, backupISO] {
                let (status, listing) = try runXorriso(xorrisoPath, ["-report_about", "WARNING", "-read_fs", "norock", "-indev", iso.path, "-find", "/"])
                try assertEqual(status, 0, listing)
                try assertTrue(listing.contains("中文说明.txt"), "Real Chinese file must exist in Joliet tree: \(listing)")
                try assertTrue(listing.contains(".gitignore"), "User hidden files must be preserved")
                try assertTrue(!listing.contains(".DS_Store"), ".DS_Store must NOT exist in ISO")
                try assertTrue(!listing.contains("._中文说明.txt"), "._* AppleDouble must NOT exist in ISO")
                try assertTrue(!listing.contains("__MACOSX"), "Metadata directories must NOT exist in ISO")
            }
        }
    }

    static func testDetectWindowsUDFVATSignature() throws {
        let sectorSize = 2048
        let totalSectors = 270
        var image = Data(count: totalSectors * sectorSize)

        func writeASCII(_ text: String, sector: Int, offset: Int) {
            let bytes = Array(text.utf8)
            let base = sector * sectorSize + offset
            for (i, b) in bytes.enumerated() {
                image[base + i] = b
            }
        }

        func writeUInt16LE(_ value: UInt16, sector: Int, offset: Int) {
            let base = sector * sectorSize + offset
            image[base] = UInt8(value & 0xFF)
            image[base + 1] = UInt8((value >> 8) & 0xFF)
        }

        func writeUInt32LE(_ value: UInt32, sector: Int, offset: Int) {
            let base = sector * sectorSize + offset
            image[base] = UInt8(value & 0xFF)
            image[base + 1] = UInt8((value >> 8) & 0xFF)
            image[base + 2] = UInt8((value >> 16) & 0xFF)
            image[base + 3] = UInt8((value >> 24) & 0xFF)
        }

        // VRS at LBA 16..18
        writeASCII("BEA01", sector: 16, offset: 1)
        writeASCII("NSR03", sector: 17, offset: 1)
        writeASCII("TEA01", sector: 18, offset: 1)

        // AVDP at LBA 256 pointing to MVDS at LBA 32
        writeUInt16LE(2, sector: 256, offset: 0)
        writeUInt32LE(UInt32(4 * sectorSize), sector: 256, offset: 16)
        writeUInt32LE(32, sector: 256, offset: 20)

        // LVD (Tag 6) at LBA 32
        writeUInt16LE(6, sector: 32, offset: 0)
        let labelBytes = Array("WIN_USB_DISC".utf8)
        image[32 * sectorSize + 84] = 8
        for (i, b) in labelBytes.enumerated() {
            image[32 * sectorSize + 85 + i] = b
        }
        image[32 * sectorSize + 84 + 127] = UInt8(labelBytes.count + 1)

        // Domain Identifier: *OSTA UDF Compliant + revision 0x0201
        writeASCII("*OSTA UDF Compliant", sector: 32, offset: 217)
        writeUInt16LE(0x0201, sector: 32, offset: 240)

        // Partition map table: Type 2 with *UDF Virtual Partition
        writeUInt32LE(64, sector: 32, offset: 264)
        writeUInt32LE(1, sector: 32, offset: 268)
        image[32 * sectorSize + 440] = 2
        image[32 * sectorSize + 441] = 64
        writeASCII("*UDF Virtual Partition", sector: 32, offset: 445)

        let analysis = OpticalFormatInspector.inspect(data: image)
        try assertTrue(!analysis.hasISO9660, "Pure UDF has no ISO 9660")
        try assertTrue(analysis.hasUDF, "UDF must be detected")
        try assertEqual(analysis.udfVersion, "2.01", "UDF 2.01 revision")
        try assertTrue(analysis.hasUDFVAT, "UDF Virtual Partition (VAT) must be detected")
        try assertEqual(analysis.udfLabel, "WIN_USB_DISC", "UDF label")

        let media = MediaInfo(
            state: .present,
            mediaType: "DVD-R",
            mediaClass: .dvd,
            isBlank: false,
            isAppendable: false,
            isErasable: false,
            volumeName: "WIN_USB_DISC",
            volumePath: "/Volumes/WIN_USB_DISC",
            volumeFormat: "UDF",
            volumeIsReadOnly: true,
            formatAnalysis: analysis
        )
        let diagnosis = DiscDiagnosisEngine.diagnose(media: media, toolchain: ToolchainStatus())
        try assertEqual(diagnosis.state, .windowsUDFVAT, "Expected windowsUDFVAT state")
        try assertEqual(diagnosis.severity, .warning)
        try assertTrue(diagnosis.recommendedActions.contains(.exportISOBackup), "Should recommend ISO backup")
        var unmounted = media
        unmounted.volumeIsReadOnly = nil
        unmounted.volumePath = nil
        let unmountedDiagnosis = DiscDiagnosisEngine.diagnose(media: unmounted, toolchain: ToolchainStatus())
        try assertEqual(unmountedDiagnosis.state, .windowsUDFVAT, "Unmounted VAT disc still classifies as windowsUDFVAT")
        try assertTrue(!unmountedDiagnosis.recommendedActions.contains(.exportISOBackup), "An unmounted VAT volume cannot be copied")
        try assertEqual(unmountedDiagnosis.severity, .info, "VAT alone does not establish read-only access")
    }

    static func testDiagnosisScenarios() throws {
        let noXorriso = ToolchainStatus(hdiutilPath: "/usr/bin/hdiutil", drutilPath: "/usr/bin/drutil")
        let withXorriso = ToolchainStatus(
            hdiutilPath: "/usr/bin/hdiutil",
            drutilPath: "/usr/bin/drutil",
            xorrisoPath: "/opt/homebrew/bin/xorriso"
        )

        let blank = MediaInfo(state: .present, mediaType: "DVD+R", mediaClass: .dvd, isBlank: true, blocksFree: 2_295_104)
        let blankDiag = DiscDiagnosisEngine.diagnose(media: blank, toolchain: noXorriso)
        try assertEqual(blankDiag.severity, .ready)
        try assertTrue(blankDiag.recommendedActions.contains(.burnNewCrossPlatform), "Blank should allow new cross-platform burn")

        let appendable = MediaInfo(
            state: .present,
            mediaType: "DVD+R",
            mediaClass: .dvd,
            isBlank: false,
            isAppendable: true,
            blocksUsed: 500_000,
            blocksFree: 1_500_000,
            sessionCount: 2
        )
        let diagNoX = DiscDiagnosisEngine.diagnose(media: appendable, toolchain: noXorriso)
        let diagWithX = DiscDiagnosisEngine.diagnose(media: appendable, toolchain: withXorriso)
        try assertEqual(diagNoX.severity, .warning)
        try assertTrue(diagNoX.recommendedActions.contains(.installXorriso), "Should suggest xorriso when missing")
        try assertEqual(diagWithX.severity, .ready)
        try assertTrue(!diagWithX.recommendedActions.contains(.installXorriso), "Should not suggest xorriso when installed")

        let finalized = MediaInfo(
            state: .present,
            mediaType: "DVD-R",
            mediaClass: .dvd,
            isBlank: false,
            isAppendable: false,
            isErasable: false,
            volumeFormat: "cd9660",
            volumeIsReadOnly: true
        )
        let finDiag = DiscDiagnosisEngine.diagnose(media: finalized, toolchain: withXorriso)
        try assertEqual(finDiag.state, .readOnly, "Should classify finalized disc as readOnly")
        try assertTrue(finDiag.recommendedActions.contains(.ejectDisc), "Should offer eject")
        var mountedFinalized = finalized
        mountedFinalized.volumePath = "/Volumes/ARCHIVE"
        let mountedFinDiag = DiscDiagnosisEngine.diagnose(media: mountedFinalized, toolchain: withXorriso)
        try assertTrue(mountedFinDiag.recommendedActions.contains(.exportISOBackup), "Mounted finalized disc should offer ISO backup")
    }

    static func testDiscStateClassification() throws {
        // 1. No drive vs unrecognized optical USB vs dock empty card reader
        try assertEqual(DiscDiagnosisEngine.classify(drive: nil, snapshot: OpticalSnapshot()), .noDrive)
        let opticalSubClassSnap = OpticalSnapshot(usbDevices: [
            USBDeviceSummary(id: 1, name: "USB Device", hasMassStorageInterface: true, hasOpticalSubClass: true, hasOpticalStorage: false, hasGenericStorage: false)
        ])
        try assertEqual(DiscDiagnosisEngine.classify(drive: nil, snapshot: opticalSubClassSnap), .unrecognizedUSBDrive)

        let namedOpticalSnap = OpticalSnapshot(usbDevices: [
            USBDeviceSummary(id: 11, name: "Portable Super Multi Drive", hasMassStorageInterface: true, hasOpticalSubClass: false, hasOpticalStorage: false, hasGenericStorage: false)
        ])
        try assertEqual(DiscDiagnosisEngine.classify(drive: nil, snapshot: namedOpticalSnap), .unrecognizedUSBDrive)

        // Dock empty SD card reader must NOT trigger unrecognizedUSBDrive (even before generic storage attaches)
        let cardReaderSnap = OpticalSnapshot(usbDevices: [
            USBDeviceSummary(id: 12, name: "USB3.0 Card Reader", hasMassStorageInterface: true, hasOpticalSubClass: false, hasOpticalStorage: false, hasGenericStorage: false)
        ])
        try assertEqual(DiscDiagnosisEngine.classify(drive: nil, snapshot: cardReaderSnap), .noDrive)

        // 2. Regular USB flash drive must NOT trigger unrecognizedUSBDrive
        let flashSnap = OpticalSnapshot(usbDevices: [
            USBDeviceSummary(id: 2, name: "USB Flash", hasMassStorageInterface: true, hasOpticalStorage: false, hasGenericStorage: true)
        ])
        try assertEqual(DiscDiagnosisEngine.classify(drive: nil, snapshot: flashSnap), .noDrive)

        // 3. No disc / loading / unknown
        try assertEqual(DiscDiagnosisEngine.classify(media: MediaInfo(state: .none)), .noDisc)
        try assertEqual(DiscDiagnosisEngine.classify(media: MediaInfo(state: .inTransition)), .loading)
        try assertEqual(DiscDiagnosisEngine.classify(media: MediaInfo(state: .unknown)), .unreadable)

        // 4. Blank write-once DVD+R with Apple's isOverwritable=true MUST NOT be treated as random-writable RW!
        let blankDVDPlusR = MediaInfo(
            state: .present, mediaType: "DVD+R", mediaClass: .dvd,
            isBlank: true, isAppendable: true, isOverwritable: true, isErasable: false
        )
        try assertTrue(!blankDVDPlusR.isRandomWritableMedia, "Blank DVD+R with isOverwritable=true is write-once, NOT random-writable RW")
        try assertEqual(DiscDiagnosisEngine.classify(media: blankDVDPlusR, canWriteDrive: true), .blankWritable)
        try assertEqual(DiscDiagnosisEngine.classify(media: blankDVDPlusR, canWriteDrive: false), .readOnlyDrive)

        // 5. CRITICAL INVARIANT: Windows UDF VAT disc with hardware isAppendable=true MUST classify as .windowsUDFVAT
        let vatAppendable = MediaInfo(
            state: .present,
            mediaType: "DVD-R",
            mediaClass: .dvd,
            isBlank: false,
            isAppendable: true,
            volumePath: "/Volumes/WIN_USB",
            volumeIsReadOnly: true,
            formatAnalysis: OpticalFormatAnalysis(hasUDF: true, udfVersion: "2.01", hasUDFVAT: true)
        )
        try assertEqual(DiscDiagnosisEngine.classify(media: vatAppendable, canWriteDrive: true), .windowsUDFVAT)

        // 6. Writable RW UDF vs closed erasable RW vs unreadable unmounted disc
        let rwWritable = MediaInfo(
            state: .present, mediaType: "DVD+RW", mediaClass: .dvd,
            isOverwritable: true, isErasable: true, volumePath: "/Volumes/RW", volumeIsReadOnly: false
        )
        try assertEqual(DiscDiagnosisEngine.classify(media: rwWritable), .writableUDF)

        let rwClosed = MediaInfo(
            state: .present, mediaType: "DVD-RW", mediaClass: .dvd,
            isErasable: true, volumePath: "/Volumes/RW_OLD", volumeIsReadOnly: true
        )
        try assertEqual(DiscDiagnosisEngine.classify(media: rwClosed, canWriteDrive: true), .erasableClosed)
        try assertEqual(DiscDiagnosisEngine.classify(media: rwClosed, canWriteDrive: false), .readOnly)

        let unreadable = MediaInfo(state: .present, mediaType: "DVD-R", mediaClass: .dvd)
        try assertEqual(DiscDiagnosisEngine.classify(media: unreadable), .unreadable)

        // 7. Combo drive (BD-ROM + DVD writer): blank BD-R must classify as readOnlyDrive, blank DVD+R as blankWritable
        let comboCaps = DriveCapabilities(canWrite: true, writesDVD: true, writesDVDPlusR: true, writesBD: false, writesBDR: false)
        let comboWithBDR = DriveInfo(
            id: "combo", name: "BD-ROM/DVD-RW", capabilities: comboCaps,
            media: MediaInfo(state: .present, mediaType: "BD-R", mediaClass: .bluRay, isBlank: true)
        )
        try assertEqual(DiscDiagnosisEngine.classify(drive: comboWithBDR, snapshot: OpticalSnapshot()), .readOnlyDrive)
        let comboWithDVD = DriveInfo(
            id: "combo", name: "BD-ROM/DVD-RW", capabilities: comboCaps,
            media: MediaInfo(state: .present, mediaType: "DVD+R", mediaClass: .dvd, isBlank: true)
        )
        try assertEqual(DiscDiagnosisEngine.classify(drive: comboWithDVD, snapshot: OpticalSnapshot()), .blankWritable)

        // 8. Composite USB device with BOTH optical subclass 0x02 and generic storage must still surface unrecognizedUSBDrive
        let compositeSnap = OpticalSnapshot(usbDevices: [
            USBDeviceSummary(id: 99, name: "Dock Optical+Reader", hasMassStorageInterface: true, hasOpticalSubClass: true, hasOpticalStorage: false, hasGenericStorage: true)
        ])
        try assertEqual(DiscDiagnosisEngine.classify(drive: nil, snapshot: compositeSnap), .unrecognizedUSBDrive)

        // 9. Background-formatted DVD+RW reporting isAppendable=true must NOT fall into WORM .appendable
        let rwAppendableFlag = MediaInfo(
            state: .present, mediaType: "DVD+RW", mediaClass: .dvd,
            isBlank: false, isAppendable: true, isOverwritable: true, isErasable: true,
            volumePath: "/Volumes/RW", volumeIsReadOnly: true
        )
        try assertEqual(DiscDiagnosisEngine.classify(media: rwAppendableFlag, canWriteDrive: true), .erasableClosed)

        // 10. Dual-layer DVD-R DL does not support multi-session or hardware test-write
        let dvdRDL = MediaInfo(state: .present, mediaType: "DVD-R DL", mediaClass: .dvd, isBlank: true)
        try assertTrue(!dvdRDL.supportsMultiSessionWhenBlank, "DVD-R DL is single-session DAO only")
    }

    static func testV2SafetyGuards() async throws {
        // 1. Single-file > 4 GiB detection & BurnEngine rejection on ISO-only mode
        let bigItem = StagedItem(name: "movie.mkv", isDirectory: false, sizeBytes: 5_000_000_000)
        let summary = StagingPlanner.summarize(
            items: [bigItem],
            targetCapacityBytes: 8_500_000_000,
            mediaClass: .dvd,
            isMultiSession: true
        )
        try assertTrue(summary.hasOversizedSingleFileForISO9660, "5 GB single file must trigger ISO 9660 4 GiB limit")

        let fakeDrive = DriveInfo(
            id: "test-drive",
            name: "Test Burner",
            capabilities: DriveCapabilities(canWrite: true),
            media: MediaInfo(state: .present, mediaType: "DVD+R DL", mediaClass: .dvd, isBlank: true, blocksFree: 4_173_824)
        )
        do {
            try await BurnEngine.burnStagedItems(
                items: [bigItem],
                drive: fakeDrive,
                config: BurnConfiguration(preset: .crossPlatformAppendable)
            ) { _ in }
            throw AssertionFailure(description: "ISO-only burn with >4 GiB file should fail")
        } catch BurnEngineError.singleFileExceedsISO9660Limit(let name) {
            try assertEqual(name, "movie.mkv")
        }

        // 2. Top-level Windows case-insensitive conflict pre-check (allows exact-case directory merge, blocks case-mismatch/file collision)
        let existing = [
            DiscFileEntry(name: "Report.PDF", relativePath: "Report.PDF", isDirectory: false, sizeBytes: 100),
            DiscFileEntry(name: "Photos", relativePath: "Photos", isDirectory: true, sizeBytes: 0)
        ]
        let stagedConflict = StagedItem(name: "report.pdf", isDirectory: false, sizeBytes: 200)
        let stagedDirMerge = StagedItem(name: "Photos", isDirectory: true, sizeBytes: 300)
        let stagedDirCaseMismatch = StagedItem(name: "PHOTOS", isDirectory: true, sizeBytes: 300)
        let stagedClean = StagedItem(name: "notes.txt", isDirectory: false, sizeBytes: 50)
        let conflicts = StagingPlanner.findTopLevelNameConflicts(
            items: [stagedConflict, stagedDirMerge, stagedClean],
            existingFiles: existing
        )
        try assertEqual(conflicts, [stagedConflict.id], "Exact-case directory merge should be allowed; file collision flagged")
        let caseMismatchConflicts = StagingPlanner.findTopLevelNameConflicts(
            items: [stagedDirCaseMismatch],
            existingFiles: existing
        )
        try assertEqual(caseMismatchConflicts, [stagedDirCaseMismatch.id], "Case-mismatch directory collision must be flagged")

        // 2b. All-junk staging list must be rejected when ignoreMacOSMetadata=true
        let junkOnlyDrive = DriveInfo(
            id: "junk-drive",
            name: "Test Burner",
            capabilities: DriveCapabilities(canWrite: true),
            media: MediaInfo(state: .present, mediaType: "DVD+R", mediaClass: .dvd, isBlank: true, blocksFree: 2_295_104)
        )
        do {
            try await BurnEngine.burnStagedItems(
                items: [StagedItem(name: ".DS_Store", isDirectory: false, sizeBytes: 128)],
                drive: junkOnlyDrive,
                config: BurnConfiguration(ignoreMacOSMetadata: true)
            ) { _ in }
            throw AssertionFailure(description: "All-junk list must not burn an empty disc")
        } catch BurnEngineError.emptyStagingList {
            // Expected
        }

        // 3. Image size guard against blank disc capacity
        let fm = FileManager.default
        let tmpFile = fm.temporaryDirectory.appendingPathComponent("DiscDeckImageGuard-\(UUID().uuidString).iso")
        try Data(repeating: 0xAA, count: 4096).write(to: tmpFile)
        defer { try? fm.removeItem(at: tmpFile) }
        do {
            _ = try BurnEngine.validateImageFileSize(imageURL: tmpFile, availableDiscBytes: 2048)
            throw AssertionFailure(description: "Oversized image must be rejected")
        } catch BurnEngineError.imageExceedsDiscCapacity(let img, let free) {
            try assertEqual(img, 4096)
            try assertEqual(free, 2048)
        }
        try assertEqual(try BurnEngine.validateImageFileSize(imageURL: tmpFile, availableDiscBytes: 8192), 4096)

        // 4. Hardware test-write safety: DVD+R MUST reject testBurnOnly even when canTestWriteDVD=true; DVD-R allows it
        let dvdPlusRDrive = DriveInfo(
            id: "test-dvdp",
            name: "Test DVD Burner",
            capabilities: DriveCapabilities(canWrite: true, canTestWriteCD: true, canTestWriteDVD: true, supportedBurnSpeeds: [11080, 5540, 5540]),
            media: MediaInfo(state: .present, mediaType: "DVD+R", mediaClass: .dvd, isBlank: true, isOverwritable: true, blocksFree: 2_295_104)
        )
        try assertTrue(!dvdPlusRDrive.supportsHardwareTestWriteForCurrentMedia, "DVD+R must never report hardware test-write support")
        try L10n.withLanguage("en") {
            try assertEqual(dvdPlusRDrive.burnSpeedOptions.map(\.label), ["4x (5.5 MB/s)", "8x (11.1 MB/s)"])
        }
        try L10n.withLanguage("zh-Hans") {
            try assertEqual(dvdPlusRDrive.burnSpeedOptions.map(\.label), ["4x（5.5 MB/s）", "8x（11.1 MB/s）"])
        }

        let smallItem = StagedItem(name: "ok.txt", isDirectory: false, sizeBytes: 1024)
        do {
            try await BurnEngine.burnStagedItems(
                items: [smallItem],
                drive: dvdPlusRDrive,
                config: BurnConfiguration(testBurnOnly: true)
            ) { _ in }
            throw AssertionFailure(description: "testBurnOnly on DVD+R must be rejected before touching DRBurn")
        } catch BurnEngineError.testWriteNotSupported {
            // Expected
        }

        let dvdMinusRDrive = DriveInfo(
            id: "test-dvdm",
            name: "Test DVD Burner",
            capabilities: DriveCapabilities(canWrite: true, canTestWriteCD: true, canTestWriteDVD: true),
            media: MediaInfo(state: .present, mediaType: "DVD-R", mediaClass: .dvd, isBlank: true, isOverwritable: true, blocksFree: 2_295_104)
        )
        try assertTrue(dvdMinusRDrive.supportsHardwareTestWriteForCurrentMedia, "Blank single-layer DVD-R with canTestWriteDVD=true supports hardware test-write")

        let nonBlankDVDMinusR = DriveInfo(
            id: "test-dvdm-append",
            name: "Test DVD Burner",
            capabilities: DriveCapabilities(canWrite: true, canTestWriteCD: true, canTestWriteDVD: true),
            media: MediaInfo(state: .present, mediaType: "DVD-R", mediaClass: .dvd, isBlank: false, isAppendable: true, blocksFree: 1_000_000)
        )
        try assertTrue(!nonBlankDVDMinusR.supportsHardwareTestWriteForCurrentMedia, "Non-blank appendable DVD-R must not advertise test-write")

        let dvdRDLDrive = DriveInfo(
            id: "test-dvdrdl",
            name: "Test DVD Burner",
            capabilities: DriveCapabilities(canWrite: true, canTestWriteCD: true, canTestWriteDVD: true),
            media: MediaInfo(state: .present, mediaType: "DVD-R DL", mediaClass: .dvd, isBlank: true, blocksFree: 4_000_000)
        )
        try assertTrue(!dvdRDLDrive.supportsHardwareTestWriteForCurrentMedia, "Dual-layer DVD-R DL must not advertise test-write")

        // 5. UTF-16 16-code-unit Joliet volume label limit (surrogate-pair safe)
        let emojiLabel = StagingPlanner.sanitizeVolumeName("💿💿💿💿💿💿💿💿💿💿")
        try assertTrue(emojiLabel.utf16.count <= 16, "Sanitized Joliet label must not exceed 16 UTF-16 code units, got \(emojiLabel.utf16.count)")
    }

    static func testXorrisoAvailability() throws {
        let version = "xorriso version   :  1.5.8.pl02"
        let valid = Data(("GNU xorriso\n" + version + "\n").utf8)
        let parse = ToolchainDetector.validatedXorrisoVersion
        try assertEqual(parse(.init(terminationStatus: 0, stdout: valid)), version)
        try assertEqual(parse(.init(terminationStatus: 0, stderr: valid)), version)
        try assertEqual(parse(.init(terminationStatus: 1, stdout: valid)), nil)
        try assertEqual(parse(.init(terminationStatus: 0, stderr: valid, timedOut: true)), nil)
        try assertEqual(parse(.init(terminationStatus: 0, stdout: valid, cancelled: true)), nil)
        for malformed in ["", "launch failed", "xorriso version :", "xorriso version : error"] {
            try assertEqual(parse(.init(terminationStatus: 0, stderr: Data(malformed.utf8))), nil)
        }
        var calls = [String]()
        let paths = ["bundled", "other", "unused"]
        let chosen = ToolchainDetector.chooseXorriso(paths, includeVersion: true) {
            calls.append($0)
            return $0 == "other" ? version : nil
        }
        try assertEqual(chosen.0, "other")
        try assertEqual(chosen.1, version)
        try assertEqual(calls, ["bundled", "other"])
        let missing = ToolchainDetector.chooseXorriso(paths, includeVersion: true) { _ in nil }
        try assertEqual(missing.0, nil)
        let fast = ToolchainDetector.chooseXorriso(paths, includeVersion: false) { path in calls.append(path); return nil }
        try assertEqual(fast.0, "bundled")
        try assertEqual(calls.count, 2)
    }

    static func testDrutilTrackInfoAndXorrisoArgs() throws {
        // Native macOS `/usr/bin/drutil trackinfo` exact format (camelCase fields + inline valid/not valid)
        let nativeDrutilOutput = """
          Track 1 info:
                       dataLength: 28
                         damage: 0
                          blank: 0
                      trackNumber: 1
                    sessionNumber: 1
                        trackMode: 4
                trackStartAddress: 0
              nextWritableAddress: 0 (not valid)
                        trackSize: 410000

          Track 2 info:
                       dataLength: 28
                         damage: 0
                          blank: 0
                      trackNumber: 2
                    sessionNumber: 2
                        trackMode: 4
                trackStartAddress: 418192
              nextWritableAddress: 0 (not valid)
                        trackSize: 341808

          Track 3 info:
                       dataLength: 28
                         damage: 0
                          blank: 1
                      trackNumber: 3
                    sessionNumber: 3
                        trackMode: 4
                trackStartAddress: 768192
              nextWritableAddress: 768192 (valid)
                        trackSize: 1526912
        """
        let nativeTracks = HardwareScanner.parseDrutilTrackInfo(nativeDrutilOutput)
        try assertEqual(nativeTracks.count, 3, "Native drutil output must parse exactly 3 tracks without duplicates")
        try assertEqual(nativeTracks[0].sessionNumber, 1)
        try assertEqual(nativeTracks[1].startLBA, 418_192)
        try assertEqual(nativeTracks[1].nextWritableAddress, nil, "Inline (not valid) must clear nextWritableAddress")
        try assertEqual(nativeTracks[2].nextWritableAddress, 768_192)
        try assertTrue(nativeTracks[2].isOpen, "Inline (valid) must mark track open")
        try assertEqual(
            StagingPlanner.computeMultiSessionOffsets(from: nativeTracks),
            MultiSessionOffsets(previousSessionStartLBA: 418_192, nextWritableLBA: 768_192),
            "Native macOS drutil trackinfo offsets"
        )

        let sampleOutput = """
        Track 1: Session 1
          Damage: No
          Track Start Address: 0
          Track Size: 410000
          Next Writable Address Valid: No

        Track 2: Session 2
          Damage: No
          Track Start Address: 418192
          Track Size: 341808
          Next Writable Address Valid: No
          Next Writable Address: 0xffffffff

        Track 3: Session 3
          Damage: No
          Blank: Yes
          Track Start Address: 768192
          Track Size: 1526912
          Next Writable Address Valid: Yes
          Next Writable Address: 768192
        """

        let tracks = HardwareScanner.parseDrutilTrackInfo(sampleOutput)
        try assertEqual(tracks.count, 3)
        try assertEqual(tracks[1].startLBA, 418_192)
        try assertEqual(tracks[1].nextWritableAddress, nil, "Ignore an address marked invalid by the drive")
        try assertEqual(tracks[2].nextWritableAddress, 768_192)

        let offsets = StagingPlanner.computeMultiSessionOffsets(from: tracks)
        try assertEqual(offsets, MultiSessionOffsets(previousSessionStartLBA: 418_192, nextWritableLBA: 768_192))

        let args = StagingPlanner.buildXorrisoAppendArguments(
            previousDeviceOrImagePath: "/dev/rdisk4",
            offsets: offsets!,
            volumeName: "2026/备份:盘*",
            stagedDirectoryPath: "/tmp/staged",
            outputISOPath: "/tmp/session3.iso"
        )
        try assertEqual(args.first, "-no_rc", "An append must not execute startup commands")
        try assertTrue(args.contains("-C"), "Must include -C")
        try assertTrue(args.contains("418192,768192"), "Must include exact LBA offsets")
        try assertTrue(args.contains("-M"), "Must include -M")
        try assertTrue(args.contains("/dev/rdisk4"), "Must reference previous device")
        try assertTrue(args.contains("-J"), "Must enable Joliet")
        try assertTrue(args.contains("-R"), "Must enable Rock Ridge")
        try assertTrue(args.contains("2026_备份_盘_"), "Must sanitize volume label")
    }

    static func testMergedJolietSession() async throws {
        guard let xorriso = ToolchainDetector.detect().xorrisoPath else {
            print("      xorriso unavailable, skipping image round trip")
            return
        }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeckAppendTest-\(UUID().uuidString)", isDirectory: true)
        let oldFolder = work.appendingPathComponent("项目资料", isDirectory: true)
        try fm.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let oldBytes = Data("previous session".utf8)
        try oldBytes.write(to: oldFolder.appendingPathComponent("中文说明.txt"))
        try oldBytes.write(to: oldFolder.appendingPathComponent("Résumé.txt"))
        guard let item = try StagingPlanner.makeStagedItem(from: oldFolder) else {
            throw AssertionFailure(description: "Missing staged test directory")
        }
        // 1. A UDF-hybrid previous session must be rejected to avoid silently dropping UDF-only files
        let udfPrevious = work.appendingPathComponent("previous-udf.iso")
        _ = try await BurnEngine.buildCrossPlatformISO(items: [item], config: BurnConfiguration(), destinationURL: udfPrevious) { _ in }
        let udfOffsets = MultiSessionOffsets(previousSessionStartLBA: 0, nextWritableLBA: UInt64((try Data(contentsOf: udfPrevious)).count / 2048 + 32))
        let newRoot = work.appendingPathComponent("new", isDirectory: true)
        let newFolder = newRoot.appendingPathComponent("项目资料", isDirectory: true)
        try fm.createDirectory(at: newFolder, withIntermediateDirectories: true)
        let newBytes = Data("new session".utf8)
        try newBytes.write(to: newFolder.appendingPathComponent("新增.txt"))
        do {
            try await BurnEngine.createMergedSessionImage(
                previousDeviceOrImage: udfPrevious, offsets: udfOffsets, volumeName: "MERGED",
                stagedDirectory: newRoot, outputISO: work.appendingPathComponent("should-fail.iso"), xorrisoPath: xorriso
            )
            throw AssertionFailure(description: "Merging onto a UDF hybrid previous session must fail")
        } catch BurnEngineError.burnFailed(let detail) {
            try assertTrue(detail.contains("UDF"), "Expected UDF guard error, got: \(detail)")
        }

        // 2. Real Session 1 multi-session disc is ISO 9660 + Joliet (no UDF)
        let session1Root = work.appendingPathComponent("session1-root", isDirectory: true)
        try fm.createDirectory(at: session1Root, withIntermediateDirectories: true)
        try fm.copyItem(at: oldFolder, to: session1Root.appendingPathComponent("项目资料"))
        let previous = work.appendingPathComponent("previous.iso")
        let makeSession1 = Process()
        makeSession1.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        makeSession1.arguments = ["makehybrid", "-iso", "-joliet", "-default-volume-name", "SESSION1", "-o", previous.path, session1Root.path]
        makeSession1.standardOutput = FileHandle.nullDevice
        makeSession1.standardError = FileHandle.nullDevice
        try makeSession1.run()
        makeSession1.waitUntilExit()
        try assertEqual(makeSession1.terminationStatus, 0, "Create ISO 9660 + Joliet session 1")

        let oldImage = try Data(contentsOf: previous)
        let nextLBA = UInt64(oldImage.count / 2048 + 32)
        let offsets = MultiSessionOffsets(previousSessionStartLBA: 0, nextWritableLBA: nextLBA)
        let analysis = OpticalFormatInspector.inspect(url: previous, sessionStartLBA: offsets.previousSessionStartLBA)
        try assertTrue(analysis.hasJoliet && !analysis.hasUDF, "Session 1 multi-session image should have Joliet without UDF")

        func append(to output: URL) async throws {
            try await BurnEngine.createMergedSessionImage(
                previousDeviceOrImage: previous, offsets: offsets, volumeName: "MERGED",
                stagedDirectory: newRoot, outputISO: output, xorrisoPath: xorriso
            )
        }

        let appended = work.appendingPathComponent("append.iso")
        try await append(to: appended)
        var combined = oldImage
        combined.append(Data(count: Int(nextLBA) * 2048 - combined.count))
        combined.append(try Data(contentsOf: appended))
        let combinedURL = work.appendingPathComponent("disc.iso")
        try combined.write(to: combinedURL)
        let latest = OpticalFormatInspector.inspect(url: combinedURL, sessionStartLBA: nextLBA)
        try assertEqual(latest.jolietLabel, "MERGED", "Inspection must use the requested session")

        let oldReadback = work.appendingPathComponent("old.txt")
        let newReadback = work.appendingPathComponent("new.txt")
        let (readStatus, readLog) = try runXorriso(xorriso, [
            "-read_fs", "norock", "-load", "sbsector", "\(nextLBA)", "-indev", combinedURL.path,
            "-osirrox", "on", "-extract", "/项目资料/中文说明.txt", oldReadback.path,
            "-extract", "/项目资料/新增.txt", newReadback.path
        ])
        try assertEqual(readStatus, 0, readLog)
        try assertEqual(try Data(contentsOf: oldReadback), oldBytes, "Old file data must remain available by its Joliet name")
        try assertEqual(try Data(contentsOf: newReadback), newBytes, "New file must be available in the same directory")

        let caseConflict = newFolder.appendingPathComponent("RÉSUMÉ.TXT")
        try newBytes.write(to: caseConflict)
        do {
            try await append(to: work.appendingPathComponent("case-conflict.iso"))
            throw AssertionFailure(description: "An append with conflicting Windows filenames succeeded")
        } catch BurnEngineError.burnFailed(let detail) {
            try assertTrue(detail.contains("Windows 文件名冲突"), "Unexpected failure: \(detail)")
        }
        try fm.removeItem(at: caseConflict)

        try newBytes.write(to: newFolder.appendingPathComponent("中文说明.txt"))
        do {
            try await append(to: work.appendingPathComponent("collision.iso"))
            throw AssertionFailure(description: "An append replaced an existing file")
        } catch BurnEngineError.commandFailed(let diagnostic) {
            try assertTrue(diagnostic.contains("may not be overwritten"), "Same-path file must stop append: \(diagnostic)")
        }
        try assertEqual(try Data(contentsOf: previous), oldImage, "Previous session must remain untouched")
    }

    static func testTrackProducer() throws {
        let fm = FileManager.default
        let image = fm.temporaryDirectory.appendingPathComponent("DiscDeckTrackTest-\(UUID().uuidString).iso")
        defer { try? fm.removeItem(at: image) }
        let sectorSize = UInt32(MediaInfo.blockSize)
        var original = Data()
        for marker: UInt8 in [0x11, 0x22, 0x33, 0x44] {
            original.append(Data(repeating: marker, count: Int(sectorSize)))
        }
        try original.write(to: image)
        let producer = try ISOFileTrackProducer(fileURL: image, isDVDOrNewer: true)
        try assertEqual(producer.trackProperties[DRVerificationTypeKey] as? String, DRVerificationTypeProduceAgain)
        try assertTrue(producer.prepareTrack(forVerification: nil), "Open the test track")
        defer { _ = producer.cleanupTrack(afterVerification: nil) }

        var buffer = [CChar](repeating: 0, count: 2 * Int(sectorSize))
        var flags: UInt32 = 0
        let length = UInt32(buffer.count)
        let byteOffsetSector2 = UInt64(2 * sectorSize)
        let produced = buffer.withUnsafeMutableBufferPointer {
            producer.produceData(for: nil, intoBuffer: $0.baseAddress, length: length, atAddress: byteOffsetSector2, blockSize: sectorSize, ioFlags: &flags)
        }
        try assertEqual(produced, length)
        try assertEqual(Data(buffer.map(UInt8.init(bitPattern:))), Data(original.suffix(Int(length))), "Byte offset 4096 must read sectors 2 and 3")
        let valid = buffer.withUnsafeBufferPointer {
            producer.verifyData(for: nil, inBuffer: $0.baseAddress, length: length, atAddress: byteOffsetSector2, blockSize: sectorSize, ioFlags: &flags)
        }
        try assertTrue(valid, "The correct readback passes verification")
        buffer[0] = 0x11
        let corrupt = buffer.withUnsafeBufferPointer {
            producer.verifyData(for: nil, inBuffer: $0.baseAddress, length: length, atAddress: byteOffsetSector2, blockSize: sectorSize, ioFlags: &flags)
        }
        let outOfRange = buffer.withUnsafeBufferPointer {
            producer.verifyData(for: nil, inBuffer: $0.baseAddress, length: length, atAddress: UInt64(4 * sectorSize), blockSize: sectorSize, ioFlags: &flags)
        }
        try assertTrue(!corrupt && !outOfRange, "Corrupted and out-of-range data must fail verification")

        // Verify prepare(_:for:toMedia:) accepts BOTH nested `-[DRDevice status]` dicts (DRDeviceMediaInfoKey) AND flat media dicts
        let appendProducer = try ISOFileTrackProducer(
            fileURL: image,
            isDVDOrNewer: true,
            expectedSessionCount: 1,
            requiresAppendableMedia: true
        )
        let innerMedia: [String: Any] = [
            DRDeviceMediaIsAppendableKey: true,
            DRDeviceMediaIsBlankKey: false,
            DRDeviceMediaSessionCountKey: NSNumber(value: 1),
            DRDeviceMediaBlocksFreeKey: NSNumber(value: 1000)
        ]
        let nestedStatus: [String: Any] = [DRDeviceMediaInfoKey: innerMedia]
        try assertTrue(appendProducer.prepare(nil, for: nil, toMedia: nestedStatus), "Nested DRDevice status dict must pass prepare")
        appendProducer.cleanupTrack(afterBurn: nil)
        try assertTrue(appendProducer.prepare(nil, for: nil, toMedia: innerMedia), "Flat mediaInfo dict must pass prepare")
        appendProducer.cleanupTrack(afterBurn: nil)
        let wrongSession: [String: Any] = [DRDeviceMediaInfoKey: [
            DRDeviceMediaIsAppendableKey: true,
            DRDeviceMediaIsBlankKey: false,
            DRDeviceMediaSessionCountKey: NSNumber(value: 2),
            DRDeviceMediaBlocksFreeKey: NSNumber(value: 1000)
        ]]
        try assertTrue(!appendProducer.prepare(nil, for: nil, toMedia: wrongSession), "Mismatched session count must reject")
        try assertTrue(appendProducer.lastFailureReason != nil, "Rejected prepare must record diagnostic reason")

        // CRITICAL REGRESSION GUARD: Run Apple's real DiscRecording production engine (336 sectors = 688,128 B -> 5x128KiB + 32KiB tail!)
        let multiChunkImage = fm.temporaryDirectory.appendingPathComponent("DiscDeckMultiChunk-\(UUID().uuidString).iso")
        defer { try? fm.removeItem(at: multiChunkImage) }
        let totalBlocks: UInt64 = 336
        let totalBytes = Int(totalBlocks) * Int(sectorSize)
        var multiData = Data(count: totalBytes)
        for sec in 0..<Int(totalBlocks) {
            multiData[sec * Int(sectorSize)] = UInt8(sec & 0xFF)
            multiData[sec * Int(sectorSize) + 1] = UInt8((sec >> 8) & 0xFF)
        }
        try multiData.write(to: multiChunkImage)
        let liveProducer = try ISOFileTrackProducer(fileURL: multiChunkImage, isDVDOrNewer: true)
        guard let drTrack = DRTrack(producer: liveProducer) else {
            throw AssertionFailure(description: "DRTrack(producer:) failed")
        }
        drTrack.setProperties(liveProducer.trackProperties)
        let speed = drTrack.testProductionSpeed(forLength: UInt32(totalBytes))
        try assertTrue(speed > 0, "Apple DRTrack.testProductionSpeed must succeed across multi-chunk byte offsets (reason=\(liveProducer.lastFailureReason ?? "none"))")
        try assertEqual(liveProducer.lastFailureReason, nil, "No production error allowed during full Apple DRTrack run")
        try assertEqual(liveProducer.totalBytesProduced, UInt64(totalBytes), "All \(totalBytes) bytes must be produced cleanly")
    }

    static func testMissingSource() async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeckMissingTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let file = work.appendingPathComponent("missing.txt")
        try Data("source file".utf8).write(to: file)
        guard let item = try StagingPlanner.makeStagedItem(from: file) else {
            throw AssertionFailure(description: "Missing staged test file")
        }
        try fm.moveItem(at: file, to: work.appendingPathComponent("renamed.txt"))
        let previous = Data("previous output".utf8)
        let output = work.appendingPathComponent("disc.iso")
        try previous.write(to: output)

        do {
            _ = try await BurnEngine.buildCrossPlatformISO(items: [item], config: BurnConfiguration(), destinationURL: output) { _ in }
            throw AssertionFailure(description: "Export succeeded with a missing source")
        } catch BurnEngineError.sourceUnavailable(let path) {
            try assertEqual(path, file.path)
        }
        try assertEqual(try Data(contentsOf: output), previous, "An interrupted export must preserve the previous destination")

        do {
            _ = try BurnEngine.buildDRFolderTree(items: [item], volumeName: "TEST", preset: .crossPlatformArchive, ignoreMacOSMetadata: true)
            throw AssertionFailure(description: "Native layout was created with a missing source")
        } catch BurnEngineError.sourceUnavailable(let path) {
            try assertEqual(path, file.path)
        }
    }

    static func testInsertedDiscIdentity() throws {
        let selected = MediaInfo(state: .present, mediaType: "DVD-RW", isErasable: true, bsdName: "disk5", registryEntryID: 42)
        var current = selected
        current.volumePath = "/Volumes/TEST"
        try assertTrue(selected.isSameInsertedDisc(as: current), "Mount changes do not replace the inserted disc")
        current.registryEntryID = 43
        try assertTrue(!selected.isSameInsertedDisc(as: current), "Reusing a BSD node must not allow erasing a replacement disc")
        current.registryEntryID = nil
        try assertTrue(!selected.isSameInsertedDisc(as: current), "Unknown identity cannot confirm erasure")
    }

    private static func runXorriso(_ path: String, _ arguments: [String]) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["-no_rc"] + arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, log)
    }

    static func testStagingPlannerMath() throws {
        let items = [
            StagedItem(name: "A.bin", isDirectory: false, sizeBytes: 400_000_000),
            StagedItem(name: "B.bin", isDirectory: false, sizeBytes: 350_000_000)
        ]
        let cdSummary = StagingPlanner.summarize(
            items: items,
            targetCapacityBytes: 700 * 1_000_000,
            mediaClass: .cd,
            isMultiSession: true
        )
        try assertTrue(cdSummary.exceedsCapacity, "750MB must exceed 700MB CD")

        let dvdSummary = StagingPlanner.summarize(
            items: items,
            targetCapacityBytes: 4_700_000_000,
            mediaClass: .dvd,
            isMultiSession: true
        )
        try assertTrue(!dvdSummary.exceedsCapacity, "750MB must fit 4.7GB DVD")
        try assertTrue(dvdSummary.estimatedOverheadBytes >= OpticalMediaClass.dvd.typicalSessionOverheadBytes, "Must account for DVD session border overhead")

        let dedup = StagingPlanner.deduplicatedName("report.pdf", existingNames: ["Report.PDF", "report 2.pdf"])
        try assertEqual(dedup, "report 3.pdf")
        try assertEqual(StagingPlanner.sanitizeVolumeName("   "), BurnConfiguration.defaultDateVolumeName())
    }

    static func testISOSessionReaderAndExtraction() async throws {
        // 1. Joliet Windows IMAPI2 `;1` version suffix stripping
        let imapiName = "示例文档 - 副本.zip;1"
        var utf16BE = Data()
        for unit in imapiName.utf16 {
            utf16BE.append(UInt8((unit >> 8) & 0xFF))
            utf16BE.append(UInt8(unit & 0xFF))
        }
        try assertEqual(ISOSessionReader.decodeJolietFilename(utf16BE), "示例文档 - 副本.zip", "Must strip Windows IMAPI2 ;1 suffix from Joliet names")
        try assertEqual(ISOSessionReader.stripISOVersionSuffix("README.;1", stripTrailingDot: true), "README")
        try assertEqual(ISOSessionReader.stripISOVersionSuffix("notes;final.txt", stripTrailingDot: false), "notes;final.txt", "Non-numeric semicolons inside filename must be preserved")

        // 2. Multi-session latest-session reading & extraction
        guard let xorriso = ToolchainDetector.detect().xorrisoPath else {
            print("      xorriso unavailable, skipping multi-session reader test")
            return
        }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeckReaderTest-\(UUID().uuidString)", isDirectory: true)
        let s1Dir = work.appendingPathComponent("s1", isDirectory: true)
        let s2Dir = work.appendingPathComponent("s2", isDirectory: true)
        try fm.createDirectory(at: s1Dir.appendingPathComponent("文档"), withIntermediateDirectories: true)
        try fm.createDirectory(at: s2Dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let file1Bytes = Data("第一区段中文内容 12345".utf8)
        let file2Bytes = Data(repeating: 0x5A, count: 600_000) // > 256 KB chunked read test
        try file1Bytes.write(to: s1Dir.appendingPathComponent("文档/旧报告.txt"))
        try file2Bytes.write(to: s2Dir.appendingPathComponent("新增归档资料.zip"))

        let s1ISO = work.appendingPathComponent("s1.iso")
        let mk1 = try SubprocessTracker.shared.runSync(
            executablePath: "/usr/bin/hdiutil",
            arguments: ["makehybrid", "-iso", "-joliet", "-default-volume-name", "MULTI_DISC", "-o", s1ISO.path, s1Dir.path],
            timeoutSeconds: 60
        )
        try assertEqual(mk1.terminationStatus, 0, "Create Session 1 ISO")

        let s1Data = try Data(contentsOf: s1ISO)
        let s2StartLBA = UInt64(s1Data.count / 2048 + 32)
        let s2ISO = work.appendingPathComponent("s2.iso")
        try await BurnEngine.createMergedSessionImage(
            previousDeviceOrImage: s1ISO,
            offsets: MultiSessionOffsets(previousSessionStartLBA: 0, nextWritableLBA: s2StartLBA),
            volumeName: "MULTI_DISC",
            stagedDirectory: s2Dir,
            outputISO: s2ISO,
            xorrisoPath: xorriso
        )

        var combined = s1Data
        combined.append(Data(count: Int(s2StartLBA) * 2048 - combined.count))
        combined.append(try Data(contentsOf: s2ISO))
        let discISO = work.appendingPathComponent("combined.iso")
        try combined.write(to: discISO)

        // Session 1 listing sees only "文档"; Session 2 listing sees BOTH "文档" and "新增归档资料.zip"
        let s1List = try ISOSessionReader.listTopLevelEntries(url: discISO, sessionStartLBA: 0)
        try assertEqual(s1List.entries.map(\.name), ["文档"])

        let s2List = try ISOSessionReader.listTopLevelEntries(url: discISO, sessionStartLBA: s2StartLBA)
        try assertEqual(s2List.entries.map(\.name), ["文档", "新增归档资料.zip"])
        try assertEqual(s2List.entries.first(where: { $0.name == "新增归档资料.zip" })?.sizeBytes, UInt64(file2Bytes.count))

        // Extract single file directly from Session 2
        let extractedZip = work.appendingPathComponent("out.zip")
        try ISOSessionReader.extractEntry(
            from: discISO,
            sessionStartLBA: s2StartLBA,
            relativePath: "新增归档资料.zip",
            to: extractedZip
        )
        try assertEqual(try Data(contentsOf: extractedZip), file2Bytes, "Chunked multi-session file extraction must match byte-for-byte")

        // Extract ALL entries (spanning Session 1 + Session 2 extents!)
        let extractedAll = work.appendingPathComponent("all-out", isDirectory: true)
        try ISOSessionReader.extractAllEntries(
            from: discISO,
            sessionStartLBA: s2StartLBA,
            to: extractedAll
        )
        try assertEqual(try Data(contentsOf: extractedAll.appendingPathComponent("文档/旧报告.txt")), file1Bytes)
        try assertEqual(try Data(contentsOf: extractedAll.appendingPathComponent("新增归档资料.zip")), file2Bytes)
    }

    static func testSubfolderAndBatchClipboard() async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeckBrowserTest-\(UUID().uuidString)", isDirectory: true)
        let srcDir = work.appendingPathComponent("src", isDirectory: true)
        let subDir = srcDir.appendingPathComponent("项目/2026报表", isDirectory: true)
        try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let aBytes = Data("季度汇总 A".utf8)
        let bBytes = Data("季度汇总 B".utf8)
        try aBytes.write(to: subDir.appendingPathComponent("一季度.txt"))
        try bBytes.write(to: subDir.appendingPathComponent("二季度.txt"))

        let isoURL = work.appendingPathComponent("nested.iso")
        let mk = try SubprocessTracker.shared.runSync(
            executablePath: "/usr/bin/hdiutil",
            arguments: ["makehybrid", "-iso", "-joliet", "-default-volume-name", "NESTED", "-o", isoURL.path, srcDir.path],
            timeoutSeconds: 60
        )
        try assertEqual(mk.terminationStatus, 0)

        // 1. Subfolder listing via ISOSessionReader.listEntries(directoryPath:)
        let rootList = try ISOSessionReader.listEntries(url: isoURL, sessionStartLBA: 0, directoryPath: "")
        try assertEqual(rootList.entries.map(\.name), ["项目"])
        let l1List = try ISOSessionReader.listEntries(url: isoURL, sessionStartLBA: 0, directoryPath: "项目")
        try assertEqual(l1List.entries.map(\.name), ["2026报表"])
        let l2List = try ISOSessionReader.listEntries(url: isoURL, sessionStartLBA: 0, directoryPath: "项目/2026报表")
        try assertEqual(l2List.entries.map(\.name).sorted(), ["一季度.txt", "二季度.txt"])
        try assertEqual(l2List.entries.first(where: { $0.name == "一季度.txt" })?.relativePath, "项目/2026报表/一季度.txt")

        // 2. Multi-item batch export & clipboard materialization on a mounted source directory
        let mountedDrive = DriveInfo(
            id: "mock-mounted",
            name: "Mounted Drive",
            source: "IOKit",
            media: MediaInfo(state: .present, mediaType: "DVD+R", mediaClass: .dvd, volumePath: srcDir.path)
        )
        let batchDest = work.appendingPathComponent("batch-out", isDirectory: true)
        let exported = try await BurnEngine.extractDiscEntries(
            drive: mountedDrive,
            entries: l2List.entries,
            toDirectory: batchDest
        ) { _ in }
        try assertEqual(exported.count, 2)
        try assertEqual(try Data(contentsOf: batchDest.appendingPathComponent("一季度.txt")), aBytes)
        try assertEqual(try Data(contentsOf: batchDest.appendingPathComponent("二季度.txt")), bBytes)

        let clipURLs = try await BurnEngine.materializeEntriesForClipboard(
            drive: mountedDrive,
            entries: l2List.entries,
            cacheRoot: work.appendingPathComponent("clip-cache", isDirectory: true)
        ) { _ in }
        try assertEqual(clipURLs.count, 2)
        try assertEqual(clipURLs.map(\.lastPathComponent).sorted(), ["一季度.txt", "二季度.txt"])
    }

    static func testSparseMetadataMirrorMerge() async throws {
        guard let xorriso = ToolchainDetector.detect().xorrisoPath else {
            print("      xorriso unavailable, skipping sparse mirror merge test")
            return
        }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeckSparseTest-\(UUID().uuidString)", isDirectory: true)
        let s1Dir = work.appendingPathComponent("s1", isDirectory: true)
        let s2Dir = work.appendingPathComponent("s2", isDirectory: true)
        let s3Dir = work.appendingPathComponent("s3", isDirectory: true)
        try fm.createDirectory(at: s1Dir.appendingPathComponent("资料"), withIntermediateDirectories: true)
        try fm.createDirectory(at: s2Dir.appendingPathComponent("资料"), withIntermediateDirectories: true)
        try fm.createDirectory(at: s3Dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let d1 = Data("Session 1 Payload".utf8)
        let d2 = Data("Session 2 Windows Append".utf8)
        let d3 = Data("Session 3 Mac Sparse Mirror Append".utf8)
        try d1.write(to: s1Dir.appendingPathComponent("资料/第一批.txt"))
        try d2.write(to: s2Dir.appendingPathComponent("资料/第二批.txt"))
        try d3.write(to: s3Dir.appendingPathComponent("第三批.txt"))
        // xorriso can consolidate different zero-length file addresses on the next import.
        try Data().write(to: s1Dir.appendingPathComponent("空白一.txt"))
        try Data().write(to: s2Dir.appendingPathComponent("资料/空白二.txt"))

        let s1ISO = work.appendingPathComponent("s1.iso")
        let mk1 = try SubprocessTracker.shared.runSync(
            executablePath: "/usr/bin/hdiutil",
            arguments: ["makehybrid", "-iso", "-joliet", "-default-volume-name", "SPARSE_TEST", "-o", s1ISO.path, s1Dir.path],
            timeoutSeconds: 60
        )
        try assertEqual(mk1.terminationStatus, 0)

        let s1Data = try Data(contentsOf: s1ISO)
        let s2Start = UInt64(s1Data.count / 2048 + 32)
        let s2ISO = work.appendingPathComponent("s2.iso")
        try await BurnEngine.createMergedSessionImage(
            previousDeviceOrImage: s1ISO,
            offsets: MultiSessionOffsets(previousSessionStartLBA: 0, nextWritableLBA: s2Start),
            volumeName: "SPARSE_TEST",
            stagedDirectory: s2Dir,
            outputISO: s2ISO,
            xorrisoPath: xorriso,
            forceSparseMirror: true
        )

        var disc2 = s1Data
        disc2.append(Data(count: Int(s2Start) * 2048 - disc2.count))
        disc2.append(try Data(contentsOf: s2ISO))
        let disc2URL = work.appendingPathComponent("disc2.iso")
        try disc2.write(to: disc2URL)

        // Now append Session 3 via forceSparseMirror: true from Session 2 (prevStart > 0)!
        let s3Start = UInt64(disc2.count / 2048 + 32)
        let s3ISO = work.appendingPathComponent("s3.iso")
        try await BurnEngine.createMergedSessionImage(
            previousDeviceOrImage: disc2URL,
            offsets: MultiSessionOffsets(previousSessionStartLBA: s2Start, nextWritableLBA: s3Start),
            volumeName: "SPARSE_TEST",
            stagedDirectory: s3Dir,
            outputISO: s3ISO,
            xorrisoPath: xorriso,
            forceSparseMirror: true
        )

        var disc3 = disc2
        disc3.append(Data(count: Int(s3Start) * 2048 - disc3.count))
        disc3.append(try Data(contentsOf: s3ISO))
        let disc3URL = work.appendingPathComponent("disc3.iso")
        try disc3.write(to: disc3URL)

        // Verify ALL 3 sessions' files are readable & byte-identical from Session 3!
        let outDir = work.appendingPathComponent("verify-s3", isDirectory: true)
        try ISOSessionReader.extractAllEntries(from: disc3URL, sessionStartLBA: s3Start, to: outDir)
        try assertEqual(try Data(contentsOf: outDir.appendingPathComponent("资料/第一批.txt")), d1)
        try assertEqual(try Data(contentsOf: outDir.appendingPathComponent("资料/第二批.txt")), d2)
        try assertEqual(try Data(contentsOf: outDir.appendingPathComponent("第三批.txt")), d3)
        try assertEqual(try Data(contentsOf: outDir.appendingPathComponent("空白一.txt")), Data())
        try assertEqual(try Data(contentsOf: outDir.appendingPathComponent("资料/空白二.txt")), Data())
    }

    static func testSubprocessTrackerAndDriveGate() throws {
        // 1. Timeout terminates slow process cleanly without hanging
        let start = Date()
        let timedOut = try SubprocessTracker.shared.runSync(
            executablePath: "/bin/sleep",
            arguments: ["10"],
            timeoutSeconds: 0.4
        )
        let elapsed = Date().timeIntervalSince(start)
        try assertTrue(timedOut.timedOut, "Slow subprocess must time out cleanly")
        try assertTrue(elapsed < 4.0, "Timeout should complete promptly, took \(elapsed)s")

        // 2. Output larger than pipe buffer (> 256 KB) must drain without deadlocking
        let largeOut = try SubprocessTracker.shared.runSync(
            executablePath: "/usr/bin/yes",
            arguments: ["discdeck-pipe-test"],
            timeoutSeconds: 0.3,
            captureStdout: true,
            captureStderr: false,
            maxOutputBytes: 128 * 1024
        )
        try assertTrue(largeOut.timedOut, "Infinite stdout producer must terminate at timeout")
        try assertEqual(largeOut.stdout.count, 128 * 1024, "Bounded output capture must cap cleanly without OOM")

        // 3. DriveIOGate mutual exclusion
        let token = DriveIOGate.shared.tryAcquire(driveID: "unit-test-drive", kind: .burn)
        try assertTrue(token != nil, "First acquire should succeed")
        try assertTrue(DriveIOGate.shared.tryAcquire(driveID: "unit-test-drive", kind: .probe) == nil, "Probe must not acquire busy drive")
        do {
            _ = try DriveIOGate.shared.acquire(driveID: "unit-test-drive", kind: .eject, waitForProbeSeconds: 0.1)
            throw AssertionFailure(description: "Eject must fail while burn holds drive")
        } catch BurnEngineError.driveBusy {
            // Expected
        }
        DriveIOGate.shared.release(driveID: "unit-test-drive", token: token!)
        let afterRelease = DriveIOGate.shared.tryAcquire(driveID: "unit-test-drive", kind: .probe)
        try assertTrue(afterRelease != nil, "Acquire must succeed after release")
        DriveIOGate.shared.release(driveID: "unit-test-drive", token: afterRelease!)
    }

    static func testUDFFalsePositiveGuard() throws {
        // Random compressed payload at LBA 256 starting with bytes 0x02 0x00 MUST NOT trigger hasUDF
        let sectorSize = 2048
        var data = Data(count: 260 * sectorSize)
        // Put valid ISO 9660 PVD at LBA 16
        data[16 * sectorSize + 0] = 1
        for (i, b) in "CD001".utf8.enumerated() { data[16 * sectorSize + 1 + i] = b }
        // Put random 0x02 0x00 bytes (with non-zero invalid tag checksum/location) at LBA 256
        data[256 * sectorSize + 0] = 0x02
        data[256 * sectorSize + 1] = 0x00
        data[256 * sectorSize + 2] = 0xFF
        data[256 * sectorSize + 3] = 0xAA

        let analysis = OpticalFormatInspector.inspect(data: data)
        try assertTrue(analysis.hasISO9660, "ISO 9660 must be detected")
        try assertTrue(!analysis.hasUDF, "Random 0x02 0x00 bytes at LBA 256 must NOT falsely trigger hasUDF")
    }

    static func testISOAndUDFRegressionGuards() async throws {
        // 1. Multi-session degraded read MUST block backupDiscToISO instead of silently exporting Session 1
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeckRegTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let degradedMedia = MediaInfo(
            state: .present, mediaType: "DVD+R", mediaClass: .dvd,
            sessionCount: 3, volumePath: work.path, latestSessionReadFailed: true
        )
        do {
            _ = try await BurnEngine.backupDiscToISO(media: degradedMedia, destinationURL: work.appendingPathComponent("degraded.iso")) { _ in }
            throw AssertionFailure(description: "Degraded multi-session disc must block backupDiscToISO")
        } catch BurnEngineError.commandFailed(let msg) {
            try assertTrue(msg.contains("最新区段"), "Expected latest-session block message, got: \(msg)")
        }

        // 2. Read-only drive reading unmounted raw-session disc classifies as .readOnly (not .readOnlyDrive)
        let unmountedRawAppendable = MediaInfo(
            state: .present, mediaType: "BD-R", mediaClass: .bluRay,
            isBlank: false, isAppendable: true, volumePath: nil, usesRawSessionReader: true
        )
        try assertEqual(DiscDiagnosisEngine.classify(media: unmountedRawAppendable, canWriteDrive: false), .readOnly)

        // 3. closedSessionCount excludes trailing open append track
        let threeClosedPlusOpen = MediaInfo(
            state: .present, mediaType: "DVD+R", mediaClass: .dvd,
            isAppendable: true, sessionCount: 4,
            tracks: [
                TrackInfo(sessionNumber: 1, trackNumber: 1, startLBA: 0, trackSizeBlocks: 2544, isOpen: false, damageKnown: true),
                TrackInfo(sessionNumber: 2, trackNumber: 2, startLBA: 4592, trackSizeBlocks: 22496, isOpen: false, damageKnown: true),
                TrackInfo(sessionNumber: 3, trackNumber: 3, startLBA: 29136, trackSizeBlocks: 22496, isOpen: false, damageKnown: true),
                TrackInfo(sessionNumber: 4, trackNumber: 4, startLBA: 53680, trackSizeBlocks: 2241424, nextWritableAddress: 53680, isOpen: true, isBlankTrack: true, damageKnown: true, blankKnown: true)
            ]
        )
        try assertEqual(threeClosedPlusOpen.closedSessionCount, 3)

        // 4. Extreme sessionStartLBA must not overflow in OpticalFormatInspector or ISOSessionReader
        let extremeAnalysis = OpticalFormatInspector.inspect(data: Data(count: 4096), sessionStartLBA: UInt64.max - 2)
        try assertTrue(extremeAnalysis.inspectionError != nil, "Extreme sessionStartLBA must return inspectionError without crashing")

        // 4b. DiscRecording kDRUserCanceledErr (0x80020066 > Int32.max) & NaN/-1 progress must NEVER trap
        try assertTrue(BurnEngine.isDRUserCanceledError(NSNumber(value: Int64(0x8002_0066))), "Unsigned 0x80020066 must match kDRUserCanceledErr without crashing")
        try assertTrue(BurnEngine.isDRUserCanceledError(NSNumber(value: Int32(bitPattern: 0x8002_0066))), "Signed Int32 bitPattern must match kDRUserCanceledErr without crashing")
        try assertTrue(!BurnEngine.isDRUserCanceledError(NSNumber(value: Int32(-2147352576))), "Other DR errors must not match kDRUserCanceledErr")
        try assertTrue(!BurnEngine.isDRUserCanceledError(nil), "nil error code must not match")
        try assertEqual(BurnEngine.sanitizeProgressFraction(-1.0), nil, "Indeterminate -1.0 progress sentinel must map to nil")
        try assertEqual(BurnEngine.sanitizeProgressFraction(.nan), nil, "NaN progress must map to nil")
        try assertEqual(BurnEngine.sanitizeProgressFraction(.infinity), nil, "Infinity progress must map to nil")
        try assertEqual(BurnEngine.sanitizeProgressFraction(0.5), 0.5)
        try assertEqual(BurnEngine.sanitizeProgressFraction(1.2), 1.0)

        // 5. Synthetic ISO directory tests: Associated File skipping, Extended Attribute LBA shift,
        //    multi-version deduplication (;1 vs ;2), Interleave rejection, Case-collision rejection, El Torito guard
        func makeDirectoryRecord(
            name: String,
            lba: UInt32,
            length: UInt32,
            flags: UInt8 = 0,
            eaLength: UInt8 = 0,
            fileUnit: UInt8 = 0,
            interleaveGap: UInt8 = 0
        ) -> Data {
            let nameBytes = Array(name.utf8)
            var recLen = 33 + nameBytes.count
            if recLen % 2 != 0 { recLen += 1 }
            var rec = Data(count: recLen)
            rec[0] = UInt8(recLen)
            rec[1] = eaLength
            rec[2] = UInt8(lba & 0xFF); rec[3] = UInt8((lba >> 8) & 0xFF); rec[4] = UInt8((lba >> 16) & 0xFF); rec[5] = UInt8((lba >> 24) & 0xFF)
            rec[10] = UInt8(length & 0xFF); rec[11] = UInt8((length >> 8) & 0xFF); rec[12] = UInt8((length >> 16) & 0xFF); rec[13] = UInt8((length >> 24) & 0xFF)
            rec[25] = flags
            rec[26] = fileUnit
            rec[27] = interleaveGap
            rec[32] = UInt8(nameBytes.count)
            for (i, b) in nameBytes.enumerated() { rec[33 + i] = b }
            return rec
        }

        func buildSyntheticISO(rootRecords: [Data], payloads: [Int: Data], includeElTorito: Bool = false) -> Data {
            let sectorSize = 2048
            var img = Data(count: 40 * sectorSize)
            // PVD at LBA 16
            let pvdOff = 16 * sectorSize
            img[pvdOff] = 1
            for (i, b) in "CD001".utf8.enumerated() { img[pvdOff + 1 + i] = b }
            img[pvdOff + 80] = 40 // volume space blocks = 40
            // Root dir record at PVD offset 156 (extent LBA 20, len 2048)
            img[pvdOff + 156] = 34
            img[pvdOff + 158] = 20
            img[pvdOff + 166] = 0; img[pvdOff + 167] = 8 // 2048 LE
            img[pvdOff + 181] = 2 // dir flag
            // Optional El Torito Boot Record at LBA 17
            let termLBA: Int
            if includeElTorito {
                let bootOff = 17 * sectorSize
                img[bootOff] = 0
                for (i, b) in "CD001".utf8.enumerated() { img[bootOff + 1 + i] = b }
                for (i, b) in "EL TORITO SPECIFICATION".utf8.enumerated() { img[bootOff + 7 + i] = b }
                termLBA = 18
            } else {
                termLBA = 17
            }
            img[termLBA * sectorSize] = 255
            for (i, b) in "CD001".utf8.enumerated() { img[termLBA * sectorSize + 1 + i] = b }

            var cursor = 20 * sectorSize
            for rec in rootRecords {
                img.replaceSubrange(cursor..<(cursor + rec.count), with: rec)
                cursor += rec.count
            }
            for (lba, data) in payloads {
                let base = lba * sectorSize
                img.replaceSubrange(base..<(base + data.count), with: data)
            }
            return img
        }

        // 5a. Associated File skipped + EA Record shifts data LBA + Version ;2 wins over ;1
        let rsrcFork = Data("MAC_RSRC_FORK".utf8)
        let v1Data = Data("OLD_V1".utf8)
        let eaData = Data("EA_HDR".utf8)
        let v2Data = Data("REAL_V2_PAYLOAD".utf8)
        let iso5a = buildSyntheticISO(
            rootRecords: [
                makeDirectoryRecord(name: "DOC.TXT;1", lba: 22, length: UInt32(rsrcFork.count), flags: 0x04), // Associated File (must skip!)
                makeDirectoryRecord(name: "DOC.TXT;1", lba: 23, length: UInt32(v1Data.count), flags: 0x00),
                makeDirectoryRecord(name: "DOC.TXT;2", lba: 24, length: UInt32(v2Data.count), flags: 0x00, eaLength: 1) // EA at 24, Data at 25!
            ],
            payloads: [22: rsrcFork, 23: v1Data, 24: eaData, 25: v2Data]
        )
        let iso5aURL = work.appendingPathComponent("ea-assoc-ver.iso")
        try iso5a.write(to: iso5aURL)
        let list5a = try ISOSessionReader.listTopLevelEntries(url: iso5aURL, sessionStartLBA: 0)
        try assertEqual(list5a.entries.map(\.name), ["DOC.TXT"], "Associated file and older ;1 version must not duplicate")
        let out5a = work.appendingPathComponent("doc-v2.txt")
        try ISOSessionReader.extractEntry(from: iso5aURL, sessionStartLBA: 0, relativePath: "DOC.TXT", to: out5a)
        try assertEqual(try Data(contentsOf: out5a), v2Data, "Must skip Associated File, pick ;2, and apply EA record LBA +1 offset")

        // 5b. Interleaved file must throw instead of silently returning corrupt data
        let isoInterleaved = buildSyntheticISO(
            rootRecords: [makeDirectoryRecord(name: "INTER.BIN;1", lba: 22, length: 16, fileUnit: 1, interleaveGap: 1)],
            payloads: [22: Data(repeating: 0x11, count: 16)]
        )
        let isoInterURL = work.appendingPathComponent("interleaved.iso")
        try isoInterleaved.write(to: isoInterURL)
        do {
            _ = try ISOSessionReader.listTopLevelEntries(url: isoInterURL, sessionStartLBA: 0)
            throw AssertionFailure(description: "Interleaved ISO file must fail explicitly")
        } catch BurnEngineError.commandFailed(let msg) {
            try assertTrue(msg.contains("交错"), "Expected interleave error, got: \(msg)")
        }

        // 5c. Case-insensitive collision on APFS must throw instead of silently overwriting
        let isoCollision = buildSyntheticISO(
            rootRecords: [
                makeDirectoryRecord(name: "Readme.txt;1", lba: 22, length: 4),
                makeDirectoryRecord(name: "README.TXT;1", lba: 23, length: 4)
            ],
            payloads: [22: Data("aaaa".utf8), 23: Data("bbbb".utf8)]
        )
        let isoCollURL = work.appendingPathComponent("collision.iso")
        try isoCollision.write(to: isoCollURL)
        do {
            try ISOSessionReader.extractAllEntries(from: isoCollURL, sessionStartLBA: 0, to: work.appendingPathComponent("coll-out", isDirectory: true))
            throw AssertionFailure(description: "Case-insensitive sibling collision must not silently overwrite")
        } catch BurnEngineError.commandFailed(let msg) {
            try assertTrue(msg.contains("大小写"), "Expected case collision error, got: \(msg)")
        }

        // 5d. El Torito bootable disc must be rejected by createSparseMetadataMirror
        let isoElTorito = buildSyntheticISO(
            rootRecords: [makeDirectoryRecord(name: "BOOT.CAT;1", lba: 22, length: 4)],
            payloads: [22: Data("boot".utf8)],
            includeElTorito: true
        )
        let isoBootURL = work.appendingPathComponent("eltorito.iso")
        try isoElTorito.write(to: isoBootURL)
        do {
            _ = try ISOSessionReader.createSparseMetadataMirror(
                fromRawDevice: isoBootURL,
                previousSessionStartLBA: 0,
                nextWritableLBA: 40,
                destinationURL: work.appendingPathComponent("boot-mirror.iso")
            )
            throw AssertionFailure(description: "El Torito bootable disc must be rejected for append")
        } catch BurnEngineError.burnFailed(let msg) {
            try assertTrue(msg.contains("El Torito"), "Expected El Torito rejection, got: \(msg)")
        }

        // 5e. An empty file has no payload address to preserve. Size, type, names,
        // and the addresses of all non-empty historical files must still match.
        let empty = makeDirectoryRecord(name: "EMPTY.TXT;1", lba: 22, length: 0)
        let file = makeDirectoryRecord(name: "KEEP.TXT;1", lba: 23, length: 1)
        let before = work.appendingPathComponent("empty-before.iso")
        try buildSyntheticISO(rootRecords: [empty, file], payloads: [23: Data([42])]).write(to: before)
        let noAdditions = work.appendingPathComponent("no-additions", isDirectory: true)
        try fm.createDirectory(at: noAdditions, withIntermediateDirectories: false)
        func verifyHistory(_ records: [Data]) throws {
            var track = buildSyntheticISO(rootRecords: records, payloads: [:])
            track[16 * 2048 + 158] = 60 // Local sector 20 in a new track starting at LBA 40.
            let output = work.appendingPathComponent("empty-merged.iso")
            try track.write(to: output)
            try ISOSessionReader.verifyMergedTrack(previousImageOrDevice: before, outputISO: output,
                offsets: MultiSessionOffsets(previousSessionStartLBA: 0, nextWritableLBA: 40),
                stagedDirectory: noAdditions, preferJolietImport: false)
        }
        try verifyHistory([makeDirectoryRecord(name: "EMPTY.TXT;1", lba: 23, length: 0), file])
        let rejectedHistories = [
            [file],
            [makeDirectoryRecord(name: "EMPTY.TXT;1", lba: 23, length: 1), file],
            [empty, makeDirectoryRecord(name: "KEEP.TXT;1", lba: 24, length: 1)],
            [empty, makeDirectoryRecord(name: "KEEP.TXT;1", lba: 23, length: 0)]
        ]
        for records in rejectedHistories {
            do {
                try verifyHistory(records)
                throw AssertionFailure(description: "Changed historical file was accepted")
            } catch BurnEngineError.burnFailed { }
        }

        // 6. Joliet long filename (> 64 chars) + Emoji survives multi-session append & independent verifyMergedTrack
        if let xorriso = ToolchainDetector.detect().xorrisoPath {
            let s1Dir = work.appendingPathComponent("long-s1", isDirectory: true)
            let s2Dir = work.appendingPathComponent("long-s2", isDirectory: true)
            try fm.createDirectory(at: s1Dir, withIntermediateDirectories: true)
            try fm.createDirectory(at: s2Dir, withIntermediateDirectories: true)
            try Data("base".utf8).write(to: s1Dir.appendingPathComponent("base.txt"))

            let longEmojiName = "2026年度跨平台多区段超长文件名测试_ABCDEFGHIJKLMNOPQRSTUVWXYZ_0123456789_🎉.txt"
            let longPayload = Data("Joliet long UTF-16BE emoji payload".utf8)
            try longPayload.write(to: s2Dir.appendingPathComponent(longEmojiName))

            let s1ISO = work.appendingPathComponent("long-s1.iso")
            let mk1 = try SubprocessTracker.shared.runSync(
                executablePath: "/usr/bin/hdiutil",
                arguments: ["makehybrid", "-iso", "-joliet", "-default-volume-name", "LONG_TEST", "-o", s1ISO.path, s1Dir.path],
                timeoutSeconds: 60
            )
            try assertEqual(mk1.terminationStatus, 0)

            let s1Bytes = try Data(contentsOf: s1ISO)
            let s2LBA = UInt64(s1Bytes.count / 2048 + 32)
            let s2ISO = work.appendingPathComponent("long-s2.iso")
            try await BurnEngine.createMergedSessionImage(
                previousDeviceOrImage: s1ISO,
                offsets: MultiSessionOffsets(previousSessionStartLBA: 0, nextWritableLBA: s2LBA),
                volumeName: "LONG_TEST",
                stagedDirectory: s2Dir,
                outputISO: s2ISO,
                xorrisoPath: xorriso,
                forceSparseMirror: true
            )

            var combined = s1Bytes
            combined.append(Data(count: Int(s2LBA) * 2048 - combined.count))
            combined.append(try Data(contentsOf: s2ISO))
            let combinedURL = work.appendingPathComponent("long-combined.iso")
            try combined.write(to: combinedURL)

            let listing = try ISOSessionReader.listTopLevelEntries(url: combinedURL, sessionStartLBA: s2LBA)
            try assertTrue(listing.entries.contains(where: { $0.name == longEmojiName }), "Long Joliet UTF-16BE + Emoji filename must survive intact, got: \(listing.entries.map(\.name))")
            let readback = work.appendingPathComponent("long-readback.txt")
            try ISOSessionReader.extractEntry(from: combinedURL, sessionStartLBA: s2LBA, relativePath: longEmojiName, to: readback)
            try assertEqual(try Data(contentsOf: readback), longPayload)
        }
    }

    static func testUDFSpecCodecsAndStrictVerification() throws {
        // 1. ECMA-167 / OSTA UDF CRC-ITU-T (polynomial 0x1021, init 0x0000) standard test vector
        let vector = Data("123456789".utf8)
        try assertEqual(UDFSpec.crc16(vector, start: 0, length: vector.count), 0x31C3, "CRC-ITU-T XMODEM vector")

        // 2. Strict Descriptor Tag verification (ECMA-167 §3/7.2 checksum, CRC, location & serial checks)
        var avdp = UDFSpec.buildAVDP(
            location: 256,
            mainVDS: UDFSpec.ExtentAd(length: 32768, location: 32),
            reserveVDS: UDFSpec.ExtentAd(length: 32768, location: 48),
            serialNumber: 7
        )
        let parsed = UDFSpec.parseAndVerifyTag(avdp, expectedTagID: .anchorVolumeDescriptorPointer, expectedLocation: 256)
        try assertTrue(parsed != nil, "Valid AVDP tag must pass verification")
        try assertEqual(parsed?.tagSerialNumber, 7, "AVDP serialNumber must round-trip")
        try assertTrue(UDFSpec.parseAndVerifyTag(avdp, expectedTagID: .anchorVolumeDescriptorPointer, expectedLocation: 257) == nil, "Mismatched TagLocation must fail")
        try assertTrue(UDFSpec.parseAndVerifyTag(avdp, expectedTagID: .primaryVolumeDescriptor, expectedLocation: 256) == nil, "Mismatched TagID must fail")
        // Flip a payload byte -> CRC mismatch must fail
        avdp[20] ^= 0x01
        try assertTrue(UDFSpec.parseAndVerifyTag(avdp, expectedTagID: .anchorVolumeDescriptorPointer, expectedLocation: 256) == nil, "Corrupted CRC must fail")

        // 3. OSTA CS0 8-bit ASCII & 16-bit Unicode / Chinese / Emoji round-trip
        for sample in ["DISCDECK_2026", "项目资料-中文.txt", "2026归档🎉🚀"] {
            let cs0 = UDFSpec.encodeCS0(sample, maxBytes: 254)
            try assertEqual(UDFSpec.decodeCS0(cs0), sample, "CS0 round-trip for \(sample)")
            let dstr = UDFSpec.encodeDString(sample, length: 128)
            try assertEqual(dstr.count, 128, "DString length must be exact")
            try assertEqual(UDFSpec.decodeDString(dstr, offset: 0, length: 128), sample, "DString round-trip for \(sample)")
        }

        // 4. Timestamp round-trip (1-second precision)
        let now = Date(timeIntervalSince1970: 1_796_980_000)
        let encodedTS = UDFSpec.encodeTimestamp(now)
        try assertEqual(encodedTS.count, 12)
        guard let decodedTS = UDFSpec.decodeTimestamp(encodedTS, offset: 0) else {
            throw AssertionFailure(description: "Timestamp decode returned nil")
        }
        try assertTrue(abs(decodedTS.timeIntervalSince1970 - now.timeIntervalSince1970) <= 1.0, "Timestamp round-trip")
    }

    static func testConvertedRW() throws {
        var media = MediaInfo(state: .present, mediaType: "DVD-RW", mediaClass: .dvd,
                              isErasable: true, volumeIsReadOnly: false, deepProbeCompleted: true)
        try assertEqual(DiscDiagnosisEngine.classify(media: media), .writableUDF)
        media.isAppendable = true
        try assertEqual(DiscDiagnosisEngine.classify(media: media), .writableUDF)
        media.volumeIsReadOnly = true
        try assertEqual(DiscDiagnosisEngine.classify(media: media), .appendable)
        media.isBlank = true
        try assertEqual(DiscDiagnosisEngine.classify(media: media), .blankWritable)
    }

    static func testUDFConflictChoices() throws {
        let fm = FileManager.default
        let work = try revivalWorkDirectory()
        defer { try? fm.removeItem(at: work) }
        let original = work.appendingPathComponent("original.img")
        let old = Data("before".utf8), new = Data("after".utf8)
        let first = try UDFLiveSessionBuilder.buildInitialVATSession(volumeName: "OLD", mediaCapacityBlocks: 16384,
            mutations: [.addOrReplaceData(relativePath: "Photos/One.txt", data: old),
                        .addOrReplaceData(relativePath: "Report.txt", data: old)], outputURL: original)
        let nwa = first.lastRecordedLBA + 65
        let input = work.appendingPathComponent("input.txt")
        try new.write(to: input)
        let changes: [UDFLiveMutation] = [
            .addOrReplaceFile(relativePath: "Photos/One.txt", sourceURL: input),
            .addOrReplaceFile(relativePath: "report.txt", sourceURL: input),
            .addOrReplaceFile(relativePath: "report 2.txt", sourceURL: input)
        ]
        let expected = UDFNameConflicts(paths: ["Photos/One.txt", "report.txt"])
        func build(_ policy: UDFConflictPolicy, _ changes: [UDFLiveMutation], _ output: URL) throws -> UDFBuildResult {
            try UDFLiveSessionBuilder.buildIncrementalVATSession(previousBackend: RawSectorReaderBackend(url: original),
                conflictPolicy: policy, previousSessionStartLBA: 0, previousLastRecordedLBA: first.lastRecordedLBA,
                nextWritableLBA: nwa, mutations: changes, outputURL: output)
        }
        for policy in [UDFConflictPolicy.ask, .replace(UDFNameConflicts(paths: ["report.txt"]))] {
            let blocked = work.appendingPathComponent("blocked.img")
            do {
                _ = try build(policy, changes, blocked)
                throw AssertionFailure(description: "Unapproved overwrite reached image emission")
            } catch let conflict as UDFNameConflicts {
                try assertEqual(conflict, expected)
                try assertTrue(!fm.fileExists(atPath: blocked.path))
            }
        }
        for (index, policy) in [UDFConflictPolicy.keepBoth, .replace(expected), .ask].enumerated() {
            let delta = work.appendingPathComponent("delta\(index)")
            let merged = work.appendingPathComponent("disc\(index)")
            let files = work.appendingPathComponent("files\(index)")
            let result = try build(policy, index == 2 ? [.setVolumeLabel("NEW")] : changes, delta)
            try fm.copyItem(at: original, to: merged)
            try patchImage(merged, atLBA: nwa, withContentsOf: delta)
            try UDFSessionReader.extractAllEntries(from: merged, sessionStartLBA: nwa,
                lastRecordedLBA: result.lastRecordedLBA, to: files)
            func bytes(_ path: String) throws -> Data { try Data(contentsOf: files.appendingPathComponent(path)) }
            try assertEqual(try bytes("Photos/One.txt"), index == 1 ? new : old)
            try assertEqual(try bytes(index == 1 ? "report.txt" : "Report.txt"), index == 1 ? new : old)
            if index == 0 {
                try assertEqual(try bytes("Photos/One 2.txt"), new)
                try assertEqual(try bytes("report 2.txt"), new)
                try assertEqual(try bytes("report 3.txt"), new)
            }
            if index == 2 {
                let history = try UDFSessionReader.inspectVATHistory(url: merged, sessionStartLBA: nwa,
                    lastRecordedLBA: result.lastRecordedLBA)
                try assertEqual(history.map(\.volumeName), ["NEW", "OLD"])
            }
        }
    }

    static func testLiveUDFVATMultiSessionChainAndHistory() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeck-UDF-VAT-3S-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let bigPayload = Data((0..<66_560).map { UInt8($0 & 0xFF) }) // 65 KiB binary from Session 1
        let s1Text = Data("Session 1 original content\n".utf8)
        let s2Updated = Data("Session 2 overwritten content\n".utf8)
        let s3Chinese = Data("第三区段中文与Emoji内容🎉\n".utf8)

        let discURL = work.appendingPathComponent("disc_3sess.img")
        let s1 = try UDFLiveSessionBuilder.buildInitialVATSession(
            volumeName: "LIVE_S1",
            mediaCapacityBlocks: 16_384,
            mutations: [
                .addOrReplaceData(relativePath: "big.bin", data: bigPayload),
                .addOrReplaceData(relativePath: "note.txt", data: s1Text),
                .addOrReplaceData(relativePath: "move_me.txt", data: s1Text),
                .addOrReplaceData(relativePath: "delete_me.txt", data: Data("bye".utf8))
            ],
            outputURL: discURL
        )
        try assertEqual(s1.totalBlocks % 16, 0, "Session 1 must be 16-sector ECC aligned")
        try assertEqual(s1.vatICBLBA, s1.lastRecordedLBA, "VAT ICB must sit at exact LRA")

        // Session 2 at 16-sector aligned NWA after border gap
        let nwa2: UInt64 = ((s1.lastRecordedLBA + 1 + 64 + 15) / 16) * 16
        let s2URL = work.appendingPathComponent("s2.bin")
        let s2 = try UDFLiveSessionBuilder.buildIncrementalVATSession(
            previousDiscURL: discURL,
            previousSessionStartLBA: 0,
            previousLastRecordedLBA: s1.lastRecordedLBA,
            nextWritableLBA: nwa2,
            mutations: [
                .addOrReplaceData(relativePath: "note.txt", data: s2Updated),
                .rename(fromPath: "move_me.txt", toPath: "Archive/moved.txt"),
                .setVolumeLabel("LIVE_S2")
            ],
            includeSessionHeader: true,
            outputURL: s2URL
        )
        try assertEqual(s2.totalBlocks % 16, 0, "Session 2 must be 16-sector ECC aligned")
        try assertEqual(s2.vatICBLBA, s2.lastRecordedLBA, "Session 2 VAT ICB must sit at exact LRA")

        // Patch Session 2 into disc image at exact nwa2
        try patchImage(discURL, atLBA: nwa2, withContentsOf: s2URL)

        // Session 3 at nwa3
        let nwa3: UInt64 = ((s2.lastRecordedLBA + 1 + 64 + 15) / 16) * 16
        let s3URL = work.appendingPathComponent("s3.bin")
        let s3 = try UDFLiveSessionBuilder.buildIncrementalVATSession(
            previousDiscURL: discURL,
            previousSessionStartLBA: nwa2,
            previousLastRecordedLBA: s2.lastRecordedLBA,
            nextWritableLBA: nwa3,
            mutations: [
                .addOrReplaceData(relativePath: "2026资料/报告🎉.txt", data: s3Chinese),
                .delete(relativePath: "delete_me.txt"),
                .setVolumeLabel("LIVE_S3")
            ],
            includeSessionHeader: true,
            outputURL: s3URL
        )
        try patchImage(discURL, atLBA: nwa3, withContentsOf: s3URL)

        // Verify Windows 11 257-sector VRS+AVDP headers at both Session 2 and Session 3
        let raw = try Data(contentsOf: discURL)
        for sessStart in [nwa2, nwa3] {
            let avdpLBA = sessStart + 256
            let avdpSec = raw[Int(avdpLBA) * 2048 ..< Int(avdpLBA + 1) * 2048]
            let tag = UDFSpec.parseAndVerifyTag(Data(avdpSec), expectedTagID: .anchorVolumeDescriptorPointer, expectedLocation: UInt32(avdpLBA))
            try assertTrue(tag != nil, "Session at \(sessStart) must have valid AVDP at +256")
            try assertEqual(tag?.tagSerialNumber, 1, "Session AVDP must inherit TagSerialNumber == 1 for cross-OS UDF compatibility")
        }

        // Verify VAT history walks all 3 snapshots: S3 -> S2 -> S1
        let history = try UDFSessionReader.inspectVATHistory(url: discURL, sessionStartLBA: nwa3, lastRecordedLBA: s3.lastRecordedLBA)
        try assertEqual(history.count, 3, "Must recover all 3 VAT snapshots")
        try assertEqual(history.map(\.volumeName), ["LIVE_S3", "LIVE_S2", "LIVE_S1"])

        // Verify extraction & byte-for-byte integrity across all 3 sessions
        let extractDir = work.appendingPathComponent("extracted", isDirectory: true)
        try UDFSessionReader.extractAllEntries(from: discURL, sessionStartLBA: nwa3, lastRecordedLBA: s3.lastRecordedLBA, to: extractDir)
        try assertEqual(try Data(contentsOf: extractDir.appendingPathComponent("big.bin")), bigPayload, "Untouched S1 65KiB binary must be zero-copy preserved")
        try assertEqual(try Data(contentsOf: extractDir.appendingPathComponent("note.txt")), s2Updated, "Overwritten file must reflect S2 content")
        try assertEqual(try Data(contentsOf: extractDir.appendingPathComponent("Archive/moved.txt")), s1Text, "Zero-copy moved file must retain S1 content")
        try assertEqual(try Data(contentsOf: extractDir.appendingPathComponent("2026资料/报告🎉.txt")), s3Chinese, "Nested Chinese/Emoji S3 file must match")
        try assertTrue(!fm.fileExists(atPath: extractDir.appendingPathComponent("delete_me.txt").path), "Deleted file must not exist")
        try assertTrue(!fm.fileExists(atPath: extractDir.appendingPathComponent("move_me.txt").path), "Original moved path must not exist")

        // Verify with Apple's official fsck_udf when present on macOS
        let fsckPath = "/System/Library/Filesystems/udf.fs/Contents/Resources/fsck_udf"
        if fm.isExecutableFile(atPath: fsckPath) {
            let res = try SubprocessTracker.shared.runSync(
                executablePath: fsckPath,
                arguments: ["-n", "-b", "2048", discURL.path],
                timeoutSeconds: 30
            )
            try assertEqual(res.terminationStatus, 0, "Apple fsck_udf failed on 3-session Live UDF+VAT: \(res.stdout)\n\(res.stderr)")
        }
    }

    static func testLiveUDFExternalDirectoryAndMultiSectorVAT() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeck-UDF-Large-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        // 500 small files in one directory:
        // - Forces external multi-sector directory FID stream (> 2048 - 176 bytes -> ~24 KiB directory!)
        // - Forces external multi-sector VAT (> 474 entries -> > 2048 bytes VAT!)
        var s1Mutations: [UDFLiveMutation] = []
        for i in 0..<490 {
            s1Mutations.append(.addOrReplaceData(relativePath: String(format: "file_%03d.txt", i), data: Data("payload-\(i)".utf8)))
        }
        let discURL = work.appendingPathComponent("large_vat.img")
        let s1 = try UDFLiveSessionBuilder.buildInitialVATSession(
            volumeName: "LARGE_VAT_TEST",
            mediaCapacityBlocks: 32_768,
            mutations: s1Mutations,
            outputURL: discURL
        )
        try assertEqual(s1.numberOfFiles, 490)

        // Append Session 2 adding 20 more files & deleting 5 -> total 505 live files, > 510 VAT entries
        let nwa2: UInt64 = ((s1.lastRecordedLBA + 1 + 64 + 15) / 16) * 16
        var s2Mutations: [UDFLiveMutation] = []
        for i in 0..<5 {
            s2Mutations.append(.delete(relativePath: String(format: "file_%03d.txt", i)))
        }
        for i in 490..<510 {
            s2Mutations.append(.addOrReplaceData(relativePath: String(format: "file_%03d.txt", i), data: Data("session2-\(i)".utf8)))
        }
        let s2URL = work.appendingPathComponent("large_s2.bin")
        let s2 = try UDFLiveSessionBuilder.buildIncrementalVATSession(
            previousDiscURL: discURL,
            previousSessionStartLBA: 0,
            previousLastRecordedLBA: s1.lastRecordedLBA,
            nextWritableLBA: nwa2,
            mutations: s2Mutations,
            includeSessionHeader: true,
            outputURL: s2URL
        )
        try patchImage(discURL, atLBA: nwa2, withContentsOf: s2URL)

        let listing = try UDFSessionReader.listEntries(url: discURL, sessionStartLBA: nwa2, lastRecordedLBA: s2.lastRecordedLBA)
        try assertEqual(listing.entries.count, 505, "External directory must list all 505 surviving files")
        try assertTrue(listing.info.vatEntryCount >= 510, "External multi-sector VAT must have >= 510 entries")

        let sampleOut = work.appendingPathComponent("sample_505.txt")
        try UDFSessionReader.extractEntry(from: discURL, sessionStartLBA: nwa2, lastRecordedLBA: s2.lastRecordedLBA, relativePath: "file_505.txt", to: sampleOut)
        try assertEqual(String(decoding: try Data(contentsOf: sampleOut), as: UTF8.self), "session2-505")

        let fsckPath = "/System/Library/Filesystems/udf.fs/Contents/Resources/fsck_udf"
        if fm.isExecutableFile(atPath: fsckPath) {
            let res = try SubprocessTracker.shared.runSync(
                executablePath: fsckPath,
                arguments: ["-n", "-b", "2048", discURL.path],
                timeoutSeconds: 30
            )
            try assertEqual(res.terminationStatus, 0, "Apple fsck_udf failed on external dir + multi-sector VAT: \(res.stdout)\n\(res.stderr)")
        }
    }

    static func testStaleOverwriteRoot() throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        func plan(_ name: String, _ mutations: [UDFLiveMutation]) throws -> UDFOverwriteWritePlan {
            try UDFLiveSessionBuilder.buildOverwriteUDFPlan(
                volumeName: "TEST_UDF_RW", totalBlocks: 2_295_104, mutations: mutations,
                includeSparablePartition: true, headOutputURL: work.appendingPathComponent(name))
        }
        let empty = try plan("empty", [])
        let original = try plan("full", [.addOrReplaceData(relativePath: "资料.txt", data: Data([1]))])
        let blank = try Data(contentsOf: empty.headImageURL)
        var image = try Data(contentsOf: original.headImageURL)
        func check(_ plan: UDFOverwriteWritePlan, _ bytes: Data) throws {
            let reader = StrictAlignedMockBlockReader(image: bytes)
            try plan.verifyDirectory { try reader.readAlignedSectors(lba: UInt64($0), count: Int($1)) }
        }
        func probe(_ bytes: Data) -> MediaInfo {
            let media = MediaInfo(state: .present, mediaType: "DVD+RW", isErasable: true,
                                  blocksUsed: 2_295_104, sessionCount: 1, volumePath: "/Volumes/TEST_UDF_RW",
                                  volumeIsReadOnly: false)
            return HardwareScanner.probeRecordedMedia(media, backend: StrictAlignedMockBlockReader(image: bytes),
                                                     canWriteDrive: true, hasXorriso: false)
        }
        var inaccessible = MediaInfo(state: .present)
        HardwareScanner.applyMountedDirectory(at: work.appendingPathComponent("missing"), to: &inaccessible)
        try assertTrue(inaccessible.latestSessionReadFailed, "Failed directory enumeration must not appear empty")
        let large = try plan("external", (0..<60).map { .createDirectory(relativePath: "folder-\($0)") })
        let external = try Data(contentsOf: large.headImageURL)
        try check(large, external)
        try assertEqual(probe(external).existingFiles.count, 60)
        do {
            try large.verifyDirectory { _, _ in Data() }
            throw AssertionFailure(description: "A short directory read passed verification")
        } catch BurnEngineError.unconfirmedWrite(written: true, detail: _) {}
        try check(empty, blank)
        try check(original, image)
        let clean = probe(image)
        try assertEqual(clean.existingFiles.map(\.name), ["资料.txt"])
        let emptyProbe = probe(blank)
        try assertTrue(!emptyProbe.latestSessionReadFailed && emptyProbe.rawSessionEntryTotalCount == 0,
                       "An intentionally empty directory is valid")
        // Keep valid CRCs and the new volume label, but restore the old empty directory packet.
        let packet = (1440 * 2048)..<(1456 * 2048)
        image.replaceSubrange(packet, with: blank[packet])
        do {
            try check(original, image)
            throw AssertionFailure(description: "Stale root packet passed initialization")
        } catch BurnEngineError.unconfirmedWrite(written: true, detail: _) {}
        let stale = probe(image)
        try assertTrue(stale.latestSessionReadFailed && !stale.canBrowseFiles
                       && stale.formatAnalysis?.inspectionError != nil, "A stale root must not appear empty")
    }

    static func testOverwriteUDFPlainAndSparablePlanAndDiagnosis() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeck-UDF-OW-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        // 1. Plain Overwrite UDF 2.01 (DVD-RAM / BD-RE / block device) -> fsck_udf clean
        let plainURL = work.appendingPathComponent("plain_rw.img")
        let plainRes = try UDFLiveSessionBuilder.buildOverwriteUDFImage(
            volumeName: "PLAIN_UDF_RW",
            totalBlocks: 4096,
            mutations: [
                .addOrReplaceData(relativePath: "readme.txt", data: Data("Dual-RW Plain UDF 2.01".utf8)),
                .createDirectory(relativePath: "资料")
            ],
            includeSparablePartition: false,
            outputURL: plainURL
        )
        try assertEqual(plainRes.totalBlocks, 4096)
        let fsckPath = "/System/Library/Filesystems/udf.fs/Contents/Resources/fsck_udf"
        if fm.isExecutableFile(atPath: fsckPath) {
            let res = try SubprocessTracker.shared.runSync(
                executablePath: fsckPath,
                arguments: ["-n", "-b", "2048", plainURL.path],
                timeoutSeconds: 30
            )
            try assertEqual(res.terminationStatus, 0, "Apple fsck_udf failed on Plain Overwrite UDF: \(res.stdout)\n\(res.stderr)")
        }

        // 2. Sparable Overwrite UDF 2.01 sparse write plan (DVD+RW / DVD-RW) -> assemble sparse extents and verify via UDFSessionReader & OpticalFormatInspector
        let headURL = work.appendingPathComponent("sparable_head.bin")
        let plan = try UDFLiveSessionBuilder.buildOverwriteUDFPlan(
            volumeName: "SPARABLE_PLAN",
            totalBlocks: 4096,
            mutations: [
                .addOrReplaceData(relativePath: "hello.txt", data: Data("Sparable Plan Payload".utf8))
            ],
            includeSparablePartition: true,
            headOutputURL: headURL
        )
        try assertTrue(plan.includeSparablePartition, "Plan must include sparable partition")
        try assertEqual(plan.tailExtents.count, 3, "Sparable plan must emit Sparing Table 2 + 2 trailing AVDPs")

        let assembledURL = work.appendingPathComponent("sparable_assembled.img")
        try Data(count: Int(plan.totalBlocks) * 2048).write(to: assembledURL)
        try patchImage(assembledURL, atLBA: 0, withContentsOf: plan.headImageURL)
        for ext in plan.tailExtents {
            let handle = try FileHandle(forUpdating: assembledURL)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(ext.lba) * 2048)
            try handle.write(contentsOf: ext.data)
        }

        let inspected = OpticalFormatInspector.inspect(url: assembledURL)
        try assertTrue(inspected.hasUDF && inspected.hasUDFSparable, "Assembled Sparable plan must report UDF + Sparable")
        try assertEqual(inspected.udfVersion, "2.01")
        let listing = try UDFSessionReader.listEntries(url: assembledURL)
        try assertEqual(listing.info.volumeName, "SPARABLE_PLAN")
        try assertEqual(listing.info.partitionAccessType, 4, "Overwritable accessType == 4 for macOS/Windows RW")
        try assertEqual(listing.entries.map(\.name), ["hello.txt"])

        // 3. StagedItem -> UDFLiveMutation conversion must filter macOS junk (.DS_Store, ._*)
        let stageDir = work.appendingPathComponent("stage_src", isDirectory: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        try Data("ok".utf8).write(to: stageDir.appendingPathComponent("real.txt"))
        try Data("junk".utf8).write(to: stageDir.appendingPathComponent(".DS_Store"))
        try Data("junk2".utf8).write(to: stageDir.appendingPathComponent("._real.txt"))
        guard let staged = try StagingPlanner.makeStagedItem(from: stageDir) else {
            throw AssertionFailure(description: "Expected StagedItem for stage_src")
        }
        let mutations = try UDFLiveSessionBuilder.mutations(fromStagedItems: [staged], ignoreMacOSMetadata: true)
        try assertTrue(mutations.contains(where: { if case .addOrReplaceFile(let p, _) = $0 { return p == "stage_src/real.txt" }; return false }), "real.txt must be included")
        try assertTrue(!mutations.contains(where: { if case .addOrReplaceFile(let p, _) = $0 { return p.contains(".DS_Store") || p.contains("._") }; return false }), "macOS junk must be filtered")

        // 4. Appendable Windows UDF VAT diagnosis must report .ready + .appendSession
        var appendableVAT = MediaInfo(
            state: .present,
            mediaType: "DVD+R",
            mediaClass: .dvd,
            isBlank: false,
            isAppendable: true,
            blocksFree: 1_500_000,
            bsdName: "disk9",
            formatAnalysis: OpticalFormatAnalysis(hasUDF: true, udfVersion: "2.01", hasUDFVAT: true, udfLabel: "WIN_LIVE"),
            deepProbeCompleted: true
        )
        try assertTrue(!appendableVAT.supportsLiveUDFAppend, "A format signature alone cannot authorize an append")
        populateAppendEvidence(&appendableVAT)
        try assertTrue(appendableVAT.supportsLiveUDFAppend, "Appendable VAT disc must support Live UDF append")
        let diag = DiscDiagnosisEngine.diagnose(media: appendableVAT, toolchain: ToolchainStatus(), canWriteDrive: true)
        try assertEqual(diag.state, .windowsUDFVAT)
        try assertEqual(diag.severity, .ready)
        try assertTrue(diag.recommendedActions.contains(.appendSession), "Appendable VAT must recommend appendSession")
    }

    static func testSCSIMMCEngineSmoke() throws {
        let transport = MockSCSIMMCTransport()
        let drive = SCSIAuthoringDrive(registryEntryID: 1, vendor: "Offline", product: "MMC", revision: "1", ioClass: "Mock")
        let session = SCSIMMCSession(drive: drive, transport: transport)
        try session.obtainExclusiveAccess()
        try assertEqual(try session.testUnitReady(), nil)
        session.close()
        try assertTrue(!session.hasExclusiveAccess, "Closing the session must release its transport")
        try assertTrue(MMCProfile.dvdPlusRW.isRandomWritable, "DVD+RW is random writable")
        try assertTrue(MMCProfile.dvdRAM.isRandomWritable, "DVD-RAM is random writable")
        try assertTrue(MMCProfile.bdRE.isRandomWritable, "BD-RE is random writable")
        try assertTrue(MMCProfile.dvdPlusR.isWriteOnceVATCandidate, "DVD+R is VAT candidate")
        try assertTrue(MMCProfile.dvdRSequential.isWriteOnceVATCandidate, "DVD-R is VAT candidate")
        try assertEqual(MMCProfile.bdRSRM.eccAlignmentBlocks, 32)
        try assertEqual(MMCProfile.dvdPlusR.eccAlignmentBlocks, 16)
    }

    // MARK: - Offline UDF & MMC Regression Suite

    private final class StrictAlignedMockBlockReader: UDFBlockReadable {
        let image: Data
        let sectorSize: Int = 2048
        let simulateRawDevice: Bool
        private(set) var readCalls: [(lba: UInt64, count: Int)] = []

        var totalSectorsIfRegularFile: UInt64? {
            simulateRawDevice ? nil : UInt64(image.count / sectorSize)
        }

        init(image: Data, simulateRawDevice: Bool = true) {
            precondition(image.count % 2048 == 0)
            self.image = image
            self.simulateRawDevice = simulateRawDevice
        }

        func readAlignedSectors(lba: UInt64, count: Int) throws -> Data {
            guard count > 0 else {
                throw AssertionFailure(description: "Mock block reader received non-positive sector count")
            }
            let totalSectors = UInt64(image.count / sectorSize)
            guard lba <= totalSectors, UInt64(count) <= totalSectors - lba else {
                throw BurnEngineError.commandFailed("Out-of-range mock read lba=\(lba) count=\(count)")
            }
            readCalls.append((lba, count))
            let startByte = Int(lba) * sectorSize
            let endByte = startByte + count * sectorSize
            return image.subdata(in: startByte..<endByte)
        }
    }

    static func testAlignedBlockReaderAndMultiSectorSparingTable() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeck-AlignedSparing-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        // 1. Strict 2048B-aligned raw-device mock reader over a 2-session VAT image with
        //    non-2048-multiple file (5123 bytes) and external multi-sector directory (60 files)
        let oddPayload = Data((0..<5123).map { UInt8(($0 * 17 + 3) & 0xFF) })
        var s1Muts: [UDFLiveMutation] = [
            .addOrReplaceData(relativePath: "odd_size.bin", data: oddPayload)
        ]
        for i in 0..<60 {
            s1Muts.append(.addOrReplaceData(relativePath: String(format: "dir_many/item_%02d.txt", i), data: Data("v-\(i)".utf8)))
        }
        let vatURL = work.appendingPathComponent("aligned_vat.img")
        let s1 = try UDFLiveSessionBuilder.buildInitialVATSession(
            volumeName: "ALIGNED_VAT",
            mediaCapacityBlocks: 16_384,
            mutations: s1Muts,
            outputURL: vatURL
        )
        let vatData = try Data(contentsOf: vatURL)
        let mockVATReader = StrictAlignedMockBlockReader(image: vatData, simulateRawDevice: true)
        let volInfo = try UDFSessionReader.inspectVolume(backend: mockVATReader, sessionStartLBA: 0, lastRecordedLBA: s1.lastRecordedLBA)
        try assertEqual(volInfo.volumeName, "ALIGNED_VAT")
        let subList = try UDFSessionReader.listEntries(backend: mockVATReader, sessionStartLBA: 0, lastRecordedLBA: s1.lastRecordedLBA, directoryPath: "dir_many")
        try assertEqual(subList.entries.count, 60, "External multi-sector directory must list all 60 items through aligned block backend")

        let extractedOdd = work.appendingPathComponent("odd_out.bin")
        try UDFSessionReader.extractEntry(
            backend: mockVATReader,
            sessionStartLBA: 0,
            lastRecordedLBA: s1.lastRecordedLBA,
            relativePath: "odd_size.bin",
            to: extractedOdd
        )
        try assertEqual(try Data(contentsOf: extractedOdd), oddPayload, "Non-2048-multiple file must extract byte-for-byte via aligned backend")
        try assertTrue(!mockVATReader.readCalls.isEmpty, "Mock aligned block reader must have served sector reads")

        // 2. Multi-sector (8 KiB = 4 sectors, 1000 entries) Sparing Table with mid-extent packet remapping!
        let bigFile = Data((0..<65_536).map { UInt8(($0 * 31 + 7) & 0xFF) }) // 32 sectors = 2 x 16-sector packets
        let sparableURL = work.appendingPathComponent("multi_sparable.img")
        _ = try UDFLiveSessionBuilder.buildOverwriteUDFImage(
            volumeName: "MULTI_SPARE",
            totalBlocks: 8192,
            mutations: [.addOrReplaceData(relativePath: "spanning.bin", data: bigFile)],
            includeSparablePartition: true,
            eccAlignmentBlocks: 16,
            outputURL: sparableURL
        )
        var raw = try Data(contentsOf: sparableURL)

        // Inspect LVD at LBA 35 (Main VDS = 32, PD = 34, LVD = 35) to locate partitionStart & original sparing table
        let pdSec = raw.subdata(in: 34 * 2048 ..< 35 * 2048)
        let partStart = UDFSpec.readUInt32LE(pdSec, 188)

        // Find spanning.bin's data start LBA by locating its first 32 bytes inside Partition 0
        let needle = bigFile.prefix(32)
        var fileStartLBA: UInt32?
        for lba in partStart..<(partStart + 256) {
            let off = Int(lba) * 2048
            if raw.subdata(in: off..<(off + 32)) == needle {
                fileStartLBA = lba
                break
            }
        }
        guard let dataStartLBA = fileStartLBA else {
            throw AssertionFailure(description: "Could not locate spanning.bin payload inside Partition 0")
        }

        // Remap the 16-sector ECC packet containing the SECOND half of spanning.bin!
        // Per OSTA UDF 2.01 §2.2.11: OriginalLocation is partition-relative LBN; MappedLocation is absolute disc LBA.
        let fileStartLBN = dataStartLBA - partStart
        let targetOrigPktLBN = ((fileStartLBN + 16) / 16) * 16
        let targetOrigDiskLBA = partStart + targetOrigPktLBN
        let spareDestLBA: UInt32 = 288 // First spare packet inside spare area (272 + 16)
        let originalPacketBytes = raw.subdata(in: Int(targetOrigDiskLBA) * 2048 ..< Int(targetOrigDiskLBA + 16) * 2048)
        // Copy packet to spareDestLBA and corrupt original packet with 0xEE to PROVE remapping is used!
        raw.replaceSubrange(Int(spareDestLBA) * 2048 ..< Int(spareDestLBA + 16) * 2048, with: originalPacketBytes)
        raw.replaceSubrange(Int(targetOrigDiskLBA) * 2048 ..< Int(targetOrigDiskLBA + 16) * 2048, with: Data(repeating: 0xEE, count: 16 * 2048))

        // Build a 4-sector (8056-byte, 1000-entry) multi-sector Sparing Table at LBA 272 (we have 16 aligned sectors at 272..287!)
        // Place the active remap entry at index 900 (inside SECTOR 3 of the 4-sector table!) to prove multi-sector reading + full CRC!
        let entryCount = 1000
        let tableRawLen = 56 + entryCount * 8 // 8056 bytes -> spans 4 sectors (8192 bytes)
        let tableSectors = (tableRawLen + 2047) / 2048
        try assertEqual(tableSectors, 4, "1000-entry sparing table must span 4 sectors")

        func buildCustomMultiSectorSparingTable(location: UInt32, corruptCRC: Bool = false) -> Data {
            var tbl = Data(count: tableSectors * 2048)
            tbl.replaceSubrange(16..<48, with: UDFSpec.makeUDFEntityID("*UDF Sparing Table", udfRevision: UDFSpec.revision201))
            UDFSpec.writeUInt16LE(&tbl, 48, UInt16(entryCount))
            UDFSpec.writeUInt16LE(&tbl, 50, 0)
            UDFSpec.writeUInt32LE(&tbl, 52, 2) // sequence number
            for i in 0..<entryCount {
                let off = 56 + i * 8
                if i == 900 {
                    UDFSpec.writeUInt32LE(&tbl, off, targetOrigPktLBN)
                    UDFSpec.writeUInt32LE(&tbl, off + 4, spareDestLBA)
                } else {
                    UDFSpec.writeUInt32LE(&tbl, off, 0xFFFF_FFFF)
                    UDFSpec.writeUInt32LE(&tbl, off + 4, spareDestLBA + 16)
                }
            }
            UDFSpec.stampDescriptorTag(
                into: &tbl,
                tagID: .unallocatedSpaceDescriptor, // overwritten to 0 below before checksum
                location: location,
                crcLength: tableRawLen - 16,
                serialNumber: 1
            )
            // TagID for Sparing Table is 0; recompute CRC & TagChecksum cleanly
            UDFSpec.writeUInt16LE(&tbl, 0, 0)
            let crc = UDFSpec.crc16(tbl, start: 16, length: tableRawLen - 16)
            UDFSpec.writeUInt16LE(&tbl, 8, corruptCRC ? (crc ^ 0xFFFF) : crc)
            UDFSpec.writeUInt16LE(&tbl, 10, UInt16(tableRawLen - 16))
            var sum: UInt16 = 0
            for idx in 0..<16 where idx != 4 { sum += UInt16(tbl[idx]) }
            tbl[4] = UInt8(sum & 0xFF)
            return tbl
        }

        // Patch LVD at Main (LBA 35) & Reserve (LBA 51) to declare sparingTableSizeBytes = tableRawLen (8056)
        // and place valid Table 1 at LBA 272 and valid Table 2 at LBA 276 (both inside 272..287!).
        let tbl1LBA: UInt32 = 272
        let tbl2LBA: UInt32 = 276
        for lvdLBA in [35, 51] {
            var lvd = raw.subdata(in: lvdLBA * 2048 ..< (lvdLBA + 1) * 2048)
            // Partition Map 0 starts at offset 440; for Sparable Map: +42 numTables, +44 tableSizeBytes, +48 tableLoc[0], +52 tableLoc[1]
            lvd[440 + 42] = 2
            UDFSpec.writeUInt32LE(&lvd, 440 + 44, UInt32(tableRawLen))
            UDFSpec.writeUInt32LE(&lvd, 440 + 48, tbl1LBA)
            UDFSpec.writeUInt32LE(&lvd, 440 + 52, tbl2LBA)
            let crcLen = Int(UDFSpec.readUInt16LE(lvd, 10))
            let newCRC = UDFSpec.crc16(lvd, start: 16, length: crcLen)
            UDFSpec.writeUInt16LE(&lvd, 8, newCRC)
            var sum: UInt16 = 0
            for idx in 0..<16 where idx != 4 { sum += UInt16(lvd[idx]) }
            lvd[4] = UInt8(sum & 0xFF)
            raw.replaceSubrange(lvdLBA * 2048 ..< (lvdLBA + 1) * 2048, with: lvd)
        }

        // Write CORRUPT Table 1 at 272 and VALID Table 2 at 276 -> reader must reject corrupt Table 1 and fall back to Table 2!
        let corruptTbl1 = buildCustomMultiSectorSparingTable(location: tbl1LBA, corruptCRC: true)
        let validTbl2 = buildCustomMultiSectorSparingTable(location: tbl2LBA, corruptCRC: false)
        raw.replaceSubrange(Int(tbl1LBA) * 2048 ..< Int(tbl1LBA + 4) * 2048, with: corruptTbl1)
        raw.replaceSubrange(Int(tbl2LBA) * 2048 ..< Int(tbl2LBA + 4) * 2048, with: validTbl2)

        let sparableReader = StrictAlignedMockBlockReader(image: raw, simulateRawDevice: false)
        let extractedSpan = work.appendingPathComponent("spanning_out.bin")
        try UDFSessionReader.extractEntry(
            backend: sparableReader,
            sessionStartLBA: 0,
            lastRecordedLBA: nil,
            relativePath: "spanning.bin",
            to: extractedSpan
        )
        try assertEqual(
            try Data(contentsOf: extractedSpan),
            bigFile,
            "Multi-sector (8 KiB) Sparing Table entry at index 900 (sector 3) must remap mid-extent packet cleanly after rejecting corrupt Table 1"
        )
    }

    static func testMixedTrackGeometryOpenPacketAndCorruptFIDGuard() throws {
        // 1. parseDrutilTrackInfo parses lastRecordedAddress (valid vs not valid)
        let drutilWithLRA = """
          Track 1 info:
                         damage: 0
                          blank: 0
                      trackNumber: 1
                    sessionNumber: 1
                trackStartAddress: 0
              nextWritableAddress: 0 (not valid)
              lastRecordedAddress: 999 (valid)
                        trackSize: 1000

          Track 2 info:
                         damage: 0
                          blank: 0
                      trackNumber: 2
                    sessionNumber: 2
                trackStartAddress: 2000
              nextWritableAddress: 2512 (valid)
              lastRecordedAddress: 2511 (valid)
                        trackSize: 10000

          Track 3 info:
                         damage: 0
                          blank: 0
                      trackNumber: 3
                    sessionNumber: 3
                trackStartAddress: 12000
              nextWritableAddress: 0 (not valid)
              lastRecordedAddress: 0 (not valid)
                        trackSize: 0
        """
        let parsedTracks = HardwareScanner.parseDrutilTrackInfo(drutilWithLRA)
        try assertEqual(parsedTracks.count, 3)
        try assertEqual(parsedTracks[0].lastRecordedAddress, 999)
        try assertEqual(parsedTracks[1].lastRecordedAddress, 2511)
        try assertEqual(parsedTracks[2].lastRecordedAddress, nil, "Invalid LRA must parse as nil")

        // 2. Mixed Track 1 closed + Track 2 open WITH recorded data (startLBA < NWA)
        let mixedTracks = [parsedTracks[0], parsedTracks[1]]
        guard let geom = StagingPlanner.resolveActiveUDFSessionGeometry(from: mixedTracks) else {
            throw AssertionFailure(description: "resolveActiveUDFSessionGeometry returned nil for mixed tracks")
        }
        try assertEqual(geom.sessionStartLBA, 2000)
        try assertEqual(geom.lastRecordedLBA, 2511)
        try assertEqual(geom.nextWritableLBA, 2512)
        try assertTrue(geom.isOpenPacketTrack, "Recorded open Track 2 must report isOpenPacketTrack == true")
        try assertEqual(geom.activeTrackNumber, 2)

        // Tightened computeMultiSessionOffsets MUST return nil when active open track already has recorded data (startLBA != NWA)
        try assertEqual(
            StagingPlanner.computeMultiSessionOffsets(from: mixedTracks),
            nil,
            "computeMultiSessionOffsets must refuse partially-written open packet tracks"
        )

        // 3. 3-generation open-packet VAT chain (`includeSessionHeader: false` for Gen 2 & Gen 3 on same track!)
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeck-OpenPacket-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let discURL = work.appendingPathComponent("open_packet.img")
        let gen1 = try UDFLiveSessionBuilder.buildInitialVATSession(
            volumeName: "OPEN_PKT_1",
            mediaCapacityBlocks: 16_384,
            mutations: [
                .addOrReplaceData(relativePath: "keep.txt", data: Data("gen1-keep".utf8)),
                .addOrReplaceData(relativePath: "edit.txt", data: Data("gen1-edit".utf8))
            ],
            outputURL: discURL
        )
        let nwa2 = gen1.lastRecordedLBA + 1
        let gen2URL = work.appendingPathComponent("gen2.bin")
        let gen2 = try UDFLiveSessionBuilder.buildIncrementalVATSession(
            previousDiscURL: discURL,
            previousSessionStartLBA: 0,
            previousLastRecordedLBA: gen1.lastRecordedLBA,
            nextWritableLBA: nwa2,
            mutations: [
                .addOrReplaceData(relativePath: "edit.txt", data: Data("gen2-edit".utf8)),
                .addOrReplaceData(relativePath: "added2.txt", data: Data("gen2-new".utf8)),
                .setVolumeLabel("OPEN_PKT_2")
            ],
            includeSessionHeader: false,
            outputURL: gen2URL
        )
        try assertTrue(!gen2.includedSessionHeader, "Open-packet gen 2 must omit 257-sector session header")
        try assertEqual(gen2.previousVATICBLBA, gen1.vatICBLBA, "previousVATICBLBA must point to Gen 1 VAT ICB")
        try patchImage(discURL, atLBA: nwa2, withContentsOf: gen2URL)

        let nwa3 = gen2.lastRecordedLBA + 1
        let gen3URL = work.appendingPathComponent("gen3.bin")
        let gen3 = try UDFLiveSessionBuilder.buildIncrementalVATSession(
            previousDiscURL: discURL,
            previousSessionStartLBA: 0,
            previousLastRecordedLBA: gen2.lastRecordedLBA,
            nextWritableLBA: nwa3,
            mutations: [
                .delete(relativePath: "added2.txt"),
                .addOrReplaceData(relativePath: "final3.txt", data: Data("gen3-final".utf8)),
                .setVolumeLabel("OPEN_PKT_3")
            ],
            includeSessionHeader: false,
            outputURL: gen3URL
        )
        try assertEqual(gen3.previousVATICBLBA, gen2.vatICBLBA, "previousVATICBLBA must point to Gen 2 VAT ICB")
        try patchImage(discURL, atLBA: nwa3, withContentsOf: gen3URL)

        let history = try UDFSessionReader.inspectVATHistory(url: discURL, sessionStartLBA: 0, lastRecordedLBA: gen3.lastRecordedLBA)
        try assertEqual(history.map(\.volumeName), ["OPEN_PKT_3", "OPEN_PKT_2", "OPEN_PKT_1"])

        let outDir = work.appendingPathComponent("open_pkt_out", isDirectory: true)
        try UDFSessionReader.extractAllEntries(from: discURL, sessionStartLBA: 0, lastRecordedLBA: gen3.lastRecordedLBA, to: outDir)
        try assertEqual(String(decoding: try Data(contentsOf: outDir.appendingPathComponent("keep.txt")), as: UTF8.self), "gen1-keep")
        try assertEqual(String(decoding: try Data(contentsOf: outDir.appendingPathComponent("edit.txt")), as: UTF8.self), "gen2-edit")
        try assertEqual(String(decoding: try Data(contentsOf: outDir.appendingPathComponent("final3.txt")), as: UTF8.self), "gen3-final")
        try assertTrue(!fm.fileExists(atPath: outDir.appendingPathComponent("added2.txt").path), "Deleted added2.txt must not exist")

        // 4. Corrupt FID tag (Tag 257 CRC corruption) MUST throw instead of silently skipping/truncating
        var corruptImg = try Data(contentsOf: discURL)
        // Search for "final3.txt" inside gen3's inline root directory FID and flip a byte in the FID Tag CRC
        let targetName = Data("final3.txt".utf8)
        guard let nameRange = corruptImg.range(of: targetName, options: .backwards) else {
            throw AssertionFailure(description: "Could not locate final3.txt FID in gen3 image")
        }
        // In buildFID: CS0 starts at +38 (0x08 + ASCII), so FID Tag starts at nameRange.lowerBound - 39
        let fidTagOffset = nameRange.lowerBound - 39
        try assertEqual(UDFSpec.readUInt16LE(corruptImg, fidTagOffset), UDFSpec.TagID.fileIdentifierDescriptor.rawValue, "Located exact FID Tag 257")
        corruptImg[fidTagOffset + 8] ^= 0xFF // Corrupt FID Descriptor CRC
        // Re-sign the enclosing Root Directory EFE Tag 266 so the ICB itself passes and the FID Tag 257 verifier is specifically exercised!
        let efeSectorStart = (fidTagOffset / 2048) * 2048
        let efeCRCLen = Int(UDFSpec.readUInt16LE(corruptImg, efeSectorStart + 10))
        let recomputedEFECRC = UDFSpec.crc16(corruptImg, start: efeSectorStart + 16, length: efeCRCLen)
        UDFSpec.writeUInt16LE(&corruptImg, efeSectorStart + 8, recomputedEFECRC)
        var efeSum: UInt16 = 0
        for idx in 0..<16 where idx != 4 { efeSum += UInt16(corruptImg[efeSectorStart + idx]) }
        corruptImg[efeSectorStart + 4] = UInt8(efeSum & 0xFF)
        let corruptReader = StrictAlignedMockBlockReader(image: corruptImg, simulateRawDevice: false)
        do {
            _ = try UDFSessionReader.listEntries(backend: corruptReader, sessionStartLBA: 0, lastRecordedLBA: gen3.lastRecordedLBA)
            throw AssertionFailure(description: "Corrupt FID Tag 257 must throw instead of silently dropping directory entries")
        } catch BurnEngineError.commandFailed(let msg) {
            try assertTrue(msg.contains("目录项") || msg.contains("FID") || msg.contains("损坏"), "Expected corrupt FID error, got: \(msg)")
        }
    }

    static func testOverwriteUDFPlanECCAlignmentAndFsck() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeck-ECCPlan-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let fsckPath = "/System/Library/Filesystems/udf.fs/Contents/Resources/fsck_udf"

        func verifyPlan(name: String, includeSparable: Bool, ecc: UInt64, totalBlocks: UInt32) throws {
            let headURL = work.appendingPathComponent("\(name)_head.bin")
            let plan = try UDFLiveSessionBuilder.buildOverwriteUDFPlan(
                volumeName: name,
                totalBlocks: totalBlocks,
                mutations: [
                    .addOrReplaceData(relativePath: "hello.txt", data: Data("ECC aligned \(name)".utf8)),
                    .addOrReplaceData(relativePath: "docs/中文.txt", data: Data("跨平台可读写".utf8))
                ],
                includeSparablePartition: includeSparable,
                eccAlignmentBlocks: ecc,
                headOutputURL: headURL
            )
            try assertEqual(UInt64(plan.headBlocks) % ecc, 0, "\(name): headBlocks must be \(ecc)-sector ECC aligned")

            var occupiedRanges: [Range<UInt64>] = [0..<UInt64(plan.headBlocks)]
            for ext in plan.tailExtents {
                try assertEqual(ext.data.count % 2048, 0, "\(name): tailExtent bytes must be sector-aligned")
                let extBlocks = UInt64(ext.data.count / 2048)
                try assertEqual(UInt64(ext.lba) % ecc, 0, "\(name): tailExtent LBA \(ext.lba) must be \(ecc)-sector aligned")
                try assertEqual(extBlocks % ecc, 0, "\(name): tailExtent length \(extBlocks) must be \(ecc)-sector aligned")
                let range = UInt64(ext.lba)..<(UInt64(ext.lba) + extBlocks)
                try assertTrue(range.upperBound <= UInt64(totalBlocks), "\(name): tailExtent exceeds totalBlocks")
                for existing in occupiedRanges {
                    try assertTrue(!existing.overlaps(range), "\(name): tailExtent \(range) overlaps \(existing)")
                }
                occupiedRanges.append(range)
            }

            let assembled = work.appendingPathComponent("\(name)_assembled.img")
            try Data(count: Int(totalBlocks) * 2048).write(to: assembled)
            try patchImage(assembled, atLBA: 0, withContentsOf: plan.headImageURL)
            for ext in plan.tailExtents {
                let fh = try FileHandle(forUpdating: assembled)
                defer { try? fh.close() }
                try fh.seek(toOffset: UInt64(ext.lba) * 2048)
                try fh.write(contentsOf: ext.data)
            }

            // Verify format inspector, volume metadata, and non-overlapping Partition 0
            let inspected = OpticalFormatInspector.inspect(url: assembled)
            try assertTrue(inspected.hasUDF, "\(name): OpticalFormatInspector must detect UDF")
            try assertEqual(inspected.hasUDFSparable, includeSparable, "\(name): hasUDFSparable must match plan")
            try assertEqual(inspected.udfVersion, "2.01", "\(name): UDF version must be 2.01")

            let info = try UDFSessionReader.inspectVolume(url: assembled)
            try assertEqual(info.volumeName, name, "\(name): volumeName must round-trip")
            try assertEqual(info.partitionAccessType, 4, "\(name): Overwrite UDF must use accessType == 4")
            let partEnd = UInt64(info.partitionStartLBA) + UInt64(info.partitionLengthBlocks)
            for ext in plan.tailExtents {
                try assertTrue(UInt64(ext.lba) >= partEnd, "\(name): tailExtent \(ext.lba) overlaps Partition 0 end \(partEnd)")
            }

            // Verify all 3 AVDPs (256, N-257, N-1) and Sparing Table 1 & 2 tags/CRCs directly
            let rawAssembled = try Data(contentsOf: assembled)
            for avdpLBA in [UInt32(256), totalBlocks - 257, totalBlocks - 1] {
                let sec = rawAssembled.subdata(in: Int(avdpLBA) * 2048 ..< Int(avdpLBA + 1) * 2048)
                try assertTrue(
                    UDFSpec.parseAndVerifyTag(sec, expectedTagID: .anchorVolumeDescriptorPointer, expectedLocation: avdpLBA) != nil,
                    "\(name): AVDP at LBA \(avdpLBA) must pass strict tag & CRC verification"
                )
            }
            if includeSparable {
                let lvdSec = rawAssembled.subdata(in: 35 * 2048 ..< 36 * 2048)
                let numTables = Int(lvdSec[440 + 42])
                let tableSizeBytes = Int(UDFSpec.readUInt32LE(lvdSec, 440 + 44))
                try assertEqual(numTables, 2, "\(name): Sparable map must reference 2 Sparing Tables")
                try assertTrue(tableSizeBytes >= 56, "\(name): Sparing Table size must be >= 56 bytes")
                for idx in 0..<numTables {
                    let tblLBA = UDFSpec.readUInt32LE(lvdSec, 440 + 48 + idx * 4)
                    let tblSectors = (tableSizeBytes + 2047) / 2048
                    let tblBytes = rawAssembled.subdata(in: Int(tblLBA) * 2048 ..< Int(tblLBA + UInt32(tblSectors)) * 2048)
                    try assertEqual(UDFSpec.readUInt16LE(tblBytes, 0), 0, "\(name): Sparing Table \(idx + 1) TagID must be 0")
                    try assertEqual(UDFSpec.readUInt32LE(tblBytes, 12), tblLBA, "\(name): Sparing Table \(idx + 1) TagLocation must match \(tblLBA)")
                    let crcLen = Int(UDFSpec.readUInt16LE(tblBytes, 10))
                    try assertEqual(crcLen, tableSizeBytes - 16, "\(name): Sparing Table \(idx + 1) CRCLength mismatch")
                    try assertEqual(
                        UDFSpec.readUInt16LE(tblBytes, 8),
                        UDFSpec.crc16(tblBytes, start: 16, length: crcLen),
                        "\(name): Sparing Table \(idx + 1) CRC-ITU-T mismatch"
                    )
                    var tagSum: UInt16 = 0
                    for b in 0..<16 where b != 4 { tagSum += UInt16(tblBytes[b]) }
                    try assertEqual(tblBytes[4], UInt8(tagSum & 0xFF), "\(name): Sparing Table \(idx + 1) TagChecksum mismatch")
                }
            }

            // Full round-trip extraction byte-for-byte check
            let outDir = work.appendingPathComponent("\(name)_extracted", isDirectory: true)
            try UDFSessionReader.extractAllEntries(from: assembled, to: outDir)
            try assertEqual(
                String(decoding: try Data(contentsOf: outDir.appendingPathComponent("hello.txt")), as: UTF8.self),
                "ECC aligned \(name)",
                "\(name): hello.txt must extract byte-for-byte"
            )
            try assertEqual(
                String(decoding: try Data(contentsOf: outDir.appendingPathComponent("docs/中文.txt")), as: UTF8.self),
                "跨平台可读写",
                "\(name): docs/中文.txt must extract byte-for-byte"
            )

            // Note: Apple's fsck_udf does not support Type-2 Sparable Partition Maps (it exits 1 with
            // "Unknown partition type for now" even on Apple's own `newfs_udf -d` images). Run fsck_udf
            // on Plain Overwrite UDF plans (BD-RE / DVD-RAM) where Apple fsck_udf performs full validation.
            if !includeSparable && fm.isExecutableFile(atPath: fsckPath) {
                let res = try SubprocessTracker.shared.runSync(
                    executablePath: fsckPath,
                    arguments: ["-n", "-b", "2048", assembled.path],
                    timeoutSeconds: 30
                )
                if res.terminationStatus != 0 {
                    let dbg = try SubprocessTracker.shared.runSync(
                        executablePath: fsckPath,
                        arguments: ["-D", "-n", "-b", "2048", assembled.path],
                        timeoutSeconds: 30
                    )
                    let outText = String(decoding: dbg.stdout, as: UTF8.self)
                    let errText = String(decoding: dbg.stderr, as: UTF8.self)
                    throw AssertionFailure(description: "fsck_udf failed (\(res.terminationStatus)) on \(name):\nSTDOUT:\n\(outText)\nSTDERR:\n\(errText)")
                }
            }
        }

        // 1. DVD+RW / DVD-RW Sparable (16-sector ECC)
        try verifyPlan(name: "DVD_SPARABLE_16", includeSparable: true, ecc: 16, totalBlocks: 8192)
        // 2. BD-RE Overwrite (32-sector ECC)
        try verifyPlan(name: "BDRE_PLAIN_32", includeSparable: false, ecc: 32, totalBlocks: 8192)
    }

    static func testUDFMutationHardeningSymlinkAndAtomicExport() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeck-MutHarden-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        // 1. collapseRedundantDeletePaths regardless of order
        let collapsed1 = UDFLiveSessionBuilder.collapseRedundantDeletePaths(["A/B/file.txt", "A/B", "A/B/sub/x.txt", "C.txt"])
        try assertEqual(collapsed1, ["A/B", "C.txt"])
        let collapsed2 = UDFLiveSessionBuilder.collapseRedundantDeletePaths(["A/B", "A/B/file.txt", "a/b/DEEP.txt"])
        try assertEqual(collapsed2, ["A/B"])

        // 2. Case-insensitive overwrite + NFD->NFC normalization + ancestor/child delete + case-only rename
        let nfdCafe = "Cafe\u{0301}.txt"
        let nfcCafe = "Caf\u{00E9}.txt"
        let discURL = work.appendingPathComponent("mut_harden.img")
        let s1 = try UDFLiveSessionBuilder.buildInitialVATSession(
            volumeName: "MUT_TEST",
            mediaCapacityBlocks: 16_384,
            mutations: [
                .addOrReplaceData(relativePath: "Report.TXT", data: Data("v1".utf8)),
                .addOrReplaceData(relativePath: nfdCafe, data: Data("nfd-v1".utf8)),
                .addOrReplaceData(relativePath: "Notes.txt", data: Data("keep-content".utf8)),
                .addOrReplaceData(relativePath: "DirDel/child.txt", data: Data("gone".utf8)),
                .addOrReplaceData(relativePath: "Folder/sub.txt", data: Data("sub".utf8))
            ],
            outputURL: discURL
        )

        let nwa2 = ((s1.lastRecordedLBA + 1 + 64 + 15) / 16) * 16
        let s2URL = work.appendingPathComponent("mut_s2.bin")
        let s2 = try UDFLiveSessionBuilder.buildIncrementalVATSession(
            previousDiscURL: discURL,
            previousSessionStartLBA: 0,
            previousLastRecordedLBA: s1.lastRecordedLBA,
            nextWritableLBA: nwa2,
            mutations: [
                .addOrReplaceData(relativePath: "report.txt", data: Data("v2-case-overwrite".utf8)),
                .addOrReplaceData(relativePath: nfcCafe, data: Data("nfc-v2".utf8)),
                .rename(fromPath: "Notes.txt", toPath: "notes.txt"), // case-only rename in place!
                .delete(relativePath: "DirDel/child.txt"),
                .delete(relativePath: "DirDel")
            ],
            includeSessionHeader: true,
            outputURL: s2URL
        )
        try patchImage(discURL, atLBA: nwa2, withContentsOf: s2URL)

        let list = try UDFSessionReader.listEntries(url: discURL, sessionStartLBA: nwa2, lastRecordedLBA: s2.lastRecordedLBA)
        let names = list.entries.map(\.name).sorted()
        try assertEqual(names, [nfcCafe, "Folder", "notes.txt", "report.txt"], "Expected exact deduplicated NFC/case-updated root entries")

        let checkNotes = work.appendingPathComponent("notes_check.txt")
        try UDFSessionReader.extractEntry(from: discURL, sessionStartLBA: nwa2, lastRecordedLBA: s2.lastRecordedLBA, relativePath: "notes.txt", to: checkNotes)
        try assertEqual(String(decoding: try Data(contentsOf: checkNotes), as: UTF8.self), "keep-content", "Case-only rename must preserve file data")

        let checkCafe = work.appendingPathComponent("cafe_check.txt")
        try UDFSessionReader.extractEntry(from: discURL, sessionStartLBA: nwa2, lastRecordedLBA: s2.lastRecordedLBA, relativePath: nfcCafe, to: checkCafe)
        try assertEqual(String(decoding: try Data(contentsOf: checkCafe), as: UTF8.self), "nfc-v2")

        // 3. Reject >254-byte CS0 filename, directory-into-descendant rename, and type-mismatch rename
        let tooLongASCII = String(repeating: "a", count: 260)
        do {
            _ = try UDFSpec.encodeCS0Strict(tooLongASCII, maxBytes: 254)
            throw AssertionFailure(description: "260-byte ASCII filename must throw")
        } catch BurnEngineError.burnFailed {}

        let tooLongCJK = String(repeating: "中", count: 130) // 1 + 260 = 261 bytes > 254
        do {
            _ = try UDFSpec.encodeCS0Strict(tooLongCJK, maxBytes: 254)
            throw AssertionFailure(description: "130-char CJK filename (>254B CS0) must throw")
        } catch BurnEngineError.burnFailed {}

        do {
            _ = try UDFLiveSessionBuilder.buildIncrementalVATSession(
                previousDiscURL: discURL,
                previousSessionStartLBA: nwa2,
                previousLastRecordedLBA: s2.lastRecordedLBA,
                nextWritableLBA: nwa2 + 512,
                mutations: [.rename(fromPath: "Folder", toPath: "Folder/Nested/Folder")],
                outputURL: work.appendingPathComponent("bad_desc.bin")
            )
            throw AssertionFailure(description: "Directory-into-descendant rename must throw")
        } catch BurnEngineError.burnFailed {}

        do {
            _ = try UDFLiveSessionBuilder.buildIncrementalVATSession(
                previousDiscURL: discURL,
                previousSessionStartLBA: nwa2,
                previousLastRecordedLBA: s2.lastRecordedLBA,
                nextWritableLBA: nwa2 + 512,
                mutations: [.rename(fromPath: "notes.txt", toPath: "Folder")],
                outputURL: work.appendingPathComponent("bad_type.bin")
            )
            throw AssertionFailure(description: "File-onto-directory rename must throw")
        } catch BurnEngineError.burnFailed {}

        // 4. Top-level symlink skipped cleanly by UDFLiveSessionBuilder.mutations(fromStagedItems:)
        let realTarget = work.appendingPathComponent("real_target.txt")
        try Data("hello".utf8).write(to: realTarget)
        let symURL = work.appendingPathComponent("link_to_real.txt")
        try fm.createSymbolicLink(at: symURL, withDestinationURL: realTarget)
        let symStaged = StagedItem(name: "link_to_real.txt", sourceURL: symURL, isDirectory: false, sizeBytes: 5)
        let symMuts = try UDFLiveSessionBuilder.mutations(fromStagedItems: [symStaged], ignoreMacOSMetadata: true)
        try assertTrue(symMuts.isEmpty, "Top-level symlink must be skipped cleanly")

        // 5. Atomic export directory protection: extracting a file onto an existing directory must throw & preserve directory!
        let existingDir = work.appendingPathComponent("do_not_clobber_dir", isDirectory: true)
        try fm.createDirectory(at: existingDir, withIntermediateDirectories: true)
        let sentinel = existingDir.appendingPathComponent("sentinel.txt")
        try Data("precious".utf8).write(to: sentinel)
        do {
            try UDFSessionReader.extractEntry(
                from: discURL,
                sessionStartLBA: nwa2,
                lastRecordedLBA: s2.lastRecordedLBA,
                relativePath: "notes.txt",
                to: existingDir
            )
            throw AssertionFailure(description: "Extracting a file onto an existing directory must fail")
        } catch BurnEngineError.commandFailed {}
        try assertTrue(fm.fileExists(atPath: sentinel.path), "Existing directory contents must remain intact after rejected file export")

        // 6. UDF volume label sanitization supports > 16 chars (up to 127 CS0 bytes) & NFC normalizes
        let longUDFName = StagingPlanner.sanitizeUDFVolumeName("DiscDeck_2026_Live_UDF_Archive_Name")
        try assertEqual(longUDFName, "DiscDeck_2026_Live_UDF_Archive_Name")
        try assertEqual(StagingPlanner.sanitizeUDFVolumeName("Cafe\u{0301}/2026"), "Caf\u{00E9}_2026")
    }

    static func testLargeFileLongADEncodingAndInlineLimitGuard() throws {
        // 5,000,000,000 bytes (~4.66 GiB > 4 GiB) -> 5 contiguous LongADs (each <= 0x3FFF_F800)
        let targetBytes: UInt64 = 5_000_000_000
        let ads = try UDFSpec.encodeLongADs(startingPBN: 100, byteLength: targetBytes, partitionRef: 0)
        try assertEqual(ads.count, 5 * 16, "5 GB file must encode into exactly 5 LongADs (80 bytes)")
        var sumBytes: UInt64 = 0
        var expectedPBN: UInt32 = 100
        for i in 0..<5 {
            let ad = UDFSpec.readLongAd(ads, i * 16)
            try assertEqual(ad.location.logicalBlockNumber, expectedPBN, "LongAD #\(i) must be contiguous")
            try assertEqual(ad.location.partitionReferenceNumber, 0)
            let len = UInt64(ad.byteLength & 0x3FFF_FFFF)
            try assertTrue(len <= UDFSpec.maxSingleExtentBytes, "Single extent must not exceed maxSingleExtentBytes")
            sumBytes += len
            expectedPBN &+= UInt32((len + 2047) / 2048)
        }
        try assertEqual(sumBytes, targetBytes, "Sum of encoded LongAD lengths must equal exact 5,000,000,000 bytes")

        // Single-sector FE/EFE inline AD byte limits
        try assertEqual(UDFSpec.maxInlineAllocationDescriptorBytes(extended: true), 1832)
        try assertEqual(UDFSpec.maxInlineAllocationDescriptorBytes(extended: false), 1872)

        // 200 GiB file would exceed single-sector EFE inline AD limit (> 1832 bytes)
        let hugeADs = try UDFSpec.encodeLongADs(startingPBN: 0, byteLength: 200 * 1_073_741_824, partitionRef: 0)
        try assertTrue(hugeADs.count > UDFSpec.maxInlineAllocationDescriptorBytes(extended: true), "200 GiB LongADs must exceed single-sector EFE inline limit")
    }

    private final class MockSCSIMMCTransport: SCSIMMCTransport {
        private(set) var hasExclusiveAccess: Bool = false
        var exclusiveQueue: [Int32] = [0]
        var cdbHandler: (([UInt8], SCSIDataDirection, inout Data, UInt32) -> (Int32, Int32, UInt64, UInt32, SCSISenseInfo))?
        private(set) var executedOpcodes: [UInt8] = []

        func isExclusiveAccessAvailable() -> Bool { true }

        func obtainExclusiveOnce() -> Int32 {
            let rc = exclusiveQueue.isEmpty ? 0 : exclusiveQueue.removeFirst()
            if rc == 0 { hasExclusiveAccess = true }
            return rc
        }

        func releaseExclusive() {
            hasExclusiveAccess = false
        }

        func execCDB(
            _ cdb: [UInt8],
            direction: SCSIDataDirection,
            data: inout Data,
            timeoutMs: UInt32
        ) -> (rc: Int32, ioReturn: Int32, transferred: UInt64, status: UInt32, sense: SCSISenseInfo) {
            executedOpcodes.append(cdb.first ?? 0)
            if let handler = cdbHandler {
                return handler(cdb, direction, &data, timeoutMs)
            }
            return (0, 0, UInt64(data.count), 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
        }

        func close() {
            hasExclusiveAccess = false
        }
    }

    static func testStaleSCSIWrite() throws {
        let drive = SCSIAuthoringDrive(registryEntryID: 11, opticalDriveRegistryID: 12,
            vendor: "Simulated", product: "Fixture", revision: "1", ioClass: "Offline")
        let transport = MockSCSIMMCTransport()
        let session = SCSIMMCSession(drive: drive, transport: transport)
        try session.obtainExclusiveAccess()
        var same = true
        session.checkMediaContinuity = {
            if !same { throw BurnEngineError.mediaChanged }
        }
        let buffer = Data(repeating: 7, count: 4099).dropFirst(3)
        do {
            try session.writeSectors(startLBA: 0, data: buffer, chunkSectors: 1) { _, _ in same = false }
            throw AssertionFailure(description: "Wrote the second packet after drive replacement")
        } catch BurnEngineError.mediaChanged {}
        try assertEqual(transport.executedOpcodes, [0x2a])
        try assertEqual(session.nonReadOnlyCDBCount, 1)
        same = true
        let image = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: image) }
        let contents = Data(repeating: 3, count: 2_048 * 10)
        try contents.write(to: image)
        var replacementFailed = false
        do {
            try session.writeFileStream(from: image, startLBA: 0, chunkSectors: 1) { done, _ in
                if done == 1 {
                    do { try contents.write(to: image, options: .atomic) }
                    catch { replacementFailed = true }
                }
            }
            throw AssertionFailure(description: "SCSI accepted a replaced image during streaming")
        } catch BurnEngineError.sourceChanged {}
        try assertTrue(!replacementFailed && session.nonReadOnlyCDBCount <= 5)
        session.close()
    }

    static func testIncompleteFormatReply() throws {
        let drive = SCSIAuthoringDrive(registryEntryID: 1, opticalDriveRegistryID: 2,
                                       vendor: "Test", product: "Virtual BD", revision: "01", ioClass: "Test")
        let transport = MockSCSIMMCTransport()
        let session = SCSIMMCSession(drive: drive, transport: transport)
        try session.obtainExclusiveAccess(maxBusyRetries: 0)
        defer { session.releaseExclusiveAccess() }
        for bytes in [0, 8, 12, 19, 20, 28, UInt64.max] {
            var issued: [UInt8] = []
            transport.cdbHandler = { command, _, data, _ in
                issued.append(command[0])
                let sense = SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0)
                guard command.first == 0x23, bytes > 0 else { return (-1, -1, 0, 0, sense) }
                data[3] = 24
                if bytes < 28 { data[15] = 16 }
                data[16] = 0x30 << 2
                return (0, 0, bytes, 0, sense)
            }
            do {
                try session.formatBDRE(timeoutSeconds: 1)
                throw AssertionFailure(description: "Missing capacity should fail before FORMAT UNIT")
            } catch is SCSIMMCError {}
            try assertEqual(issued, [0x23], "Unexpected command after \(bytes) bytes")
        }
    }

    static func testSCSIMMCFaultInjectionAndDriveMatching() throws {
        let fakeDrive = SCSIAuthoringDrive(
            registryEntryID: 0x1001,
            opticalDriveRegistryID: 0x2001,
            vendor: "ASUS",
            product: "SBW-06D5H-U",
            revision: "E102",
            ioClass: "IOSCSIPeripheralDeviceType05"
        )

        // 1. Busy retry backoff succeeds after 3 kIOReturnBusy responses
        let retryTransport = MockSCSIMMCTransport()
        let busyIOR = Int32(bitPattern: 0xE000_02D5)
        retryTransport.exclusiveQueue = [busyIOR, busyIOR, busyIOR, 0]
        let session = SCSIMMCSession(drive: fakeDrive, transport: retryTransport)
        try session.obtainExclusiveAccess(maxBusyRetries: 5, retryDelaySeconds: 0.001)
        try assertTrue(session.hasExclusiveAccess, "obtainExclusiveAccess must succeed after transient busy retries")

        // 2. SYNCHRONIZE CACHE CHECK CONDITION (3/0C/00 Write Error) MUST throw
        retryTransport.cdbHandler = { cdb, _, _, _ in
            if cdb.first == 0x35 {
                return (0, 0, 0, 2, SCSISenseInfo(senseKey: 0x03, asc: 0x0C, ascq: 0x00))
            }
            return (0, 0, 0, 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
        }
        do {
            try session.synchronizeCache(timeoutSeconds: 5)
            throw AssertionFailure(description: "SYNCHRONIZE CACHE CHECK CONDITION must throw")
        } catch SCSIMMCError.commandFailed(let op, _, let st, let sense) {
            try assertEqual(op, 0x35)
            try assertEqual(st, 2)
            try assertEqual(sense.senseKey, 0x03)
        }

        // 3. CLOSE TRACK/SESSION CHECK CONDITION (5/24/00 Invalid Field in CDB) MUST throw
        retryTransport.cdbHandler = { cdb, _, _, _ in
            if cdb.first == 0x5B {
                return (0, 0, 0, 2, SCSISenseInfo(senseKey: 0x05, asc: 0x24, ascq: 0x00))
            }
            return (0, 0, 0, 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
        }
        do {
            try session.closeTrackOrSession(function: .closeSessionBorder, timeoutSeconds: 5)
            throw AssertionFailure(description: "CLOSE TRACK/SESSION CHECK CONDITION must throw")
        } catch SCSIMMCError.commandFailed(let op, _, _, let sense) {
            try assertEqual(op, 0x5B)
            try assertEqual(sense.asc, 0x24)
        }

        // 4. FORMAT UNIT (BD-RE / DVD-RW) CHECK CONDITION MUST throw
        retryTransport.cdbHandler = { cdb, _, data, _ in
            if cdb.first == 0x23 {
                // READ FORMAT CAPACITIES: 4-byte header + 8-byte current/max (4096 blocks, descType=3) + 8-byte formattable (type 0x30 spare / 0x13 quick grow)
                var resp = Data(count: 28)
                resp[3] = 24
                // Current/max
                resp[4] = 0; resp[5] = 0; resp[6] = 0x10; resp[7] = 0x00
                resp[8] = 0x03; resp[9] = 0; resp[10] = 0x08; resp[11] = 0
                // BD-RE format type 0x30 (subtype 0)
                resp[12] = 0; resp[13] = 0; resp[14] = 0x10; resp[15] = 0x00
                resp[16] = 0x30 << 2; resp[17] = 0; resp[18] = 0; resp[19] = 0
                // DVD-RW format type 0x15 (Quick Format -> Restricted Overwrite)
                resp[20] = 0; resp[21] = 0; resp[22] = 0x10; resp[23] = 0x00
                resp[24] = 0x15 << 2; resp[25] = 0; resp[26] = 0; resp[27] = 0
                let n = min(data.count, resp.count)
                data.replaceSubrange(0..<n, with: resp.prefix(n))
                return (0, 0, UInt64(n), 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
            }
            if cdb.first == 0x04 {
                return (0, 0, 0, 2, SCSISenseInfo(senseKey: 0x05, asc: 0x26, ascq: 0x00))
            }
            return (0, 0, 0, 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
        }
        do {
            try session.formatBDRE(timeoutSeconds: 5)
            throw AssertionFailure(description: "BD-RE FORMAT UNIT CHECK CONDITION must throw")
        } catch SCSIMMCError.commandFailed(let op, _, _, _) {
            try assertEqual(op, 0x04)
        }
        do {
            try session.formatDVDRWRestrictedOverwrite(timeoutSeconds: 5)
            throw AssertionFailure(description: "DVD-RW FORMAT UNIT CHECK CONDITION must throw")
        } catch SCSIMMCError.commandFailed(let op, _, _, _) {
            try assertEqual(op, 0x04)
        }

        // 5. WRITE(10) GOOD status with short transfer MUST throw .shortTransfer
        retryTransport.cdbHandler = { cdb, _, data, _ in
            if cdb.first == 0x2A {
                return (0, 0, UInt64(data.count / 2), 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
            }
            return (0, 0, UInt64(data.count), 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
        }
        do {
            try session.writeSectors(startLBA: 0, data: Data(count: 4096), chunkSectors: 2)
            throw AssertionFailure(description: "Short WRITE(10) transfer must throw .shortTransfer")
        } catch SCSIMMCError.shortTransfer(let op, let expected, let actual) {
            try assertEqual(op, 0x2A)
            try assertEqual(expected, 4096)
            try assertEqual(actual, 2048)
        }

        // 6. WRITE(10) UInt32 LBA wraparound MUST throw before issuing CDB
        let opCountBeforeWrap = retryTransport.executedOpcodes.count
        do {
            try session.writeSectors(startLBA: UInt32.max - 1, data: Data(count: 4 * 2048), chunkSectors: 4)
            throw AssertionFailure(description: "UInt32 LBA wraparound must throw")
        } catch SCSIMMCError.unsupportedMedia {}
        try assertEqual(retryTransport.executedOpcodes.count, opCountBeforeWrap, "Wraparound must abort before executing CDB")

        // 7. Exact IORegistry ID drive matching (zero fuzzy/singleton fallback!)
        let driveA = SCSIAuthoringDrive(registryEntryID: 1001, opticalDriveRegistryID: 5001, vendor: "HL-DT-ST", product: "BD-RE BP60NB10", revision: "1.00", ioClass: "IOSCSIPeripheralDeviceType05")
        let driveB = SCSIAuthoringDrive(registryEntryID: 1002, opticalDriveRegistryID: 5002, vendor: "HL-DT-ST", product: "BD-RE BP60NB10", revision: "1.00", ioClass: "IOSCSIPeripheralDeviceType05")
        try assertEqual(BurnEngine.matchSCSIAuthoringDrive(driveID: "5002", candidates: [driveA, driveB]), driveB)
        try assertEqual(BurnEngine.matchSCSIAuthoringDrive(driveID: "1001", candidates: [driveA, driveB]), driveA)
        try assertEqual(BurnEngine.matchSCSIAuthoringDrive(driveID: "9999", candidates: [driveA]), nil, "Must NEVER fall back to singleton wrong drive")
        try assertEqual(BurnEngine.matchSCSIAuthoringDrive(driveID: "not-a-reg-id", candidates: [driveA]), nil)
    }

    static func testTrackProducerStrictPrepareAndFriendlySummary() throws {
        let fm = FileManager.default
        let image = fm.temporaryDirectory.appendingPathComponent("DiscDeckStrictProducer-\(UUID().uuidString).iso")
        defer { try? fm.removeItem(at: image) }
        let sectorSize = UInt32(MediaInfo.blockSize)
        var payload = Data()
        for b: UInt8 in [0xA1, 0xB2] {
            payload.append(Data(repeating: b, count: Int(sectorSize)))
        }
        try payload.write(to: image)

        // 1. Strict prepare rejects missing required keys and freeBlocks == 0
        let strictAppend = try ISOFileTrackProducer(
            fileURL: image,
            isDVDOrNewer: true,
            expectedSessionCount: 2,
            requiresAppendableMedia: true
        )
        try assertTrue(!strictAppend.prepare(nil, for: nil, toMedia: nil), "Appendable producer must reject nil mediaInfo")
        try assertTrue(strictAppend.lastFailureReason != nil, "Rejected prepare must record lastFailureReason")
        try assertTrue(!strictAppend.prepare(nil, for: nil, toMedia: [:]), "Empty mediaInfo dict must be rejected")
        try assertTrue(!strictAppend.prepare(nil, for: nil, toMedia: [DRDeviceMediaIsAppendableKey: true]), "Missing isBlank key must be rejected")
        try assertTrue(!strictAppend.prepare(nil, for: nil, toMedia: [
            DRDeviceMediaIsAppendableKey: true,
            DRDeviceMediaIsBlankKey: false,
            DRDeviceMediaSessionCountKey: 2,
            DRDeviceMediaBlocksFreeKey: 0
        ]), "freeBlocks == 0 must be rejected")

        try assertTrue(strictAppend.prepare(nil, for: nil, toMedia: [
            DRDeviceMediaIsAppendableKey: true,
            DRDeviceMediaIsBlankKey: false,
            DRDeviceMediaSessionCountKey: 2,
            DRDeviceMediaBlocksFreeKey: 100
        ]), "Valid complete appendable mediaInfo must pass prepare")

        // 2. producePreGap with nil buffer must return 0 safely without crashing
        var flags: UInt32 = 0
        let preGapBytes = strictAppend.producePreGap(for: nil, intoBuffer: nil, length: sectorSize, atAddress: 0, blockSize: sectorSize, ioFlags: &flags)
        try assertEqual(preGapBytes, 0, "nil buffer in producePreGap must safely return 0")
        try assertTrue(strictAppend.lastFailureReason?.contains("nil buffer") == true, "nil buffer must be recorded in lastFailureReason")

        // 3. produceData vs verifyData counters tracked independently
        var buf = [CChar](repeating: 0, count: Int(sectorSize))
        let wrote = buf.withUnsafeMutableBufferPointer {
            strictAppend.produceData(for: nil, intoBuffer: $0.baseAddress, length: sectorSize, atAddress: 0, blockSize: sectorSize, ioFlags: &flags)
        }
        try assertEqual(wrote, sectorSize)
        try assertEqual(strictAppend.totalBytesProduced, UInt64(sectorSize))
        try assertEqual(strictAppend.verifyBytesProduced, 0)
        strictAppend.cleanupTrack(afterBurn: nil)

        try assertTrue(strictAppend.prepareTrack(forVerification: nil), "prepareTrackForVerification must succeed")
        let verified = buf.withUnsafeBufferPointer {
            strictAppend.verifyData(for: nil, inBuffer: $0.baseAddress, length: sectorSize, atAddress: 0, blockSize: sectorSize, ioFlags: &flags)
        }
        try assertTrue(verified, "verifyData must match produced sector")
        try assertEqual(strictAppend.totalBytesProduced, UInt64(sectorSize), "verifyData must not double-count totalBytesProduced")
        try assertEqual(strictAppend.verifyBytesProduced, UInt64(sectorSize), "verifyData must increment verifyBytesProduced")
        try assertEqual(strictAppend.produceData(for: nil, intoBuffer: &buf, length: sectorSize,
            atAddress: UInt64(sectorSize), blockSize: sectorSize, ioFlags: &flags), sectorSize)
        try assertEqual(strictAppend.totalBytesProduced, UInt64(sectorSize))
        try assertEqual(strictAppend.verifyBytesProduced, UInt64(sectorSize) * 2)
        _ = strictAppend.cleanupTrack(afterVerification: nil)
        var recorded: [String: Any] = [DRDeviceMediaIsAppendableKey: NSNumber(value: 1),
            DRDeviceMediaSessionCountKey: 2, DRDeviceMediaBlocksUsedKey: 100, DRDeviceMediaBlocksFreeKey: 100]
        try assertTrue(strictAppend.prepare(nil, for: nil, toMedia: recorded))
        strictAppend.cleanupTrack(afterBurn: nil)
        recorded[DRDeviceMediaIsBlankKey] = NSNumber(value: 2)
        try assertTrue(!strictAppend.prepare(nil, for: nil, toMedia: recorded))


        // 4. BurnEngineError multi-line friendlySummary (zh-Hans extracts concise first line; non-zh-Hans uses localized fallback without CJK leakage)
        let rawErr = "刻录中有错误数据。\nDRStatusError=0x80020062 (kDRBurnFailedErr)\nSense: 05/21/02"
        try L10n.withLanguage("zh-Hans") {
            let info = BurnEngineError.presentable(from: BurnEngineError.burnFailed(rawErr))
            try assertEqual(info.message, "刻录中有错误数据。", "Multi-line error must extract concise first line as friendly message in zh-Hans")
            try assertEqual(info.technicalDetail, rawErr, "Full diagnostic detail must be preserved")
            let mismatch = "光盘写入后校验失败（LBA 319 数据不一致）。"
            let failure = BurnEngineError.burnFailed(mismatch).presentableInfo
            try assertTrue(failure.message.contains("保留原文件") && !failure.message.contains("LBA"))
            try assertEqual(failure.technicalDetail, mismatch)
        }
        try L10n.withLanguage("en") {
            let info = BurnEngineError.presentable(from: BurnEngineError.burnFailed(rawErr))
            try assertEqual(info.message, L10n.tr("error.burn_failed.fallback"), "Non-zh-Hans locales must not leak raw CJK into alert body")
            try assertEqual(info.technicalDetail, rawErr, "Full diagnostic detail must still be preserved")
            let mismatch = "光盘写入后校验失败（LBA 319 数据不一致）。"
            let failure = BurnEngineError.burnFailed(mismatch).presentableInfo
            try assertEqual(failure.message, L10n.tr("error.friendly.verify_mismatch"))
            try assertTrue(!failure.message.contains("LBA"))
            try assertEqual(failure.technicalDetail, mismatch)
        }
    }

    private static func patchImage(_ discURL: URL, atLBA lba: UInt64, withContentsOf chunkURL: URL) throws {
        let chunk = try Data(contentsOf: chunkURL)
        let handle = try FileHandle(forUpdating: discURL)
        defer { try? handle.close() }
        try handle.seek(toOffset: lba * 2048)
        try handle.write(contentsOf: chunk)
    }

    static func testErasedDVDPlusRW() throws {
        let drive = SCSIAuthoringDrive(registryEntryID: 1, opticalDriveRegistryID: 2,
            vendor: "TEST-VND", product: "DVDRAM TEST", revision: "1.00", ioClass: "IODVDServices")
        let transport = MockSCSIMMCTransport()
        let session = SCSIMMCSession(drive: drive, transport: transport)
        try session.obtainExclusiveAccess()
        defer { session.close() }
        var media = MediaInfo(state: .present, mediaType: "DVD+RW", isBlank: true, isOverwritable: true,
            isErasable: true, blocksFree: 8192, blocksOverwritable: 8192, bsdName: "disk5", registryEntryID: 10)
        let blocks = RewritableMediaPreLockFingerprint.erasedBlocks(for: media)
        try assertEqual(blocks, 8192)
        media.blocksUsed = 1
        try assertEqual(RewritableMediaPreLockFingerprint.erasedBlocks(for: media), nil)
        media.blocksUsed = 0
        media.registryEntryID = nil
        try assertEqual(RewritableMediaPreLockFingerprint.erasedBlocks(for: media), nil)

        let zero = Data(count: 2048)
        var samples: [UInt32: Data] = [0: zero, 16: zero, 32: zero, 256: zero, 272: zero, 7935: zero, 8191: zero]
        func fingerprint() -> RewritableMediaPreLockFingerprint {
            .init(expectedMediaType: "DVD+RW", expectedIsBlank: true, expectedSampleSectors: samples,
                  erasedDVDPlusRWBlocks: blocks)
        }
        var background: UInt8 = 3, sessions: UInt8 = 1, profile: UInt8 = 0x1A
        var event: UInt8 = 0, presence: UInt8 = 2, lastByte: UInt8 = 255
        var short = false, changed = false
        var liveTable = zero
        transport.cdbHandler = { cdb, _, data, _ in
            var count = data.count
            switch cdb[0] {
            case 0x4A: data = Data([0,6,4,16,event,presence,0,0])
            case 0x46: data[7] = profile
            case 0x51:
                data[1] = 32; data[2] = 0x1E; data[4] = sessions
                data[5] = 1; data[6] = 1; data[7] = background
            case 0x25: data = Data([0,0,31,lastByte,0,0,8,0])
            case 0x28:
                if short { count -= 1 }
                if cdb[4] == 1 && cdb[5] == 16 { data = liveTable }
                if changed && cdb[4] == 0 && cdb[5] == 16 { data[1] = 1 }
            default: break
            }
            return (0,0,UInt64(count),0,SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
        }
        func check(_ live: UInt64? = nil, different: Bool = false) throws {
            try BurnEngine.checkLockedRWIdentity(session, fingerprint: fingerprint(),
                expected: 10, live: live, differentMedia: different)
        }
        func reject(_ live: UInt64? = nil, different: Bool = false) throws {
            do {
                try check(live, different: different)
                throw AssertionFailure(description: "Unverified erased DVD+RW accepted")
            } catch BurnEngineError.mediaChanged {}
        }
        try check()
        background = 1
        try check()
        let table = UDFSpec.buildSparingTable(location: 272, sparingPacketLocations: [288, 304])
        samples[272] = table
        try reject() // pre-lock table missing under lock
        liveTable = table
        try check()
        background = 3
        try reject()
        background = 1
        liveTable[56] ^= 1
        samples[272] = liveTable
        try reject() // same bytes, invalid CRC
        liveTable = zero
        samples[272] = zero
        try reject(11)
        try reject(different: true)
        presence = 3; try reject(); presence = 2
        event = 2; try reject(); event = 0
        sessions = 2; try reject(); sessions = 1
        profile = 0x2A; try reject(); profile = 0x1A
        lastByte = 254; try reject(); lastByte = 255
        background = 2; try reject(); background = 3
        samples[256] = nil; try reject()
        samples[256] = Data(repeating: 1, count: 2048); try reject()
        samples[256] = zero
        short = true
        do {
            try check()
            throw AssertionFailure(description: "Short sector read accepted")
        } catch SCSIMMCError.shortTransfer {}
        short = false
        // Simulate a change after the initial check, immediately before WRITE(10).
        let fp = fingerprint()
        session.verifyFirstMutation = {
            try BurnEngine.checkLockedRWIdentity(session, fingerprint: fp, expected: 10, live: nil, differentMedia: false)
        }
        defer { session.verifyFirstMutation = nil }
        changed = true
        do {
            try session.writeSectors(startLBA: 0, data: zero)
            throw AssertionFailure(description: "Late replacement was not blocked")
        } catch BurnEngineError.mediaChanged {}
        try assertEqual(session.nonReadOnlyCDBCount, 0)
    }

    static func testMMCDeferredRetrySwapGuardsAndCDReadArgs() throws {
        // 1. CD 2352B DKIOCCDREAD must use explicit Mode 1 (0x02) / Mode 2 Form 1 (0x04), NEVER kCDSectorTypeUnknown (0x00)
        let cdTypes = RawSectorReader.cdUserDataSectorTypes(preferred: nil)
        try assertEqual(cdTypes, [RawSectorReader.kCDSectorTypeMode1, RawSectorReader.kCDSectorTypeMode2Form1], "CD read types must try Mode1 then Mode2Form1")
        try assertTrue(!cdTypes.contains(0x00), "kCDSectorTypeUnknown (0x00) must never be used with kCDSectorAreaUser (0x10)")
        try assertEqual(
            RawSectorReader.cdUserDataSectorTypes(preferred: RawSectorReader.kCDSectorTypeMode2Form1),
            [RawSectorReader.kCDSectorTypeMode2Form1, RawSectorReader.kCDSectorTypeMode1],
            "Preferred Mode2Form1 must be ordered first"
        )

        let fakeDrive = SCSIAuthoringDrive(
            registryEntryID: 0x3001,
            opticalDriveRegistryID: 0x4001,
            vendor: "PIONEER",
            product: "BDR-XD08",
            revision: "1.00",
            ioClass: "IOSCSIPeripheralDeviceType05"
        )

        // 2a. MMC CLOSE TRACK/SESSION (0x5B) returning 02/04/01 (becoming ready) followed by TUR GOOD
        //     must RE-ISSUE 0x5B and MUST FAIL if 0x5B never returns GOOD!
        let rejectCloseTransport = MockSCSIMMCTransport()
        var closeCountA = 0
        rejectCloseTransport.cdbHandler = { cdb, _, _, _ in
            if cdb.first == 0x5B {
                closeCountA += 1
                return (0, 0, 0, 2, SCSISenseInfo(senseKey: 0x02, asc: 0x04, ascq: 0x01))
            }
            // TEST UNIT READY returns GOOD immediately — old buggy code falsely reported success after 1 rejected 0x5B!
            return (0, 0, 0, 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
        }
        let closeSessA = SCSIMMCSession(drive: fakeDrive, transport: rejectCloseTransport)
        try closeSessA.obtainExclusiveAccess()
        do {
            try closeSessA.closeTrackOrSession(function: .closeTrack, trackNumber: 1, timeoutSeconds: 5)
            throw AssertionFailure(description: "CLOSE TRACK must NOT report success when 0x5B is never accepted with GOOD")
        } catch SCSIMMCError.commandFailed(let op, _, _, let sense) {
            try assertEqual(op, 0x5B)
            try assertEqual(sense.asc, 0x04)
            try assertEqual(sense.ascq, 0x01)
        }
        try assertTrue(closeCountA >= 2, "CLOSE TRACK must have retried after TUR became ready (saw \(closeCountA))")

        // 2b. First CLOSE (0x5B) returns 02/04/01, TUR returns GOOD, second CLOSE (0x5B) returns GOOD -> succeeds with exact 2 calls
        let retryCloseTransport = MockSCSIMMCTransport()
        var closeCountB = 0
        retryCloseTransport.cdbHandler = { cdb, _, _, _ in
            if cdb.first == 0x5B {
                closeCountB += 1
                if closeCountB == 1 {
                    return (0, 0, 0, 2, SCSISenseInfo(senseKey: 0x02, asc: 0x04, ascq: 0x01))
                }
                return (0, 0, 0, 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
            }
            return (0, 0, 0, 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
        }
        let closeSessB = SCSIMMCSession(drive: fakeDrive, transport: retryCloseTransport)
        try closeSessB.obtainExclusiveAccess()
        try closeSessB.closeTrackOrSession(function: .closeTrack, trackNumber: 1, timeoutSeconds: 5)
        try assertEqual(closeCountB, 2, "CLOSE TRACK must re-issue once and succeed when second 0x5B returns GOOD")

        // 2c. SYNCHRONIZE CACHE (0x35) returning 02/04/01 forever must throw instead of falsely succeeding
        let syncRejectTransport = MockSCSIMMCTransport()
        syncRejectTransport.cdbHandler = { cdb, _, _, _ in
            if cdb.first == 0x35 {
                return (0, 0, 0, 2, SCSISenseInfo(senseKey: 0x02, asc: 0x04, ascq: 0x01))
            }
            return (0, 0, 0, 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
        }
        let syncSess = SCSIMMCSession(drive: fakeDrive, transport: syncRejectTransport)
        try syncSess.obtainExclusiveAccess()
        do {
            try syncSess.synchronizeCache(timeoutSeconds: 5)
            throw AssertionFailure(description: "SYNCHRONIZE CACHE must not succeed when 0x35 never returns GOOD")
        } catch SCSIMMCError.commandFailed(let op, _, _, _) {
            try assertEqual(op, 0x35)
        }

        // 3. Swapped-disc under exclusive lock MUST abort with ZERO destructive CDBs (0x04, 0x2A, 0x35, 0x5B)!
        let destructiveOps: Set<UInt8> = [0x04, 0x2A, 0x35, 0x5B]
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeck-SwapGuard-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let discASec16 = Data(repeating: 0xAA, count: 2048)
        let discBSec16 = Data(repeating: 0xBB, count: 2048)

        // 3a. Same media family (DVD+RW non-blank), DIFFERENT LBA 16 content (swapped Disc B!) -> 0 destructive CDBs
        let swappedContentTransport = MockSCSIMMCTransport()
        var mediaEvent: UInt8 = 0
        swappedContentTransport.cdbHandler = { cdb, _, data, _ in
            switch cdb.first {
            case 0x4A:
                data = Data([0,6,4,16,mediaEvent,2,0,0])
                return (0,0,8,0,SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
            case 0x46: // GET CONFIGURATION -> DVD+RW (0x001A)
                var resp = Data(count: 8)
                resp[6] = 0x00; resp[7] = 0x1A
                data.replaceSubrange(0..<min(data.count, 8), with: resp.prefix(min(data.count, 8)))
                return (0, 0, UInt64(min(data.count, 8)), 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
            case 0x51: // READ DISC INFORMATION -> erasable, discStatus = 3 (formatted non-blank), bgFormat = 3
                var resp = Data(count: 34)
                resp[1] = 32
                resp[2] = 0x13 // erasable=1, discStatus=3
                resp[7] = 0x03 // bgFormatStatus=3
                data.replaceSubrange(0..<min(data.count, 34), with: resp.prefix(min(data.count, 34)))
                return (0, 0, UInt64(min(data.count, 34)), 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
            case 0x28: // READ(10) -> returns Disc B's LBA 16 bytes (0xBB instead of Disc A's 0xAA!)
                data.replaceSubrange(0..<min(data.count, discBSec16.count), with: discBSec16.prefix(min(data.count, discBSec16.count)))
                return (0, 0, UInt64(data.count), 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
            default:
                return (0, 0, UInt64(data.count), 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
            }
        }
        let swapSessA = SCSIMMCSession(drive: fakeDrive, transport: swappedContentTransport)
        let fpDiscA = RewritableMediaPreLockFingerprint(
            expectedMediaType: "DVD+RW",
            expectedIsBlank: false,
            expectedSampleSectors: [16: discASec16]
        )
        do {
            try BurnEngine.executeRewritableFormatInLock(
                session: swapSessA,
                fingerprint: fpDiscA, verifyIdentity: {},
                sanitizedLabel: "NEW_RW",
                stagedMutations: [],
                headURL: work.appendingPathComponent("unused_head.bin"),
                cancelHandle: nil,
                progress: { _ in }
            )
            throw AssertionFailure(description: "Swapped DVD+RW Disc B must fail with mediaChanged")
        } catch BurnEngineError.mediaChanged {}
        try assertEqual(
            swappedContentTransport.executedOpcodes.filter { destructiveOps.contains($0) },
            [],
            "Zero destructive CDBs may be sent when swapped disc fails in-lock fingerprint check"
        )

        // Some optical drives detach IOMedia while the kernel yields exclusive access.
        let proven = RewritableMediaPreLockFingerprint(expectedMediaType: "DVD+RW", expectedIsBlank: false,
            expectedSampleSectors: [0: discBSec16, 16: discBSec16, 256: discBSec16, 272: discBSec16])
        func locked(_ fp: RewritableMediaPreLockFingerprint, _ live: UInt64?, _ changed: Bool) throws {
            try BurnEngine.checkLockedRWIdentity(swapSessA, fingerprint: fp, expected: 10,
                                                 live: live, differentMedia: changed)
        }
        try locked(proven, nil, false)
        let changedSector = RewritableMediaPreLockFingerprint(expectedMediaType: "DVD+RW", expectedIsBlank: false,
            expectedSampleSectors: [0: discBSec16, 16: discBSec16, 256: discBSec16, 272: discASec16])
        let blank = RewritableMediaPreLockFingerprint(expectedMediaType: "DVD+RW",
            expectedIsBlank: true, expectedSampleSectors: [:])
        for (fp, id, changed) in [(proven, UInt64?(11), false), (proven, nil, true),
                                  (changedSector, nil, false), (fpDiscA, nil, false), (blank, nil, false)] {
            do {
                try locked(fp, id, changed)
                throw AssertionFailure(description: "Accepted unproven media after IOMedia detach")
            } catch BurnEngineError.mediaChanged {}
        }
        mediaEvent = 2
        do {
            try locked(proven, nil, false)
            throw AssertionFailure(description: "Ignored media event")
        } catch BurnEngineError.mediaChanged {}
        try assertEqual(swapSessA.nonReadOnlyCDBCount, 0)
        let empty = RewritableMediaPreLockFingerprint(expectedMediaType: "DVD+RW",
            expectedIsBlank: false, expectedSampleSectors: [:])
        do {
            _ = try BurnEngine.verifyRewritableFingerprintInLock(empty, on: swapSessA)
            throw AssertionFailure(description: "Empty nonblank fingerprint accepted")
        } catch BurnEngineError.mediaChanged {}
        let zeros = RewritableMediaPreLockFingerprint(expectedMediaType: "DVD+RW",
            expectedIsBlank: false, expectedSampleSectors: [0: Data(count: 2048)])
        try assertTrue(!zeros.hasRequiredEvidence && !empty.hasRequiredEvidence && fpDiscA.hasRequiredEvidence)
        let attention = MockSCSIMMCTransport()
        attention.cdbHandler = { _, _, _, _ in
            (0, 0, 0, 2, SCSISenseInfo(senseKey: 6, asc: 0x28, ascq: 0))
        }
        let changed = SCSIMMCSession(drive: fakeDrive, transport: attention)
        do {
            try BurnEngine.executeRewritableFormatInLock(session: changed, fingerprint: fpDiscA, verifyIdentity: {},
                sanitizedLabel: "NEW", stagedMutations: [], headURL: work.appendingPathComponent("unused"),
                cancelHandle: nil, progress: { _ in })
            throw AssertionFailure(description: "Changed disc was accepted")
        } catch BurnEngineError.mediaChanged {}
        try assertEqual(attention.executedOpcodes, [0x00])
        let lastMoment = MockSCSIMMCTransport()
        let guarded = SCSIMMCSession(drive: fakeDrive, transport: lastMoment)
        try guarded.obtainExclusiveAccess()
        guarded.verifyFirstMutation = { throw BurnEngineError.mediaChanged }
        do {
            try guarded.synchronizeCache(timeoutSeconds: 1)
            throw AssertionFailure(description: "Last identity guard bypassed")
        } catch BurnEngineError.mediaChanged {}
        try assertTrue(lastMoment.executedOpcodes.isEmpty)
        try assertEqual(guarded.nonReadOnlyCDBCount, 0)

        // 3b. Open-packet VAT append: same geometry (trackStart=0, NWA=512, free=1000) but 1-byte-different VAT ICB -> mediaChanged
        let swappedVATTransport = MockSCSIMMCTransport()
        let expectedVATSec = Data(repeating: 0x33, count: 2048)
        var actualVATSec = expectedVATSec
        actualVATSec[100] ^= 0x01
        var profile: UInt8 = 0x1B
        var trackFlags: UInt8 = 0
        swappedVATTransport.cdbHandler = { cdb, _, data, _ in
            switch cdb.first {
            case 0x46: // DVD+R (0x001B)
                var resp = Data(count: 8)
                resp[6] = 0x00; resp[7] = profile
                data.replaceSubrange(0..<min(data.count, 8), with: resp.prefix(min(data.count, 8)))
                return (0, 0, 8, 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
            case 0x52: // READ TRACK INFORMATION (36B): start=0, nwa=512 (valid), free=1000
                var resp = Data(count: 36)
                resp[1] = 34; resp[2] = 1; resp[3] = 1
                resp[6] = trackFlags; resp[7] = 0x01 // nwaValid
                resp[12] = 0; resp[13] = 0; resp[14] = 0x02; resp[15] = 0x00 // NWA = 512
                resp[16] = 0; resp[17] = 0; resp[18] = 0x03; resp[19] = 0xE8 // freeBlocks = 1000
                data.replaceSubrange(0..<min(data.count, 36), with: resp.prefix(min(data.count, 36)))
                return (0, 0, 36, 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
            case 0x28: // READ(10) returns 1-byte-different VAT ICB sector
                data.replaceSubrange(0..<min(data.count, actualVATSec.count), with: actualVATSec.prefix(min(data.count, actualVATSec.count)))
                return (0, 0, UInt64(data.count), 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
            default:
                return (0, 0, UInt64(data.count), 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
            }
        }
        let swapVATSess = SCSIMMCSession(drive: fakeDrive, transport: swappedVATTransport)
        try swapVATSess.obtainExclusiveAccess()
        do {
            _ = try BurnEngine.verifyOpenPacketVATIdentityInLock(
                session: swapVATSess,
                openTrackNumber: 1,
                expectedTrackStartLBA: 0,
                expectedNWA: 512,
                requiredBlocks: 32,
                expectedVATLBA: 511,
                expectedVATSector: expectedVATSec
            )
            throw AssertionFailure(description: "1-byte VAT mismatch on same-geometry disc must throw mediaChanged")
        } catch BurnEngineError.mediaChanged {}

        actualVATSec = expectedVATSec
        profile = 0x0A
        func openCD(_ flags: UInt8, expected: Bool = true) throws -> MMCProfile {
            trackFlags = flags
            return try BurnEngine.verifyOpenPacketVATIdentityInLock(session: swapVATSess,
                openTrackNumber: 1, expectedTrackStartLBA: 0, expectedNWA: 512, requiredBlocks: 32,
                expectedVATLBA: 511, expectedVATSector: expectedVATSec, expectedCDRW: expected)
        }
        try assertEqual(try openCD(0x21), .cdRW)
        for (flags, expected) in [(0x31, true), (0x01, true), (0x61, true), (0x21, false)] {
            do {
                _ = try openCD(UInt8(flags), expected: expected)
                throw AssertionFailure(description: "CD-RW VAT accepted incompatible track or swapped profile")
            } catch BurnEngineError.mediaChanged {}
        }
        try assertEqual(swapVATSess.nonReadOnlyCDBCount, 0)
    }

    static func testUDFHardLinksStaleVATCorruptFIDAndSparableFailure() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeck-UDFHardening-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        // 1. UDF Hard Links: deleting link_a.txt MUST preserve link_b.txt, keep shared VBN alive,
        //    decrement fileLinkCount to 1, and pass Apple fsck_udf!
        let sharedPayload = Data("HARD_LINK_SHARED_CONTENT_2026".utf8)
        let hlDiscURL = work.appendingPathComponent("hardlink_disc.img")
        let hlS1 = try UDFLiveSessionBuilder.buildInitialVATSession(
            volumeName: "HARDLINK_TEST",
            mediaCapacityBlocks: 16_384,
            mutations: [
                .addOrReplaceData(relativePath: "link_a.txt", data: sharedPayload),
                .addOrReplaceData(relativePath: "link_b.txt", data: Data("placeholder".utf8))
            ],
            outputURL: hlDiscURL
        )
        // Patch link_b.txt's FID in root dir to point to link_a.txt's VBN + update link_a's EFE fileLinkCount = 2!
        var hlRaw = try Data(contentsOf: hlDiscURL)
        let listHL = try UDFSessionReader.listEntries(url: hlDiscURL, sessionStartLBA: 0, lastRecordedLBA: hlS1.lastRecordedLBA)
        guard let entryA = listHL.entries.first(where: { $0.name == "link_a.txt" }),
              let entryB = listHL.entries.first(where: { $0.name == "link_b.txt" }) else {
            throw AssertionFailure(description: "Missing link_a/link_b in hardlink fixture")
        }
        let targetVBN = entryA.icb.location.logicalBlockNumber
        // Locate link_b.txt FID inside root dir EFE and point its LongAd LBN -> targetVBN, uniqueID -> entryA.uniqueID
        guard let nameBRange = hlRaw.range(of: Data("link_b.txt".utf8), options: .backwards) else {
            throw AssertionFailure(description: "Could not locate link_b.txt FID")
        }
        let fidBOffset = nameBRange.lowerBound - 39
        try assertEqual(UDFSpec.readUInt16LE(hlRaw, fidBOffset), UDFSpec.TagID.fileIdentifierDescriptor.rawValue)
        // A second live record with the same display path is ambiguous even if
        // its descriptor and containing directory are otherwise well-formed.
        var duplicate = hlRaw
        duplicate.replaceSubrange(nameBRange, with: "link_a.txt".utf8)
        for offset in [fidBOffset, fidBOffset / 2048 * 2048] {
            let length = Int(UDFSpec.readUInt16LE(duplicate, offset + 10))
            let crc = UDFSpec.crc16(duplicate, start: offset + 16, length: length)
            UDFSpec.writeUInt16LE(&duplicate, offset + 8, crc)
            duplicate[offset + 4] = UDFSpec.tagChecksum(duplicate, at: offset)
        }
        let duplicateURL = work.appendingPathComponent("duplicate.img")
        try duplicate.write(to: duplicateURL)
        do {
            _ = try UDFSessionReader.listEntries(url: duplicateURL, sessionStartLBA: 0, lastRecordedLBA: hlS1.lastRecordedLBA)
            throw AssertionFailure(description: "Duplicate live UDF directory entry was selectable")
        } catch BurnEngineError.commandFailed(let message) {
            try assertTrue(message.contains("同名"), message)
        }
        UDFSpec.writeUInt32LE(&hlRaw, fidBOffset + 24, targetVBN) // LongAd.location.lbn
        UDFSpec.writeUInt32LE(&hlRaw, fidBOffset + 32, UInt32(truncatingIfNeeded: entryA.uniqueID))
        // Re-sign FID B Tag CRC & Checksum
        let fidBCRCLen = Int(UDFSpec.readUInt16LE(hlRaw, fidBOffset + 10))
        UDFSpec.writeUInt16LE(&hlRaw, fidBOffset + 8, UDFSpec.crc16(hlRaw, start: fidBOffset + 16, length: fidBCRCLen))
        hlRaw[fidBOffset + 4] = UDFSpec.tagChecksum(hlRaw, at: fidBOffset)
        // Re-sign Root Dir EFE Tag CRC & Checksum
        let rootEFESector = (fidBOffset / 2048) * 2048
        let rootCRCLen = Int(UDFSpec.readUInt16LE(hlRaw, rootEFESector + 10))
        UDFSpec.writeUInt16LE(&hlRaw, rootEFESector + 8, UDFSpec.crc16(hlRaw, start: rootEFESector + 16, length: rootCRCLen))
        hlRaw[rootEFESector + 4] = UDFSpec.tagChecksum(hlRaw, at: rootEFESector)
        // Update link_a.txt's EFE fileLinkCount = 2 (find EFE whose TagLocation == targetVBN & TagID == 266)
        var patchedEFEA = false
        for lba in 272..<Int(hlS1.lastRecordedLBA) {
            let off = lba * 2048
            if UDFSpec.readUInt16LE(hlRaw, off) == UDFSpec.TagID.extendedFileEntry.rawValue,
               UDFSpec.readUInt32LE(hlRaw, off + 12) == targetVBN {
                UDFSpec.writeUInt16LE(&hlRaw, off + 48, 2) // fileLinkCount = 2
                let crcL = Int(UDFSpec.readUInt16LE(hlRaw, off + 10))
                UDFSpec.writeUInt16LE(&hlRaw, off + 8, UDFSpec.crc16(hlRaw, start: off + 16, length: crcL))
                hlRaw[off + 4] = UDFSpec.tagChecksum(hlRaw, at: off)
                patchedEFEA = true
                break
            }
        }
        try assertTrue(patchedEFEA, "Patched shared EFE fileLinkCount to 2")
        // Also free old unused entryB VBN in VAT? No need for test — both links now resolve to targetVBN!
        _ = entryB
        try hlRaw.write(to: hlDiscURL)

        // Verify both hard links read sharedPayload before delete
        let checkB1 = work.appendingPathComponent("hl_b_before.txt")
        try UDFSessionReader.extractEntry(from: hlDiscURL, sessionStartLBA: 0, lastRecordedLBA: hlS1.lastRecordedLBA, relativePath: "link_b.txt", to: checkB1)
        try assertEqual(try Data(contentsOf: checkB1), sharedPayload, "Hard link B must read shared payload before deletion")

        // Delete link_a.txt in Gen 2 -> link_b.txt MUST survive and still read sharedPayload!
        let hlNWA2 = hlS1.lastRecordedLBA + 1
        let hlS2URL = work.appendingPathComponent("hl_s2.bin")
        let hlS2 = try UDFLiveSessionBuilder.buildIncrementalVATSession(
            previousDiscURL: hlDiscURL,
            previousSessionStartLBA: 0,
            previousLastRecordedLBA: hlS1.lastRecordedLBA,
            nextWritableLBA: hlNWA2,
            mutations: [.delete(relativePath: "link_a.txt")],
            includeSessionHeader: false,
            outputURL: hlS2URL
        )
        try patchImage(hlDiscURL, atLBA: hlNWA2, withContentsOf: hlS2URL)
        let hlList2 = try UDFSessionReader.listEntries(url: hlDiscURL, sessionStartLBA: 0, lastRecordedLBA: hlS2.lastRecordedLBA)
        try assertEqual(hlList2.entries.map(\.name), ["link_b.txt"], "Only link_b.txt should remain after deleting link_a.txt")
        let checkB2 = work.appendingPathComponent("hl_b_after.txt")
        try UDFSessionReader.extractEntry(from: hlDiscURL, sessionStartLBA: 0, lastRecordedLBA: hlS2.lastRecordedLBA, relativePath: "link_b.txt", to: checkB2)
        try assertEqual(try Data(contentsOf: checkB2), sharedPayload, "Surviving hard link B must remain intact after deleting link_a.txt")

        // 2. Stale VAT rejection: corrupt Gen 2 VAT ICB sector -> read-only recovers Gen 1 with flag,
        //    incremental build MUST refuse to commit over stale Gen 1!
        var staleRaw = try Data(contentsOf: hlDiscURL)
        let gen2VATOff = Int(hlS2.lastRecordedLBA) * 2048
        staleRaw[gen2VATOff + 8] ^= 0xFF // Corrupt Gen 2 VAT ICB CRC (non-zero sector!)
        let staleURL = work.appendingPathComponent("stale_vat.img")
        try staleRaw.write(to: staleURL)

        let recoveredInfo = try UDFSessionReader.inspectVolume(url: staleURL, sessionStartLBA: 0, lastRecordedLBA: hlS2.lastRecordedLBA)
        try assertTrue(recoveredInfo.vatRecoveredFromOlderSnapshot, "Recovering Gen 1 past corrupt Gen 2 VAT must flag vatRecoveredFromOlderSnapshot")
        try assertEqual(recoveredInfo.vatICBLBA, hlS1.lastRecordedLBA, "Read-only recovery should find Gen 1 VAT")

        do {
            _ = try UDFLiveSessionBuilder.buildIncrementalVATSession(
                previousDiscURL: staleURL,
                previousSessionStartLBA: 0,
                previousLastRecordedLBA: hlS2.lastRecordedLBA,
                nextWritableLBA: hlS2.lastRecordedLBA + 1,
                mutations: [.addOrReplaceData(relativePath: "new.txt", data: Data("x".utf8))],
                includeSessionHeader: false,
                outputURL: work.appendingPathComponent("stale_out.bin")
            )
            throw AssertionFailure(description: "buildIncrementalVATSession must refuse to commit over stale VAT after corrupt newer sector")
        } catch BurnEngineError.burnFailed {}

        // Also test I/O read error on Gen 2 VAT LBA via failing mock backend!
        final class FailingTailBlockReader: UDFBlockReadable {
            let image: Data
            let failingLBA: UInt64
            let sectorSize: Int = 2048
            var totalSectorsIfRegularFile: UInt64? { nil }
            init(image: Data, failingLBA: UInt64) { self.image = image; self.failingLBA = failingLBA }
            func readAlignedSectors(lba: UInt64, count: Int) throws -> Data {
                if lba <= failingLBA && failingLBA < lba + UInt64(count) {
                    throw BurnEngineError.commandFailed("Simulated media read error at LBA \(failingLBA)")
                }
                let start = Int(lba) * 2048
                return image.subdata(in: start..<(start + count * 2048))
            }
        }
        let ioErrBackend = FailingTailBlockReader(image: try Data(contentsOf: hlDiscURL), failingLBA: hlS2.lastRecordedLBA)
        do {
            _ = try UDFLiveSessionBuilder.buildIncrementalVATSession(
                previousBackend: ioErrBackend,
                previousSessionStartLBA: 0,
                previousLastRecordedLBA: hlS2.lastRecordedLBA,
                nextWritableLBA: hlS2.lastRecordedLBA + 1,
                mutations: [.addOrReplaceData(relativePath: "new.txt", data: Data("x".utf8))],
                includeSessionHeader: false,
                outputURL: work.appendingPathComponent("ioerr_out.bin")
            )
            throw AssertionFailure(description: "buildIncrementalVATSession must reject unreadable newer VAT sector")
        } catch BurnEngineError.burnFailed {}

        // 3. FID truncated CRC length & invalid filename ("/") MUST throw instead of silently skipping
        var shortCRCRaw = try Data(contentsOf: hlDiscURL)
        guard let nameB2Range = shortCRCRaw.range(of: Data("link_b.txt".utf8), options: .backwards) else {
            throw AssertionFailure(description: "Could not locate link_b.txt FID in gen2")
        }
        let fid2Off = nameB2Range.lowerBound - 39
        // Forge a tiny descriptorCRCLength = 4 with matching CRC over those 4 bytes + re-sign enclosing EFE!
        UDFSpec.writeUInt16LE(&shortCRCRaw, fid2Off + 10, 4)
        UDFSpec.writeUInt16LE(&shortCRCRaw, fid2Off + 8, UDFSpec.crc16(shortCRCRaw, start: fid2Off + 16, length: 4))
        shortCRCRaw[fid2Off + 4] = UDFSpec.tagChecksum(shortCRCRaw, at: fid2Off)
        let efe2Sec = (fid2Off / 2048) * 2048
        let efe2CRCLen = Int(UDFSpec.readUInt16LE(shortCRCRaw, efe2Sec + 10))
        UDFSpec.writeUInt16LE(&shortCRCRaw, efe2Sec + 8, UDFSpec.crc16(shortCRCRaw, start: efe2Sec + 16, length: efe2CRCLen))
        shortCRCRaw[efe2Sec + 4] = UDFSpec.tagChecksum(shortCRCRaw, at: efe2Sec)
        do {
            _ = try UDFSessionReader.listEntries(
                backend: StrictAlignedMockBlockReader(image: shortCRCRaw, simulateRawDevice: false),
                sessionStartLBA: 0,
                lastRecordedLBA: hlS2.lastRecordedLBA
            )
            throw AssertionFailure(description: "Truncated FID descriptorCRCLength must be rejected")
        } catch BurnEngineError.commandFailed {}

        // Invalid filename containing "/" inside a valid-CRC FID must throw instead of silently skipping
        var badNameRaw = try Data(contentsOf: hlDiscURL)
        badNameRaw[nameB2Range.lowerBound] = UInt8(ascii: "/")
        let fidBadCRCLen = Int(UDFSpec.readUInt16LE(badNameRaw, fid2Off + 10))
        UDFSpec.writeUInt16LE(&badNameRaw, fid2Off + 8, UDFSpec.crc16(badNameRaw, start: fid2Off + 16, length: fidBadCRCLen))
        badNameRaw[fid2Off + 4] = UDFSpec.tagChecksum(badNameRaw, at: fid2Off)
        UDFSpec.writeUInt16LE(&badNameRaw, efe2Sec + 8, UDFSpec.crc16(badNameRaw, start: efe2Sec + 16, length: efe2CRCLen))
        badNameRaw[efe2Sec + 4] = UDFSpec.tagChecksum(badNameRaw, at: efe2Sec)
        do {
            _ = try UDFSessionReader.listEntries(
                backend: StrictAlignedMockBlockReader(image: badNameRaw, simulateRawDevice: false),
                sessionStartLBA: 0,
                lastRecordedLBA: hlS2.lastRecordedLBA
            )
            throw AssertionFailure(description: "Invalid FID filename '/' must throw instead of being silently dropped")
        } catch BurnEngineError.commandFailed {}

        // 4. Sparable Partition: ALL Sparing Tables corrupt MUST throw; multiple valid tables MUST pick highest seqNum!
        let spURL = work.appendingPathComponent("sparable_seq.img")
        let truePayload = Data("HIGHEST_SEQ_SPARING_PAYLOAD".utf8)
        _ = try UDFLiveSessionBuilder.buildOverwriteUDFImage(
            volumeName: "SPARE_SEQ",
            totalBlocks: 4096,
            mutations: [.addOrReplaceData(relativePath: "data.bin", data: truePayload)],
            includeSparablePartition: true,
            eccAlignmentBlocks: 16,
            outputURL: spURL
        )
        var spAllBad = try Data(contentsOf: spURL)
        let spLVD = spAllBad.subdata(in: 35 * 2048 ..< 36 * 2048)
        let tblLoc0 = Int(UDFSpec.readUInt32LE(spLVD, 440 + 48))
        let tblLoc1 = Int(UDFSpec.readUInt32LE(spLVD, 440 + 52))
        spAllBad[tblLoc0 * 2048 + 8] ^= 0xFF
        spAllBad[tblLoc1 * 2048 + 8] ^= 0xFF
        do {
            _ = try UDFSessionReader.inspectVolume(
                backend: StrictAlignedMockBlockReader(image: spAllBad, simulateRawDevice: false)
            )
            throw AssertionFailure(description: "All Sparing Tables corrupt must throw instead of silently returning unremapped sectors")
        } catch BurnEngineError.commandFailed {}

        // Sequence number priority: Table 0 (seq=2) maps to corrupted spare packet; Table 1 (seq=9) maps to good spare packet!
        var spSeqRaw = try Data(contentsOf: spURL)
        let pdPartStart = UDFSpec.readUInt32LE(spSeqRaw, 34 * 2048 + 188)
        guard let dataRange = spSeqRaw.range(of: truePayload) else {
            throw AssertionFailure(description: "Could not locate data.bin in sparable_seq.img")
        }
        let dataLBA = UInt32(dataRange.lowerBound / 2048)
        let origPktLBN = ((dataLBA - pdPartStart) / 16) * 16
        let origPktDiskLBA = pdPartStart + origPktLBN
        let spareGoodLBA: UInt32 = 288
        let spareBadLBA: UInt32 = 304
        let goodPktBytes = spSeqRaw.subdata(in: Int(origPktDiskLBA) * 2048 ..< Int(origPktDiskLBA + 16) * 2048)
        spSeqRaw.replaceSubrange(Int(spareGoodLBA) * 2048 ..< Int(spareGoodLBA + 16) * 2048, with: goodPktBytes)
        spSeqRaw.replaceSubrange(Int(spareBadLBA) * 2048 ..< Int(spareBadLBA + 16) * 2048, with: Data(repeating: 0xCC, count: 16 * 2048))
        spSeqRaw.replaceSubrange(Int(origPktDiskLBA) * 2048 ..< Int(origPktDiskLBA + 16) * 2048, with: Data(repeating: 0xDD, count: 16 * 2048))

        func patchSparingTable(_ img: inout Data, atLBA tblLBA: Int, seqNum: UInt32, mappedLBA: UInt32) {
            let base = tblLBA * 2048
            UDFSpec.writeUInt32LE(&img, base + 52, seqNum)
            UDFSpec.writeUInt32LE(&img, base + 56, origPktLBN)
            UDFSpec.writeUInt32LE(&img, base + 60, mappedLBA)
            let crcL = Int(UDFSpec.readUInt16LE(img, base + 10))
            UDFSpec.writeUInt16LE(&img, base + 8, UDFSpec.crc16(img, start: base + 16, length: crcL))
            img[base + 4] = UDFSpec.tagChecksum(img, at: base)
        }
        patchSparingTable(&spSeqRaw, atLBA: tblLoc0, seqNum: 2, mappedLBA: spareBadLBA)
        patchSparingTable(&spSeqRaw, atLBA: tblLoc1, seqNum: 9, mappedLBA: spareGoodLBA)

        let seqOut = work.appendingPathComponent("seq_data.bin")
        try UDFSessionReader.extractEntry(
            backend: StrictAlignedMockBlockReader(image: spSeqRaw, simulateRawDevice: false),
            relativePath: "data.bin",
            to: seqOut
        )
        try assertEqual(try Data(contentsOf: seqOut), truePayload, "Higher sequenceNumber Sparing Table (seq=9) must win over seq=2")

        // 5. 127-CJK-char (255B CS0) filename passes, buildInitialVATSession enforces capacity,
        //    public buildIncrementalVATSession rejects same input/output URL, and UInt64.max sessionStartLBA does not trap!
        let max127CJK = String(repeating: "汉", count: 127)
        let enc127 = try UDFSpec.encodeCS0Strict(max127CJK)
        try assertEqual(enc127.count, 255, "127 CJK chars must encode to exact 255 bytes (full ECMA-167 L_FI)")

        do {
            _ = try UDFLiveSessionBuilder.buildInitialVATSession(
                volumeName: "TOO_SMALL",
                mediaCapacityBlocks: 600,
                mutations: [.addOrReplaceData(relativePath: "big.bin", data: Data(repeating: 0x42, count: 1_500_000))],
                outputURL: work.appendingPathComponent("too_small.img")
            )
            throw AssertionFailure(description: "buildInitialVATSession must reject image exceeding mediaCapacityBlocks")
        } catch BurnEngineError.burnFailed {}

        do {
            _ = try UDFLiveSessionBuilder.buildIncrementalVATSession(
                previousDiscURL: hlDiscURL,
                previousSessionStartLBA: 0,
                previousLastRecordedLBA: hlS2.lastRecordedLBA,
                nextWritableLBA: hlS2.lastRecordedLBA + 1,
                mutations: [.addOrReplaceData(relativePath: "x.txt", data: Data("x".utf8))],
                outputURL: hlDiscURL
            )
            throw AssertionFailure(description: "buildIncrementalVATSession must reject identical input and output URLs")
        } catch BurnEngineError.burnFailed {}

        do {
            _ = try UDFSessionReader.inspectVolume(url: hlDiscURL, sessionStartLBA: UInt64.max, lastRecordedLBA: nil)
            throw AssertionFailure(description: "UInt64.max sessionStartLBA must fail cleanly without integer overflow trap")
        } catch BurnEngineError.commandFailed {}
    }

    static func testNonMultipleECCOverwriteSymlinkExportAndBrowserIdentity() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("DiscDeck-OverwriteMisc-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let fsckPath = "/System/Library/Filesystems/udf.fs/Contents/Resources/fsck_udf"

        // 1. Non-multiple ECC totalBlocks (8193 with 16-ECC Sparable, 8195 with 32-ECC Plain BD-RE):
        //    ZERO partial-ECC tail extents allowed; full extraction + fsck_udf clean on Plain!
        for (name, sparable, ecc, total) in [("ODD_DVD_8193", true, UInt64(16), UInt32(8193)), ("ODD_BD_8195", false, UInt64(32), UInt32(8195))] {
            let headURL = work.appendingPathComponent("\(name)_head.bin")
            let plan = try UDFLiveSessionBuilder.buildOverwriteUDFPlan(
                volumeName: name,
                totalBlocks: total,
                mutations: [.addOrReplaceData(relativePath: "ok.txt", data: Data("Payload \(name)".utf8))],
                includeSparablePartition: sparable,
                eccAlignmentBlocks: ecc,
                headOutputURL: headURL
            )
            try assertEqual(UInt64(plan.headBlocks) % ecc, 0, "\(name): headBlocks must be \(ecc)-aligned")
            for ext in plan.tailExtents {
                let extBlocks = UInt64(ext.data.count / 2048)
                try assertEqual(UInt64(ext.lba) % ecc, 0, "\(name): tail LBA must be \(ecc)-aligned")
                try assertEqual(extBlocks % ecc, 0, "\(name): tail length \(extBlocks) must NEVER be partial-ECC (< \(ecc))")
                try assertTrue(UInt64(ext.lba) + extBlocks <= UInt64(total), "\(name): tail extent within bounds")
            }

            let assembled = work.appendingPathComponent("\(name)_full.img")
            try Data(count: Int(total) * 2048).write(to: assembled)
            try patchImage(assembled, atLBA: 0, withContentsOf: plan.headImageURL)
            for ext in plan.tailExtents {
                let fh = try FileHandle(forUpdating: assembled)
                defer { try? fh.close() }
                try fh.seek(toOffset: UInt64(ext.lba) * 2048)
                try fh.write(contentsOf: ext.data)
            }
            let outDir = work.appendingPathComponent("\(name)_out", isDirectory: true)
            try UDFSessionReader.extractAllEntries(from: assembled, to: outDir)
            try assertEqual(String(decoding: try Data(contentsOf: outDir.appendingPathComponent("ok.txt")), as: UTF8.self), "Payload \(name)")

            if !sparable && fm.isExecutableFile(atPath: fsckPath) {
                let res = try SubprocessTracker.shared.runSync(
                    executablePath: fsckPath,
                    arguments: ["-n", "-b", "2048", assembled.path],
                    timeoutSeconds: 30
                )
                try assertEqual(res.terminationStatus, 0, "fsck_udf must pass on non-multiple-ECC Plain Overwrite UDF (\(name))")
            }
        }

        // 2. Mounted-volume copyItemFiltered MUST NOT recursively delete an existing local directory when source is a symlink!
        let srcDir = work.appendingPathComponent("mounted_src", isDirectory: true)
        let dstDir = work.appendingPathComponent("local_dst", isDirectory: true)
        let existingLocalNotesDir = dstDir.appendingPathComponent("Notes", isDirectory: true)
        let preciousFile = existingLocalNotesDir.appendingPathComponent("precious.txt")
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: existingLocalNotesDir, withIntermediateDirectories: true)
        try Data("DO_NOT_DELETE".utf8).write(to: preciousFile)
        let srcSymlink = srcDir.appendingPathComponent("Notes")
        try fm.createSymbolicLink(atPath: srcSymlink.path, withDestinationPath: "/tmp")

        do {
            try BurnEngine.copyItemFiltered(from: srcSymlink, to: existingLocalNotesDir, suppressMacJunk: true, cancelHandle: nil)
            throw AssertionFailure(description: "copyItemFiltered must refuse to overwrite an existing local directory with a symlink")
        } catch BurnEngineError.commandFailed {}
        try assertTrue(fm.fileExists(atPath: preciousFile.path), "Existing local directory and its files must remain completely intact")

        // 3. DiscBrowserIdentity (Carbon P1-1): two-phase single-session UDF+VAT label sync & ⌘R multi-session stability
        let phase1Media = MediaInfo(
            state: .present, mediaType: "DVD+R", mediaClass: .dvd,
            isBlank: false, isAppendable: true,
            blocksUsed: 1200, blocksFree: 2_000_000,
            sessionCount: 1, trackCount: 2,
            bsdName: "disk9",
            registryEntryID: 0xABCD,
            formatAnalysis: nil,
            latestSessionStartLBA: 0
        )
        let key1 = DiscBrowserIdentity.discKey(driveID: "1001", media: phase1Media)
        try assertEqual(
            DiscBrowserIdentity.volumeNameToSync(currentKey: key1, lastSyncedKey: nil, userEditedKey: nil, media: phase1Media),
            nil,
            "Phase 1 has no formatAnalysis yet -> should not sync"
        )
        var phase2Media = phase1Media
        phase2Media.deepProbeCompleted = true
        populateAppendEvidence(&phase2Media)
        phase2Media.formatAnalysis = OpticalFormatAnalysis(hasUDF: true, udfVersion: "2.01", hasUDFVAT: true, udfLabel: "PROJECT_DOCS")
        let key2 = DiscBrowserIdentity.discKey(driveID: "1001", media: phase2Media)
        try assertEqual(key1, key2, "Phase 1 -> Phase 2 single-session disc key must stay stable")
        try assertEqual(
            DiscBrowserIdentity.volumeNameToSync(currentKey: key2, lastSyncedKey: nil, userEditedKey: nil, media: phase2Media),
            "PROJECT_DOCS",
            "Phase 2 must sync existing Live UDF volume label even though discKey stayed identical"
        )
        try assertEqual(
            DiscBrowserIdentity.volumeNameToSync(currentKey: key2, lastSyncedKey: key2, userEditedKey: nil, media: phase2Media),
            nil,
            "Once synced for this discKey, must not re-sync"
        )
        try assertEqual(
            DiscBrowserIdentity.volumeNameToSync(currentKey: key2, lastSyncedKey: nil, userEditedKey: key2, media: phase2Media),
            nil,
            "User-edited volumeName must not be overwritten by Phase 2"
        )

        // Multi-session ⌘R refresh: latestSessionStartLBA & volumePath jittering must NOT alter discKey
        var msBefore = phase2Media
        msBefore.sessionCount = 2; msBefore.trackCount = 3; msBefore.latestSessionStartLBA = 2000; msBefore.volumePath = "/Volumes/PROJECT_DOCS"
        var msDuringRefresh = msBefore
        msDuringRefresh.latestSessionStartLBA = 0; msDuringRefresh.volumePath = nil
        try assertEqual(
            DiscBrowserIdentity.discKey(driveID: "1001", media: msBefore),
            DiscBrowserIdentity.discKey(driveID: "1001", media: msDuringRefresh),
            "⌘R refresh jitter of latestSessionStartLBA/volumePath must not reset pendingUDFDeletes or breadcrumbs"
        )

        // 4. Closed-track explicitLRA out-of-bounds / bogus 0 guard (Carbon P2-4a)
        let bogusClosedTracks = [
            TrackInfo(sessionNumber: 1, trackNumber: 1, startLBA: 0, trackSizeBlocks: 1000, lastRecordedAddress: 999_999, isOpen: false, damageKnown: true)
        ]
        try assertEqual(StagingPlanner.resolveActiveUDFSessionGeometry(from: bogusClosedTracks)?.lastRecordedLBA, 999, "Out-of-range explicitLRA must fall back to trackEnd - 1")
        let bogusZeroLRATracks = [
            TrackInfo(sessionNumber: 1, trackNumber: 1, startLBA: 0, trackSizeBlocks: 1000, lastRecordedAddress: 0, isOpen: false, damageKnown: true)
        ]
        try assertEqual(StagingPlanner.resolveActiveUDFSessionGeometry(from: bogusZeroLRATracks)?.lastRecordedLBA, 999, "Bogus startLBA==0 && explicitLRA==0 on multi-sector track must fall back to trackEnd - 1")
    }

    static func testHardwareScannerSmoke() throws {
        let tools = ToolchainDetector.detect()
        try assertEqual(tools.hdiutilPath, "/usr/bin/hdiutil")
        try assertEqual(tools.drutilPath, "/usr/bin/drutil")
        let seed = MediaInfo(state: .present, isBlank: true)
        let blank = HardwareScanner.probeRecordedMedia(seed, backend: StrictAlignedMockBlockReader(image: Data()),
                                                       canWriteDrive: true, hasXorriso: true)
        try assertTrue(blank.deepProbeCompleted, "A blank disc completes deep probing without sector I/O")
        try assertEqual(HardwareScanner.volumeIsReadOnly(URL(fileURLWithPath: "/")), true)
        try assertEqual(HardwareScanner.volumeIsReadOnly(URL(fileURLWithPath: "/System/Volumes/Data")), false)
    }
}

extension DiscDeckSelfTest {
    private static let revivalSectorSize = 2048
    private static let revivalInstanceID: UInt64 = 0x1101
    private static let revivalDriveID = "offline-revival"
    private static let revivalSerial: UInt16 = 23
    private static let preservedPayload = Data("历史文件的实际内容".utf8)

    private final class RevivalBlockReader: UDFBlockReadable {
        var image: Data
        let sectorSize = 2048
        let totalSectorsIfRegularFile: UInt64? = nil
        var missingRanges: [ClosedRange<UInt64>]
        var transientReadFailure: UInt64?
        private(set) var reads: [ClosedRange<UInt64>] = []

        init(_ image: Data, missingRanges: [ClosedRange<UInt64>] = []) {
            self.image = image
            self.missingRanges = missingRanges
        }

        func readAlignedSectors(lba: UInt64, count: Int) throws -> Data {
            guard count > 0 else { throw AssertionFailure(description: "Expected a positive sector count") }
            let range = lba...(lba + UInt64(count) - 1)
            reads.append(range)
            if let failed = transientReadFailure, range.contains(failed) {
                transientReadFailure = nil
                throw BurnEngineError.commandFailed("Simulated transient I/O failure at \(failed)")
            }
            guard !missingRanges.contains(where: { $0.overlaps(range) }),
                  range.upperBound < UInt64(image.count / sectorSize) else {
                throw BurnEngineError.commandFailed("Simulated I/O failure at \(range)")
            }
            return image.subdata(in: Int(range.lowerBound) * sectorSize..<(Int(range.upperBound) + 1) * sectorSize)
        }
    }

    private struct VATRevivalFixture {
        let image: Data
        let url: URL
        let info: UDFVolumeInfo
        let previousLBA: UInt64
    }

    private static func revivalWorkDirectory() throws -> URL {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiscDeckRevivalTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        return path
    }

    private static func patchRevivalSectors(_ image: inout Data, at lba: UInt64, with bytes: Data) {
        let begin = Int(lba) * revivalSectorSize
        let end = begin + bytes.count
        if end > image.count { image.append(Data(count: end - image.count)) }
        image.replaceSubrange(begin..<end, with: bytes)
    }

    private static func revivalSector(_ image: Data, _ lba: UInt64) -> Data {
        let begin = Int(lba) * revivalSectorSize
        return image.subdata(in: begin..<(begin + revivalSectorSize))
    }

    private static func revivalSHA256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func makeVATRevivalFixture(_ work: URL) throws -> VATRevivalFixture {
        let url = work.appendingPathComponent("history.udf")
        let built = try UDFLiveSessionBuilder.buildInitialVATSession(
            volumeName: "HISTORICAL", mediaCapacityBlocks: 65_536,
            mutations: [.addOrReplaceData(relativePath: "保留.txt", data: preservedPayload),
                        .addOrReplaceData(relativePath: "delete.txt", data: Data("delete".utf8))],
            serialNumber: revivalSerial, outputURL: url
        )
        try assertEqual(built.lastRecordedLBA, 319)
        let initial = try UDFSessionReader.inspectVolume(url: url, lastRecordedLBA: 319)
        var image = try Data(contentsOf: url)
        let original = revivalSector(image, 319)
        let inlineSize = Int(UDFSpec.readUInt64LE(original, 56))
        let inlineOffset = 176 + Int(UDFSpec.readUInt32LE(original, 168))
        let originalVAT = original.subdata(in: inlineOffset..<(inlineOffset + inlineSize))
        let headerSize = Int(UDFSpec.readUInt16LE(originalVAT, 0))
        var entries = stride(from: headerSize, to: originalVAT.count, by: 4).map {
            UDFSpec.readUInt32LE(originalVAT, $0)
        }

        let oldLBA: UInt64 = 313
        let vatStart: UInt64 = 315
        let oldPBN = UInt32(oldLBA) - initial.partitionStartLBA
        try assertTrue((313...318).allSatisfy { revivalSector(image, $0) == Data(count: revivalSectorSize) },
                       "Historical VAT must occupy only padding in Track 1")
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        let old = try UDFSpec.buildFileEntry(extended: false, tagLocation: oldPBN,
            fileType: .virtualAllocationTable, adType: .inlineData, fileLinkCount: 1,
            informationLength: UInt64(originalVAT.count), logicalBlocksRecorded: 0, timestamp: timestamp,
            uniqueID: initial.nextUniqueID, allocationDescriptors: originalVAT, serialNumber: revivalSerial)
        patchRevivalSectors(&image, at: oldLBA, with: old)

        entries += Array(repeating: UDFSpec.unallocatedVATEntry, count: 1100 - entries.count)
        let payload = UDFSpec.buildVAT200Data(
            logicalVolumeIdentifier: initial.volumeName, previousVATICBLocation: oldPBN,
            numberOfFiles: initial.numberOfFiles, numberOfDirectories: initial.numberOfDirectories, entries: entries
        )
        let new = try UDFSpec.buildFileEntry(
            extended: false, tagLocation: 319 - initial.partitionStartLBA, fileType: .virtualAllocationTable,
            adType: .shortAD, fileLinkCount: 1, informationLength: UInt64(payload.count), logicalBlocksRecorded: 3,
            timestamp: timestamp, uniqueID: initial.nextUniqueID + 1,
            allocationDescriptors: UDFSpec.encodeShortADs(startingPBN: UInt32(vatStart) - initial.partitionStartLBA,
                                                         byteLength: UInt64(payload.count)),
            serialNumber: revivalSerial
        )
        patchRevivalSectors(&image, at: vatStart, with: payload)
        patchRevivalSectors(&image, at: 319, with: new)
        try image.write(to: url)
        let info = try UDFSessionReader.inspectVolume(url: url, lastRecordedLBA: 319)
        try assertEqual(info.vatICBLBA, 319)
        try assertEqual(info.previousVATICBPBN, oldPBN)
        try assertEqual(info.vatExtentPhysicalRuns, [UDFPhysicalExtentRun(startLBA: UInt32(vatStart), sectorCount: 3)])
        try assertEqual(info.vatPayloadSHA256, revivalSHA256(payload), "Hash must cover the exact external VAT payload")
        try assertEqual(info.tagSerialNumber, revivalSerial)
        try assertTrue(info.vdsTagSerialConsistent, "Non-default descriptor serial must be preserved")
        return VATRevivalFixture(image: image, url: url, info: info, previousLBA: oldLBA)
    }

    private static func closedRevivalTrack(_ number: Int, start: UInt64, end: UInt64, physicalEnd: UInt64? = nil) -> TrackInfo {
        TrackInfo(sessionNumber: number, trackNumber: number, startLBA: start,
                  trackSizeBlocks: (physicalEnd ?? end) - start + 1, lastRecordedAddress: end, damageKnown: true)
    }

    private static func blankRevivalTrack(_ number: Int, nwa: UInt64) -> TrackInfo {
        TrackInfo(sessionNumber: number, trackNumber: number, startLBA: nwa, trackSizeBlocks: 30_000,
                  nextWritableAddress: nwa, isOpen: true, isBlankTrack: true, damageKnown: true, blankKnown: true)
    }

    private static func revivalMedia(
        tracks: [TrackInfo], type: String = "DVD+R", sessions: Int? = nil, instance: UInt64 = revivalInstanceID
    ) -> MediaInfo {
        MediaInfo(state: .present, mediaType: type, mediaClass: type == "CD-R" ? .cd : type == "BD-R" ? .bluRay : .dvd,
            isAppendable: true, blocksUsed: 784, blocksFree: 30_000, sessionCount: sessions ?? tracks.count,
            trackCount: tracks.count, bsdName: "offline", registryEntryID: instance, tracks: tracks)
    }

    private static func requireRecovery(_ media: MediaInfo, _ context: String = "") throws -> DiscRecoverySessionInfo {
        guard let recovery = media.recoveryInfo else { throw AssertionFailure(description: "Expected a recovery baseline \(context)") }
        try assertTrue(media.latestSessionReadFailed && media.deepProbeCompleted && media.canBrowseFiles,
                       "Recovered source must remain explicitly degraded and readable")
        try assertTrue(!media.supportsLiveUDFAppend, "Normal incrementals cannot use a recovered baseline")
        return recovery
    }

    private static func requireReadOnly(_ strategy: DiscRevivalStrategy, _ message: String) throws {
        if case .readOnlyOnly = strategy { return }
        throw AssertionFailure(description: "\(message): \(strategy)")
    }

    private static func makeRevivalDrive(_ media: MediaInfo) -> DriveInfo {
        DriveInfo(id: revivalDriveID, name: "Offline DVD", capabilities: DriveCapabilities(canWrite: true), media: media)
    }

    private static func makeRevivalRequest(
        media: MediaInfo, recovery: DiscRecoverySessionInfo, testOnly: Bool = false, deletes: [String] = []
    ) -> DiscRevivalRequest {
        DiscRevivalRequest(driveID: revivalDriveID, expectedMediaRegistryID: media.registryEntryID ?? revivalInstanceID,
            expectedSessionCount: media.sessionCount, expectedTrackCount: media.trackCount, expectedBlocksUsed: media.blocksUsed,
            recoveryInfo: recovery, udfDeletePaths: deletes, config: BurnConfiguration(finalizeDisc: true, testBurnOnly: testOnly))
    }

    private static func testReviveUDFAcrossDamagedSession() async throws {
        let work = try revivalWorkDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let fixture = try makeVATRevivalFixture(work)
        var disc = fixture.image
        for (offset, ident) in ["BEA01", "NSR03", "TEA01"].enumerated() {
            patchRevivalSectors(&disc, at: UInt64(528 + offset), with: UDFSpec.buildVRSSector(identifier: ident))
        }
        patchRevivalSectors(&disc, at: 1279, with: Data(count: revivalSectorSize))
        let brokenURL = work.appendingPathComponent("broken.udf")
        try disc.write(to: brokenURL)
        let gaps: [ClosedRange<UInt64>] = [320...511, 976...1279]
        let reader = RevivalBlockReader(disc, missingRanges: gaps)
        let seed = revivalMedia(tracks: [closedRevivalTrack(1, start: 0, end: 319),
                                         closedRevivalTrack(2, start: 512, end: 975),
                                         blankRevivalTrack(3, nwa: 1280)])
        let scanned = HardwareScanner.probeRecordedMedia(seed, backend: reader, canWriteDrive: true, hasXorriso: false)
        let recovery = try requireRecovery(scanned)
        var mountedSeed = seed
        mountedSeed.volumeName = "Finder 历史 UDF"
        mountedSeed.volumePath = "/Volumes/Finder UDF"
        let mountedScan = HardwareScanner.probeRecordedMedia(mountedSeed,
            backend: RevivalBlockReader(disc, missingRanges: gaps), canWriteDrive: true, hasXorriso: false)
        try assertEqual(mountedScan.recoveryInfo, recovery, "Finder mount fields must not affect S1 confirmation")
        try assertEqual(scanned.latestSessionStartLBA, 512)
        try assertEqual(scanned.activeReadSessionStartLBA, 0)
        try assertEqual(scanned.activeReadLastRecordedLBA, 319)
        try assertEqual(recovery.skippedSessions.map(\.evidence), [.emptyOrCorruptVerified])
        try assertEqual(recovery.skippedSessions.map(\.endLBA), [975])
        try assertEqual(recovery.strategy, .appendNewUDFVATSession(targetTrackNumber: 3, nextWritableLBA: 1280))
        try assertEqual(recovery.baseline.content.pinnedVATLBA, 319)

        let oldFiles = try BurnEngine.listReadSource(scanned, relativePath: "", limit: 300, rawURL: brokenURL)
        try assertEqual(Set(oldFiles.entries.map(\.name)), ["保留.txt", "delete.txt"])
        let backupURL = work.appendingPathComponent("clean-backup.iso")
        _ = try await BurnEngine.backupDiscToISO(media: scanned, rawURL: brokenURL, destinationURL: backupURL) { _ in }
        let backupContents = try ISOSessionReader.listTopLevelEntries(url: backupURL, sessionStartLBA: 0)
        try assertEqual(Set(backupContents.entries.map(\.name)), ["保留.txt", "delete.txt"])

        let fsck = "/System/Library/Filesystems/udf.fs/Contents/Resources/fsck_udf"
        try assertTrue(FileManager.default.isExecutableFile(atPath: fsck), "Apple fsck_udf must run for both S1 images")
        for mutate in [false, true] {
            let trackURL = work.appendingPathComponent("track-\(mutate).img")
            let payload = Data("第三轨新增".utf8)
            let mutations: [UDFLiveMutation] = mutate
                ? [.addOrReplaceData(relativePath: "新目录/新文件.txt", data: payload), .delete(relativePath: "delete.txt")]
                : []
            let result = try UDFLiveSessionBuilder.buildIncrementalVATSession(
                previousBackend: reader, previousSessionStartLBA: 0, previousLastRecordedLBA: 319,
                nextWritableLBA: 1280, mutations: mutations, pinnedVATLBA: 319,
                expectedVATICBSectorSHA256: fixture.info.vatICBSectorSHA256,
                expectedVATPayloadSHA256: fixture.info.vatPayloadSHA256,
                allowRecoveryFromOlderSnapshot: true, outputURL: trackURL
            )
            try assertEqual(result.totalBlocks % 16, 0)
            try assertEqual(result.previousVATICBSectorSHA256, fixture.info.vatICBSectorSHA256)
            try assertEqual(result.previousVATPayloadSHA256, fixture.info.vatPayloadSHA256)
            try assertEqual(result.previousVATPhysicalExtents, fixture.info.vatExtentPhysicalRuns)
            var combined = disc
            patchRevivalSectors(&combined, at: 1280, with: try Data(contentsOf: trackURL))
            let finalURL = work.appendingPathComponent("revived-\(mutate).udf")
            try combined.write(to: finalURL)
            let latestReader = RevivalBlockReader(combined, missingRanges: gaps)
            let latest = try UDFSessionReader.inspectVolume(backend: latestReader, sessionStartLBA: 1280,
                                                           lastRecordedLBA: result.lastRecordedLBA)
            try assertEqual(latest.previousVATICBPBN, fixture.info.vatICBPBN)
            try assertEqual(latest.avdpLBA, 1536)
            try assertEqual(latest.tagSerialNumber, revivalSerial)
            try assertTrue(latest.vdsTagSerialConsistent)
            let history = try UDFSessionReader.inspectVATHistory(url: finalURL, sessionStartLBA: 1280,
                                                               lastRecordedLBA: result.lastRecordedLBA)
            try assertEqual(history.map(\.vatICBLBA), [result.lastRecordedLBA, 319, fixture.previousLBA])
            let exported = work.appendingPathComponent("extracted-\(mutate)")
            try UDFSessionReader.extractAllEntries(backend: latestReader, sessionStartLBA: 1280,
                                                   lastRecordedLBA: result.lastRecordedLBA, to: exported)
            try assertEqual(try Data(contentsOf: exported.appendingPathComponent("保留.txt")), preservedPayload)
            try assertEqual(FileManager.default.fileExists(atPath: exported.appendingPathComponent("delete.txt").path), !mutate)
            if mutate { try assertEqual(try Data(contentsOf: exported.appendingPathComponent("新目录/新文件.txt")), payload) }
            let fsckResult = try SubprocessTracker.shared.runSync(executablePath: fsck,
                arguments: ["-n", "-b", "2048", finalURL.path], timeoutSeconds: 30)
            try assertEqual(fsckResult.terminationStatus, 0, "\(String(decoding: fsckResult.stdout, as: UTF8.self))\n\(String(decoding: fsckResult.stderr, as: UTF8.self))")
            try assertTrue(!latestReader.reads.contains(where: { read in gaps.contains { $0.overlaps(read) } }))
        }
        try assertTrue(!reader.reads.contains(where: { read in gaps.contains { $0.overlaps(read) } }),
                       "Track 1 recovery and Track 3 construction must never access either unrecorded gap")
    }

    private static func testRevivalEvidencePerSession() throws {
        let work = try revivalWorkDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let fixture = try makeVATRevivalFixture(work)
        var disc = fixture.image
        let lvdLBA: UInt32 = 780
        var lvd = UDFSpec.buildLVD(location: lvdLBA, logicalVolumeIdentifier: "METADATA",
            fsdLocation: UDFSpec.LongAd(byteLength: 2048, location: UDFSpec.LBAddr(logicalBlockNumber: 0, partitionReferenceNumber: 1)),
            integrityExtent: UDFSpec.ExtentAd(length: 0, location: 0), includeVirtualPartitionMap: true)
        lvd.replaceSubrange(450..<482, with: UDFSpec.makeUDFEntityID("*UDF Metadata Partition", udfRevision: 0x0250))
        UDFSpec.stampDescriptorTag(into: &lvd, tagID: .logicalVolumeDescriptor, location: lvdLBA, crcLength: 494)
        patchRevivalSectors(&disc, at: UInt64(lvdLBA), with: lvd)
        patchRevivalSectors(&disc, at: 1599, with: Data(count: revivalSectorSize))
        let seed = revivalMedia(tracks: [closedRevivalTrack(1, start: 0, end: 319),
            closedRevivalTrack(2, start: 512, end: 959), closedRevivalTrack(3, start: 1100, end: 1599),
            blankRevivalTrack(4, nwa: 1792)])
        let scanned = HardwareScanner.probeRecordedMedia(seed, backend: RevivalBlockReader(disc),
                                                         canWriteDrive: true, hasXorriso: true)
        let recovery = try requireRecovery(scanned)
        try assertEqual(recovery.skippedSessions.map(\.sessionNumber), [3, 2])
        try assertEqual(recovery.skippedSessions.map(\.evidence), [.emptyOrCorruptVerified, .unsupportedStructure])
        try requireReadOnly(recovery.strategy, "Any unsupported skipped session prevents recovery writes")
        let diagnosis = DiscDiagnosisEngine.diagnose(media: scanned, toolchain: ToolchainStatus())
        try assertTrue(diagnosis.explanation.contains(L10n.fmt("diag.recovery.skipped_many_format", Int64(2))), "Diagnosis must disclose both failed sessions")

        let short = RevivalBlockReader(Data(count: 1500 * revivalSectorSize), missingRanges: [600...600])
        try assertEqual(UDFSessionReader.assessFailedUDFSession(backend: short, startLBA: 0, endLBA: 1500),
                        .readIOError)
        try assertEqual(short.reads, [0...511, 512...1023], "Stop at the first failed batch")
        let noRead = RevivalBlockReader(Data())
        try assertEqual(UDFSessionReader.assessFailedUDFSession(backend: noRead, startLBA: 0, endLBA: 16_384),
                        .inconclusiveMissing)
        try assertTrue(noRead.reads.isEmpty)

        var corrupt = revivalSector(fixture.image, 319)
        corrupt[48] ^= 1
        try assertEqual(UDFSessionReader.assessFailedUDFSession(backend: RevivalBlockReader(corrupt), startLBA: 0, endLBA: 0),
                        .emptyOrCorruptVerified, "Identifiable ICB with failed CRC is positive corruption evidence")
        let valid = revivalSector(fixture.image, 319)
        try assertEqual(UDFSessionReader.assessFailedUDFSession(backend: RevivalBlockReader(valid), startLBA: 0, endLBA: 0),
                        .inconclusiveMissing, "A valid VAT ICB must never prove absence of a newer snapshot")
        let huge = try UDFSpec.buildFileEntry(extended: false, tagLocation: 0, fileType: .virtualAllocationTable,
            adType: .shortAD, fileLinkCount: 1, informationLength: UDFSpec.maxVATFileSize + 1,
            logicalBlocksRecorded: 8193, timestamp: Date(), uniqueID: 32, allocationDescriptors: Data())
        try assertEqual(UDFSessionReader.assessFailedUDFSession(backend: RevivalBlockReader(huge), startLBA: 0, endLBA: 0),
                        .unsupportedStructure)
    }

    private static func testReviveISOAcrossDamagedSession() async throws {
        let work = try revivalWorkDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let fm = FileManager.default
        guard let xorriso = ToolchainDetector.detect().xorrisoPath else {
            throw AssertionFailure(description: "Real xorriso is required by the S2 regression")
        }
        let source = work.appendingPathComponent("iso-source")
        let chinese = source.appendingPathComponent("中文文件夹")
        try fm.createDirectory(at: chinese, withIntermediateDirectories: true)
        try preservedPayload.write(to: chinese.appendingPathComponent("历史文件.txt"))
        let initial = work.appendingPathComponent("original.iso")
        let created = try SubprocessTracker.shared.runSync(executablePath: xorriso,
            arguments: ["-no_rc", "-as", "mkisofs", "-J", "-joliet-long", "-joliet-utf16", "-R", "-V", "HIST_ISO",
                        "-o", initial.path, source.path], timeoutSeconds: 30)
        try assertEqual(created.terminationStatus, 0, String(decoding: created.stderr, as: UTF8.self))
        let first = try Data(contentsOf: initial)
        let end = UInt64(first.count / revivalSectorSize) - 1
        let failedStart = end + 193
        let failedEnd = failedStart + 100
        let nwa = ((failedEnd + 320) / 16) * 16
        var disc = first
        patchRevivalSectors(&disc, at: nwa - 1, with: Data(count: revivalSectorSize))
        let discURL = work.appendingPathComponent("broken.iso")
        try disc.write(to: discURL)
        let seed = revivalMedia(tracks: [closedRevivalTrack(1, start: 0, end: end),
              closedRevivalTrack(2, start: failedStart, end: failedEnd), blankRevivalTrack(3, nwa: nwa)])
        let reader = RevivalBlockReader(disc, missingRanges: [(end + 1)...(failedStart - 1), (failedEnd + 1)...(nwa - 1)])
        let scanned = HardwareScanner.probeRecordedMedia(seed, backend: reader, canWriteDrive: true, hasXorriso: true)
        let recovery = try requireRecovery(scanned, "for the xorriso ISO with failed Track 2")
        var mountedSeed = seed
        mountedSeed.volumeName = "Finder 历史 ISO"
        mountedSeed.volumePath = "/Volumes/Finder ISO"
        let mountedScan = HardwareScanner.probeRecordedMedia(mountedSeed, backend: reader, canWriteDrive: true, hasXorriso: true)
        try assertEqual(mountedScan.recoveryInfo, recovery, "Finder mount fields must not affect S2 confirmation")
        try assertEqual(recovery.strategy, .appendNewISOSession(targetTrackNumber: 3, nextWritableLBA: nwa))
        let listing = try BurnEngine.listReadSource(scanned, relativePath: "中文文件夹", limit: 20, rawURL: discURL)
        try assertEqual(listing.entries.map(\.name), ["历史文件.txt"])
        guard let offsets = StagingPlanner.resolveRevivalOffsets(from: scanned.tracks, expectedRecoveredStart: 0,
            expectedTargetTrackNumber: 3, expectedNextWritableLBA: nwa) else { throw AssertionFailure(description: "Missing S2 offsets") }
        try assertEqual(offsets.previousSessionStartLBA, 0)

        let emptyStage = work.appendingPathComponent("empty")
        let fullStage = work.appendingPathComponent("nonempty")
        try fm.createDirectory(at: emptyStage, withIntermediateDirectories: false)
        try fm.createDirectory(at: fullStage, withIntermediateDirectories: false)
        let extra = Data("追加文件".utf8)
        try extra.write(to: fullStage.appendingPathComponent("新文件.txt"))
        for stage in [emptyStage, fullStage] {
            let track = work.appendingPathComponent("new-\(stage.lastPathComponent).iso")
            try await BurnEngine.createMergedSessionImage(previousDeviceOrImage: discURL, offsets: offsets,
                volumeName: "HIST_ISO", stagedDirectory: stage, outputISO: track, xorrisoPath: xorriso,
                forceEmitEvenIfEmpty: true, recordedRanges: [0...end])
            let built = try Data(contentsOf: track)
            try assertTrue(built.count > 18 * revivalSectorSize, "xorriso must emit a complete incremental ISO for an empty stage")
            let pvd = revivalSector(built, 16)
            try assertEqual([UInt8](pvd.prefix(7)), [1, 67, 68, 48, 48, 49, 1])
            try assertTrue((17...20).contains { lba in
                let sector = revivalSector(built, UInt64(lba))
                return sector[0] == 2 && sector[88] == 0x25 && sector[89] == 0x2F
            }, "New ISO session must have a Joliet SVD")
            let combined = work.appendingPathComponent("combined-\(stage.lastPathComponent).iso")
            try disc.write(to: combined)
            try patchImage(combined, atLBA: nwa, withContentsOf: track)
            let exported = work.appendingPathComponent("exported-\(stage.lastPathComponent)")
            try ISOSessionReader.extractAllEntries(from: combined, sessionStartLBA: nwa, to: exported)
            let historic = try Data(contentsOf: exported.appendingPathComponent("中文文件夹/历史文件.txt"))
            try assertEqual(revivalSHA256(historic), revivalSHA256(preservedPayload))
            if stage == fullStage {
                try assertEqual(revivalSHA256(try Data(contentsOf: exported.appendingPathComponent("新文件.txt"))),
                                revivalSHA256(extra))
            }
        }
        do {
            _ = try await BurnEngine.reviveDamagedSessionDisc(
                request: makeRevivalRequest(media: scanned, recovery: recovery, deletes: ["中文文件夹"]),
                drive: makeRevivalDrive(scanned)) { _ in }
            throw AssertionFailure(description: "S2 accepted a UDF deletion")
        } catch BurnEngineError.burnFailed(let reason) {
            try assertTrue(reason.contains("UDF 删除"))
        }

        let bootSource = source.appendingPathComponent("boot.img")
        try Data(count: 2048).write(to: bootSource)
        let bootURL = work.appendingPathComponent("boot.iso")
        let boot = try SubprocessTracker.shared.runSync(executablePath: xorriso,
            arguments: ["-no_rc", "-as", "mkisofs", "-J", "-R", "-V", "BOOT_ISO", "-b", "boot.img", "-no-emul-boot",
                        "-o", bootURL.path, source.path], timeoutSeconds: 30)
        try assertEqual(boot.terminationStatus, 0, String(decoding: boot.stderr, as: UTF8.self))
        let bootBytes = try Data(contentsOf: bootURL)
        let bootEnd = UInt64(bootBytes.count / revivalSectorSize) - 1
        try assertTrue(bootEnd < failedStart)
        let bootSeed = revivalMedia(tracks: [closedRevivalTrack(1, start: 0, end: bootEnd),
            closedRevivalTrack(2, start: failedStart, end: failedEnd), blankRevivalTrack(3, nwa: nwa)])
        var bootDisc = disc
        patchRevivalSectors(&bootDisc, at: 0, with: bootBytes)
        let bootScanned = HardwareScanner.probeRecordedMedia(bootSeed, backend: RevivalBlockReader(bootDisc),
                                                              canWriteDrive: true, hasXorriso: true)
        try requireReadOnly(try requireRecovery(bootScanned, "for El Torito").strategy, "El Torito must be browse-only")

        let damagedTrack = TrackInfo(sessionNumber: 2, trackNumber: 2, startLBA: failedStart,
            trackSizeBlocks: failedEnd - failedStart + 1, nextWritableAddress: failedEnd + 1,
            lastRecordedAddress: failedEnd, isOpen: true, isDamaged: true, damageKnown: true, blankKnown: true)
        let sealMedia = HardwareScanner.probeRecordedMedia(
            revivalMedia(tracks: [closedRevivalTrack(1, start: 0, end: end), damagedTrack]),
            backend: RevivalBlockReader(disc), canWriteDrive: true, hasXorriso: true)
        let sealRecovery = try requireRecovery(sealMedia)
        try assertEqual(sealRecovery.strategy, .sealDamagedTrackOnly(damagedTrackNumber: 2))
        for pvdChanged in [false, true] {
            var sealedDisc = disc
            if pvdChanged { sealedDisc[16 * revivalSectorSize + 40] ^= 1 }
            let transport = RevivalMMCTransport(image: sealedDisc, target: damagedTrack)
            let session = makeRevivalSession(transport)
            try session.obtainExclusiveAccess()
            let context = DiscRevivalLockContext(request: makeRevivalRequest(media: sealMedia, recovery: sealRecovery),
                target: damagedTrack, mediaType: "DVD+R", baseline: .iso9660(pvdLBA: 16), recordedRanges: [0...end])
            do {
                let outcome = try BurnEngine.runRevivalInLock(session: session, context: context, built: nil,
                    liveMediaRegistryID: { revivalInstanceID }, observedDifferentMedia: { false })
                try assertTrue(!pvdChanged)
                try assertEqual(outcome.completedStep, .damagedTrackSealed)
            } catch BurnEngineError.mediaChanged where pvdChanged {
                try assertReadOnlyCommands(transport, "S4 changed ISO PVD")
            }
        }

        let bridgeURL = work.appendingPathComponent("bridge.iso")
        let bridgeItem = try StagingPlanner.makeStagedItem(from: chinese)!
        let analysis = try await BurnEngine.buildCrossPlatformISO(items: [bridgeItem],
            config: BurnConfiguration(volumeName: "ISO_BRIDGE", preset: .crossPlatformArchive), destinationURL: bridgeURL) { _ in }
        try assertTrue(analysis.hasISO9660 && analysis.hasUDF, "Fixture must be a real ISO/UDF bridge")
        var bridge = try Data(contentsOf: bridgeURL)
        let bridgeEnd = UInt64(bridge.count / revivalSectorSize) - 1
        let bridgeFailedStart = bridgeEnd + 192
        let bridgeFailedEnd = bridgeFailedStart + 50
        let bridgeNWA = bridgeFailedEnd + 300
        patchRevivalSectors(&bridge, at: bridgeNWA - 1, with: Data(count: revivalSectorSize))
        let bridgeSeed = revivalMedia(tracks: [closedRevivalTrack(1, start: 0, end: bridgeEnd),
            closedRevivalTrack(2, start: bridgeFailedStart, end: bridgeFailedEnd), blankRevivalTrack(3, nwa: bridgeNWA)])
        let bridgeScanned = HardwareScanner.probeRecordedMedia(bridgeSeed, backend: RevivalBlockReader(bridge),
                                                                canWriteDrive: true, hasXorriso: true)
        try requireReadOnly(try requireRecovery(bridgeScanned, "for the hybrid image").strategy, "ISO/UDF bridge must be browse-only")
    }
}

extension DiscDeckSelfTest {
    private struct OpenRevivalFixture {
        let disc: Data
        let media: MediaInfo
        let target: TrackInfo
        let recovery: DiscRecoverySessionInfo
        let built: UDFBuildResult
    }

    private static func makeOpenRevivalFixture(
        _ base: VATRevivalFixture, in work: URL, type: String = "DVD+R"
    ) throws -> OpenRevivalFixture {
        var disc = base.image
        patchRevivalSectors(&disc, at: 383, with: Data(count: revivalSectorSize))
        let target = TrackInfo(sessionNumber: 1, trackNumber: 1, startLBA: 0, trackSizeBlocks: 32_000,
            nextWritableAddress: 384, lastRecordedAddress: 383, isOpen: true, damageKnown: true, blankKnown: true)
        let seed = revivalMedia(tracks: [target], type: type)
        let media = HardwareScanner.probeRecordedMedia(seed, backend: RevivalBlockReader(disc),
                                                       canWriteDrive: true, hasXorriso: true)
        let recovery = try requireRecovery(media)
        try assertEqual(recovery.strategy, .appendOpenPacketUDFVAT(targetTrackNumber: 1, nextWritableLBA: 384))
        let packet = try UDFLiveSessionBuilder.buildIncrementalVATSession(
            previousBackend: RevivalBlockReader(disc), previousSessionStartLBA: 0, previousLastRecordedLBA: 319,
            nextWritableLBA: 384, mutations: [.addOrReplaceData(relativePath: "packet.txt", data: Data("packet".utf8))],
            includeSessionHeader: false, pinnedVATLBA: 319,
            expectedVATICBSectorSHA256: base.info.vatICBSectorSHA256,
            expectedVATPayloadSHA256: base.info.vatPayloadSHA256,
            allowRecoveryFromOlderSnapshot: true, outputURL: work.appendingPathComponent("packet.udf")
        )
        return OpenRevivalFixture(disc: disc, media: media, target: target, recovery: recovery, built: packet)
    }

    private static func makeDamagedRevivalMedia(
        _ disc: Data, type: String = "DVD+R", hasNWA: Bool = true
    ) throws -> MediaInfo {
        let damaged = TrackInfo(sessionNumber: 2, trackNumber: 2, startLBA: 512, trackSizeBlocks: 512,
            nextWritableAddress: hasNWA ? 976 : nil, lastRecordedAddress: 975, isOpen: hasNWA,
            isDamaged: true, damageKnown: true, blankKnown: true)
        let media = HardwareScanner.probeRecordedMedia(revivalMedia(
            tracks: [closedRevivalTrack(1, start: 0, end: 319), damaged], type: type),
            backend: RevivalBlockReader(disc), canWriteDrive: true, hasXorriso: true)
        try assertEqual(try requireRecovery(media).strategy, .sealDamagedTrackOnly(damagedTrackNumber: 2))
        return media
    }

    private static func makeLockContext(
        media: MediaInfo, recovery: DiscRecoverySessionInfo, baseline: UDFVolumeInfo,
        target: TrackInfo, type: String? = nil, testOnly: Bool = false
    ) -> DiscRevivalLockContext {
        DiscRevivalLockContext(request: makeRevivalRequest(media: media, recovery: recovery, testOnly: testOnly),
            target: target, mediaType: type ?? media.mediaType ?? "DVD+R",
            baseline: .udf(baseline),
            recordedRanges: target.lifecycleState == .openRecorded ? [0...383] : [0...319])
    }

    private static func testRevivalPinnedVAT() throws {
        let work = try revivalWorkDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let base = try makeVATRevivalFixture(work)
        let open = try makeOpenRevivalFixture(base, in: work)
        let tailReader = RevivalBlockReader(open.disc)
        let recovered = try UDFSessionReader.inspectVolume(backend: tailReader, lastRecordedLBA: 383)
        try assertTrue(recovered.vatRecoveredFromOlderSnapshot, "64 trailing zero sectors require recovery")
        try assertEqual(recovered.vatICBLBA, 319)
        try assertEqual(open.recovery.skippedSessions, [
            SkippedSessionAssessment(sessionNumber: 1, trackNumbers: [1], startLBA: 320, endLBA: 383,
                evidence: .emptyOrCorruptVerified, detail: L10n.tr("recovery.detail.trailing_after_vat"))
        ])
        let diagnosis = DiscDiagnosisEngine.diagnose(media: open.media, toolchain: ToolchainStatus())
        try assertTrue(diagnosis.explanation.contains(L10n.tr("diag.recovery.detail_prefix"))
                       && (diagnosis.explanation.contains(L10n.tr("diag.recovery.revivable.next"))
                           || diagnosis.explanation.contains(L10n.tr("diag.recovery.earlier.next_rw"))))
        try assertTrue(!diagnosis.explanation.contains("LBA") && !diagnosis.headline.contains("VAT"))
        try assertEqual(open.recovery.baseline.content.pinnedVATLBA, 319)

        let pinnedReader = RevivalBlockReader(open.disc)
        let pinned = try UDFSessionReader.inspectVolume(backend: pinnedReader, lastRecordedLBA: 383, pinnedVATLBA: 319,
            expectedVATICBSectorSHA256: base.info.vatICBSectorSHA256, expectedVATPayloadSHA256: base.info.vatPayloadSHA256)
        try assertEqual(pinned.vatICBLBA, 319)
        try assertTrue(!pinnedReader.reads.contains(where: { $0.overlaps(320...383) || $0.contains(base.previousLBA) }),
                       "Pinned VAT must avoid both inverse search of the tail and the older A snapshot")

        var onlyA = open.disc
        patchRevivalSectors(&onlyA, at: 319, with: Data(count: revivalSectorSize))
        let onlyAReader = RevivalBlockReader(onlyA)
        let output = work.appendingPathComponent("must-not-build.udf")
        do {
            _ = try UDFLiveSessionBuilder.buildIncrementalVATSession(
                previousBackend: onlyAReader, previousSessionStartLBA: 0, previousLastRecordedLBA: 383,
                nextWritableLBA: 384, mutations: [], includeSessionHeader: false, pinnedVATLBA: 319,
                expectedVATICBSectorSHA256: base.info.vatICBSectorSHA256, expectedVATPayloadSHA256: base.info.vatPayloadSHA256,
                allowRecoveryFromOlderSnapshot: true, outputURL: output
            )
            throw AssertionFailure(description: "Pinning B allowed a fallback to A")
        } catch BurnEngineError.mediaChanged {}
        try assertTrue(!onlyAReader.reads.contains(where: { $0.contains(base.previousLBA) }))
        try assertTrue(!FileManager.default.fileExists(atPath: output.path))
        let unpinned = try UDFSessionReader.inspectVolume(backend: onlyAReader, lastRecordedLBA: 383)
        try assertEqual(unpinned.vatICBLBA, base.previousLBA, "The older A snapshot really is readable")

        var changed = open.disc
        changed[317 * revivalSectorSize + 25] ^= 1
        try assertEqual(revivalSector(changed, 319), revivalSector(open.disc, 319))
        do {
            _ = try UDFSessionReader.inspectVolume(backend: RevivalBlockReader(changed), lastRecordedLBA: 383,
                pinnedVATLBA: 319, expectedVATICBSectorSHA256: base.info.vatICBSectorSHA256,
                expectedVATPayloadSHA256: base.info.vatPayloadSHA256)
            throw AssertionFailure(description: "One changed external VAT byte escaped the hash")
        } catch BurnEngineError.mediaChanged {}

        var inconsistent = base.image
        var changedICB = revivalSector(inconsistent, 319)
        UDFSpec.stampDescriptorTag(into: &changedICB, tagID: .fileEntry, location: base.info.vatICBPBN!,
                                   crcLength: Int(UDFSpec.readUInt16LE(changedICB, 10)), serialNumber: revivalSerial + 1)
        patchRevivalSectors(&inconsistent, at: 319, with: changedICB)
        let inconsistentReader = RevivalBlockReader(inconsistent)
        try assertTrue(!(try UDFSessionReader.inspectVolume(backend: inconsistentReader, lastRecordedLBA: 319)).vdsTagSerialConsistent)
        do {
            _ = try UDFLiveSessionBuilder.buildIncrementalVATSession(previousBackend: inconsistentReader,
                previousSessionStartLBA: 0, previousLastRecordedLBA: 319, nextWritableLBA: 384, mutations: [], outputURL: output)
            throw AssertionFailure(description: "Mismatched descriptor serial admitted a write")
        } catch BurnEngineError.burnFailed {}

        let sessionFloor = RevivalBlockReader(open.disc, missingRanges: [320...351])
        do {
            _ = try UDFSessionReader.inspectVolume(backend: sessionFloor, sessionStartLBA: 352, lastRecordedLBA: 383)
            throw AssertionFailure(description: "VAT search crossed below the requested session floor")
        } catch BurnEngineError.commandFailed {}
        try assertTrue(!sessionFloor.reads.contains(where: { $0.overlaps(320...351) || $0.contains(319) || $0.upperBound > 383 }))
    }

    private final class RevivalMMCTransport: SCSIMMCTransport {
        enum SealState { case open, closedTrack, closedSession }

        private(set) var hasExclusiveAccess = false
        private(set) var commands: [[UInt8]] = []
        private(set) var writtenPageBits: UInt8?
        private(set) var currentSealState = SealState.open
        private(set) var featureRequested: UInt16?
        private(set) var acquisitions = 0
        private(set) var releases = 0
        private(set) var image: Data
        var profile: MMCProfile
        var trackNumber: UInt16
        var sessionNumber: UInt16
        var trackStart: UInt32
        var nwa: UInt32
        var lra: UInt32
        var damaged: Bool
        var nwaValid: Bool
        var acquisitionDelay: Double = 0
        var busyAttempts = 0
        var turError: SCSISenseInfo?
        var mediaEventError = false
        var mediaEvent: UInt8 = 0
        var mediaClass: UInt8 = 4
        var mediaStatus: UInt8 = 2
        var mediaHasNoEvent = false
        var featureActive = false
        var invalidFeatureResponse = false
        var initialDiscStatus: UInt8 = 1
        var reportedLastTrack: UInt16?
        var initialLastSessionStatus: UInt8 = 1
        var freeBlocks: UInt32 = 30_000
        var newFreeBlocks: UInt32 = 20_000
        var ignoreModeWrite = false
        var repairError: SCSISenseInfo?
        var failWrites = false
        var failCloseSession = false
        var packet = true
        var isFixedPacket = false
        var fixedPacketSize: UInt32 = 16
        var corruptReadback = false

        init(image: Data, target: TrackInfo, profile: MMCProfile = .dvdPlusR) {
            self.image = image
            self.profile = profile
            trackNumber = UInt16(target.trackNumber)
            sessionNumber = UInt16(target.sessionNumber)
            trackStart = UInt32(target.startLBA)
            nwa = UInt32(target.nextWritableAddress ?? 0)
            lra = UInt32(target.lastRecordedAddress ?? target.startLBA)
            damaged = target.isDamaged
            nwaValid = target.nextWritableAddress != nil
        }

        func isExclusiveAccessAvailable() -> Bool { true }

        func obtainExclusiveOnce() -> Int32 {
            acquisitions += 1
            if busyAttempts > 0 {
                busyAttempts -= 1
                return Int32(bitPattern: 0xE00002D5)
            }
            if acquisitionDelay > 0 { Thread.sleep(forTimeInterval: acquisitionDelay) }
            hasExclusiveAccess = true
            return 0
        }

        func releaseExclusive() {
            releases += 1
            hasExclusiveAccess = false
        }

        func close() { hasExclusiveAccess = false }

        func execCDB(
            _ cdb: [UInt8], direction: SCSIDataDirection, data: inout Data, timeoutMs: UInt32
        ) -> (rc: Int32, ioReturn: Int32, transferred: UInt64, status: UInt32, sense: SCSISenseInfo) {
            commands.append(cdb)
            let noSense = SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0)
            func check(_ sense: SCSISenseInfo) -> (Int32, Int32, UInt64, UInt32, SCSISenseInfo) { (0, 0, 0, 2, sense) }
            let illegal = SCSISenseInfo(senseKey: 5, asc: 0x24, ascq: 0)
            func be16(_ offset: Int) -> UInt16 { UInt16(cdb[offset]) << 8 | UInt16(cdb[offset + 1]) }
            func be32(_ offset: Int) -> UInt32 {
                cdb[offset..<(offset + 4)].reduce(0) { ($0 << 8) | UInt32($1) }
            }
            func put32(_ value: UInt32, in data: inout Data, at offset: Int) {
                data[offset] = UInt8(truncatingIfNeeded: value >> 24)
                data[offset + 1] = UInt8(truncatingIfNeeded: value >> 16)
                data[offset + 2] = UInt8(truncatingIfNeeded: value >> 8)
                data[offset + 3] = UInt8(truncatingIfNeeded: value)
            }

            switch cdb[0] {
            case 0x00:
                if let turError { return check(turError) }
            case 0x4A:
                guard !mediaEventError, cdb[1] == 1, cdb[4] == 0x10 else { return check(illegal) }
                data[1] = 6
                data[2] = mediaClass | (mediaHasNoEvent ? 0x80 : 0)
                data[3] = 0x10
                data[4] = mediaEvent
                data[5] = mediaStatus
            case 0x46:
                data[6] = UInt8(truncatingIfNeeded: profile.rawValue >> 8)
                data[7] = UInt8(truncatingIfNeeded: profile.rawValue)
                if cdb[1] & 3 == 2 {
                    featureRequested = be16(2)
                    guard featureRequested == 0x0038 else { return check(illegal) }
                    if invalidFeatureResponse {
                        data[3] = 64
                        return (0, 0, 8, 0, noSense)
                    }
                    data[3] = 8
                    data[9] = 0x38
                    data[10] = featureActive ? 1 : 0
                    return (0, 0, 12, 0, noSense)
                }
                data[3] = 4
            case 0x51:
                let closed = currentSealState == .closedSession
                let status = closed ? UInt8(0) : initialLastSessionStatus
                let count = closed ? sessionNumber + 1 : sessionNumber
                let track = closed ? trackNumber + 1 : reportedLastTrack ?? trackNumber
                data[1] = 32
                data[2] = initialDiscStatus | status << 2
                data[4] = UInt8(truncatingIfNeeded: count)
                data[5] = UInt8(truncatingIfNeeded: track)
                data[6] = UInt8(truncatingIfNeeded: track)
                data[9] = UInt8(truncatingIfNeeded: count >> 8)
                data[10] = UInt8(truncatingIfNeeded: track >> 8)
                data[11] = UInt8(truncatingIfNeeded: track >> 8)
            case 0x52:
                let number = be16(4)
                let blank = number == trackNumber + 1 || number == 0xFFFF
                guard number == trackNumber || (blank && currentSealState == .closedSession) else { return check(illegal) }
                let reportedTrack = blank ? trackNumber + 1 : trackNumber
                let reportedSession = blank ? sessionNumber + 1 : sessionNumber
                data[1] = 34
                data[2] = UInt8(truncatingIfNeeded: reportedTrack)
                data[3] = UInt8(truncatingIfNeeded: reportedSession)
                data[32] = UInt8(truncatingIfNeeded: reportedTrack >> 8)
                data[33] = UInt8(truncatingIfNeeded: reportedSession >> 8)
                data[5] = !blank && damaged ? 0x20 : 0
                data[6] = blank ? 0x40 : (packet ? 0x20 : 0) | (isFixedPacket ? 0x10 : 0)
                data[7] = blank ? 1 : (nwaValid ? 3 : 2)
                let start = blank ? lra + 320 : trackStart
                put32(start, in: &data, at: 8)
                put32(blank ? start : nwa, in: &data, at: 12)
                put32(blank ? newFreeBlocks : freeBlocks, in: &data, at: 16)
                put32(isFixedPacket ? fixedPacketSize : 0, in: &data, at: 20)
                put32(32_000, in: &data, at: 24)
                put32(lra, in: &data, at: 28)
            case 0x5A:
                data[1] = 20
                data[8] = 5
                data[9] = 12
                data[11] = ignoreModeWrite ? 0 : (writtenPageBits ?? 0)
                return (0, 0, 22, 0, noSense)
            case 0x55:
                guard direction == .write, cdb[1] == 0x10 else { return check(illegal) }
                writtenPageBits = data[11] & 0xC0
            case 0x28:
                let lba = UInt64(be32(2))
                let length = Int(be16(7)) * 2048
                let start = Int(lba) * 2048
                guard direction == .read, length == data.count, start + length <= image.count else {
                    return check(SCSISenseInfo(senseKey: 3, asc: 0x11, ascq: 0))
                }
                data = image.subdata(in: start..<(start + length))
                if corruptReadback, currentSealState == .closedSession { data[0] ^= 1 }
            case 0x2A:
                guard !failWrites, direction == .write, be32(2) == nwa,
                      data.count == Int(be16(7)) * 2048 else { return check(illegal) }
                DiscDeckSelfTest.patchRevivalSectors(&image, at: UInt64(nwa), with: data)
                nwa += UInt32(be16(7))
                lra = nwa - 1
            case 0x35:
                break
            case 0x58:
                guard be16(4) == trackNumber else { return check(illegal) }
                if let repairError { return check(repairError) }
                damaged = false
                nwaValid = true
            case 0x5B where cdb[2] == 1:
                guard be16(4) == trackNumber else { return check(illegal) }
                currentSealState = .closedTrack
                damaged = false
                nwaValid = false
            case 0x5B where cdb[2] == 2:
                guard !failCloseSession, be16(4) == 0, currentSealState == .closedTrack else { return check(illegal) }
                currentSealState = .closedSession
            default:
                return check(illegal)
            }
            return (0, 0, UInt64(data.count), 0, noSense)
        }
    }

    private static func makeRevivalSession(_ transport: RevivalMMCTransport) -> SCSIMMCSession {
        SCSIMMCSession(drive: SCSIAuthoringDrive(registryEntryID: 1, vendor: "Offline", product: "MMC",
            revision: "1", ioClass: "Mock"), transport: transport)
    }

    private static func assertReadOnlyCommands(_ transport: RevivalMMCTransport, _ label: String) throws {
        let whitelist: Set<UInt8> = [0x00, 0x03, 0x12, 0x23, 0x25, 0x28, 0x43, 0x46, 0x4A, 0x51, 0x52, 0x5A]
        try assertTrue(transport.commands.allSatisfy { whitelist.contains($0[0]) },
                       "\(label) issued a non-read-only CDB: \(transport.commands.map { $0[0] })")
    }
}

extension DiscDeckSelfTest {
    private static func testRevivalLockInstanceGuards() throws {
        let work = try revivalWorkDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let base = try makeVATRevivalFixture(work)
        let open = try makeOpenRevivalFixture(base, in: work)
        let damaged = try makeDamagedRevivalMedia(base.image)
        let damagedRecovery = try requireRecovery(damaged)
        let contexts: [(MediaInfo, DiscRecoverySessionInfo, TrackInfo, Data, UDFBuildResult?)] = [
            (open.media, open.recovery, open.target, open.disc, open.built),
            (damaged, damagedRecovery, damaged.tracks[1], base.image, nil)
        ]
        for (media, recovery, target, image, built) in contexts {
            for reportedID: UInt64? in [revivalInstanceID + 1, nil] {
                let transport = RevivalMMCTransport(image: image, target: target)
                let session = makeRevivalSession(transport)
                let context = makeLockContext(media: media, recovery: recovery, baseline: base.info, target: target)
                var preLockChecks = 0
                try session.obtainExclusiveAccess(beforeEachAttempt: {
                    preLockChecks += 1
                    try assertTrue(!transport.hasExclusiveAccess)
                }, maximumSuccessfulAttemptSeconds: 1)
                try assertEqual(preLockChecks, 1)
                do {
                    _ = try BurnEngine.runRevivalInLock(session: session, context: context, built: built,
                        liveMediaRegistryID: { reportedID }, observedDifferentMedia: { false })
                    throw AssertionFailure(description: "S3/S4 accepted a different or missing live IOMedia in lock")
                } catch BurnEngineError.mediaChanged {}
                try assertReadOnlyCommands(transport, "Changed or nil instance")
                try assertEqual(transport.commands.count, 0, "ID rejection must occur before even TUR")
            }

            let failures: [(String, (RevivalMMCTransport) -> Void)] = [
                ("Unit Attention 06/28/00", { $0.turError = SCSISenseInfo(senseKey: 6, asc: 0x28, ascq: 0) }),
                ("Unit Attention 06/29/00", { $0.turError = SCSISenseInfo(senseKey: 6, asc: 0x29, ascq: 0) }),
                ("Medium not present", { $0.turError = SCSISenseInfo(senseKey: 2, asc: 0x3A, ascq: 0) }),
                ("0x4A New Media", { $0.mediaEvent = 2 }),
                ("0x4A unsupported", { $0.mediaEventError = true }),
                ("0x4A no event available", { $0.mediaHasNoEvent = true }),
                ("0x4A wrong notification class", { $0.mediaClass = 3 }),
                ("0x4A open door", { $0.mediaStatus = 3 }),
                ("0x4A missing media", { $0.mediaStatus = 0 })
            ]
            for (label, setup) in failures {
                let transport = RevivalMMCTransport(image: image, target: target)
                setup(transport)
                let session = makeRevivalSession(transport)
                try session.obtainExclusiveAccess()
                let context = makeLockContext(media: media, recovery: recovery, baseline: base.info, target: target)
                do {
                    _ = try BurnEngine.runRevivalInLock(session: session, context: context, built: built,
                        liveMediaRegistryID: { revivalInstanceID }, observedDifferentMedia: { false })
                    throw AssertionFailure(description: "S3/S4 accepted \(label)")
                } catch BurnEngineError.mediaChanged {}
                try assertReadOnlyCommands(transport, label)
                try assertEqual(transport.commands.map { $0[0] }, transport.turError == nil ? [0x00, 0x4A] : [0x00])
            }

            let monitored = RevivalMMCTransport(image: image, target: target)
            let monitoredSession = makeRevivalSession(monitored)
            try monitoredSession.obtainExclusiveAccess()
            let context = makeLockContext(media: media, recovery: recovery, baseline: base.info, target: target)
            do {
                _ = try BurnEngine.runRevivalInLock(session: monitoredSession, context: context, built: built,
                    liveMediaRegistryID: { revivalInstanceID }, observedDifferentMedia: { true })
                throw AssertionFailure(description: "S3/S4 ignored an observed new IOMedia")
            } catch BurnEngineError.mediaChanged {}
            try assertReadOnlyCommands(monitored, "Observed IOMedia swap")

            let late = RevivalMMCTransport(image: image, target: target, profile: .dvdRSequential)
            let lateSession = makeRevivalSession(late)
            try lateSession.obtainExclusiveAccess()
            let lateContext = makeLockContext(media: media, recovery: recovery, baseline: base.info, target: target, type: "DVD-R")
            var queries = 0
            do {
                _ = try BurnEngine.runRevivalInLock(session: lateSession, context: lateContext, built: built,
                    liveMediaRegistryID: {
                        queries += 1
                        return queries <= 2 ? revivalInstanceID : nil
                    }, observedDifferentMedia: { false })
                throw AssertionFailure(description: "The live ID disappeared between the lock check and MODE SELECT")
            } catch BurnEngineError.mediaChanged {}
            try assertTrue(late.commands.contains { $0[0] == 0x5A })
            try assertReadOnlyCommands(late, "Instance disappeared during MODE SENSE")

            let slow = RevivalMMCTransport(image: image, target: target)
            slow.acquisitionDelay = 1.02
            let slowSession = makeRevivalSession(slow)
            do {
                try slowSession.obtainExclusiveAccess(maximumSuccessfulAttemptSeconds: 1)
                _ = try BurnEngine.runRevivalInLock(session: slowSession, context: context, built: built,
                    liveMediaRegistryID: { revivalInstanceID }, observedDifferentMedia: { false })
                throw AssertionFailure(description: "S3/S4 accepted a 1.02 s exclusive acquisition")
            } catch BurnEngineError.mediaChanged {}
            try assertTrue(!slow.hasExclusiveAccess, "A late acquired lock must be released")
            try assertEqual(slow.releases, 1)
            try assertReadOnlyCommands(slow, "Slow exclusive acquisition")

            let busy = RevivalMMCTransport(image: image, target: target)
            busy.busyAttempts = 1
            let busySession = makeRevivalSession(busy)
            var attempts = 0
            do {
                try busySession.obtainExclusiveAccess(retryDelaySeconds: 0, beforeEachAttempt: {
                    attempts += 1
                    if attempts == 2 { throw BurnEngineError.mediaChanged }
                }, maximumSuccessfulAttemptSeconds: 1)
                throw AssertionFailure(description: "An altered instance did not abort the busy retry")
            } catch BurnEngineError.mediaChanged {}
            try assertEqual(busy.acquisitions, 1, "ID verification must run before each attempted lock")
            try assertReadOnlyCommands(busy, "Changed instance during busy retry")
        }

        var alteredExternal = open.disc
        alteredExternal[317 * revivalSectorSize + 25] ^= 1
        let externalTransport = RevivalMMCTransport(image: alteredExternal, target: open.target)
        let externalSession = makeRevivalSession(externalTransport)
        try externalSession.obtainExclusiveAccess()
        let context = makeLockContext(media: open.media, recovery: open.recovery, baseline: base.info, target: open.target)
        do {
            _ = try BurnEngine.runRevivalInLock(session: externalSession, context: context, built: open.built,
                liveMediaRegistryID: { revivalInstanceID }, observedDifferentMedia: { false })
            throw AssertionFailure(description: "S3 accepted one changed byte outside the unchanged VAT ICB")
        } catch BurnEngineError.mediaChanged {}
        try assertReadOnlyCommands(externalTransport, "Changed external VAT content")
        try assertTrue(externalTransport.commands.contains { command in
            command[0] == 0x28 && command[2...5] == [0, 0, 1, 59][...] && command[8] == 3
        }, "Lock check must read all external sectors at absolute LBA 315")

        var wrongDisc = base.image
        wrongDisc[319 * revivalSectorSize + 48] ^= 1
        for lba in 16...18 {
            try assertEqual(revivalSector(wrongDisc, UInt64(lba)), revivalSector(base.image, UInt64(lba)))
        }
        for wrongGeometry in [false, true] {
            let transport = RevivalMMCTransport(image: wrongGeometry ? base.image : wrongDisc, target: damaged.tracks[1])
            if wrongGeometry { transport.trackStart += 1 }
            let session = makeRevivalSession(transport)
            try session.obtainExclusiveAccess()
            let context = makeLockContext(media: damaged, recovery: damagedRecovery, baseline: base.info, target: damaged.tracks[1])
            do {
                _ = try BurnEngine.runRevivalInLock(session: session, context: context, built: nil,
                    liveMediaRegistryID: { revivalInstanceID }, observedDifferentMedia: { false })
                throw AssertionFailure(description: "S4 accepted an altered history or damaged track with the same VRS")
            } catch BurnEngineError.mediaChanged {}
            try assertReadOnlyCommands(transport, "Changed historical fingerprint or damaged track")
        }
    }

    private static func testRevivalMMCLimits() throws {
        let work = try revivalWorkDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let base = try makeVATRevivalFixture(work)
        let open = try makeOpenRevivalFixture(base, in: work)
        let damaged = try makeDamagedRevivalMedia(base.image)
        let damagedRecovery = try requireRecovery(damaged)
        let contexts: [(MediaInfo, DiscRecoverySessionInfo, TrackInfo, Data, UDFBuildResult?)] = [
            (open.media, open.recovery, open.target, open.disc, open.built),
            (damaged, damagedRecovery, damaged.tracks[1], base.image, nil)
        ]
        for (media, recovery, target, image, built) in contexts {
            let guards: [(MMCProfile, String, String, (RevivalMMCTransport) -> Void)] = [
                (.dvdPlusR, "DVD+R", "上限", { $0.sessionNumber = 154 }),
                (.dvdPlusRDL, "DVD+R DL", "Profile", { _ in }),
                (.bdRSRM, "BD-R", "SRM+POW", { $0.featureActive = true }),
                (.bdRSRM, "BD-R", "长度无效", { $0.invalidFeatureResponse = true }),
                (.cdR, "CD-R", "上限", { $0.reportedLastTrack = 99 }),
                (.dvdPlusR, "DVD+R", "剩余空间", { $0.freeBlocks = 8191 }),
                (.dvdPlusR, "DVD+R", "剩余空间", { $0.freeBlocks = UInt32(8192 + (built?.totalBlocks ?? 0) - 1) }),
                (.dvdPlusR, "DVD+R", "开放区段", { $0.initialLastSessionStatus = 2 }),
                (.dvdPlusR, "DVD+R", "开放区段", { $0.initialDiscStatus = 2 }),
                (.dvdRWRestrictedOverwrite, "DVD-RW", "Profile", { _ in })
            ]
            for (profile, mediaType, reason, setup) in guards {
                let transport = RevivalMMCTransport(image: image, target: target, profile: profile)
                setup(transport)
                let session = makeRevivalSession(transport)
                try session.obtainExclusiveAccess()
                let context = makeLockContext(media: media, recovery: recovery, baseline: base.info, target: target, type: mediaType)
                do {
                    _ = try BurnEngine.runRevivalInLock(session: session, context: context, built: built,
                        liveMediaRegistryID: { revivalInstanceID }, observedDifferentMedia: { false })
                    throw AssertionFailure(description: "S3/S4 accepted \(profile) with guard failure \(reason)")
                } catch SCSIMMCError.unsupportedMedia(let message) {
                    try assertTrue(message.contains(reason), "Wrong write guard: \(message)")
                }
                try assertReadOnlyCommands(transport, reason)
                if profile == .bdRSRM { try assertEqual(transport.featureRequested, 0x0038) }
            }
        }

        let sixteenBit = RevivalMMCTransport(image: Data(), target: open.target)
        sixteenBit.sessionNumber = 0x0102
        sixteenBit.trackNumber = 0x0203
        let session = makeRevivalSession(sixteenBit)
        try session.obtainExclusiveAccess()
        let info = try session.readDiscInformation()
        try assertEqual(info.numberOfSessions, 0x0102)
        try assertEqual(info.firstTrackInLastSession, 0x0203)
        try assertEqual(info.lastTrackInLastSession, 0x0203)
    }

    private static func testRevivalOpenPacketStateMachine() throws {
        let work = try revivalWorkDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let base = try makeVATRevivalFixture(work)
        let open = try makeOpenRevivalFixture(base, in: work, type: "DVD-R")
        for failure in ["none", "write", "close", "readback", "mode"] {
            let context = makeLockContext(media: open.media, recovery: open.recovery, baseline: base.info, target: open.target)
            let transport = RevivalMMCTransport(image: open.disc, target: open.target, profile: .dvdRSequential)
            let session = makeRevivalSession(transport)
            try session.obtainExclusiveAccess()
            transport.failWrites = failure == "write"
            transport.failCloseSession = failure == "close"
            transport.corruptReadback = failure == "readback"
            transport.ignoreModeWrite = failure == "mode"
            let outcome = try BurnEngine.runRevivalInLock(session: session, context: context, built: open.built,
                liveMediaRegistryID: { revivalInstanceID }, observedDifferentMedia: { false })
            let operations = transport.commands.map { $0[0] }
            try assertTrue(outcome.mustForceRescan)
            try assertEqual(transport.writtenPageBits, 0xC0)
            if let mode = operations.firstIndex(of: 0x55) { try assertEqual(operations[mode + 1], 0x5A) }
            if failure == "none" {
                try assertEqual(outcome.completedStep, .sessionWrittenAndVerified)
                try assertEqual(outcome.verifiedTargetLBA, open.built.vatICBLBA)
                try assertTrue(outcome.shouldConsumeStagedItems)
                let closes = transport.commands.filter { $0[0] == 0x5B }.map { $0[2] }
                try assertEqual(closes, [0x01, 0x02])
                try assertTrue(operations.contains(0x2A) && operations.contains(0x35))
                let read = try UDFSessionReader.inspectVolume(backend: RevivalBlockReader(transport.image),
                                                             lastRecordedLBA: open.built.lastRecordedLBA)
                try assertEqual(read.previousVATICBPBN, base.info.vatICBPBN)
            } else {
                try assertEqual(outcome.completedStep, .mutatedMediaUncertainState, failure)
                try assertTrue(!outcome.shouldConsumeStagedItems && outcome.warningMessage != nil, failure)
                if failure == "mode" { try assertTrue(!operations.contains(0x2A), "Unreadable mode readback gates WRITE") }
            }
            let previousCount = operations.count
            do {
                _ = try BurnEngine.runRevivalInLock(session: session, context: context, built: open.built,
                    liveMediaRegistryID: { revivalInstanceID }, observedDifferentMedia: { false })
                throw AssertionFailure(description: "Replayed a previously submitted recovery request")
            } catch BurnEngineError.mediaChanged {}
            try assertEqual(transport.commands.count, previousCount)
        }
    }

    private static func testRevivalDamagedTrackStateMachine() throws {
        let work = try revivalWorkDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let base = try makeVATRevivalFixture(work)
        let paths: [(MMCProfile, String, Bool, UInt8?, Bool, Bool)] = [
            (.dvdPlusR, "DVD+R", true, nil, true, false),
            (.dvdPlusR, "DVD+R", true, nil, false, false),
            (.bdRSRM, "BD-R", true, nil, true, false),
            (.dvdRSequential, "DVD-R", false, nil, true, false),
            (.dvdRSequential, "DVD-R", false, 0x20, true, false),
            (.dvdRSequential, "DVD-R", false, 0x2C, true, false),
            (.dvdRSequential, "DVD-R", false, 0x24, false, false),
            (.dvdRSequential, "DVD-R", false, 0x21, false, false),
            (.cdR, "CD-R", true, nil, true, false),
            (.cdR, "CD-R", true, nil, false, true)
        ]
        for (profile, type, hasNWA, repairASC, succeeds, modeFails) in paths {
            let media = try makeDamagedRevivalMedia(base.image, type: type, hasNWA: hasNWA)
            let target = media.tracks[1]
            let recovery = try requireRecovery(media)
            let context = makeLockContext(media: media, recovery: recovery, baseline: base.info, target: target)
            let transport = RevivalMMCTransport(image: base.image, target: target, profile: profile)
            let session = makeRevivalSession(transport)
            try session.obtainExclusiveAccess()
            if let repairASC { transport.repairError = SCSISenseInfo(senseKey: 5, asc: repairASC, ascq: 0) }
            if profile == .dvdPlusR && !succeeds { transport.newFreeBlocks = 4095 }
            transport.ignoreModeWrite = modeFails
            let outcome = try BurnEngine.runRevivalInLock(session: session, context: context, built: nil,
                liveMediaRegistryID: { revivalInstanceID }, observedDifferentMedia: { false })
            let operations = transport.commands.map { $0[0] }
            try assertEqual(outcome.completedStep, succeeds ? .damagedTrackSealed : .mutatedMediaUncertainState,
                            outcome.warningMessage ?? type)
            try assertTrue(outcome.mustForceRescan && !outcome.shouldConsumeStagedItems)
            try assertEqual(outcome.verifiedTargetLBA, nil)
            try assertTrue(!operations.contains(0x2A), "S4 may only seal")
            if profile == .dvdRSequential || profile == .cdR {
                try assertEqual(transport.writtenPageBits, 0xC0)
                guard let select = operations.firstIndex(of: 0x55) else { throw AssertionFailure(description: "Missing MODE SELECT") }
                try assertEqual(operations[select + 1], 0x5A, "MODE SELECT must be read back immediately")
            } else {
                try assertTrue(!operations.contains(0x55))
            }
            if profile == .dvdRSequential {
                guard let repair = operations.firstIndex(of: 0x58) else { throw AssertionFailure(description: "Missing REPAIR TRACK") }
                let following = operations.dropFirst(repair + 1).prefix(3)
                try assertTrue(following.contains(0x51) && following.contains(0x52), "Repair success and CHECK CONDITION both reread state")
            } else {
                try assertTrue(!operations.contains(0x58))
            }
            let closes = transport.commands.filter { $0[0] == 0x5B }
            if succeeds || profile == .dvdPlusR {
                try assertEqual(closes.map { $0[2] }, [0x01, 0x02])
                for offset in transport.commands.indices where transport.commands[offset][0] == 0x5B {
                    let next = operations.dropFirst(offset + 1).prefix(3)
                    try assertTrue(next.contains(0x51) && next.contains(0x52), "Both CLOSE steps must reread Disc and Track Info")
                }
            } else {
                try assertTrue(closes.isEmpty, "Rejected repair or MODE READBACK must not fall through to CLOSE TRACK")
            }
        }
    }

    private static func testRevivalSealRescan() throws {
        let work = try revivalWorkDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let base = try makeVATRevivalFixture(work)
        var disc = base.image
        patchRevivalSectors(&disc, at: 1279, with: Data(count: revivalSectorSize))
        let damaged = try makeDamagedRevivalMedia(disc)
        let target = damaged.tracks[1]
        let context = makeLockContext(media: damaged, recovery: try requireRecovery(damaged), baseline: base.info, target: target)
        let transport = RevivalMMCTransport(image: disc, target: target)
        let session = makeRevivalSession(transport)
        try session.obtainExclusiveAccess()
        let outcome = try BurnEngine.runRevivalInLock(session: session, context: context, built: nil,
            liveMediaRegistryID: { revivalInstanceID }, observedDifferentMedia: { false })
        try assertEqual(outcome.completedStep, .damagedTrackSealed)
        try assertTrue(!outcome.shouldConsumeStagedItems && outcome.mustForceRescan)
        session.releaseExclusiveAccess()
        let replacement = revivalMedia(tracks: [closedRevivalTrack(1, start: 0, end: 319),
            closedRevivalTrack(2, start: 512, end: 975, physicalEnd: 1023), blankRevivalTrack(3, nwa: 1280)],
            instance: revivalInstanceID + 1)
        // B has the same content and closed track geometry, with no media-change notification delivered.
        let failing = RevivalBlockReader(disc, missingRanges: [600...600, 976...1279])
        let rescanB = HardwareScanner.probeRecordedMedia(replacement, backend: failing, canWriteDrive: true, hasXorriso: true)
        let b = try requireRecovery(rescanB)
        try assertEqual(b.skippedSessions.map(\.evidence), [.readIOError])
        try assertEqual(b.skippedSessions.map(\.endLBA), [975])
        try requireReadOnly(b.strategy, "A successful seal must not override a later I/O error on B")
        try assertTrue(!failing.reads.contains { $0.overlaps(976...1279) })
        let transient = RevivalBlockReader(disc)
        transient.transientReadFailure = 528
        let lostProbe = HardwareScanner.probeRecordedMedia(replacement, backend: transient, canWriteDrive: true, hasXorriso: true)
        try assertEqual(try requireRecovery(lostProbe).skippedSessions.map(\.evidence), [.readIOError],
                        "A failed probe read stays weak evidence even if the following reads succeed")
        let readable = RevivalBlockReader(disc, missingRanges: [976...1279])
        let checked = HardwareScanner.probeRecordedMedia(replacement, backend: readable, canWriteDrive: true, hasXorriso: true)
        let verified = try requireRecovery(checked)
        try assertEqual(verified.skippedSessions.map(\.evidence), [.emptyOrCorruptVerified])
        try assertEqual(verified.strategy, .appendNewUDFVATSession(targetTrackNumber: 3, nextWritableLBA: 1280))
        try assertTrue(!readable.reads.contains { $0.overlaps(976...1279) }, "Rescan must stop at the actual LRA")

        var missingLRA = replacement
        missingLRA.tracks[1] = TrackInfo(sessionNumber: 2, trackNumber: 2, startLBA: 512, trackSizeBlocks: 512,
                                         damageKnown: true)
        let unknown = RevivalBlockReader(disc)
        let evidence = try requireRecovery(HardwareScanner.probeRecordedMedia(missingLRA, backend: unknown,
                                                                               canWriteDrive: true, hasXorriso: true))
        try assertEqual(evidence.skippedSessions.map(\.evidence), [.inconclusiveMissing])
        try requireReadOnly(evidence.strategy, "A closed track without a verified LRA cannot prove a safe recovery")
        try assertTrue(!unknown.reads.contains { $0.overlaps(512...1023) })
    }
}

extension DiscDeckSelfTest {
    private final class MockDRTrackRef: NSObject, NSCopying {
        func copy(with zone: NSZone? = nil) -> Any { self }
    }

    private static func syntheticRecovery(
        content: DiscRecoveryBaselineContent, strategy: DiscRevivalStrategy
    ) -> DiscRecoverySessionInfo {
        DiscRecoverySessionInfo(filesystemKind: content.pinnedVATLBA != nil ? .udfVAT : .iso9660,
            skippedSessions: [SkippedSessionAssessment(sessionNumber: 2, trackNumbers: [2], startLBA: 512, endLBA: 975,
                evidence: .emptyOrCorruptVerified, detail: "Confirmed empty")],
            baseline: DiscRecoveryBaselineFingerprint(recoveredSessionNumber: 1, recoveredSessionStartLBA: 0,
                recoveredLastRecordedLBA: 319, content: content),
            recoveredVolumeName: "Historical", recoveredEntryCount: 2, recoveredFromOpenPacketTrack: false,
            strategy: strategy, searchExhausted: false, failureSummary: "Latest session unreadable")
    }

    private static func populateAppendEvidence(_ media: inout MediaInfo) {
        media.appendBaseline = syntheticVATContent()
        media.latestSessionStartLBA = 0
        media.latestSessionLastRecordedLBA = 319
        media.tracks = [
            TrackInfo(sessionNumber: 1, trackNumber: 1, startLBA: 0, trackSizeBlocks: 320, isOpen: false,
                      damageKnown: true, blankKnown: true),
            TrackInfo(sessionNumber: 2, trackNumber: 2, startLBA: 2368, trackSizeBlocks: 50000,
                      nextWritableAddress: 2368, isOpen: true, isBlankTrack: true, damageKnown: true, blankKnown: true)
        ]
    }

    private static func syntheticVATContent(pin: UInt64 = 319, payload: String = "payload") -> DiscRecoveryBaselineContent {
        .udfVAT(pinnedVATLBA: pin, vatICBPBN: UInt32(pin) - 272, vatICBSectorSHA256: "icb",
                vatPayloadSHA256: payload, udfRevision: 0x0201, tagSerialNumber: revivalSerial,
                vatIsUDF200: true, vdsTagSerialConsistent: true)
    }

    private static func testDRBurnFailureStates() throws {
        let work = try revivalWorkDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let url = work.appendingPathComponent("status.iso")
        try Data(count: 2048).write(to: url)
        let producer = try ISOFileTrackProducer(fileURL: url, isDVDOrNewer: true)
        let error = BurnEngineError.burnFailed("DRStatusError=0x80020062")
        func outcome(_ events: [String]) throws -> DiscRevivalOutcome {
            let submission = DRBurnSubmission(onSubmission: {})
            submission.markSubmitted()
            for event in events { submission.observe(event) }
            let result = try BurnEngine.recoveryAfterBurnError(error, submission: submission, producer: producer)
            try assertTrue(!result.shouldConsumeStagedItems && result.mustForceRescan)
            try assertEqual(result.verifiedTargetLBA, nil)
            try assertTrue(result.technicalDetail?.contains("0x80020062") == true)
            return result
        }
        try assertEqual(DRBurnSubmission(onSubmission: {}).failureState(producer: producer), .notSubmitted)
        try assertEqual(try outcome([DRStatusStatePreparing, DRStatusStateFinishing, DRStatusStateFailed]).completedStep, .none)
        try assertEqual(try outcome([DRStatusStateFailed]).completedStep, .none)
        try assertEqual(try outcome([DRStatusStateFinishing]).completedStep, .mutatedMediaUncertainState)
        for state in [DRStatusStateSessionOpen, DRStatusStateTrackOpen, DRStatusStateTrackWrite,
                      DRStatusStateTrackClose, DRStatusStateSessionClose, DRStatusStateVerifying] {
            try assertEqual(try outcome([state, DRStatusStateFinishing, DRStatusStateFailed]).completedStep,
                            .mutatedMediaUncertainState, state)
        }
        try assertEqual(try outcome([DRStatusStateDone]).completedStep, .sessionWritten)
        try assertEqual(try outcome([DRStatusStateDone, DRStatusStateFailed]).completedStep, .sessionWritten)
        try assertEqual(try outcome([DRStatusStateFailed, DRStatusStateDone]).completedStep, .none)
        try assertTrue(producer.prepare(nil, for: nil, toMedia: nil))
        var buf = [CChar](repeating: 0, count: 2048)
        try assertEqual(producer.produceData(for: nil, intoBuffer: &buf, length: 2048,
                                            atAddress: 0, blockSize: 2048, ioFlags: nil), 2048)
        try assertEqual(try outcome([DRStatusStateFinishing, DRStatusStateFailed]).completedStep, .mutatedMediaUncertainState)
    }

    private static func testRevivalDRTrackGuards() throws {
        let nwa: UInt64 = 1280
        let payload: UInt64 = 320
        let overhead: UInt64 = 8192
        let mandatory = [DRDeviceMediaTypeKey, DRDeviceMediaSessionCountKey, DRDeviceMediaTrackCountKey,
            DRDeviceMediaBlocksUsedKey, DRDeviceMediaIsAppendableKey, DRDeviceMediaBlocksFreeKey, DRDeviceTrackInfoKey]
        func discRecordingStatus(rawType: String = DRDeviceMediaTypeDVDPlusR, targetTrack: Int = 3,
                                 targetSession: Int = 3, sessions: Int = 2) -> [String: Any] {
            let refs = (1...targetTrack).map { _ in MockDRTrackRef() }
            var tracks: [AnyHashable: [String: Any]] = [:]
            for (index, ref) in refs.enumerated() {
                let number = index + 1
                if number == targetTrack {
                    tracks[AnyHashable(ref)] = [
                        DRTrackNumberKey: number, DRSessionNumberKey: targetSession, DRTrackStartAddressKey: nwa,
                        DRNextWritableAddressKey: nwa, DRTrackIsEmptyKey: NSNumber(value: true),
                        DRFreeBlocksKey: payload + overhead, DRTrackTypeKey: DRTrackTypeInvisible
                    ]
                } else {
                    tracks[AnyHashable(ref)] = [
                        DRTrackNumberKey: number, DRSessionNumberKey: min(number, sessions),
                        DRTrackStartAddressKey: index * 4, DRTrackIsEmptyKey: NSNumber(value: false),
                        DRTrackTypeKey: DRTrackTypeClosed
                    ]
                }
            }
            return [
                DRDeviceMediaTypeKey: rawType, DRDeviceMediaSessionCountKey: sessions,
                DRDeviceMediaTrackCountKey: targetTrack - 1, DRDeviceMediaBlocksUsedKey: 784,
                DRDeviceMediaIsAppendableKey: NSNumber(value: true), DRDeviceMediaIsBlankKey: NSNumber(value: false),
                DRDeviceMediaIsOverwritableKey: NSNumber(value: false), DRDeviceMediaBlocksFreeKey: 40_000,
                DRDeviceTrackInfoKey: NSDictionary(dictionary: tracks), DRDeviceTrackRefsKey: refs,
                DRDeviceMediaIsReservedKey: NSNumber(value: false), DRDeviceMediaBSDNameKey: "disk-test"
            ]
        }
        func expectation(_ type: String = "DVD+R", track: Int = 3, targetSession: Int = 3, sessions: Int = 2) -> ISORevivalTarget {
            ISORevivalTarget(mediaRegistryID: revivalInstanceID, mediaType: type, sessionCount: sessions, trackCount: track - 1,
                blocksUsed: 784, targetSessionNumber: targetSession, targetTrackNumber: track, nextWritableLBA: nwa)
        }
        func valid(_ device: [String: Any], _ callback: [String: Any]? = nil,
                   target: ISORevivalTarget? = nil, instance: UInt64? = revivalInstanceID) -> Bool {
            ISOFileTrackProducer.validateStrictRevivalTarget(deviceMedia: device, callbackMedia: callback,
                target: target ?? expectation(), trackBlocks: payload, liveMediaRegistryID: instance)
        }
        let original = discRecordingStatus()
        let normal = ISORevivalTarget(mediaRegistryID: revivalInstanceID, mediaType: "DVD+R",
            sessionCount: 2, trackCount: 2, blocksUsed: 784, targetSessionNumber: 3,
            targetTrackNumber: 3, nextWritableLBA: nwa, requiresRevivalReserve: false)
        var lowSpace = original
        lowSpace[DRDeviceMediaBlocksFreeKey] = payload
        try assertTrue(valid(lowSpace, target: normal) && !valid(lowSpace))
        lowSpace[DRDeviceMediaBlocksFreeKey] = payload - 1
        try assertTrue(!valid(lowSpace, target: normal) && !valid(original, target: normal, instance: nil))
        var rebuilt = MediaInfo(state: .present, mediaType: "DVD+R", isAppendable: true, blocksUsed: 1104,
            blocksFree: 30000, sessionCount: 3, trackCount: 3, registryEntryID: revivalInstanceID + 1)
        try assertTrue(expectation().matchesWrittenMedia(rebuilt))
        rebuilt.sessionCount = 2
        try assertTrue(!expectation().matchesWrittenMedia(rebuilt))
        rebuilt.sessionCount = 3
        rebuilt.trackCount = 2
        try assertTrue(!expectation().matchesWrittenMedia(rebuilt))
        rebuilt.trackCount = 3
        rebuilt.isAppendable = false
        try assertTrue(!expectation().matchesWrittenMedia(rebuilt))
        try assertTrue(normal.matchesWrittenMedia(rebuilt, finalized: true))
        try assertTrue(valid(original, [DRDeviceMediaInfoKey: original]))
        try assertTrue(valid(original), "The same validation runs before submitting DRBurn")
        for key in mandatory {
            var missing = original
            missing.removeValue(forKey: key)
            try assertTrue(!valid(missing, original), "Authoritative device status must contain \(key)")
        }
        for liveID: UInt64? in [nil, revivalInstanceID + 1] {
            try assertTrue(!valid(original, original, instance: liveID), "Media registry ID is required")
        }

        let trackKeys = [DRTrackStartAddressKey, DRTrackIsEmptyKey, DRNextWritableAddressKey,
                         DRFreeBlocksKey, DRSessionNumberKey, DRTrackNumberKey]
        guard let refs = original[DRDeviceTrackRefsKey] as? [NSObject],
              let originalTracks = original[DRDeviceTrackInfoKey] as? [AnyHashable: Any],
              let track = originalTracks[AnyHashable(refs[2])] as? [String: Any],
              var firstTrack = originalTracks[AnyHashable(refs[0])] as? [String: Any] else {
            throw AssertionFailure(description: "Invalid multi-track fixture")
        }
        let targetRef = AnyHashable(refs[2])
        func replacingTrack(_ revised: Any, ref: AnyHashable) -> [String: Any] {
            var tracks = originalTracks
            tracks[ref] = revised
            var result = original
            result[DRDeviceTrackInfoKey] = NSDictionary(dictionary: tracks)
            return result
        }

        for key in trackKeys {
            var revised = track
            revised.removeValue(forKey: key)
            try assertTrue(!valid(replacingTrack(revised, ref: targetRef)), "Target track must contain \(key)")
        }
        for (key, value) in [(DRNextWritableAddressKey, nwa + 1), (DRTrackStartAddressKey, nwa + 1),
                             (DRTrackIsEmptyKey, 0), (DRFreeBlocksKey, payload + overhead - 1),
                             (DRSessionNumberKey, 4)] {
            var revised = track
            revised[key] = value
            let mismatch = replacingTrack(revised, ref: targetRef)
            try assertTrue(!valid(mismatch), "Mismatched target \(key)")
            try assertTrue(!valid(original, [DRDeviceMediaInfoKey: mismatch]), "Conflict with nested callback \(key)")
        }
        let firstRef = AnyHashable(refs[0])
        let malformed = replacingTrack("invalid", ref: firstRef)
        try assertTrue(!valid(malformed) && !valid(original, malformed), "Malformed historical track values must fail")
        let duplicates = replacingTrack(track, ref: firstRef)
        try assertTrue(!valid(duplicates) && !valid(original, duplicates), "All track numbers must be unique")
        firstTrack[DRTrackStartAddressKey] = 1
        let shiftedHistory = replacingTrack(firstTrack, ref: firstRef)
        try assertTrue(!valid(original, shiftedHistory), "Callback conflict in a historical track must fail")
        firstTrack.removeValue(forKey: DRSessionNumberKey)
        try assertTrue(!valid(replacingTrack(firstTrack, ref: firstRef)), "Closed tracks require session and track geometry")
        var legacyArray = original
        legacyArray[DRDeviceTrackInfoKey] = [track]
        try assertTrue(!valid(legacyArray), "Track info is not an array")
        try assertTrue(!valid(original, [DRDeviceMediaInfoKey: original, DRDeviceMediaBlocksUsedKey: 785]),
                       "Direct callback values must agree with the nested callback and live status")
        for key in mandatory {
            var different = original
            different[key] = key == DRDeviceMediaTypeKey ? DRDeviceMediaTypeCDR : 999
            try assertTrue(!valid(original, different), "Direct callback conflict \(key)")
        }
        var exhausted = original
        exhausted[DRDeviceMediaBlocksFreeKey] = payload + overhead - 1
        try assertTrue(!valid(exhausted), "Both free-space reports must account for session overhead")

        for kind in [DiscRecoveryFilesystemKind.udfVAT, .iso9660] {
            let content: DiscRecoveryBaselineContent = kind == .udfVAT ? syntheticVATContent()
                : .iso9660(pvdSectorSHA256: "iso", hasJoliet: true, isElToritoFree: true)
            let eligibleStrategy: DiscRevivalStrategy = kind == .udfVAT
                ? .appendNewUDFVATSession(targetTrackNumber: 3, nextWritableLBA: nwa)
                : .appendNewISOSession(targetTrackNumber: 3, nextWritableLBA: nwa)
            let eligible = syntheticRecovery(content: content, strategy: eligibleStrategy)
            let normalTracks = [closedRevivalTrack(1, start: 0, end: 319),
                                closedRevivalTrack(2, start: 512, end: 975), blankRevivalTrack(3, nwa: nwa)]
            let healthyPlan = revivalMedia(tracks: normalTracks)
            try assertEqual(StagingPlanner.resolveRevivalStrategy(media: healthyPlan, recovery: eligible,
                canWriteDrive: true, hasXorriso: true, requiredPayloadBlocks: payload,
                udfPartitionRange: 272..<65536, isoRecoveryWritable: true), eligibleStrategy)

            for (targetSession, sessions) in [(154, 152), (154, 151), (152, 152)] {
                let historical: [TrackInfo] = (1...sessions).map { (n: Int) -> TrackInfo in
                    if n == 1 {
                        return closedRevivalTrack(n, start: 0, end: 319)
                    }
                    let start = UInt64(400 + n * 2)
                    return closedRevivalTrack(n, start: start, end: start + 1)
                }
                let blank = TrackInfo(sessionNumber: targetSession, trackNumber: 154, startLBA: nwa, trackSizeBlocks: 40_000,
                    nextWritableAddress: nwa, isOpen: true, isBlankTrack: true, damageKnown: true, blankKnown: true)
                let media = revivalMedia(tracks: historical + [blank], sessions: sessions)
                let strategy = StagingPlanner.resolveRevivalStrategy(media: media, recovery: eligible, canWriteDrive: true,
                    hasXorriso: true, requiredPayloadBlocks: payload, udfPartitionRange: 272..<65536, isoRecoveryWritable: true)
                guard case let .readOnlyOnly(reason) = strategy else {
                    throw AssertionFailure(description: "\(kind) admitted DVD+R target \(targetSession), closed \(sessions)")
                }
                try assertTrue(reason.contains("上限"), reason)
                try assertTrue(!valid(discRecordingStatus(targetTrack: 154, targetSession: targetSession, sessions: sessions),
                                      target: expectation(track: 154, targetSession: targetSession, sessions: sessions)))
                try assertTrue(StagingPlanner.validateAppendableAfterClose(
                    mediaType: "DVD+R", currentClosedSessionCount: sessions, targetSessionNumber: targetSession,
                    targetTrackNumber: 154, requiredPayloadBlocks: payload, freeBlocks: 40_000, allowSCSIProbedBDR: false) != nil)
            }
            try assertTrue(valid(discRecordingStatus(targetTrack: 153, targetSession: 152, sessions: 151),
                                 target: expectation(track: 153, targetSession: 152, sessions: 151)),
                           "DVD+R target 152 with 151 closed must still be allowed")
            for (type, rawType) in [("DVD+R DL", DRDeviceMediaTypeDVDPlusRDoubleLayer), ("BD-R", DRDeviceMediaTypeBDR)] {
                let blockedMedia = revivalMedia(tracks: normalTracks, type: type)
                try requireReadOnly(StagingPlanner.resolveRevivalStrategy(media: blockedMedia, recovery: eligible,
                    canWriteDrive: true, hasXorriso: true, udfPartitionRange: 272..<65536, isoRecoveryWritable: true), type)
                try assertTrue(!valid(discRecordingStatus(rawType: rawType), target: expectation(type)))
            }
            var unknownBlank = healthyPlan
            unknownBlank.tracks[2] = TrackInfo(sessionNumber: 3, trackNumber: 3, startLBA: nwa, trackSizeBlocks: 40000,
                nextWritableAddress: nwa, isOpen: true, isBlankTrack: true, damageKnown: true)
            try requireReadOnly(StagingPlanner.resolveRevivalStrategy(media: unknownBlank, recovery: eligible,
                canWriteDrive: true, hasXorriso: true, udfPartitionRange: 272..<65536, isoRecoveryWritable: true), "Unknown blank bit")
        }

        let work = try revivalWorkDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let path = work.appendingPathComponent("producer.iso")
        try Data(count: Int(payload) * 2048).write(to: path)

        func present(_ media: [String: Any]) -> [String: Any] {
            [DRDeviceMediaStateKey: DRDeviceMediaStateMediaPresent, DRDeviceMediaInfoKey: media,
             DRDeviceIsTrayOpenKey: false, DRDeviceIsBusyKey: media[DRDeviceIsBusyKey] ?? false]
        }
        let burn = NSObject()
        let unrelatedBurn = NSObject()
        let burnID = ObjectIdentifier(burn)
        let validProducer = try ISOFileTrackProducer(fileURL: path, isDVDOrNewer: true, strictRevivalTarget: expectation())
        validProducer.strictDeviceProviderOverride = { (present(original), revivalInstanceID) }
        try assertTrue(!validProducer.prepare(nil, for: nil, toMedia: [DRDeviceMediaInfoKey: original]),
                       "Even a matching live ID does not authorize an unbound burn")

        var badNWATrack = track
        badNWATrack[DRNextWritableAddressKey] = NSNumber(value: nwa + 1)
        let badNWA = replacingTrack(badNWATrack, ref: targetRef)
        var missingKey = original
        missingKey.removeValue(forKey: DRDeviceMediaBlocksUsedKey)
        let status154 = discRecordingStatus(targetTrack: 154, targetSession: 154, sessions: 151)
        let status152 = discRecordingStatus(targetTrack: 154, targetSession: 152, sessions: 152)

        let negativeCases: [(String, ISORevivalTarget, [String: Any], [String: Any], UInt64?)] = [
            ("NWA mismatch in live device", expectation(), badNWA, [DRDeviceMediaInfoKey: badNWA], revivalInstanceID),
            ("NWA conflict in callback", expectation(), original, [DRDeviceMediaInfoKey: badNWA], revivalInstanceID),
            ("Missing mandatory media key", expectation(), missingKey, [DRDeviceMediaInfoKey: original], revivalInstanceID),
            ("Wrong live media registry ID", expectation(), original, [DRDeviceMediaInfoKey: original], revivalInstanceID + 1),
            ("Nil live media registry ID", expectation(), original, [DRDeviceMediaInfoKey: original], nil),
            ("DVD+R session 154 limit", expectation(track: 154, targetSession: 154, sessions: 151), status154, [DRDeviceMediaInfoKey: status154], revivalInstanceID),
            ("DVD+R 152/152 independent closed-session limit", expectation(track: 154, targetSession: 152, sessions: 152), status152, [DRDeviceMediaInfoKey: status152], revivalInstanceID)
        ]
        for (label, target, liveDevice, cb, liveID) in negativeCases {
            let p = try ISOFileTrackProducer(fileURL: path, isDVDOrNewer: true, strictRevivalTarget: target)
            p.strictDeviceProviderOverride = { (present(original), revivalInstanceID) }
            do {
                try p.armRevival(device: nil, burnID: burnID, continuity: DRRevivalContinuity())
                p.strictDeviceProviderOverride = { (present(liveDevice), liveID) }
                try assertTrue(!p.prepareRevival(device: nil, burnID: burnID, callbackMedia: cb), label)
            } catch BurnEngineError.mediaChanged {
                try assertTrue(!valid(original, target: target), label)
            }
            try assertEqual(p.totalBytesProduced, 0, "Zero bytes delivered on rejected prepare: \(label)")
        }

        // Also confirm without override and with `burn: nil` that strict prepare fails safely with 0 bytes delivered.
        let producer = try ISOFileTrackProducer(fileURL: path, isDVDOrNewer: true, strictRevivalTarget: expectation())
        try assertTrue(!producer.prepare(nil, for: nil, toMedia: badNWA),
                       "No confirmed DRDevice means strict prepare must reject before delivering bytes")
        try assertEqual(producer.totalBytesProduced, 0)

        var reserved = original
        reserved[DRDeviceMediaIsReservedKey] = NSNumber(value: true)
        reserved.removeValue(forKey: DRDeviceMediaBSDNameKey)
        try assertTrue(valid(reserved, [DRDeviceMediaInfoKey: original]),
                       "The callback can contain the pre-exclusive reservation flag and BSD name")
        func armedProducer(
            _ continuity: DRRevivalContinuity, preflight: [String: Any]? = nil
        ) throws -> ISOFileTrackProducer {
            let producer = try ISOFileTrackProducer(fileURL: path, isDVDOrNewer: true, strictRevivalTarget: expectation())
            producer.strictDeviceProviderOverride = { (present(preflight ?? original), revivalInstanceID) }
            try producer.armRevival(device: nil, burnID: burnID, continuity: continuity)
            return producer
        }

        // Replay the actual order: verified MediaPresent, then a busy/None
        // notification and a callback containing the earlier media dictionary.
        let quiet: [String: Any] = [DRDeviceMediaStateKey: DRDeviceMediaStateNone,
            DRDeviceIsTrayOpenKey: false, DRDeviceIsBusyKey: NSNumber(value: true)]
        for id: UInt64? in [nil, revivalInstanceID] {
            for callback in [original, present(original)] {
                let monitor = DRRevivalContinuity()
                let p = try armedProducer(monitor)
                monitor.observe(status: quiet)
                p.strictDeviceProviderOverride = { (quiet, id) }
                try assertTrue(p.prepareRevival(device: nil, burnID: burnID, callbackMedia: callback),
                               p.lastFailureReason ?? "Valid quiesced callback")
                let submission = DRBurnSubmission(onSubmission: {})
                submission.markSubmitted()
                submission.observe(DRStatusStateFailed)
                try assertEqual(submission.failureState(producer: p), .uncertain, "Missing write notifications after successful prepare")
                var buf = [CChar](repeating: 0, count: 2048)
                try assertEqual(p.produceData(for: nil, intoBuffer: &buf, length: 2048,
                                              atAddress: 0, blockSize: 2048, ioFlags: nil), 2048)
                p.cleanupTrack(afterBurn: nil)
            }
        }
        let lateMonitor = DRRevivalContinuity()
        let lateSwap = try armedProducer(lateMonitor)
        lateSwap.strictDeviceProviderOverride = { (quiet, nil) }
        try assertTrue(lateSwap.prepareRevival(device: nil, burnID: burnID, callbackMedia: original))
        lateMonitor.observe(status: [DRDeviceMediaStateKey: DRDeviceMediaStateNone, DRDeviceIsTrayOpenKey: true])
        var first = [CChar](repeating: 0, count: 2048)
        try assertEqual(lateSwap.produceData(for: nil, intoBuffer: &first, length: 2048,
                                             atAddress: 0, blockSize: 2048, ioFlags: nil), 0)
        try assertEqual(lateSwap.totalBytesProduced, 0)
        lateSwap.cleanupTrack(afterBurn: nil)
        let early = DRRevivalContinuity()
        early.observe(status: quiet)
        do {
            _ = try armedProducer(early)
            throw AssertionFailure(description: "Only a submitted burn can quiesce")
        } catch BurnEngineError.mediaChanged {}
        var openTray = quiet
        openTray[DRDeviceIsTrayOpenKey] = true
        var idle = quiet
        idle[DRDeviceIsBusyKey] = false
        var stale = quiet
        stale[DRDeviceMediaInfoKey] = original
        var transition = quiet
        transition[DRDeviceMediaStateKey] = DRDeviceMediaStateInTransition
        for status in [openTray, idle, stale, transition, [:]] {
            for viaNotification in [true, false] {
                let monitor = DRRevivalContinuity()
                let p = try armedProducer(monitor)
                if viaNotification { monitor.observe(status: status) }
                p.strictDeviceProviderOverride = { (viaNotification ? quiet : status, nil) }
                try assertTrue(!p.prepareRevival(device: nil, burnID: burnID, callbackMedia: original))
                try assertEqual(p.totalBytesProduced, 0)
            }
        }
        for (label, callback, id, token) in [
            ("empty", [:], nil, burnID), ("missing", missingKey, nil, burnID),
            ("wrong NWA", badNWA, nil, burnID), ("changed history", shiftedHistory, nil, burnID),
            ("changed ID", original, revivalInstanceID + 1, burnID),
            ("other burn", original, nil, ObjectIdentifier(unrelatedBurn)),
            ("conflicting wrapper", [DRDeviceMediaInfoKey: original, DRDeviceMediaBlocksUsedKey: 400], nil, burnID)
        ] as [(String, [String: Any], UInt64?, ObjectIdentifier)] {
            let monitor = DRRevivalContinuity()
            let p = try armedProducer(monitor)
            monitor.observe(status: quiet)
            p.strictDeviceProviderOverride = { (quiet, id) }
            try assertTrue(!p.prepareRevival(device: nil, burnID: token, callbackMedia: callback), label)
            try assertEqual(p.totalBytesProduced, 0)
            let submission = DRBurnSubmission(onSubmission: {})
            submission.markSubmitted()
            submission.observe(DRStatusStateFinishing)
            submission.observe(DRStatusStateFailed)
            try assertEqual(submission.failureState(producer: p), .rejected)
        }
        let swapped = OSAllocatedUnfairLock(initialState: false)
        let swapMonitor = DRRevivalContinuity { swapped.withLock { $0 } }
        let swap = try armedProducer(swapMonitor)
        swapMonitor.observe(status: quiet)
        swapped.withLock { $0 = true }
        swap.strictDeviceProviderOverride = { (quiet, nil) }
        try assertTrue(!swap.prepareRevival(device: nil, burnID: burnID, callbackMedia: original))

        let active = DRRevivalContinuity()
        let good = try armedProducer(active)
        var reorderedRefs = reserved
        reorderedRefs[DRDeviceTrackRefsKey] = Array(refs.reversed())
        good.strictDeviceProviderOverride = { (present(reorderedRefs), nil) }
        try assertTrue(good.prepareRevival(device: nil, burnID: burnID, callbackMedia: [DRDeviceMediaInfoKey: original]))
        good.cleanupTrack(afterBurn: nil)
        active.stop()

        var withoutRefs = original
        withoutRefs.removeValue(forKey: DRDeviceTrackRefsKey)
        let noRefs = try armedProducer(DRRevivalContinuity(), preflight: withoutRefs)
        var reservedWithoutRefs = reserved
        reservedWithoutRefs.removeValue(forKey: DRDeviceTrackRefsKey)
        noRefs.strictDeviceProviderOverride = { (present(reservedWithoutRefs), nil) }
        try assertTrue(noRefs.prepareRevival(device: nil, burnID: burnID, callbackMedia: reservedWithoutRefs))
        noRefs.cleanupTrack(afterBurn: nil)

        // Even without DRDeviceTrackRefsKey, fresh track key objects in DRDeviceTrackInfoKey must fail.
        var swappedNoRefs = discRecordingStatus()
        swappedNoRefs.removeValue(forKey: DRDeviceTrackRefsKey)
        swappedNoRefs[DRDeviceMediaIsReservedKey] = NSNumber(value: true)
        swappedNoRefs.removeValue(forKey: DRDeviceMediaBSDNameKey)
        let noRefsSwapped = try armedProducer(DRRevivalContinuity(), preflight: withoutRefs)
        noRefsSwapped.strictDeviceProviderOverride = { (present(swappedNoRefs), nil) }
        try assertTrue(!noRefsSwapped.prepareRevival(device: nil, burnID: burnID, callbackMedia: swappedNoRefs),
                       "Replaced DRDeviceTrackInfoKey track objects must fail even when DRDeviceTrackRefsKey is absent")
        try assertEqual(noRefsSwapped.totalBytesProduced, 0)

        // Busy-without-BSDName (DRBurn active exclusive access before reservation flag flips) must pass when unbroken.
        var busyDetached = reserved
        busyDetached[DRDeviceMediaIsReservedKey] = NSNumber(value: false)
        busyDetached[DRDeviceIsBusyKey] = NSNumber(value: true)
        let busyProducer = try armedProducer(DRRevivalContinuity())
        busyProducer.strictDeviceProviderOverride = { (present(busyDetached), nil) }
        try assertTrue(busyProducer.prepareRevival(device: nil, burnID: burnID, callbackMedia: [DRDeviceMediaInfoKey: original]),
                       "Active DRBurn busy+no-BSDName with unbroken continuity and matching track objects must pass")
        busyProducer.cleanupTrack(afterBurn: nil)

        var busyWithBSDName = busyDetached
        busyWithBSDName[DRDeviceMediaBSDNameKey] = "disk-test"
        let busyStillAttached = try armedProducer(DRRevivalContinuity())
        busyStillAttached.strictDeviceProviderOverride = { (present(busyWithBSDName), nil) }
        try assertTrue(!busyStillAttached.prepareRevival(device: nil, burnID: burnID, callbackMedia: busyWithBSDName),
                       "Missing live IOMedia ID must fail if BSD name is still present even when busy")
        try assertEqual(busyStillAttached.totalBytesProduced, 0)

        let unarmed = try ISOFileTrackProducer(fileURL: path, isDVDOrNewer: true, strictRevivalTarget: expectation())
        unarmed.strictDeviceProviderOverride = { (present(reserved), nil) }
        do {
            try unarmed.armRevival(device: nil, burnID: burnID, continuity: DRRevivalContinuity())
            throw AssertionFailure(description: "Pre-submission requires the expected live IOMedia ID")
        } catch BurnEngineError.mediaChanged {}
        try assertTrue(!unarmed.prepareRevival(device: nil, burnID: burnID, callbackMedia: reserved))
        try assertTrue(unarmed.lastFailureReason?.contains("IOMedia") == true)

        var withBSDName = reserved
        withBSDName[DRDeviceMediaBSDNameKey] = "disk-test"
        var withoutReservation = reserved
        withoutReservation[DRDeviceMediaIsReservedKey] = NSNumber(value: false)
        var differentRefs = discRecordingStatus()
        differentRefs[DRDeviceMediaIsReservedKey] = NSNumber(value: true)
        differentRefs.removeValue(forKey: DRDeviceMediaBSDNameKey)
        var reservedShiftedHistory = shiftedHistory
        reservedShiftedHistory[DRDeviceMediaIsReservedKey] = NSNumber(value: true)
        reservedShiftedHistory.removeValue(forKey: DRDeviceMediaBSDNameKey)

        for (label, status, id, callbackBurn) in [
            ("reservation", withoutReservation, nil, burnID),
            ("BSD name", withBSDName, nil, burnID),
            ("track objects", differentRefs, nil, burnID),
            ("missing track objects", reservedWithoutRefs, nil, burnID),
            ("historical geometry", reservedShiftedHistory, nil, burnID),
            ("wrong IOMedia", reserved, revivalInstanceID + 1, burnID),
            ("wrong DRBurn", reserved, nil, ObjectIdentifier(unrelatedBurn)),
            ("no DRBurn", reserved, nil, nil)
        ] as [(String, [String: Any], UInt64?, ObjectIdentifier?)] {
            let p = try armedProducer(DRRevivalContinuity())
            p.strictDeviceProviderOverride = { (present(status), id) }
            try assertTrue(!p.prepareRevival(device: nil, burnID: callbackBurn, callbackMedia: status), label)
            try assertEqual(p.totalBytesProduced, 0, label)
            try assertTrue(p.lastFailureReason?.isEmpty == false, label)
        }

        let differentMedia = OSAllocatedUnfairLock(initialState: false)
        for (label, breakContinuity) in [
            ("different IOMedia", { _ in differentMedia.withLock { $0 = true } }),
            ("media transition", { $0.observe(status: [DRDeviceMediaStateKey: DRDeviceMediaStateInTransition]) }),
            ("open tray", { $0.observe(status: [DRDeviceMediaStateKey: DRDeviceMediaStateMediaPresent, DRDeviceIsTrayOpenKey: true]) }),
            ("inactive monitor", { $0.stop() })
        ] as [(String, (DRRevivalContinuity) -> Void)] {
            let continuity = DRRevivalContinuity { differentMedia.withLock { $0 } }
            let p = try armedProducer(continuity)
            breakContinuity(continuity)
            continuity.observe(status: [DRDeviceMediaStateKey: DRDeviceMediaStateMediaPresent, DRDeviceIsTrayOpenKey: false])
            p.strictDeviceProviderOverride = { (present(reserved), nil) }
            try assertTrue(!p.prepareRevival(device: nil, burnID: burnID, callbackMedia: reserved), label)
            try assertEqual(p.totalBytesProduced, 0, label)
            differentMedia.withLock { $0 = false }
        }

        let detail = BurnEngineError.mediaChanged(technicalDetail: unarmed.lastFailureReason)
        guard case .mediaChanged = detail else { throw AssertionFailure(description: "mediaChanged must remain matchable") }
        let presentable = BurnEngineError.presentable(from: detail)
        try assertEqual(presentable.title, L10n.tr("error.media_changed.title_state"))
        try assertTrue(presentable.technicalDetail?.contains("IOMedia") == true)
        try assertTrue(BurnEngineError.mediaChanged.presentableInfo.technicalDetail?.isEmpty == false)

        let nestedSpeeds: [String: Any] = [DRDeviceBurnSpeedsKey: [NSNumber(value: 5540), NSNumber(value: 11080)]]
        let topLevelSpeeds = [NSNumber(value: 2770)]
        try assertEqual(HardwareScanner.burnSpeeds(from: [DRDeviceMediaInfoKey: nestedSpeeds,
                                                         DRDeviceBurnSpeedsKey: topLevelSpeeds]), [5540, 11080])
        try assertEqual(HardwareScanner.burnSpeeds(from: [DRDeviceBurnSpeedsKey: topLevelSpeeds]), [2770])
        try assertEqual(HardwareScanner.burnSpeeds(from: [:]), [])

    }

    private static func testRevivalPolicyAndEarlyGuards() async throws {
        let legacyTrack = Data("""
        {"sessionNumber":1,"trackNumber":1,"startLBA":0,"trackSizeBlocks":320,"isOpen":false}
        """.utf8)
        let decoded = try JSONDecoder().decode(TrackInfo.self, from: legacyTrack)
        try assertTrue(!decoded.damageKnown && !decoded.blankKnown)
        try assertEqual(decoded.lifecycleState, .unknown)
        try assertEqual(MediaInfo(state: .present, sessionCount: 1, tracks: [decoded]).closedSessionCount, 0)
        let drutil = """
        Track 1 info:
            sessionNumber: 1
            trackStartAddress: 0
            trackSize: 320
            damage: 0
            blank: 0
            nextWritableAddress: 0 (not valid)
        Track 2 info:
            sessionNumber: 2
            trackStartAddress: 512
            trackSize: 464
            damage: 1
            blank: 0
            nextWritableAddress: 976 (valid)
        Track 3 info:
            sessionNumber: 3
            trackStartAddress: 1280
            trackSize: 4096
            damage: 0
            blank: 1
            nextWritableAddress: 1280 (valid)
        """
        let parsed = HardwareScanner.parseDrutilTrackInfo(drutil)
        try assertEqual(parsed.map(\.lifecycleState), [.closed, .damagedUnclosed, .blankWritable])
        try assertEqual(StagingPlanner.orderedClosedSessionsDescending(from: parsed).flatMap { $0.map(\.trackNumber) }, [1])

        let strategies: [DiscRevivalStrategy] = [
            .appendNewUDFVATSession(targetTrackNumber: 3, nextWritableLBA: 1280),
            .appendNewISOSession(targetTrackNumber: 3, nextWritableLBA: 1280),
            .appendOpenPacketUDFVAT(targetTrackNumber: 1, nextWritableLBA: 384),
            .sealDamagedTrackOnly(damagedTrackNumber: 2)
        ]
        var media = revivalMedia(tracks: parsed)
        media.deepProbeCompleted = true
        media.latestSessionReadFailed = true
        for strategy in strategies {
            let recovery = syntheticRecovery(content: syntheticVATContent(), strategy: strategy)
            media.recoveryInfo = recovery
            let policy = DiscRecoveryPolicy(media: media)
            try assertTrue(policy.canBrowseFiles && policy.canReviveInPlace && !policy.canAppendNormally)
            try assertEqual(policy.requiresIndependentSeal, strategy == .sealDamagedTrackOnly(damagedTrackNumber: 2))
            let request = makeRevivalRequest(media: media, recovery: recovery, testOnly: true)
            let updates = OperationCancelHandle()
            // The unsupported mode must win even with an already-canceled handle and no real drive.
            updates.cancel()
            do {
                _ = try await BurnEngine.reviveDamagedSessionDisc(request: request, drive: makeRevivalDrive(media),
                    cancelHandle: updates) { _ in }
                throw AssertionFailure(description: "A recovery strategy accepted test burning")
            } catch BurnEngineError.testWriteNotSupported {}
        }
        media.recoveryInfo = syntheticRecovery(content: syntheticVATContent(), strategy: .readOnlyOnly(reason: "I/O"))
        let readOnly = DiscRecoveryPolicy(media: media)
        try assertTrue(readOnly.canBrowseFiles && !readOnly.canReviveInPlace && !readOnly.canStageItems)
        let recoveryEpoch = DiscBrowserIdentity.browseEpochKey(driveID: revivalDriveID, media: media)
        let physical = DiscBrowserIdentity.discKey(driveID: revivalDriveID, media: media)
        var changed = media
        changed.recoveryInfo?.baseline.content = syntheticVATContent(payload: "different")
        try assertTrue(DiscBrowserIdentity.browseEpochKey(driveID: revivalDriveID, media: changed) != recoveryEpoch,
                       "Same geometry and VAT LBA can have a different full snapshot")
        changed.recoveryInfo?.baseline.content = syntheticVATContent(pin: 313)
        try assertTrue(DiscBrowserIdentity.browseEpochKey(driveID: revivalDriveID, media: changed) != recoveryEpoch)
        try assertEqual(DiscBrowserIdentity.discKey(driveID: revivalDriveID, media: changed), physical)
        var healthy = media
        healthy.recoveryInfo = nil
        healthy.latestSessionReadFailed = false
        healthy.usesUDFSessionReader = true
        healthy.usesRawSessionReader = true
        healthy.latestSessionLastRecordedLBA = 319
        healthy.formatAnalysis = OpticalFormatAnalysis(hasUDF: true, udfVersion: "2.01", hasUDFVAT: true)
        populateAppendEvidence(&healthy)
        try assertTrue(healthy.supportsLiveUDFAppend && DiscRecoveryPolicy(media: healthy).canAppendNormally)
        try assertTrue(!DiscRecoveryPolicy(media: healthy, canWriteDrive: false).canStageItems)
        try assertTrue(DiscBrowserIdentity.browseEpochKey(driveID: revivalDriveID, media: healthy) != recoveryEpoch)
        let snapshot = try JSONEncoder().encode(healthy)
        var dictionary = try JSONSerialization.jsonObject(with: snapshot) as! [String: Any]
        dictionary.removeValue(forKey: "deepProbeCompleted")
        let restored = try JSONDecoder().decode(MediaInfo.self, from: JSONSerialization.data(withJSONObject: dictionary))
        try assertTrue(!restored.deepProbeCompleted && restored.recoveryInfo == nil)
        try assertTrue(!restored.supportsLiveUDFAppend && !DiscRecoveryPolicy(media: restored).canAppendNormally)

        let staged = StagedItem(name: "Offline", isDirectory: true, sizeBytes: 0)
        do {
            try await BurnEngine.burnStagedItems(items: [staged], drive: makeRevivalDrive(restored), config: BurnConfiguration()) { _ in }
            throw AssertionFailure(description: "Ordinary ISO append admitted missing deep-probe proof")
        } catch BurnEngineError.burnFailed(let reason) {
            try assertTrue(reason.contains("深度探测"))
        }
        do {
            _ = try await BurnEngine.syncUDFLiveDisc(stagedItems: [staged], drive: makeRevivalDrive(restored),
                                                     config: BurnConfiguration()) { _ in }
            throw AssertionFailure(description: "Ordinary UDF append admitted missing deep-probe proof")
        } catch BurnEngineError.burnFailed(let reason) {
            try assertTrue(reason.contains("深度探测"))
        }
    }

    private static func testRevivalExtendedRegressions() async throws {
        let work = try revivalWorkDirectory()
        defer { try? FileManager.default.removeItem(at: work) }

        // Build a valid Session 1 UDF 2.01 + VAT image (0..319)
        let sampleFile = work.appendingPathComponent("hello.txt")
        try Data("revival regression payload\n".utf8).write(to: sampleFile)
        let udfURL = work.appendingPathComponent("session1.udf")
        let initRes = try UDFLiveSessionBuilder.buildInitialVATSession(
            volumeName: "REVIVAL_TEST",
            mediaCapacityBlocks: 4096,
            mutations: [.addOrReplaceFile(relativePath: "hello.txt", sourceURL: sampleFile)],
            outputURL: udfURL
        )
        let s1End = initRes.lastRecordedLBA
        guard let s1VAT = initRes.vatICBLBA else {
            throw AssertionFailure(description: "Initial UDF session missing VAT LBA")
        }
        let s1Bytes = try Data(contentsOf: udfURL)

        // 1. Astra P0-1: Recorded Session 1 + Missing Session 2 + Blank Track 3 (S3)
        // Must NEVER be treated as healthy; must record S2 `.inconclusiveMissing`, allow browsing S1,
        // and refuse BOTH ordinary append AND revival!
        let missingSessionTracks = [
            closedRevivalTrack(1, start: 0, end: s1End),
            blankRevivalTrack(3, nwa: 1280)
        ]
        var gapDisc = revivalMedia(tracks: missingSessionTracks, sessions: 2)
        gapDisc.trackCount = 3
        gapDisc.deepProbeCompleted = false
        let gapBackend = RevivalBlockReader(s1Bytes)
        let probedGap = HardwareScanner.probeRecordedMedia(gapDisc, backend: gapBackend, canWriteDrive: true, hasXorriso: true)
        try assertTrue(probedGap.latestSessionReadFailed, "Missing Session 2 hidden by blank Track 3 must fail healthy check")
        try assertTrue(probedGap.canBrowseFiles, "Historical Session 1 must remain browsable")
        let skippedList = probedGap.recoveryInfo?.skippedSessions ?? []
        let hasMissingS2 = skippedList.contains { $0.sessionNumber == 2 && $0.evidence == .inconclusiveMissing }
        try assertTrue(hasMissingS2, "Session 2 must be recorded as .inconclusiveMissing")
        guard case .readOnlyOnly = probedGap.recoveryInfo?.strategy else {
            throw AssertionFailure(description: "Missing Session 2 must lock revival to .readOnlyOnly, got \(String(describing: probedGap.recoveryInfo?.strategy))")
        }
        let gapPolicy = DiscRecoveryPolicy(media: probedGap, canWriteDrive: true)
        try assertTrue(!gapPolicy.canAppendNormally && !gapPolicy.canReviveInPlace && !gapPolicy.canEraseDisc)
        try assertTrue(StagingPlanner.computeMultiSessionOffsets(from: missingSessionTracks) == nil,
                       "Ordinary ISO multi-session planner must reject [S1 closed, S3 blank] gap")
        try assertTrue(StagingPlanner.resolveActiveUDFSessionGeometry(from: missingSessionTracks)?.nextWritableLBA == nil,
                       "Ordinary UDF geometry planner must not pair [S1 closed, S3 blank] across a missing session")

        // 2. Astra P0-2: ISO 9660 + UDF 2.01 VAT Bridge baseline + all-zero Session 2 + blank Track 3 -> MUST be S5 (.readOnlyOnly)
        var bridgeData = s1Bytes
        let totalBridgeSectors = 1280
        if bridgeData.count < totalBridgeSectors * 2048 {
            bridgeData.append(Data(count: totalBridgeSectors * 2048 - bridgeData.count))
        }
        // Shift UDF VRS to sectors 18..20 and place a valid ISO 9660 PVD at sector 16 + Volume Set Terminator at 17
        // so both ISO 9660 and UDF 2.01 + VAT are simultaneously valid in Session 1!
        var pvd = Data(count: 2048)
        pvd[0] = 1
        pvd.replaceSubrange(1..<6, with: Data("CD001".utf8))
        pvd[6] = 1
        let volBytes = Data("BRIDGE_ISO".utf8)
        pvd.replaceSubrange(40..<(40 + volBytes.count), with: volBytes)
        var vdt = Data(count: 2048)
        vdt[0] = 255
        vdt.replaceSubrange(1..<6, with: Data("CD001".utf8))
        vdt[6] = 1
        let bea = bridgeData.subdata(in: (16 * 2048)..<(17 * 2048))
        let nsr = bridgeData.subdata(in: (17 * 2048)..<(18 * 2048))
        let tea = bridgeData.subdata(in: (18 * 2048)..<(19 * 2048))
        bridgeData.replaceSubrange((16 * 2048)..<(17 * 2048), with: pvd)
        bridgeData.replaceSubrange((17 * 2048)..<(18 * 2048), with: vdt)
        bridgeData.replaceSubrange((18 * 2048)..<(19 * 2048), with: bea)
        bridgeData.replaceSubrange((19 * 2048)..<(20 * 2048), with: nsr)
        bridgeData.replaceSubrange((20 * 2048)..<(21 * 2048), with: tea)

        let bridgeTracks = [
            closedRevivalTrack(1, start: 0, end: s1End),
            closedRevivalTrack(2, start: 512, end: 975),
            blankRevivalTrack(3, nwa: 1280)
        ]
        var bridgeMedia = revivalMedia(tracks: bridgeTracks, sessions: 2)
        bridgeMedia.trackCount = 3
        bridgeMedia.deepProbeCompleted = false
        let probedBridge = HardwareScanner.probeRecordedMedia(
            bridgeMedia, backend: RevivalBlockReader(bridgeData), canWriteDrive: true, hasXorriso: true
        )
        try assertTrue(probedBridge.formatAnalysis?.hasISO9660 == true && probedBridge.formatAnalysis?.hasUDFVAT == true,
                       "Bridge fixture must detect BOTH ISO 9660 and UDF VAT")
        try assertTrue(probedBridge.canBrowseFiles, "Bridge disc must remain browsable in S5")
        try assertTrue(probedBridge.recoveryInfo != nil)
        guard case let .readOnlyOnly(bridgeReason) = probedBridge.recoveryInfo?.strategy else {
            throw AssertionFailure(description: "ISO+UDF Bridge disc must be locked to S5 .readOnlyOnly, got \(String(describing: probedBridge.recoveryInfo?.strategy))")
        }
        try assertTrue(bridgeReason.contains("Bridge") || bridgeReason.contains("混合"), bridgeReason)

        // 3. Astra P1-1 & Carbon P1-1: Offline regular-file `pinOfflineImageVAT` succeeds on valid VAT LBA,
        // rejects wrong LBA, and rejects non-regular device nodes (`/dev/null`).
        let pinned = try UDFSessionReader.pinOfflineImageVAT(
            fileURL: udfURL, sessionStartLBA: 0, lastRecordedLBA: s1End, pinnedVATLBA: s1VAT
        )
        try assertEqual(pinned.vatICBLBA, s1VAT)
        try assertTrue(!pinned.vatICBSectorSHA256.isEmpty && !pinned.vatPayloadSHA256.isEmpty)
        let deltaURL = work.appendingPathComponent("pinned-delta.bin")
        let appended = try UDFLiveSessionBuilder.buildIncrementalVATSession(
            previousDiscURL: udfURL,
            previousSessionStartLBA: 0,
            previousLastRecordedLBA: s1End,
            nextWritableLBA: s1End + 64,
            mutations: [],
            includeSessionHeader: true,
            pinnedVATLBA: pinned.vatICBLBA,
            expectedVATICBSectorSHA256: pinned.vatICBSectorSHA256,
            expectedVATPayloadSHA256: pinned.vatPayloadSHA256,
            allowRecoveryFromOlderSnapshot: true,
            outputURL: deltaURL
        )
        try assertTrue(appended.totalBlocks > 257 && appended.vatICBLBA != nil)
        do {
            _ = try UDFSessionReader.pinOfflineImageVAT(fileURL: udfURL, sessionStartLBA: 0, lastRecordedLBA: s1End, pinnedVATLBA: 0)
            throw AssertionFailure(description: "pinOfflineImageVAT accepted non-VAT sector 0")
        } catch BurnEngineError.burnFailed {}
        do {
            _ = try UDFSessionReader.pinOfflineImageVAT(fileURL: URL(fileURLWithPath: "/dev/null"), sessionStartLBA: 0, lastRecordedLBA: 10, pinnedVATLBA: 5)
            throw AssertionFailure(description: "pinOfflineImageVAT accepted character device /dev/null")
        } catch BurnEngineError.burnFailed {}

        // 4. Astra P1-2: S5 `.readOnlyOnly` erasable disc must block Erase in policy AND Core `BurnEngine.eraseDisc`.
        var erasableS5 = probedGap
        erasableS5.isErasable = true
        erasableS5.mediaType = "DVD-RW"
        let s5Drive = makeRevivalDrive(erasableS5)
        try assertTrue(!DiscRecoveryPolicy(drive: s5Drive).canEraseDisc, "S5 read-only recovery must disable Erase")
        do {
            try await BurnEngine.eraseDisc(drive: s5Drive, complete: false) { _ in }
            throw AssertionFailure(description: "BurnEngine.eraseDisc admitted S5 read-only recovery disc")
        } catch BurnEngineError.burnFailed(let reason) {
            try assertTrue(reason.contains("禁止擦除"), reason)
        }

        // 5. Astra P1-3: PerDriveProbeTracker discards stale in-flight probe & schedules follow-up bypassCache rescan.
        var tracker = PerDriveProbeTracker()
        guard let t1 = tracker.requestProbe(driveID: "drive-A", bypassCache: false) else {
            throw AssertionFailure(description: "Initial probe ticket must be issued")
        }
        try assertTrue(tracker.isInFlight(driveID: "drive-A"))
        try assertTrue(tracker.requestProbe(driveID: "drive-A", bypassCache: true) == nil,
                       "Force rescan while probe in-flight must queue rather than spawn duplicate concurrent probe")
        let done1 = tracker.completeProbe(t1)
        try assertTrue(!done1.shouldApplyResult, "Stale probe result superseded by bypassCache rescan must be discarded")
        try assertTrue(done1.needsFollowUpBypassRescan, "Completion of stale probe must trigger follow-up bypassCache rescan")
        guard let t2 = tracker.requestProbe(driveID: "drive-A", bypassCache: true) else {
            throw AssertionFailure(description: "Follow-up bypassCache probe must launch immediately")
        }
        try assertTrue(t2.bypassCache && t2.generation > t1.generation)
        let done2 = tracker.completeProbe(t2)
        try assertTrue(done2.shouldApplyResult && !done2.needsFollowUpBypassRescan)

        // 6. Astra P1-4: DiscBrowserIdentity.shouldResetBrowserState freezes browser/deletes during force refresh,
        // preserves on same confirmed VAT baseline, and resets on changed baseline or swapped disc.
        try assertTrue(!DiscBrowserIdentity.shouldResetBrowserState(
            previousDiscKey: "d|100|2|3|784", newDiscKey: "d|100|2|3|784",
            previousEpochKey: "d|100|2|3|784|udf|0|319|319|h1|p1",
            newEpochKey: "d|100|2|3|784|unavailable",
            deepProbeCompleted: false
        ), "Phase 1 transient unavailable epoch on same disc must freeze pendingUDFDeletes")
        try assertTrue(!DiscBrowserIdentity.shouldResetBrowserState(
            previousDiscKey: "d|100|2|3|784", newDiscKey: "d|100|2|3|784",
            previousEpochKey: "d|100|2|3|784|udf|0|319|319|h1|p1",
            newEpochKey: "d|100|2|3|784|udf|0|319|319|h1|p1",
            deepProbeCompleted: true
        ), "Phase 2 confirming identical VAT baseline must preserve pendingUDFDeletes")
        try assertTrue(DiscBrowserIdentity.shouldResetBrowserState(
            previousDiscKey: "d|100|2|3|784", newDiscKey: "d|100|2|3|784",
            previousEpochKey: "d|100|2|3|784|udf|0|319|319|h1|p1",
            newEpochKey: "d|100|2|3|784|udf|0|319|315|h2|p2",
            deepProbeCompleted: true
        ), "Phase 2 discovering different VAT baseline must clear pendingUDFDeletes")
        try assertTrue(DiscBrowserIdentity.shouldResetBrowserState(
            previousDiscKey: "d|100|2|3|784", newDiscKey: "d|101|2|3|784",
            previousEpochKey: "d|100|2|3|784|udf|0|319|319|h1|p1",
            newEpochKey: "d|101|2|3|784|unavailable",
            deepProbeCompleted: false
        ), "Swapped physical disc must reset immediately even before deep probe finishes")

        // 7. Additional revival gap regressions:
        // (a) Contiguous track numbers (1, 2, 3) with missing intermediate session (S1, S3, blank S4):
        //     must NOT return healthy, must reject BOTH ordinary UDF & ISO planners, and Priority-1 open packet gaps.
        let s3DeltaURL = work.appendingPathComponent("s3-delta.bin")
        let s3Delta = try UDFLiveSessionBuilder.buildIncrementalVATSessionFromOfflinePinnedVAT(
            previousDiscURL: udfURL, previousSessionStartLBA: 0, previousLastRecordedLBA: s1End,
            nextWritableLBA: 512, mutations: [], includeSessionHeader: true,
            pinnedVATLBA: s1VAT, outputURL: s3DeltaURL
        )
        var s3Image = s1Bytes
        if s3Image.count < 512 * 2048 { s3Image.append(Data(count: 512 * 2048 - s3Image.count)) }
        s3Image.append(try Data(contentsOf: s3DeltaURL))
        let skippedMidTracks = [
            TrackInfo(sessionNumber: 1, trackNumber: 1, startLBA: 0, trackSizeBlocks: s1End + 1,
                      lastRecordedAddress: s1End, damageKnown: true),
            TrackInfo(sessionNumber: 3, trackNumber: 2, startLBA: 512, trackSizeBlocks: s3Delta.totalBlocks,
                      lastRecordedAddress: s3Delta.lastRecordedLBA, damageKnown: true),
            TrackInfo(sessionNumber: 4, trackNumber: 3, startLBA: 1280, trackSizeBlocks: 30_000,
                      nextWritableAddress: 1280, isOpen: true, isBlankTrack: true, damageKnown: true, blankKnown: true)
        ]
        var midGapMedia = revivalMedia(tracks: skippedMidTracks, sessions: 2)
        midGapMedia.trackCount = 3
        midGapMedia.deepProbeCompleted = false
        let probedMidGap = HardwareScanner.probeRecordedMedia(
            midGapMedia, backend: RevivalBlockReader(s3Image), canWriteDrive: true, hasXorriso: true
        )
        try assertTrue(probedMidGap.latestSessionReadFailed,
                       "Contiguous tracks 1..3 with missing Session 2 (S1, S3, blank S4) must NOT return healthy")
        try assertTrue(StagingPlanner.resolveActiveUDFSessionGeometry(from: skippedMidTracks)?.nextWritableLBA == nil,
                       "UDF Priority-2 geometry must reject missing intermediate session S2")
        try assertTrue(StagingPlanner.computeMultiSessionOffsets(from: skippedMidTracks) == nil,
                       "ISO multi-session offsets must reject missing intermediate session S2")
        // Priority-1 open packet with gap or trailing damaged track must return nil
        let openWithGap = [
            closedRevivalTrack(1, start: 0, end: s1End),
            TrackInfo(sessionNumber: 3, trackNumber: 3, startLBA: 512, trackSizeBlocks: 1000,
                      nextWritableAddress: 600, lastRecordedAddress: 599, isOpen: true, damageKnown: true, blankKnown: true)
        ]
        try assertTrue(StagingPlanner.resolveActiveUDFSessionGeometry(from: openWithGap) == nil,
                       "UDF Priority-1 open packet must reject missing Session 2 / Track 2")
        let openWithTrailingDamaged = [
            TrackInfo(sessionNumber: 1, trackNumber: 1, startLBA: 0, trackSizeBlocks: 1000,
                      nextWritableAddress: 400, lastRecordedAddress: 399, isOpen: true, damageKnown: true, blankKnown: true),
            TrackInfo(sessionNumber: 2, trackNumber: 2, startLBA: 1280, trackSizeBlocks: 400,
                      isOpen: false, isDamaged: true, damageKnown: true, blankKnown: true)
        ]
        try assertTrue(StagingPlanner.resolveActiveUDFSessionGeometry(from: openWithTrailingDamaged) == nil,
                       "UDF Priority-1 open packet must reject trailing damaged track")

        // (b) Non-blank disc before deepProbeCompleted must block BOTH Erase AND Format, and S5 must block Format!
        var unprobedRW = MediaInfo(
            state: .present, mediaType: "DVD-RW", mediaClass: .dvd,
            isBlank: false, isAppendable: true, isOverwritable: false, isErasable: true,
            blocksUsed: 500, blocksFree: 2000, sessionCount: 1, trackCount: 1,
            bsdName: "offline", registryEntryID: revivalInstanceID, deepProbeCompleted: false
        )
        let unprobedDrive = makeRevivalDrive(unprobedRW)
        try assertTrue(!DiscRecoveryPolicy(drive: unprobedDrive).canEraseDisc,
                       "Non-blank disc with deepProbeCompleted == false must block Erase")
        do {
            try await BurnEngine.eraseDisc(drive: unprobedDrive, complete: false) { _ in }
            throw AssertionFailure(description: "BurnEngine.eraseDisc admitted unprobed non-blank RW disc")
        } catch BurnEngineError.burnFailed {}
        do {
            _ = try await BurnEngine.formatRewritableAsLiveUDF(drive: unprobedDrive, volumeName: "TEST") { _ in }
            throw AssertionFailure(description: "BurnEngine.formatRewritableAsLiveUDF admitted unprobed non-blank RW disc")
        } catch BurnEngineError.burnFailed {}
        do {
            _ = try await BurnEngine.formatRewritableAsLiveUDF(drive: s5Drive, volumeName: "TEST") { _ in }
            throw AssertionFailure(description: "BurnEngine.formatRewritableAsLiveUDF admitted S5 read-only recovery RW disc")
        } catch BurnEngineError.burnFailed {}
        // Blank RW disc (even if deepProbeCompleted is false) remains erasable/formattable in policy
        unprobedRW.isBlank = true
        try assertTrue(DiscRecoveryPolicy(media: unprobedRW, canWriteDrive: true).canEraseDisc,
                       "Blank RW disc must still satisfy erase policy")

        // (c) Dual-drive interleaved probe queue: Drive A follow-up rescan must NEVER invalidate Drive B!
        var dualTracker = PerDriveProbeTracker()
        guard let a1 = dualTracker.requestProbe(driveID: "drive-A", bypassCache: false),
              let b1 = dualTracker.requestProbe(driveID: "drive-B", bypassCache: false) else {
            throw AssertionFailure(description: "Both drives must start initial probes concurrently")
        }
        // Global force refresh queues pending bypass on both drives
        try assertTrue(dualTracker.requestProbe(driveID: "drive-A", bypassCache: true) == nil)
        try assertTrue(dualTracker.requestProbe(driveID: "drive-B", bypassCache: true) == nil)
        // Drive A completes stale a1 -> launches ONLY Drive A's a2 (never touching Drive B!)
        let a1Done = dualTracker.completeProbe(a1)
        try assertTrue(!a1Done.shouldApplyResult && a1Done.needsFollowUpBypassRescan)
        guard let a2 = dualTracker.requestProbe(driveID: "drive-A", bypassCache: true) else {
            throw AssertionFailure(description: "Drive A follow-up bypass probe must start")
        }
        // Drive B completes stale b1 -> launches ONLY Drive B's b2 (never touching Drive A's a2!)
        let b1Done = dualTracker.completeProbe(b1)
        try assertTrue(!b1Done.shouldApplyResult && b1Done.needsFollowUpBypassRescan)
        guard let b2 = dualTracker.requestProbe(driveID: "drive-B", bypassCache: true) else {
            throw AssertionFailure(description: "Drive B follow-up bypass probe must start")
        }
        // Both a2 and b2 finish cleanly and BOTH commit their results (zero livelock!)
        let a2Done = dualTracker.completeProbe(a2)
        let b2Done = dualTracker.completeProbe(b2)
        try assertTrue(a2Done.shouldApplyResult && !a2Done.needsFollowUpBypassRescan, "Drive A must commit cleanly")
        try assertTrue(b2Done.shouldApplyResult && !b2Done.needsFollowUpBypassRescan, "Drive B must commit cleanly")

        // (d) Single-fd TOCTOU-free offline pinned builder rejects `/dev/null` via opened fd fstat
        do {
            _ = try UDFLiveSessionBuilder.buildIncrementalVATSessionFromOfflinePinnedVAT(
                previousDiscURL: URL(fileURLWithPath: "/dev/null"), previousSessionStartLBA: 0,
                previousLastRecordedLBA: 10, nextWritableLBA: 64, mutations: [],
                pinnedVATLBA: 5, outputURL: work.appendingPathComponent("never.bin")
            )
            throw AssertionFailure(description: "Single-fd offline pinned builder accepted /dev/null")
        } catch BurnEngineError.burnFailed {}

        // (e) Real DVD+R closed tracks legitimately report `LRA_V=0` (`lastRecordedAddress == nil`) with `blankKnown=true, isBlankTrack=false`:
        // must recover Session 1 & unlock S1 with 0 Gap reads, while failing safe to `.readIOError` if closed track tail is unreadable!
        var dvdrDisc = s1Bytes
        if dvdrDisc.count < 1280 * 2048 { dvdrDisc.append(Data(count: 1280 * 2048 - dvdrDisc.count)) }
        for (off, id) in ["BEA01", "NSR03", "TEA01"].enumerated() {
            patchRevivalSectors(&dvdrDisc, at: UInt64(512 + 16 + off), with: UDFSpec.buildVRSSector(identifier: id))
        }
        let realStyleTracks = [
            TrackInfo(sessionNumber: 1, trackNumber: 1, startLBA: 0, trackSizeBlocks: s1End + 1,
                      nextWritableAddress: nil, lastRecordedAddress: nil, isOpen: false, isDamaged: false,
                      isBlankTrack: false, damageKnown: true, blankKnown: true),
            TrackInfo(sessionNumber: 2, trackNumber: 2, startLBA: 512, trackSizeBlocks: 464,
                      nextWritableAddress: nil, lastRecordedAddress: nil, isOpen: false, isDamaged: false,
                      isBlankTrack: false, damageKnown: true, blankKnown: true),
            blankRevivalTrack(3, nwa: 1280)
        ]
        var realStyleMedia = revivalMedia(tracks: realStyleTracks, sessions: 2)
        realStyleMedia.trackCount = 2
        realStyleMedia.deepProbeCompleted = false
        let gapCheckedReader = RevivalBlockReader(dvdrDisc, missingRanges: [(s1End + 1)...511, 976...1279])
        let probedRealStyle = HardwareScanner.probeRecordedMedia(
            realStyleMedia, backend: gapCheckedReader, canWriteDrive: true, hasXorriso: false
        )
        let realStyleRecovery = try requireRecovery(probedRealStyle, "DVD+R closed tracks with LRA_V=0")
        try assertEqual(realStyleRecovery.strategy, .appendNewUDFVATSession(targetTrackNumber: 3, nextWritableLBA: 1280))
        try assertEqual(realStyleRecovery.skippedSessions.map(\.evidence), [.emptyOrCorruptVerified])
        try assertTrue(!gapCheckedReader.reads.contains { $0.overlaps((s1End + 1)...511) || $0.overlaps(976...1279) },
                       "Zero Gap reads on LRA_V=0 closed DVD+R tracks")

        // Same LRA_V=0 closed Track 2 but with an unreadable sector inside 512...975 must fail safe to .readIOError -> .readOnlyOnly!
        let unreadableTailReader = RevivalBlockReader(dvdrDisc, missingRanges: [(s1End + 1)...511, 900...975, 976...1279])
        let probedUnreadableTail = HardwareScanner.probeRecordedMedia(
            realStyleMedia, backend: unreadableTailReader, canWriteDrive: true, hasXorriso: false
        )
        let tailRecovery = try requireRecovery(probedUnreadableTail, "LRA_V=0 closed track with unreadable tail")
        try assertEqual(tailRecovery.skippedSessions.map(\.evidence), [.readIOError])
        try requireReadOnly(tailRecovery.strategy, "Unreadable tail in LRA_V=0 closed track must remain read-only")

        // (f) Paired `(valid)` vs `(not valid)` LRA=0 on startLBA=0, trackSize=1000 closed track:
        // explicit `0 (valid)` MUST NOT expand to 0...999 (0 reads allowed), whereas `0 (not valid)` -> nil allows 0...999!
        let suspiciousValidTrack = TrackInfo(
            sessionNumber: 1, trackNumber: 1, startLBA: 0, trackSizeBlocks: 1000,
            nextWritableAddress: nil, lastRecordedAddress: 0, isOpen: false, isDamaged: false,
            isBlankTrack: false, damageKnown: true, blankKnown: true
        )
        let normalNotValidTrack = TrackInfo(
            sessionNumber: 1, trackNumber: 1, startLBA: 0, trackSizeBlocks: 1000,
            nextWritableAddress: nil, lastRecordedAddress: nil, isOpen: false, isDamaged: false,
            isBlankTrack: false, damageKnown: true, blankKnown: true
        )
        try assertTrue(HardwareScanner.recordedRanges(from: [suspiciousValidTrack], through: 999, allowInferredEnd: true).isEmpty,
                       "Explicit suspicious LRA=0 (valid) must NOT expand to 0...999")
        try assertEqual(HardwareScanner.recordedRanges(from: [normalNotValidTrack], through: 999, allowInferredEnd: false),
                        [0...999], "Explicit LRA_V=0 (not valid) on closed non-blank track maps to 0...999")
        var suspiciousMedia = revivalMedia(tracks: [suspiciousValidTrack], sessions: 1)
        suspiciousMedia.trackCount = 1
        let suspiciousReader = RevivalBlockReader(dvdrDisc)
        let probedSuspicious = HardwareScanner.probeRecordedMedia(
            suspiciousMedia, backend: suspiciousReader, canWriteDrive: true, hasXorriso: false
        )
        try assertTrue(probedSuspicious.latestSessionReadFailed && suspiciousReader.reads.isEmpty,
                       "Suspicious explicit LRA=0 (valid) must fail read and perform 0 reads")

        // (g) Multi-session UDF baseline (start > 0) where Session 1 PVD sector (LBA 16) hits I/O error:
        // cannot rule out ISO+UDF Bridge -> must preserve browsing of Session 2 UDF yet lock revival to .readOnlyOnly!
        var multiSessImage = s3Image
        let s3End = s3Delta.lastRecordedLBA
        if multiSessImage.count < 1600 * 2048 { multiSessImage.append(Data(count: 1600 * 2048 - multiSessImage.count)) }
        let s3DamagedStart: UInt64 = 1024
        let s3DamagedEnd: UInt64 = 1200
        for (off, id) in ["BEA01", "NSR03", "TEA01"].enumerated() {
            patchRevivalSectors(&multiSessImage, at: s3DamagedStart + 16 + UInt64(off), with: UDFSpec.buildVRSSector(identifier: id))
        }
        let multiSessTracks = [
            closedRevivalTrack(1, start: 0, end: s1End),
            closedRevivalTrack(2, start: 512, end: s3End),
            closedRevivalTrack(3, start: s3DamagedStart, end: s3DamagedEnd),
            blankRevivalTrack(4, nwa: 1600)
        ]
        var multiSessMedia = revivalMedia(tracks: multiSessTracks, sessions: 3)
        multiSessMedia.trackCount = 3
        multiSessMedia.deepProbeCompleted = false
        let s1PVDFailingReader = RevivalBlockReader(multiSessImage, missingRanges: [16...16])
        let probedUnverifiedBridge = HardwareScanner.probeRecordedMedia(
            multiSessMedia, backend: s1PVDFailingReader, canWriteDrive: true, hasXorriso: false
        )
        let bridgeCheckRecovery = try requireRecovery(probedUnverifiedBridge, "Multi-session UDF with unreadable S1 PVD")
        try assertEqual(bridgeCheckRecovery.baseline.recoveredSessionNumber, 2)
        try requireReadOnly(bridgeCheckRecovery.strategy, "Unreadable S1 PVD must block revival when Bridge cannot be ruled out")

        // Paired LBA 32 test: Boot Records in LBA 16...31 + ISO PVD at LBA 32 + VDT at LBA 33 + UDF VRS at 34...36.
        // Readable LBA 32 detects ISO+UDF Bridge -> .readOnlyOnly; single-sector read error at LBA 32 still preserves
        // Session 2 UDF browsing and locks strategy to .readOnlyOnly via descriptorScanIncomplete!
        var lba32BridgeImage = multiSessImage
        var bootRec = Data(count: 2048)
        bootRec[0] = 0
        bootRec.replaceSubrange(1..<6, with: Data("CD001".utf8))
        bootRec[6] = 1
        for lba in 16...31 {
            patchRevivalSectors(&lba32BridgeImage, at: UInt64(lba), with: bootRec)
        }
        patchRevivalSectors(&lba32BridgeImage, at: 32, with: pvd)
        patchRevivalSectors(&lba32BridgeImage, at: 33, with: vdt)
        patchRevivalSectors(&lba32BridgeImage, at: 34, with: bea)
        patchRevivalSectors(&lba32BridgeImage, at: 35, with: nsr)
        patchRevivalSectors(&lba32BridgeImage, at: 36, with: tea)

        let probedLBA32Readable = HardwareScanner.probeRecordedMedia(
            multiSessMedia, backend: RevivalBlockReader(lba32BridgeImage), canWriteDrive: true, hasXorriso: false
        )
        try assertTrue(probedLBA32Readable.formatAnalysis?.hasISO9660 == true && probedLBA32Readable.formatAnalysis?.hasUDFVAT == true,
                       "Readable LBA 32 PVD after 16 boot records must detect ISO+UDF Bridge")
        try requireReadOnly(try requireRecovery(probedLBA32Readable).strategy,
                            "Readable LBA 32 Bridge must lock to .readOnlyOnly")

        let probedLBA32Error = HardwareScanner.probeRecordedMedia(
            multiSessMedia, backend: RevivalBlockReader(lba32BridgeImage, missingRanges: [32...32]),
            canWriteDrive: true, hasXorriso: false
        )
        let lba32ErrorRecovery = try requireRecovery(probedLBA32Error, "Single-sector read error at LBA 32")
        try assertEqual(lba32ErrorRecovery.baseline.recoveredSessionNumber, 2)
        try requireReadOnly(lba32ErrorRecovery.strategy,
                            "Descriptor scan read failure at LBA 32 must lock to .readOnlyOnly")

        // Paired LBA 79 boundary test: 63 Boot Records (16...78) + Type 255 terminator at LBA 79 -> scan complete!
        // Whereas 64 Boot Records (16...79) with no terminator -> scan incomplete!
        var lba79Term = Data(count: 85 * 2048)
        for lba in 16...78 { patchRevivalSectors(&lba79Term, at: UInt64(lba), with: bootRec) }
        patchRevivalSectors(&lba79Term, at: 79, with: vdt)
        let r79Term = OpticalFormatInspector.inspectWithDescriptorStatus(
            totalSize: UInt64(lba79Term.count), sessionStartLBA: 0, maxReadableLBA: 84, allowSession1Anchor: false,
            readSector: { lba, count in
                let start = Int(lba) * 2048
                let end = start + count * 2048
                return end <= lba79Term.count ? lba79Term.subdata(in: start..<end) : nil
            }
        )
        try assertTrue(!r79Term.descriptorScanIncomplete && !r79Term.analysis.hasISO9660,
                       "ISO Type 255 terminator at LBA 79 completes descriptor scan cleanly")

        var lba79Boot = lba79Term
        patchRevivalSectors(&lba79Boot, at: 79, with: bootRec)
        let r79Boot = OpticalFormatInspector.inspectWithDescriptorStatus(
            totalSize: UInt64(lba79Boot.count), sessionStartLBA: 0, maxReadableLBA: 84, allowSession1Anchor: false,
            readSector: { lba, count in
                let start = Int(lba) * 2048
                let end = start + count * 2048
                return end <= lba79Boot.count ? lba79Boot.subdata(in: start..<end) : nil
            }
        )
        try assertTrue(r79Boot.descriptorScanIncomplete,
                       "64 Boot Records through LBA 79 with no terminator must report descriptorScanIncomplete")

        // (h) Per-drive probe cache invalidation isolates Drive A from Drive B
        let driveA = DriveInfo(id: "cache-drive-A", name: "Drive A", capabilities: DriveCapabilities(canWrite: true), media: probedRealStyle)
        let driveB = DriveInfo(id: "cache-drive-B", name: "Drive B", capabilities: DriveCapabilities(canWrite: true), media: probedRealStyle)
        HardwareScanner.seedProbeCacheForTesting(drive: driveA, hasXorriso: true)
        HardwareScanner.seedProbeCacheForTesting(drive: driveB, hasXorriso: true)
        try assertTrue(HardwareScanner.hasCachedProbeForTesting(drive: driveA, hasXorriso: true))
        try assertTrue(HardwareScanner.hasCachedProbeForTesting(drive: driveB, hasXorriso: true))
        HardwareScanner.invalidateProbeCache(forDriveID: "cache-drive-A")
        try assertTrue(!HardwareScanner.hasCachedProbeForTesting(drive: driveA, hasXorriso: true), "Drive A cache must be invalidated")
        try assertTrue(HardwareScanner.hasCachedProbeForTesting(drive: driveB, hasXorriso: true), "Drive B cache must remain intact")
        HardwareScanner.invalidateProbeCache(forDriveID: "cache-drive-B")
    }
}
