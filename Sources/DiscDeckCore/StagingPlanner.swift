import Foundation

public struct StagingSummary: Sendable, Equatable {
    public let itemCount: Int
    public let payloadBytes: UInt64
    public let maxSingleFileBytes: UInt64
    public let estimatedOverheadBytes: UInt64
    public let totalEstimatedBytes: UInt64
    public let targetCapacityBytes: UInt64

    public var hasOversizedSingleFileForISO9660: Bool {
        maxSingleFileBytes > StagingPlanner.iso9660MaxSingleFileBytes
    }

    public var utilizationFraction: Double {
        guard targetCapacityBytes > 0 else { return 0 }
        return Double(totalEstimatedBytes) / Double(targetCapacityBytes)
    }

    public var exceedsCapacity: Bool {
        targetCapacityBytes > 0 && totalEstimatedBytes > targetCapacityBytes
    }

    public var remainingBytes: UInt64 {
        guard targetCapacityBytes > totalEstimatedBytes else { return 0 }
        return targetCapacityBytes - totalEstimatedBytes
    }

    public var excessBytes: UInt64 {
        guard exceedsCapacity else { return 0 }
        return totalEstimatedBytes - targetCapacityBytes
    }
}

public struct MultiSessionOffsets: Sendable, Equatable {
    public let previousSessionStartLBA: UInt64
    public let nextWritableLBA: UInt64

    public init(previousSessionStartLBA: UInt64, nextWritableLBA: UInt64) {
        self.previousSessionStartLBA = previousSessionStartLBA
        self.nextWritableLBA = nextWritableLBA
    }

    public var msinfoParameter: String {
        "\(previousSessionStartLBA),\(nextWritableLBA)"
    }
}

/// Active UDF+VAT session geometry resolved from live `TrackInfo` entries, cleanly distinguishing
/// an open incremental packet track (with recorded packets) from a closed session followed by a blank track.
public struct UDFActiveSessionGeometry: Sendable, Equatable {
    public let sessionStartLBA: UInt64
    public let lastRecordedLBA: UInt64
    public let nextWritableLBA: UInt64?
    public let isOpenPacketTrack: Bool
    public let activeTrackNumber: UInt16

    public init(
        sessionStartLBA: UInt64,
        lastRecordedLBA: UInt64,
        nextWritableLBA: UInt64?,
        isOpenPacketTrack: Bool,
        activeTrackNumber: UInt16
    ) {
        self.sessionStartLBA = sessionStartLBA
        self.lastRecordedLBA = lastRecordedLBA
        self.nextWritableLBA = nextWritableLBA
        self.isOpenPacketTrack = isOpenPacketTrack
        self.activeTrackNumber = activeTrackNumber
    }
}

public enum StagingPlanner {
    /// ISO 9660 / Joliet single-file size limit (4 GiB - 1 byte). Larger files require UDF.
    public static let iso9660MaxSingleFileBytes: UInt64 = 4_294_967_295

    private static let exactMacMetadataNames: Set<String> = [
        ".DS_Store",
        "__MACOSX",
        ".Spotlight-V100",
        ".Trashes",
        ".fseventsd",
        ".TemporaryItems",
        ".DocumentRevisions-V100",
        ".VolumeIcon.icns",
        ".apdisk"
    ]

    /// Returns true for macOS-specific Finder / filesystem metadata junk that should be ignored
    /// before staging, pasting, ISO generation, or burning.
    public static func isMacOSMetadataJunk(_ name: String) -> Bool {
        if exactMacMetadataNames.contains(name) { return true }
        if name.hasPrefix("._") { return true }
        return false
    }

