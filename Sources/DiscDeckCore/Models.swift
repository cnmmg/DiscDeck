import Foundation

public struct OpticalSnapshot: Codable, Sendable, Equatable {
    public var scannedAt: Date
    public var usbDevices: [USBDeviceSummary]
    public var drives: [DriveInfo]
    public var standaloneMedia: [MountedMediaSummary]
    public var toolchain: ToolchainStatus
    public var warnings: [String]

    public init(
        scannedAt: Date = Date(),
        usbDevices: [USBDeviceSummary] = [],
        drives: [DriveInfo] = [],
        standaloneMedia: [MountedMediaSummary] = [],
        toolchain: ToolchainStatus = ToolchainStatus(),
        warnings: [String] = []
    ) {
        self.scannedAt = scannedAt
        self.usbDevices = usbDevices
        self.drives = drives
        self.standaloneMedia = standaloneMedia
        self.toolchain = toolchain
        self.warnings = warnings
    }
}

public struct USBDeviceSummary: Codable, Identifiable, Sendable, Equatable {
    public let id: UInt64
    public let name: String
    public let vendorProductID: String?
    public var hasMassStorageInterface: Bool
    public var hasOpticalSubClass: Bool
    public var hasOpticalStorage: Bool
    public var hasGenericStorage: Bool

    public init(
        id: UInt64,
        name: String,
        vendorProductID: String? = nil,
        hasMassStorageInterface: Bool = false,
        hasOpticalSubClass: Bool = false,
        hasOpticalStorage: Bool = false,
        hasGenericStorage: Bool = false
    ) {
        self.id = id
        self.name = name
        self.vendorProductID = vendorProductID
        self.hasMassStorageInterface = hasMassStorageInterface
        self.hasOpticalSubClass = hasOpticalSubClass
        self.hasOpticalStorage = hasOpticalStorage
        self.hasGenericStorage = hasGenericStorage
    }

    public var modeLabel: String {
        switch (hasOpticalStorage, hasGenericStorage, hasMassStorageInterface) {
        case (true, true, _): return L10n.tr("usb_mode.combo")
        case (true, false, _): return L10n.tr("usb_mode.optical")
        case (false, true, _): return L10n.tr("usb_mode.generic")
        case (false, false, true): return L10n.tr("usb_mode.mass_storage_pending")
        case (false, false, false): return L10n.tr("usb_mode.peripheral")
        }
    }
}

public struct DriveCapabilities: Codable, Sendable, Equatable {
    public var canWrite: Bool
    public var writesCD: Bool
    public var writesCDR: Bool
    public var writesCDRW: Bool
    public var writesDVD: Bool
    public var writesDVDR: Bool
    public var writesDVDRW: Bool
    public var writesDVDPlusR: Bool
    public var writesDVDPlusRW: Bool
    public var writesDVDRAM: Bool
    public var writesBD: Bool
    public var writesBDR: Bool
    public var writesBDRE: Bool
    public var canOpenTray: Bool
    public var canCloseTray: Bool
    public var canEject: Bool
    public var canTestWriteCD: Bool
    public var canTestWriteDVD: Bool
    public var writeBufferBytes: UInt64?
    public var supportedBurnSpeeds: [Double]

    public init(
        canWrite: Bool = false,
        writesCD: Bool = false,
        writesCDR: Bool = false,
        writesCDRW: Bool = false,
        writesDVD: Bool = false,
        writesDVDR: Bool = false,
        writesDVDRW: Bool = false,
        writesDVDPlusR: Bool = false,
        writesDVDPlusRW: Bool = false,
        writesDVDRAM: Bool = false,
        writesBD: Bool = false,
        writesBDR: Bool = false,
        writesBDRE: Bool = false,
        canOpenTray: Bool = false,
        canCloseTray: Bool = false,
        canEject: Bool = true,
        canTestWriteCD: Bool = false,
        canTestWriteDVD: Bool = false,
        writeBufferBytes: UInt64? = nil,
        supportedBurnSpeeds: [Double] = []
    ) {
        self.canWrite = canWrite
        self.writesCD = writesCD
        self.writesCDR = writesCDR
        self.writesCDRW = writesCDRW
        self.writesDVD = writesDVD
        self.writesDVDR = writesDVDR
        self.writesDVDRW = writesDVDRW
        self.writesDVDPlusR = writesDVDPlusR
        self.writesDVDPlusRW = writesDVDPlusRW
        self.writesDVDRAM = writesDVDRAM
        self.writesBD = writesBD
        self.writesBDR = writesBDR
        self.writesBDRE = writesBDRE
        self.canOpenTray = canOpenTray
        self.canCloseTray = canCloseTray
        self.canEject = canEject
        self.canTestWriteCD = canTestWriteCD
        self.canTestWriteDVD = canTestWriteDVD
        self.writeBufferBytes = writeBufferBytes
        self.supportedBurnSpeeds = supportedBurnSpeeds
    }

    public var supportedMediaTags: [String] {
        var tags: [String] = []
        if writesCDR { tags.append("CD-R") }
        if writesCDRW { tags.append("CD-RW") }
        if writesDVDR { tags.append("DVD-R") }
        if writesDVDRW { tags.append("DVD-RW") }
        if writesDVDPlusR { tags.append("DVD+R") }
        if writesDVDPlusRW { tags.append("DVD+RW") }
        if writesDVDRAM { tags.append("DVD-RAM") }
        if writesBDR { tags.append("BD-R") }
        if writesBDRE { tags.append("BD-RE") }
        return tags
    }

    /// Checks whether this drive can actually write the specific inserted media type
    /// (prevents combo drives such as BD-ROM / DVD-RW from treating a blank BD-R as writable).
    public func canWrite(mediaType: String?, mediaClass: OpticalMediaClass) -> Bool {
        guard canWrite else { return false }
        let hasSpecificCaps = writesCD || writesCDR || writesCDRW
            || writesDVD || writesDVDR || writesDVDRW || writesDVDPlusR || writesDVDPlusRW || writesDVDRAM
            || writesBD || writesBDR || writesBDRE
        guard hasSpecificCaps else { return true }

        if let raw = mediaType?.uppercased() {
            if raw.contains("ROM") { return false }
            if raw == "CD-R" { return writesCDR || writesCD }
            if raw == "CD-RW" { return writesCDRW || writesCD }
            if raw.hasPrefix("DVD-R") && !raw.hasPrefix("DVD-RW") && !raw.hasPrefix("DVD-RAM") {
                return writesDVDR || writesDVD
            }
            if raw.hasPrefix("DVD-RW") { return writesDVDRW || writesDVD }
            if raw.hasPrefix("DVD+R") && !raw.hasPrefix("DVD+RW") { return writesDVDPlusR || writesDVD }
            if raw.hasPrefix("DVD+RW") { return writesDVDPlusRW || writesDVD }
            if raw.contains("DVD-RAM") { return writesDVDRAM }
            if raw.hasPrefix("BD-R") && !raw.hasPrefix("BD-RE") { return writesBDR || writesBD }
            if raw.hasPrefix("BD-RE") { return writesBDRE || writesBD }
        }
        switch mediaClass {
        case .cd: return writesCD || writesCDR || writesCDRW
        case .dvd: return writesDVD || writesDVDR || writesDVDRW || writesDVDPlusR || writesDVDPlusRW || writesDVDRAM
        case .bluRay: return writesBD || writesBDR || writesBDRE
        case .unknown: return true
        }
    }
}

