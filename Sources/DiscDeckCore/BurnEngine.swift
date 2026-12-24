import Darwin
import DiscRecording
import Foundation

public struct LocalizedUserError: LocalizedError, Sendable, Equatable {
    public let title: String
    public let message: String
    public let technicalDetail: String?

    public init(title: String, message: String, technicalDetail: String? = nil) {
        self.title = title
        self.message = message
        self.technicalDetail = technicalDetail
    }

    public var errorDescription: String? { message }
}

public struct UserFacingErrorInfo: Sendable, Equatable {
    public let title: String
    public let message: String
    public let technicalDetail: String?

    public init(title: String, message: String, technicalDetail: String? = nil) {
        self.title = title
        self.message = message
        self.technicalDetail = technicalDetail
    }
}

/// Result of a Live UDF (`syncUDFLiveDisc` / `formatRewritableAsLiveUDF`) write operation,
/// distinguishing write completion from post-write Finder remount success.
public struct LiveUDFWriteOutcome: Sendable, Equatable {
    public let remountAttempted: Bool
    public let remountSucceeded: Bool

    /// nil when no automatic ejection was attempted.
    public let ejectSucceeded: Bool?

    public init(remountAttempted: Bool = false, remountSucceeded: Bool = true, ejectSucceeded: Bool? = nil) {
        self.ejectSucceeded = ejectSucceeded
        self.remountAttempted = remountAttempted
        self.remountSucceeded = remountSucceeded
    }
}

package struct RewritableMediaPreLockFingerprint: Sendable {
    package let expectedMediaType: String
    package let expectedIsBlank: Bool
    package let expectedSampleSectors: [UInt32: Data]

    // macOS exposes an erased, preformatted DVD+RW as blank even though MMC
    // still lists one closed track. Bind that exception to the original medium.
    let erasedDVDPlusRWBlocks: UInt32?

    package static func erasedBlocks(for media: MediaInfo) -> UInt32? {
        guard media.mediaType == "DVD+RW", media.isBlank, media.isErasable, media.isOverwritable,
              (media.registryEntryID ?? 0) != 0, media.bsdName != nil,
              media.sessionCount == 0, media.trackCount == 0, media.blocksUsed == 0,
              media.blocksFree == media.blocksOverwritable, media.blocksFree >= 2048 else { return nil }
        return UInt32(exactly: media.blocksFree)
    }

    static func sampleLBAs(erasedBlocks: UInt32?) -> [UInt32] {
        guard let blocks = erasedBlocks, blocks >= 2048 else { return [0, 16, 256, 272] }
        return [0, 16, 32, 256, 272, blocks - 257, blocks - 1]
    }

    var hasErasedDVDPlusRWEvidence: Bool {
        guard expectedIsBlank, expectedMediaType == "DVD+RW",
              let blocks = erasedDVDPlusRWBlocks, blocks >= 2048 else { return false }
        return Self.sampleLBAs(erasedBlocks: blocks).allSatisfy { lba in
            guard let data = expectedSampleSectors[lba], data.count == UDFSpec.sectorSize else { return false }
            if data.allSatisfy({ $0 == 0 }) { return true }
            // A quick erase can clear both anchors but leave the old sparing table.
            // Its exact bytes must still match under lock, including before WRITE(10).
            return lba == 272 && UDFSpec.sparingTableEntryCount(data, at: lba) != nil
        }
    }

    package var hasRequiredEvidence: Bool {
        expectedIsBlank || expectedSampleSectors.values.contains {
            $0.count == UDFSpec.sectorSize && $0.contains(where: { $0 != 0 })
        }
    }

    package init(expectedMediaType: String, expectedIsBlank: Bool, expectedSampleSectors: [UInt32: Data],
                 erasedDVDPlusRWBlocks: UInt32? = nil) {
        self.erasedDVDPlusRWBlocks = erasedDVDPlusRWBlocks
        self.expectedMediaType = expectedMediaType
        self.expectedIsBlank = expectedIsBlank
        self.expectedSampleSectors = expectedSampleSectors
    }
}

public enum BurnEngineError: LocalizedError, Sendable {
    case driveNotFound(String)
    case driveBusy(String)
    case driveDisconnected
    case unconfirmedWrite(written: Bool, detail: String)
    case driveReadOnly
    case emptyStagingList
    case xorrisoRequiredForMergedAppend
    case multiSessionOffsetsUnavailable
    case singleFileExceedsISO9660Limit(String)
    case imageExceedsDiscCapacity(imageBytes: UInt64, discFreeBytes: UInt64)
    case testWriteNotSupported
    case missingMediaDevice
    case mediaChanged(technicalDetail: String?)
    case cannotIdentifyMedia
    case sourceUnavailable(String)
    case sourceChanged(String)
    case invalidStagedName(String)
    case operationTimedOut(String)
    case burnAbortPendingFirmware
    case mountedOperationPending
    case recordingStatusLost
    case commandFailed(String)
    case burnFailed(String)
    case eraseFailed(String)
    case cancelled

    public static var mediaChanged: Self { .mediaChanged(technicalDetail: nil) }

    public var errorDescription: String? {
        presentableInfo.message
    }

    public var presentableInfo: UserFacingErrorInfo {
        switch self {
        case .driveNotFound(let id):
            return UserFacingErrorInfo(
                title: L10n.tr("error.drive_not_found.title"),
                message: L10n.tr("error.drive_not_found.msg"),
                technicalDetail: "Drive ID: \(id)"
            )
        case .driveBusy(let activeLabel):
            return UserFacingErrorInfo(
                title: L10n.tr("error.drive_busy.title"),
                message: L10n.fmt("error.drive_busy.msg_format", activeLabel)
            )
        case let .unconfirmedWrite(written, detail):
            return UserFacingErrorInfo(
                title: written ? L10n.tr("error.unconfirmed.title_written") : L10n.tr("error.unconfirmed.title_unknown"),
                message: L10n.tr("error.unconfirmed.msg"),
                technicalDetail: detail)
        case .driveDisconnected:
            return UserFacingErrorInfo(
                title: L10n.tr("error.disconnected.title"),
                message: L10n.tr("error.disconnected.msg")
            )
        case .driveReadOnly:
            return UserFacingErrorInfo(
                title: L10n.tr("error.readonly_drive.title"),
                message: L10n.tr("error.readonly_drive.msg")
            )
        case .emptyStagingList:
            return UserFacingErrorInfo(
                title: L10n.tr("error.empty_selection.title"),
                message: L10n.tr("error.empty_selection.msg")
            )
        case .xorrisoRequiredForMergedAppend:
            return UserFacingErrorInfo(
                title: L10n.tr("error.missing_xorriso.title"),
                message: L10n.tr("error.missing_xorriso.msg"),
                technicalDetail: "Missing xorriso binary in Contents/Helpers/xorriso and Homebrew paths."
            )
        case .multiSessionOffsetsUnavailable:
            return UserFacingErrorInfo(
                title: L10n.tr("error.offsets_unavailable.title"),
                message: L10n.tr("error.offsets_unavailable.msg"),
                technicalDetail: "drutil trackinfo did not report valid previousStart/nextWritable LBA offsets."
            )
        case .singleFileExceedsISO9660Limit(let name):
            return UserFacingErrorInfo(
                title: L10n.tr("error.oversized_iso.title"),
                message: L10n.fmt("error.oversized_iso.msg_format", name)
            )
        case .imageExceedsDiscCapacity(let imageBytes, let discFreeBytes):
            return UserFacingErrorInfo(
                title: L10n.tr("error.image_exceeds.title"),
                message: L10n.fmt("error.image_exceeds.msg_format", ByteFormatting.string(from: imageBytes), ByteFormatting.string(from: discFreeBytes))
            )
        case .testWriteNotSupported:
            return UserFacingErrorInfo(
                title: L10n.tr("error.test_unsupported.title"),
                message: L10n.tr("error.test_unsupported.msg")
            )
        case .missingMediaDevice:
            return UserFacingErrorInfo(
                title: L10n.tr("error.missing_media.title"),
                message: L10n.tr("error.missing_media.msg")
            )
        case let .mediaChanged(detail):
            return UserFacingErrorInfo(
                title: detail == nil ? L10n.tr("error.media_changed.title_swapped") : L10n.tr("error.media_changed.title_state"),
                message: detail == nil
                    ? L10n.tr("error.media_changed.msg_swapped")
                    : L10n.tr("error.media_changed.msg_state"),
                technicalDetail: detail ?? "Media identity or pre-write verification failed."
            )
        case .cannotIdentifyMedia:
            return UserFacingErrorInfo(
                title: L10n.tr("error.cannot_identify.title"),
                message: L10n.tr("error.cannot_identify.msg")
            )
        case .sourceChanged(let name):
            return UserFacingErrorInfo(
                title: L10n.tr("error.source_changed.title"),
                message: L10n.fmt("error.source_changed.msg_format", name)
            )
        case .sourceUnavailable(let path):
            let name = URL(fileURLWithPath: path).lastPathComponent
            return UserFacingErrorInfo(
                title: L10n.tr("error.source_unavailable.title"),
                message: L10n.fmt("error.source_unavailable.msg_format", name),
                technicalDetail: path
            )
        case .invalidStagedName(let name):
            return UserFacingErrorInfo(
                title: L10n.tr("error.invalid_name.title"),
                message: L10n.fmt("error.invalid_name.msg_format", name)
            )
        case .operationTimedOut(let detail):
            return UserFacingErrorInfo(
                title: L10n.tr("error.timeout.title"),
                message: L10n.tr("error.timeout.msg"),
                technicalDetail: detail
            )
        case .recordingStatusLost:
            return UserFacingErrorInfo(
                title: L10n.tr("error.status_lost.title"),
                message: L10n.tr("error.status_lost.msg")
            )
        case .burnAbortPendingFirmware:
            return UserFacingErrorInfo(
                title: L10n.tr("error.abort_pending.title"),
                message: L10n.tr("error.abort_pending.msg")
            )
        case .mountedOperationPending:
            return UserFacingErrorInfo(
                title: L10n.tr("error.mounted_pending.title"),
                message: L10n.tr("error.mounted_pending.msg")
            )
        case .commandFailed(let detail):
            return UserFacingErrorInfo(
                title: L10n.tr("error.command_failed.title"),
                message: Self.friendlySummary(forRawDetail: detail, fallback: L10n.tr("error.command_failed.fallback")),
                technicalDetail: detail
            )
        case .burnFailed(let detail):
            return UserFacingErrorInfo(
                title: L10n.tr("error.burn_failed.title"),
                message: Self.friendlySummary(forRawDetail: detail, fallback: L10n.tr("error.burn_failed.fallback")),
                technicalDetail: detail
            )
        case .eraseFailed(let detail):
            return UserFacingErrorInfo(
                title: L10n.tr("error.erase_failed.title"),
                message: Self.friendlySummary(forRawDetail: detail, fallback: L10n.tr("error.erase_failed.fallback")),
                technicalDetail: detail
            )
        case .cancelled:
            return UserFacingErrorInfo(
                title: L10n.tr("error.cancelled.title"),
                message: L10n.tr("error.cancelled.msg")
            )
        }
    }

    public static func presentable(from error: Error) -> UserFacingErrorInfo {
        if let engineError = error as? BurnEngineError {
            return engineError.presentableInfo
        }
        if let userError = error as? LocalizedUserError {
            return UserFacingErrorInfo(
                title: userError.title,
                message: userError.message,
                technicalDetail: userError.technicalDetail
            )
        }
        return UserFacingErrorInfo(
            title: L10n.tr("error.generic.title"),
            message: error.localizedDescription,
            technicalDetail: String(describing: error)
        )
    }

    private static func friendlySummary(forRawDetail detail: String, fallback: String) -> String {
        let lower = detail.lowercased()
        if lower.contains("may not be overwritten") || detail.contains("Windows 文件名冲突") {
            return L10n.tr("error.friendly.name_conflict")
        }
        if detail.contains("合并目录缺少历史文件") {
            return L10n.tr("error.friendly.missing_history")
        }
        if detail.contains("超过盘片剩余空间") || detail.contains("超过光盘可用容量")
            || detail.contains("超过当前空白光盘可用容量") || detail.contains("超过光盘剩余容量")
            || detail.contains("超出可擦写光盘预计可用容量") || detail.contains("超出光盘可用容量") {
            return L10n.tr("error.friendly.disc_full")
        }
        if lower.contains("no space left") || lower.contains("disk full") {
            return L10n.tr("error.friendly.mac_full")
        }
        if lower.contains("medium error") || lower.contains("power calibration") || lower.contains("write error") {
            return L10n.tr("error.friendly.write_error")
        }
        if lower.contains("not ready") || lower.contains("no media") {
            return L10n.tr("error.friendly.not_ready")
        }
        if detail.contains("拒绝打开托盘") {
            return L10n.tr("error.friendly.tray_open_failed")
        }
        if detail.contains("不支持自动闭合托盘") {
            return L10n.tr("error.friendly.tray_close_failed")
        }
        if detail.contains("光盘正被系统占用") {
            return L10n.tr("error.friendly.disc_in_use")
        }
        if detail.contains("无法卸载当前光盘卷") {
            return L10n.tr("error.friendly.cannot_unmount")
        }
        let firstLine = detail
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        if firstLine.contains("光盘写入后校验失败") || firstLine.contains("写后回读与预期") {
            return L10n.tr("error.friendly.verify_mismatch")
        }
        if firstLine.contains("已禁止初始化") || firstLine.contains("已禁止擦除") {
            return L10n.tr("error.friendly.destructive_blocked")
        }
        if firstLine.contains("最新区段") || firstLine.contains("多区段光盘的读取来源") {
            return L10n.tr("error.friendly.latest_unreadable")
        }
        if firstLine.contains("救活") {
            return L10n.tr("error.friendly.revival_failed")
        }
        if L10n.activeLanguage == "zh-Hans", !firstLine.isEmpty, firstLine.count <= 80,
           firstLine.unicodeScalars.contains(where: { $0.value > 127 }) {
            return firstLine
        }
        return fallback
    }
}

public enum BurnEngine {
    // MARK: - Hardware Tray / Eject Actions (Serialized with DriveIOGate)

    public static func openTray(driveID: String, cancel: OperationCancelHandle? = nil) throws {
        try DriveIOGate.shared.withExclusiveAccess(driveID: driveID, kind: .eject) {
            defer { HardwareScanner.invalidateProbeCache(forDriveID: driveID) }
            guard let device = HardwareScanner.findDRDevice(matchingDriveID: driveID) else {
                throw BurnEngineError.driveNotFound(driveID)
            }
            if cancel?.isCancelled == true { throw BurnEngineError.cancelled }
            guard device.openTray() else {
                throw BurnEngineError.commandFailed("光驱拒绝打开托盘或不支持电动弹出。")
            }
        }
    }

    public static func closeTray(driveID: String) throws {
        try DriveIOGate.shared.withExclusiveAccess(driveID: driveID, kind: .eject) {
            defer { HardwareScanner.invalidateProbeCache(forDriveID: driveID) }
            guard let device = HardwareScanner.findDRDevice(matchingDriveID: driveID) else {
                throw BurnEngineError.driveNotFound(driveID)
            }
            guard device.closeTray() else {
                throw BurnEngineError.commandFailed("光驱不支持自动闭合托盘，请手动推回托盘。")
            }
        }
    }

    public static func ejectDisc(driveID: String, expectedMedia: MediaInfo? = nil,
                                 cancel: OperationCancelHandle? = nil) throws {
        try DriveIOGate.shared.withExclusiveAccess(driveID: driveID, kind: .eject) {
            defer { HardwareScanner.invalidateProbeCache(forDriveID: driveID) }
            guard let device = HardwareScanner.findDRDevice(matchingDriveID: driveID) else {
                throw BurnEngineError.driveNotFound(driveID)
            }
            if let media = expectedMedia, let expected = media.registryEntryID, let bsd = media.bsdName,
               HardwareScanner.registryEntryID(forBSDName: bsd, inDrive: driveID) != expected {
                throw BurnEngineError.mediaChanged
            }
            if cancel?.isCancelled == true { throw BurnEngineError.cancelled }
            guard device.ejectMedia() else {
                throw BurnEngineError.commandFailed("光盘正被系统占用，请先关闭访问光盘的窗口后重试。")
            }
        }
    }

    // MARK: - Local Cross-Platform ISO Workshop (No physical drive required)