    public static func isValidStagedName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    public static func makeStagedItem(from url: URL, ignoreMacOSMetadata: Bool = true,
                                      cancelHandle: OperationCancelHandle? = nil) throws -> StagedItem? {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        if ignoreMacOSMetadata && isMacOSMetadataJunk(url.lastPathComponent) {
            return nil
        }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw NSError(
                domain: "DiscDeck",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: L10n.fmt("error.source_not_found_format", url.lastPathComponent)]
            )
        }
        let stats = measureStats(at: url, ignoreMacOSMetadata: ignoreMacOSMetadata, cancelHandle: cancelHandle)
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        return StagedItem(
            name: url.lastPathComponent,
            sourceURL: url,
            isDirectory: isDir.boolValue,
            sizeBytes: stats.totalBytes,
            maxSingleFileBytes: stats.maxSingleFileBytes
        )
    }

    public static func measureSize(at url: URL, ignoreMacOSMetadata: Bool = true) -> UInt64 {
        measureStats(at: url, ignoreMacOSMetadata: ignoreMacOSMetadata).totalBytes
    }

    public static func measureStats(
        at url: URL,
        ignoreMacOSMetadata: Bool = true,
        cancelHandle: OperationCancelHandle? = nil
    ) -> (totalBytes: UInt64, maxSingleFileBytes: UInt64) {
        if cancelHandle?.isCancelled == true { return (0, 0) }
        if ignoreMacOSMetadata && isMacOSMetadataJunk(url.lastPathComponent) { return (0, 0) }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return (0, 0) }
        if !isDir.boolValue {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            let size = UInt64(max(values?.fileSize ?? 0, 0))
            return (size, size)
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey],
            options: []
        ) else {
            return (0, 0)
        }
        var total: UInt64 = 0
        var largest: UInt64 = 0
        for case let childURL as URL in enumerator {
            if cancelHandle?.isCancelled == true { return (0, 0) }
            let name = childURL.lastPathComponent
            let values = try? childURL.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey])
            if ignoreMacOSMetadata && isMacOSMetadataJunk(name) {
                if values?.isDirectory == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            if values?.isRegularFile == true {
                let size = UInt64(max(values?.fileSize ?? 0, 0))
                total = total.addingFileSize(size)
                if size > largest { largest = size }
            }
        }
        return (total, largest)
    }

    /// Pre-checks top-level staged items against existing top-level disc entries using Windows case-insensitive rules.
    /// Allows merging into an existing top-level directory with identical name/casing (supported by xorriso),
    /// while flagging file collisions and case-mismatch collisions (`Photos` vs `photos`).
    public static func findTopLevelNameConflicts(
        items: [StagedItem],
        existingFiles: [DiscFileEntry]
    ) -> Set<UUID> {
        let locale = Locale(identifier: "en_US_POSIX")
        var existingByFolded: [String: DiscFileEntry] = [:]
        for entry in existingFiles {
            existingByFolded[entry.name.folding(options: .caseInsensitive, locale: locale)] = entry
        }
        var conflicts = Set<UUID>()
        var seenStaged: [String: UUID] = [:]

        for item in items {
            let folded = item.name.folding(options: .caseInsensitive, locale: locale)
            if let existing = existingByFolded[folded] {
                let isSafeDirectoryMerge = existing.isDirectory && item.isDirectory && existing.name == item.name
                if !isSafeDirectoryMerge {
                    conflicts.insert(item.id)
                }
            }
            if let firstID = seenStaged[folded] {
                conflicts.insert(firstID)
                conflicts.insert(item.id)
            } else {
                seenStaged[folded] = item.id
            }
        }
        return conflicts
    }

    /// Reuse the folded names and next available suffix for a whole drop/import.
    public struct NameAllocator: Sendable {
        private var occupied: Set<String>
        private var next: [String: Int] = [:]

        public init(existingNames: some Sequence<String>) {
            occupied = Set(existingNames.map(Self.key))
        }

        private static func key(_ name: String) -> String {
            name.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        }

        public mutating func reserve(_ proposed: String) -> String {
            let key = Self.key(proposed)
            if occupied.insert(key).inserted { return proposed }
            let ext = (proposed as NSString).pathExtension
            let stem = ext.isEmpty ? proposed : (proposed as NSString).deletingPathExtension
            var suffix = next[key] ?? 2
            while true {
                let name = ext.isEmpty ? "\(stem) \(suffix)" : "\(stem) \(suffix).\(ext)"
                suffix += 1
                if occupied.insert(Self.key(name)).inserted {
                    next[key] = suffix
                    return name
                }
            }
        }
    }

    public static func deduplicatedName(_ proposed: String, existingNames: Set<String>) -> String {
        var allocator = NameAllocator(existingNames: existingNames)
        return allocator.reserve(proposed)
    }

    public static func summarize(
        items: [StagedItem],
        targetCapacityBytes: UInt64,
        mediaClass: OpticalMediaClass,
        isMultiSession: Bool
    ) -> StagingSummary {
        let payload = items.reduce(UInt64(0)) { $0.addingFileSize($1.recursiveSizeBytes) }
        let largestFile = items.map(\.recursiveMaxSingleFileBytes).max() ?? 0
        let fsMetadataOverhead: UInt64 = items.isEmpty ? 0 : max(2 * 1024 * 1024, payload / 200)
        let sessionOverhead: UInt64 = (items.isEmpty || !isMultiSession) ? 0 : mediaClass.typicalSessionOverheadBytes
        let overhead = fsMetadataOverhead + sessionOverhead
        return StagingSummary(
            itemCount: items.count,
            payloadBytes: payload,
            maxSingleFileBytes: largestFile,
            estimatedOverheadBytes: overhead,
            totalEstimatedBytes: payload.addingFileSize(overhead),
            targetCapacityBytes: targetCapacityBytes
        )
    }

    /// Sanitizes volume label for reliable ISO 9660 + Joliet cross-platform recognition.
    /// Enforces Joliet's 16 UTF-16 code-unit limit safely across Windows & macOS.
    public static func sanitizeVolumeName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return BurnConfiguration.defaultDateVolumeName() }
        let forbidden = CharacterSet(charactersIn: "/:\\*?\"<>|")
        let cleaned = trimmed.components(separatedBy: forbidden).joined(separator: "_")
        var result = ""
        var utf16Count = 0
        for ch in cleaned {
            let len = ch.utf16.count
            if utf16Count + len > 16 { break }
            result.append(ch)
            utf16Count += len
        }
        return result.isEmpty ? BurnConfiguration.defaultDateVolumeName() : result
    }

    /// Sanitizes volume label for UDF 2.01 (OSTA CS0 NFC, up to 127 encoded bytes for LVD/IUVD/FSD/VAT).
    public static func sanitizeUDFVolumeName(_ raw: String) -> String {
        let trimmed = UDFSpec.normalizeUDFName(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if trimmed.isEmpty { return BurnConfiguration.defaultDateVolumeName() }
        let forbidden = CharacterSet(charactersIn: "/:\\*?\"<>|")
        let cleaned = trimmed.components(separatedBy: forbidden).joined(separator: "_")
        let encoded = UDFSpec.encodeCS0(cleaned, maxBytes: 127)
        let decoded = UDFSpec.decodeCS0(encoded).trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? BurnConfiguration.defaultDateVolumeName() : decoded
    }

    /// Strict continuity check for ordinary writable track tables:
    /// target must be the unique trailing track, track numbers must be contiguous `1...target.trackNumber`
    /// with no duplicates, session numbers must be contiguous `1...target.sessionNumber`, and all preceding
    /// tracks must be `.closed`.
    private static func hasContiguousWritableTrackTable(tracks: [TrackInfo], target: TrackInfo) -> Bool {
        guard target == trailingTrack(in: tracks),
              target.trackNumber > 0, target.sessionNumber > 0,
              tracks.count == target.trackNumber,
              Set(tracks.map(\.trackNumber)) == Set(1...target.trackNumber),
              Set(tracks.map(\.sessionNumber)) == Set(1...target.sessionNumber),
              tracks.allSatisfy({ $0 == target || $0.lifecycleState == .closed }) else {
            return false
        }
        return true
    }

    /// Resolves the active UDF+VAT session geometry from live track metadata.
    /// Priority 1: latest open track WITH recorded data (`isOpen && NWA > startLBA`) at or after any closed track.
    /// Priority 2: latest closed session, optionally paired with a trailing empty open track (`NWA == startLBA`).
    public static func resolveActiveUDFSessionGeometry(from tracks: [TrackInfo]) -> UDFActiveSessionGeometry? {
        let closed = tracks.filter { $0.lifecycleState == .closed }
        let maxClosedOrder = closed.map { ($0.sessionNumber, $0.trackNumber) }.max(by: <)

        // Priority 1: open packet track that already contains recorded packets (e.g. Track 1 closed + Track 2 open).
        let recordedOpenTracks = tracks.filter { track in
            guard track.lifecycleState == .openRecorded else { return false }
            if let maxClosedOrder {
                return (track.sessionNumber, track.trackNumber) >= maxClosedOrder
            }
            return true
        }
        if let activeOpen = recordedOpenTracks.max(by: { ($0.sessionNumber, $0.trackNumber) < ($1.sessionNumber, $1.trackNumber) }),
           let nwa = activeOpen.nextWritableAddress,
           let trackNumber = UInt16(exactly: activeOpen.trackNumber) {
            guard hasContiguousWritableTrackTable(tracks: tracks, target: activeOpen) else {
                return nil
            }
            let lra: UInt64
            if let explicitLRA = activeOpen.lastRecordedAddress,
               explicitLRA >= activeOpen.startLBA,
               explicitLRA < nwa {
                lra = explicitLRA
            } else {
                lra = nwa - 1
            }
            return UDFActiveSessionGeometry(
                sessionStartLBA: activeOpen.startLBA,
                lastRecordedLBA: lra,
                nextWritableLBA: nwa,
                isOpenPacketTrack: true,
                activeTrackNumber: trackNumber
            )
        }

        // Priority 2: latest closed session (with optional fresh empty open track for next session append).
        guard let lastSession = closed.map(\.sessionNumber).max() else { return nil }
        let lastSessionTracks = closed.filter { $0.sessionNumber == lastSession }
        guard let sessionStart = lastSessionTracks.map(\.startLBA).min(),
              let lastClosed = closed.max(by: { ($0.sessionNumber, $0.trackNumber) < ($1.sessionNumber, $1.trackNumber) }),
              let lastClosedEnd = closed.compactMap(\.endOfTrackLBA).max(),
              let lastTrackNumber = UInt16(exactly: lastClosed.trackNumber) else {
            return nil
        }
        let lra: UInt64
        let (closedEnd, endOverflow) = lastClosed.startLBA.addingReportingOverflow(lastClosed.trackSizeBlocks)
        if !endOverflow,
           let explicitLRA = lastClosed.lastRecordedAddress,
           explicitLRA >= lastClosed.startLBA,
           explicitLRA < closedEnd,
           !(lastClosed.startLBA == 0 && explicitLRA == 0 && lastClosed.trackSizeBlocks > 1) {
            lra = explicitLRA
        } else {
            lra = endOverflow ? UInt64.max : (closedEnd > 0 ? closedEnd - 1 : 0)
        }
        let freshOpen = tracks
            .filter { $0.lifecycleState == .blankWritable }
            .max(by: { ($0.sessionNumber, $0.trackNumber) < ($1.sessionNumber, $1.trackNumber) })
        let nextLBA: UInt64?
        let activeTrackNo: UInt16
        if let freshOpen,
           let nwa = freshOpen.nextWritableAddress,
           freshOpen.startLBA == nwa,
           nwa > lastClosedEnd,
           freshOpen.sessionNumber == lastSession + 1,
           freshOpen.trackNumber == lastClosed.trackNumber + 1,
           hasContiguousWritableTrackTable(tracks: tracks, target: freshOpen),
           let trackNumber = UInt16(exactly: freshOpen.trackNumber) {
            nextLBA = nwa
            activeTrackNo = trackNumber
        } else {
            nextLBA = nil
            activeTrackNo = lastTrackNumber
        }
        return UDFActiveSessionGeometry(
            sessionStartLBA: sessionStart,
            lastRecordedLBA: lra,
            nextWritableLBA: nextLBA,
            isOpenPacketTrack: false,
            activeTrackNumber: activeTrackNo
        )
    }

    /// Computes `-C prevStart,nextWritable` offsets from `drutil trackinfo` parsed tracks.
    /// Requires a clearly identified last closed session AND a single active trailing unrecorded open track
    /// (`startLBA == nextWritableAddress`) immediately following the last closed session without session/track gaps.
    public static func computeMultiSessionOffsets(from tracks: [TrackInfo]) -> MultiSessionOffsets? {
        guard let closed = orderedClosedSessionsDescending(from: tracks).first?.first,
              let target = uniqueTrailingBlankTrack(in: tracks),
              target.sessionNumber == closed.sessionNumber + 1,
              hasContiguousWritableTrackTable(tracks: tracks, target: target) else { return nil }
        return resolveRevivalOffsets(from: tracks, expectedRecoveredStart: closed.startLBA,
                                     expectedTargetTrackNumber: target.trackNumber, expectedNextWritableLBA: target.startLBA)
    }

    static func previousSessionStartLBA(from tracks: [TrackInfo]) -> UInt64? {
        orderedClosedSessionsDescending(from: tracks).first?.first?.startLBA
    }

    public static func orderedClosedSessionsDescending(from tracks: [TrackInfo]) -> [[TrackInfo]] {
        let sessions = Dictionary(grouping: tracks.filter { $0.lifecycleState == .closed }, by: \.sessionNumber)
        return sessions.keys.sorted(by: >).compactMap { sessions[$0]?.sorted { $0.startLBA < $1.startLBA } }
    }

    static func trailingTrack(in tracks: [TrackInfo]) -> TrackInfo? {
        tracks.max { ($0.sessionNumber, $0.trackNumber) < ($1.sessionNumber, $1.trackNumber) }
    }

    static func uniqueTrailingBlankTrack(in tracks: [TrackInfo]) -> TrackInfo? {
        let blank = tracks.filter { $0.lifecycleState == .blankWritable }
        guard blank.count == 1, let target = blank.first, target == trailingTrack(in: tracks),
              tracks.filter({ $0.trackNumber == target.trackNumber }).count == 1 else { return nil }
        return target
    }

    public static func resolveRevivalOffsets(
        from tracks: [TrackInfo],
        expectedRecoveredStart: UInt64,
        expectedTargetTrackNumber: Int,
        expectedNextWritableLBA: UInt64
    ) -> MultiSessionOffsets? {
        guard let target = uniqueTrailingBlankTrack(in: tracks),
              target.trackNumber == expectedTargetTrackNumber,
              target.startLBA == expectedNextWritableLBA,
              let baseline = orderedClosedSessionsDescending(from: tracks).compactMap(\.first)
                .first(where: { $0.startLBA == expectedRecoveredStart }),
              target.sessionNumber > baseline.sessionNumber,
              tracks.filter({ $0 != target }).allSatisfy({ track in
                  guard let end = track.endOfTrackLBA else { return false }
                  return end < expectedNextWritableLBA
              }) else { return nil }
        return MultiSessionOffsets(previousSessionStartLBA: expectedRecoveredStart, nextWritableLBA: expectedNextWritableLBA)
    }

    public static func validateAppendableAfterClose(
        mediaType: String?, currentClosedSessionCount: Int, targetSessionNumber: Int,
        targetTrackNumber: Int, requiredPayloadBlocks: UInt64, freeBlocks: UInt64,
        allowSCSIProbedBDR: Bool
    ) -> String? {
        guard currentClosedSessionCount >= 0, targetSessionNumber > 0, targetTrackNumber > 0 else {
            return "无法确认目标区段或轨道编号。"
        }
        let overhead: UInt64
        switch mediaType?.uppercased() {
        case "DVD+R":
            guard targetSessionNumber < 153, currentClosedSessionCount < 152 else {
                return "DVD+R 的目标区段或已闭合区段数已达续写上限。"
            }
            overhead = 8192
        case "BD-R" where allowSCSIProbedBDR:
            overhead = 8192
        case "DVD-R", "DVD-RW":
            overhead = 16384
        case "CD-R":
            guard targetTrackNumber < 98 else { return "CD-R 的目标轨道已达续写上限。" }
            overhead = 15000
        default:
            return "无法证明此介质闭合区段后仍可续写。"
        }
        let (minimum, overflow) = requiredPayloadBlocks.addingReportingOverflow(overhead)
        return !overflow && freeBlocks >= minimum ? nil : "剩余空间不足以保留闭合区段后的续写空间。"
    }

    public static func resolveRevivalStrategy(
        media: MediaInfo, recovery: DiscRecoverySessionInfo, canWriteDrive: Bool,
        hasXorriso: Bool, requiredPayloadBlocks: UInt64 = 0,
        udfPartitionRange: Range<UInt64>? = nil, isoRecoveryWritable: Bool = false
    ) -> DiscRevivalStrategy {
        guard media.state == .present, media.isAppendable, canWriteDrive, !media.isRandomWritableMedia,
              media.mediaType != "DVD-RW" || !media.isOverwritable else {
            return .readOnlyOnly(reason: "当前光盘或光驱不支持续写。")
        }
        guard recovery.allSkippedHaveStrongEvidence, !recovery.searchExhausted else {
            return .readOnlyOnly(reason: "至少一个较新区段无法确认无可恢复数据。")
        }
        switch recovery.baseline.content {
        case let .udfVAT(_, _, _, _, revision, _, isVAT200, serialConsistent):
            guard media.formatAnalysis?.hasISO9660 != true else {
                return .readOnlyOnly(reason: "ISO + UDF Bridge 混合光盘在恢复态仅支持只读。")
            }
            guard recovery.filesystemKind == .udfVAT, revision == 0x0201, isVAT200, serialConsistent else {
                return .readOnlyOnly(reason: "历史 UDF 区段的版本、VAT 格式或描述符序列不支持续写。")
            }
        case let .iso9660(_, _, elToritoFree):
            guard media.formatAnalysis?.hasUDF != true else {
                return .readOnlyOnly(reason: "ISO + UDF Bridge 混合光盘在恢复态仅支持只读。")
            }
            guard recovery.filesystemKind == .iso9660, elToritoFree, isoRecoveryWritable, hasXorriso else {
                return .readOnlyOnly(reason: "ISO 区段需要完整可读的非引导、非混合目录树和 xorriso。")
            }
        }
        guard let target = trailingTrack(in: media.tracks),
              media.tracks.filter({ $0.trackNumber == target.trackNumber }).count == 1 else {
            return .readOnlyOnly(reason: "无法唯一确定末尾轨道。")
        }
        let useSCSI = target.lifecycleState == .damagedUnclosed || target.lifecycleState == .openRecorded
        if let reason = validateAppendableAfterClose(
            mediaType: media.mediaType,
            currentClosedSessionCount: useSCSI ? media.closedSessionCount : max(media.sessionCount, media.closedSessionCount),
            targetSessionNumber: target.sessionNumber, targetTrackNumber: target.trackNumber,
            requiredPayloadBlocks: requiredPayloadBlocks, freeBlocks: media.blocksFree, allowSCSIProbedBDR: useSCSI
        ) {
            return .readOnlyOnly(reason: reason)
        }

        switch target.lifecycleState {
        case .damagedUnclosed:
            guard target.sessionNumber > recovery.baseline.recoveredSessionNumber,
                  recovery.skippedSessions.contains(where: {
                      $0.sessionNumber == target.sessionNumber && $0.trackNumbers.contains(target.trackNumber)
                          && $0.evidence == .mmcDamagedTrack
                  }) else { break }
            return .sealDamagedTrackOnly(damagedTrackNumber: target.trackNumber)
        case .openRecorded:
            guard recovery.recoveredFromOpenPacketTrack, recovery.filesystemKind == .udfVAT,
                  target.sessionNumber == recovery.baseline.recoveredSessionNumber,
                  target.startLBA == recovery.baseline.recoveredSessionStartLBA,
                  let pin = recovery.baseline.content.pinnedVATLBA, pin < UInt64.max,
                  let next = target.nextWritableAddress, udfPartitionRange?.contains(next) == true,
                  recovery.skippedSessions.contains(where: {
                      $0.sessionNumber == target.sessionNumber && $0.trackNumbers == [target.trackNumber]
                          && $0.startLBA == pin + 1 && $0.endLBA == target.verifiedLastRecordedLBA
                          && $0.evidence == .emptyOrCorruptVerified
                  }) else { break }
            return .appendOpenPacketUDFVAT(targetTrackNumber: target.trackNumber, nextWritableLBA: next)
        case .blankWritable:
            guard resolveRevivalOffsets(from: media.tracks, expectedRecoveredStart: recovery.baseline.recoveredSessionStartLBA,
                                        expectedTargetTrackNumber: target.trackNumber,
                                        expectedNextWritableLBA: target.startLBA) != nil,
                  recovery.skippedSessions.allSatisfy({
                      $0.sessionNumber > recovery.baseline.recoveredSessionNumber && $0.evidence == .emptyOrCorruptVerified
                  }),
                  media.tracks.allSatisfy({
                      $0 == target || $0.sessionNumber < recovery.baseline.recoveredSessionNumber || $0.lifecycleState == .closed
                  }) else { break }
            if recovery.filesystemKind == .iso9660 {
                return .appendNewISOSession(targetTrackNumber: target.trackNumber, nextWritableLBA: target.startLBA)
            }
            if udfPartitionRange?.contains(target.startLBA) == true {
                return .appendNewUDFVATSession(targetTrackNumber: target.trackNumber, nextWritableLBA: target.startLBA)
            }
        case .closed, .unknown:
            break
        }
        return .readOnlyOnly(reason: "末尾轨道或区段证据不满足原地救活条件。")
    }

    /// Builds `xorriso -as mkisofs` arguments for creating a merged incremental session ISO
    /// that preserves all previous ISO 9660 / Joliet directory entries on Windows & macOS.
    public static func buildXorrisoAppendArguments(
        previousDeviceOrImagePath: String,
        offsets: MultiSessionOffsets,
        volumeName: String,
        stagedDirectoryPath: String,
        outputISOPath: String,
        preferJolietImport: Bool = true,
        listings: (previous: URL, merged: URL)? = nil,
        forceEmitEvenIfEmpty: Bool = false
    ) -> [String] {
        // User startup commands must not change the previous image or the
        // destination selected by this append operation.
        var args = ["-no_rc", "-abort_on", "FAILURE"]
        if preferJolietImport {
            args.append(contentsOf: ["-read_fs", "norock"])
        }
        args.append(contentsOf: [
            "-as", "mkisofs",
            "-C", offsets.msinfoParameter,
            "-M", previousDeviceOrImagePath,
            "-J",
            "-joliet-long",
            "-joliet-utf16",
            "-R",
            "-V", sanitizeVolumeName(volumeName),
            "-o", outputISOPath,
            "--",
            "-overwrite", "off"
        ])
        if let listings {
            args += ["-backslash_codes", "encode_results", "-logfile", "R", listings.previous.path, "-find", "/", "--"]
            args += ["-logfile", "R", listings.merged.path]
        }
        args += ["-map", stagedDirectoryPath, "/"]
        if listings != nil { args += ["-find", "/", "--"] }
        if forceEmitEvenIfEmpty { args += ["-changes_pending", "yes"] }
        return args
    }

    static func validateMergedListings(previous: URL, merged: URL) throws {
        let previousPaths = try readXorrisoPaths(at: previous)
        let mergedPaths = try readXorrisoPaths(at: merged)
        guard !previousPaths.isEmpty, previousPaths.isSubset(of: mergedPaths) else {
            throw BurnEngineError.burnFailed("合并目录缺少历史文件，追加已停止。")
        }

        var windowsPaths: [String: String] = [:]
        let locale = Locale(identifier: "en_US_POSIX")
        for path in previousPaths {
            windowsPaths[path.folding(options: .caseInsensitive, locale: locale)] = path
        }
        for path in mergedPaths.subtracting(previousPaths).sorted() {
            let folded = path.folding(options: .caseInsensitive, locale: locale)
            if let existing = windowsPaths.updateValue(path, forKey: folded) {
                throw BurnEngineError.burnFailed("Windows 文件名冲突：\(existing) 与 \(path)。请改名后重试。")
            }
        }
    }

    private static func readXorrisoPaths(at url: URL) throws -> Set<String> {
        let listing = try Data(contentsOf: url)
        return Set(listing.split(separator: 0x0A).compactMap { line in
            guard line.first == 0x27 || line.first == 0x22 else { return nil }
            var path: [UInt8] = []
            var index = line.startIndex
            while index < line.endIndex {
                let byte = line[index]
                if byte == 0x5C, index + 3 < line.endIndex,
                   let decoded = UInt8(String(decoding: line[(index + 1)...(index + 3)], as: UTF8.self), radix: 8) {
                    path.append(decoded)
                    index += 4
                } else {
                    path.append(byte)
                    index += 1
                }
            }
            return String(decoding: path, as: UTF8.self)
        })
    }
}