public enum MediaPresenceState: String, Codable, Sendable, Equatable {
    case none
    case inTransition
    case present
    case unknown
}

public enum OpticalMediaClass: String, Codable, Sendable, Equatable {
    case cd = "CD"
    case dvd = "DVD"
    case bluRay = "Blu-ray"
    case unknown = "未知"

    public var localizedName: String {
        self == .unknown ? L10n.tr("common.unknown") : rawValue
    }

    public var typicalSessionOverheadBytes: UInt64 {
        switch self {
        case .cd: return 14 * 1024 * 1024
        case .dvd: return 16 * 1024 * 1024
        case .bluRay: return 8 * 1024 * 1024
        case .unknown: return 16 * 1024 * 1024
        }
    }

    /// Standard 1x data rate in KB/s matching Apple DiscRecording constants.
    public var oneXSpeedKBps: Double {
        switch self {
        case .cd: return 176.4
        case .dvd: return 1385.0
        case .bluRay: return 4496.0
        case .unknown: return 1385.0
        }
    }
}

public struct BurnSpeedOption: Identifiable, Sendable, Equatable, Hashable {
    public let speedKBps: Double
    public let multiplier: Double

    public var id: Double { speedKBps }

    public var label: String {
        guard speedKBps.isFinite, speedKBps > 0, speedKBps <= Double(UInt32.max) else {
            return L10n.tr("common.unknown_speed")
        }
        let rounded = (multiplier * 10).rounded() / 10
        let multText: String
        if abs(rounded - rounded.rounded()) < 0.05 {
            multText = "\(Int(rounded.rounded()))x"
        } else {
            multText = String(format: "%.1fx", rounded)
        }
        let mbps = speedKBps / 1000.0
        return L10n.fmt("common.speed_label_format", multText, mbps)
    }

    public init(speedKBps: Double, mediaClass: OpticalMediaClass) {
        self.speedKBps = speedKBps
        self.multiplier = max(speedKBps / mediaClass.oneXSpeedKBps, 0.1)
    }
}

public enum TrackLifecycleState: String, Codable, Sendable, Equatable {
    case damagedUnclosed, blankWritable, openRecorded, closed, unknown
}

public struct TrackInfo: Codable, Identifiable, Sendable, Equatable {
    public var id: String { "\(sessionNumber)-\(trackNumber)" }
    public let sessionNumber: Int
    public let trackNumber: Int
    public let startLBA: UInt64
    public let trackSizeBlocks: UInt64
    public let nextWritableAddress: UInt64?
    public let lastRecordedAddress: UInt64?
    public let isOpen: Bool
    public let isDamaged: Bool
    public let isBlankTrack: Bool
    public let damageKnown: Bool
    public let blankKnown: Bool

    public var lifecycleState: TrackLifecycleState {
        guard damageKnown else { return .unknown }
        if isDamaged { return .damagedUnclosed }
        if !isOpen, trackSizeBlocks > 0 { return .closed }
        guard isOpen, blankKnown, let nextWritableAddress else { return .unknown }
        if isBlankTrack, nextWritableAddress == startLBA { return .blankWritable }
        if !isBlankTrack, nextWritableAddress > startLBA { return .openRecorded }
        return .unknown
    }

    var endOfTrackLBA: UInt64? {
        guard trackSizeBlocks > 0 else { return nil }
        let (end, overflow) = startLBA.addingReportingOverflow(trackSizeBlocks - 1)
        return overflow ? nil : end
    }

    var verifiedLastRecordedLBA: UInt64? {
        guard let lastRecordedAddress, lastRecordedAddress >= startLBA,
              let endOfTrackLBA, lastRecordedAddress <= endOfTrackLBA,
              !isOpen || lastRecordedAddress < (nextWritableAddress ?? startLBA),
              !(startLBA == 0 && lastRecordedAddress == 0 && trackSizeBlocks > 1) else { return nil }
        return lastRecordedAddress
    }

    /// Recorded end LBA for bounded raw reads: prefers an explicit MMC `LRA_V=1` address when present,
    /// and ONLY when `lastRecordedAddress == nil` (explicit `(not valid)` / `LRA_V=0`) on a closed track
    /// confirmed as non-blank (`damageKnown && !isDamaged && blankKnown && !isBlankTrack`, matching MMC-6 §6.27
    /// closed DVD+R/DVD-R tracks), falls back to `endOfTrackLBA`. An explicit but suspicious `lastRecordedAddress`
    /// (such as `0 (valid)` on a multi-sector track starting at 0) is NEVER silently expanded to `endOfTrackLBA`.
    var closedRecordedEndLBA: UInt64? {
        if let verified = verifiedLastRecordedLBA { return verified }
        guard lastRecordedAddress == nil, lifecycleState == .closed, blankKnown, !isBlankTrack else { return nil }
        return endOfTrackLBA
    }

    public init(
        sessionNumber: Int,
        trackNumber: Int,
        startLBA: UInt64,
        trackSizeBlocks: UInt64,
        nextWritableAddress: UInt64? = nil,
        lastRecordedAddress: UInt64? = nil,
        isOpen: Bool = false,
        isDamaged: Bool = false,
        isBlankTrack: Bool = false,
        damageKnown: Bool = false,
        blankKnown: Bool = false
    ) {
        self.sessionNumber = sessionNumber
        self.trackNumber = trackNumber
        self.startLBA = startLBA
        self.trackSizeBlocks = trackSizeBlocks
        self.nextWritableAddress = nextWritableAddress
        self.lastRecordedAddress = lastRecordedAddress
        self.isOpen = isOpen
        self.isDamaged = isDamaged
        self.isBlankTrack = isBlankTrack
        self.damageKnown = damageKnown
        self.blankKnown = blankKnown
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            sessionNumber: try values.decode(Int.self, forKey: .sessionNumber),
            trackNumber: try values.decode(Int.self, forKey: .trackNumber),
            startLBA: try values.decode(UInt64.self, forKey: .startLBA),
            trackSizeBlocks: try values.decode(UInt64.self, forKey: .trackSizeBlocks),
            nextWritableAddress: try values.decodeIfPresent(UInt64.self, forKey: .nextWritableAddress),
            lastRecordedAddress: try values.decodeIfPresent(UInt64.self, forKey: .lastRecordedAddress),
            isOpen: try values.decode(Bool.self, forKey: .isOpen),
            isDamaged: try values.decodeIfPresent(Bool.self, forKey: .isDamaged) ?? false,
            isBlankTrack: try values.decodeIfPresent(Bool.self, forKey: .isBlankTrack) ?? false,
            damageKnown: try values.decodeIfPresent(Bool.self, forKey: .damageKnown) ?? false,
            blankKnown: try values.decodeIfPresent(Bool.self, forKey: .blankKnown) ?? false
        )
    }
}