    public static func buildCrossPlatformISO(
        items: [StagedItem],
        config: BurnConfiguration,
        destinationURL: URL,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws -> OpticalFormatAnalysis {
        let effectiveItems = filteredTopLevelItems(items, ignoreMacOSMetadata: config.ignoreMacOSMetadata)
        guard !effectiveItems.isEmpty else { throw BurnEngineError.emptyStagingList }
        progress(OperationUpdate(phase: L10n.tr("engine.progress.organizing_files"), fractionCompleted: 0.1, message: L10n.tr("progress.iso.organizing")))

        var archiveConfig = config
        archiveConfig.preset = .crossPlatformArchive
        archiveConfig.finalizeDisc = true

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiscDeck-ISO-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        try stageItemsIntoDirectory(
            effectiveItems,
            destinationRoot: tempRoot,
            suppressMacJunk: archiveConfig.ignoreMacOSMetadata,
            cancelHandle: cancelHandle
        )

        let analysis = try await createISO(
            from: tempRoot,
            config: archiveConfig,
            destinationURL: destinationURL,
            cancelHandle: cancelHandle,
            progress: progress
        )
        progress(OperationUpdate(
            phase: L10n.tr("progress.iso.done_phase"),
            fractionCompleted: 1.0,
            message: L10n.fmt("engine.progress.iso_created_msg_format", destinationURL.lastPathComponent),
            isFinished: true,
            canCancel: false,
            outputURL: destinationURL
        ))
        return analysis
    }

    // MARK: - Disc Backup & Multi-Session Latest-Session Extraction

    /// Backs up an inserted optical disc (including latest-session multi-session discs & Windows UDF VAT discs)
    /// into a cross-platform ISO, verifying live drive/disc identity and holding exclusive drive access.
    public static func backupDiscToISO(
        drive: DriveInfo,
        destinationURL: URL,
        ignoreMacOSMetadata: Bool = true,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws -> OpticalFormatAnalysis {
        try ensureCompleteMultiSessionReadable(drive.media)
        return try await DriveIOGate.shared.withExclusiveAccess(driveID: drive.id, kind: .backup) {
            try validateLiveDriveForRead(drive)
            return try await backupDiscToISO(
                media: drive.media, rawURL: nil, afterRead: { try validateLiveDriveForRead(drive) },
                destinationURL: destinationURL,
                ignoreMacOSMetadata: ignoreMacOSMetadata,
                cancelHandle: cancelHandle,
                progress: progress
            )
        }
    }

    /// Lower-level backup helper (also used by offline unit tests).
    public static func backupDiscToISO(
        media: MediaInfo,
        destinationURL: URL,
        ignoreMacOSMetadata: Bool = true,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws -> OpticalFormatAnalysis {
        try await backupDiscToISO(media: media, rawURL: nil, destinationURL: destinationURL,
                                  ignoreMacOSMetadata: ignoreMacOSMetadata, cancelHandle: cancelHandle, progress: progress)
    }

    package static func backupDiscToISO(
        media: MediaInfo, rawURL: URL?, afterRead: (@Sendable () throws -> Void)? = nil,
        destinationURL: URL, ignoreMacOSMetadata: Bool = true,
        cancelHandle: OperationCancelHandle? = nil, progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws -> OpticalFormatAnalysis {
        try ensureCompleteMultiSessionReadable(media)
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiscDeck-Backup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }


        progress(OperationUpdate(phase: L10n.tr("engine.progress.reading_disc_files"), fractionCompleted: 0.05, message: L10n.tr("engine.progress.copying_files")))
        try await runBlocking(cancelHandle: cancelHandle) {
            try extractReadSource(media, entry: nil, to: tempRoot, ignoreMacOSMetadata: ignoreMacOSMetadata,
                                  cancelHandle: cancelHandle, rawURL: rawURL) { fraction, name in
                progress(OperationUpdate(phase: L10n.tr("engine.progress.reading_disc_files"), fractionCompleted: 0.05 + fraction * 0.45,
                                         message: L10n.fmt("engine.progress.reading_entry_format", name)))
            }
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            try afterRead?()
        }

        let config = BurnConfiguration(
            volumeName: media.bestDisplayVolumeName ?? BurnConfiguration.defaultDateVolumeName(),
            preset: .crossPlatformArchive,
            finalizeDisc: true,
            ignoreMacOSMetadata: ignoreMacOSMetadata
        )
        let analysis = try await createISO(
            from: tempRoot,
            config: config,
            destinationURL: destinationURL,
            cancelHandle: cancelHandle,
            progress: progress
        )
        progress(OperationUpdate(
            phase: L10n.tr("progress.backup.done_phase"),
            fractionCompleted: 1.0,
            message: L10n.fmt("engine.progress.backup_done_msg_format", destinationURL.lastPathComponent),
            isFinished: true,
            canCancel: false,
            outputURL: destinationURL
        ))
        return analysis
    }

    /// Extracts a single file or folder from the disc (reads directly from the latest ISO/Joliet session when active).
    public static func extractDiscEntry(
        drive: DriveInfo,
        entry: DiscFileEntry,
        destinationURL: URL,
        ignoreMacOSMetadata: Bool = false,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws {
        try ensureCompleteMultiSessionReadable(drive.media)
        try await DriveIOGate.shared.withExclusiveAccess(driveID: drive.id, kind: .extract) {
            try validateLiveDriveForRead(drive)
            progress(OperationUpdate(phase: L10n.tr("engine.progress.exporting_disc_files"), fractionCompleted: 0.05, message: L10n.fmt("engine.progress.exporting_entry_format", entry.name)))

            try await runBlocking(cancelHandle: cancelHandle) {
                try extractReadSource(drive.media, entry: entry, to: destinationURL,
                                      ignoreMacOSMetadata: ignoreMacOSMetadata, cancelHandle: cancelHandle) { fraction, name in
                    progress(OperationUpdate(phase: L10n.tr("engine.progress.exporting_disc_files"), fractionCompleted: max(0.05, fraction),
                                             message: L10n.fmt("engine.progress.exporting_entry_format", name)))
                }
            }

            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            try validateLiveDriveForRead(drive)
            progress(OperationUpdate(
                phase: L10n.tr("progress.export.done_phase"),
                fractionCompleted: 1.0,
                message: L10n.fmt("engine.progress.export_entry_done_format", entry.name, destinationURL.lastPathComponent),
                isFinished: true,
                canCancel: false,
                outputURL: destinationURL
            ))
        }
    }

    /// Extracts ALL files from the latest session of the inserted disc into `destinationDirectory`.
    public static func extractAllDiscFiles(
        drive: DriveInfo,
        destinationDirectory: URL,
        ignoreMacOSMetadata: Bool = true,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws {
        try ensureCompleteMultiSessionReadable(drive.media)
        try await DriveIOGate.shared.withExclusiveAccess(driveID: drive.id, kind: .extract) {
            try validateLiveDriveForRead(drive)
            progress(OperationUpdate(phase: L10n.tr("engine.progress.exporting_disc_files"), fractionCompleted: 0.05, message: L10n.tr("engine.progress.exporting_files")))

            try await runBlocking(cancelHandle: cancelHandle) {
                try extractReadSource(drive.media, entry: nil, to: destinationDirectory,
                                      ignoreMacOSMetadata: ignoreMacOSMetadata, cancelHandle: cancelHandle) { fraction, name in
                    progress(OperationUpdate(phase: L10n.tr("engine.progress.exporting_disc_files"), fractionCompleted: max(0.05, fraction),
                                             message: L10n.fmt("engine.progress.exporting_entry_format", name)))
                }
            }

            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            try validateLiveDriveForRead(drive)
            progress(OperationUpdate(
                phase: L10n.tr("progress.export.done_phase"),
                fractionCompleted: 1.0,
                message: L10n.fmt("progress.export_all.done_msg_format", destinationDirectory.lastPathComponent),
                isFinished: true,
                canCancel: false,
                outputURL: destinationDirectory
            ))
        }
    }

    public static func discFileEntry(from udfEntry: UDFDiscEntry) -> DiscFileEntry {
        DiscFileEntry(
            id: udfEntry.relativePath,
            name: udfEntry.name,
            relativePath: udfEntry.relativePath,
            isDirectory: udfEntry.isDirectory,
            sizeBytes: udfEntry.sizeBytes,
            modifiedAt: udfEntry.modifiedAt,
            extentLBA: UInt64(udfEntry.icb.location.logicalBlockNumber)
        )
    }

    /// Lists entries in any subdirectory of the inserted disc (reads latest session via `UDFSessionReader` / `ISOSessionReader` when active).
    public static func listDiscDirectory(
        drive: DriveInfo,
        relativePath: String,
        limit: Int = 300,
        cancelHandle: OperationCancelHandle? = nil
    ) async throws -> (entries: [DiscFileEntry], totalCount: Int) {
        try ensureCompleteMultiSessionReadable(drive.media)
        return try await DriveIOGate.shared.withExclusiveAccess(driveID: drive.id, kind: .extract) {
            try validateLiveDriveForRead(drive)
            let result = try await runBlocking(cancelHandle: cancelHandle) {
                try listReadSource(drive.media, relativePath: relativePath, limit: limit, cancelHandle: cancelHandle)
            }
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            try validateLiveDriveForRead(drive)
            return result
        }
    }

    /// Batch-exports multiple selected files/folders from the disc into `destinationDirectory`
    /// without silently overwriting unrelated existing files (auto-deduplicates collisions cleanly).
    public static func extractDiscEntries(
        drive: DriveInfo,
        entries: [DiscFileEntry],
        toDirectory destinationDirectory: URL,
        ignoreMacOSMetadata: Bool = false,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws -> [URL] {
        guard !entries.isEmpty else { return [] }
        try ensureCompleteMultiSessionReadable(drive.media)
        return try await DriveIOGate.shared.withExclusiveAccess(driveID: drive.id, kind: .extract) {
            try validateLiveDriveForRead(drive)
            let fm = FileManager.default
            try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)

            var exportedURLs: [URL] = []
            let totalCount = max(entries.count, 1)

            for (index, entry) in entries.enumerated() {
                if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                let targetURL = uniqueChildURL(in: destinationDirectory, preferredName: entry.name)
                let baseFraction = Double(index) / Double(totalCount)
                let sliceWidth = 1.0 / Double(totalCount)

                progress(OperationUpdate(
                    phase: L10n.fmt("engine.progress.export_selected_progress_format", Int64(index + 1), Int64(entries.count)),
                    fractionCompleted: max(0.03, baseFraction),
                    message: L10n.fmt("engine.progress.exporting_entry_format", entry.name)
                ))

                try await runBlocking(cancelHandle: cancelHandle) {
                    try extractReadSource(drive.media, entry: entry, to: targetURL,
                                          ignoreMacOSMetadata: ignoreMacOSMetadata, cancelHandle: cancelHandle) { fraction, name in
                        let overall = min(baseFraction + fraction * sliceWidth, 0.99)
                        progress(OperationUpdate(
                            phase: L10n.fmt("engine.progress.export_selected_progress_format", Int64(index + 1), Int64(entries.count)),
                            fractionCompleted: max(0.03, overall),
                            message: L10n.fmt("engine.progress.exporting_entry_format", name)
                        ))
                    }
                }
                if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                exportedURLs.append(targetURL)
            }

            try validateLiveDriveForRead(drive)
            progress(OperationUpdate(
                phase: L10n.tr("progress.export.done_phase"),
                fractionCompleted: 1.0,
                message: L10n.fmt("progress.export_selected.done_msg_format", Int64(entries.count), destinationDirectory.lastPathComponent),
                isFinished: true,
                canCancel: false,
                outputURL: destinationDirectory
            ))
            return exportedURLs
        }
    }

    /// Materializes selected disc entries into a per-disc temporary clipboard cache directory so the user can press `⌘C`
    /// inside DiscDeck and immediately press `⌘V` in Finder/Desktop/any macOS app (reuses verified cached items cleanly).
    public static func materializeEntriesForClipboard(
        drive: DriveInfo,
        entries: [DiscFileEntry],
        cacheRoot: URL,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws -> [URL] {
        guard !entries.isEmpty else { return [] }
        try ensureCompleteMultiSessionReadable(drive.media)

        guard entries.allSatisfy({ entry in
            let parts = entry.relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            return parts.last == entry.name && parts.allSatisfy(StagingPlanner.isValidStagedName)
        }) else { throw CocoaError(.fileReadInvalidFileName) }

        return try await DriveIOGate.shared.withExclusiveAccess(driveID: drive.id, kind: .extract) {
            try validateLiveDriveForRead(drive)
            if case let .mountedVolume(volumePath) = drive.media.resolvedReadSource {
                let root = URL(fileURLWithPath: volumePath, isDirectory: true)
                var urls: [URL] = []
                for entry in entries {
                    if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                    let url = root.appendingPathComponent(entry.relativePath, isDirectory: entry.isDirectory)
                    var info = stat()
                    guard lstat(url.path, &info) == 0,
                          info.st_mode & S_IFMT == (entry.isDirectory ? S_IFDIR : S_IFREG),
                          entry.mountedFileID == nil || entry.mountedFileID == info.st_ino else {
                        throw BurnEngineError.sourceUnavailable(entry.relativePath)
                    }
                    urls.append(url)
                }
                if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                try validateLiveDriveForRead(drive)
                return urls
            }

            let fm = FileManager.default
            try fm.createDirectory(at: cacheRoot, withIntermediateDirectories: true)

            let epoch = DiscBrowserIdentity.browseEpochKey(driveID: drive.id, media: drive.media) ?? drive.id
            var validatedCachedVAT = false
            var readyURLs: [URL] = []
            let totalCount = max(entries.count, 1)

            for (index, entry) in entries.enumerated() {
                if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }

                // Store each cached item under a stable per-entry key directory so its filename is preserved verbatim for Finder ⌘V!
                let keySeed = "\(epoch)#\(entry.relativePath)#\(entry.extentLBA ?? 0)#\(entry.sizeBytes)"
                let bucketName = String(format: "%016llx", fnv1a64(keySeed))
                let bucketDir = cacheRoot.appendingPathComponent(bucketName, isDirectory: true)
                let markerURL = bucketDir.appendingPathComponent(".discdeck-ready")
                // Never let a real file named ".discdeck-ready" collide with its own completion marker.
                let payload = bucketDir.appendingPathComponent("payload", isDirectory: true)
                let targetURL = payload.appendingPathComponent(entry.name, isDirectory: entry.isDirectory)

                if fm.fileExists(atPath: markerURL.path) && fm.fileExists(atPath: targetURL.path) {
                    if !validatedCachedVAT, case let .udf(start, end, pin?, icbHash, payloadHash) = drive.media.resolvedReadSource {
                        try await runBlocking(cancelHandle: cancelHandle) {
                            _ = try UDFSessionReader.inspectVolume(backend: udfReadBackend(drive.media, end: end, rawURL: nil),
                                sessionStartLBA: start, lastRecordedLBA: end, pinnedVATLBA: pin,
                                expectedVATICBSectorSHA256: icbHash, expectedVATPayloadSHA256: payloadHash,
                                allowSession1Anchor: shouldAllowSession1Anchor(tracks: drive.media.tracks, sessionStartLBA: start))
                        }
                        validatedCachedVAT = true
                    }
                    readyURLs.append(targetURL)
                    continue
                }

                // Clear any incomplete partial bucket before extracting fresh
                if fm.fileExists(atPath: bucketDir.path) {
                    try? fm.removeItem(at: bucketDir)
                }
                try fm.createDirectory(at: payload, withIntermediateDirectories: true)

                let baseFraction = Double(index) / Double(totalCount)
                let sliceWidth = 1.0 / Double(totalCount)
                progress(OperationUpdate(
                    phase: L10n.fmt("engine.progress.clipboard_progress_format", Int64(index + 1), Int64(entries.count)),
                    fractionCompleted: max(0.03, baseFraction),
                    message: L10n.fmt("engine.progress.reading_entry_format", entry.name)
                ))

                do {
                    try await runBlocking(cancelHandle: cancelHandle) {
                        try extractReadSource(drive.media, entry: entry, to: targetURL,
                                              ignoreMacOSMetadata: false, cancelHandle: cancelHandle) { fraction, name in
                            let overall = min(baseFraction + fraction * sliceWidth, 0.99)
                            progress(OperationUpdate(
                                phase: L10n.fmt("engine.progress.clipboard_progress_format", Int64(index + 1), Int64(entries.count)),
                                fractionCompleted: max(0.03, overall),
                                message: L10n.fmt("engine.progress.reading_entry_format", name)
                            ))
                        }
                    }
                    if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                    try Data("ok".utf8).write(to: markerURL, options: .atomic)
                } catch {
                    try? fm.removeItem(at: bucketDir)
                    throw error
                }
                readyURLs.append(targetURL)
            }
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            try validateLiveDriveForRead(drive)
            return readyURLs
        }
    }

    private static func uniqueChildURL(in directory: URL, preferredName: String) -> URL {
        let fm = FileManager.default
        let initial = directory.appendingPathComponent(preferredName)
        if !fm.fileExists(atPath: initial.path) {
            return initial
        }
        let ext = (preferredName as NSString).pathExtension
        let stem = ext.isEmpty ? preferredName : (preferredName as NSString).deletingPathExtension
        var counter = 2
        while true {
            let candidateName = ext.isEmpty ? "\(stem) \(counter)" : "\(stem) \(counter).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            counter += 1
        }
    }

    private static func fnv1a64(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    private static func ensureCompleteMultiSessionReadable(_ media: MediaInfo) throws {
        let source = media.resolvedReadSource
        if media.latestSessionReadFailed, source == .unavailable {
            throw BurnEngineError.commandFailed("无法读取最新区段，也没有可用的历史快照，请刷新光驱后重试。")
        }
        if media.sessionCount > 1, source == .unavailable {
            throw BurnEngineError.commandFailed("尚未确认多区段光盘的读取来源，请刷新光驱后重试。")
        }
        guard source != .unavailable else { throw BurnEngineError.missingMediaDevice }
    }

    private static func rawDiscURL(_ media: MediaInfo) throws -> URL {
        guard let name = media.bsdName else { throw BurnEngineError.missingMediaDevice }
        return URL(fileURLWithPath: "/dev/r\(name)")
    }

    private static func readRanges(_ media: MediaInfo, end: UInt64?) -> [ClosedRange<UInt64>]? {
        guard !media.tracks.isEmpty else { return nil }
        return HardwareScanner.recordedRanges(from: media.tracks, through: end ?? UInt64.max,
                                               allowInferredEnd: media.recoveryInfo == nil)
    }

    private static func udfReadBackend(
        _ media: MediaInfo, end: UInt64?, rawURL: URL?
    ) throws -> any UDFBlockReadable {
        let backend = try RawSectorReaderBackend(url: rawURL ?? rawDiscURL(media))
        if let ranges = readRanges(media, end: end) {
            return RecordedSectorBackend(base: backend, ranges: ranges)
        }
        return backend
    }

    private static func shouldAllowSession1Anchor(tracks: [TrackInfo], sessionStartLBA: UInt64) -> Bool {
        guard sessionStartLBA > 0 else { return true }
        if let track = tracks.first(where: { $0.startLBA == sessionStartLBA }) {
            return track.lifecycleState != .closed
        }
        return true
    }

    package static func listReadSource(
        _ media: MediaInfo, relativePath: String, limit: Int,
        cancelHandle: OperationCancelHandle? = nil, rawURL: URL? = nil
    ) throws -> (entries: [DiscFileEntry], totalCount: Int) {
        switch media.resolvedReadSource {
        case let .udf(start, end, pin, icbHash, payloadHash):
            let listing = try UDFSessionReader.listEntries(
                backend: udfReadBackend(media, end: end, rawURL: rawURL),
                sessionStartLBA: start, lastRecordedLBA: end, pinnedVATLBA: pin,
                expectedVATICBSectorSHA256: icbHash, expectedVATPayloadSHA256: payloadHash,
                allowSession1Anchor: shouldAllowSession1Anchor(tracks: media.tracks, sessionStartLBA: start),
                directoryPath: relativePath
            )
            return (Array(listing.entries.prefix(max(0, limit)).map(discFileEntry(from:))), listing.entries.count)
        case let .iso9660(start, end):
            let listing = try ISOSessionReader.listEntries(
                url: rawURL ?? rawDiscURL(media), sessionStartLBA: start, directoryPath: relativePath, limit: limit,
                cancelHandle: cancelHandle, lastRecordedLBA: end, recordedRanges: readRanges(media, end: end)
            )
            return (listing.entries, listing.totalEntryCount)
        case let .mountedVolume(path):
            let root = URL(fileURLWithPath: path, isDirectory: true)
            let directory = relativePath.isEmpty ? root : root.appendingPathComponent(relativePath, isDirectory: true)
            let entries = try HardwareScanner.checkedVolumeEntries(at: directory, relativeBase: relativePath, limit: limit, cancel: cancelHandle)
            return (entries, entries.count)
        case .unavailable:
            throw BurnEngineError.missingMediaDevice
        }
    }

    package static func extractReadSource(
        _ media: MediaInfo, entry: DiscFileEntry?, to destination: URL, ignoreMacOSMetadata: Bool,
        cancelHandle: OperationCancelHandle? = nil, rawURL: URL? = nil,
        progress: (@Sendable (Double, String) -> Void)? = nil
    ) throws {
        switch media.resolvedReadSource {
        case let .udf(start, end, pin, icbHash, payloadHash):
            let backend = try udfReadBackend(media, end: end, rawURL: rawURL)
            let allowS1 = shouldAllowSession1Anchor(tracks: media.tracks, sessionStartLBA: start)
            if let entry {
                try UDFSessionReader.extractEntry(backend: backend, sessionStartLBA: start, lastRecordedLBA: end,
                    pinnedVATLBA: pin, expectedVATICBSectorSHA256: icbHash, expectedVATPayloadSHA256: payloadHash,
                    allowSession1Anchor: allowS1, relativePath: entry.relativePath, to: destination, cancelHandle: cancelHandle)
            } else {
                try UDFSessionReader.extractAllEntries(backend: backend, sessionStartLBA: start, lastRecordedLBA: end,
                    pinnedVATLBA: pin, expectedVATICBSectorSHA256: icbHash, expectedVATPayloadSHA256: payloadHash,
                    allowSession1Anchor: allowS1, to: destination, cancelHandle: cancelHandle)
            }
        case let .iso9660(start, end):
            let url = try rawURL ?? rawDiscURL(media)
            let ranges = readRanges(media, end: end)
            if let entry {
                try ISOSessionReader.extractEntry(from: url, sessionStartLBA: start, relativePath: entry.relativePath,
                    expectedExtentLBA: entry.extentLBA, to: destination, ignoreMacOSMetadata: ignoreMacOSMetadata,
                    cancelHandle: cancelHandle, progress: progress, lastRecordedLBA: end, recordedRanges: ranges)
            } else {
                try ISOSessionReader.extractAllEntries(from: url, sessionStartLBA: start, to: destination,
                    ignoreMacOSMetadata: ignoreMacOSMetadata, cancelHandle: cancelHandle, progress: progress,
                    lastRecordedLBA: end, recordedRanges: ranges)
            }
        case let .mountedVolume(path):
            let root = URL(fileURLWithPath: path, isDirectory: true)
            if let entry {
                try copyItemFiltered(from: root.appendingPathComponent(entry.relativePath), to: destination,
                    suppressMacJunk: ignoreMacOSMetadata, cancelHandle: cancelHandle, expectedDirectory: entry.isDirectory)
            } else {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                for child in try sourceChildren(at: root) {
                    try copyItemFiltered(from: child, to: destination.appendingPathComponent(child.lastPathComponent),
                                         suppressMacJunk: ignoreMacOSMetadata, cancelHandle: cancelHandle)
                }
            }
        case .unavailable:
            throw BurnEngineError.missingMediaDevice
        }
    }

    private static func validateLiveDriveForRead(_ drive: DriveInfo) throws {
        if case .mountedVolume = drive.media.resolvedReadSource, drive.media.bsdName != nil,
           !HardwareScanner.hasCurrentMount(drive) {
            throw BurnEngineError.mediaChanged(technicalDetail: "原光盘挂载路径已失效或不再属于该光驱。")
        }
        if drive.source == "DiscRecording" {
            guard let device = HardwareScanner.findDRDevice(matchingDriveID: drive.id) else {
                throw BurnEngineError.driveNotFound(drive.id)
            }
            _ = try validateCurrentMedia(drive, on: device, requiresIdentity: drive.media.registryEntryID != nil)
        } else if let bsdName = drive.media.bsdName, let expectedID = drive.media.registryEntryID {
            guard HardwareScanner.registryEntryID(forBSDName: bsdName, inDrive: drive.id) == expectedID else {
                throw BurnEngineError.mediaChanged
            }
        }
    }

    package static func createISO(
        from source: URL,
        config: BurnConfiguration,
        destinationURL: URL,
        cancelHandle: OperationCancelHandle?,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws -> OpticalFormatAnalysis {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        let fm = FileManager.default
        let hdiutil = "/usr/bin/hdiutil"
        guard fm.isExecutableFile(atPath: hdiutil) else {
            throw BurnEngineError.commandFailed("未找到系统 /usr/bin/hdiutil")
        }
        let outputDirectory = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destinationURL, create: true)
        defer { try? fm.removeItem(at: outputDirectory) }
        let temporaryISO = outputDirectory.appendingPathComponent("disc.iso")
        let volumeName = StagingPlanner.sanitizeVolumeName(config.volumeName)
        var args = ["makehybrid", "-iso", "-joliet"]
        if config.preset.includesUDF { args += ["-udf", "-udf-version", "1.50"] }
        if !config.ignoreMacOSMetadata { args.append("-keep-mac-specific") }
        args += ["-default-volume-name", volumeName, "-o", temporaryISO.path, source.path]

        progress(OperationUpdate(phase: L10n.tr("engine.progress.building_iso"), fractionCompleted: 0.55, message: L10n.fmt("engine.progress.packing_volume_format", volumeName)))
        try await runProcess(executablePath: hdiutil, arguments: args, timeoutSeconds: 1800, cancelHandle: cancelHandle)
        progress(OperationUpdate(phase: L10n.tr("engine.progress.verifying_iso"), fractionCompleted: 0.88, message: L10n.tr("engine.progress.verifying_iso_msg"), canCancel: false))
        let analysis = OpticalFormatInspector.inspect(url: temporaryISO)
        guard analysis.hasISO9660, analysis.hasJoliet, !config.preset.includesUDF || analysis.hasUDF else {
            throw BurnEngineError.commandFailed(analysis.inspectionError ?? "输出镜像缺少跨平台文件系统结构。")
        }
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: temporaryISO)
        } else {
            try fm.moveItem(at: temporaryISO, to: destinationURL)
        }
        return analysis
    }

    // MARK: - Native DiscRecording Burn & Multi-Session Append

    public static func burnStagedItems(
        items: [StagedItem],
        drive: DriveInfo,
        config: BurnConfiguration,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws {
        let effectiveItems = filteredTopLevelItems(items, ignoreMacOSMetadata: config.ignoreMacOSMetadata)
        guard !effectiveItems.isEmpty else { throw BurnEngineError.emptyStagingList }
        let canWriteMedia = drive.capabilities.canWrite(mediaType: drive.media.mediaType, mediaClass: drive.media.mediaClass)
        guard canWriteMedia else { throw BurnEngineError.driveReadOnly }
        if drive.media.isAppendable && !drive.media.isBlank {
            try requireHealthyAppendSource(drive.media)
        }

        let state = DiscDiagnosisEngine.classify(media: drive.media, canWriteDrive: canWriteMedia)
        guard state == .blankWritable || state == .appendable else {
            throw BurnEngineError.burnFailed("请放入空白光盘，或可继续添加文件的多区段光盘。")
        }

        var effectiveConfig = config
        if effectiveConfig.testBurnOnly && !drive.supportsHardwareTestWriteForCurrentMedia {
            throw BurnEngineError.testWriteNotSupported
        }
        if state == .appendable {
            effectiveConfig.preset = .crossPlatformAppendable
            if let existingName = drive.media.bestDisplayVolumeName {
                effectiveConfig.volumeName = existingName
            }
        } else if !drive.media.supportsMultiSessionWhenBlank {
            effectiveConfig.finalizeDisc = true
            if effectiveConfig.preset == .liveUDFVAT {
                effectiveConfig.preset = .crossPlatformArchive
            }
        } else if !effectiveConfig.finalizeDisc && effectiveConfig.preset != .liveUDFVAT {
            effectiveConfig.preset = .crossPlatformAppendable
        }

        if !effectiveConfig.preset.includesUDF {
            for item in effectiveItems {
                let liveMax: UInt64
                if let url = item.sourceURL {
                    liveMax = StagingPlanner.measureStats(at: url, ignoreMacOSMetadata: effectiveConfig.ignoreMacOSMetadata, cancelHandle: cancelHandle).maxSingleFileBytes
                } else {
                    liveMax = item.recursiveMaxSingleFileBytes
                }
                if liveMax > StagingPlanner.iso9660MaxSingleFileBytes {
                    throw BurnEngineError.singleFileExceedsISO9660Limit(item.name)
                }
            }
        }

        let leaseToken = try DriveIOGate.shared.acquire(driveID: drive.id, kind: .burn)
        var leaseTransferredToObserver = false
        defer {
            if !leaseTransferredToObserver {
                DriveIOGate.shared.release(driveID: drive.id, token: leaseToken)
                HardwareScanner.invalidateProbeCache(forDriveID: drive.id)
            }
        }

        guard let device = HardwareScanner.findDRDevice(matchingDriveID: drive.id) else {
            throw BurnEngineError.driveNotFound(drive.id)
        }

        if state == .appendable {
            let current = try validateCurrentMedia(drive, on: device, requiresIdentity: true)
            let toolchain = ToolchainDetector.detect()
            guard let xorrisoPath = toolchain.xorrisoPath else {
                throw BurnEngineError.xorrisoRequiredForMergedAppend
            }
            // NEVER fall back to cached tracks when burning an incremental session: require live LBA offsets!
            let liveTracks = HardwareScanner.queryTracks(
                forDriveID: drive.id,
                drutilPath: toolchain.drutilPath,
                cancelHandle: cancelHandle
            )
            guard let bsdName = current.bsdName ?? drive.media.bsdName,
                  let offsets = StagingPlanner.computeMultiSessionOffsets(from: liveTracks) else {
                throw BurnEngineError.multiSessionOffsetsUnavailable
            }
            leaseTransferredToObserver = true
            try await burnMergedMultiSessionTrack(
                items: effectiveItems,
                device: device,
                drive: drive,
                bsdName: bsdName,
                offsets: offsets,
                recordedRanges: HardwareScanner.recordedRanges(from: liveTracks, through: offsets.nextWritableLBA - 1,
                                                               allowInferredEnd: true),
                toolchain: toolchain,
                xorrisoPath: xorrisoPath,
                config: effectiveConfig,
                leaseToken: leaseToken,
                cancelHandle: cancelHandle,
                progress: progress
            )
            return
        }

        // Blank WORM in Windows Live File System ("U 盘模式": UDF 2.01 + VAT)
        if state == .blankWritable && effectiveConfig.preset == .liveUDFVAT {
            let current = try validateCurrentMedia(drive, on: device, requiresIdentity: false)
            let capacityBlocks = UInt32(min(UInt64(UInt32.max), max(UInt64(4096), current.availableWritableBlocks)))
            let eccAlign: UInt64 = drive.media.mediaClass == .cd ? 1 : (drive.media.mediaClass == .bluRay ? UDFSpec.bdECCBlockSectors : UDFSpec.dvdECCBlockSectors)
            let frozenConfig = effectiveConfig

            let tempRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("DiscDeck-LiveUDF-Init-\(UUID().uuidString)", isDirectory: true)
            let sessionURL = tempRoot.appendingPathComponent("udf_vat_session1.iso")
            var cleanupTransferred = false
            defer {
                if !cleanupTransferred {
                    try? FileManager.default.removeItem(at: tempRoot)
                }
            }
            try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

            progress(OperationUpdate(phase: L10n.tr("engine.progress.prepare_write_disc"), fractionCompleted: 0.1, message: L10n.tr("engine.progress.organizing_write_files")))
            let buildResult = try await runBlocking(cancelHandle: cancelHandle) {
                let mutations = try UDFLiveSessionBuilder.mutations(
                    fromStagedItems: effectiveItems,
                    ignoreMacOSMetadata: frozenConfig.ignoreMacOSMetadata, cancelHandle: cancelHandle
                )
                return try UDFLiveSessionBuilder.buildInitialVATSession(
                    volumeName: frozenConfig.volumeName,
                    mediaCapacityBlocks: capacityBlocks,
                    mutations: mutations,
                    eccAlignmentBlocks: eccAlign,
                    minimumClosedBlocks: minimumClosedBlocks(for: drive),
                    outputURL: sessionURL, cancelHandle: cancelHandle
                )
            }
            guard buildResult.totalBlocks <= current.availableWritableBlocks else {
                throw BurnEngineError.burnFailed("待写入文件超过当前空白光盘可用容量。")
            }
            let producer = try ISOFileTrackProducer(
                fileURL: sessionURL,
                isDVDOrNewer: drive.media.mediaClass != .cd,
                expectedSessionCount: nil,
                requiresAppendableMedia: false
            )
            guard let track = DRTrack(producer: producer) else {
                throw BurnEngineError.burnFailed("无法准备 UDF 2.01 + VAT 光盘轨道。")
            }
            track.setProperties(producer.trackProperties)

            cleanupTransferred = true
            leaseTransferredToObserver = true
            try await executeDRBurn(
                device: device,
                drive: drive,
                layout: track,
                config: effectiveConfig,
                leaseToken: leaseToken,
                tempCleanupURL: tempRoot,
                trackProducer: producer,
                cancelHandle: cancelHandle,
                progress: progress
            )
            return
        }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiscDeck-Native-\(UUID().uuidString)", isDirectory: true)
        defer { if !leaseTransferredToObserver { try? FileManager.default.removeItem(at: tempRoot) } }
        let frozenConfig = effectiveConfig
        progress(OperationUpdate(phase: L10n.tr("progress.burn.prepare"), fractionCompleted: 0.01, message: L10n.tr("engine.progress.preparing_local_copy")))
        let staged = try await runBlocking(cancelHandle: cancelHandle) {
            try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: false)
            let capacity = drive.media.availableWritableBytes
            return try BurnSnapshot.stage(effectiveItems, in: tempRoot,
                suppressMacJunk: frozenConfig.ignoreMacOSMetadata, cancel: cancelHandle,
                maximumBytes: capacity > 0 ? capacity : nil,
                singleFileLimit: frozenConfig.preset.includesUDF ? nil : StagingPlanner.iso9660MaxSingleFileBytes)
        }
        guard !staged.isEmpty else { throw BurnEngineError.emptyStagingList }
        let rootFolder = try buildDRFolderTree(
            items: staged,
            volumeName: StagingPlanner.sanitizeVolumeName(effectiveConfig.volumeName),
            preset: effectiveConfig.preset,
            ignoreMacOSMetadata: effectiveConfig.ignoreMacOSMetadata,
            cancelHandle: cancelHandle
        )
        guard let track = DRTrack(forRootFolder: rootFolder) else {
            throw BurnEngineError.burnFailed("无法准备光盘数据内容。")
        }

        leaseTransferredToObserver = true
        try await executeDRBurn(
            device: device,
            drive: drive,
            layout: track,
            config: effectiveConfig,
            leaseToken: leaseToken,
            tempCleanupURL: tempRoot,
            cancelHandle: cancelHandle,
            progress: progress
        )
    }

    // MARK: - Windows Live File System (UDF 2.01 + VAT) CoW Sync & Dual-RW Rewritable UDF Format

    private static func requireHealthyAppendSource(_ media: MediaInfo) throws {
        guard media.deepProbeCompleted, !media.latestSessionReadFailed, media.recoveryInfo == nil else {
            throw BurnEngineError.burnFailed("常规追加需要完成深度探测并确认最新区段完好。")
        }
    }

    // MARK: - Damaged session revival

    public static func reviveDamagedSessionDisc(
        request: DiscRevivalRequest, drive: DriveInfo, conflictPolicy: UDFConflictPolicy = .ask,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws -> DiscRevivalOutcome {
        if request.config.testBurnOnly { throw BurnEngineError.testWriteNotSupported }
        var config = request.config
        config.finalizeDisc = false
        if case .appendNewISOSession = request.recoveryInfo.strategy, !request.udfDeletePaths.isEmpty {
            throw BurnEngineError.burnFailed("ISO 救活无法执行 UDF 删除操作。")
        }
        guard drive.id == request.driveID, drive.media.registryEntryID == request.expectedMediaRegistryID else {
            throw BurnEngineError.mediaChanged(technicalDetail: "救活确认：绑定的光驱或介质 ID 与当前选择不一致。")
        }
        guard drive.media.sessionCount == request.expectedSessionCount,
              drive.media.trackCount == request.expectedTrackCount,
              drive.media.blocksUsed == request.expectedBlocksUsed else {
            throw BurnEngineError.mediaChanged(technicalDetail: "救活确认：会话数、轨道数或已用块数已变化。")
        }
        guard drive.media.recoveryInfo == request.recoveryInfo, DiscRecoveryPolicy(media: drive.media).canReviveInPlace else {
            throw BurnEngineError.mediaChanged(technicalDetail: "救活确认：恢复报告或可救活状态已变化。")
        }
        let canWriteMedia = drive.capabilities.canWrite(mediaType: drive.media.mediaType, mediaClass: drive.media.mediaClass)
        guard canWriteMedia else { throw BurnEngineError.driveReadOnly }
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }

        let lease = try DriveIOGate.shared.acquire(driveID: drive.id, kind: .burn)
        var resourcesTransferred = false
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiscDeck-Revival-\(UUID().uuidString)", isDirectory: true)
        defer {
            if !resourcesTransferred {
                try? FileManager.default.removeItem(at: work)
                HardwareScanner.invalidateProbeCache(forDriveID: drive.id)
                DriveIOGate.shared.release(driveID: drive.id, token: lease)
            }
        }
        guard request.attempt.canStart else {
            throw BurnEngineError.mediaChanged(technicalDetail: "救活确认：操作已提交过，请重新扫描并确认。")
        }
        guard let device = HardwareScanner.findDRDevice(matchingDriveID: drive.id),
              let driveRegistryID = HardwareScanner.opticalDriveRegistryID(for: device) else {
            throw BurnEngineError.driveNotFound(drive.id)
        }
        let deviceBox = SendableBox(device)
        let requireInstance: @Sendable () throws -> Void = {
            let device = deviceBox.value
            guard device.isValid(), !device.trayIsOpen(),
                  device.status()[DRDeviceMediaStateKey] as? String == DRDeviceMediaStateMediaPresent else {
                throw BurnEngineError.mediaChanged(technicalDetail: "救活复核：光驱失效、托盘已打开或介质未就绪。")
            }
            let id = HardwareScanner.liveMediaRegistryID(forOpticalDriveRegistryID: driveRegistryID)
            guard id == request.expectedMediaRegistryID else {
                throw BurnEngineError.mediaChanged(technicalDetail:
                    "救活复核：实时 IOMedia ID 为 \(id.map(String.init) ?? "缺失")，预期 \(request.expectedMediaRegistryID)。")
            }
        }
        try requireInstance()
        let current = try validateCurrentMedia(drive, on: device, requiresIdentity: true)
        guard current.blocksUsed == request.expectedBlocksUsed, current.isAppendable else {
            throw BurnEngineError.mediaChanged(technicalDetail: "救活复核：已用块数变化或盘片不再可续写。")
        }
        guard let bsdName = current.bsdName ?? drive.media.bsdName else {
            throw BurnEngineError.mediaChanged(technicalDetail: "救活复核：缺少进行原始扇区复读所需的 BSD 设备名称。")
        }
        let rawURL = URL(fileURLWithPath: "/dev/r\(bsdName)")
        let toolchain = ToolchainDetector.detect()
        progress(OperationUpdate(phase: L10n.tr("engine.progress.checking_disc"), fractionCompleted: 0.05, message: L10n.tr("engine.progress.checking_keepable_files")))
        let context = try await runBlocking(cancelHandle: cancelHandle) {
            // Recovery reports come from raw descriptors and track evidence, regardless of Finder mount state.
            var media = current
            media.bsdName = bsdName
            media.tracks = HardwareScanner.queryTracks(forDriveID: drive.id, drutilPath: toolchain.drutilPath,
                                                       cancelHandle: cancelHandle)
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            let backend = try RawSectorReaderBackend(url: rawURL)
            let observed = HardwareScanner.probeRecordedMedia(media, backend: backend, canWriteDrive: canWriteMedia,
                                                               hasXorriso: toolchain.xorrisoPath != nil)
            guard observed.latestSessionReadFailed else {
                throw BurnEngineError.mediaChanged(technicalDetail: "救活复读：最新区段已可读。")
            }
            guard !(observed.formatAnalysis?.hasISO9660 == true && observed.formatAnalysis?.hasUDF == true) else {
                throw BurnEngineError.mediaChanged(technicalDetail: "救活复读：确认盘片含 ISO + UDF 混合格式。")
            }
            guard let target = StagingPlanner.trailingTrack(in: observed.tracks),
                  target == StagingPlanner.trailingTrack(in: drive.media.tracks),
                  let type = observed.mediaType else {
                throw BurnEngineError.mediaChanged(technicalDetail: "救活复读：末尾轨道变化或缺少轨道、介质类型信息。")
            }
            try validateRevivalReport(observed.recoveryInfo, against: request.recoveryInfo)
            let fingerprint = request.recoveryInfo.baseline
            guard let end = fingerprint.recoveredLastRecordedLBA else {
                throw BurnEngineError.mediaChanged(technicalDetail: "救活复读：缺少历史区段最后已录扇区的地址。")
            }
            let ranges = HardwareScanner.recordedRanges(from: observed.tracks, through: end)
            let bounded = RecordedSectorBackend(base: backend, ranges: ranges)
            let baseline: DiscRevivalLockBaseline
            switch fingerprint.content {
            case let .udfVAT(pin, pbn, icbHash, payloadHash, revision, serial, vat200, serialMatches):
                let info: UDFVolumeInfo
                do {
                    info = try UDFSessionReader.inspectVolume(backend: bounded,
                        sessionStartLBA: fingerprint.recoveredSessionStartLBA, lastRecordedLBA: end,
                        pinnedVATLBA: pin, expectedVATICBSectorSHA256: icbHash, expectedVATPayloadSHA256: payloadHash,
                        allowSession1Anchor: shouldAllowSession1Anchor(tracks: observed.tracks,
                                                                       sessionStartLBA: fingerprint.recoveredSessionStartLBA))
                } catch BurnEngineError.mediaChanged {
                    throw BurnEngineError.mediaChanged(technicalDetail: "救活复读：无法按确认的 LBA 和指纹定位历史 UDF VAT。")
                }
                guard info.vatICBPBN == pbn, info.udfRevision == revision, info.tagSerialNumber == serial,
                      info.vatIsUDF200 && vat200, info.vdsTagSerialConsistent && serialMatches else {
                    throw BurnEngineError.mediaChanged(technicalDetail: "救活复读：UDF VAT 或卷描述符指纹与确认时不一致。")
                }
                baseline = .udf(info)
            case .iso9660:
                let iso = try ISOSessionReader.recoveryBaseline(backend: bounded, startLBA: fingerprint.recoveredSessionStartLBA,
                    endLBA: end, firstSessionEndLBA: ranges.first(where: { $0.lowerBound == 0 })?.upperBound,
                    recordedRanges: ranges, cancelHandle: cancelHandle)
                guard iso.writable, iso.content == fingerprint.content else {
                    throw BurnEngineError.mediaChanged(technicalDetail: "救活复读：ISO 基线指纹变化或目录不再满足续写条件。")
                }
                baseline = .iso9660(pvdLBA: iso.pvdLBA)
            }
            let lockEnd: UInt64
            if case .appendOpenPacketUDFVAT = request.recoveryInfo.strategy,
               let targetEnd = target.verifiedLastRecordedLBA {
                lockEnd = targetEnd
            } else {
                lockEnd = end
            }
            return DiscRevivalLockContext(request: request, target: target, mediaType: type, baseline: baseline,
                recordedRanges: HardwareScanner.recordedRanges(from: observed.tracks, through: lockEnd),
                observedTracks: observed.tracks, observedClosedSessionCount: observed.closedSessionCount)
        }
        try requireInstance()

        let strategy = request.recoveryInfo.strategy
        let target = context.target
        let needsSCSI: Bool
        let nwa: UInt64
        switch strategy {
        case let .appendNewUDFVATSession(_, start), let .appendNewISOSession(_, start):
            needsSCSI = false
            nwa = start
        case let .appendOpenPacketUDFVAT(_, start):
            needsSCSI = true
            nwa = start
        case .sealDamagedTrackOnly:
            return try await executeRevivalOverSCSI(context: context, built: nil, drive: drive, bsdName: bsdName,
                driveRegistryID: driveRegistryID, requireInstance: requireInstance, cancelHandle: cancelHandle, progress: progress)
        case let .readOnlyOnly(reason):
            throw BurnEngineError.burnFailed(reason)
        }

        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        let trackURL = work.appendingPathComponent("revival.iso")
        let items = filteredTopLevelItems(request.stagedItems, ignoreMacOSMetadata: config.ignoreMacOSMetadata)
        let label = request.volumeNameOverride ?? request.recoveryInfo.recoveredVolumeName ?? config.volumeName
        let ignoreMetadata = config.ignoreMacOSMetadata
        progress(OperationUpdate(phase: L10n.tr("progress.revive.prepare_repair"), fractionCompleted: 0.15, message: L10n.tr("engine.progress.preparing_repair_changes")))
        var udfBuild: UDFBuildResult?
        switch context.baseline {
        case let .udf(info):
            let alignment: UInt64 = current.mediaClass == .bluRay ? UDFSpec.bdECCBlockSectors
                : current.mediaClass == .cd ? 1 : UDFSpec.dvdECCBlockSectors
            udfBuild = try await runBlocking(cancelHandle: cancelHandle) {
                var mutations = request.udfDeletePaths.map { UDFLiveMutation.delete(relativePath: $0) }
                mutations += try UDFLiveSessionBuilder.mutations(fromStagedItems: items, ignoreMacOSMetadata: ignoreMetadata, cancelHandle: cancelHandle)
                if let override = request.volumeNameOverride { mutations.append(.setVolumeLabel(override)) }
                let backend = RecordedSectorBackend(base: try RawSectorReaderBackend(url: rawURL), ranges: context.recordedRanges)
                return try UDFLiveSessionBuilder.buildIncrementalVATSession(
                    previousBackend: backend, conflictPolicy: conflictPolicy, minimumClosedBlocks: minimumClosedBlocks(for: drive),
                    previousSessionStartLBA: info.sessionStartLBA,
                    previousLastRecordedLBA: request.recoveryInfo.baseline.recoveredLastRecordedLBA,
                    nextWritableLBA: nwa, mutations: mutations, includeSessionHeader: !needsSCSI,
                    eccAlignmentBlocks: alignment, pinnedVATLBA: info.vatICBLBA,
                    expectedVATICBSectorSHA256: info.vatICBSectorSHA256, expectedVATPayloadSHA256: info.vatPayloadSHA256,
                    allowRecoveryFromOlderSnapshot: true,
                    allowSession1Anchor: shouldAllowSession1Anchor(tracks: context.observedTracks,
                                                                   sessionStartLBA: info.sessionStartLBA),
                    outputURL: trackURL, cancelHandle: cancelHandle
                )
            }
        case .iso9660:
            guard let xorriso = toolchain.xorrisoPath else { throw BurnEngineError.xorrisoRequiredForMergedAppend }
            let liveTracks = context.observedTracks.isEmpty ? drive.media.tracks : context.observedTracks
            guard let offsets = StagingPlanner.resolveRevivalOffsets(from: liveTracks,
                expectedRecoveredStart: request.recoveryInfo.baseline.recoveredSessionStartLBA,
                expectedTargetTrackNumber: target.trackNumber, expectedNextWritableLBA: nwa) else {
                throw BurnEngineError.multiSessionOffsetsUnavailable
            }
            let stage = work.appendingPathComponent("staged", isDirectory: true)
            try await runBlocking(cancelHandle: cancelHandle) {
                try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
                try stageItemsIntoDirectory(items, destinationRoot: stage,
                                            suppressMacJunk: ignoreMetadata, cancelHandle: cancelHandle)
            }
            try await createMergedSessionImage(previousDeviceOrImage: rawURL, offsets: offsets, volumeName: label,
                stagedDirectory: stage, outputISO: trackURL, xorrisoPath: xorriso, cancelHandle: cancelHandle,
                forceEmitEvenIfEmpty: true, recordedRanges: context.recordedRanges)
        }
        let amount = (try FileManager.default.attributesOfItem(atPath: trackURL.path)[.size] as? NSNumber)?.uint64Value ?? 0
        guard amount > 0, amount % MediaInfo.blockSize == 0 else {
            throw BurnEngineError.burnFailed("救活镜像缺少完整的 2048 字节扇区。")
        }
        let actualBlocks = amount / MediaInfo.blockSize
        let observedClosedSessions = context.observedTracks.isEmpty ? drive.media.closedSessionCount : context.observedClosedSessionCount
        if let reason = StagingPlanner.validateAppendableAfterClose(
            mediaType: current.mediaType,
            currentClosedSessionCount: needsSCSI ? observedClosedSessions : max(current.sessionCount, observedClosedSessions),
            targetSessionNumber: target.sessionNumber,
            targetTrackNumber: target.trackNumber, requiredPayloadBlocks: actualBlocks, freeBlocks: current.blocksFree,
            allowSCSIProbedBDR: needsSCSI
        ) { throw BurnEngineError.burnFailed(reason) }
        if needsSCSI {
            guard let udfBuild else {
                throw BurnEngineError.mediaChanged(technicalDetail: "救活提交：开放轨道缺少已复核的 UDF VAT 写入镜像。")
            }
            return try await executeRevivalOverSCSI(context: context, built: udfBuild, drive: drive, bsdName: bsdName,
                driveRegistryID: driveRegistryID, requireInstance: requireInstance, cancelHandle: cancelHandle, progress: progress)
        }

        let strictTarget = ISORevivalTarget(
            mediaRegistryID: request.expectedMediaRegistryID, mediaType: context.mediaType,
            sessionCount: request.expectedSessionCount, trackCount: request.expectedTrackCount,
            blocksUsed: request.expectedBlocksUsed, targetSessionNumber: target.sessionNumber,
            targetTrackNumber: target.trackNumber, nextWritableLBA: nwa
        )
        let producer = try ISOFileTrackProducer(fileURL: trackURL, isDVDOrNewer: current.mediaClass != .cd,
                                                requiresAppendableMedia: true, strictRevivalTarget: strictTarget)
        guard let track = DRTrack(producer: producer) else {
            throw BurnEngineError.burnFailed("无法准备救活刻录轨道。")
        }
        track.setProperties(producer.trackProperties)
        let expected = try revivalLandingSectors(trackURL: trackURL, context: context, nwa: nwa, built: udfBuild)
        let expectedPayload = udfBuild?.emittedPayloadSHA256
        let submission = DRBurnSubmission(onSubmission: { request.attempt.invalidate() })
        let operationCancel = cancelHandle ?? OperationCancelHandle()
        let ejectAfterVerification = config.ejectAfterBurn
        config.ejectAfterBurn = false
        resourcesTransferred = true
        do {
            try await executeDRBurn(device: device, drive: drive, layout: track, config: config, leaseToken: lease,
                tempCleanupURL: work, trackProducer: producer, submission: submission, postWriteVerification: {
                    try verifyRevivalLanding(device: deviceBox.value, driveRegistryID: driveRegistryID, target: strictTarget,
                                            sectors: expected, expectedPayload: expectedPayload, driveID: drive.id,
                                            cancelHandle: operationCancel)
                    if ejectAfterVerification, !operationCancel.isCancelled { submission.recordEjection(deviceBox.value.ejectMedia()) }
                }, cancelHandle: operationCancel, progress: progress)
            return revivalOutcome(.sessionWrittenAndVerified, verified: expected.keys.max(),
                                  ejectSucceeded: submission.ejectSucceeded)
        } catch {
            return try recoveryAfterBurnError(error, submission: submission, producer: producer)
        }
    }

    package static func recoveryAfterBurnError(
        _ error: Error, submission: DRBurnSubmission, producer: ISOFileTrackProducer
    ) throws -> DiscRevivalOutcome {
        let info = BurnEngineError.presentable(from: error)
        let detail = info.technicalDetail ?? info.message
        switch submission.failureState(producer: producer) {
        case .notSubmitted:
            throw error
        case .rejected:
            return revivalOutcome(.none, warning: "写入前已停止。请等待重新扫描后确认光盘状态。",
                                  technicalDetail: detail)
        case .uncertain:
            return uncertainRevivalOutcome(error)
        case .written:
            return revivalOutcome(.sessionWritten,
                warning: "光驱报告写入完成，但未能确认新内容。请等待重新扫描并检查文件，切勿重复写入。",
                technicalDetail: detail)
        }
    }

    private static func validateRevivalReport(
        _ observed: DiscRecoverySessionInfo?, against expected: DiscRecoverySessionInfo
    ) throws {
        guard observed != expected else { return }
        let detail: String
        if let observed {
            let changed = [
                (observed.filesystemKind != expected.filesystemKind, "文件系统"),
                (observed.skippedSessions != expected.skippedSessions, "跳过区段的范围或证据"),
                (observed.baseline != expected.baseline, "历史区段指纹"),
                (observed.recoveredVolumeName != expected.recoveredVolumeName, "历史卷标签"),
                (observed.recoveredEntryCount != expected.recoveredEntryCount, "历史目录项数"),
                (observed.recoveredFromOpenPacketTrack != expected.recoveredFromOpenPacketTrack, "开放轨道恢复状态"),
                (observed.strategy != expected.strategy, "续写策略"),
                (observed.searchExhausted != expected.searchExhausted, "搜索范围"),
                (observed.failureSummary != expected.failureSummary, "区段故障摘要")
            ]
            detail = "恢复报告已变化（\(changed.filter { $0.0 }.map { $0.1 }.joined(separator: "、"))）。"
        } else {
            detail = "原始扇区复读未能重现恢复报告。"
        }
        throw BurnEngineError.mediaChanged(technicalDetail: "救活复读：\(detail)")
    }

    private static func revivalLandingSectors(
        trackURL: URL, context: DiscRevivalLockContext, nwa: UInt64, built: UDFBuildResult?
    ) throws -> [UInt64: Data] {
        let source = try RawSectorReaderBackend(url: trackURL)
        if case let .udf(info) = context.baseline, let built, let vat = built.vatICBLBA,
           vat >= nwa, vat >= UInt64(info.partitionStartLBA),
           let avdpLocation = UInt32(exactly: nwa + 256), let vatPBN = UInt32(exactly: vat - UInt64(info.partitionStartLBA)) {
            let avdp = try source.readAlignedSectors(lba: 256, count: 1)
            let icb = try source.readAlignedSectors(lba: vat - nwa, count: 1)
            guard UDFSpec.parseAndVerifyTag(avdp, expectedTagID: .anchorVolumeDescriptorPointer,
                                            expectedLocation: avdpLocation) != nil,
                  UDFSpec.parseAndVerifyTag(icb, expectedLocation: vatPBN) != nil,
                  icb[27] == UDFSpec.ICBFileType.virtualAllocationTable.rawValue else {
                throw BurnEngineError.burnFailed("生成的救活镜像缺少有效的 UDF 锚点或 VAT ICB。")
            }
            return [nwa + 256: avdp, vat: icb]
        }
        guard case .iso9660 = context.baseline, nwa <= UInt64.max - 16 else {
            throw BurnEngineError.mediaChanged(technicalDetail: "救活提交：回读目标缺少有效的 UDF 或 ISO 落点。")
        }
        let pvd = try source.readAlignedSectors(lba: 16, count: 1)
        guard pvd[0] == 1, String(decoding: pvd[1..<6], as: UTF8.self) == "CD001" else {
            throw BurnEngineError.burnFailed("生成的救活镜像缺少有效的 ISO 主卷描述符。")
        }
        return [nwa + 16: pvd]
    }

    // Certain DVD+R drives (e.g. LG DVDRAM GP70N) pad short closed DVD+R tracks to 464 sectors.
    // Keep ECC and packet alignment intact when reserving space for these drives.
    package static func minimumClosedBlocks(for drive: DriveInfo) -> UInt64 {
        drive.media.mediaType == "DVD+R" && drive.product?.uppercased() == "DVDRAM GP70N" ? 464 : 320
    }

    // Re-probe through the physical end before binding the builder to the verified logical VAT.
    // Never use a cached VAT, or the physical end + 1, as the next writable address.
    package static func validatedAppendSource(_ expected: MediaInfo, liveTracks: [TrackInfo],
                                              backend: any UDFBlockReadable) throws -> UInt64 {
        guard expected.supportsLiveUDFAppend, let baseline = expected.appendBaseline,
              expected.tracks == liveTracks,
              let geometry = StagingPlanner.resolveActiveUDFSessionGeometry(from: liveTracks),
              geometry.nextWritableLBA != nil, geometry.sessionStartLBA == expected.latestSessionStartLBA
        else { throw BurnEngineError.mediaChanged }
        let fresh = HardwareScanner.probeRecordedMedia(expected, backend: backend, canWriteDrive: true, hasXorriso: false)
        guard fresh.supportsLiveUDFAppend, fresh.appendBaseline == baseline,
              let vat = fresh.latestSessionLastRecordedLBA, vat == expected.latestSessionLastRecordedLBA,
              vat <= geometry.lastRecordedLBA else { throw BurnEngineError.mediaChanged }
        return vat
    }

    private static func verifyRevivalLanding(
        device: DRDevice, driveRegistryID: UInt64, target: ISORevivalTarget,
        sectors: [UInt64: Data], expectedPayload: String?, driveID: String, finalized: Bool = false, cancelHandle: OperationCancelHandle?
    ) throws {
        // DiskRecording can report Done while the operating system is still rebuilding IOMedia.
        let deadline = ProcessInfo.processInfo.systemUptime + 25
        let orderedSectors = sectors.sorted { $0.key < $1.key }
        var liveID: UInt64?
        var lastReadFailure: Error?
        while ProcessInfo.processInfo.systemUptime < deadline {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            guard device.isValid(), !device.trayIsOpen() else {
                throw BurnEngineError.mediaChanged(technicalDetail: "写后回读：光驱失效或托盘已打开。")
            }
            let id = HardwareScanner.liveMediaRegistryID(forOpticalDriveRegistryID: driveRegistryID)
            if let id, let liveID, id != liveID {
                throw BurnEngineError.mediaChanged(technicalDetail: "写后回读：恢复的 IOMedia 再次被替换。")
            }
            let media = HardwareScanner.readMedia(from: device.status() as? [String: Any] ?? [:])
            if media.state == .present, let id, media.registryEntryID == id {
                do {
                    guard target.matchesWrittenMedia(media, finalized: finalized) else {
                        throw BurnEngineError.burnFailed("光驱尚未确认新的区段、轨道或剩余可写空间。")
                    }
                    liveID = id
                    let reader = try RawSectorReaderBackend(url: rawDiscURL(media))
                    for (lba, expected) in orderedSectors {
                        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                        guard try reader.readAlignedSectors(lba: lba, count: 1) == expected else {
                            throw BurnEngineError.burnFailed("写后回读与预期落点的镜像扇区不一致（LBA \(lba)）。")
                        }
                    }
                    if sectors.count == 2, let vat = orderedSectors.last?.key {
                        var observed = media
                        observed.tracks = HardwareScanner.queryTracks(forDriveID: driveID,
                            drutilPath: ToolchainDetector.detect().drutilPath, cancelHandle: cancelHandle)
                        let fresh = HardwareScanner.probeRecordedMedia(observed, backend: reader,
                            canWriteDrive: true, hasXorriso: false)
                        guard fresh.latestSessionStartLBA == target.nextWritableLBA,
                              fresh.latestSessionLastRecordedLBA == vat,
                              case let .udfVAT(_, _, _, payload, _, _, _, _) = fresh.appendBaseline,
                              payload == expectedPayload,
                              !fresh.latestSessionReadFailed, fresh.recoveryInfo == nil,
                              finalized || (fresh.supportsLiveUDFAppend &&
                                  StagingPlanner.resolveActiveUDFSessionGeometry(from: observed.tracks)?.nextWritableLBA != nil)
                        else { throw BurnEngineError.burnFailed("已写入，尚未确认新目录或下一次追加位置。") }
                    }
                    if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                    guard device.isValid(), !device.trayIsOpen(),
                          HardwareScanner.liveMediaRegistryID(forOpticalDriveRegistryID: driveRegistryID) == id else {
                        throw BurnEngineError.mediaChanged(technicalDetail: "回读期间盘片已离开或被替换。")
                    }
                    return
                } catch BurnEngineError.cancelled {
                    throw BurnEngineError.cancelled
                } catch {
                    if case BurnEngineError.mediaChanged = error { throw error }
                    lastReadFailure = error
                }
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        if let lastReadFailure { throw lastReadFailure }
        throw BurnEngineError.operationTimedOut("等待光驱重建 IOMedia 并回读救活落点（25 秒）。")
    }

    private static func executeRevivalOverSCSI(
        context: DiscRevivalLockContext, built: UDFBuildResult?, drive: DriveInfo, bsdName: String,
        driveRegistryID: UInt64, requireInstance: @escaping @Sendable () throws -> Void,
        cancelHandle: OperationCancelHandle?, progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws -> DiscRevivalOutcome {
        guard let scsi = findMatchingSCSIAuthoringDrive(for: drive), scsi.opticalDriveRegistryID == driveRegistryID else {
            throw BurnEngineError.driveNotFound(drive.id)
        }
        return try await runBlocking(cancelHandle: cancelHandle) {
            let instance = context.request.expectedMediaRegistryID
            let binding = try OpticalDiskBinding(name: bsdName, driveID: driveRegistryID, mediaID: instance)
            let monitor = try OpticalMediaInstanceMonitor(driveID: driveRegistryID, expectedID: instance)
            let liveID = { HardwareScanner.liveMediaRegistryID(forOpticalDriveRegistryID: driveRegistryID) }
            let checkBeforeLock = {
                if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                try requireInstance()
                guard !monitor.observedDifferentMedia else {
                    throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 取锁前监控到其他 IOMedia。")
                }
            }
            progress(OperationUpdate(phase: L10n.tr("progress.revive.prepare_repair"), fractionCompleted: 0.24,
                                     message: L10n.tr("engine.progress.checking_not_swapped")))
            try checkBeforeLock()
            try cancelHandle?.beginMediaOperation()
            guard SCSIMMCSession.unmountBSDDiskIfNeeded(binding, monitor: monitor) else {
                throw BurnEngineError.burnFailed("无法卸载当前光盘卷。")
            }

            let outcome: DiscRevivalOutcome
            do {
                let session = try SCSIMMCSession(drive: scsi)
                defer { session.close() }
                session.checkMediaContinuity = {
                    if monitor.observedDifferentMedia { throw BurnEngineError.mediaChanged }
                }
                try session.obtainExclusiveAccess(beforeEachAttempt: checkBeforeLock, maximumSuccessfulAttemptSeconds: 1)
                outcome = try runRevivalInLock(session: session, context: context, built: built,
                    liveMediaRegistryID: liveID, observedDifferentMedia: { monitor.observedDifferentMedia },
                    cancelHandle: cancelHandle) { done, total in
                        progress(OperationUpdate(phase: L10n.tr("engine.progress.repairing_disc"), fractionCompleted: 0.3 + 0.5 * Double(done) / Double(total),
                                                 message: L10n.tr("engine.progress.writing_changes_keep_connected"), canCancel: false))
                    }
            } catch {
                // A failure can mean a disconnect or a partial write. Do not
                // ask the kernel to mount a volume whose state is still unknown.
                throw error
            }
            if outcome.completedStep == .mutatedMediaUncertainState { return outcome }
            let remount = drive.media.volumePath != nil && !monitor.observedDifferentMedia && liveID() == instance
            let mounted = remount && SCSIMMCSession.mountBSDDisk(binding, monitor: monitor)
            return revivalOutcome(outcome.completedStep, verified: outcome.verifiedTargetLBA,
                remountAttempted: remount, remountSucceeded: mounted,
                warning: remount && !mounted ? "操作已完成。访达暂时打不开光盘，请稍后刷新，不要重复写入。" : nil)
        }
    }

    package static func runRevivalInLock(
        session: SCSIMMCSession, context: DiscRevivalLockContext, built: UDFBuildResult?,
        liveMediaRegistryID: @escaping () -> UInt64?, observedDifferentMedia: @escaping () -> Bool,
        cancelHandle: OperationCancelHandle? = nil, progress: ((UInt64, UInt64) -> Void)? = nil
    ) throws -> DiscRevivalOutcome {
        let request = context.request
        if request.config.testBurnOnly { throw BurnEngineError.testWriteNotSupported }
        guard request.attempt.canStart else {
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 救活：已使用过此操作确认。")
        }
        let initialCount = session.nonReadOnlyCDBCount
        // Invalidate the confirmation before releasing the drive lease after any possible mutation.
        defer { if session.nonReadOnlyCDBCount > initialCount { request.attempt.invalidate() } }
        do {
            switch request.recoveryInfo.strategy {
            case .appendOpenPacketUDFVAT:
                guard let built else {
                    throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 救活：开放轨道缺少已复核的写入镜像。")
                }
                let verifiedVAT = try SCSIMMCSession.executeOpenPacketRevivalInLock(session: session, context: context, built: built,
                    liveMediaRegistryID: liveMediaRegistryID, observedDifferentMedia: observedDifferentMedia,
                    cancelHandle: cancelHandle, progress: progress)
                return revivalOutcome(.sessionWrittenAndVerified, verified: verifiedVAT)
            case .sealDamagedTrackOnly:
                let step = try SCSIMMCSession.executeSealDamagedTrackInLock(session: session, context: context,
                    liveMediaRegistryID: liveMediaRegistryID, observedDifferentMedia: observedDifferentMedia,
                    cancelHandle: cancelHandle)
                return revivalOutcome(step)
            default:
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 救活：当前策略不适用于锁内写入或闭轨。")
            }
        } catch {
            guard session.nonReadOnlyCDBCount > initialCount else { throw error }
            return uncertainRevivalOutcome(error)
        }
    }

    private static func revivalOutcome(
        _ step: DiscRevivalCompletedStep, verified: UInt64? = nil, remountAttempted: Bool = false,
        remountSucceeded: Bool = false, ejectSucceeded: Bool? = nil,
        warning: String? = nil, technicalDetail: String? = nil
    ) -> DiscRevivalOutcome {
        DiscRevivalOutcome(completedStep: step, shouldConsumeStagedItems: step == .sessionWrittenAndVerified,
            mustForceRescan: true, remountAttempted: remountAttempted, remountSucceeded: remountSucceeded,
            ejectSucceeded: ejectSucceeded, verifiedTargetLBA: verified, warningMessage: warning, technicalDetail: technicalDetail)
    }

    private static func uncertainRevivalOutcome(_ error: Error) -> DiscRevivalOutcome {
        let info = BurnEngineError.presentable(from: error)
        return revivalOutcome(.mutatedMediaUncertainState,
            warning: "无法确认写入进度。请等待光驱停止并重新扫描，切勿直接重试。",
            technicalDetail: info.technicalDetail ?? info.message)
    }

    /// Checks whether an MMC `profile` belongs to the same rewritable media family confirmed by the user pre-lock.
    package static func profileMatchesExpectedRewritableMedia(_ profile: MMCProfile, expectedMediaType: String) -> Bool {
        let lower = expectedMediaType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "cd-rw" { return profile == .cdRW }
        if lower.contains("dvd+rw") {
            return profile == .dvdPlusRW || profile == .dvdPlusRWDL
        }
        if lower.contains("dvd-rw") {
            return profile == .dvdRWSequential || profile == .dvdRWRestrictedOverwrite
        }
        if lower.contains("dvd-ram") {
            return profile == .dvdRAM
        }
        if lower.contains("bd-re") {
            return profile == .bdRE
        }
        return profile.isRandomWritable || profile == .dvdRWSequential
    }

    /// Re-verifies inside an exclusive SCSI lock that the inserted write-once open packet track still matches
    /// the exact track geometry AND exact 2048-byte raw VAT ICB sector used to build the CoW delta.
    package static func verifyOpenPacketVATIdentityInLock(
        session: SCSIMMCSession,
        openTrackNumber: UInt16,
        expectedTrackStartLBA: UInt64,
        expectedNWA: UInt64,
        requiredBlocks: UInt64,
        expectedVATLBA: UInt64?,
        expectedVATSector: Data?,
        expectedCDRW: Bool = false
    ) throws -> MMCProfile {
        let liveProfile = try session.getCurrentProfile()
        guard liveProfile.isWriteOnceVATCandidate, (liveProfile == .cdRW) == expectedCDRW else {
            throw BurnEngineError.mediaChanged
        }
        let liveMMCTrack = try session.readTrackInformation(trackNumber: openTrackNumber)
        guard liveMMCTrack.trackNumber == openTrackNumber, !liveMMCTrack.damage, !liveMMCTrack.blank,
              liveProfile != .cdRW || (liveMMCTrack.packet && !liveMMCTrack.fixedPacket),
              liveMMCTrack.nwaValid,
              UInt64(liveMMCTrack.nextWritableAddress) == expectedNWA,
              UInt64(liveMMCTrack.trackStartAddress) == expectedTrackStartLBA,
              UInt64(liveMMCTrack.freeBlocks) >= requiredBlocks else {
            throw BurnEngineError.mediaChanged
        }
        guard let prevVATLBA = expectedVATLBA,
              prevVATLBA <= UInt64(UInt32.max),
              let expectedSector = expectedVATSector,
              expectedSector.count == UDFSpec.sectorSize else {
            throw BurnEngineError.mediaChanged
        }
        let liveVATSector = try session.readSectors(startLBA: UInt32(prevVATLBA), sectorCount: 1)
        guard liveVATSector == expectedSector else {
            throw BurnEngineError.mediaChanged
        }
        return liveProfile
    }

    /// Re-verifies inside an exclusive SCSI lock that the inserted rewritable disc matches the pre-lock fingerprint
    /// (media family, blank/recorded state, and raw signature sectors) BEFORE issuing any destructive CDB.
    package static func verifyRewritableFingerprintInLock(
        _ fingerprint: RewritableMediaPreLockFingerprint,
        on session: SCSIMMCSession
    ) throws -> (profile: MMCProfile, discInfo: MMCDiscInfo) {
        let profile = try session.getCurrentProfile()
        let discInfo = try session.readDiscInformation()
        guard discInfo.erasable || profile.isRandomWritable || profile == .dvdRWSequential else {
            throw BurnEngineError.burnFailed("当前光盘（\(profile.displayName)）不是可擦写随机覆写介质，已中止初始化。")
        }
        guard profileMatchesExpectedRewritableMedia(profile, expectedMediaType: fingerprint.expectedMediaType) else {
            throw BurnEngineError.mediaChanged
        }
        if fingerprint.expectedIsBlank {
            let plusRW = profile == .dvdPlusRW || profile == .dvdPlusRWDL
            if discInfo.discStatus == 0 || (plusRW && discInfo.bgFormatStatus == 0) {
                return (profile, discInfo)
            }
            guard profile == .dvdPlusRW, discInfo.erasable, discInfo.discStatus == 2,
                  discInfo.lastSessionStatus == 3, [1, 3].contains(discInfo.bgFormatStatus),
                  discInfo.numberOfSessions == 1, discInfo.firstTrackInLastSession == 1,
                  discInfo.lastTrackInLastSession == 1, fingerprint.hasErasedDVDPlusRWEvidence,
                  let blocks = fingerprint.erasedDVDPlusRWBlocks else { throw BurnEngineError.mediaChanged }
            if discInfo.bgFormatStatus != 1, fingerprint.expectedSampleSectors[272]?.contains(where: { $0 != 0 }) == true {
                throw BurnEngineError.mediaChanged
            }
            let capacity = try session.readCapacity()
            guard capacity.blockSize == UDFSpec.sectorSize, capacity.totalBlocks == blocks else {
                throw BurnEngineError.mediaChanged
            }
        } else {
            guard discInfo.discStatus != 0, fingerprint.hasRequiredEvidence else {
                throw BurnEngineError.mediaChanged
            }
        }
        for (lba, expectedBytes) in fingerprint.expectedSampleSectors.sorted(by: { $0.key < $1.key }) {
            let liveBytes = try session.readSectors(startLBA: lba, sectorCount: 1)
            guard liveBytes == expectedBytes else { throw BurnEngineError.mediaChanged }
        }
        return (profile, discInfo)
    }

    // macOS can detach the whole IOMedia during ObtainExclusiveAccess. Only
    // accept it with independent evidence for the same recorded or erased DVD+RW.
    package static func checkLockedRWIdentity(
        _ session: SCSIMMCSession, fingerprint: RewritableMediaPreLockFingerprint,
        expected: UInt64, live: UInt64?, differentMedia: Bool
    ) throws {
        guard session.hasExclusiveAccess, expected != 0, !differentMedia else { throw BurnEngineError.mediaChanged }
        if live == expected && !fingerprint.hasErasedDVDPlusRWEvidence { return }
        guard live == nil || live == expected, fingerprint.expectedMediaType == "DVD+RW" else {
            throw BurnEngineError.mediaChanged
        }
        if fingerprint.expectedIsBlank {
            guard fingerprint.hasErasedDVDPlusRWEvidence else { throw BurnEngineError.mediaChanged }
        } else {
            guard [UInt32(0), 16, 256, 272].allSatisfy({ fingerprint.expectedSampleSectors[$0]?.count == UDFSpec.sectorSize }),
                  fingerprint.expectedSampleSectors.values.filter({ $0.contains { $0 != 0 } }).count >= 2 else {
                throw BurnEngineError.mediaChanged
            }
        }
        try session.testUnitReadyStrictNoUnitAttention()
        _ = try session.getMediaEventStatus()
        // Check again immediately before the first write, after local image preparation.
        let (_, info) = try verifyRewritableFingerprintInLock(fingerprint, on: session)
        if fingerprint.expectedIsBlank && live == nil && (info.discStatus != 2 || info.bgFormatStatus == 0) {
            throw BurnEngineError.mediaChanged
        }
    }

    /// Executes the exclusive-lock portion of `formatRewritableAsLiveUDF` on an open `SCSIMMCSession`
    /// (also directly testable offline via `MockSCSIMMCTransport`).
    package static func executeRewritableFormatInLock(
        session: SCSIMMCSession,
        fingerprint: RewritableMediaPreLockFingerprint,
        verifyIdentity: @escaping () throws -> Void,
        verifyLockedIdentity: (() throws -> Void)? = nil,
        sanitizedLabel: String,
        stagedMutations: [UDFLiveMutation],
        headURL: URL,
        cancelHandle: OperationCancelHandle?,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) throws {
        try session.obtainExclusiveAccess(beforeEachAttempt: verifyIdentity, maximumSuccessfulAttemptSeconds: 1)
        try session.waitUntilReady(timeoutSeconds: 30, cancelHandle: cancelHandle, abortOnUnitAttention: true)
        let checkLocked = verifyLockedIdentity ?? verifyIdentity
        try checkLocked()
        session.verifyFirstMutation = {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            try checkLocked()
        }
        defer { session.verifyFirstMutation = nil }

        // CRITICAL: Re-verify media identity under exclusive lock BEFORE sending any destructive CDB!
        var (profile, discInfo) = try verifyRewritableFingerprintInLock(fingerprint, on: session)

        // Perform MMC profile-specific pre-formatting BEFORE reading final capacity or writing LBA 0!
        switch profile {
        case .cdRW:
            guard fingerprint.expectedIsBlank else { throw BurnEngineError.mediaChanged }
            try initializeCDRW(session, label: sanitizedLabel, mutations: stagedMutations, headURL: headURL,
                               verifyIdentity: verifyIdentity, cancel: cancelHandle, progress: progress)
            return
        case .dvdPlusRW, .dvdPlusRWDL:
            if discInfo.bgFormatStatus == 0 {
                progress(OperationUpdate(phase: L10n.fmt("engine.progress.init_media_format", "DVD+RW"), fractionCompleted: 0.16, message: L10n.tr("engine.progress.init_minutes_msg"), canCancel: false))
                try session.formatDVDPlusRW(timeoutSeconds: 180, cancelHandle: cancelHandle)
            }
        case .bdRE:
            // A failed READ CAPACITY on recorded media is not evidence that
            // the disc needs formatting. Propagate it from the check below.
            if discInfo.discStatus == 0 {
                progress(OperationUpdate(phase: L10n.fmt("engine.progress.init_media_format", "BD-RE"), fractionCompleted: 0.16, message: L10n.tr("engine.progress.init_minutes_msg"), canCancel: false))
                try session.formatBDRE(timeoutSeconds: 300, cancelHandle: cancelHandle)
            }
        case .dvdRWSequential:
            progress(OperationUpdate(phase: L10n.fmt("engine.progress.init_media_format", "DVD-RW"), fractionCompleted: 0.16, message: L10n.tr("engine.progress.init_minutes_msg"), canCancel: false))
            try session.formatDVDRWRestrictedOverwrite(timeoutSeconds: 300, cancelHandle: cancelHandle)
            profile = try session.getCurrentProfile()
            guard profile == .dvdRWRestrictedOverwrite else {
                throw BurnEngineError.burnFailed("DVD-RW 未能切换到 Restricted Overwrite 模式（当前模式：\(profile.displayName)）。")
            }
        case .dvdRWRestrictedOverwrite, .dvdRAM:
            break
        default:
            throw BurnEngineError.burnFailed("当前光盘模式（\(profile.displayName)）不支持设置为直接读写。")
        }

        // Query exact post-format logical capacity via READ CAPACITY (10) (0x25).
        let capacity = try session.readCapacity()
        guard capacity.blockSize == UInt32(UDFSpec.sectorSize),
              capacity.totalBlocks >= 2048,
              capacity.totalBlocks <= UInt64(UInt32.max) else {
            throw BurnEngineError.burnFailed("光驱返回的可擦写容量无效（blocks=\(capacity.totalBlocks), blockSize=\(capacity.blockSize)）。")
        }
        let exactTotalBlocks = UInt32(capacity.totalBlocks)
        let needsSparable = (profile == .dvdPlusRW || profile == .dvdPlusRWDL || profile == .dvdRWRestrictedOverwrite)
        let eccAlign = profile.eccAlignmentBlocks

        progress(OperationUpdate(
            phase: L10n.tr("engine.progress.prepare_write_disc"),
            fractionCompleted: 0.28,
            message: L10n.tr("engine.progress.creating_directory"),
            canCancel: false
        ))

        let plan = try UDFLiveSessionBuilder.buildOverwriteUDFPlan(
            volumeName: sanitizedLabel,
            totalBlocks: exactTotalBlocks,
            mutations: stagedMutations,
            includeSparablePartition: needsSparable,
            eccAlignmentBlocks: eccAlign,
            headOutputURL: headURL, cancelHandle: cancelHandle
        )

        guard plan.headBlocks <= exactTotalBlocks,
              UInt64(plan.headBlocks) % eccAlign == 0 else {
            throw BurnEngineError.burnFailed("生成的 UDF 头部镜像容量或 ECC 对齐校验失败。")
        }
        for extent in plan.tailExtents {
            guard extent.data.count % UDFSpec.sectorSize == 0 else {
                throw BurnEngineError.burnFailed("UDF 末尾描述符未按 2048 字节对齐。")
            }
            let extBlocks = UInt64(extent.data.count / UDFSpec.sectorSize)
            guard UInt64(extent.lba) % eccAlign == 0,
                  extBlocks > 0,
                  extBlocks % eccAlign == 0,
                  UInt64(extent.lba) + extBlocks <= UInt64(exactTotalBlocks) else {
                throw BurnEngineError.burnFailed("UDF 末尾描述符未按 \(eccAlign) 扇区 ECC 对齐或超出容量上限（LBA=\(extent.lba), blocks=\(extBlocks)）。")
            }
        }

        let writeChunk = Int(max(1, min(eccAlign, 32)))
        progress(OperationUpdate(phase: L10n.tr("engine.progress.initializing_disc"), fractionCompleted: 0.36, message: L10n.tr("engine.progress.writing_dir_files"), canCancel: false))
        try session.writeFileStream(
            from: plan.headImageURL,
            startLBA: 0,
            chunkSectors: writeChunk,
            cancelHandle: cancelHandle
        ) { done, total in
            let frac = total > 0 ? (0.36 + 0.46 * (Double(done) / Double(total))) : 0.6
            progress(OperationUpdate(phase: L10n.tr("engine.progress.initializing_disc"), fractionCompleted: frac, message: L10n.tr("engine.progress.writing_dir_files_keep"), canCancel: false))
        }

        progress(OperationUpdate(phase: L10n.tr("engine.progress.initializing_disc"), fractionCompleted: 0.85, message: L10n.tr("engine.progress.saving_disc_info"), canCancel: false))
        for extent in plan.tailExtents {
            try session.writeSectors(startLBA: extent.lba, data: extent.data, chunkSectors: writeChunk, cancelHandle: cancelHandle)
        }

        progress(OperationUpdate(phase: L10n.tr("engine.progress.finishing_init"), fractionCompleted: 0.94, message: L10n.tr("engine.progress.finishing_write_keep"), canCancel: false))
        try session.synchronizeCache(timeoutSeconds: 120, cancelHandle: cancelHandle, abortOnUnitAttention: true)
        progress(OperationUpdate(phase: L10n.tr("engine.progress.verifying_dir"), fractionCompleted: 0.97, message: L10n.tr("engine.progress.verifying_dir_keep"), canCancel: false))
        do {
            try plan.verifyDirectory(read: session.readSectors)
        } catch let error as BurnEngineError {
            throw error
        } catch {
            throw BurnEngineError.unconfirmedWrite(written: true, detail: error.localizedDescription)
        }
    }

    /// Stages user files into a local temporary snapshot (skipping symlinks via `O_NOFOLLOW`, verifying regular files
    /// are readable & fit capacity) BEFORE any destructive MMC `FORMAT UNIT` command is sent.
    private static func stageLocalSnapshotForOverwriteUDF(
        items: [StagedItem],
        into stagingRoot: URL,
        ignoreMacOSMetadata: Bool,
        estimatedCapacityBytes: UInt64,
        cancelHandle: OperationCancelHandle?
    ) throws -> [UDFLiveMutation] {
        let fm = FileManager.default
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        var totalStagedBytes: UInt64 = 0
        var mutations: [UDFLiveMutation] = []

        let sources = try UDFLiveSessionBuilder.mutations(fromStagedItems: items,
            ignoreMacOSMetadata: ignoreMacOSMetadata, cancelHandle: cancelHandle)
        for source in sources {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            switch source {
            case .createDirectory(let name):
                try fm.createDirectory(at: stagingRoot.appendingPathComponent(name, isDirectory: true),
                                       withIntermediateDirectories: true)
                mutations.append(source)
            case .addOrReplaceFile(let name, let input):
                let file = stagingRoot.appendingPathComponent(name, isDirectory: false)
                let bytes = try BurnSnapshot.copyRegular(input, to: file, cancel: cancelHandle)
                totalStagedBytes = totalStagedBytes.addingFileSize(bytes)
                mutations.append(.addOrReplaceFile(relativePath: name, sourceURL: file))
            default:
                throw BurnEngineError.invalidStagedName("不支持的文件类型")
            }
        }
        if !items.isEmpty && mutations.isEmpty { throw BurnEngineError.emptyStagingList }

        // Conservative pre-format capacity check (leave ~8 MiB headroom for UDF metadata & Sparable area).
        if estimatedCapacityBytes > 8 * 1024 * 1024, totalStagedBytes > estimatedCapacityBytes - 8 * 1024 * 1024 {
            throw BurnEngineError.burnFailed("待写入文件总大小（\(ByteFormatting.string(from: totalStagedBytes))）超出可擦写光盘预计可用容量，已在擦除前中止。")
        }
        return mutations
    }

    /// Performs a Copy-on-Write incremental sync (add/overwrite/delete/rename/relabel) on an appendable
    /// Windows Live File System (`UDF 2.01 + VAT`) disc, preserving untouched historical file extents with zero re-copy.
    /// Automatically chooses between:
    /// - `DRBurn` + 257-sector Windows 11 Session Header when the previous session is closed (Windows Live FS eject state), or
    /// - Direct user-space `SCSIMMCSession` incremental packet write when the previous track is still open.
    @discardableResult
    public static func syncUDFLiveDisc(
        stagedItems: [StagedItem],
        extraMutations: [UDFLiveMutation] = [],
        conflictPolicy: UDFConflictPolicy = .ask,
        drive: DriveInfo,
        config: BurnConfiguration,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws -> LiveUDFWriteOutcome {
        try requireHealthyAppendSource(drive.media)
        let effectiveItems = filteredTopLevelItems(stagedItems, ignoreMacOSMetadata: config.ignoreMacOSMetadata)
        let trimmedLabel = StagingPlanner.sanitizeUDFVolumeName(config.volumeName)
        let changesName = !config.volumeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && trimmedLabel != drive.media.bestDisplayVolumeName
        guard !effectiveItems.isEmpty || !extraMutations.isEmpty || changesName else {
            throw BurnEngineError.emptyStagingList
        }
        let canWriteMedia = drive.capabilities.canWrite(mediaType: drive.media.mediaType, mediaClass: drive.media.mediaClass)
        guard canWriteMedia else { throw BurnEngineError.driveReadOnly }
        guard drive.media.supportsLiveUDFAppend else {
            throw BurnEngineError.burnFailed("这张光盘暂时无法继续添加或整理文件。")
        }
        if config.testBurnOnly && !drive.supportsHardwareTestWriteForCurrentMedia {
            throw BurnEngineError.testWriteNotSupported
        }

        let leaseToken = try DriveIOGate.shared.acquire(driveID: drive.id, kind: .burn)
        var leaseTransferred = false
        defer {
            if !leaseTransferred {
                DriveIOGate.shared.release(driveID: drive.id, token: leaseToken)
                HardwareScanner.invalidateProbeCache(forDriveID: drive.id)
            }
        }

        guard let device = HardwareScanner.findDRDevice(matchingDriveID: drive.id) else {
            throw BurnEngineError.driveNotFound(drive.id)
        }
        let current = try validateCurrentMedia(drive, on: device, requiresIdentity: true)
        guard let bsdName = current.bsdName ?? drive.media.bsdName else {
            throw BurnEngineError.missingMediaDevice
        }
        let rawDeviceURL = URL(fileURLWithPath: "/dev/r\(bsdName)")
        let eccAlign: UInt64 = drive.media.mediaClass == .cd ? 1 : (drive.media.mediaClass == .bluRay ? UDFSpec.bdECCBlockSectors : UDFSpec.dvdECCBlockSectors)

        progress(OperationUpdate(phase: L10n.tr("engine.progress.checking_disc"), fractionCompleted: 0.06, message: L10n.tr("engine.progress.checking_free_space")))

        // Obtain live track geometry: prefer drutil trackinfo (doesn't require exclusive SCSI lock while mounted),
        // falling back to direct SCSI MMC probe if needed.
        let toolchain = ToolchainDetector.detect()
        let liveTracks = HardwareScanner.queryTracks(
            forDriveID: drive.id,
            drutilPath: toolchain.drutilPath,
            cancelHandle: cancelHandle
        )

        guard let geometry = StagingPlanner.resolveActiveUDFSessionGeometry(from: liveTracks),
              let liveNWA = geometry.nextWritableLBA else {
            throw BurnEngineError.multiSessionOffsetsUnavailable
        }
        let previousSessionStartLBA = geometry.sessionStartLBA
        let previousLastRecordedLBA = geometry.lastRecordedLBA
        let isOpenPacketTrack = geometry.isOpenPacketTrack
        let openTrackNumber = geometry.activeTrackNumber
        if isOpenPacketTrack && config.testBurnOnly {
            throw BurnEngineError.testWriteNotSupported
        }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiscDeck-LiveUDF-Sync-\(UUID().uuidString)", isDirectory: true)
        let sessionURL = tempRoot.appendingPathComponent("udf_vat_delta.iso")
        var cleanupTransferred = false
        defer {
            if !cleanupTransferred {
                try? FileManager.default.removeItem(at: tempRoot)
            }
        }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        progress(OperationUpdate(phase: L10n.tr("progress.burn.prepare_save"), fractionCompleted: 0.14, message: L10n.tr("engine.progress.organizing_changes")))

        let buildResult = try await runBlocking(cancelHandle: cancelHandle) {
            var mutations = extraMutations
            mutations.append(contentsOf: try UDFLiveSessionBuilder.mutations(
                fromStagedItems: effectiveItems,
                ignoreMacOSMetadata: config.ignoreMacOSMetadata, cancelHandle: cancelHandle
            ))
            if changesName {
                mutations.append(.setVolumeLabel(trimmedLabel))
            }
            let backend = RecordedSectorBackend(base: try RawSectorReaderBackend(url: rawDeviceURL),
                ranges: HardwareScanner.recordedRanges(from: liveTracks, through: previousLastRecordedLBA,
                                                       allowInferredEnd: true))
            let vat = try validatedAppendSource(drive.media, liveTracks: liveTracks, backend: backend)
            let result = try UDFLiveSessionBuilder.buildIncrementalVATSession(
                previousBackend: backend,
                conflictPolicy: conflictPolicy,
                minimumClosedBlocks: minimumClosedBlocks(for: drive),
                previousSessionStartLBA: previousSessionStartLBA,
                previousLastRecordedLBA: vat,
                nextWritableLBA: liveNWA,
                mutations: mutations,
                includeSessionHeader: !isOpenPacketTrack,
                eccAlignmentBlocks: eccAlign,
                allowSession1Anchor: isOpenPacketTrack,
                outputURL: sessionURL, cancelHandle: cancelHandle
            )
            guard case let .udfVAT(lba, _, icb, payload, _, _, _, _) = drive.media.appendBaseline,
                  result.previousVATICBLBA == lba, result.previousVATICBSectorSHA256 == icb,
                  result.previousVATPayloadSHA256 == payload else { throw BurnEngineError.mediaChanged }
            return result
        }

        guard buildResult.totalBlocks <= current.blocksFree else {
            throw BurnEngineError.burnFailed("增量写入数据超过光盘剩余容量。")
        }

        if !isOpenPacketTrack {
            guard let id = current.registryEntryID, let type = current.mediaType,
                  let driveRegistryID = HardwareScanner.opticalDriveRegistryID(for: device),
                  let blank = liveTracks.first(where: { $0.lifecycleState == .blankWritable && $0.startLBA == liveNWA }),
                  let vat = buildResult.vatICBLBA, vat == buildResult.lastRecordedLBA, vat > liveNWA + 256
            else { throw BurnEngineError.cannotIdentifyMedia }
            let target = ISORevivalTarget(mediaRegistryID: id, mediaType: type,
                sessionCount: current.sessionCount, trackCount: current.trackCount, blocksUsed: current.blocksUsed,
                targetSessionNumber: blank.sessionNumber, targetTrackNumber: blank.trackNumber, nextWritableLBA: liveNWA, requiresRevivalReserve: false)
            let source = try RawSectorReaderBackend(url: sessionURL)
            let expected = [liveNWA + 256: try source.readAlignedSectors(lba: 256, count: 1),
                            vat: try source.readAlignedSectors(lba: vat - liveNWA, count: 1)]
            let producer = try ISOFileTrackProducer(fileURL: sessionURL, isDVDOrNewer: drive.media.mediaClass != .cd,
                requiresAppendableMedia: true, strictRevivalTarget: target)
            guard let track = DRTrack(producer: producer) else {
                throw BurnEngineError.burnFailed("无法准备追加刻录轨道。")
            }
            track.setProperties(producer.trackProperties)
            var syncConfig = config
            syncConfig.preset = .liveUDFVAT
            syncConfig.ejectAfterBurn = false
            let deviceBox = SendableBox(device)
            let submission = DRBurnSubmission(onSubmission: {})
            let operationCancel = cancelHandle ?? OperationCancelHandle()
            cleanupTransferred = true
            leaseTransferred = true
            do {
                try await executeDRBurn(device: device, drive: drive, layout: track, config: syncConfig,
                    leaseToken: leaseToken, tempCleanupURL: tempRoot, trackProducer: producer,
                    submission: submission, postWriteVerification: {
                        try verifyRevivalLanding(device: deviceBox.value, driveRegistryID: driveRegistryID,
                            target: target, sectors: expected, expectedPayload: buildResult.emittedPayloadSHA256, driveID: drive.id, finalized: config.finalizeDisc,
                            cancelHandle: operationCancel)
                        if config.ejectAfterBurn, !operationCancel.isCancelled { submission.recordEjection(deviceBox.value.ejectMedia()) }
                    }, cancelHandle: operationCancel, progress: progress)
            } catch {
                switch submission.failureState(producer: producer) {
                case .written: throw BurnEngineError.unconfirmedWrite(written: true, detail: error.localizedDescription)
                case .uncertain: throw BurnEngineError.unconfirmedWrite(written: false, detail: error.localizedDescription)
                case .notSubmitted, .rejected: throw error
                }
            }
            return LiveUDFWriteOutcome(ejectSucceeded: submission.ejectSucceeded)
        } else {
            // Open incremental packet track -> direct user-space SCSI MMC-5/6 WRITE(10) + SYNCHRONIZE CACHE
            guard !config.testBurnOnly else {
                throw BurnEngineError.testWriteNotSupported
            }
            guard liveNWA <= UInt64(UInt32.max),
                  liveNWA + buildResult.totalBlocks <= UInt64(UInt32.max) + 1 else {
                throw BurnEngineError.burnFailed("增量写入位置超出 32 位 LBA 上限。")
            }
            guard let scsiDrive = findMatchingSCSIAuthoringDrive(for: drive) else {
                throw BurnEngineError.driveNotFound(drive.id)
            }
            guard let identity = current.registryEntryID,
                  let driveID = HardwareScanner.opticalDriveRegistryID(for: device),
                  scsiDrive.opticalDriveRegistryID == driveID else { throw BurnEngineError.cannotIdentifyMedia }
            let binding = try OpticalDiskBinding(name: bsdName, driveID: driveID, mediaID: identity)
            let monitor = try OpticalMediaInstanceMonitor(driveID: driveID, expectedID: identity)
            progress(OperationUpdate(phase: L10n.tr("progress.burn.prepare_save"), fractionCompleted: 0.25, message: L10n.tr("engine.progress.preparing_drive_keep"), canCancel: false))
            let deviceBox = SendableBox(device)
            return try await runBlocking(cancelHandle: cancelHandle) {
                _ = try validateCurrentMedia(drive, on: deviceBox.value, requiresIdentity: true)
                guard binding.isCurrent(monitor) else { throw BurnEngineError.mediaChanged }
                try cancelHandle?.beginMediaOperation()
                guard SCSIMMCSession.unmountBSDDiskIfNeeded(binding, monitor: monitor) else {
                    throw BurnEngineError.burnFailed("无法卸载当前光盘卷（可能正被访达或其他程序占用），已中止写入以保护光盘。")
                }
                let session = try SCSIMMCSession(drive: scsiDrive)
                do {
                    defer { session.close() }
                    try session.obtainExclusiveAccess(beforeEachAttempt: {
                        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                        guard binding.isCurrent(monitor) else { throw BurnEngineError.mediaChanged }
                    })
                    session.checkMediaContinuity = {
                        if monitor.observedDifferentMedia { throw BurnEngineError.mediaChanged }
                    }
                    try session.waitUntilReady(timeoutSeconds: 30, cancelHandle: cancelHandle, abortOnUnitAttention: true)
                    let actual = try HardwareScanner.checkedMediaRegistryID(forOpticalDriveRegistryID: driveID)
                    guard actual == nil || actual == identity, !monitor.observedDifferentMedia else {
                        throw BurnEngineError.mediaChanged
                    }

                    // Re-verify profile, live NWA, track start, free blocks, and exact 2048-byte raw VAT ICB under exclusive lock!
                    let liveProfile = try verifyOpenPacketVATIdentityInLock(
                        session: session,
                        openTrackNumber: openTrackNumber,
                        expectedTrackStartLBA: previousSessionStartLBA,
                        expectedNWA: liveNWA,
                        requiredBlocks: buildResult.totalBlocks,
                        expectedVATLBA: buildResult.previousVATICBLBA,
                        expectedVATSector: buildResult.previousVATICBSectorData,
                        expectedCDRW: current.isCDRW
                    )

                    // Mode Page 0x05 (Write Parameters) is valid only for CD-R / CD-RW / DVD-R / DVD-R DL / DVD-RW Sequential;
                    // DVD+R and BD-R reject or ignore Page 0x05 incremental overrides.
                    let needsModePage05: Bool = switch liveProfile {
                    case .cdR, .cdRW, .dvdRSequential, .dvdRDLSequential, .dvdRWSequential: true
                    default: false
                    }
                    if needsModePage05 {
                        try session.prepareIncrementalWriteMode(
                            fixedPacket: false,
                            packetSizeBlocks: UInt32(eccAlign),
                            multiSession: !config.finalizeDisc
                        )
                    }

                    try session.writeFileStream(
                        from: sessionURL,
                        startLBA: UInt32(liveNWA),
                        chunkSectors: Int(eccAlign),
                        cancelHandle: cancelHandle
                    ) { done, total in
                        let frac = total > 0 ? (0.30 + 0.50 * (Double(done) / Double(total))) : 0.5
                        progress(OperationUpdate(phase: L10n.tr("engine.progress.saving_to_disc"), fractionCompleted: frac, message: L10n.tr("engine.progress.writing_changes_keep_connected"), canCancel: false))
                    }
                    progress(OperationUpdate(phase: L10n.tr("engine.progress.saving_to_disc"), fractionCompleted: 0.84, message: L10n.tr("engine.progress.updating_file_list"), canCancel: false))
                    try session.synchronizeCache(timeoutSeconds: 120, cancelHandle: cancelHandle, abortOnUnitAttention: true)

                    // Per MMC-5 Table 231: close open track (0x01) first, then close border/session (0x02)
                    // or finalize (0x06 ONLY on DVD+R / DVD+R DL / BD-R; CD-R/DVD-R finalize via 0x02 with Multi-Session=00b).
                    progress(OperationUpdate(phase: L10n.tr("engine.progress.completing_write"), fractionCompleted: 0.88, message: L10n.tr("engine.progress.do_not_disconnect"), canCancel: false))
                    try session.closeTrackOrSession(function: .closeTrack, trackNumber: openTrackNumber, timeoutSeconds: 240, cancelHandle: cancelHandle, abortOnUnitAttention: true)

                    let supportsFunction06Finalize: Bool = switch liveProfile {
                    case .dvdPlusR, .dvdPlusRDL, .bdRSRM, .bdRRRM: true
                    default: false
                    }
                    if config.finalizeDisc {
                        progress(OperationUpdate(phase: L10n.tr("engine.progress.finalizing_disc"), fractionCompleted: 0.92, message: L10n.tr("engine.progress.finalizing_msg"), canCancel: false))
                        let closeFn: MMCCloseFunction = supportsFunction06Finalize ? .finalizeDiscFull : .closeSessionBorder
                        try session.closeTrackOrSession(function: closeFn, trackNumber: 0, timeoutSeconds: 240, cancelHandle: cancelHandle, abortOnUnitAttention: true)
                    } else {
                        progress(OperationUpdate(phase: L10n.tr("engine.progress.closing_session"), fractionCompleted: 0.92, message: L10n.tr("engine.progress.closing_session_msg"), canCancel: false))
                        try session.closeTrackOrSession(function: .closeSessionBorder, trackNumber: 0, timeoutSeconds: 240, cancelHandle: cancelHandle, abortOnUnitAttention: true)
                    }

                    if config.verifyAfterBurn {
                        progress(OperationUpdate(phase: L10n.tr("engine.progress.checking_disc"), fractionCompleted: 0.95, message: L10n.tr("engine.progress.verifying_saved"), canCancel: false))
                        let expectedHandle = try FileHandle(forReadingFrom: sessionURL)
                        defer { try? expectedHandle.close() }
                        let verifyChunk = Int(max(1, min(eccAlign, 32)))
                        var verified: UInt64 = 0
                        while verified < buildResult.totalBlocks {
                            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                            let count = UInt16(min(UInt64(verifyChunk), buildResult.totalBlocks - verified))
                            let checkLBA = UInt32(liveNWA + verified)
                            let actual = try session.readSectors(startLBA: checkLBA, sectorCount: count)
                            guard let expected = try expectedHandle.read(upToCount: actual.count), expected == actual else {
                                throw BurnEngineError.burnFailed("光盘写入后校验失败（LBA \(checkLBA) 数据不一致）。")
                            }
                            verified += UInt64(count)
                        }
                    }
                } catch {
                    if session.nonReadOnlyCDBCount > 0 {
                        throw BurnEngineError.unconfirmedWrite(written: false, detail: error.localizedDescription)
                    }
                    throw error
                }
                // Exclusive SCSI handle is now closed; either eject or trigger system remount.
                if config.ejectAfterBurn {
                    let sameDisc = deviceBox.value.isValid() && binding.isCurrent(monitor)
                    return LiveUDFWriteOutcome(ejectSucceeded: sameDisc && deviceBox.value.ejectMedia())
                } else {
                    let mounted = SCSIMMCSession.mountBSDDisk(binding, monitor: monitor)
                    return LiveUDFWriteOutcome(remountAttempted: true, remountSucceeded: mounted)
                }
            }
        }
    }

    /// Formats a rewritable disc (`DVD+RW` / `DVD-RAM` / `BD-RE` / `DVD-RW`) as a cross-platform Dual-RW
    /// **Overwrite UDF 2.01** volume (Sparable for `DVD+RW`/`DVD-RW`, Plain for `DVD-RAM`/`BD-RE`, NO Mirrored Metadata Partition)
    /// so both macOS Finder and Windows Explorer can mount and drag-and-drop read/write directly like a USB flash drive.
    @discardableResult
    public static func formatRewritableAsLiveUDF(
        drive: DriveInfo,
        volumeName: String,
        stagedItems: [StagedItem] = [],
        ignoreMacOSMetadata: Bool = true,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws -> LiveUDFWriteOutcome {
        let canWriteMedia = drive.capabilities.canWrite(mediaType: drive.media.mediaType, mediaClass: drive.media.mediaClass)
        guard canWriteMedia else { throw BurnEngineError.driveReadOnly }
        if (drive.media.registryEntryID ?? 0) == 0 {
            throw BurnEngineError.cannotIdentifyMedia
        }
        guard drive.media.supportsRewritableLiveUDFFormat else {
            throw BurnEngineError.burnFailed("请放入空白 CD-RW 或其他支持初始化的可擦写光盘。")
        }
        guard drive.media.isBlank || (drive.media.deepProbeCompleted && !drive.media.latestSessionReadFailed && drive.media.recoveryInfo == nil) else {
            throw BurnEngineError.burnFailed("当前光盘处于历史区段只读恢复状态或尚未完成深度探测，已禁止初始化覆写以防误删未确认数据。")
        }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiscDeck-RW-UDF-\(UUID().uuidString)", isDirectory: true)
        let stagingSnapshotDir = tempRoot.appendingPathComponent("staged", isDirectory: true)
        let headURL = tempRoot.appendingPathComponent("udf_rw_head.img")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // Stage & verify all local source files BEFORE acquiring exclusive lock or issuing any destructive CDB!
        let effectiveItems = filteredTopLevelItems(stagedItems, ignoreMacOSMetadata: ignoreMacOSMetadata)
        let estimatedCap = max(
            drive.media.totalCapacityBytes,
            max(drive.media.overwritableBytes, drive.media.availableWritableBytes)
        )
        let stagedMutations: [UDFLiveMutation]
        if effectiveItems.isEmpty {
            stagedMutations = []
        } else {
            progress(OperationUpdate(phase: L10n.tr("progress.prepare_files"), fractionCompleted: 0.04, message: L10n.tr("engine.progress.checking_files_to_save"), canCancel: true))
            stagedMutations = try await runBlocking(cancelHandle: cancelHandle) {
                try stageLocalSnapshotForOverwriteUDF(
                    items: effectiveItems,
                    into: stagingSnapshotDir,
                    ignoreMacOSMetadata: ignoreMacOSMetadata,
                    estimatedCapacityBytes: estimatedCap,
                    cancelHandle: cancelHandle
                )
            }
        }

        if drive.media.mediaType?.uppercased().hasPrefix("DVD+RW") == true {
            var paths = Set<String>()
            for mutation in stagedMutations {
                switch mutation {
                case .addOrReplaceFile(let path, _), .createDirectory(let path):
                    try DVDDirectory.checkName(path, seen: &paths)
                default:
                    break
                }
            }
        }

        let leaseToken = try DriveIOGate.shared.acquire(driveID: drive.id, kind: .burn)
        defer {
            DriveIOGate.shared.release(driveID: drive.id, token: leaseToken)
            HardwareScanner.invalidateProbeCache(forDriveID: drive.id)
        }

        guard let device = HardwareScanner.findDRDevice(matchingDriveID: drive.id) else {
            throw BurnEngineError.driveNotFound(drive.id)
        }
        let current = try validateCurrentMedia(drive, on: device, requiresIdentity: true)
        guard let scsiDrive = findMatchingSCSIAuthoringDrive(for: drive) else {
            throw BurnEngineError.driveNotFound(drive.id)
        }

        let sanitizedLabel = StagingPlanner.sanitizeUDFVolumeName(volumeName)
        let bsdName = current.bsdName ?? drive.media.bsdName

        guard let identity = current.registryEntryID, identity != 0 else { throw BurnEngineError.cannotIdentifyMedia }
        let driveID = scsiDrive.opticalDriveRegistryID
        guard driveID != 0, HardwareScanner.opticalDriveRegistryID(for: device) == driveID else {
            throw BurnEngineError.cannotIdentifyMedia
        }
        let binding = try bsdName.map { try OpticalDiskBinding(name: $0, driveID: driveID, mediaID: identity) }
        let monitor = try OpticalMediaInstanceMonitor(driveID: driveID, expectedID: identity)
        let verifyIdentity: @Sendable () throws -> Void = {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            guard !monitor.observedDifferentMedia,
                  HardwareScanner.liveMediaRegistryID(forOpticalDriveRegistryID: driveID) == identity
            else { throw BurnEngineError.mediaChanged }
        }
        try verifyIdentity()

        // Capture a pre-lock media fingerprint (including raw signature sectors for non-blank discs) BEFORE unmount/lock
        // so that any disc swap in the unmount/lock window is caught under the exclusive lock before FORMAT UNIT / WRITE(10).
        let preLockFingerprint: RewritableMediaPreLockFingerprint = try await runBlocking(cancelHandle: cancelHandle) {
            var samples: [UInt32: Data] = [:]
            let erasedBlocks = drive.media.registryEntryID == identity
                ? RewritableMediaPreLockFingerprint.erasedBlocks(for: current) : nil
            if !current.isBlank || erasedBlocks != nil, let bsdName {
                if let rawReader = try? RawSectorReader(url: URL(fileURLWithPath: "/dev/r\(bsdName)")) {
                    defer { rawReader.close() }
                    for lba in RewritableMediaPreLockFingerprint.sampleLBAs(erasedBlocks: erasedBlocks) {
                        if let sec = rawReader.readSectors(startLBA: UInt64(lba), count: 1),
                           sec.count == UDFSpec.sectorSize {
                            samples[lba] = sec
                        }
                    }
                }
            }
            try verifyIdentity()
            let fingerprint = RewritableMediaPreLockFingerprint(
                expectedMediaType: current.mediaType ?? drive.media.mediaType ?? "",
                expectedIsBlank: current.isBlank,
                expectedSampleSectors: samples,
                erasedDVDPlusRWBlocks: erasedBlocks
            )
            guard fingerprint.hasRequiredEvidence else { throw BurnEngineError.cannotIdentifyMedia }
            return fingerprint
        }

        return try await runBlocking(cancelHandle: cancelHandle) {
            try verifyIdentity()
            try cancelHandle?.beginMediaOperation()
            if let binding {
                progress(OperationUpdate(phase: L10n.tr("engine.progress.preparing_drive"), fractionCompleted: 0.08, message: L10n.tr("engine.progress.preparing_write_keep"), canCancel: false))
                guard SCSIMMCSession.unmountBSDDiskIfNeeded(binding, monitor: monitor) else {
                    throw BurnEngineError.burnFailed("无法卸载当前光盘卷（可能正被访达或其他程序占用），已中止初始化以保护数据。")
                }
            }

            try verifyIdentity()
            let session = try SCSIMMCSession(drive: scsiDrive)
            do {
                defer { session.close() }
                session.checkMediaContinuity = {
                    if monitor.observedDifferentMedia { throw BurnEngineError.mediaChanged }
                }
                try executeRewritableFormatInLock(
                    session: session,
                    fingerprint: preLockFingerprint,
                    verifyIdentity: verifyIdentity,
                    verifyLockedIdentity: {
                        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                        try checkLockedRWIdentity(session, fingerprint: preLockFingerprint,
                            expected: identity, live: HardwareScanner.checkedMediaRegistryID(forOpticalDriveRegistryID: driveID),
                            differentMedia: monitor.observedDifferentMedia)
                        guard !monitor.observedDifferentMedia else { throw BurnEngineError.mediaChanged }
                    },
                    sanitizedLabel: sanitizedLabel,
                    stagedMutations: stagedMutations,
                    headURL: headURL,
                    cancelHandle: cancelHandle,
                    progress: progress
                )
            } catch BurnEngineError.unconfirmedWrite(let written, let detail) {
                throw BurnEngineError.unconfirmedWrite(written: written, detail: detail)
            } catch {
                if session.nonReadOnlyCDBCount > 0 {
                    throw BurnEngineError.unconfirmedWrite(written: false, detail: error.localizedDescription)
                }
                throw error
            }

            // Never mount a newly published, unconfirmed disk after losing the
            // original node. macOS can still auto-mount it independently.
            if let binding {
                let mounted = SCSIMMCSession.mountBSDDisk(binding, monitor: monitor)
                return LiveUDFWriteOutcome(remountAttempted: true, remountSucceeded: mounted)
            }
            return LiveUDFWriteOutcome(remountAttempted: false, remountSucceeded: true)
        }
    }

    package static func matchSCSIAuthoringDrive(
        driveID: String,
        candidates: [SCSIAuthoringDrive]
    ) -> SCSIAuthoringDrive? {
        guard let regID = UInt64(driveID) else { return nil }
        return candidates.first(where: { $0.opticalDriveRegistryID == regID || $0.registryEntryID == regID })
    }

    private static func findMatchingSCSIAuthoringDrive(for drive: DriveInfo) -> SCSIAuthoringDrive? {
        matchSCSIAuthoringDrive(driveID: drive.id, candidates: SCSIMMCSession.listAuthoringDrives())
    }

    public static func burnImageFile(
        imageURL: URL,
        expectedVersion: SourceFileVersion? = nil,
        drive: DriveInfo,
        config: BurnConfiguration,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws {
        guard drive.capabilities.canWrite(mediaType: drive.media.mediaType, mediaClass: drive.media.mediaClass) else {
            throw BurnEngineError.driveReadOnly
        }
        guard drive.media.state == .present, drive.media.isBlank else {
            throw BurnEngineError.burnFailed("刻录镜像文件需要放入一张空白光盘。")
        }

        if config.testBurnOnly && !drive.supportsHardwareTestWriteForCurrentMedia {
            throw BurnEngineError.testWriteNotSupported
        }

        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        let version = try SourceFileVersion(source: imageURL)
        if let expectedVersion, version != expectedVersion { throw BurnEngineError.sourceChanged(imageURL.lastPathComponent) }
        _ = try validateImageFileSize(imageURL: imageURL, availableDiscBytes: drive.media.availableWritableBytes)

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiscDeck-Image-\(UUID().uuidString)", isDirectory: true)
        var cleanupTransferred = false
        defer { if !cleanupTransferred { try? FileManager.default.removeItem(at: tempRoot) } }
        let stagedImage = tempRoot.appendingPathComponent(imageURL.lastPathComponent)
        progress(OperationUpdate(phase: L10n.tr("progress.burn.prepare"), fractionCompleted: 0.01, message: L10n.tr("engine.progress.preparing_image_copy")))
        let stagedVersion = try await runBlocking(cancelHandle: cancelHandle) {
            try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: false)
            try BurnSnapshot.copyRegular(imageURL, to: stagedImage, expected: version,
                                         preserveAttributes: true, cancel: cancelHandle)
            return try SourceFileVersion(source: stagedImage)
        }
        guard let layout = DRBurn.layout(forImageFile: stagedImage.path) else {
            throw BurnEngineError.burnFailed("无法识别此镜像文件格式：\(imageURL.lastPathComponent)")
        }
        let requiredBlocks = estimateLayoutBlocks(layout)
        guard requiredBlocks > 0, requiredBlocks <= UInt64(UInt32.max) + 1 else {
            throw BurnEngineError.burnFailed("无法确认镜像的实际刻录容量。请重新检查镜像。")
        }
        let requiredBytes = requiredBlocks * MediaInfo.blockSize
        if drive.media.availableWritableBytes > 0 && requiredBytes > drive.media.availableWritableBytes {
            throw BurnEngineError.imageExceedsDiscCapacity(imageBytes: requiredBytes, discFreeBytes: drive.media.availableWritableBytes)
        }

        let leaseToken = try DriveIOGate.shared.acquire(driveID: drive.id, kind: .burn)
        var leaseTransferred = false
        defer {
            if !leaseTransferred {
                DriveIOGate.shared.release(driveID: drive.id, token: leaseToken)
                HardwareScanner.invalidateProbeCache(forDriveID: drive.id)
            }
        }

        guard let device = HardwareScanner.findDRDevice(matchingDriveID: drive.id) else {
            throw BurnEngineError.driveNotFound(drive.id)
        }

        var imageConfig = config
        imageConfig.preset = .crossPlatformArchive
        imageConfig.finalizeDisc = true

        cleanupTransferred = true
        leaseTransferred = true
        try await executeDRBurn(
            device: device,
            drive: drive,
            layout: layout,
            config: imageConfig,
            imageSource: (stagedImage, stagedVersion),
            leaseToken: leaseToken,
            tempCleanupURL: tempRoot,
            cancelHandle: cancelHandle,
            progress: progress
        )
    }

    /// Estimates the expanded disc bytes required to burn an image file (handles compressed `.dmg` accurately).
    public static func estimateImageBurnBytes(for imageURL: URL) -> UInt64? {
        guard let layout = DRBurn.layout(forImageFile: imageURL.path) else { return nil }
        let blocks = estimateLayoutBlocks(layout)
        return blocks > 0 && blocks <= UInt64(UInt32.max) + 1 ? blocks * MediaInfo.blockSize : nil
    }

    // DRBurn raises an Objective-C exception for empty, mixed or over-nested
    // layouts. Validate every leaf before estimating or submitting a layout.
    package static func layoutTracks(_ layout: Any) -> [DRTrack]? {
        if let track = layout as? DRTrack { return [track] }
        if let tracks = layout as? [DRTrack], !tracks.isEmpty { return tracks }
        guard let sessions = layout as? [[DRTrack]], !sessions.isEmpty,
              sessions.allSatisfy({ !$0.isEmpty }) else { return nil }
        return sessions.flatMap { $0 }
    }

    private static func estimateLayoutBlocks(_ layout: Any) -> UInt64 {
        guard let tracks = layoutTracks(layout) else { return 0 }
        return tracks.reduce(UInt64(0)) { $0.addingFileSize($1.estimateLength()) }
    }

    public static func validateImageFileSize(imageURL: URL, availableDiscBytes: UInt64) throws -> UInt64 {
        let fm = FileManager.default
        guard imageURL.isFileURL, fm.fileExists(atPath: imageURL.path), fm.isReadableFile(atPath: imageURL.path) else {
            throw BurnEngineError.sourceUnavailable(imageURL.path)
        }
        let attrs = try fm.attributesOfItem(atPath: imageURL.path)
        let imageBytes = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        guard imageBytes > 0 else {
            throw BurnEngineError.burnFailed("镜像文件为空，无法刻录。")
        }
        if availableDiscBytes > 0 && imageBytes > availableDiscBytes {
            throw BurnEngineError.imageExceedsDiscCapacity(imageBytes: imageBytes, discFreeBytes: availableDiscBytes)
        }
        return imageBytes
    }

    public static func eraseDisc(
        drive: DriveInfo,
        complete: Bool,
        cancelHandle: OperationCancelHandle? = nil,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws {
        guard drive.capabilities.canWrite else { throw BurnEngineError.driveReadOnly }
        guard drive.media.recoveryInfo == nil, !drive.media.latestSessionReadFailed,
              DiscRecoveryPolicy(drive: drive).canEraseDisc else {
            throw BurnEngineError.burnFailed("当前光盘处于历史区段只读恢复状态或最新区段读取异常，已禁止擦除光盘以防误删未确认数据。")
        }
        let gate = DriveIOGate.shared
        let lease = try gate.acquire(driveID: drive.id, kind: .erase)
        guard let device = HardwareScanner.findDRDevice(matchingDriveID: drive.id) else {
            gate.release(driveID: drive.id, token: lease)
            throw BurnEngineError.driveNotFound(drive.id)
        }
        // The observer retains the lease after a timeout until a terminal status or a disconnect.
        try await executeDRErase(device: device, drive: drive, complete: complete, leaseToken: lease,
                                 cancelHandle: cancelHandle, progress: progress)
    }

    // MARK: - Private Multi-Session & DiscRecording Execution

    private static func burnMergedMultiSessionTrack(
        items: [StagedItem],
        device: DRDevice,
        drive: DriveInfo,
        bsdName: String,
        offsets: MultiSessionOffsets,
        recordedRanges: [ClosedRange<UInt64>],
        toolchain: ToolchainStatus,
        xorrisoPath: String,
        config: BurnConfiguration,
        leaseToken: UUID,
        cancelHandle: OperationCancelHandle?,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiscDeck-Append-\(UUID().uuidString)", isDirectory: true)
        let stagedDir = tempRoot.appendingPathComponent("payload", isDirectory: true)
        let trackISO = tempRoot.appendingPathComponent("session.iso")
        var cleanupTransferred = false
        defer {
            if !cleanupTransferred {
                try? FileManager.default.removeItem(at: tempRoot)
                DriveIOGate.shared.release(driveID: drive.id, token: leaseToken)
                HardwareScanner.invalidateProbeCache(forDriveID: drive.id)
            }
        }
        try FileManager.default.createDirectory(at: stagedDir, withIntermediateDirectories: true)

        progress(OperationUpdate(phase: L10n.tr("progress.burn.prepare_append"), fractionCompleted: 0.1, message: L10n.tr("engine.progress.reading_existing_files")))
        try await runBlocking(cancelHandle: cancelHandle) {
            try stageItemsIntoDirectory(items, destinationRoot: stagedDir, suppressMacJunk: config.ignoreMacOSMetadata, cancelHandle: cancelHandle)
        }

        _ = try validateCurrentMedia(drive, on: device, requiresIdentity: true)
        try await createMergedSessionImage(
            previousDeviceOrImage: URL(fileURLWithPath: "/dev/r\(bsdName)"),
            offsets: offsets,
            volumeName: config.volumeName,
            stagedDirectory: stagedDir,
            outputISO: trackISO,
            xorrisoPath: xorrisoPath,
            cancelHandle: cancelHandle,
            recordedRanges: recordedRanges
        )

        // Re-verify LIVE disc identity AND live LBA offsets right before handing the track to DRBurn!
        // Ensures the exact previousStart & nextWritableAddress baked into `trackISO` still match the inserted disc.
        let current = try validateCurrentMedia(drive, on: device, requiresIdentity: true)
        let postMergeTracks = HardwareScanner.queryTracks(
            forDriveID: drive.id,
            drutilPath: toolchain.drutilPath,
            cancelHandle: cancelHandle
        )
        guard let verifiedOffsets = StagingPlanner.computeMultiSessionOffsets(from: postMergeTracks),
              verifiedOffsets == offsets else {
            throw BurnEngineError.mediaChanged
        }

        let producer = try ISOFileTrackProducer(
            fileURL: trackISO,
            isDVDOrNewer: drive.media.mediaClass != .cd,
            expectedSessionCount: current.sessionCount,
            requiresAppendableMedia: true
        )
        guard producer.totalBlocks <= current.blocksFree else {
            throw BurnEngineError.burnFailed("合并后的区段超过盘片剩余空间。")
        }
        guard let track = DRTrack(producer: producer) else {
            throw BurnEngineError.burnFailed("无法准备待写入的光盘数据。")
        }
        track.setProperties(producer.trackProperties)

        cleanupTransferred = true
        try await executeDRBurn(
            device: device,
            drive: drive,
            layout: track,
            config: config,
            leaseToken: leaseToken,
            tempCleanupURL: tempRoot,
            trackProducer: producer,
            cancelHandle: cancelHandle,
            progress: progress
        )
    }

    /// Creates a merged incremental Session N+1 ISO image via `xorriso` and independently verifies
    /// every historical file's extents & every newly staged file in the resulting Joliet/ISO directory tree.
    package static func createMergedSessionImage(
        previousDeviceOrImage: URL,
        offsets: MultiSessionOffsets,
        volumeName: String,
        stagedDirectory: URL,
        outputISO: URL,
        xorrisoPath: String,
        forceSparseMirror: Bool = false,
        cancelHandle: OperationCancelHandle? = nil,
        forceEmitEvenIfEmpty: Bool = false,
        recordedRanges: [ClosedRange<UInt64>]? = nil
    ) async throws {
        let previousSession: OpticalFormatAnalysis
        if let recordedRanges {
            let reader = try RawSectorReader(url: previousDeviceOrImage, recordedRanges: recordedRanges)
            guard let bound = recordedRanges.first(where: { $0.contains(offsets.previousSessionStartLBA) })?.upperBound else {
                throw BurnEngineError.multiSessionOffsetsUnavailable
            }
            previousSession = OpticalFormatInspector.inspect(totalSize: reader.totalBytes,
                sessionStartLBA: offsets.previousSessionStartLBA, maxReadableLBA: bound,
                allowSession1Anchor: false, readSector: reader.readSectors)
        } else {
            previousSession = OpticalFormatInspector.inspect(url: previousDeviceOrImage, sessionStartLBA: offsets.previousSessionStartLBA)
        }
        guard previousSession.hasISO9660, !previousSession.hasUDFVAT, !previousSession.hasUDF, previousSession.inspectionError == nil else {
            if previousSession.hasUDF && !previousSession.hasUDFVAT {
                throw BurnEngineError.burnFailed("原区段包含 UDF 文件系统，为避免丢失 UDF 专属文件，已停止多区段合并。")
            }
            throw BurnEngineError.burnFailed(previousSession.inspectionError ?? "无法确认原有文件目录格式，已停止追加以保护数据。")
        }

        let needsSparseMirror = forceSparseMirror || recordedRanges != nil || RawSectorReader.isDeviceFile(at: previousDeviceOrImage)
        var sparseMirrorURL: URL?
        let xorrisoInputPath: String
        if needsSparseMirror {
            let mirrorURL = outputISO.appendingPathExtension("sparse-mirror.iso")
            sparseMirrorURL = mirrorURL
            _ = try await runBlocking(cancelHandle: cancelHandle) {
                try ISOSessionReader.createSparseMetadataMirror(
                    fromRawDevice: previousDeviceOrImage,
                    previousSessionStartLBA: offsets.previousSessionStartLBA,
                    nextWritableLBA: offsets.nextWritableLBA,
                    destinationURL: mirrorURL,
                    cancelHandle: cancelHandle, recordedRanges: recordedRanges
                )
            }
            xorrisoInputPath = mirrorURL.path
        } else {
            xorrisoInputPath = previousDeviceOrImage.path
        }
        defer {
            if let sparseMirrorURL {
                try? FileManager.default.removeItem(at: sparseMirrorURL)
            }
        }

        let listings = (previous: outputISO.appendingPathExtension("previous.txt"), merged: outputISO.appendingPathExtension("merged.txt"))
        defer {
            try? FileManager.default.removeItem(at: listings.previous)
            try? FileManager.default.removeItem(at: listings.merged)
        }
        let args = StagingPlanner.buildXorrisoAppendArguments(
            previousDeviceOrImagePath: xorrisoInputPath,
            offsets: offsets,
            volumeName: volumeName,
            stagedDirectoryPath: stagedDirectory.path,
            outputISOPath: outputISO.path,
            preferJolietImport: previousSession.hasJoliet,
            listings: listings, forceEmitEvenIfEmpty: forceEmitEvenIfEmpty
        )
        try await runProcess(executablePath: xorrisoPath, arguments: args, timeoutSeconds: 1200, cancelHandle: cancelHandle)
        try StagingPlanner.validateMergedListings(previous: listings.previous, merged: listings.merged)

        // Independent binary verification of the actual output Joliet/ISO directory tree & historical extent LBAs
        // (uses the local sparse mirror or image — zero extra raw device I/O!).
        let verifySourceURL = URL(fileURLWithPath: xorrisoInputPath)
        try await runBlocking(cancelHandle: cancelHandle) {
            try ISOSessionReader.verifyMergedTrack(
                previousImageOrDevice: verifySourceURL,
                outputISO: outputISO,
                offsets: offsets,
                stagedDirectory: stagedDirectory,
                preferJolietImport: previousSession.hasJoliet,
                cancelHandle: cancelHandle, allowEmptyBaseline: forceEmitEvenIfEmpty, recordedRanges: recordedRanges
            )
        }
    }

    private static func executeDRBurn(
        device: DRDevice,
        drive: DriveInfo,
        layout: Any,
        config: BurnConfiguration,
        imageSource: (URL, SourceFileVersion)? = nil,
        leaseToken: UUID,
        tempCleanupURL: URL?,
        trackProducer: ISOFileTrackProducer? = nil,
        submission: DRBurnSubmission? = nil,
        postWriteVerification: (@Sendable () throws -> Void)? = nil,
        cancelHandle: OperationCancelHandle?,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws {
        let cleanupResources: @Sendable () -> Void = {
            if let tempCleanupURL {
                DispatchQueue.global(qos: .utility).async {
                    try? FileManager.default.removeItem(at: tempCleanupURL)
                }
            }
            DriveIOGate.shared.release(driveID: drive.id, token: leaseToken)
            HardwareScanner.invalidateProbeCache(forDriveID: drive.id)
        }

        let input = SendableBox((device, layout))
        let prepared: SendableBox<(DRBurn, UInt64)>
        do {
            prepared = try await runBlocking(cancelHandle: cancelHandle) {
                let (dev, burnLayout) = input.value
                guard layoutTracks(burnLayout) != nil else {
                    throw BurnEngineError.burnFailed("镜像的轨道或区段结构无效。")
                }
                let blocks = estimateLayoutBlocks(burnLayout)
                guard blocks <= UInt64(UInt32.max) + 1 else {
                    throw BurnEngineError.burnFailed("光盘布局的容量超出可写入范围。")
                }
                guard let burn = DRBurn(for: dev) else {
                    throw BurnEngineError.burnFailed("无法启动刻录任务。")
                }
                return SendableBox((burn, blocks))
            }
        } catch {
            cleanupResources()
            throw error
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.main.async {
                let dev = input.value.0
                let burn = prepared.value.0
                let observer = BurnProgressObserver(
                    burn: burn,
                    device: dev,
                    driveID: drive.id,
                    leaseToken: leaseToken,
                    trackProducer: trackProducer,
                    submission: submission,
                    postWriteVerification: postWriteVerification,
                    cleanupResources: cleanupResources,
                    cancelHandle: cancelHandle,
                    progress: progress,
                    completion: { result in
                        continuation.resume(with: result)
                    }
                )
                observer.start()

                let cancelToken = cancelHandle?.addCancelHandler {
                    observer.requestAbort()
                }
                observer.cancelToken = cancelToken

                if cancelHandle?.isCancelled == true {
                    observer.failBeforeSubmission(BurnEngineError.cancelled)
                    return
                }
                progress(OperationUpdate(phase: L10n.tr("progress.burn.prepare"), fractionCompleted: 0.02, message: L10n.tr("engine.progress.preparing_drive_files")))
                observer.launch.start(cancelHandle: cancelHandle, prepare: {
                    let dev = input.value.0
                    let (burn, requiredBlocks) = prepared.value
                    if let (source, version) = imageSource, try SourceFileVersion(source: source) != version {
                        throw BurnEngineError.sourceChanged(source.lastPathComponent)
                    }
                    let currentMedia = try validateCurrentMedia(drive, on: dev, requiresIdentity: !drive.media.isBlank)
                    if config.testBurnOnly && !liveSupportsHardwareTestWrite(device: dev, media: currentMedia) {
                        throw BurnEngineError.testWriteNotSupported
                    }
                    if requiredBlocks > 0, currentMedia.availableWritableBlocks > 0,
                       requiredBlocks > currentMedia.availableWritableBlocks {
                        throw BurnEngineError.burnFailed("待写入数据超过当前光盘可用容量。")
                    }
                    var props: [String: Any] = [
                        DRBurnAppendableKey: !config.finalizeDisc,
                        DRBurnFailureActionKey: DRBurnFailureActionNone,
                        DRBurnVerifyDiscKey: config.testBurnOnly ? false : config.verifyAfterBurn,
                        DRBurnUnderrunProtectionKey: true,
                        DRBurnCompletionActionKey: config.testBurnOnly
                            ? DRBurnCompletionActionMount
                            : (config.ejectAfterBurn ? DRBurnCompletionActionEject : DRBurnCompletionActionMount)
                    ]
                    if currentMedia.isBlank && currentMedia.isRandomWritableMedia {
                        props[DRBurnOverwriteDiscKey] = true
                    }
                    if config.testBurnOnly {
                        props[DRBurnTestingKey] = true
                    }
                    if let speed = config.requestedSpeed, speed.isFinite, speed > 0, speed <= Double(UInt32.max) {
                        props[DRBurnRequestedSpeedKey] = Float(speed)
                    }
                    burn.setProperties(props)

                    try trackProducer?.startRevivalMonitoring(device: dev, burn: burn, observer: observer)
                }, submit: {
                    submission?.markSubmitted()
                    prepared.value.0.writeLayout(input.value.1)
                }, rejected: { error in observer.failBeforeSubmission(error) })
            }
        }
    }

    private static func executeDRErase(
        device: DRDevice,
        drive: DriveInfo,
        complete: Bool,
        leaseToken: UUID,
        cancelHandle: OperationCancelHandle?,
        progress: @escaping @Sendable (OperationUpdate) -> Void
    ) async throws {
        let box = SendableBox(device)
        let prepared: SendableBox<DRErase>
        do {
            prepared = try await runBlocking(cancelHandle: cancelHandle) {
                guard let erase = DRErase(for: box.value) else {
                    throw BurnEngineError.eraseFailed("无法启动擦除任务。")
                }
                erase.setEraseType(complete ? DREraseTypeComplete : DREraseTypeQuick)
                return SendableBox(erase)
            }
        } catch {
            DriveIOGate.shared.release(driveID: drive.id, token: leaseToken)
            throw error
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.main.async {
                let dev = box.value
                let erase = prepared.value
                let observer = EraseProgressObserver(
                    erase: erase,
                    device: dev,
                    driveID: drive.id,
                    leaseToken: leaseToken,
                    fullErase: complete,
                    progress: progress,
                    completion: { result in
                        continuation.resume(with: result)
                    }
                )
                observer.start()

                progress(OperationUpdate(
                    phase: complete ? L10n.tr("progress.erase.complete_phase") : L10n.tr("progress.erase.quick_phase"),
                    fractionCompleted: 0.05,
                    message: L10n.tr("progress.erase.msg"),
                    canCancel: false
                ))
                observer.launch.start(cancelHandle: cancelHandle, prepare: {
                    let current = try validateCurrentMedia(drive, on: box.value, requiresIdentity: true)
                    guard current.isErasable else { throw BurnEngineError.eraseFailed("当前光盘不支持擦除。") }
                }, submit: {
                    prepared.value.start()
                }, rejected: { error in observer.failBeforeSubmission(error) })
            }
        }
    }

    private static func validateCurrentMedia(_ drive: DriveInfo, on device: DRDevice, requiresIdentity: Bool) throws -> MediaInfo {
        guard device.isValid() else { throw BurnEngineError.driveNotFound(drive.id) }
        let expected = drive.media
        var current = HardwareScanner.readMedia(from: device.status() as? [String: Any] ?? [:])
        if let bsdName = expected.bsdName, current.bsdName == nil {
            current.registryEntryID = HardwareScanner.registryEntryID(forBSDName: bsdName, inDrive: drive.id)
        } else if current.registryEntryID == nil, let driveID = UInt64(drive.id) {
            current.registryEntryID = try HardwareScanner.checkedMediaRegistryID(forOpticalDriveRegistryID: driveID)
        }
        try validateMediaSelection(expected: expected, current: current, requiresIdentity: requiresIdentity)
        return current
    }

    package static func validateMediaSelection(expected: MediaInfo, current: MediaInfo, requiresIdentity: Bool) throws {
        guard expected.state == .present, current.state == .present,
              expected.mediaType == current.mediaType, expected.isBlank == current.isBlank,
              expected.isAppendable == current.isAppendable, expected.isErasable == current.isErasable,
              expected.sessionCount == current.sessionCount, expected.trackCount == current.trackCount,
              expected.blocksUsed == current.blocksUsed, expected.blocksFree == current.blocksFree else {
            throw BurnEngineError.mediaChanged(technicalDetail: "写入前复核发现盘片状态、可写空间或区段信息变化。")
        }
        guard expected.registryEntryID == current.registryEntryID else {
            throw BurnEngineError.mediaChanged(technicalDetail: "写入前复核发现盘片标识与所选光盘不一致。")
        }
        if expected.registryEntryID == 0 || (requiresIdentity && expected.registryEntryID == nil) {
            throw BurnEngineError.cannotIdentifyMedia
        }
    }

    private static func filteredTopLevelItems(_ items: [StagedItem], ignoreMacOSMetadata: Bool) -> [StagedItem] {
        guard ignoreMacOSMetadata else { return items }
        return items.filter { !StagingPlanner.isMacOSMetadataJunk($0.name) }
    }

    private static func liveSupportsHardwareTestWrite(device: DRDevice, media: MediaInfo) -> Bool {
        guard device.isValid(), media.state == .present, media.isBlank, let rawType = media.mediaType else {
            return false
        }
        let info = device.info() as? [String: Any] ?? [:]
        let writeCaps = info[DRDeviceWriteCapabilitiesKey] as? [String: Any] ?? [:]
        let upper = rawType.uppercased()
        if upper == "CD-R" || upper == "CD-RW" {
            return writeCaps[DRDeviceCanTestWriteCDKey] as? Bool ?? false
        }
        if upper == "DVD-R" || upper == "DVD-RW" {
            return writeCaps[DRDeviceCanTestWriteDVDKey] as? Bool ?? false
        }
        return false
    }

    package static func buildDRFolderTree(
        items: [StagedItem],
        volumeName: String,
        preset: BurnPreset,
        ignoreMacOSMetadata: Bool,
        cancelHandle: OperationCancelHandle? = nil
    ) throws -> DRFolder {
        guard let root = DRFolder.virtualFolder(withName: volumeName) else {
            throw BurnEngineError.burnFailed("无法准备光盘根目录。")
        }

        var mask: DRFilesystemInclusionMask = DRFilesystemInclusionMask(DRFilesystemInclusionMaskISO9660)
            | DRFilesystemInclusionMask(DRFilesystemInclusionMaskJoliet)
        if preset.includesUDF {
            mask |= DRFilesystemInclusionMask(DRFilesystemInclusionMaskUDF)
        }
        root.setExplicitFilesystemMask(mask)

        if preset.includesUDF {
            root.setProperty(DRUDFVersion150, forKey: DRUDFWriteVersion, inFilesystem: DRUDF)
        }

        if ignoreMacOSMetadata {
            root.setProperty(true, forKey: DRSuppressMacSpecificFiles, inFilesystem: DRAllFilesystems)
        }

        for item in items {
            if ignoreMacOSMetadata && StagingPlanner.isMacOSMetadataJunk(item.name) { continue }
            if let child = try makeDRFSObject(from: item, includesUDF: preset.includesUDF, ignoreMacOSMetadata: ignoreMacOSMetadata, cancelHandle: cancelHandle) {
                root.addChild(child)
            }
        }
        return root
    }

    private static func makeDRFSObject(from item: StagedItem, includesUDF: Bool, ignoreMacOSMetadata: Bool,
                                       cancelHandle: OperationCancelHandle?) throws -> DRFSObject? {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        if ignoreMacOSMetadata && StagingPlanner.isMacOSMetadataJunk(item.name) {
            return nil
        }
        guard StagingPlanner.isValidStagedName(item.name) else { throw BurnEngineError.invalidStagedName(item.name) }
        if let sourceURL = item.sourceURL {
            return try buildDRSourceObject(
                from: sourceURL,
                displayName: item.name,
                includesUDF: includesUDF,
                ignoreMacOSMetadata: ignoreMacOSMetadata,
                expectedDirectory: item.isDirectory, cancelHandle: cancelHandle
            )
        }
        guard item.isDirectory, let virtual = DRFolder.virtualFolder(withName: item.name) else {
            throw BurnEngineError.sourceUnavailable(item.name)
        }
        for child in item.children {
            if let sub = try makeDRFSObject(from: child, includesUDF: includesUDF, ignoreMacOSMetadata: ignoreMacOSMetadata, cancelHandle: cancelHandle) {
                virtual.addChild(sub)
            }
        }
        return virtual
    }

    private static func buildDRSourceObject(
        from source: URL,
        displayName: String,
        includesUDF: Bool,
        ignoreMacOSMetadata: Bool,
        expectedDirectory: Bool? = nil, cancelHandle: OperationCancelHandle?
    ) throws -> DRFSObject {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        let isDirectory = try sourceIsDirectory(source, expectedDirectory: expectedDirectory)
        guard isDirectory else {
            guard let file = DRFile(path: source.path) else { throw BurnEngineError.sourceUnavailable(source.path) }
            file.setBaseName(displayName)
            if includesUDF {
                let values = try? source.resourceValues(forKeys: [.fileSizeKey])
                let fileSize = UInt64(max(values?.fileSize ?? 0, 0))
                if fileSize > StagingPlanner.iso9660MaxSingleFileBytes {
                    file.setExplicitFilesystemMask(DRFilesystemInclusionMask(DRFilesystemInclusionMaskUDF))
                }
            }
            return file
        }
        let children = try sourceChildren(at: source)
        guard let folder = DRFolder(path: source.path) else { throw BurnEngineError.sourceUnavailable(source.path) }
        folder.makeVirtual()
        folder.setBaseName(displayName)
        for case let child as DRFSObject in folder.children() ?? [] {
            folder.removeChild(child)
        }
        for child in children {
            if ignoreMacOSMetadata && StagingPlanner.isMacOSMetadataJunk(child.lastPathComponent) { continue }
            folder.addChild(try buildDRSourceObject(
                from: child,
                displayName: child.lastPathComponent,
                includesUDF: includesUDF,
                ignoreMacOSMetadata: ignoreMacOSMetadata, cancelHandle: cancelHandle
            ))
        }
        return folder
    }

    private static func stageItemsIntoDirectory(
        _ items: [StagedItem],
        destinationRoot: URL,
        suppressMacJunk: Bool,
        cancelHandle: OperationCancelHandle?
    ) throws {
        try BurnSnapshot.stage(items, in: destinationRoot, suppressMacJunk: suppressMacJunk, cancel: cancelHandle)
    }

    package static func copyItemFiltered(
        from source: URL,
        to destination: URL,
        suppressMacJunk: Bool,
        cancelHandle: OperationCancelHandle?,
        expectedDirectory: Bool? = nil, depth: Int = 1
    ) throws {
        guard depth < 64 else { throw BurnEngineError.commandFailed("文件夹层级太深，无法完成复制。") }
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        let fm = FileManager.default
        if suppressMacJunk && StagingPlanner.isMacOSMetadataJunk(source.lastPathComponent) { return }
        if try !sourceIsDirectory(source, expectedDirectory: expectedDirectory) {
            if isSymbolicLinkPath(source) {
                var destStat = stat()
                let destExists = destination.withUnsafeFileSystemRepresentation { path -> Bool in
                    guard let path else { return false }
                    return lstat(path, &destStat) == 0
                }
                if destExists && (destStat.st_mode & S_IFMT) == S_IFDIR {
                    throw BurnEngineError.commandFailed("导出目标路径已是本地目录，拒绝使用符号链接覆盖删除：\(destination.path)")
                }
                let parent = destination.deletingLastPathComponent()
                try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                let tempLink = parent.appendingPathComponent(".\(destination.lastPathComponent).discdeck-link-\(UUID().uuidString)")
                try fm.copyItem(at: source, to: tempLink)
                let rc = tempLink.withUnsafeFileSystemRepresentation { srcPath -> Int32 in
                    destination.withUnsafeFileSystemRepresentation { dstPath -> Int32 in
                        guard let srcPath, let dstPath else { errno = EINVAL; return -1 }
                        return Darwin.rename(srcPath, dstPath)
                    }
                }
                if rc != 0 {
                    let err = String(cString: strerror(errno))
                    try? fm.removeItem(at: tempLink)
                    throw BurnEngineError.commandFailed("无法原子替换符号链接「\(destination.lastPathComponent)」：\(err)")
                }
            } else {
                try copyFileChunked(from: source, to: destination, cancelHandle: cancelHandle)
            }
            return
        }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        for child in try sourceChildren(at: source) {
            try copyItemFiltered(
                from: child,
                to: destination.appendingPathComponent(child.lastPathComponent),
                suppressMacJunk: suppressMacJunk,
                cancelHandle: cancelHandle, depth: depth + 1
            )
        }
    }

    /// Chunked cancellable file copy (256 KB buffer) so cancelling mid-copy of a multi-GB optical file responds immediately.
    private static func copyFileChunked(from source: URL, to destination: URL, cancelHandle: OperationCancelHandle?) throws {
        let fm = FileManager.default
        var existingDestStat = stat()
        let destExists = destination.withUnsafeFileSystemRepresentation { path -> Bool in
            guard let path else { return false }
            return lstat(path, &existingDestStat) == 0
        }
        if destExists && (existingDestStat.st_mode & S_IFMT) == S_IFDIR {
            throw BurnEngineError.commandFailed("导出目标路径已是本地目录，拒绝使用文件覆盖：\(destination.path)")
        }
        let parent = destination.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)

        let inFD = source.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { errno = EINVAL; return -1 }
            return open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        }
        guard inFD >= 0 else {
            throw BurnEngineError.sourceUnavailable(source.path)
        }
        defer { Darwin.close(inFD) }

        let tempDest = parent.appendingPathComponent(".discdeck-copy-\(UUID().uuidString)")
        let outFD = tempDest.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { errno = EINVAL; return -1 }
            return open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        }
        guard outFD >= 0 else {
            throw BurnEngineError.commandFailed("无法创建目标文件「\(destination.lastPathComponent)」：\(String(cString: strerror(errno)))")
        }

        var completed = false
        defer {
            Darwin.close(outFD)
            if !completed {
                try? fm.removeItem(at: tempDest)
            }
        }

        try copyBytes(from: inFD, to: outFD, source: source, destinationName: destination.lastPathComponent,
                      cancelHandle: cancelHandle)

        if let attrs = try? fm.attributesOfItem(atPath: source.path),
           let modDate = attrs[.modificationDate] as? Date {
            try? fm.setAttributes([.modificationDate: modDate], ofItemAtPath: tempDest.path)
        }

        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: tempDest)
        } else {
            try fm.moveItem(at: tempDest, to: destination)
        }
        completed = true
    }

    @discardableResult
    static func copyBytes(from inFD: Int32, to outFD: Int32, source: URL, destinationName: String,
                          cancelHandle: OperationCancelHandle?, expected: SourceFileVersion? = nil,
                          didWrite: (Int) throws -> Void = { _ in }) throws -> UInt64 {
        let version = try SourceFileVersion(source: source, descriptor: inFD)
        if let expected, expected != version { throw BurnEngineError.sourceChanged(source.lastPathComponent) }
        var copied: UInt64 = 0
        let bufferSize = 256 * 1024
        var buffer = [UInt8](repeating: 0, count: bufferSize)

        while true {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            let bytesRead = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                while true {
                    let n = Darwin.read(inFD, base, bufferSize)
                    if n < 0 && errno == EINTR { continue }
                    return n
                }
            }
            if bytesRead == 0 {
                break
            }
            if bytesRead < 0 {
                throw BurnEngineError.commandFailed("读取源文件「\(source.lastPathComponent)」失败：\(String(cString: strerror(errno)))")
            }

            copied += UInt64(bytesRead)
            guard copied <= UInt64(version.size) else { throw BurnEngineError.sourceChanged(source.lastPathComponent) }
            var written = 0
            try buffer.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                while written < bytesRead {
                    let n = Darwin.write(outFD, base.advanced(by: written), bytesRead - written)
                    if n > 0 {
                        written += n
                    } else if n < 0 && errno == EINTR {
                        continue
                    } else {
                        throw BurnEngineError.commandFailed("写入目标文件「\(destinationName)」失败：\(String(cString: strerror(errno)))")
                    }
                }
            }
            try didWrite(bytesRead)
        }
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        try version.check(source: source, descriptor: inFD, bytesRead: copied)
        return copied
    }

    private static func isSymbolicLinkPath(_ url: URL) -> Bool {
        var st = stat()
        let rc = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return lstat(path, &st)
        }
        return rc == 0 && (st.st_mode & S_IFMT) == S_IFLNK
    }

    private static func sourceIsDirectory(_ source: URL, expectedDirectory: Bool?) throws -> Bool {
        guard source.isFileURL else {
            throw BurnEngineError.sourceUnavailable(source.path)
        }
        // Check `lstat` FIRST so dangling or cross-machine symlinks are preserved as symlinks instead of crashing backup/ISO export.
        var lstatInfo = stat()
        let lstatRC = source.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return lstat(path, &lstatInfo)
        }
        guard lstatRC == 0 else {
            throw BurnEngineError.sourceUnavailable(source.path)
        }
        if (lstatInfo.st_mode & S_IFMT) == S_IFLNK {
            guard expectedDirectory == nil || expectedDirectory == false else {
                throw BurnEngineError.sourceUnavailable(source.path)
            }
            return false
        }

        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isDirectory),
              expectedDirectory == nil || expectedDirectory == isDirectory.boolValue,
              fm.isReadableFile(atPath: source.path) else {
            throw BurnEngineError.sourceUnavailable(source.path)
        }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey])
        guard isDirectory.boolValue || values.isRegularFile == true else {
            throw BurnEngineError.sourceUnavailable(source.path)
        }
        return isDirectory.boolValue
    }

    private static func sourceChildren(at source: URL) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
        } catch {
            throw BurnEngineError.sourceUnavailable(source.path)
        }
    }

    private static func runBlocking<T: Sendable>(
        cancelHandle: OperationCancelHandle?,
        _ work: @escaping @Sendable () throws -> T
    ) async throws -> T {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    if cancelHandle?.isCancelled == true {
                        continuation.resume(throwing: BurnEngineError.cancelled)
                        return
                    }
                    let value = try work()
                    continuation.resume(returning: value)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func runProcess(
        executablePath: String,
        arguments: [String],
        timeoutSeconds: TimeInterval,
        cancelHandle: OperationCancelHandle?
    ) async throws {
        let result = try await SubprocessTracker.shared.runAsync(
            executablePath: executablePath,
            arguments: arguments,
            timeoutSeconds: timeoutSeconds,
            captureStdout: false,
            captureStderr: true,
            maxOutputBytes: 2 * 1024 * 1024,
            cancelHandle: cancelHandle
        )
        if result.cancelled {
            throw BurnEngineError.cancelled
        }
        if result.timedOut {
            throw BurnEngineError.operationTimedOut(URL(fileURLWithPath: executablePath).lastPathComponent)
        }
        guard result.terminationStatus == 0 else {
            let errText = String(decoding: result.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw BurnEngineError.commandFailed(errText.isEmpty ? "退出码 \(result.terminationStatus)" : errText)
        }
    }
    /// Safely checks whether a DiscRecording `DRErrorStatusErrorKey` value matches `kDRUserCanceledErr` (`0x80020066`)
    /// without ever trapping on `Int32(0x80020066)` bit-width overflow.
    package static func isDRUserCanceledError(_ rawNumber: NSNumber?) -> Bool {
        guard let rawNumber else { return false }
        let rawBits = UInt32(truncatingIfNeeded: rawNumber.int64Value)
        let canceledBits = UInt32(truncatingIfNeeded: kDRUserCanceledErr)
        return rawBits == canceledBits
    }

    /// Clamps DiscRecording progress values and turns Apple's `-1.0` / `NaN` / `Inf` sentinels into `nil`.
    package static func sanitizeProgressFraction(_ raw: Double?) -> Double? {
        guard let raw, raw.isFinite, raw >= 0.0 else { return nil }
        return min(raw, 1.0)
    }
}

// MARK: - DiscRecording Observers & Track Producer

private final class SendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Only a terminal failure before a successful prepare is a proven pre-write
/// rejection. Lost notifications, disconnects and timeouts are not proof.
package final class DRBurnSubmission: @unchecked Sendable {
    package enum FailureState { case notSubmitted, rejected, uncertain, written }
    private let lock = NSLock()
    private let onSubmission: @Sendable () -> Void
    private var submitted = false
    private var writing = false
    private var failed = false
    private var done = false
    private var ejection: Bool?

    var ejectSucceeded: Bool? { lock.withLock { ejection } }
    func recordEjection(_ succeeded: Bool) {
        lock.withLock { ejection = succeeded }
    }

    package init(onSubmission: @escaping @Sendable () -> Void) {
        self.onSubmission = onSubmission
    }

    package func markSubmitted() {
        onSubmission()
        lock.withLock { submitted = true }
    }

    package func observe(_ state: String) {
        lock.withLock {
            guard submitted, !done, !failed else { return }
            switch state {
            case DRStatusStateSessionOpen, DRStatusStateTrackOpen, DRStatusStateTrackWrite,
                 DRStatusStateTrackClose, DRStatusStateSessionClose, DRStatusStateVerifying:
                writing = true
            case DRStatusStateDone: done = true
            case DRStatusStateFailed: failed = true
            default: break // Finishing also follows a rejected prepare.
            }
        }
    }

    package func failureState(producer: ISOFileTrackProducer) -> FailureState {
        lock.withLock {
            guard submitted else { return .notSubmitted }
            if done { return .written }
            if failed, !writing, !producer.passedPreparationOrProducedData { return .rejected }
            return .uncertain
        }
    }
}

private final class BurnProgressObserver: NSObject, @unchecked Sendable {
    private let burn: DRBurn
    private let device: DRDevice
    private let driveID: String
    private let leaseToken: UUID
    private let trackProducer: ISOFileTrackProducer?
    private let submission: DRBurnSubmission?
    private let postWriteVerification: (@Sendable () throws -> Void)?
    private let cleanupResources: @Sendable () -> Void
    private let cancelHandle: OperationCancelHandle?
    private let progress: @Sendable (OperationUpdate) -> Void
    private var completion: ((Result<Void, Error>) -> Void)?
    private var hardwareCleanedUp = false
    private var selfRetain: BurnProgressObserver?
    private var wakeObserver: NSObjectProtocol?
    private var disconnectWorkItem: DispatchWorkItem?
    private var abortWatchdogWorkItem: DispatchWorkItem?
    private var wakeCheckWorkItem: DispatchWorkItem?
    private var revivalWatchdog: DispatchWorkItem?
    let launch = RecordingLaunch()
    private var statusMonitor: RecordingMonitor?
    private var revivalDeviceMonitor: DRRevivalDeviceMonitor?

    func registerRevival(_ continuity: DRRevivalContinuity) throws {
        guard !hardwareCleanedUp, completion != nil else { throw BurnEngineError.cancelled }
        revivalDeviceMonitor = try DRRevivalDeviceMonitor(device: device, continuity: continuity)
    }

    var cancelToken: UUID?

    init(
        burn: DRBurn,
        device: DRDevice,
        driveID: String,
        leaseToken: UUID,
        trackProducer: ISOFileTrackProducer? = nil,
        submission: DRBurnSubmission? = nil,
        postWriteVerification: (@Sendable () throws -> Void)? = nil,
        cleanupResources: @escaping @Sendable () -> Void,
        cancelHandle: OperationCancelHandle?,
        progress: @escaping @Sendable (OperationUpdate) -> Void,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        self.burn = burn
        self.device = device
        self.driveID = driveID
        self.leaseToken = leaseToken
        self.trackProducer = trackProducer
        self.submission = submission
        self.postWriteVerification = postWriteVerification
        self.cleanupResources = cleanupResources
        self.cancelHandle = cancelHandle
        self.progress = progress
        self.completion = completion
    }

    func start() {
        selfRetain = self
        let drCenter = DRNotificationCenter.currentRunLoop()
        drCenter?.addObserver(
            self,
            selector: #selector(handleStatus(_:)),
            name: NSNotification.Name.DRBurnStatusChanged.rawValue,
            object: burn
        )
        drCenter?.addObserver(
            self,
            selector: #selector(handleDeviceDisappeared(_:)),
            name: NSNotification.Name.DRDeviceDisappeared.rawValue,
            object: nil
        )
        wakeObserver = NotificationCenter.default.addObserver(
            forName: HardwareLifecycleNotifications.systemDidWake,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.schedulePostWakeReconciliation()
        }
        let monitor = RecordingMonitor(query: { [weak self] in
            guard let self, self.device.isValid() else { return .init(status: [:], valid: false) }
            guard self.launch.submitted else { return .init(status: [:], valid: true) }
            return .init(status: self.burn.status() as? [String: Any] ?? [:], valid: self.device.isValid())
        }, deliver: { [weak self] decision, status in
            self?.handleRecording(decision, status: status)
        })
        statusMonitor = monitor
        monitor.start()
    }

    func failBeforeSubmission(_ error: Error) {
        finishHardwareAndUI(.failure(error))
    }

    func requestAbort() {
        // A pre-cancelled handle invokes its handler synchronously during registration.
        // Let submission either complete or fail before touching the DRBurn.
        DispatchQueue.main.async { self.abortIfActive() }
    }

    private func abortIfActive() {
        guard !hardwareCleanedUp, abortWatchdogWorkItem == nil else { return }
        noteAbortRequested()
        launch.abort { self.burn.abort() }
    }

    func noteAbortRequested() {
        guard completion != nil, abortWatchdogWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.completion != nil, !self.hardwareCleanedUp else { return }
            self.statusMonitor?.poll(force: true)
            // Cancellation returning is not an indication that the laser or firmware stopped.
            DriveIOGate.shared.markStalled(driveID: self.driveID, token: self.leaseToken)
            self.resumeUIOnly(.failure(BurnEngineError.burnAbortPendingFirmware))
        }
        abortWatchdogWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 20.0, execute: work)
    }

    private func schedulePostWakeReconciliation() {
        guard !hardwareCleanedUp else { return }
        wakeCheckWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.hardwareCleanedUp else { return }
            self.statusMonitor?.poll(force: true)
        }
        wakeCheckWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    private func resumeUIOnly(_ result: Result<Void, Error>) {
        guard let cb = completion else { return }
        completion = nil
        cb(result)
    }

    private func finishHardwareAndUI(_ result: Result<Void, Error>) {
        guard !hardwareCleanedUp else { return }
        hardwareCleanedUp = true
        launch.stop()
        statusMonitor?.stop()
        statusMonitor = nil
        // Watchdog and wake reconciliation can also discover Done without a notification.
        if case .success = result { submission?.observe(DRStatusStateDone) }
        revivalDeviceMonitor?.stop()
        revivalDeviceMonitor = nil
        disconnectWorkItem?.cancel()
        disconnectWorkItem = nil
        abortWatchdogWorkItem?.cancel()
        abortWatchdogWorkItem = nil
        wakeCheckWorkItem?.cancel()
        wakeCheckWorkItem = nil
        revivalWatchdog?.cancel()
        revivalWatchdog = nil
        if let token = cancelToken {
            cancelHandle?.removeCancelHandler(token)
            cancelToken = nil
        }
        let drCenter = DRNotificationCenter.currentRunLoop()
        drCenter?.removeObserver(self, name: NSNotification.Name.DRBurnStatusChanged.rawValue, object: burn)
        drCenter?.removeObserver(self, name: NSNotification.Name.DRDeviceDisappeared.rawValue, object: nil)
        if let wakeObserver {
            NotificationCenter.default.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        if case .success = result, let postWriteVerification, completion != nil {
            progress(OperationUpdate(phase: L10n.tr("engine.progress.checking_disc"), check: .readBackDisc, fractionCompleted: 0.98,
                                     message: L10n.tr("engine.progress.verifying_new_dir")))
            // A synchronous optical read may outlast the retry loop's 25 s
            // deadline. Unblock the UI, but keep the lease until I/O returns.
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.completion != nil else { return }
                self.cancelHandle?.cancel()
                DriveIOGate.shared.markStalled(driveID: self.driveID, token: self.leaseToken)
                self.resumeUIOnly(.failure(BurnEngineError.operationTimedOut("写后回读仍在等待光驱响应。")))
            }
            revivalWatchdog = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: timeout)
            DispatchQueue.global(qos: .userInitiated).async {
                let verified = Result { try postWriteVerification() }
                DispatchQueue.main.async { self.complete(verified) }
            }
        } else {
            complete(result)
        }
    }

    private func complete(_ result: Result<Void, Error>) {
        revivalWatchdog?.cancel()
        revivalWatchdog = nil
        let releasedAfterTimeout = completion == nil
        cleanupResources()
        resumeUIOnly(result)
        if releasedAfterTimeout {
            NotificationCenter.default.post(name: HardwareLifecycleNotifications.driveReleased, object: nil)
        }
        selfRetain = nil
    }

    private var enteredVerification = false

    private func finishWithStatusError(_ status: [String: Any]) {
        submission?.observe(DRStatusStateFailed)
        let errDict = status[DRErrorStatusKey] as? [String: Any]
        let errNumber = errDict?[DRErrorStatusErrorKey] as? NSNumber
        if cancelHandle?.isCancelled == true || BurnEngine.isDRUserCanceledError(errNumber) {
            finishHardwareAndUI(.failure(enteredVerification
                ? BurnEngineError.unconfirmedWrite(written: false, detail: "检查中断，文件可能已写入。")
                : BurnEngineError.cancelled))
            return
        }
        if !device.isValid() {
            finishHardwareAndUI(.failure(BurnEngineError.driveDisconnected))
            return
        }
        let errText = (errDict?[DRErrorStatusErrorStringKey] as? String)
            ?? (errDict?[DRErrorStatusErrorInfoStringKey] as? String)
            ?? "光驱报告写入错误。"
        var diagParts: [String] = [errText]
        if let code = errNumber {
            diagParts.append(String(format: "DRStatusError=0x%08X (%d)", code.uint32Value, code.int32Value))
        }
        if let infoStr = errDict?[DRErrorStatusErrorInfoStringKey] as? String, !infoStr.isEmpty, infoStr != errText {
            diagParts.append("Info=\(infoStr)")
        }
        if let senseStr = errDict?[DRErrorStatusSenseCodeStringKey] as? String, !senseStr.isEmpty {
            diagParts.append("Sense=\(senseStr)")
        }
        if let ascStr = errDict?[DRErrorStatusAdditionalSenseStringKey] as? String, !ascStr.isEmpty {
            diagParts.append("ASC=\(ascStr)")
        }
        if let producerReason = trackProducer?.lastFailureReason {
            diagParts.append("Producer=\(producerReason)")
        }
        finishHardwareAndUI(.failure(BurnEngineError.burnFailed(diagParts.joined(separator: "\n"))))
    }

    @objc private func handleDeviceDisappeared(_ notification: Notification) {
        guard !hardwareCleanedUp else { return }
        let disappearedDevice = notification.object as? DRDevice
        guard disappearedDevice === device || !device.isValid() || disappearedDevice?.isEqual(to: device) == true else { return }
        launch.preventSubmission(.driveDisconnected)
        guard disconnectWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.hardwareCleanedUp else { return }
            self.finishHardwareAndUI(.failure(BurnEngineError.driveDisconnected))
        }
        disconnectWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    @objc private func handleStatus(_ notification: Notification) {
        guard !hardwareCleanedUp else { return }
        guard launch.submitted else { return }
        guard let status = notification.userInfo as? [String: Any] else {
            statusMonitor?.poll(force: true)
            return
        }
        statusMonitor?.receive(status, valid: device.isValid())
    }

    private func handleRecording(_ decision: RecordingLiveness.Decision, status: [String: Any]) {
        guard !hardwareCleanedUp else { return }
        switch decision {
        case .done: finishHardwareAndUI(.success(())); return
        case .failed: finishWithStatusError(status); return
        case .disconnected: finishHardwareAndUI(.failure(BurnEngineError.driveDisconnected)); return
        case .uncertain:
            launch.preventSubmission()
            DriveIOGate.shared.markStalled(driveID: driveID, token: leaseToken)
            resumeUIOnly(.failure(BurnEngineError.recordingStatusLost))
            return
        case .warn:
            progress(OperationUpdate(phase: L10n.tr("engine.progress.waiting_drive_progress"), message: L10n.tr("engine.progress.waiting_burn_status"),
                                     canCancel: false))
            return
        case .waiting: return
        case .progress: break
        }
        let state = status[DRStatusStateKey] as? String ?? ""
        let percent = BurnEngine.sanitizeProgressFraction((status[DRStatusPercentCompleteKey] as? NSNumber)?.doubleValue)
        submission?.observe(state)
        if state == DRStatusStateFinishing, submission != nil, trackProducer?.passedPreparationOrProducedData == false {
            progress(OperationUpdate(phase: L10n.tr("engine.progress.waiting_drive_response"), message: L10n.tr("engine.progress.do_not_disconnect"), canCancel: false))
            return
        }
        switch state {
        case DRStatusStatePreparing:
            progress(OperationUpdate(phase: L10n.tr("progress.burn.prepare"), fractionCompleted: percent, reportedByDrive: true, message: L10n.tr("engine.progress.preparing_drive_files")))
        case DRStatusStateSessionOpen, DRStatusStateTrackOpen:
            progress(OperationUpdate(phase: L10n.tr("engine.progress.starting_write"), fractionCompleted: percent, reportedByDrive: true, message: L10n.tr("engine.progress.preparing_write_pos")))
        case DRStatusStateTrackWrite:
            progress(OperationUpdate(phase: L10n.tr("engine.progress.burning"), fractionCompleted: percent, reportedByDrive: true, message: L10n.tr("engine.progress.writing_files_keep")))
        case DRStatusStateTrackClose, DRStatusStateSessionClose, DRStatusStateFinishing:
            progress(OperationUpdate(phase: L10n.tr("engine.progress.finishing"), fractionCompleted: percent, reportedByDrive: true, message: L10n.tr("engine.progress.finishing_dir_keep"), canCancel: false))
        case DRStatusStateVerifying:
            enteredVerification = true
            progress(OperationUpdate(phase: L10n.tr("engine.progress.verifying_files"), check: .verifyFiles, fractionCompleted: percent, reportedByDrive: true, message: L10n.tr("engine.progress.verifying_files_keep"), canCancel: false))
        default:
            break
        }
    }
}