/// Pure helpers governing two-phase hardware refresh disc identity & Live UDF volume label synchronization.
public enum DiscBrowserIdentity {
    /// Stable physical disc key immune to Phase 1 -> Phase 2 probe or mount-path jitter (`latestSessionStartLBA` / `volumePath`).
    public static func discKey(driveID: String, media: MediaInfo) -> String? {
        guard media.state == .present, !media.isBlank else { return nil }
        return "\(driveID)|\(media.registryEntryID ?? 0)|\(media.sessionCount)|\(media.trackCount)|\(media.blocksUsed)"
    }

    public static func browseEpochKey(driveID: String, media: MediaInfo) -> String? {
        guard let key = discKey(driveID: driveID, media: media) else { return nil }
        let end = media.activeReadLastRecordedLBA.map(String.init) ?? "-"
        switch media.resolvedReadSource {
        case .unavailable: return "\(key)|unavailable"
        case .mountedVolume: return "\(key)|mounted"
        case let .iso9660(start, _):
            if case let .iso9660(hash, _, _) = media.recoveryInfo?.baseline.content {
                return "\(key)|iso|\(start)|\(end)|\(hash)"
            }
            return "\(key)|iso|\(start)|\(end)"
        case let .udf(start, _, pin, icbHash, payloadHash):
            let source = media.recoveryInfo == nil ? "current" : "recovered"
            return "\(key)|udf|\(source)|\(start)|\(end)|\(pin.map(String.init) ?? "-")|\(icbHash ?? "-")|\(payloadHash ?? "-")"
        }
    }