public enum DiscSessionFailureEvidence: String, Codable, Sendable, Equatable {
    case emptyOrCorruptVerified, mmcDamagedTrack, inconclusiveMissing, readIOError, unsupportedStructure

    public var isStrongPositiveEvidence: Bool {
        self == .emptyOrCorruptVerified || self == .mmcDamagedTrack
    }
}

public struct SkippedSessionAssessment: Codable, Sendable, Equatable {
    public var sessionNumber: Int
    public var trackNumbers: [Int]
    public var startLBA: UInt64
    public var endLBA: UInt64
    public var evidence: DiscSessionFailureEvidence
    public var detail: String

    public init(
        sessionNumber: Int, trackNumbers: [Int], startLBA: UInt64, endLBA: UInt64,
        evidence: DiscSessionFailureEvidence, detail: String
    ) {
        self.sessionNumber = sessionNumber
        self.trackNumbers = trackNumbers
        self.startLBA = startLBA
        self.endLBA = endLBA
        self.evidence = evidence
        self.detail = detail
    }
}

public enum DiscRecoveryFilesystemKind: String, Codable, Sendable, Equatable {
    case udfVAT, iso9660
}

public enum DiscRecoveryBaselineContent: Codable, Sendable, Equatable {
    case udfVAT(
        pinnedVATLBA: UInt64, vatICBPBN: UInt32, vatICBSectorSHA256: String, vatPayloadSHA256: String,
        udfRevision: UInt16, tagSerialNumber: UInt16, vatIsUDF200: Bool, vdsTagSerialConsistent: Bool
    )
    case iso9660(pvdSectorSHA256: String, hasJoliet: Bool, isElToritoFree: Bool)

    public var pinnedVATLBA: UInt64? {
        if case let .udfVAT(lba, _, _, _, _, _, _, _) = self { return lba }
        return nil
    }
}

public struct DiscRecoveryBaselineFingerprint: Codable, Sendable, Equatable {
    public var recoveredSessionNumber: Int
    public var recoveredSessionStartLBA: UInt64
    public var recoveredLastRecordedLBA: UInt64?
    public var content: DiscRecoveryBaselineContent

    public init(
        recoveredSessionNumber: Int, recoveredSessionStartLBA: UInt64,
        recoveredLastRecordedLBA: UInt64?, content: DiscRecoveryBaselineContent
    ) {
        self.recoveredSessionNumber = recoveredSessionNumber
        self.recoveredSessionStartLBA = recoveredSessionStartLBA
        self.recoveredLastRecordedLBA = recoveredLastRecordedLBA
        self.content = content
    }
}

public enum DiscRevivalStrategy: Codable, Sendable, Equatable {
    case appendNewUDFVATSession(targetTrackNumber: Int, nextWritableLBA: UInt64)
    case appendNewISOSession(targetTrackNumber: Int, nextWritableLBA: UInt64)
    case appendOpenPacketUDFVAT(targetTrackNumber: Int, nextWritableLBA: UInt64)
    case sealDamagedTrackOnly(damagedTrackNumber: Int)
    case readOnlyOnly(reason: String)

    public var canReviveInPlace: Bool {
        if case .readOnlyOnly = self { return false }
        return true
    }
}

public struct DiscRecoverySessionInfo: Codable, Sendable, Equatable {
    public var filesystemKind: DiscRecoveryFilesystemKind
    public var skippedSessions: [SkippedSessionAssessment]
    public var baseline: DiscRecoveryBaselineFingerprint
    public var recoveredVolumeName: String?
    public var recoveredEntryCount: Int
    public var recoveredFromOpenPacketTrack: Bool
    public var strategy: DiscRevivalStrategy
    public var searchExhausted: Bool
    public var failureSummary: String

    public var allSkippedHaveStrongEvidence: Bool {
        !skippedSessions.isEmpty && skippedSessions.allSatisfy { $0.evidence.isStrongPositiveEvidence }
    }

    public init(
        filesystemKind: DiscRecoveryFilesystemKind, skippedSessions: [SkippedSessionAssessment],
        baseline: DiscRecoveryBaselineFingerprint, recoveredVolumeName: String?, recoveredEntryCount: Int,
        recoveredFromOpenPacketTrack: Bool, strategy: DiscRevivalStrategy, searchExhausted: Bool, failureSummary: String
    ) {
        self.filesystemKind = filesystemKind
        self.skippedSessions = skippedSessions
        self.baseline = baseline
        self.recoveredVolumeName = recoveredVolumeName
        self.recoveredEntryCount = recoveredEntryCount
        self.recoveredFromOpenPacketTrack = recoveredFromOpenPacketTrack
        self.strategy = strategy
        self.searchExhausted = searchExhausted
        self.failureSummary = failureSummary
    }
}

public struct DiscRevivalRequest: Sendable {
    let attempt = DiscRevivalAttempt()
    public let driveID: String
    public let expectedMediaRegistryID: UInt64
    public let expectedSessionCount: Int
    public let expectedTrackCount: Int
    public let expectedBlocksUsed: UInt64
    public let recoveryInfo: DiscRecoverySessionInfo
    public let stagedItems: [StagedItem]
    public let udfDeletePaths: [String]
    public let volumeNameOverride: String?
    public let config: BurnConfiguration

    public init(
        driveID: String, expectedMediaRegistryID: UInt64, expectedSessionCount: Int,
        expectedTrackCount: Int, expectedBlocksUsed: UInt64, recoveryInfo: DiscRecoverySessionInfo,
        stagedItems: [StagedItem] = [], udfDeletePaths: [String] = [],
        volumeNameOverride: String? = nil, config: BurnConfiguration
    ) {
        self.driveID = driveID
        self.expectedMediaRegistryID = expectedMediaRegistryID
        self.expectedSessionCount = expectedSessionCount
        self.expectedTrackCount = expectedTrackCount
        self.expectedBlocksUsed = expectedBlocksUsed
        self.recoveryInfo = recoveryInfo
        self.stagedItems = stagedItems
        self.udfDeletePaths = udfDeletePaths
        self.volumeNameOverride = volumeNameOverride
        self.config = config
    }
}