private final class EraseProgressObserver: NSObject, @unchecked Sendable {
    private let erase: DRErase
    private let device: DRDevice
    private let progress: @Sendable (OperationUpdate) -> Void
    private var completion: ((Result<Void, Error>) -> Void)?
    private var selfRetain: EraseProgressObserver?
    private var wakeObserver: NSObjectProtocol?
    private var disconnectWorkItem: DispatchWorkItem?
    private var wakeCheckWorkItem: DispatchWorkItem?
    let launch = RecordingLaunch()
    private var statusMonitor: RecordingMonitor?
    private let driveID: String
    private let leaseToken: UUID
    private let fullErase: Bool
    private var hardwareFinished = false

    init(
        erase: DRErase,
        device: DRDevice,
        driveID: String,
        leaseToken: UUID,
        fullErase: Bool,
        progress: @escaping @Sendable (OperationUpdate) -> Void,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        self.erase = erase
        self.device = device
        self.driveID = driveID
        self.leaseToken = leaseToken
        self.fullErase = fullErase
        self.progress = progress
        self.completion = completion
    }

    func start() {
        selfRetain = self
        let drCenter = DRNotificationCenter.currentRunLoop()
        drCenter?.addObserver(
            self,
            selector: #selector(handleStatus(_:)),
            name: NSNotification.Name.DREraseStatusChanged.rawValue,
            object: erase
        )
        drCenter?.addObserver(
            self,
            selector: #selector(handleDeviceDisappeared(_:)),
            name: NSNotification.Name.DRDeviceDisappeared.rawValue,
            object: nil
        )
        wakeObserver = NotificationCenter.default.addObserver(
            forName: HardwareLifecycleNotifications.systemDidWake,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.schedulePostWakeReconciliation()
        }
        let monitor = RecordingMonitor(fullErase: fullErase, query: { [weak self] in
            guard let self, self.device.isValid() else { return .init(status: [:], valid: false) }
            guard self.launch.submitted else { return .init(status: [:], valid: true) }
            return .init(status: self.erase.status() as? [String: Any] ?? [:], valid: self.device.isValid())
        }, deliver: { [weak self] decision, status in
            self?.handleRecording(decision, status: status)
        })
        statusMonitor = monitor
        monitor.start()
    }