    /// Decides whether browser directory state & pending UDF deletes should reset across a snapshot refresh.
    /// Freezes state for the same physical disc while a deep rescan (`deepProbeCompleted == false`) is still in flight,
    /// then preserves state if the confirmed final browse epoch matches or resets if the baseline/VAT changed.
    public static func shouldResetBrowserState(
        previousDiscKey: String?,
        newDiscKey: String?,
        previousEpochKey: String?,
        newEpochKey: String?,
        deepProbeCompleted: Bool
    ) -> Bool {
        if newDiscKey != previousDiscKey {
            return true
        }
        guard deepProbeCompleted else {
            return false
        }
        return newEpochKey != previousEpochKey
    }

    /// Returns the existing Live UDF volume label that should be synced into UI state, or `nil` if already synced
    /// for this disc or manually edited by the user.
    public static func volumeNameToSync(
        currentKey: String?,
        lastSyncedKey: String?,
        userEditedKey: String?,
        media: MediaInfo
    ) -> String? {
        guard let currentKey,
              media.supportsLiveUDFAppend,
              lastSyncedKey != currentKey,
              userEditedKey != currentKey,
              let label = media.bestDisplayVolumeName,
              !label.isEmpty else {
            return nil
        }
        return label
    }
}

/// Deterministic per-drive Phase-2 probe queue tracker preventing in-flight stale probes from swallowing
/// a subsequent `bypassCache` force-rescan or overwriting newer media state.
public struct PerDriveProbeTracker: Sendable {
    public struct LaunchTicket: Sendable, Equatable {
        public let driveID: String
        public let generation: UInt64
        public let bypassCache: Bool
    }