final class DiscRevivalAttempt: @unchecked Sendable {
    private let lock = NSLock()
    private var invalidated = false

    var canStart: Bool { lock.withLock { !invalidated } }
    func invalidate() { lock.withLock { invalidated = true } }
}

public enum DiscRevivalCompletedStep: String, Sendable, Equatable {
    case none, damagedTrackSealed, mutatedMediaUncertainState, sessionWritten, sessionWrittenAndVerified
}

public struct DiscRevivalOutcome: Sendable, Equatable {
    public let completedStep: DiscRevivalCompletedStep
    public let shouldConsumeStagedItems: Bool
    public let mustForceRescan: Bool
    public let remountAttempted: Bool
    public let remountSucceeded: Bool
    public let ejectSucceeded: Bool?
    public let verifiedTargetLBA: UInt64?
    public let warningMessage: String?
    public let technicalDetail: String?

    public init(
        completedStep: DiscRevivalCompletedStep,
        shouldConsumeStagedItems: Bool,
        mustForceRescan: Bool,
        remountAttempted: Bool,
        remountSucceeded: Bool,
        ejectSucceeded: Bool?,
        verifiedTargetLBA: UInt64?,
        warningMessage: String?,
        technicalDetail: String?
    ) {
        self.completedStep = completedStep
        self.shouldConsumeStagedItems = shouldConsumeStagedItems
        self.mustForceRescan = mustForceRescan
        self.remountAttempted = remountAttempted
        self.remountSucceeded = remountSucceeded
        self.ejectSucceeded = ejectSucceeded
        self.verifiedTargetLBA = verifiedTargetLBA
        self.warningMessage = warningMessage
        self.technicalDetail = technicalDetail
    }
}

public enum DiscReadSource: Sendable, Equatable {
    case unavailable
    case mountedVolume(path: String)
    case iso9660(sessionStartLBA: UInt64, lastRecordedLBA: UInt64?)
    case udf(
        sessionStartLBA: UInt64, lastRecordedLBA: UInt64?, pinnedVATLBA: UInt64?,
        vatICBSectorSHA256: String?, vatPayloadSHA256: String?
    )
}

public struct UDFPhysicalExtentRun: Codable, Sendable, Equatable {
    public let startLBA: UInt32
    public let sectorCount: UInt16

    public init(startLBA: UInt32, sectorCount: UInt16) {
        self.startLBA = startLBA
        self.sectorCount = sectorCount
    }
}

public struct OpticalFormatAnalysis: Codable, Sendable, Equatable {
    public var hasISO9660: Bool
    public var hasJoliet: Bool
    public var hasRockRidge: Bool
    public var hasUDF: Bool
    public var udfVersion: String?
    public var hasUDFVAT: Bool
    public var hasUDFSparable: Bool
    public var hasUDFMetadataPartition: Bool
    public var hasHFSPlus: Bool
    public var volumeLabel: String?
    public var jolietLabel: String?
    public var udfLabel: String?
    public var isoVolumeBlocks: UInt64?
    public var inspectedBytes: UInt64
    public var inspectionError: String?

    public init(
        hasISO9660: Bool = false,
        hasJoliet: Bool = false,
        hasRockRidge: Bool = false,
        hasUDF: Bool = false,
        udfVersion: String? = nil,
        hasUDFVAT: Bool = false,
        hasUDFSparable: Bool = false,
        hasUDFMetadataPartition: Bool = false,
        hasHFSPlus: Bool = false,
        volumeLabel: String? = nil,
        jolietLabel: String? = nil,
        udfLabel: String? = nil,
        isoVolumeBlocks: UInt64? = nil,
        inspectedBytes: UInt64 = 0,
        inspectionError: String? = nil
    ) {
        self.hasISO9660 = hasISO9660
        self.hasJoliet = hasJoliet
        self.hasRockRidge = hasRockRidge
        self.hasUDF = hasUDF
        self.udfVersion = udfVersion
        self.hasUDFVAT = hasUDFVAT
        self.hasUDFSparable = hasUDFSparable
        self.hasUDFMetadataPartition = hasUDFMetadataPartition
        self.hasHFSPlus = hasHFSPlus
        self.volumeLabel = volumeLabel
        self.jolietLabel = jolietLabel
        self.udfLabel = udfLabel
        self.isoVolumeBlocks = isoVolumeBlocks
        self.inspectedBytes = inspectedBytes
        self.inspectionError = inspectionError
    }

    public var bestVolumeLabel: String? {
        for candidate in [udfLabel, jolietLabel, volumeLabel] {
            if let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    public var detectedFormatTags: [String] {
        var tags: [String] = []
        if hasISO9660 { tags.append("ISO 9660") }
        if hasJoliet { tags.append("Joliet") }
        if hasRockRidge { tags.append("Rock Ridge") }
        if hasUDF {
            if let v = udfVersion {
                tags.append("UDF \(v)")
            } else {
                tags.append("UDF")
            }
        }
        if hasUDFVAT { tags.append("UDF VAT") }
        if hasUDFSparable { tags.append("UDF Sparable") }
        if hasHFSPlus { tags.append("HFS+") }
        return tags
    }

    public var windowsReadable: Bool {
        hasISO9660 || hasJoliet || hasUDF
    }

    public var macReadable: Bool {
        hasISO9660 || hasJoliet || hasUDF || hasHFSPlus
    }
}

public struct DiscFileEntry: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let relativePath: String
    public let isDirectory: Bool
    public let sizeBytes: UInt64
    public let modifiedAt: Date?
    public let extentLBA: UInt64?
    public let mountedFileID: UInt64?

    public init(
        id: String? = nil,
        name: String,
        relativePath: String,
        isDirectory: Bool,
        sizeBytes: UInt64,
        modifiedAt: Date? = nil,
        extentLBA: UInt64? = nil,
        mountedFileID: UInt64? = nil
    ) {
        self.mountedFileID = mountedFileID
        self.id = id ?? relativePath
        self.name = name
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.extentLBA = extentLBA
    }
}

/// Single source of truth for drive & media state used across UI routing, menus, and engine guards.
public enum DiscState: String, Codable, Sendable, Equatable {
    case noDrive
    case unrecognizedUSBDrive
    case noDisc
    case loading
    case unreadable
    case readOnlyDrive
    case blankWritable
    case windowsUDFVAT
    case writableUDF
    case appendable
    case erasableClosed
    case readOnly