    private func schedulePostWakeReconciliation() {
        guard !hardwareFinished else { return }
        wakeCheckWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.statusMonitor?.poll(force: true) }
        wakeCheckWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    func failBeforeSubmission(_ error: Error) {
        finish(.failure(error))
    }

    private func finish(_ result: Result<Void, Error>) {
        guard !hardwareFinished else { return }
        hardwareFinished = true
        let cb = completion
        completion = nil
        launch.stop()
        statusMonitor?.stop()
        statusMonitor = nil
        disconnectWorkItem?.cancel()
        disconnectWorkItem = nil
        wakeCheckWorkItem?.cancel()
        wakeCheckWorkItem = nil
        let drCenter = DRNotificationCenter.currentRunLoop()
        drCenter?.removeObserver(self, name: NSNotification.Name.DREraseStatusChanged.rawValue, object: erase)
        drCenter?.removeObserver(self, name: NSNotification.Name.DRDeviceDisappeared.rawValue, object: nil)
        if let wakeObserver {
            NotificationCenter.default.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        HardwareScanner.invalidateProbeCache(forDriveID: driveID)
        DriveIOGate.shared.release(driveID: driveID, token: leaseToken)
        if let cb { cb(result) }
        else { NotificationCenter.default.post(name: HardwareLifecycleNotifications.driveReleased, object: nil) }
        selfRetain = nil
    }

    @objc private func handleDeviceDisappeared(_ notification: Notification) {
        guard !hardwareFinished else { return }
        let disappearedDevice = notification.object as? DRDevice
        guard disappearedDevice === device || !device.isValid() || disappearedDevice?.isEqual(to: device) == true else { return }
        launch.preventSubmission(.driveDisconnected)
        guard disconnectWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.hardwareFinished else { return }
            self.finish(.failure(BurnEngineError.driveDisconnected))
        }
        disconnectWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    @objc private func handleStatus(_ notification: Notification) {
        guard !hardwareFinished else { return }
        guard launch.submitted else { return }
        guard let status = notification.userInfo as? [String: Any] else {
            statusMonitor?.poll(force: true)
            return
        }
        statusMonitor?.receive(status, valid: device.isValid())
    }

    private func handleRecording(_ decision: RecordingLiveness.Decision, status: [String: Any]) {
        guard !hardwareFinished else { return }
        switch decision {
        case .done: finish(.success(())); return
        case .failed:
            let errDict = status[DRErrorStatusKey] as? [String: Any]
            let errText = (errDict?[DRErrorStatusErrorStringKey] as? String) ?? "光驱擦除失败。"
            finish(.failure(BurnEngineError.eraseFailed(errText)))
            return
        case .disconnected: finish(.failure(BurnEngineError.driveDisconnected)); return
        case .uncertain:
            launch.preventSubmission()
            DriveIOGate.shared.markStalled(driveID: driveID, token: leaseToken)
            let cb = completion
            completion = nil
            cb?(.failure(BurnEngineError.recordingStatusLost))
            return
        case .warn:
            progress(OperationUpdate(phase: L10n.tr("engine.progress.waiting_drive_progress"), message: L10n.tr("engine.progress.waiting_erase_status"),
                                     canCancel: false))
            return
        case .waiting: return
        case .progress: break
        }
        let state = status[DRStatusStateKey] as? String ?? ""
        let percent = BurnEngine.sanitizeProgressFraction((status[DRStatusPercentCompleteKey] as? NSNumber)?.doubleValue)

        switch state {
        case DRStatusStatePreparing:
            progress(OperationUpdate(phase: L10n.tr("engine.progress.prepare_erase"), fractionCompleted: percent, reportedByDrive: true, message: L10n.tr("engine.progress.prepare_erase_msg"), canCancel: false))
        case DRStatusStateErasing:
            progress(OperationUpdate(phase: L10n.tr("engine.progress.erasing"), fractionCompleted: percent, reportedByDrive: true, message: L10n.tr("engine.progress.erasing_minutes_msg"), canCancel: false))
        default:
            break
        }
    }
}

package struct ISORevivalTarget: Sendable {
    let requiresRevivalReserve: Bool
    let mediaRegistryID: UInt64
    let mediaType: String
    let sessionCount: Int
    let trackCount: Int
    let blocksUsed: UInt64
    let targetSessionNumber: Int
    let targetTrackNumber: Int
    let nextWritableLBA: UInt64

    package init(
        mediaRegistryID: UInt64, mediaType: String, sessionCount: Int, trackCount: Int, blocksUsed: UInt64,
        targetSessionNumber: Int, targetTrackNumber: Int, nextWritableLBA: UInt64,
        requiresRevivalReserve: Bool = true
    ) {
        self.requiresRevivalReserve = requiresRevivalReserve
        self.mediaRegistryID = mediaRegistryID
        self.mediaType = mediaType
        self.sessionCount = sessionCount
        self.trackCount = trackCount
        self.blocksUsed = blocksUsed
        self.targetSessionNumber = targetSessionNumber
        self.targetTrackNumber = targetTrackNumber
        self.nextWritableLBA = nextWritableLBA
    }

    // Reject cached pre-burn data while IOMedia is being republished. The
    // post-burn registry ID may legitimately differ from the original ID.
    package func matchesWrittenMedia(_ media: MediaInfo, finalized: Bool = false) -> Bool {
        media.state == .present && media.mediaType == mediaType
            && (finalized ? !media.isAppendable : media.isAppendable && media.blocksFree > 0)
            && !media.isBlank && media.blocksUsed > blocksUsed
            && media.sessionCount > sessionCount && media.trackCount > trackCount
    }
}

/// Streams a raw 2048-byte-aligned ISO/UDF track directly to `DRBurn`.
/// `produceData(... atAddress:)` and `verifyData(... atAddress:)` receive zero-based byte offsets.
package final class ISOFileTrackProducer: NSObject, DRTrackDataProduction, @unchecked Sendable {
    private let fileURL: URL
    private let original: SourceFileVersion
    package let totalBlocks: UInt64
    package let totalBytes: UInt64
    private let isDVDOrNewer: Bool
    private let expectedSessionCount: Int?
    private let requiresAppendableMedia: Bool
    private let strictRevivalTarget: ISORevivalTarget?
    package var strictDeviceProviderOverride: (() -> (status: [String: Any], liveMediaRegistryID: UInt64?))?
    private var fileHandle: FileHandle?
    private let stateLock = NSLock()
    private var _lastFailureReason: String?
    private var _writeBytesProduced: UInt64 = 0
    private var _verifyBytesProduced: UInt64 = 0
    private var _strictPreparationRejected = false
    private var preparedForRevival = false
    private var verifying = false
    private var revivalContinuity: DRRevivalContinuity?

    fileprivate var passedPreparationOrProducedData: Bool {
        stateLock.withLock { preparedForRevival || _writeBytesProduced > 0 || _verifyBytesProduced > 0 }
    }

    package var lastFailureReason: String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _lastFailureReason
    }