    private var inFlightGeneration: [String: UInt64] = [:]
    // Never recycle a ticket when a drive reconnects or the queue is reset.
    private var nextGeneration: UInt64 = 0
    private var pendingBypassCache: Set<String> = []

    public init() {}

    public func isInFlight(driveID: String) -> Bool {
        inFlightGeneration[driveID] != nil
    }

    public mutating func requestProbe(driveID: String, bypassCache: Bool) -> LaunchTicket? {
        if inFlightGeneration[driveID] != nil {
            if bypassCache { pendingBypassCache.insert(driveID) }
            return nil
        }
        nextGeneration &+= 1
        inFlightGeneration[driveID] = nextGeneration
        return LaunchTicket(driveID: driveID, generation: nextGeneration, bypassCache: bypassCache)
    }

    public mutating func completeProbe(_ ticket: LaunchTicket) -> (shouldApplyResult: Bool, needsFollowUpBypassRescan: Bool) {
        guard inFlightGeneration[ticket.driveID] == ticket.generation else { return (false, false) }
        inFlightGeneration.removeValue(forKey: ticket.driveID)
        let needsFollowUp = pendingBypassCache.remove(ticket.driveID) != nil
        return (!needsFollowUp, needsFollowUp)
    }

    public mutating func invalidate(driveID: String) {
        inFlightGeneration.removeValue(forKey: driveID)
        pendingBypassCache.remove(driveID)
    }