    public var statusLabel: String {
        switch self {
        case .noDrive: return L10n.tr("disc_state.no_drive")
        case .unrecognizedUSBDrive: return L10n.tr("disc_state.unrecognized_usb")
        case .noDisc: return L10n.tr("disc_state.no_disc")
        case .loading: return L10n.tr("disc_state.loading")
        case .unreadable: return L10n.tr("disc_state.unreadable")
        case .readOnlyDrive: return L10n.tr("disc_state.readonly_drive")
        case .blankWritable: return L10n.tr("disc_state.blank_writable")
        case .windowsUDFVAT: return L10n.tr("disc_state.readonly")
        case .writableUDF: return L10n.tr("disc_state.writable_udf")
        case .appendable: return L10n.tr("disc_state.appendable")
        case .erasableClosed: return L10n.tr("disc_state.erasable_closed")
        case .readOnly: return L10n.tr("disc_state.readonly")
        }
    }

    public var acceptsStagedFiles: Bool {
        self == .blankWritable || self == .appendable
    }

    public var allowsImageBurn: Bool {
        self == .blankWritable
    }

    public var showsDiscContentsView: Bool {
        switch self {
        case .windowsUDFVAT, .writableUDF, .erasableClosed, .readOnly:
            return true
        default:
            return false
        }
    }
}

public enum DiagnosisSeverity: String, Codable, Sendable, Equatable {
    case ready
    case info
    case warning
    case error
}

public enum RecommendedAction: String, Codable, Sendable, Equatable, Identifiable {
    case burnNewCrossPlatform
    case appendSession
    case burnISOImage
    case exportISOBackup
    case openInFinder
    case eraseDisc
    case installXorriso
    case ejectDisc

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .burnNewCrossPlatform: return L10n.tr("action.burn_data")
        case .appendSession: return L10n.tr("action.append")
        case .burnISOImage: return L10n.tr("action.burn_image")
        case .exportISOBackup: return L10n.tr("action.backup_iso")
        case .openInFinder: return L10n.tr("common.open_in_finder")
        case .eraseDisc: return L10n.tr("action.erase")
        case .installXorriso: return L10n.tr("action.install_xorriso")
        case .ejectDisc: return L10n.tr("toolbar.eject")
        }
    }
}

public struct DiscDiagnosis: Codable, Sendable, Equatable {
    public let state: DiscState
    public let modeBadge: String
    public let severity: DiagnosisSeverity
    public let headline: String
    public let explanation: String
    public let windowsCompatibilityNote: String
    public let recommendedActions: [RecommendedAction]

    public init(
        state: DiscState = .noDisc,
        modeBadge: String,
        severity: DiagnosisSeverity,
        headline: String,
        explanation: String,
        windowsCompatibilityNote: String,
        recommendedActions: [RecommendedAction]
    ) {
        self.state = state
        self.modeBadge = modeBadge
        self.severity = severity
        self.headline = headline
        self.explanation = explanation
        self.windowsCompatibilityNote = windowsCompatibilityNote
        self.recommendedActions = recommendedActions
    }
}

public struct MediaInfo: Codable, Sendable, Equatable {
    public var state: MediaPresenceState
    public var mediaType: String?
    public var mediaClass: OpticalMediaClass
    public var isBlank: Bool
    public var isAppendable: Bool
    public var isOverwritable: Bool
    public var isErasable: Bool
    public var isReserved: Bool
    public var blocksUsed: UInt64
    public var blocksFree: UInt64
    public var blocksOverwritable: UInt64
    public var sessionCount: Int
    public var trackCount: Int
    public var bsdName: String?
    public var registryEntryID: UInt64?
    public var volumeName: String?
    public var volumePath: String?
    public var volumeFormat: String?
    public var volumeIsReadOnly: Bool?
    /// Cached by the kernel. Informational only. Direct writes recheck the open volume.
    public var mountedAvailableBytes: UInt64?
    public var tracks: [TrackInfo]
    public var formatAnalysis: OpticalFormatAnalysis?
    public var existingFiles: [DiscFileEntry]
    public var latestSessionStartLBA: UInt64
    public var latestSessionLastRecordedLBA: UInt64?
    // Bound to the latest successfully decoded directory. Never use this as the next write address.
    public var appendBaseline: DiscRecoveryBaselineContent?
    public var usesRawSessionReader: Bool
    public var usesUDFSessionReader: Bool
    public var finderMountedOlderSession: Bool
    public var latestSessionReadFailed: Bool
    public var deepProbeCompleted: Bool
    public var recoveryInfo: DiscRecoverySessionInfo?
    public var rawSessionEntryTotalCount: Int?
    public var diagnosis: DiscDiagnosis

    public static let blockSize: UInt64 = 2048

    private static func byteCount(_ blocks: UInt64) -> UInt64 {
        blocks <= UInt64(UInt32.max) + 1 ? blocks * blockSize : 0
    }

    public var usedBytes: UInt64 { Self.byteCount(blocksUsed) }
    public var freeBytes: UInt64 { Self.byteCount(blocksFree) }
    public var overwritableBytes: UInt64 { Self.byteCount(blocksOverwritable) }

    public var availableWritableBytes: UInt64 {
        if isBlank {
            return freeBytes > 0 ? freeBytes : overwritableBytes
        }
        return freeBytes
    }

    public var availableWritableBlocks: UInt64 {
        availableWritableBytes / Self.blockSize
    }

    public var totalCapacityBytes: UInt64 {
        let sum = usedBytes + freeBytes
        if sum > 0 { return sum }
        if overwritableBytes > 0 { return overwritableBytes }
        return 0
    }