    package var totalBytesProduced: UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _writeBytesProduced
    }

    package var verifyBytesProduced: UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _verifyBytesProduced
    }

    var strictPreparationRejected: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _strictPreparationRejected
    }

    private func recordFailure(_ reason: String) {
        stateLock.lock()
        if !_strictPreparationRejected { _lastFailureReason = reason }
        stateLock.unlock()
    }

    package init(
        fileURL: URL,
        isDVDOrNewer: Bool,
        expectedSessionCount: Int? = nil,
        requiresAppendableMedia: Bool = false,
        strictRevivalTarget: ISORevivalTarget? = nil
    ) throws {
        self.fileURL = fileURL
        self.isDVDOrNewer = isDVDOrNewer
        self.expectedSessionCount = expectedSessionCount
        self.requiresAppendableMedia = requiresAppendableMedia
        self.strictRevivalTarget = strictRevivalTarget
        original = try SourceFileVersion(source: fileURL)
        let fileSize = UInt64(original.size)
        guard fileSize > 0, fileSize % MediaInfo.blockSize == 0 else {
            throw BurnEngineError.burnFailed("增量镜像大小与光盘扇区不对齐。")
        }
        self.totalBytes = fileSize
        self.totalBlocks = fileSize / MediaInfo.blockSize
        super.init()
    }

    private func openTrack() throws -> FileHandle {
        let descriptor = fileURL.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK) } ?? -1
        }
        guard descriptor >= 0 else { throw BurnEngineError.sourceUnavailable(fileURL.path) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard try SourceFileVersion(source: fileURL, descriptor: descriptor) == original else {
            throw BurnEngineError.sourceChanged(fileURL.lastPathComponent)
        }
        return file
    }

    // A callback that already captured the previous handle may finish safely.
    // ARC closes the descriptor only after that reader drops its reference.
    private func detachTrack() {
        stateLock.withLock { fileHandle = nil }
    }

    package var trackProperties: [String: Any] {
        [
            DRTrackLengthKey: NSNumber(value: totalBlocks),
            DRBlockSizeKey: Int(kDRBlockSizeMode1Data),
            DRBlockTypeKey: Int(kDRBlockTypeMode1Data),
            DRDataFormKey: Int(kDRDataFormMode1Data),
            DRSessionFormatKey: Int(kDRSessionFormatMode1Data),
            DRTrackModeKey: Int(isDVDOrNewer ? kDRTrackModeDVDData : kDRTrackMode1Data),
            DRVerificationTypeKey: DRVerificationTypeProduceAgain
        ]
    }

    package func estimateLength(of track: DRTrack!) -> UInt64 {
        totalBlocks
    }

    package static func validateStrictRevivalTarget(
        deviceMedia: [String: Any], callbackMedia: [String: Any]?,
        target: ISORevivalTarget, trackBlocks: UInt64, liveMediaRegistryID: UInt64?
    ) -> Bool {
        do {
            try requireRevivalID(liveMediaRegistryID, target: target)
            let live = try DRRevivalMediaSnapshot(deviceMedia: deviceMedia, target: target, trackBlocks: trackBlocks)
            if let callbackMedia {
                let callback = try callbackSnapshot(callbackMedia, target: target, trackBlocks: trackBlocks)
                try callback.validateContinuity(from: live, requireTrackIdentity: false)
            }
            return true
        } catch { return false }
    }

    // Some versions wrap the media in device status. Require a complete
    // snapshot from one source, without filling missing fields from preflight.
    private static func callbackSnapshot(
        _ status: [String: Any], target: ISORevivalTarget, trackBlocks: UInt64
    ) throws -> DRRevivalMediaSnapshot {
        let info = status[DRDeviceMediaInfoKey] as? [String: Any] ?? status
        let snapshot = try DRRevivalMediaSnapshot(deviceMedia: info, target: target, trackBlocks: trackBlocks)
        try snapshot.validateCallback(status)
        return snapshot
    }

    private static func requireRevivalID(_ liveID: UInt64?, target: ISORevivalTarget) throws {
        guard target.mediaRegistryID != 0, liveID == target.mediaRegistryID else {
            let actual = liveID.map(String.init) ?? "缺失"
            throw DRRevivalMediaSnapshot.rejection("实时 IOMedia ID 为 \(actual)，预期 \(target.mediaRegistryID)。")
        }
    }

    private func liveRevivalStatus(
        _ device: DRDevice?, continuity: DRRevivalContinuity, target: ISORevivalTarget, preparing: Bool
    ) throws -> (snapshot: DRRevivalMediaSnapshot?, id: UInt64?) {
        let status: [String: Any]
        let id: UInt64?
        if let override = strictDeviceProviderOverride {
            (status, id) = override()
        } else {
            guard let device, device.isValid(), !device.trayIsOpen(),
                  let driveID = continuity.driveID,
                  HardwareScanner.opticalDriveRegistryID(for: device) == driveID,
                  let current = device.status() as? [String: Any] else {
                throw DRRevivalMediaSnapshot.rejection("光驱已断开、托盘已打开或无法确认目标光驱。")
            }
            status = current
            id = try HardwareScanner.checkedMediaRegistryID(forOpticalDriveRegistryID: driveID)
        }
        if !preparing || id != nil { try Self.requireRevivalID(id, target: target) }
        if let tray = status[DRDeviceIsTrayOpenKey], DRRevivalMediaSnapshot.unsigned(tray) != 0 {
            throw DRRevivalMediaSnapshot.rejection("无法确认托盘关闭。")
        }
        if preparing, DRRevivalContinuity.isQuiesced(status) { return (nil, id) }
        guard status[DRDeviceMediaStateKey] as? String == DRDeviceMediaStateMediaPresent,
              let media = status[DRDeviceMediaInfoKey] as? [String: Any] else {
            throw DRRevivalMediaSnapshot.rejection("光驱未报告就绪的盘片，或缺少介质属性。")
        }
        let snapshot = try DRRevivalMediaSnapshot(deviceMedia: media, target: target, trackBlocks: totalBlocks,
            deviceIsBusy: DRRevivalMediaSnapshot.unsigned(status[DRDeviceIsBusyKey]) == 1)
        return (snapshot, id)
    }

    fileprivate func startRevivalMonitoring(device: DRDevice, burn: DRBurn, observer: BurnProgressObserver) throws {
        guard let target = strictRevivalTarget else { return }
        guard let driveID = HardwareScanner.opticalDriveRegistryID(for: device) else {
            throw DRRevivalMediaSnapshot.rejection("提交前无法绑定光驱注册表 ID。")
        }
        let media = try OpticalMediaInstanceMonitor(driveID: driveID, expectedID: target.mediaRegistryID)
        let continuity = DRRevivalContinuity(driveID: driveID) { media.observedDifferentMedia }
        // Only notification registration requires the main run loop.
        try DispatchQueue.main.sync { try observer.registerRevival(continuity) }
        try armRevival(device: device, burnID: ObjectIdentifier(burn), continuity: continuity)
        try Self.requireRevivalID(HardwareScanner.liveMediaRegistryID(forOpticalDriveRegistryID: driveID), target: target)
    }

    package func armRevival(device: DRDevice?, burnID: ObjectIdentifier, continuity: DRRevivalContinuity) throws {
        guard let target = strictRevivalTarget else { return }
        guard let media = try liveRevivalStatus(device, continuity: continuity, target: target, preparing: false).snapshot else {
            throw DRRevivalMediaSnapshot.rejection("提交前未取得完整的盘片信息。")
        }
        try continuity.arm(burnID: burnID, media: media)
        stateLock.withLock { revivalContinuity = continuity }
    }

    package func prepareRevival(device: DRDevice?, burnID: ObjectIdentifier?, callbackMedia: [String: Any]?) -> Bool {
        guard let target = strictRevivalTarget, !strictPreparationRejected else { return false }
        detachTrack()
        do {
            guard let callbackMedia else { throw DRRevivalMediaSnapshot.rejection("缺少 DRBurn 回调介质属性。") }
            guard let continuity = stateLock.withLock({ revivalContinuity }) else {
                throw DRRevivalMediaSnapshot.rejection("回调缺少提交前的 IOMedia 身份核验。")
            }
            let callback = try Self.callbackSnapshot(callbackMedia, target: target, trackBlocks: totalBlocks)
            let handle = try openTrack()
            let live = try liveRevivalStatus(device, continuity: continuity, target: target, preparing: true)
            try continuity.validateCallback(burnID: burnID, callback: callback, live: live.snapshot, liveID: live.id)
            stateLock.withLock {
                fileHandle = handle
                preparedForRevival = true
                verifying = false
            }
            return true
        } catch {
            let detail = BurnEngineError.presentable(from: error).technicalDetail ?? error.localizedDescription
            stateLock.withLock {
                _strictPreparationRejected = true
                _lastFailureReason = detail
            }
            return false
        }
    }

    package func prepare(_ track: DRTrack!, for burn: DRBurn!, toMedia mediaInfo: [AnyHashable: Any]!) -> Bool {
        // DRTrack.h documents a device status dictionary. Some callers pass the inner media dictionary.
        let rawDict = mediaInfo as? [String: Any]
        if strictRevivalTarget != nil {
            return prepareRevival(device: burn?.device(), burnID: burn.map(ObjectIdentifier.init), callbackMedia: rawDict)
        }

        stateLock.withLock {
            fileHandle = nil
            verifying = false
            _lastFailureReason = nil
            _writeBytesProduced = 0
            _verifyBytesProduced = 0
        }
        let nestedFromArg = rawDict?[DRDeviceMediaInfoKey] as? [String: Any]
        let deviceMediaDict = (burn?.device()?.status() as? [String: Any])?[DRDeviceMediaInfoKey] as? [String: Any]

        var mergedMedia: [String: Any] = deviceMediaDict ?? [:]
        if let argMedia = nestedFromArg ?? rawDict {
            for (k, v) in argMedia {
                mergedMedia[k] = v
            }
        }

        let isSpeedTestCall = (burn == nil && rawDict == nil && !requiresAppendableMedia && expectedSessionCount == nil)
        if !isSpeedTestCall {
            guard !mergedMedia.isEmpty else {
                recordFailure("prepare rejected: missing media metadata dictionary")
                return false
            }
            if requiresAppendableMedia {
                let isAppendable = DRRevivalMediaSnapshot.unsigned(mergedMedia[DRDeviceMediaIsAppendableKey])
                // An omitted blank flag requires independent proof of recorded data.
                let isBlank = DRRevivalMediaSnapshot.unsigned(mergedMedia[DRDeviceMediaIsBlankKey])
                let recorded = mergedMedia[DRDeviceMediaIsBlankKey] == nil
                    && (DRRevivalMediaSnapshot.unsigned(mergedMedia[DRDeviceMediaBlocksUsedKey]) ?? 0) > 0
                    && (DRRevivalMediaSnapshot.unsigned(mergedMedia[DRDeviceMediaSessionCountKey]) ?? 0) > 0
                guard isAppendable == 1, isBlank == 0 || recorded else {
                    recordFailure("prepare rejected: requiresAppendableMedia=true, got isAppendable=\(String(describing: isAppendable)), isBlank=\(String(describing: isBlank))")
                    return false
                }
            }
            if let expectedSessions = expectedSessionCount {
                guard let actualSessions = (mergedMedia[DRDeviceMediaSessionCountKey] as? NSNumber)?.intValue else {
                    recordFailure("prepare rejected: expectedSessions=\(expectedSessions) but session count key missing")
                    return false
                }
                guard actualSessions == expectedSessions else {
                    recordFailure("prepare rejected: expectedSessions=\(expectedSessions), actualSessions=\(actualSessions)")
                    return false
                }
            }
            if let raw = mergedMedia[DRDeviceMediaBlocksFreeKey] {
                guard let freeBlocks = DRRevivalMediaSnapshot.unsigned(raw),
                      freeBlocks <= UInt64(UInt32.max) + 1, totalBlocks <= freeBlocks else {
                    recordFailure("prepare rejected: invalid or insufficient free blocks")
                    return false
                }
            }
        }
        do {
            let opened = try openTrack()
            stateLock.withLock { fileHandle = opened }
            return true
        } catch {
            recordFailure("prepare failed: \(error.localizedDescription)")
            return false
        }
    }

    package func cleanupTrack(afterBurn track: DRTrack!) {
        detachTrack()
    }

    package func producePreGap(
        for track: DRTrack!,
        intoBuffer buffer: UnsafeMutablePointer<CChar>!,
        length bufferLength: UInt32,
        atAddress address: UInt64,
        blockSize: UInt32,
        ioFlags flags: UnsafeMutablePointer<UInt32>!
    ) -> UInt32 {
        guard let buffer else {
            recordFailure("producePreGap received nil buffer at byteOffset=\(address)")
            return 0
        }
        memset(buffer, 0, Int(bufferLength))
        return bufferLength
    }

    package func produceData(
        for track: DRTrack!,
        intoBuffer buffer: UnsafeMutablePointer<CChar>!,
        length bufferLength: UInt32,
        atAddress address: UInt64,
        blockSize: UInt32,
        ioFlags flags: UnsafeMutablePointer<UInt32>!
    ) -> UInt32 {
        guard let buffer else {
            recordFailure("produceData received nil buffer at byteOffset=\(address)")
            return 0
        }
        if strictRevivalTarget != nil, stateLock.withLock({ !verifying && _writeBytesProduced == 0 }) {
            do {
                guard let continuity = stateLock.withLock({ revivalContinuity }) else {
                    throw DRRevivalMediaSnapshot.rejection("缺少介质连续性监控。")
                }
                try continuity.checkBeforeFirstData()
            } catch {
                recordFailure(BurnEngineError.presentable(from: error).technicalDetail ?? error.localizedDescription)
                return 0
            }
        }
        guard let data = readBytes(atByteAddress: address, blockSize: blockSize, length: bufferLength) else {
            return 0
        }
        data.withUnsafeBytes { raw in
            if let base = raw.baseAddress { memcpy(buffer, base, data.count) }
        }
        stateLock.lock()
        if verifying { _verifyBytesProduced = _verifyBytesProduced.addingFileSize(UInt64(data.count)) }
        else { _writeBytesProduced = _writeBytesProduced.addingFileSize(UInt64(data.count)) }
        stateLock.unlock()
        return UInt32(data.count)
    }

    package func prepareTrack(forVerification track: DRTrack!) -> Bool {
        detachTrack()
        do {
            let opened = try openTrack()
            stateLock.withLock {
                verifying = true
                _verifyBytesProduced = 0
                fileHandle = opened
            }
            return true
        } catch {
            recordFailure("prepareTrackForVerification failed: \(error.localizedDescription)")
            return false
        }
    }

    package func verifyPreGap(
        for track: DRTrack!,
        inBuffer buffer: UnsafePointer<CChar>!,
        length bufferLength: UInt32,
        atAddress address: UInt64,
        blockSize: UInt32,
        ioFlags flags: UnsafeMutablePointer<UInt32>!
    ) -> Bool {
        true
    }

    package func verifyData(
        for track: DRTrack!,
        inBuffer buffer: UnsafePointer<CChar>!,
        length bufferLength: UInt32,
        atAddress address: UInt64,
        blockSize: UInt32,
        ioFlags flags: UnsafeMutablePointer<UInt32>!
    ) -> Bool {
        guard let buffer, let expected = readBytes(atByteAddress: address, blockSize: blockSize, length: bufferLength),
              expected.count == Int(bufferLength) else { return false }
        let matched = expected.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            return memcmp(base, buffer, expected.count) == 0
        }
        if matched {
            stateLock.lock()
            _verifyBytesProduced = _verifyBytesProduced.addingFileSize(UInt64(expected.count))
            stateLock.unlock()
        }
        return matched
    }

    private func readBytes(atByteAddress byteAddress: UInt64, blockSize: UInt32, length: UInt32) -> Data? {
        guard let handle = stateLock.withLock({ fileHandle }) else {
            recordFailure("readBytes called while fileHandle is nil (byteOffset=\(byteAddress))")
            return nil
        }
        guard blockSize == UInt32(MediaInfo.blockSize) else {
            recordFailure("readBytes unexpected blockSize=\(blockSize) (expected \(MediaInfo.blockSize))")
            return nil
        }
        guard length > 0, length % blockSize == 0,
              byteAddress < totalBytes, byteAddress % UInt64(blockSize) == 0 else {
            recordFailure("readBytes out-of-range/unaligned: byteOffset=\(byteAddress) req=\(length) totalBytes=\(totalBytes) blockSize=\(blockSize)")
            return nil
        }
        let byteCount = Int(min(UInt64(length), totalBytes - byteAddress))
        // DRTrackDataProduction callbacks may overlap. Never use seek + read on
        // a shared file description: each request has its own byte offset.
        return withExtendedLifetime(handle) {
            let fd = handle.fileDescriptor
            var data = Data(count: byteCount)
            let complete = data.withUnsafeMutableBytes { raw -> Bool in
                guard let base = raw.baseAddress else { return false }
                var done = 0
                while done < byteCount {
                    let read = Darwin.pread(fd, base.advanced(by: done), byteCount - done, off_t(byteAddress) + off_t(done))
                    if read < 0 && errno == EINTR { continue }
                    guard read > 0 else { return false }
                    done += read
                }
                return true
            }
            guard complete, (try? SourceFileVersion(source: fileURL, descriptor: fd)) == original else {
                recordFailure("Track image changed or short read at byteOffset=\(byteAddress) expected=\(byteCount)")
                return nil
            }
            return data
        }
    }

    package func cleanupTrack(afterVerification track: DRTrack!) -> Bool {
        detachTrack()
        return true
    }
}