    public mutating func reset() {
        inFlightGeneration.removeAll()
        pendingBypassCache.removeAll()
    }
}

public struct DiscRecoveryPolicy: Sendable, Equatable {
    public let canBrowseFiles: Bool
    public let canStageItems: Bool
    public let canAppendNormally: Bool
    public let canReviveInPlace: Bool
    public let requiresIndependentSeal: Bool
    public let canEraseDisc: Bool

    public init(media: MediaInfo, canWriteDrive: Bool = true) {
        canBrowseFiles = media.canBrowseFiles
        canAppendNormally = media.state == .present && canWriteDrive && media.deepProbeCompleted
            && (media.formatAnalysis?.hasUDFVAT != true || media.supportsLiveUDFAppend)
            && !media.latestSessionReadFailed && media.recoveryInfo == nil
            && media.isAppendable && !media.isBlank && !media.isRandomWritableMedia
        let strategy = media.recoveryInfo?.strategy
        canReviveInPlace = canBrowseFiles && canWriteDrive && media.deepProbeCompleted && media.latestSessionReadFailed
            && media.registryEntryID.map({ $0 != 0 }) == true && media.isAppendable && media.recoveryInfo?.allSkippedHaveStrongEvidence == true
            && strategy?.canReviveInPlace == true
        if case .sealDamagedTrackOnly = strategy {
            requiresIndependentSeal = canReviveInPlace
        } else {
            requiresIndependentSeal = false
        }
        canEraseDisc = media.state == .present && canWriteDrive && media.isErasable
            && (media.isBlank || media.deepProbeCompleted)
            && !media.latestSessionReadFailed && media.recoveryInfo == nil
        canStageItems = canAppendNormally || canReviveInPlace || (media.state == .present && media.isBlank && canWriteDrive)
    }

    public init(drive: DriveInfo) {
        self.init(media: drive.media, canWriteDrive: drive.capabilities.canWrite(mediaType: drive.media.mediaType,
                                                                                mediaClass: drive.media.mediaClass))
    }
}