    public var bestDisplayVolumeName: String? {
        for candidate in [recoveryInfo?.recoveredVolumeName, volumeName, formatAnalysis?.bestVolumeLabel] {
            if let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    /// True ONLY for random-access packet-rewritable media (DVD+RW / BD-RE / DVD-RAM).
    /// NOTE: Apple's `DRDeviceMediaIsOverwritableKey` is true for ANY blank write-once disc
    /// (CD-R, DVD-R, DVD+R, BD-R), so `isOverwritable` must NEVER be treated as random-writable RW!
    public var isRandomWritableMedia: Bool {
        let upper = (mediaType ?? "").uppercased()
        return upper.contains("DVD+RW") || upper.contains("BD-RE") || upper.contains("DVD-RAM")
    }

    /// True if a blank disc of this type reliably supports open multi-session burning.
    /// Excludes random-writable RW media and dual-layer DVD-R DL (single-session DAO only in MMC).
    public var supportsMultiSessionWhenBlank: Bool {
        guard !isRandomWritableMedia else { return false }
        let upper = (mediaType ?? "").uppercased()
        if upper == "DVD-R DL" { return false }
        return true
    }

    /// True if this disc is an appendable Windows Live File System (UDF 2.01 + VAT) disc
    /// that DiscDeck can update directly via its native pure-Swift UDF 2.01 + VAT engine.
    public var supportsLiveUDFAppend: Bool {
        guard case let .udfVAT(pin, _, _, _, revision, _, vat200, consistent) = appendBaseline,
              pin == latestSessionLastRecordedLBA, revision == 0x0201, vat200, consistent,
              let geometry = StagingPlanner.resolveActiveUDFSessionGeometry(from: tracks),
              geometry.sessionStartLBA == latestSessionStartLBA, geometry.nextWritableLBA != nil else { return false }
        return deepProbeCompleted && formatAnalysis?.hasUDFVAT == true && isAppendable && !isRandomWritableMedia
            && bsdName != nil && !latestSessionReadFailed && recoveryInfo == nil
    }

    public var isCDRW: Bool { mediaType?.uppercased() == "CD-RW" }

    /// Erase existing CD-RW sessions separately before switching to fixed packets.
    public var supportsRewritableLiveUDFFormat: Bool {
        if isRandomWritableMedia { return true }
        if isCDRW { return isBlank && isErasable }
        let upper = (mediaType ?? "").uppercased()
        return isErasable && upper.contains("DVD-RW")
    }

    /// Exact number of closed (written) sessions, excluding any trailing invisible open append track.
    public var closedSessionCount: Int {
        if !tracks.isEmpty { return Set(tracks.filter { $0.lifecycleState == .closed }.map(\.sessionNumber)).count }
        if isBlank { return 0 }
        return max(sessionCount, 1)
    }

    public var activeReadSessionStartLBA: UInt64 {
        recoveryInfo?.baseline.recoveredSessionStartLBA ?? latestSessionStartLBA
    }

    public var activeReadLastRecordedLBA: UInt64? {
        if let recoveryInfo { return recoveryInfo.baseline.recoveredLastRecordedLBA }
        return latestSessionLastRecordedLBA
    }

    public var canBrowseFiles: Bool { resolvedReadSource != .unavailable }

    public var resolvedReadSource: DiscReadSource {
        guard state == .present, !isBlank else { return .unavailable }
        if let recoveryInfo {
            guard bsdName != nil else { return .unavailable }
            switch recoveryInfo.baseline.content {
            case let .udfVAT(lba, _, icbHash, payloadHash, _, _, _, _):
                return .udf(sessionStartLBA: activeReadSessionStartLBA, lastRecordedLBA: activeReadLastRecordedLBA,
                            pinnedVATLBA: lba, vatICBSectorSHA256: icbHash, vatPayloadSHA256: payloadHash)
            case .iso9660:
                return .iso9660(sessionStartLBA: activeReadSessionStartLBA, lastRecordedLBA: activeReadLastRecordedLBA)
            }
        }
        guard !latestSessionReadFailed else { return .unavailable }
        if usesUDFSessionReader, bsdName != nil {
            if case let .udfVAT(lba, _, icbHash, payloadHash, _, _, _, _) = appendBaseline {
                return .udf(sessionStartLBA: activeReadSessionStartLBA, lastRecordedLBA: activeReadLastRecordedLBA,
                            pinnedVATLBA: lba, vatICBSectorSHA256: icbHash, vatPayloadSHA256: payloadHash)
            }
            return .udf(sessionStartLBA: activeReadSessionStartLBA, lastRecordedLBA: activeReadLastRecordedLBA,
                        pinnedVATLBA: nil, vatICBSectorSHA256: nil, vatPayloadSHA256: nil)
        }
        if usesRawSessionReader, bsdName != nil {
            return .iso9660(sessionStartLBA: activeReadSessionStartLBA, lastRecordedLBA: activeReadLastRecordedLBA)
        }
        if let volumePath {
            if sessionCount > 1, formatAnalysis?.hasUDFVAT == true
                || (formatAnalysis?.hasUDF != true && formatAnalysis?.hasHFSPlus != true) {
                return .unavailable
            }
            return .mountedVolume(path: volumePath)
        }
        return .unavailable
    }

    public func isSameInsertedDisc(as current: MediaInfo) -> Bool {
        guard state == .present, current.state == .present,
              let registryEntryID, registryEntryID != 0, current.registryEntryID == registryEntryID else { return false }
        return true
    }

    public init(
        state: MediaPresenceState = .none,
        mediaType: String? = nil,
        mediaClass: OpticalMediaClass = .unknown,
        isBlank: Bool = false,
        isAppendable: Bool = false,
        isOverwritable: Bool = false,
        isErasable: Bool = false,
        isReserved: Bool = false,
        blocksUsed: UInt64 = 0,
        blocksFree: UInt64 = 0,
        blocksOverwritable: UInt64 = 0,
        sessionCount: Int = 0,
        trackCount: Int = 0,
        bsdName: String? = nil,
        registryEntryID: UInt64? = nil,
        volumeName: String? = nil,
        volumePath: String? = nil,
        volumeFormat: String? = nil,
        volumeIsReadOnly: Bool? = nil,
        tracks: [TrackInfo] = [],
        formatAnalysis: OpticalFormatAnalysis? = nil,
        existingFiles: [DiscFileEntry] = [],
        latestSessionStartLBA: UInt64 = 0,
        latestSessionLastRecordedLBA: UInt64? = nil,
        usesRawSessionReader: Bool = false,
        usesUDFSessionReader: Bool = false,
        finderMountedOlderSession: Bool = false,
        latestSessionReadFailed: Bool = false,
        deepProbeCompleted: Bool = false,
        recoveryInfo: DiscRecoverySessionInfo? = nil,
        rawSessionEntryTotalCount: Int? = nil,
        diagnosis: DiscDiagnosis = DiscDiagnosisEngine.emptyDriveDiagnosis()
    ) {
        self.state = state
        self.mediaType = mediaType
        self.mediaClass = mediaClass
        self.isBlank = isBlank
        self.isAppendable = isAppendable
        self.isOverwritable = isOverwritable
        self.isErasable = isErasable
        self.isReserved = isReserved
        self.blocksUsed = blocksUsed
        self.blocksFree = blocksFree
        self.blocksOverwritable = blocksOverwritable
        self.sessionCount = sessionCount
        self.trackCount = trackCount
        self.bsdName = bsdName
        self.registryEntryID = registryEntryID
        self.volumeName = volumeName
        self.volumePath = volumePath
        self.volumeFormat = volumeFormat
        self.volumeIsReadOnly = volumeIsReadOnly
        self.tracks = tracks
        self.formatAnalysis = formatAnalysis
        self.existingFiles = existingFiles
        self.latestSessionStartLBA = latestSessionStartLBA
        self.latestSessionLastRecordedLBA = latestSessionLastRecordedLBA
        self.usesRawSessionReader = usesRawSessionReader
        self.usesUDFSessionReader = usesUDFSessionReader
        self.finderMountedOlderSession = finderMountedOlderSession
        self.latestSessionReadFailed = latestSessionReadFailed
        self.deepProbeCompleted = deepProbeCompleted
        self.recoveryInfo = recoveryInfo
        self.rawSessionEntryTotalCount = rawSessionEntryTotalCount
        self.diagnosis = diagnosis
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            state: try values.decode(MediaPresenceState.self, forKey: .state),
            mediaType: try values.decodeIfPresent(String.self, forKey: .mediaType),
            mediaClass: try values.decode(OpticalMediaClass.self, forKey: .mediaClass),
            isBlank: try values.decode(Bool.self, forKey: .isBlank),
            isAppendable: try values.decode(Bool.self, forKey: .isAppendable),
            isOverwritable: try values.decode(Bool.self, forKey: .isOverwritable),
            isErasable: try values.decode(Bool.self, forKey: .isErasable),
            isReserved: try values.decode(Bool.self, forKey: .isReserved),
            blocksUsed: try values.decode(UInt64.self, forKey: .blocksUsed),
            blocksFree: try values.decode(UInt64.self, forKey: .blocksFree),
            blocksOverwritable: try values.decode(UInt64.self, forKey: .blocksOverwritable),
            sessionCount: try values.decode(Int.self, forKey: .sessionCount),
            trackCount: try values.decode(Int.self, forKey: .trackCount),
            bsdName: try values.decodeIfPresent(String.self, forKey: .bsdName),
            registryEntryID: try values.decodeIfPresent(UInt64.self, forKey: .registryEntryID),
            volumeName: try values.decodeIfPresent(String.self, forKey: .volumeName),
            volumePath: try values.decodeIfPresent(String.self, forKey: .volumePath),
            volumeFormat: try values.decodeIfPresent(String.self, forKey: .volumeFormat),
            volumeIsReadOnly: try values.decodeIfPresent(Bool.self, forKey: .volumeIsReadOnly),
            tracks: try values.decode([TrackInfo].self, forKey: .tracks),
            formatAnalysis: try values.decodeIfPresent(OpticalFormatAnalysis.self, forKey: .formatAnalysis),
            existingFiles: try values.decode([DiscFileEntry].self, forKey: .existingFiles),
            latestSessionStartLBA: try values.decode(UInt64.self, forKey: .latestSessionStartLBA),
            latestSessionLastRecordedLBA: try values.decodeIfPresent(UInt64.self, forKey: .latestSessionLastRecordedLBA),
            usesRawSessionReader: try values.decode(Bool.self, forKey: .usesRawSessionReader),
            usesUDFSessionReader: try values.decode(Bool.self, forKey: .usesUDFSessionReader),
            finderMountedOlderSession: try values.decode(Bool.self, forKey: .finderMountedOlderSession),
            latestSessionReadFailed: try values.decode(Bool.self, forKey: .latestSessionReadFailed),
            deepProbeCompleted: try values.decodeIfPresent(Bool.self, forKey: .deepProbeCompleted) ?? false,
            recoveryInfo: try values.decodeIfPresent(DiscRecoverySessionInfo.self, forKey: .recoveryInfo),
            rawSessionEntryTotalCount: try values.decodeIfPresent(Int.self, forKey: .rawSessionEntryTotalCount),
            diagnosis: try values.decode(DiscDiagnosis.self, forKey: .diagnosis)
        )
        appendBaseline = try values.decodeIfPresent(DiscRecoveryBaselineContent.self, forKey: .appendBaseline)
        mountedAvailableBytes = try values.decodeIfPresent(UInt64.self, forKey: .mountedAvailableBytes)
    }

}

public struct DriveInfo: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let vendor: String?
    public let product: String?
    public let firmwareRevision: String?
    public let interconnect: String?
    public let ioRegistryPath: String?
    public let usbID: UInt64?
    public let source: String
    public let trayIsOpen: Bool
    public let capabilities: DriveCapabilities
    public var media: MediaInfo

    /// Hardware test-write (simulation burn) is reliably supported ONLY on blank single-layer
    /// CD-R/RW and DVD-R/RW when the drive reports test-write capability.
    /// DVD+R, DVD+RW, DVD-R DL, BD-R, BD-RE, and existing multi-session discs either lack
    /// hardware test-write support or get rejected by firmware; DiscRecording may silently fall back
    /// to a real burn if `DRBurnTestingKey` is passed on unsupported media.
    public var supportsHardwareTestWriteForCurrentMedia: Bool {
        guard capabilities.canWrite(mediaType: media.mediaType, mediaClass: media.mediaClass),
              media.state == .present,
              media.isBlank,
              let rawType = media.mediaType else {
            return false
        }
        let upper = rawType.uppercased()
        if upper == "CD-R" || upper == "CD-RW" {
            return capabilities.canTestWriteCD
        }
        if upper == "DVD-R" || upper == "DVD-RW" {
            return capabilities.canTestWriteDVD
        }
        return false
    }

    public var burnSpeedOptions: [BurnSpeedOption] {
        let mediaClass = media.mediaClass
        let uniquePositive = Array(Set(capabilities.supportedBurnSpeeds.filter { $0.isFinite && $0 > 0 && $0 <= Double(UInt32.max) })).sorted()
        return uniquePositive.map { BurnSpeedOption(speedKBps: $0, mediaClass: mediaClass) }
    }

    public init(
        id: String,
        name: String,
        vendor: String? = nil,
        product: String? = nil,
        firmwareRevision: String? = nil,
        interconnect: String? = nil,
        ioRegistryPath: String? = nil,
        usbID: UInt64? = nil,
        source: String = "DiscRecording",
        trayIsOpen: Bool = false,
        capabilities: DriveCapabilities = DriveCapabilities(),
        media: MediaInfo = MediaInfo()
    ) {
        self.id = id
        self.name = name
        self.vendor = vendor
        self.product = product
        self.firmwareRevision = firmwareRevision
        self.interconnect = interconnect
        self.ioRegistryPath = ioRegistryPath
        self.usbID = usbID
        self.source = source
        self.trayIsOpen = trayIsOpen
        self.capabilities = capabilities
        self.media = media
    }
}

public struct MountedMediaSummary: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let usbID: UInt64?
    public let driveID: String?
    public let opticalType: String?
    public let isWhole: Bool
    public let volumeName: String?
    public let volumePath: String?
    public let volumeFormat: String?
    public let volumeIsReadOnly: Bool?

    public init(
        id: String,
        usbID: UInt64? = nil,
        driveID: String? = nil,
        opticalType: String? = nil,
        isWhole: Bool = true,
        volumeName: String? = nil,
        volumePath: String? = nil,
        volumeFormat: String? = nil,
        volumeIsReadOnly: Bool? = nil
    ) {
        self.id = id
        self.usbID = usbID
        self.driveID = driveID
        self.opticalType = opticalType
        self.isWhole = isWhole
        self.volumeName = volumeName
        self.volumePath = volumePath
        self.volumeFormat = volumeFormat
        self.volumeIsReadOnly = volumeIsReadOnly
    }
}

public struct ToolchainStatus: Codable, Sendable, Equatable {
    public var hdiutilPath: String?
    public var drutilPath: String?
    public var newfsUDFPath: String?
    public var xorrisoPath: String?
    public var xorrisoVersion: String?

    public init(
        hdiutilPath: String? = nil,
        drutilPath: String? = nil,
        newfsUDFPath: String? = nil,
        xorrisoPath: String? = nil,
        xorrisoVersion: String? = nil
    ) {
        self.hdiutilPath = hdiutilPath
        self.drutilPath = drutilPath
        self.newfsUDFPath = newfsUDFPath
        self.xorrisoPath = xorrisoPath
        self.xorrisoVersion = xorrisoVersion
    }

    public var hasXorriso: Bool { xorrisoPath != nil }
}

public enum BurnPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case crossPlatformAppendable
    case liveUDFVAT
    case crossPlatformArchive

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .crossPlatformAppendable: return L10n.tr("preset.appendable")
        case .liveUDFVAT: return L10n.tr("preset.live_udf")
        case .crossPlatformArchive: return L10n.tr("preset.archive")
        }
    }

    public var defaultFinalize: Bool {
        self == .crossPlatformArchive
    }

    public var includesUDF: Bool {
        self == .crossPlatformArchive || self == .liveUDFVAT
    }
}

extension UInt64 {
    func addingFileSize(_ other: UInt64) -> UInt64 {
        let (value, overflow) = addingReportingOverflow(other)
        return overflow ? .max : value
    }
}

public struct StagedItem: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    public var name: String
    public let sourceURL: URL?
    public let isDirectory: Bool
    public var sizeBytes: UInt64
    public var maxSingleFileBytes: UInt64
    public var children: [StagedItem]

    public init(
        id: UUID = UUID(),
        name: String,
        sourceURL: URL? = nil,
        isDirectory: Bool,
        sizeBytes: UInt64,
        maxSingleFileBytes: UInt64? = nil,
        children: [StagedItem] = []
    ) {
        self.id = id
        self.name = name
        self.sourceURL = sourceURL
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.maxSingleFileBytes = maxSingleFileBytes ?? (isDirectory ? 0 : sizeBytes)
        self.children = children
    }

    public var recursiveSizeBytes: UInt64 {
        if isDirectory && sourceURL == nil {
            return children.reduce(UInt64(0)) { $0.addingFileSize($1.recursiveSizeBytes) }
        }
        return sizeBytes
    }

    public var recursiveMaxSingleFileBytes: UInt64 {
        if isDirectory && sourceURL == nil {
            return children.map(\.recursiveMaxSingleFileBytes).max() ?? 0
        }
        return maxSingleFileBytes
    }
}

public struct BurnConfiguration: Codable, Sendable, Equatable {
    public var volumeName: String
    public var preset: BurnPreset
    public var finalizeDisc: Bool
    public var verifyAfterBurn: Bool
    public var ejectAfterBurn: Bool
    public var ignoreMacOSMetadata: Bool
    public var requestedSpeed: Double?
    public var testBurnOnly: Bool

    public static func defaultDateVolumeName(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    public init(
        volumeName: String = BurnConfiguration.defaultDateVolumeName(),
        preset: BurnPreset = .crossPlatformAppendable,
        finalizeDisc: Bool? = nil,
        verifyAfterBurn: Bool = true,
        ejectAfterBurn: Bool = false,
        ignoreMacOSMetadata: Bool = true,
        requestedSpeed: Double? = nil,
        testBurnOnly: Bool = false
    ) {
        self.volumeName = volumeName
        self.preset = preset
        self.finalizeDisc = finalizeDisc ?? preset.defaultFinalize
        self.verifyAfterBurn = verifyAfterBurn
        self.ejectAfterBurn = ejectAfterBurn
        self.ignoreMacOSMetadata = ignoreMacOSMetadata
        self.requestedSpeed = requestedSpeed
        self.testBurnOnly = testBurnOnly
    }
}

public struct OperationUpdate: Sendable, Equatable {
    public enum Check: Sendable, Equatable {
        case verifyFiles
        case readBackDisc
    }

    public let check: Check?
    public let phase: String
    public let fractionCompleted: Double?
    /// Only report a numerical percentage when the drive returned a real measurement.
    public let drivePercent: Int?
    public let message: String
    public let isFinished: Bool
    public let isError: Bool
    public let canCancel: Bool
    public let technicalDetail: String?
    public let outputURL: URL?

    public init(
        phase: String,
        check: Check? = nil,
        fractionCompleted: Double? = nil,
        reportedByDrive: Bool = false,
        message: String,
        isFinished: Bool = false,
        isError: Bool = false,
        canCancel: Bool = true,
        technicalDetail: String? = nil,
        outputURL: URL? = nil
    ) {
        self.check = check
        self.phase = phase
        self.fractionCompleted = BurnEngine.sanitizeProgressFraction(fractionCompleted)
        self.drivePercent = reportedByDrive ? self.fractionCompleted.map { Int(($0 * 100).rounded(.down)) } : nil
        self.message = message
        self.isFinished = isFinished
        self.isError = isError
        self.canCancel = canCancel
        self.technicalDetail = technicalDetail
        self.outputURL = outputURL
    }
}

public enum ByteFormatting {
    public static func string(from bytes: UInt64) -> String {
        if bytes == 1 { return L10n.tr("common.byte_one") }
        if bytes < 1_000 { return L10n.fmt("common.bytes_format", bytes) }
        let clamped = Int64(min(bytes, UInt64(Int64.max)))
        return clamped.formatted(
            .byteCount(style: .file, allowedUnits: [.bytes, .kb, .mb, .gb])
                .locale(Locale(identifier: L10n.activeLanguage))
        )
    }
}
