import AppKit
import DiscDeckCore
import Foundation
import Observation
import OSLog
import UniformTypeIdentifiers

struct ConfirmedBurnTarget: Equatable {
    let driveID: String
    let driveName: String
    let mediaType: String?
    let isBlank: Bool
    let isAppendable: Bool
    let isErasable: Bool
    let isUDFVAT: Bool
    let sessionCount: Int
    let trackCount: Int
    let blocksUsed: UInt64
    let blocksFree: UInt64
    let registryEntryID: UInt64?
    let baseline: DiscRecoveryBaselineContent?
    let supportsTestWrite: Bool

    init(drive: DriveInfo) {
        self.driveID = drive.id
        self.driveName = drive.name
        self.mediaType = drive.media.mediaType
        self.isBlank = drive.media.isBlank
        self.isAppendable = drive.media.isAppendable
        self.isErasable = drive.media.isErasable
        self.isUDFVAT = drive.media.formatAnalysis?.hasUDFVAT == true
        self.sessionCount = drive.media.sessionCount
        self.trackCount = drive.media.trackCount
        self.blocksUsed = drive.media.blocksUsed
        self.blocksFree = drive.media.blocksFree
        self.registryEntryID = drive.media.registryEntryID
        self.baseline = drive.media.appendBaseline
        self.supportsTestWrite = drive.supportsHardwareTestWriteForCurrentMedia
    }

    func matches(_ current: DriveInfo) -> Bool {
        guard current.id == driveID,
              current.media.state == .present,
              current.media.mediaType == mediaType,
              current.media.isBlank == isBlank,
              current.media.isAppendable == isAppendable,
              current.media.isErasable == isErasable,
              (current.media.formatAnalysis?.hasUDFVAT == true) == isUDFVAT,
              current.media.sessionCount == sessionCount,
              current.media.trackCount == trackCount,
              current.media.blocksUsed == blocksUsed, current.media.blocksFree == blocksFree,
              current.media.appendBaseline == baseline,
              current.supportsHardwareTestWriteForCurrentMedia == supportsTestWrite else {
            return false
        }
        return current.media.registryEntryID == registryEntryID
    }
}

struct ConfirmedReviveTarget: Equatable {
    let driveID: String
    let driveName: String
    let mediaType: String?
    let expectedMediaRegistryID: UInt64
    let expectedSessionCount: Int
    let expectedTrackCount: Int
    let expectedBlocksUsed: UInt64
    let recoveryInfo: DiscRecoverySessionInfo
    let trailingTrack: TrackInfo?

    init?(drive: DriveInfo) {
        let policy = DiscRecoveryPolicy(drive: drive)
        guard policy.canReviveInPlace,
              let regID = drive.media.registryEntryID, regID != 0,
              let recovery = drive.media.recoveryInfo else {
            return nil
        }
        self.driveID = drive.id
        self.driveName = drive.name
        self.mediaType = drive.media.mediaType
        self.expectedMediaRegistryID = regID
        self.expectedSessionCount = drive.media.sessionCount
        self.expectedTrackCount = drive.media.trackCount
        self.expectedBlocksUsed = drive.media.blocksUsed
        self.recoveryInfo = recovery
        self.trailingTrack = Self.trailingTrack(in: drive.media.tracks)
    }

    private static func trailingTrack(in tracks: [TrackInfo]) -> TrackInfo? {
        tracks.max { ($0.sessionNumber, $0.trackNumber) < ($1.sessionNumber, $1.trackNumber) }
    }

    func matches(_ current: DriveInfo) -> Bool {
        guard current.id == driveID,
              current.media.state == .present,
              current.media.mediaType == mediaType,
              current.media.registryEntryID == expectedMediaRegistryID,
              current.media.sessionCount == expectedSessionCount,
              current.media.trackCount == expectedTrackCount,
              current.media.blocksUsed == expectedBlocksUsed,
              current.media.recoveryInfo == recoveryInfo,
              Self.trailingTrack(in: current.media.tracks) == trailingTrack,
              DiscRecoveryPolicy(drive: current).canReviveInPlace else {
            return false
        }
        return true
    }
}

enum BlankWriteMode: String, CaseIterable, Equatable {
    case isoMultiSession
    case liveUDFVAT
    case finalizedArchive

    var title: String {
        switch self {
        case .isoMultiSession: L10n.tr("mode.blank.multi_session.title")
        case .liveUDFVAT: L10n.tr("mode.blank.vat.title")
        case .finalizedArchive: L10n.tr("mode.blank.finalize.title")
        }
    }

    var explanation: String {
        switch self {
        case .isoMultiSession: L10n.tr("mode.blank.multi_session.desc")
        case .liveUDFVAT: L10n.tr("mode.blank.vat.desc")
        case .finalizedArchive: L10n.tr("mode.blank.finalize.desc")
        }
    }

    func displayTitle(for media: MediaInfo?) -> String {
        if self == .liveUDFVAT && media?.supportsRewritableLiveUDFFormat == true {
            return L10n.tr("mode.blank.rw_direct.title")
        }
        return title
    }

    func displayExplanation(for media: MediaInfo?) -> String {
        guard media?.supportsRewritableLiveUDFFormat == true else { return explanation }
        switch self {
        case .isoMultiSession:
            return explanation
        case .liveUDFVAT:
            return media?.isCDRW == true
                ? L10n.tr("mode.blank.cdrw_direct.desc")
                : L10n.tr("mode.blank.rw_direct.desc")
        case .finalizedArchive:
            return L10n.tr("mode.blank.rw_finalize.desc")
        }
    }
}

enum BlankRewritableMode: String, CaseIterable, Equatable {
    case usbDriveMode
    case archiveBurn

    var title: String {
        switch self {
        case .usbDriveMode: L10n.tr("mode.blank.rw_direct.title")
        case .archiveBurn: L10n.tr("mode.rw.archive.title")
        }
    }

    var explanation: String {
        switch self {
        case .usbDriveMode: L10n.tr("mode.blank.rw_direct.desc")
        case .archiveBurn: L10n.tr("mode.rw.archive.desc")
        }
    }
}

struct PendingImageBurn: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    var fileSizeBytes: UInt64
    var version: SourceFileVersion?
    var requiredDiscBytes: UInt64?
    var analysis: OpticalFormatAnalysis?
    var boundTarget: ConfirmedBurnTarget?

    var effectiveRequiredBytes: UInt64 {
        requiredDiscBytes ?? fileSizeBytes
    }

    var ready: Bool { version != nil && analysis != nil && requiredDiscBytes != nil && fileSizeBytes > 0 }
}

struct PendingDiscImport: Equatable {
    let id = UUID()
    let target: ConfirmedBurnTarget
    let folder: [String]
    let volume: String
    let mountPoint: String?
    let urls: [URL]
    let ignoreMacOSMetadata: Bool

    init(drive: DriveInfo, folder: [String], urls: [URL], ignoreMacOSMetadata: Bool) {
        target = ConfirmedBurnTarget(drive: drive)
        self.folder = folder
        volume = drive.media.bestDisplayVolumeName ?? drive.media.mediaType ?? L10n.tr("common.disc")
        mountPoint = drive.media.volumePath
        self.urls = urls
        self.ignoreMacOSMetadata = ignoreMacOSMetadata
    }
}

enum ActiveModal: Equatable {
    case importFiles(PendingDiscImport)
    case imageChoice(URL)
    case burnConfirm(ConfirmedBurnTarget)
    case reviveConfirm(ConfirmedReviveTarget)
    case imageBurnConfirm(PendingImageBurn)
    case formatLiveUDFConfirm(ConfirmedBurnTarget)
    case eraseConfirm(DriveInfo)
    case deleteConfirm(ConfirmedBurnTarget, [DiscFileEntry])
    case operationProgress
    case technicalDetails
    case userGuide
    case xorrisoGuide

    var isConfirmationSheet: Bool {
        switch self {
        case .burnConfirm, .reviveConfirm, .imageBurnConfirm, .formatLiveUDFConfirm, .eraseConfirm, .deleteConfirm,
             .importFiles, .imageChoice:
            return true
        case .operationProgress, .technicalDetails, .userGuide, .xorrisoGuide:
            return false
        }
    }
}

enum ActiveFilePane: Hashable {
    case discFiles
    case stagedFiles
}

enum OperationResult: Equatable {
    case success, notConfirmed, stopped, failed

    static func failure(_ error: Error, submitted: Bool) -> (result: Self, interrupted: Bool) {
        switch error as? BurnEngineError {
        case .unconfirmedWrite, .recordingStatusLost, .burnAbortPendingFirmware, .mountedOperationPending:
            return (.notConfirmed, false)
        case .driveDisconnected, .mediaChanged, .operationTimedOut:
            return submitted ? (.notConfirmed, true) : (.failed, false)
        case .cancelled:
            return submitted ? (.notConfirmed, true) : (.stopped, false)
        default:
            if error is CancellationError { return submitted ? (.notConfirmed, true) : (.stopped, false) }
            return (.failed, false)
        }
    }

    var dismissTitle: String {
        switch self {
        case .success: L10n.tr("common.done")
        case .notConfirmed: L10n.tr("common.understood")
        case .stopped, .failed: L10n.tr("common.close")
        }
    }
}

enum ActiveOperationKind: Equatable {
    case burnWriteOnce
    case burnRewritable
    case reviveDisc
    case testBurn
    case erase
    case buildISO
    case backupISO
    case extractFiles
    case clipboardCopy
    case checkAndEject
    case deleteFiles
    case addFiles

    var diagnosticName: String {
        switch self {
        case .burnWriteOnce: L10n.tr("op.burn_write_once")
        case .burnRewritable: L10n.tr("op.burn_rewritable")
        case .reviveDisc: L10n.tr("op.revive_disc")
        case .testBurn: L10n.tr("op.test_burn")
        case .erase: L10n.tr("op.erase")
        case .buildISO: L10n.tr("op.build_iso")
        case .backupISO: L10n.tr("op.backup_iso")
        case .extractFiles: L10n.tr("op.extract_files")
        case .clipboardCopy: L10n.tr("op.clipboard_copy")
        case .checkAndEject: L10n.tr("op.check_and_eject")
        case .deleteFiles: L10n.tr("op.delete_files")
        case .addFiles: L10n.tr("op.add_files")
        }
    }

    var hasCancellablePreflight: Bool {
        switch self {
        case .burnWriteOnce, .burnRewritable, .reviveDisc, .testBurn, .erase, .addFiles, .deleteFiles, .checkAndEject: true
        default: false
        }
    }

    var isMountedOperation: Bool {
        self == .addFiles || self == .deleteFiles || self == .checkAndEject
    }

    var isHardwareWrite: Bool {
        switch self {
        case .burnWriteOnce, .burnRewritable, .reviveDisc, .testBurn, .erase, .checkAndEject, .deleteFiles, .addFiles:
            return true
        case .buildISO, .backupISO, .extractFiles, .clipboardCopy:
            return false
        }
    }
}

@MainActor
@Observable
final class AppState {
    private enum PreferenceKey {
        static let verifyAfterBurn = "discdeck.verifyAfterBurn"
        static let ejectAfterBurn = "discdeck.ejectAfterBurn"
        static let ignoreMacOSMetadata = "discdeck.ignoreMacOSMetadata"
    }

    static var sharedForLifecycle: AppState?

    // Only fixed event names and operation types may enter the system log.
    // The regular, user-requested report is built separately and stays local.
    private enum Event {
        case started, disconnected, sleep, wake
        case discoveryFailed, scanTimedOut, discovered
        case probeFailed, probeTimedOut, loading
        case folderTimedOut, trayTimedOut, released
        case begin, cancelled, delayed
        case failed, finished, unconfirmed, forcedQuit

        var localizedLabel: String {
            switch self {
            case .started: L10n.tr("event.started")
            case .disconnected: L10n.tr("event.disconnected")
            case .sleep: L10n.tr("event.sleep")
            case .wake: L10n.tr("event.wake")
            case .discoveryFailed: L10n.tr("event.discovery_failed")
            case .scanTimedOut: L10n.tr("event.scan_timed_out")
            case .discovered: L10n.tr("event.discovered")
            case .probeFailed: L10n.tr("event.probe_failed")
            case .probeTimedOut: L10n.tr("event.probe_timed_out")
            case .loading: L10n.tr("event.loading")
            case .folderTimedOut: L10n.tr("event.folder_timed_out")
            case .trayTimedOut: L10n.tr("event.tray_timed_out")
            case .released: L10n.tr("event.released")
            case .begin: L10n.tr("event.begin")
            case .cancelled: L10n.tr("event.cancelled")
            case .delayed: L10n.tr("event.delayed")
            case .failed: L10n.tr("event.failed")
            case .finished: L10n.tr("event.finished")
            case .unconfirmed: L10n.tr("event.unconfirmed")
            case .forcedQuit: L10n.tr("event.forced_quit")
            }
        }
    }
    @ObservationIgnored private var eventLogger: Logger?
    private(set) var recentEvents: [String] = []

    private func record(_ event: Event) {
        let operation = isOperationRunning ? activeOperationKind?.diagnosticName : nil
        let label = event.localizedLabel + (operation.map { " · \($0)" } ?? "")
        eventLogger?.notice("\(label, privacy: .public)")
        if recentEvents.count >= 48 { recentEvents.removeFirst() }
        recentEvents.append("\(Date.now.formatted(.iso8601))  \(label)")
    }

    // Hardware state (NEVER spawn synchronous subprocesses in init() on the main thread)
    var snapshot: OpticalSnapshot = OpticalSnapshot()
    var isScanning = false
    var isEjecting = false
    @ObservationIgnored private var trayCancel: OperationCancelHandle?
    @ObservationIgnored private var trayTimeout: Task<Void, Never>?
    @ObservationIgnored private var trayDelay: Duration = .seconds(30)
    @ObservationIgnored private var runTray: @MainActor (DriveInfo, Bool, OperationCancelHandle) async throws -> Void = {
        drive, open, cancel in
        try await Task.detached(priority: .userInitiated) {
            if open { try BurnEngine.openTray(driveID: drive.id, cancel: cancel) }
            else { try BurnEngine.ejectDisc(driveID: drive.id, expectedMedia: drive.media, cancel: cancel) }
        }.value
    }
    var selectedDriveID: String?
    var loadingTimedOut = false

    // Workspace mode (mutually exclusive with drive workspace)
    var isISOBuilderMode = false
    var imageVolumeName = BurnConfiguration.defaultDateVolumeName()

    // Shared staging & burn configuration
    var stagedItems: [StagedItem] = [] {
        didSet {
            if !unmeasuredStagedIDs.isEmpty {
                unmeasuredStagedIDs.formIntersection(stagedItems.lazy.map(\.id))
            }
            refreshSourcePresence()
        }
    }
    @ObservationIgnored private var presenceTask: Task<Void, Never>?
    @ObservationIgnored private var sourceExists: @Sendable (URL) -> Bool = {
        FileManager.default.fileExists(atPath: $0.path)
    }
    private var unavailableSourceIDs = Set<UUID>()
    var selectedStagedIDs: Set<UUID> = []
    private var stagingJobs: [UUID: OperationCancelHandle] = [:]
    @ObservationIgnored private var metadataJobID: UUID?
    var pendingStagingTasks: Int { stagingJobs.count }
    // Changing the hidden-file policy invalidates old measurements. A cancelled
    // scan must not re-enable a write until the list is measured again.
    private(set) var unmeasuredStagedIDs = Set<UUID>()
    var needsStagingMeasurement: Bool { !unmeasuredStagedIDs.isEmpty }
    private var stagingSizeIssue: String? {
        if pendingStagingTasks > 0 { return L10n.tr("block.measuring") }
        if needsStagingMeasurement { return L10n.tr("block.unmeasured") }
        return nil
    }

    // Disc contents file-manager state (multi-select, subfolder browsing, Finder-compatible copy/paste)
    var selectedDiscEntryIDs: Set<String> = []
    var discBrowsePathComponents: [String] = []
    var discSubdirectoryEntries: [DiscFileEntry] = []
    var discSubdirectoryTotalCount: Int?
    var isLoadingDiscSubdirectory = false
    // Keyboard actions must always target the list that's actually visible.
    var incrementalPane: ActiveFilePane = .discFiles {
        didSet {
            if incrementalPane == .discFiles { selectedStagedIDs.removeAll() }
            else { selectedDiscEntryIDs.removeAll() }
        }
    }

    var hasIncrementalPanes: Bool {
        !isISOBuilderMode && (discState == .appendable || effectiveIsLiveUDFVATWritable || effectiveIsRevivalStagingWorkspace)
    }

    var visibleFilePane: ActiveFilePane? {
        if isISOBuilderMode { return .stagedFiles }
        guard !connectionUnstable, selectedReadFailure == nil, !readingSelectedDrive else { return nil }
        if hasIncrementalPanes { return incrementalPane }
        if discState == .blankWritable { return .stagedFiles }
        return discState.showsDiscContentsView ? .discFiles : nil
    }

    var showingDiscFiles: Bool { visibleFilePane == .discFiles }

    private var lastBrowsedDiscKey: String?
    private var lastBrowsedEpochKey: String?
    private var lastSyncedLiveUDFVolumeKey: String?
    private var userEditedVolumeNameForDiscKey: String?
    private var isSyncingVolumeNameProgrammatically = false
    @ObservationIgnored private var discBrowseTask: Task<Void, Never>?
    @ObservationIgnored private var browseTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private var browseCancel: OperationCancelHandle?
    @ObservationIgnored private var browseDelay: Duration = .seconds(45)
    @ObservationIgnored private var readDirectory: @MainActor (DriveInfo, String, OperationCancelHandle) async throws
        -> (entries: [DiscFileEntry], totalCount: Int) = { drive, path, cancel in
            try await BurnEngine.listDiscDirectory(drive: drive, relativePath: path, cancelHandle: cancel)
        }
    private var clipboardCacheSessions: [String: URL] = [:]
    private var lastClipboardPasteboardChangeCount: Int?
    var volumeName: String = BurnConfiguration.defaultDateVolumeName() {
        didSet {
            if !isSyncingVolumeNameProgrammatically && oldValue != volumeName {
                userEditedVolumeNameForDiscKey = currentDiscIdentityKey()
            }
        }
    }
    /// Selected blank-disc write mode (ISO Multi-Session, Windows Live UDF 2.01 + VAT, or Finalized Archive).
    var blankWriteMode: BlankWriteMode = .isoMultiSession
    /// Selected mode for blank random-writable media (DVD+RW / BD-RE / DVD-RAM).
    var blankRewritableMode: BlankRewritableMode = .usbDriveMode
    /// Filesystem used when finalizing a disc (default includes UDF 1.50; optional ISO 9660 + Joliet for legacy devices).
    var finalizedUsesUDF = true
    /// Whether appending to an existing multi-session disc should close/finalize the disc after this burn.
    var finalizeAppendSession = false
    /// Relative paths marked for removal on an appendable Windows Live File System (`UDF 2.01 + VAT`) disc.
    var pendingUDFDeletes: Set<String> = []
    var pendingMoves: [String: String] = [:]
    var pendingVolumeName: String? {
        guard isLiveUDFVATWritable, let key = currentDiscIdentityKey(),
              userEditedVolumeNameForDiscKey == key,
              !volumeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let label = StagingPlanner.sanitizeUDFVolumeName(volumeName)
        return label == selectedDrive?.media.bestDisplayVolumeName ? nil : label
    }

    var hasPendingDiscEdits: Bool {
        !pendingMoves.isEmpty || !pendingUDFDeletes.isEmpty || pendingVolumeName != nil
    }

    func queueRename(from path: String, to name: String) {
        guard !name.contains("/") else {
            showToast(L10n.tr("toast.rename_no_slash"))
            return
        }
        let parent = (pendingMoves[path] ?? path).components(separatedBy: "/").dropLast()
        queueMove(from: path, to: (Array(parent) + [name]).joined(separator: "/"))
    }

    func queueMove(from path: String, to destination: String) {
        guard isLiveUDFVATWritable, !isOperationRunning, !isSelectedDriveDeepProbePending else { return }
        let parts = destination.components(separatedBy: "/")
        guard parts.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && $0 != "." && $0 != ".." && !$0.contains(":") && !$0.contains("\\") }) else {
            showToast(L10n.tr("toast.move_invalid"))
            return
        }
        if path == destination { pendingMoves[path] = nil; return }
        pendingMoves[path] = destination
    }

    private var moveConflict: Bool {
        func key(_ path: String) -> String { UDFSpec.comparisonKey(path) }
        func overlaps(_ a: String, _ b: String) -> Bool {
            a == b || a.hasPrefix(b + "/") || b.hasPrefix(a + "/")
        }
        var reserved = pendingUDFDeletes.map(key) + effectiveStagedItems.map { key($0.name) }
        for (from, to) in pendingMoves {
            let a = key(from), b = key(to)
            if (a != b && overlaps(a, b)) || reserved.contains(where: { overlaps(a, $0) || overlaps(b, $0) }) {
                return true
            }
            reserved += [a, b]
        }
        return false
    }
    /// Requested write speed in KB/s (`nil` = automatic maximum).
    var requestedSpeedKBps: Double? = nil
    /// One-shot simulation toggle (reset to `false` each time confirm sheet opens; only offered when hardware+media supports it).
    var testBurnOnly = false
    var autoSwitchedToFinalizeForLargeFile = false

    // Persistent settings (synchronized with Settings ⌘, and Burn Confirm Sheet)
    @ObservationIgnored private let preferences: UserDefaults?
    var verifyAfterBurn: Bool {
        didSet { preferences?.set(verifyAfterBurn, forKey: PreferenceKey.verifyAfterBurn) }
    }
    var ejectAfterBurn: Bool {
        didSet { preferences?.set(ejectAfterBurn, forKey: PreferenceKey.ejectAfterBurn) }
    }
    var ignoreMacOSMetadata: Bool {
        didSet {
            preferences?.set(ignoreMacOSMetadata, forKey: PreferenceKey.ignoreMacOSMetadata)
            if oldValue != ignoreMacOSMetadata {
                recalculateStagedItemsForMetadataChange()
            }
        }
    }

    // Unified single-sheet modal state (eliminates macOS SwiftUI dismiss-and-present races)
    var activeModal: ActiveModal?

    // Active operation state (AppState is the sole authority for terminal transitions)
    var activeOperation: OperationUpdate?
    private(set) var operationResult: OperationResult?
    var activeOperationKind: ActiveOperationKind?
    var showCancelBurnConfirm = false
    private var activeOperationID: UUID?
    private var activeOperationFinished = false
    private var activeCancelHandle: OperationCancelHandle?
    private(set) var operationDelayed = false
    private(set) var cancellationPending = false
    @ObservationIgnored private var inactivityTask: Task<Void, Never>?
    @ObservationIgnored private var cancelGraceTask: Task<Void, Never>?
    @ObservationIgnored private var cancelGraceDelay: Duration = .seconds(15)
    @ObservationIgnored private var progressDelay: Duration = .seconds(60)
    @ObservationIgnored private var lastProgress = ContinuousClock.now
    private(set) var nameConflicts: UDFNameConflicts?
    private var conflictReply: CheckedContinuation<UDFConflictPolicy?, Never>?

    func resolveNameConflicts(_ policy: UDFConflictPolicy?) {
        let reply = conflictReply
        conflictReply = nil
        nameConflicts = nil
        reply?.resume(returning: policy)
    }

    // A conflict is raised while planning the image. The drive lease is released
    // before we wait for a choice. Each retry repeats the engine's identity checks.
    private func resolvingConflicts<T: Sendable>(
        for operation: UUID, cancelHandle: OperationCancelHandle,
        perform: (UDFConflictPolicy) async throws -> T
    ) async throws -> T {
        var policy = UDFConflictPolicy.ask
        while true {
            guard activeOperationID == operation, !cancelHandle.isCancelled else { throw BurnEngineError.cancelled }
            guard !connectionUnstable else { throw BurnEngineError.driveDisconnected }
            do {
                return try await perform(policy)
            } catch let collisions as UDFNameConflicts {
                guard !connectionUnstable else { throw BurnEngineError.driveDisconnected }
                showCancelBurnConfirm = false
                let token = cancelHandle.addCancelHandler { [weak self] in
                    Task { @MainActor in
                        if self?.activeOperationID == operation { self?.resolveNameConflicts(nil) }
                    }
                }
                let choice = await withCheckedContinuation { reply in
                    conflictReply = reply
                    nameConflicts = collisions
                }
                cancelHandle.removeCancelHandler(token)
                guard !connectionUnstable else { throw BurnEngineError.driveDisconnected }
                guard let choice else { throw BurnEngineError.cancelled }
                policy = choice
            }
        }
    }
    private var sleepActivityToken: NSObjectProtocol?
    private var frozenDiscState: DiscState?
    private var frozenIsLiveUDFVATWritable: Bool?
    private var frozenDrive: DriveInfo?
    private var frozenRecoveryPolicy: DiscRecoveryPolicy?

    // Alerts & subtle toast
    var alertTitle = ""
    var alertMessage = ""
    var isAlertPresented = false
    var toastMessage: String?

    private let monitor = HardwareEventMonitor()
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var connectionGeneration = UUID()
    private(set) var connectionUnstable = false

    private(set) var scanFailure: String?
    private var probeFailures: [String: (DiscProbeFingerprint, String)] = [:]
    @ObservationIgnored private var probeSignatures: [String: DiscProbeFingerprint] = [:]
    @ObservationIgnored private var scanCancel: OperationCancelHandle?
    @ObservationIgnored private var isSleeping = false
    @ObservationIgnored private var shuttingDown = false
    @ObservationIgnored private var reconnectDelay: Duration = .seconds(10)
    @ObservationIgnored private var nextAutomaticScan: ContinuousClock.Instant?
    @ObservationIgnored private var sawChangeDuringScan = false
    @ObservationIgnored private var loadingDelay: Duration = .seconds(25)
    @ObservationIgnored private var loadingDriveID: String?
    @ObservationIgnored private var scanHardware: @MainActor (Bool, OperationCancelHandle) async throws -> OpticalSnapshot = {
        _, cancel in try await OpticalReadWorker.scan(cancel: cancel)
    }
    @ObservationIgnored private var probeHardware: @MainActor (DriveInfo, Bool) async throws -> MediaInfo = {
        try await OpticalReadWorker.probe($0, hasXorriso: $1)
    }

    var selectedReadFailure: String? {
        if let scanFailure { return scanFailure }
        guard let drive = selectedDrive else { return nil }
        if DriveIOGate.shared.activeKind(for: drive.id) == .stalledBurn {
            return L10n.tr("block.stalled_burn_wait")
        }
        if DriveIOGate.shared.waitingForRelease(driveID: drive.id) {
            return L10n.tr("block.drive_release_wait")
        }
        return probeFailures[drive.id]?.1
    }

    var readingSelectedDrive: Bool {
        if isScanning && drives.isEmpty { return true }
        guard let drive = selectedDrive else { return false }
        return probeTracker.isInFlight(driveID: drive.id) && !drive.media.deepProbeCompleted
    }

    var waitingForDriveRelease: Bool {
        guard let id = selectedDrive?.id else { return false }
        return DriveIOGate.shared.activeKind(for: id) == .stalledBurn
            || DriveIOGate.shared.waitingForRelease(driveID: id)
    }

    var canRetryDetection: Bool {
        !hasModalSheetOpen && !connectionUnstable && !isScanning && !isEjecting && !waitingForDriveRelease
    }

    private func invalidateConfirmation() {
        guard activeModal?.isConfirmationSheet == true else { return }
        if case .imageBurnConfirm(let pending) = activeModal, pending.boundTarget == nil { return }
        dismissNonRunningModal()
        showToast(L10n.tr("toast.disc_state_changed"))
    }

    private func invalidateDiscovery() {
        connectionGeneration = UUID()
        scanCancel?.cancel()
        scanCancel = nil
        isScanning = false
        scanAgain = false
        sawChangeDuringScan = false
        nextAutomaticScan = nil
        scanBypassCachePending = false
        hardwareDebounceTask?.cancel()
        hardwareDebounceTask = nil
        loadingTimerTask?.cancel()
        loadingDriveID = nil
        loadingTimedOut = false
        for task in activeDriveProbes.values { task.cancel() }
        activeDriveProbes.removeAll()
        probeSignatures.removeAll()
        probeTracker.reset()
        probeFailures.removeAll()
        trayCancel?.cancel()
        endTrayRequest()
        resetDiscDirectory()
    }

    private func invalidateMedia() {
        invalidateDiscovery()
        pendingRescanID = UUID()
        invalidateConfirmation()
        pendingUDFDeletes.removeAll()
        pendingMoves.removeAll()
        finalizeAppendSession = false
        resolveNameConflicts(nil)
        if isOperationRunning {
            needsPostOperationRefresh = true
            switch activeOperationKind {
            case .backupISO, .extractFiles, .clipboardCopy, .addFiles, .deleteFiles, .checkAndEject:
                cancelRunningOperation()
            default:
                if activeOperationKind?.hasCancellablePreflight == true,
                   activeCancelHandle?.cancelPreparation() == true {
                    cancelRunningOperation()
                }
            }
        }
    }

    private func driveDisconnected() {
        guard !shuttingDown else { return }
        if reconnectTask == nil {
            if !connectionUnstable { record(.disconnected) }
            connectionUnstable = true
            invalidateMedia()
        }
        guard !isSleeping else { return }
        reconnectTask?.cancel()
        let delay = reconnectDelay
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.reconnectTask = nil
            await self.refreshHardware(bypassCache: true)
        }
    }

    private var scanAgain = false
    private var scanBypassCachePending = false
    private var needsPostOperationRefresh = false
    private var pendingRescanID: UUID?
    private var loadingTimerTask: Task<Void, Never>?
    private var hardwareDebounceTask: Task<Void, Never>?
    private var activeDriveProbes: [String: Task<Void, Never>] = [:]
    private var probeTracker = PerDriveProbeTracker()
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var metadataRecalcGeneration: UInt64 = 0
    private var previousPresentDriveIDs: Set<String> = []
    private var terminationCompletionHandler: ((Bool) -> Void)?

    init(startMonitoring: Bool = true) {
        let defaults = startMonitoring ? UserDefaults.standard : nil
        preferences = defaults
        defaults?.register(defaults: [
            PreferenceKey.verifyAfterBurn: true,
            PreferenceKey.ejectAfterBurn: false,
            PreferenceKey.ignoreMacOSMetadata: true
        ])
        self.verifyAfterBurn = defaults?.bool(forKey: PreferenceKey.verifyAfterBurn) ?? true
        self.ejectAfterBurn = defaults?.bool(forKey: PreferenceKey.ejectAfterBurn) ?? false
        self.ignoreMacOSMetadata = defaults?.bool(forKey: PreferenceKey.ignoreMacOSMetadata) ?? true
        guard startMonitoring else {
            // A model created without monitoring must never start a real optical read.
            scanHardware = { _, _ in OpticalSnapshot() }
            probeHardware = { _, _ in throw OpticalReadWorker.Failure.unavailable }
            readDirectory = { _, _, _ in throw OpticalReadWorker.Failure.unavailable }
            runTray = { _, _, _ in throw OpticalReadWorker.Failure.unavailable }
            return
        }
        Self.sharedForLifecycle = self
        eventLogger = Logger(subsystem: "io.github.cnmmg.discdeck", category: "stability")
        record(.started)

        monitor.start(onDisconnect: { [weak self] in
            Task { @MainActor [weak self] in self?.driveDisconnected() }
        }, onRelease: { [weak self] in
            Task { @MainActor [weak self] in
                self?.record(.released)
                await self?.refreshHardware(bypassCache: true)
            }
        }) { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedHardwareRefresh()
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        sleepObserver = wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWillSleep()
            }
        }
        wakeObserver = wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemDidWake()
            }
        }

        Task.detached(priority: .background) {
            Self.pruneStaleClipboardCaches()
        }
    }

    // MARK: - Derived State (Single Source of Truth)

    var drives: [DriveInfo] {
        snapshot.drives
    }

    var selectedDrive: DriveInfo? {
        guard !connectionUnstable, scanFailure == nil, !isSleeping else { return nil }
        return drives.first { $0.id == selectedDriveID } ?? drives.first
    }

    // Views stay on the confirmed drive until the result is dismissed.
    // Validation and commands continue to use the live selectedDrive.
    var workspaceDrive: DriveInfo? {
        isOperationSheetPresented ? frozenDrive : selectedDrive
    }

    var liveDiscState: DiscState {
        DiscDiagnosisEngine.classify(drive: selectedDrive, snapshot: snapshot)
    }

    var isOperationSheetPresented: Bool {
        activeModal == .operationProgress
    }

    var isOperationRunning: Bool {
        isOperationSheetPresented && !activeOperationFinished
    }

    /// Freezes the underlying workspace state while an active burn/erase sheet is running.
    var discState: DiscState {
        if isOperationSheetPresented, let frozenDiscState {
            return frozenDiscState
        }
        return liveDiscState
    }

    var isHardwareOperationInProgress: Bool {
        (isOperationRunning && activeOperationKind?.isHardwareWrite == true) || DriveIOGate.shared.hasPendingFirmware
    }

    var hasModalSheetOpen: Bool {
        activeModal != nil
    }

    var isLiveUDFVATWritable: Bool {
        guard !isISOBuilderMode,
              liveDiscState == .windowsUDFVAT,
              let drive = selectedDrive,
              drive.media.supportsLiveUDFAppend else { return false }
        return drive.capabilities.canWrite(mediaType: drive.media.mediaType, mediaClass: drive.media.mediaClass)
    }

    /// Frozen companion to `discState` so the workspace view behind the active operation/error sheet
    /// never flickers from writable Live UDF mode to the read-only banner while the drive is busy or ejected.
    var effectiveIsLiveUDFVATWritable: Bool {
        if isOperationSheetPresented, let frozen = frozenIsLiveUDFVATWritable {
            return frozen
        }
        return isLiveUDFVATWritable
    }

    var recoveryPolicy: DiscRecoveryPolicy {
        guard let drive = selectedDrive else {
            return DiscRecoveryPolicy(media: MediaInfo(), canWriteDrive: false)
        }
        return DiscRecoveryPolicy(drive: drive)
    }

    var effectiveRecoveryPolicy: DiscRecoveryPolicy {
        if isOperationSheetPresented, let frozen = frozenRecoveryPolicy {
            return frozen
        }
        return recoveryPolicy
    }

    var effectiveRecoveryInfo: DiscRecoverySessionInfo? {
        workspaceDrive?.media.recoveryInfo
    }

    /// True when the inserted disc has recovered historical data and supports direct in-place revival
    /// with optional staged additions/deletes (S1/S2/S3). S4 (`.sealDamagedTrackOnly`) is intentionally excluded.
    var isRevivalStagingWorkspace: Bool {
        !isISOBuilderMode
            && selectedDrive?.media.recoveryInfo != nil
            && recoveryPolicy.canReviveInPlace
            && !recoveryPolicy.requiresIndependentSeal
    }

    var effectiveIsRevivalStagingWorkspace: Bool {
        !isISOBuilderMode
            && effectiveRecoveryInfo != nil
            && effectiveRecoveryPolicy.canReviveInPlace
            && !effectiveRecoveryPolicy.requiresIndependentSeal
    }

    var isRevivalUDFVATWorkspace: Bool {
        isRevivalStagingWorkspace && selectedDrive?.media.recoveryInfo?.filesystemKind == .udfVAT
    }

    var effectiveIsRevivalUDFVATWorkspace: Bool {
        effectiveIsRevivalStagingWorkspace && effectiveRecoveryInfo?.filesystemKind == .udfVAT
    }

    var isRevivalISOWorkspace: Bool {
        isRevivalStagingWorkspace && selectedDrive?.media.recoveryInfo?.filesystemKind == .iso9660
    }

    var canMarkUDFDeletes: Bool {
        isLiveUDFVATWritable || isRevivalUDFVATWorkspace
    }

    var effectiveCanMarkUDFDeletes: Bool {
        effectiveIsLiveUDFVATWritable || effectiveIsRevivalUDFVATWorkspace
    }

    var canFormatSelectedRewritableAsLiveUDF: Bool {
        guard !isISOBuilderMode, !hasModalSheetOpen, !isOperationRunning, !isSelectedDriveDeepProbePending,
              let drive = selectedDrive else { return false }
        return drive.media.state == .present
            && drive.media.supportsRewritableLiveUDFFormat
            && drive.capabilities.canWrite(mediaType: drive.media.mediaType, mediaClass: drive.media.mediaClass)
            && (drive.media.isBlank || (drive.media.deepProbeCompleted && !drive.media.latestSessionReadFailed && drive.media.recoveryInfo == nil))
    }

    var canEraseCurrentDisc: Bool {
        guard !hasModalSheetOpen, let drive = selectedDrive else { return false }
        return canEraseDiscIgnoringModal(drive)
    }

    func canEraseDiscIgnoringModal(_ drive: DriveInfo) -> Bool {
        guard !isISOBuilderMode, !isOperationRunning, !isSelectedDriveDeepProbePending,
              !drive.media.isBlank else {
            return false
        }
        return DiscRecoveryPolicy(drive: drive).canEraseDisc
    }

    var isSelectedDriveDeepProbePending: Bool {
        if isScanning || connectionUnstable || pendingRescanID != nil || selectedReadFailure != nil || isEjecting { return true }
        guard let drive = selectedDrive, drive.media.state == .present, !drive.media.isBlank else {
            return false
        }
        return !drive.media.deepProbeCompleted || probeTracker.isInFlight(driveID: drive.id)
    }

    var canAddFiles: Bool {
        guard !hasModalSheetOpen else { return false }
        if isISOBuilderMode { return true }
        guard visibleFilePane != nil else { return false }
        return canEditMountedFiles || discState.acceptsStagedFiles || isLiveUDFVATWritable || isRevivalStagingWorkspace
    }

    var canEjectCurrentDisc: Bool {
        guard !hasModalSheetOpen, !connectionUnstable, !isEjecting, !isScanning, pendingRescanID == nil,
              let drive = selectedDrive, DriveIOGate.shared.activeKind(for: drive.id) == nil else { return false }
        return drive.media.state == .present || drive.media.state == .unknown
            || (drive.media.state == .inTransition && loadingTimedOut)
    }

    var checksBeforeEject: Bool {
        !isISOBuilderMode && selectedReadFailure == nil && discState == .writableUDF
            && selectedDrive?.media.canCheckDVDExchange == true
    }

    var ejectActionLabel: String { checksBeforeEject ? L10n.tr("toolbar.check_and_eject") : L10n.tr("toolbar.eject") }

    func performPreferredEject() {
        guard !isISOBuilderMode else { return }
        if checksBeforeEject { checkAndEjectDVD() } else { ejectSelectedDrive() }
    }

    var canReadCurrentDiscFiles: Bool {
        !isEjecting && pendingRescanID == nil && selectedReadFailure == nil && !readingSelectedDrive
            && selectedDrive?.media.canBrowseFiles == true
    }

    var currentDiscEntries: [DiscFileEntry] {
        if !discBrowsePathComponents.isEmpty {
            return discSubdirectoryEntries
        }
        return workspaceDrive?.media.existingFiles ?? []
    }

    var currentDiscEntriesTotalCount: Int {
        if !discBrowsePathComponents.isEmpty {
            return discSubdirectoryTotalCount ?? discSubdirectoryEntries.count
        }
        let media = workspaceDrive?.media
        return media?.rawSessionEntryTotalCount ?? (media?.existingFiles.count ?? 0)
    }

    var selectedDiscEntries: [DiscFileEntry] {
        let lookup = Set(selectedDiscEntryIDs)
        return currentDiscEntries.filter { lookup.contains($0.id) }
    }

    var canCopySelection: Bool {
        guard !hasModalSheetOpen else { return false }
        switch visibleFilePane {
        case .stagedFiles: return !selectedStagedIDs.isEmpty
        case .discFiles: return canReadCurrentDiscFiles && !selectedDiscEntries.isEmpty
        case nil: return false
        }
    }

    var effectiveStagedItems: [StagedItem] {
        guard ignoreMacOSMetadata else { return stagedItems }
        return stagedItems.filter { !StagingPlanner.isMacOSMetadataJunk($0.name) }
    }

    var effectiveVolumeNameForDisplay: String {
        if isISOBuilderMode { return imageVolumeName }
        if !isISOBuilderMode,
           let recovered = workspaceDrive?.media.recoveryInfo?.recoveredVolumeName,
           !recovered.isEmpty {
            return recovered
        }
        if !isISOBuilderMode && (discState == .appendable || workspaceDrive?.media.recoveryInfo != nil),
           let existing = workspaceDrive?.media.bestDisplayVolumeName {
            return existing
        }
        return volumeName
    }

    var effectiveDiscStatusLabel: String {
        if effectiveRecoveryInfo != nil {
            if effectiveRecoveryPolicy.requiresIndependentSeal {
                return L10n.tr("disc_state.recovery.seal")
            }
            if effectiveRecoveryPolicy.canReviveInPlace {
                return L10n.tr("disc_state.recovery.revivable")
            }
            return L10n.tr("disc_state.recovery.earlier_only")
        }
        if discState == .windowsUDFVAT {
            return effectiveIsLiveUDFVATWritable ? L10n.tr("disc_state.vat.writable") : L10n.tr("disc_state.vat.readonly")
        }
        return discState.statusLabel
    }

    var sanitizedVolumeNamePreview: String {
        if !isISOBuilderMode && (effectiveBurnConfig.preset == .liveUDFVAT || selectedBlankModeUsesRewritableLiveUDF) {
            return StagingPlanner.sanitizeUDFVolumeName(effectiveVolumeNameForDisplay)
        }
        return StagingPlanner.sanitizeVolumeName(effectiveVolumeNameForDisplay)
    }

    var isVolumeNameLocked: Bool {
        !isISOBuilderMode && discState == .appendable && workspaceDrive?.media.bestDisplayVolumeName != nil
    }

    var isBlankRandomWritable: Bool {
        !isISOBuilderMode && discState == .blankWritable && (workspaceDrive?.media.isRandomWritableMedia == true)
    }

    var blankSupportsMultiSession: Bool {
        !isISOBuilderMode && discState == .blankWritable && (workspaceDrive?.media.supportsMultiSessionWhenBlank == true)
    }

    /// True when the active blank-disc choice initializes a rewritable disc into direct-RW Live UDF 2.01
    /// (DVD+RW / BD-RE / DVD-RAM / DVD-RW / CD-RW) instead of running `BurnEngine.burnStagedItems`.
    var selectedBlankModeUsesRewritableLiveUDF: Bool {
        guard !isISOBuilderMode, discState == .blankWritable,
              let media = workspaceDrive?.media, media.supportsRewritableLiveUDFFormat else {
            return false
        }
        if media.isRandomWritableMedia {
            return blankRewritableMode == .usbDriveMode
        }
        return blankSupportsMultiSession && blankWriteMode == .liveUDFVAT
    }

    var validatedRequestedSpeedKBps: Double? {
        guard let req = requestedSpeedKBps,
              let drive = selectedDrive,
              drive.burnSpeedOptions.contains(where: { abs($0.speedKBps - req) < 0.5 }) else {
            return nil
        }
        return req
    }

    var effectiveBurnConfig: BurnConfiguration {
        let activeItems = effectiveStagedItems
        let hasOversized = activeItems.contains { $0.recursiveMaxSingleFileBytes > StagingPlanner.iso9660MaxSingleFileBytes }
        let preset: BurnPreset
        let finalize: Bool

        if isISOBuilderMode {
            preset = .crossPlatformArchive
            finalize = true
        } else if effectiveIsRevivalUDFVATWorkspace {
            preset = .liveUDFVAT
            finalize = false
        } else if effectiveIsRevivalStagingWorkspace {
            preset = .crossPlatformAppendable
            finalize = false
        } else if effectiveIsLiveUDFVATWritable {
            preset = .liveUDFVAT
            finalize = finalizeAppendSession
        } else if discState == .appendable {
            preset = .crossPlatformAppendable
            finalize = finalizeAppendSession
        } else if !blankSupportsMultiSession {
            finalize = true
            preset = (finalizedUsesUDF || hasOversized) ? .crossPlatformArchive : .crossPlatformAppendable
        } else {
            switch blankWriteMode {
            case .liveUDFVAT:
                preset = .liveUDFVAT
                finalize = false
            case .isoMultiSession:
                finalize = hasOversized
                preset = hasOversized ? .crossPlatformArchive : .crossPlatformAppendable
            case .finalizedArchive:
                finalize = true
                preset = (finalizedUsesUDF || hasOversized) ? .crossPlatformArchive : .crossPlatformAppendable
            }
        }
        return BurnConfiguration(
            volumeName: effectiveVolumeNameForDisplay,
            preset: preset,
            finalizeDisc: finalize,
            verifyAfterBurn: verifyAfterBurn,
            ejectAfterBurn: ejectAfterBurn,
            ignoreMacOSMetadata: ignoreMacOSMetadata,
            requestedSpeed: validatedRequestedSpeedKBps,
            testBurnOnly: (isRevivalStagingWorkspace || recoveryPolicy.requiresIndependentSeal) ? false : testBurnOnly
        )
    }

    var effectiveTargetCapacityBytes: UInt64 {
        guard !isISOBuilderMode, let drive = workspaceDrive, drive.media.state == .present else { return 0 }
        return drive.media.availableWritableBytes
    }

    var effectiveMediaClass: OpticalMediaClass {
        guard !isISOBuilderMode, let drive = workspaceDrive, drive.media.state == .present else { return .dvd }
        return drive.media.mediaClass == .unknown ? .dvd : drive.media.mediaClass
    }

    var stagingSummary: StagingSummary {
        let isMultiSession = !isISOBuilderMode && !effectiveBurnConfig.finalizeDisc && !selectedBlankModeUsesRewritableLiveUDF
        let capacityBytes: UInt64
        if selectedBlankModeUsesRewritableLiveUDF, let media = workspaceDrive?.media {
            capacityBytes = max(media.totalCapacityBytes, max(media.overwritableBytes, media.availableWritableBytes))
        } else {
            capacityBytes = effectiveTargetCapacityBytes
        }
        return StagingPlanner.summarize(
            items: effectiveStagedItems,
            targetCapacityBytes: capacityBytes,
            mediaClass: effectiveMediaClass,
            isMultiSession: isMultiSession
        )
    }

    func changeSummary(_ summary: StagingSummary, includeDeletes: Bool, includeMoves: Bool) -> String {
        var changes: [String] = []
        if summary.itemCount > 0 {
            let amount = needsStagingMeasurement ? "" : L10n.fmt("summary.staged_amount_format", ByteFormatting.string(from: summary.payloadBytes))
            changes.append(L10n.fmt("summary.staged_format", Int64(summary.itemCount), amount))
        }
        if includeMoves && pendingVolumeName != nil {
            changes.append(L10n.tr("summary.rename_disc"))
        }
        if includeMoves && !pendingMoves.isEmpty {
            changes.append(L10n.fmt("summary.moves_format", Int64(pendingMoves.count)))
        }
        if includeDeletes && !pendingUDFDeletes.isEmpty {
            changes.append(L10n.fmt("summary.deletes_format", Int64(pendingUDFDeletes.count)))
        }
        return changes.joined(separator: " · ")
    }

    var missingSourceIDs: Set<UUID> {
        guard !unavailableSourceIDs.isEmpty else { return [] }
        return unavailableSourceIDs.intersection(effectiveStagedItems.map(\.id))
    }

    // No filesystem call belongs in a SwiftUI getter. Ignore a late result if
    // the list changes while a removable disk is being checked.
    func refreshSourcePresence() {
        presenceTask?.cancel()
        guard !stagedItems.isEmpty, !shuttingDown else {
            unavailableSourceIDs = []
            presenceTask = nil
            return
        }
        let items = stagedItems
        let exists = sourceExists
        presenceTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .utility) {
                var missing = Set<UUID>()
                for item in items {
                    if Task.isCancelled { break }
                    if let source = item.sourceURL, !exists(source) { missing.insert(item.id) }
                }
                return missing
            }
            let missing = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            self?.unavailableSourceIDs = missing
        }
    }

    var conflictingItemIDs: Set<UUID> {
        guard !isISOBuilderMode,
              (liveDiscState == .appendable || isRevivalISOWorkspace),
              let existing = selectedDrive?.media.existingFiles else {
            return []
        }
        return StagingPlanner.findTopLevelNameConflicts(items: effectiveStagedItems, existingFiles: existing)
    }

    var oversizedForCurrentModeIDs: Set<UUID> {
        guard !isISOBuilderMode, !effectiveBurnConfig.preset.includesUDF, !selectedBlankModeUsesRewritableLiveUDF else { return [] }
        return Set(effectiveStagedItems.compactMap { item in
            item.recursiveMaxSingleFileBytes > StagingPlanner.iso9660MaxSingleFileBytes ? item.id : nil
        })
    }

    var filteredOutTopLevelIDs: Set<UUID> {
        guard ignoreMacOSMetadata else { return [] }
        return Set(stagedItems.compactMap { StagingPlanner.isMacOSMetadataJunk($0.name) ? $0.id : nil })
    }

    var burnBlockingReason: String? {
        if !isISOBuilderMode && connectionUnstable { return L10n.tr("block.disconnected") }
        if isLiveUDFVATWritable && volumeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L10n.tr("block.empty_volume_name")
        }
        if isLiveUDFVATWritable && moveConflict { return L10n.tr("block.move_conflict") }
        let hasLiveUDFEdits = isLiveUDFVATWritable && hasPendingDiscEdits
        guard !stagedItems.isEmpty || hasLiveUDFEdits else { return nil }
        if let stagingSizeIssue { return stagingSizeIssue }
        if effectiveStagedItems.isEmpty && !hasLiveUDFEdits {
            return L10n.tr("block.all_ignored")
        }
        if !missingSourceIDs.isEmpty {
            return L10n.fmt("block.missing_sources_format", Int64(missingSourceIDs.count))
        }
        if !isISOBuilderMode {
            if liveDiscState == .appendable && !snapshot.toolchain.hasXorriso {
                return L10n.tr("block.missing_xorriso")
            }
            if !isLiveUDFVATWritable && !conflictingItemIDs.isEmpty {
                return L10n.fmt("block.name_conflicts_format", Int64(conflictingItemIDs.count))
            }
            if !oversizedForCurrentModeIDs.isEmpty {
                return L10n.tr("block.oversized_mode")
            }
            if stagingSummary.exceedsCapacity {
                return L10n.fmt("block.exceeds_capacity_format", ByteFormatting.string(from: stagingSummary.excessBytes))
            }
            if selectedBlankModeUsesRewritableLiveUDF,
               let formatBlock = formatLiveUDFBlockingReason(for: selectedDrive, includeStagedFiles: true) {
                return formatBlock
            }
        }
        return nil
    }

    /// A near-full blank disc can fit the same files without reserving another session.
    /// Allow a review, never change the user's choice or bypass validation at write time.
    var fitsOnlyWhenFinalized: Bool {
        guard blankSupportsMultiSession, !effectiveBurnConfig.finalizeDisc, !isBlankRandomWritable,
              stagingSizeIssue == nil, stagingSummary.exceedsCapacity, missingSourceIDs.isEmpty else { return false }
        return !StagingPlanner.summarize(items: effectiveStagedItems, targetCapacityBytes: effectiveTargetCapacityBytes,
                                         mediaClass: effectiveMediaClass, isMultiSession: false).exceedsCapacity
    }

    var canOpenBurnConfirm: Bool {
        guard !hasModalSheetOpen, !isISOBuilderMode, !isSelectedDriveDeepProbePending,
              burnBlockingReason == nil || fitsOnlyWhenFinalized else { return false }
        if isLiveUDFVATWritable {
            return !effectiveStagedItems.isEmpty || hasPendingDiscEdits
        }
        guard !stagedItems.isEmpty else { return false }
        return liveDiscState == .blankWritable || (liveDiscState == .appendable && snapshot.toolchain.hasXorriso)
    }

    var revivalBlockingReason: String? {
        guard !isISOBuilderMode, let drive = selectedDrive,
              let recovery = drive.media.recoveryInfo,
              recoveryPolicy.canReviveInPlace else {
            return nil
        }
        if case .sealDamagedTrackOnly = recovery.strategy {
            return nil
        }
        if let stagingSizeIssue { return stagingSizeIssue }
        if !missingSourceIDs.isEmpty {
            return L10n.fmt("block.missing_sources_format", Int64(missingSourceIDs.count))
        }
        if case .appendNewISOSession = recovery.strategy {
            if !snapshot.toolchain.hasXorriso {
                return L10n.tr("block.revive_missing_xorriso")
            }
            if !conflictingItemIDs.isEmpty {
                return L10n.fmt("block.name_conflicts_format", Int64(conflictingItemIDs.count))
            }
            if !oversizedForCurrentModeIDs.isEmpty {
                return L10n.tr("block.revive_oversized")
            }
        }
        if !effectiveStagedItems.isEmpty && stagingSummary.exceedsCapacity {
            return L10n.fmt("block.exceeds_capacity_format", ByteFormatting.string(from: stagingSummary.excessBytes))
        }
        return nil
    }

    var canOpenReviveConfirm: Bool {
        guard !hasModalSheetOpen, !isISOBuilderMode, !isOperationRunning, !isScanning, !isSelectedDriveDeepProbePending,
              let drive = selectedDrive,
              ConfirmedReviveTarget(drive: drive) != nil,
              revivalBlockingReason == nil else {
            return false
        }
        return true
    }

    var windowSubtitle: String {
        if isISOBuilderMode { return L10n.tr("common.save_to_mac") }
        if drives.count > 1 { return "" }
        return workspaceDrive?.name ?? ""
    }

    var isoCapacityHint: String {
        if pendingStagingTasks > 0 { return L10n.tr("staging.measuring") }
        if needsStagingMeasurement { return L10n.tr("staging.size_unconfirmed") }
        let items = effectiveStagedItems
        let bytes = stagingSummary.payloadBytes
        guard !items.isEmpty else { return L10n.tr("workspace.iso.empty_hint") }
        let formatted = ByteFormatting.string(from: bytes)
        return L10n.fmt("workspace.iso.summary_format", Int64(items.count), formatted)
    }

    // MARK: - Hardware Scanning, Debouncing & Sleep/Wake Lifecycle

    private func scheduleDebouncedHardwareRefresh() {
        // Coalesce the burst without moving its deadline forever. In particular
        // some drives send a continuous stream of identical status notifications.
        guard !isSleeping, !shuttingDown, reconnectTask == nil, hardwareDebounceTask == nil else { return }
        if isScanning {
            sawChangeDuringScan = true
            return
        }
        let now = ContinuousClock.now
        let deadline = max(now + .milliseconds(300), nextAutomaticScan ?? now)
        hardwareDebounceTask = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.hardwareDebounceTask = nil
            await self?.handleHardwareChangeEvent()
        }
    }

    private func handleSystemWillSleep() {
        guard !isSleeping, !shuttingDown else { return }
        record(.sleep)
        isSleeping = true
        reconnectTask?.cancel()
        reconnectTask = nil
        invalidateMedia()
        NotificationCenter.default.post(name: HardwareLifecycleNotifications.systemWillSleep, object: nil)
        // Proactively cancel non-hardware read/backup/export operations before sleep so no open optical I/O lingers.
        if isOperationRunning, activeOperationKind?.isHardwareWrite == false {
            cancelRunningOperation()
        }
    }

    private func handleSystemDidWake() {
        guard !shuttingDown else { return }
        record(.wake)
        isSleeping = false
        NotificationCenter.default.post(name: HardwareLifecycleNotifications.systemDidWake, object: nil)
        HardwareScanner.invalidateProbeCache()
        if isOperationRunning {
            needsPostOperationRefresh = true
        } else {
            hardwareDebounceTask?.cancel()
            hardwareDebounceTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                self?.hardwareDebounceTask = nil
                await self?.refreshHardware(bypassCache: true)
            }
        }
    }

    func registerPendingTermination(_ reply: @escaping (Bool) -> Void) {
        terminationCompletionHandler = reply
    }

    func clearPendingTermination() {
        terminationCompletionHandler = nil
    }

    /// Submit the stop request without blocking the main thread on DiscRecording.
    func forceAbortAndPrepareForTermination() {
        record(.forcedQuit)
        activeCancelHandle?.cancel()
        activeOperationFinished = true
        cleanupOnTerminate(enteringShutdown: true)
    }

    func cleanupOnTerminate(enteringShutdown: Bool = true) {
        shuttingDown = true
        stopProgressWatch()
        presenceTask?.cancel()
        cancelStaging()
        reconnectTask?.cancel()
        reconnectTask = nil
        invalidateDiscovery()
        monitor.stop()
        let wsCenter = NSWorkspace.shared.notificationCenter
        if let sleepObserver {
            wsCenter.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        if let wakeObserver {
            wsCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        if isOperationRunning {
            activeCancelHandle?.cancel()
        }
        endSleepActivity()
        SubprocessTracker.shared.terminateAll(enteringShutdown: enteringShutdown)

        // Clean up temporary clipboard cache unless Finder still holds our exact pasteboard payload.
        let keepCurrentClipboard = (lastClipboardPasteboardChangeCount != nil
            && NSPasteboard.general.changeCount == lastClipboardPasteboardChangeCount)
        if !keepCurrentClipboard {
            let expired = Array(clipboardCacheSessions.values)
            DispatchQueue.global(qos: .utility).async {
                for url in expired { try? FileManager.default.removeItem(at: url) }
            }
            clipboardCacheSessions.removeAll()
        }
    }

    private func handleHardwareChangeEvent() async {
        if isScanning || (nextAutomaticScan.map { .now < $0 } ?? false) {
            scheduleDebouncedHardwareRefresh()
            return
        }
        if isOperationRunning {
            needsPostOperationRefresh = true
            return
        }
        await refreshHardware(bypassCache: false)
    }

    // Discovery and each deep probe have independent timeouts. Cancellation invalidates
    // ownership before a stale worker can publish, even if a new drive reuses a BSD name.
    func refreshHardware(bypassCache: Bool = false) async {
        guard !isSleeping, !shuttingDown, reconnectTask == nil else { return }
        guard !isOperationRunning else {
            needsPostOperationRefresh = true
            return
        }
        guard !isScanning else {
            scanAgain = true
            if bypassCache { scanBypassCachePending = true }
            return
        }
        // This scan also services changes queued before it began.
        hardwareDebounceTask?.cancel()
        hardwareDebounceTask = nil
        if bypassCache { refreshSourcePresence() }
        let generation = connectionGeneration
        let cancel = OperationCancelHandle()
        scanCancel = cancel
        isScanning = true
        defer {
            if scanCancel === cancel {
                scanCancel = nil
                isScanning = false
                if sawChangeDuringScan {
                    sawChangeDuringScan = false
                    scheduleDebouncedHardwareRefresh()
                }
            }
        }

        var shouldBypass = bypassCache
        repeat {
            scanAgain = false
            sawChangeDuringScan = false
            let rescanID = pendingRescanID
            let useBypass = shouldBypass || scanBypassCachePending || rescanID != nil
            scanBypassCachePending = false
            shouldBypass = false
            let fastSnapshot: OpticalSnapshot
            do {
                fastSnapshot = try await scanHardware(useBypass, cancel)
                guard Set(fastSnapshot.drives.map(\.id)).count == fastSnapshot.drives.count else {
                    throw OpticalReadWorker.Failure.invalidResult
                }
            } catch {
                guard generation == connectionGeneration, !Task.isCancelled else { return }
                if isOperationRunning {
                    needsPostOperationRefresh = true
                    return
                }
                invalidateMedia()
                connectionUnstable = false
                scanFailure = error.localizedDescription
                record((error as? OpticalReadWorker.Failure) == .timeout ? .scanTimedOut : .discoveryFailed)
                nextAutomaticScan = .now + .seconds(10)
                if case BurnEngineError.driveBusy = error {
                    DriveIOGate.shared.notifyWhenReleased(driveID: OpticalReadWorker.discoveryLeaseID)
                }
                snapshot.drives = []
                return
            }
            guard generation == connectionGeneration, !Task.isCancelled else { return }
            if isOperationRunning {
                needsPostOperationRefresh = true
                return
            }
            if rescanID != pendingRescanID {
                scanAgain = true
                continue
            }
            applyDiscovery(fastSnapshot, bypassCache: useBypass)
            // Keep an idle interval even when a slow scan produces new device
            // notifications itself. Explicit refresh and wake still run immediately.
            nextAutomaticScan = .now + .seconds(1)
        } while scanAgain
    }

    private func applyDiscovery(_ incoming: OpticalSnapshot, bypassCache: Bool) {
        let previousSelected = selectedDriveID
        let previous = snapshot
        var fresh = incoming
        let hasXorriso = fresh.toolchain.hasXorriso
        let candidates = Set(fresh.drives.filter { $0.media.state == .present && !$0.media.isBlank }.map(\.id))
        for id in Array(activeDriveProbes.keys) where !candidates.contains(id) {
            probeTracker.invalidate(driveID: id)
            activeDriveProbes.removeValue(forKey: id)?.cancel()
            probeSignatures.removeValue(forKey: id)
        }
        probeFailures = probeFailures.filter { candidates.contains($0.key) }
        if let old = previous.drives.first(where: { $0.id == previousSelected }) {
            let new = fresh.drives.first { $0.id == old.id }
            if new.map({ DiscProbeFingerprint(drive: $0, hasXorriso: hasXorriso) })
                != DiscProbeFingerprint(drive: old, hasXorriso: hasXorriso) {
                invalidateConfirmation()
            }
        }
        var toProbe: [DriveInfo] = []
        for index in fresh.drives.indices {
            let drive = fresh.drives[index]
            guard candidates.contains(drive.id) else { continue }
            let signature = DiscProbeFingerprint(drive: drive, hasXorriso: hasXorriso)
            if !bypassCache, probeFailures[drive.id]?.0 == signature { continue }
            probeFailures.removeValue(forKey: drive.id)
            if !bypassCache, drive.media.registryEntryID != nil,
               let old = previous.drives.first(where: { $0.id == drive.id }),
               old.media.deepProbeCompleted, !old.media.latestSessionReadFailed || old.media.recoveryInfo != nil,
               DiscProbeFingerprint(drive: old, hasXorriso: previous.toolchain.hasXorriso) == signature {
                fresh.drives[index].media = old.media
            } else if bypassCache || !drive.media.deepProbeCompleted {
                toProbe.append(drive)
            }
        }

        if connectionUnstable || scanFailure != nil { record(.discovered) }
        pendingRescanID = nil
        scanFailure = nil
        connectionUnstable = false
        snapshot = fresh
        syncSelectedDrive(previousSelected: previousSelected)
        reconcileDiscBrowserContext()
        reconcileSpeedAndTestSelection()
        bindImageBurnTargetIfWaiting()
        updateLoadingTimeoutTimer()
        reconcileOversizedRule()
        for drive in toProbe { launchPerDriveProbeIfIdle(drive: drive, bypassCache: bypassCache) }
    }

    private func launchPerDriveProbeIfIdle(drive: DriveInfo, bypassCache: Bool) {
        let driveID = drive.id
        guard DriveIOGate.shared.activeKind(for: driveID) != .stalledBurn,
              !DriveIOGate.shared.waitingForRelease(driveID: driveID) else { return }
        let hasXorriso = snapshot.toolchain.hasXorriso
        let signature = DiscProbeFingerprint(drive: drive, hasXorriso: hasXorriso)
        let replaced = probeSignatures[driveID].map { $0 != signature } ?? false
        guard let ticket = probeTracker.requestProbe(driveID: driveID, bypassCache: bypassCache || replaced) else {
            if replaced { activeDriveProbes[driveID]?.cancel() }
            return
        }
        let generation = connectionGeneration
        let reader = probeHardware
        probeSignatures[driveID] = signature
        activeDriveProbes[driveID] = Task { [weak self] in
            let result: Result<MediaInfo, Error>
            do {
                try Task.checkCancellation()
                let media = try await reader(drive, hasXorriso)
                var actual = drive
                actual.media = media
                guard DiscProbeFingerprint(drive: actual, hasXorriso: hasXorriso) == signature else {
                    throw OpticalReadWorker.Failure.mediaChanged
                }
                result = .success(media)
            } catch {
                result = .failure(error)
            }
            guard let self, self.connectionGeneration == generation else { return }
            let decision = self.probeTracker.completeProbe(ticket)
            guard decision.needsFollowUpBypassRescan || decision.shouldApplyResult else { return }
            self.activeDriveProbes.removeValue(forKey: driveID)
            self.probeSignatures.removeValue(forKey: driveID)
            guard !self.connectionUnstable, self.pendingRescanID == nil,
                  let idx = self.snapshot.drives.firstIndex(where: { $0.id == driveID }) else { return }
            let current = self.snapshot.drives[idx]
            if self.isOperationRunning && self.frozenDrive?.id == driveID {
                self.needsPostOperationRefresh = true
                return
            }
            if decision.needsFollowUpBypassRescan {
                self.launchPerDriveProbeIfIdle(drive: current, bypassCache: true)
                return
            }
            guard !Task.isCancelled,
                  DiscProbeFingerprint(drive: current, hasXorriso: self.snapshot.toolchain.hasXorriso) == signature else { return }
            switch result {
            case .success(let media):
                self.snapshot.drives[idx].media = media
                if !media.deepProbeCompleted && !media.canBrowseFiles {
                    self.record(.probeFailed)
                    self.probeFailures[driveID] = (signature, L10n.tr("block.probe_failed_empty"))
                }
            case .failure(let error):
                self.record((error as? OpticalReadWorker.Failure) == .timeout ? .probeTimedOut : .probeFailed)
                if case BurnEngineError.driveBusy = error {
                    DriveIOGate.shared.notifyWhenReleased(driveID: driveID)
                }
                self.probeFailures[driveID] = (signature, error.localizedDescription)
                if self.selectedDriveID == driveID { self.invalidateConfirmation() }
            }
            self.reconcileDiscBrowserContext()
            self.reconcileSpeedAndTestSelection()
            self.reconcileOversizedRule()
            // Refresh an open writable folder only after its drive's probe has
            // returned. Starting a second read at import completion races it.
            if case .success = result, self.selectedDriveID == driveID,
               !self.discBrowsePathComponents.isEmpty, !self.isLoadingDiscSubdirectory,
               !self.hasModalSheetOpen, self.selectedReadFailure == nil,
               let drive = self.selectedDrive, drive.canEditMountedFiles {
                self.loadDiscDirectory(components: self.discBrowsePathComponents, on: drive)
            }
        }
    }

    func selectDrive(id: String?) {
        guard !hasModalSheetOpen, !isOperationRunning, let id, id != selectedDriveID,
              drives.contains(where: { $0.id == id }) else { return }
        selectedDriveID = id
        pendingUDFDeletes.removeAll()
        pendingMoves.removeAll()
        finalizeAppendSession = false
        reconcileDiscBrowserContext()
        reconcileSpeedAndTestSelection()
        updateLoadingTimeoutTimer()
        reconcileOversizedRule()
    }

    private func syncSelectedDrive(previousSelected: String?) {
        let currentPresentIDs = Set(
            drives.filter { $0.media.state == .present || $0.media.state == .inTransition }.map(\.id)
        )
        let newlyInserted = currentPresentIDs.subtracting(previousPresentDriveIDs)
        previousPresentDriveIDs = currentPresentIDs

        // NEVER steal selectedDriveID while a confirmation sheet is open (prevents burning the wrong drive on Return!).
        let isConfirmOpen = activeModal?.isConfirmationSheet == true || isOperationSheetPresented
        if !isConfirmOpen, let insertedID = drives.first(where: { newlyInserted.contains($0.id) })?.id {
            selectedDriveID = insertedID
            return
        }
        if let previousSelected, drives.contains(where: { $0.id == previousSelected }) {
            selectedDriveID = previousSelected
            return
        }
        if !isConfirmOpen {
            selectedDriveID = drives.first?.id
        }
    }

    /// Returns `true` when the active Live UDF sync will write directly through user-space SCSI MMC
    /// onto an open incremental packet track (where speed override & hardware test write are not supported).
    func isOpenPacketMMCPath(for drive: DriveInfo?) -> Bool {
        guard let drive, drive.media.supportsLiveUDFAppend else { return false }
        return StagingPlanner.resolveActiveUDFSessionGeometry(from: drive.media.tracks)?.isOpenPacketTrack == true
    }

    func isSCSIRevivalPath(for strategy: DiscRevivalStrategy) -> Bool {
        switch strategy {
        case .appendOpenPacketUDFVAT, .sealDamagedTrackOnly:
            return true
        case .appendNewUDFVATSession, .appendNewISOSession, .readOnlyOnly:
            return false
        }
    }

    private func reconcileSpeedAndTestSelection() {
        let scsiRevival = selectedDrive?.media.recoveryInfo.map { isSCSIRevivalPath(for: $0.strategy) } ?? false
        let openPacketMMC = isOpenPacketMMCPath(for: selectedDrive) || scsiRevival
        if openPacketMMC {
            requestedSpeedKBps = nil
        } else if let req = requestedSpeedKBps {
            let stillValid = selectedDrive?.burnSpeedOptions.contains(where: { abs($0.speedKBps - req) < 0.5 }) ?? false
            if !stillValid {
                requestedSpeedKBps = nil
            }
        }
        // NEVER silently flip testBurnOnly from true -> false while a confirmation sheet is open!
        // Instead, the confirm sheet checks target validity and requires explicit re-confirmation.
        if activeModal?.isConfirmationSheet != true {
            if testBurnOnly && (openPacketMMC || selectedBlankModeUsesRewritableLiveUDF || selectedDrive?.supportsHardwareTestWriteForCurrentMedia != true) {
                testBurnOnly = false
            }
        }
    }

    /// If ImageBurnConfirmSheet opened before any blank disc was inserted, bind the first blank writable disc once it arrives.
    private func bindImageBurnTargetIfWaiting() {
        guard case .imageBurnConfirm(var pending) = activeModal,
              pending.boundTarget == nil,
              let drive = selectedDrive,
              liveDiscState == .blankWritable else {
            return
        }
        pending.boundTarget = ConfirmedBurnTarget(drive: drive)
        activeModal = .imageBurnConfirm(pending)
    }

    private func updateLoadingTimeoutTimer() {
        let driveID = liveDiscState == .loading ? selectedDrive?.id : nil
        guard driveID != loadingDriveID else { return }
        loadingTimerTask?.cancel()
        loadingTimedOut = false
        loadingDriveID = driveID
        guard let driveID else { return }
        let delay = loadingDelay
        loadingTimerTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.loadingDriveID == driveID,
                  self.liveDiscState == .loading else { return }
            self.loadingTimedOut = true
            self.record(.loading)
        }
    }

    // MARK: - Mode Switching & Sheet Openers

    func enterISOBuilderMode() {
        guard !hasModalSheetOpen else { return }
        isISOBuilderMode = true
    }

    func exitISOBuilderMode() {
        guard !hasModalSheetOpen else { return }
        isISOBuilderMode = false
        reconcileOversizedRule()
    }

    func openTechnicalDetails() {
        guard !hasModalSheetOpen else { return }
        activeModal = .technicalDetails
    }

    func openUserGuide() {
        guard !hasModalSheetOpen else { return }
        activeModal = .userGuide
    }

    func openXorrisoGuide() {
        guard !hasModalSheetOpen else { return }
        activeModal = .xorrisoGuide
    }

    func dismissNonRunningModal() {
        guard !isOperationRunning else { return }
        if activeModal == .operationProgress {
            dismissOperationSheet()
            return
        }
        finalizeAppendSession = false
        activeModal = nil
    }

    // MARK: - Staging Operations

    func pickFilesToStage() {
        guard canAddFiles else { return }
        let target = canEditMountedFiles ? selectedDrive.map(ConfirmedBurnTarget.init) : nil
        let folder = discBrowsePathComponents
        let panel = NSOpenPanel()
        panel.title = target != nil ? L10n.tr("panel.pick_write.title") : L10n.tr("panel.pick_stage.title")
        panel.prompt = target != nil ? L10n.tr("panel.pick_write.prompt") : L10n.tr("panel.pick_stage.prompt")
        if target != nil { panel.message = L10n.tr("panel.pick_write.message") }
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        guard target == (canEditMountedFiles ? selectedDrive.map(ConfirmedBurnTarget.init) : nil),
              folder == discBrowsePathComponents else {
            showToast(L10n.tr("toast.target_changed_reselect"))
            return
        }
        handleIncomingURLs(panel.urls)
    }

    func handleIncomingURLs(_ urls: [URL]) {
        guard canAddFiles, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return }
        if canEditMountedFiles, let drive = selectedDrive {
            activeModal = .importFiles(PendingDiscImport(drive: drive, folder: discBrowsePathComponents, urls: urls,
                                                       ignoreMacOSMetadata: ignoreMacOSMetadata))
            return
        }
        if !isISOBuilderMode,
           discState == .blankWritable,
           urls.count == 1,
           let first = urls.first,
           Self.isDiscImageURL(first) {
            activeModal = .imageChoice(first)
            return
        }
        addStagedURLs(urls)
    }

    func chooseImage(_ url: URL, asDisc: Bool) {
        guard case .imageChoice(url) = activeModal else { return }
        activeModal = nil
        if asDisc { prepareImageBurnConfirmation(for: url) }
        else { addStagedURLs([url]) }
    }

    func confirmedImportDrive(_ request: PendingDiscImport) -> DriveInfo? {
        guard case .importFiles(request) = activeModal, !isISOBuilderMode, !isLoadingDiscSubdirectory,
              discBrowsePathComponents == request.folder, !request.urls.isEmpty,
              let drive = driveMatchingConfirmedTarget(request.target), drive.canEditMountedFiles,
              request.mountPoint != nil, request.mountPoint == drive.media.volumePath,
              request.volume == (drive.media.bestDisplayVolumeName ?? drive.media.mediaType ?? L10n.tr("common.disc"))
        else { return nil }
        return drive
    }

    func previewDiscImport(_ request: PendingDiscImport) async throws -> MountedImportPreview {
        guard case .importFiles(request) = activeModal else { throw CancellationError() }
        let cancel = OperationCancelHandle()
        let entries = currentDiscEntries
        let preview = try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                try MountedImportPreview(urls: request.urls, existingNames: entries.map(\.name),
                                         ignoreMacOSMetadata: request.ignoreMacOSMetadata, cancel: cancel)
            }.value
        } onCancel: { cancel.cancel() }
        try Task.checkCancellation()
        guard case .importFiles(request) = activeModal else { throw CancellationError() }
        return preview
    }

    func confirmDiscImport(_ request: PendingDiscImport, preview: MountedImportPreview) {
        guard let drive = confirmedImportDrive(request), !preview.names.isEmpty else { return }
        addMountedFiles(request, preview: preview, to: drive)
    }

    func addStagedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let ignoreJunk = ignoreMacOSMetadata
        let droppedWhileInSubfolder = hasIncrementalPanes && showingDiscFiles && !discBrowsePathComponents.isEmpty
        let id = UUID()
        let cancel = OperationCancelHandle()
        stagingJobs[id] = cancel
        Task {
            defer { stagingJobs.removeValue(forKey: id) }
            let result: (added: [StagedItem], failures: Int, examples: [String]) = await Task.detached(priority: .userInitiated) {
                var built: [StagedItem] = []
                var failures = 0
                var examples: [String] = []
                for url in urls {
                    if cancel.isCancelled { break }
                    do {
                        if let item = try StagingPlanner.makeStagedItem(from: url, ignoreMacOSMetadata: ignoreJunk,
                                                                       cancelHandle: cancel) {
                            built.append(item)
                        }
                    } catch {
                        failures += 1
                        if examples.count < 3 {
                            let line = error.localizedDescription.split(whereSeparator: \.isNewline).joined(separator: " ")
                            examples.append(line.count > 80 ? String(line.prefix(79)) + "…" : line)
                        }
                    }
                }
                return (built, failures, examples)
            }.value

            guard !cancel.isCancelled, stagingJobs[id] != nil else { return }
            var allocator = StagingPlanner.NameAllocator(existingNames: stagedItems.lazy.map(\.name))
            var additions: [StagedItem] = []
            for var item in result.added {
                if ignoreMacOSMetadata && StagingPlanner.isMacOSMetadataJunk(item.name) { continue }
                item.name = allocator.reserve(item.name)
                additions.append(item)
            }
            stagedItems.append(contentsOf: additions)
            if hasIncrementalPanes && !additions.isEmpty { incrementalPane = .stagedFiles }
            if ignoreJunk != ignoreMacOSMetadata { recalculateStagedItemsForMetadataChange() }
            reconcileOversizedRule()
            let skipped = urls.count - additions.count - result.failures
            let skippedNotice = L10n.fmt("toast.skipped_hidden_format", Int64(skipped))
            if result.failures > 0 {
                var lines = result.examples
                if result.failures > lines.count { lines.append(L10n.fmt("alert.add_failed.more_format", Int64(result.failures - lines.count))) }
                if skipped > 0 { lines.append(skippedNotice) }
                lines.append(L10n.tr("alert.add_failed.footer"))
                showInfoAlert(title: L10n.fmt("alert.add_failed.title_format", Int64(result.failures)), message: lines.joined(separator: "\n"))
            } else if skipped > 0 {
                showToast(skippedNotice)
            } else if droppedWhileInSubfolder && !additions.isEmpty {
                showToast(isLiveUDFVATWritable
                          ? L10n.tr("toast.dropped_root_vat")
                          : L10n.tr("toast.dropped_root_append"))
            }
        }
    }

    /// Re-measures all source-backed staged items when `ignoreMacOSMetadata` changes so capacity and >4 GiB checks stay accurate.
    private func recalculateStagedItemsForMetadataChange() {
        if let old = metadataJobID {
            stagingJobs.removeValue(forKey: old)?.cancel()
            metadataJobID = nil
        }
        let snapshotItems = stagedItems.compactMap { item -> (UUID, URL)? in
            guard let url = item.sourceURL else { return nil }
            return (item.id, url)
        }
        unmeasuredStagedIDs = Set(snapshotItems.map { $0.0 })
        guard !snapshotItems.isEmpty else { return }
        let ignoreJunk = ignoreMacOSMetadata
        metadataRecalcGeneration &+= 1
        let gen = metadataRecalcGeneration
        let id = UUID()
        let cancel = OperationCancelHandle()
        metadataJobID = id
        stagingJobs[id] = cancel
        Task {
            defer {
                stagingJobs.removeValue(forKey: id)
                if metadataJobID == id { metadataJobID = nil }
            }
            guard !cancel.isCancelled else { return }
            let updatedStats: [UUID: (UInt64, UInt64)] = await Task.detached(priority: .userInitiated) {
                var map: [UUID: (UInt64, UInt64)] = [:]
                for (id, url) in snapshotItems {
                    if cancel.isCancelled { break }
                    map[id] = StagingPlanner.measureStats(at: url, ignoreMacOSMetadata: ignoreJunk, cancelHandle: cancel)
                }
                return map
            }.value
            guard !cancel.isCancelled, gen == metadataRecalcGeneration else { return }
            var updated = stagedItems
            for idx in updated.indices {
                if let stats = updatedStats[updated[idx].id] {
                    updated[idx].sizeBytes = stats.0
                    updated[idx].maxSingleFileBytes = stats.1
                }
            }
            unmeasuredStagedIDs.removeAll()
            stagedItems = updated
            reconcileOversizedRule()
        }
    }

    func retryStagingMeasurement() {
        guard needsStagingMeasurement, pendingStagingTasks == 0, !isOperationRunning else { return }
        recalculateStagedItemsForMetadataChange()
    }

    func pasteFilesFromClipboardIfAppropriate() -> Bool {
        guard canAddFiles else { return false }
        if NSApp?.keyWindow?.firstResponder is NSTextView { return false }
        let pasteboard = NSPasteboard.general
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL]) ?? []

        if !urls.isEmpty {
            handleIncomingURLs(urls)
            return true
        }
        showToast(L10n.tr("toast.copy_files_first"))
        return true
    }

    func removeStagedItems(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        stagedItems.removeAll { ids.contains($0.id) }
        selectedStagedIDs.subtract(ids)
        reconcileOversizedRule()
    }

    func removeSelectedStagedItems() {
        removeStagedItems(selectedStagedIDs)
    }

    func cancelStaging() {
        for job in stagingJobs.values { job.cancel() }
        stagingJobs.removeAll()
        metadataJobID = nil
        metadataRecalcGeneration &+= 1
    }

    func clearStagedItems() {
        cancelStaging()
        stagedItems.removeAll()
        selectedStagedIDs.removeAll()
        reconcileOversizedRule()
    }

    func setBlankWriteMode(_ mode: BlankWriteMode) {
        if mode == .isoMultiSession && stagingSummary.hasOversizedSingleFileForISO9660 {
            let usbTitle = BlankWriteMode.liveUDFVAT.displayTitle(for: selectedDrive?.media)
            showToast(L10n.fmt("toast.oversized_mode_hint_format", usbTitle))
            return
        }
        blankWriteMode = mode
        if selectedBlankModeUsesRewritableLiveUDF {
            testBurnOnly = false
        }
        // A click on the already selected option counts as an explicit choice.
        autoSwitchedToFinalizeForLargeFile = false
    }

    func setBlankRewritableMode(_ mode: BlankRewritableMode) {
        blankRewritableMode = mode
        if mode == .usbDriveMode {
            testBurnOnly = false
        }
    }

    private func reconcileOversizedRule() {
        guard !needsStagingMeasurement else { return }
        let hasOversized = effectiveStagedItems.contains { $0.recursiveMaxSingleFileBytes > StagingPlanner.iso9660MaxSingleFileBytes }
        if !hasOversized {
            if autoSwitchedToFinalizeForLargeFile && blankWriteMode == .finalizedArchive {
                blankWriteMode = .isoMultiSession
            }
            autoSwitchedToFinalizeForLargeFile = false
            return
        }
        if !isISOBuilderMode && liveDiscState == .blankWritable {
            // Live UDF 2.01 + VAT natively supports files > 4 GB; only ISO multi-session needs auto-switch.
            if blankWriteMode == .isoMultiSession && blankSupportsMultiSession {
                blankWriteMode = .finalizedArchive
                autoSwitchedToFinalizeForLargeFile = true
            }
            if blankWriteMode == .finalizedArchive {
                finalizedUsesUDF = true
            }
        }
    }

    var canEditMountedFiles: Bool {
        !isISOBuilderMode && !hasModalSheetOpen && !isEjecting && !isScanning
            && !isLoadingDiscSubdirectory && !isSelectedDriveDeepProbePending
            && selectedDrive?.canEditMountedFiles == true
    }

    private func addMountedFiles(_ request: PendingDiscImport, preview: MountedImportPreview, to drive: DriveInfo) {
        let (opID, cancel) = beginOperation(kind: .addFiles, phase: L10n.tr("progress.prepare_files"),
                                          message: L10n.tr("progress.check_names_space"))
        Task {
            do {
                let added = try await Task.detached(priority: .userInitiated) { [weak self] in
                    try BurnEngine.addMountedFiles(drive: drive, urls: request.urls, directory: request.folder.joined(separator: "/"),
                                                  ignoreMacOSMetadata: request.ignoreMacOSMetadata, expected: preview,
                                                  cancelHandle: cancel) { [weak self] update in
                        Task { @MainActor [weak self] in
                            self?.receiveProgressUpdate(update, for: opID)
                        }
                    }
                }.value
                guard activeOperationID == opID, !activeOperationFinished else { return }
                selectedDiscEntryIDs = []
                finishOperation(for: opID, update: OperationUpdate(
                    phase: L10n.fmt("progress.added_count_format", Int64(added.count)), fractionCompleted: 1, message: "",
                    isFinished: true, canCancel: false), burnedItemIDsToRemove: nil)
                dismissOperationSheet()
                let message = added.count == 1 ? L10n.fmt("toast.added_one_format", added[0]) : L10n.fmt("toast.added_many_format", Int64(added.count))
                showToast(message)
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    func requestMountedDeletion(_ entries: [DiscFileEntry]) {
        guard canEditMountedFiles, !entries.isEmpty, let drive = selectedDrive else { return }
        activeModal = .deleteConfirm(ConfirmedBurnTarget(drive: drive), entries)
    }

    func confirmedDeletionDrive(_ target: ConfirmedBurnTarget, entries: [DiscFileEntry]) -> DriveInfo? {
        guard case .deleteConfirm(target, entries) = activeModal,
              !isScanning, !isSelectedDriveDeepProbePending, !isEjecting,
              let drive = driveMatchingConfirmedTarget(target), selectedDrive?.id == drive.id,
              drive.canDeleteMountedFiles, !entries.isEmpty else { return nil }
        let current = currentDiscEntries
        return entries.allSatisfy(current.contains) ? drive : nil
    }

    func deleteMountedFiles(_ target: ConfirmedBurnTarget, entries: [DiscFileEntry]) {
        guard let drive = confirmedDeletionDrive(target, entries: entries) else { return }
        let (opID, cancel) = beginOperation(kind: .deleteFiles, phase: L10n.tr("progress.deleting"),
                                       message: L10n.tr("status.keep_connected"), canCancel: false)
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try BurnEngine.deleteMountedFiles(drive: drive, entries: entries, cancelHandle: cancel)
                }.value
                guard activeOperationID == opID, !activeOperationFinished else { return }
                selectedDiscEntryIDs = []
                if let index = snapshot.drives.firstIndex(where: { target.matches($0) }) {
                    let removed = Set(entries.map(\.id))
                    if discBrowsePathComponents.isEmpty {
                        snapshot.drives[index].media.existingFiles.removeAll { removed.contains($0.id) }
                    } else {
                        discSubdirectoryEntries.removeAll { removed.contains($0.id) }
                        discSubdirectoryTotalCount = discSubdirectoryEntries.count
                    }
                }
                finishOperation(for: opID, update: OperationUpdate(
                    phase: L10n.fmt("progress.deleted_count_format", Int64(entries.count)), fractionCompleted: 1, message: "",
                    isFinished: true, canCancel: false), burnedItemIDsToRemove: nil)
                dismissOperationSheet()
                showToast(L10n.fmt("toast.deleted_many_format", Int64(entries.count)))
            } catch {
                guard activeOperationID == opID, !activeOperationFinished else { return }
                resetDiscDirectory()
                failOperation(for: opID, error: error)
            }
        }
    }

    func togglePendingUDFDelete(for entry: DiscFileEntry) {
        guard canMarkUDFDeletes else { return }
        if pendingUDFDeletes.contains(entry.relativePath) {
            pendingUDFDeletes.remove(entry.relativePath)
        } else {
            pendingUDFDeletes.insert(entry.relativePath)
        }
    }

    func clearPendingUDFDeletes() {
        pendingUDFDeletes.removeAll()
    }

    // MARK: - Hardware Tray & Finder Controls (Non-Blocking Off-Main Eject)

    func openTraySelectedDrive() {
        guard !hasModalSheetOpen, !isEjecting, !isScanning, pendingRescanID == nil,
              let drive = selectedDrive, drive.media.state == .none,
              DriveIOGate.shared.activeKind(for: drive.id) == nil else { return }
        beginTrayRequest(drive: drive, open: true)
    }

    private func beginTrayRequest(drive: DriveInfo, open: Bool) {
        let cancel = OperationCancelHandle()
        let delay = trayDelay
        trayCancel = cancel
        isEjecting = true
        trayTimeout = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.trayCancel === cancel else { return }
            self.record(.trayTimedOut)
            cancel.cancel()
            DriveIOGate.shared.notifyWhenReleased(driveID: drive.id)
            self.endTrayRequest()
            self.showInfoAlert(title: L10n.tr("alert.eject_unconfirmed.title"), message: L10n.tr("alert.eject_unconfirmed.message"))
        }
        let perform = runTray
        Task { [weak self] in
            do {
                try await perform(drive, open, cancel)
                guard let self, self.trayCancel === cancel else { return }
                self.endTrayRequest()
                self.pendingRescanID = UUID()
                await self.refreshHardware(bypassCache: true)
            } catch {
                guard let self, self.trayCancel === cancel else { return }
                self.endTrayRequest()
                self.showError(error)
                await self.refreshHardware(bypassCache: true)
            }
        }
    }

    private func endTrayRequest() {
        trayTimeout?.cancel()
        trayTimeout = nil
        trayCancel = nil
        isEjecting = false
    }

    func checkAndEjectDVD() {
        guard canEjectCurrentDisc, let drive = selectedDrive, drive.media.canCheckDVDExchange else { return }
        let (opID, cancel) = beginOperation(
            kind: .checkAndEject, phase: L10n.tr("progress.check_eject.phase"),
            message: L10n.tr("progress.check_eject.msg"), canCancel: false)
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try BurnEngine.checkAndEjectDVD(drive, cancelHandle: cancel)
                }.value
                finishOperation(for: opID, update: OperationUpdate(
                    phase: L10n.tr("progress.check_eject.done_phase"), fractionCompleted: 1,
                    message: L10n.tr("progress.check_eject.done_msg"), isFinished: true,
                    canCancel: false), burnedItemIDsToRemove: nil)
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    func ejectSelectedDrive() {
        guard canEjectCurrentDisc, let drive = selectedDrive else { return }
        beginTrayRequest(drive: drive, open: false)
    }

    func openMountedVolumeInFinder() {
        guard let drive = selectedDrive, let path = drive.media.volumePath, !isSelectedDriveDeepProbePending else {
            showInfoAlert(title: L10n.tr("alert.finder_unavailable.title"), message: L10n.tr("alert.finder_unavailable.message"))
            return
        }
        let generation = connectionGeneration
        Task { [weak self] in
            let mounted = await Task.detached { HardwareScanner.hasCurrentMount(drive) }.value
            guard let self, self.connectionGeneration == generation, self.selectedDriveID == drive.id,
                  self.selectedDrive?.media.registryEntryID == drive.media.registryEntryID,
                  self.selectedDrive?.media.volumePath == path, !self.isOperationRunning else { return }
            guard mounted else {
                self.showInfoAlert(title: L10n.tr("alert.mount_changed.title"), message: L10n.tr("alert.mount_changed.message"))
                return
            }
            do {
                _ = try await NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true),
                                                      configuration: NSWorkspace.OpenConfiguration())
            } catch { self.showError(error) }
        }
    }

    // MARK: - Disc File Manager (Subfolder Browsing, Multi-Select, ⌘C Copy & Batch Export)

    private func currentDiscIdentityKey() -> String? {
        guard let drive = selectedDrive else { return nil }
        return DiscBrowserIdentity.discKey(driveID: drive.id, media: drive.media)
    }

    private func currentBrowseEpochKey() -> String? {
        guard let drive = selectedDrive else { return nil }
        return DiscBrowserIdentity.browseEpochKey(driveID: drive.id, media: drive.media)
    }

    private func syncLiveUDFVolumeNameIfNeeded(for newKey: String?) {
        guard let drive = selectedDrive,
              let label = DiscBrowserIdentity.volumeNameToSync(
                  currentKey: newKey,
                  lastSyncedKey: lastSyncedLiveUDFVolumeKey,
                  userEditedKey: userEditedVolumeNameForDiscKey,
                  media: drive.media
              ) else {
            return
        }
        isSyncingVolumeNameProgrammatically = true
        volumeName = label
        isSyncingVolumeNameProgrammatically = false
        lastSyncedLiveUDFVolumeKey = newKey
    }

    private func reconcileDiscBrowserContext() {
        guard !isOperationSheetPresented else { return }
        let oldDiscKey = lastBrowsedDiscKey
        let newKey = currentDiscIdentityKey()
        let newEpochKey = currentBrowseEpochKey()
        let deepProbeDone = selectedDrive.map {
            $0.media.state != .present || $0.media.isBlank || $0.media.deepProbeCompleted
        } ?? true

        if newKey != oldDiscKey {
            finalizeAppendSession = false
            incrementalPane = .discFiles
            // Prune previous disc's clipboard cache if pasteboard has moved on.
            if let oldKey = oldDiscKey,
               let oldURL = clipboardCacheSessions[oldKey],
               lastClipboardPasteboardChangeCount == nil || NSPasteboard.general.changeCount != lastClipboardPasteboardChangeCount {
                clipboardCacheSessions.removeValue(forKey: oldKey)
                DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: oldURL) }
            }
            lastBrowsedDiscKey = newKey
            lastSyncedLiveUDFVolumeKey = nil
            userEditedVolumeNameForDiscKey = nil
        }

        if DiscBrowserIdentity.shouldResetBrowserState(
            previousDiscKey: oldDiscKey,
            newDiscKey: newKey,
            previousEpochKey: lastBrowsedEpochKey,
            newEpochKey: newEpochKey,
            deepProbeCompleted: deepProbeDone
        ) {
            lastBrowsedEpochKey = deepProbeDone ? newEpochKey : nil
            resetDiscDirectory()
            pendingUDFDeletes = []
            pendingMoves = [:]
            syncLiveUDFVolumeNameIfNeeded(for: newKey)
        } else if deepProbeDone {
            lastBrowsedEpochKey = newEpochKey
            // Phase 2 deep probe may populate `formatAnalysis.hasUDFVAT` on a single-session disc whose key didn't change.
            syncLiveUDFVolumeNameIfNeeded(for: newKey)
            // Keep only selection IDs that still exist in the active directory listing.
            let validIDs = Set(currentDiscEntries.map(\.id))
            selectedDiscEntryIDs.formIntersection(validIDs)
        }
    }

    func enterDiscDirectory(_ entry: DiscFileEntry) {
        guard entry.isDirectory, !hasModalSheetOpen, let drive = selectedDrive, canReadCurrentDiscFiles else { return }
        let nextComponents = entry.relativePath.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard !nextComponents.isEmpty else { return }
        loadDiscDirectory(components: nextComponents, on: drive)
    }

    private func cancelDiscBrowse() {
        browseCancel?.cancel()
        browseCancel = nil
        browseTimeoutTask?.cancel()
        browseTimeoutTask = nil
        discBrowseTask?.cancel()
        discBrowseTask = nil
        isLoadingDiscSubdirectory = false
    }

    private func resetDiscDirectory() {
        cancelDiscBrowse()
        discBrowsePathComponents = []
        discSubdirectoryEntries = []
        discSubdirectoryTotalCount = nil
        isLoadingDiscSubdirectory = false
        selectedDiscEntryIDs = []
    }

    func navigateDiscToBreadcrumb(index: Int) {
        guard !hasModalSheetOpen, let drive = selectedDrive else { return }
        if index < 0 {
            resetDiscDirectory()
            return
        }
        guard index < discBrowsePathComponents.count else { return }
        let targetComponents = Array(discBrowsePathComponents.prefix(index + 1))
        if targetComponents == discBrowsePathComponents { return }
        loadDiscDirectory(components: targetComponents, on: drive)
    }

    func navigateDiscUp() -> Bool {
        guard showingDiscFiles, !hasModalSheetOpen, !discBrowsePathComponents.isEmpty else { return false }
        if discBrowsePathComponents.count <= 1 {
            navigateDiscToBreadcrumb(index: -1)
        } else {
            navigateDiscToBreadcrumb(index: discBrowsePathComponents.count - 2)
        }
        return true
    }

    private func loadDiscDirectory(components: [String], on drive: DriveInfo) {
        guard !components.isEmpty, components.allSatisfy(StagingPlanner.isValidStagedName) else { return }
        cancelDiscBrowse()
        discBrowsePathComponents = components
        selectedDiscEntryIDs = []
        discSubdirectoryEntries = []
        discSubdirectoryTotalCount = nil
        isLoadingDiscSubdirectory = true
        let cancel = OperationCancelHandle()
        browseCancel = cancel
        let relativePath = components.joined(separator: "/")
        let expectedEpoch = currentBrowseEpochKey()
        let delay = browseDelay
        browseTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.browseCancel === cancel else { return }
            self.record(.folderTimedOut)
            DriveIOGate.shared.notifyWhenReleased(driveID: drive.id)
            self.resetDiscDirectory()
            self.showInfoAlert(title: L10n.tr("alert.browse_timeout.title"), message: L10n.tr("alert.browse_timeout.message"))
        }

        let read = readDirectory
        discBrowseTask = Task { [weak self] in
            let result: Result<(entries: [DiscFileEntry], totalCount: Int), Error>
            do {
                try Task.checkCancellation()
                result = .success(try await read(drive, relativePath, cancel))
            } catch {
                result = .failure(error)
            }
            guard let self, self.browseCancel === cancel, !Task.isCancelled else { return }
            self.browseTimeoutTask?.cancel()
            self.browseTimeoutTask = nil
            self.browseCancel = nil
            self.isLoadingDiscSubdirectory = false
            guard self.currentBrowseEpochKey() == expectedEpoch, self.discBrowsePathComponents == components else { return }
            switch result {
            case .success(let listing):
                self.discSubdirectoryEntries = listing.entries
                self.discSubdirectoryTotalCount = listing.totalCount
            case .failure(let error):
                self.resetDiscDirectory()
                self.showError(error)
            }
        }
    }

    func selectAllDiscEntries() {
        selectedDiscEntryIDs = Set(currentDiscEntries.map(\.id))
    }

    func selectAllStagedItems() {
        selectedStagedIDs = Set(stagedItems.map(\.id))
    }

    func selectAllInActivePane() -> Bool {
        guard !hasModalSheetOpen else { return false }
        switch visibleFilePane {
        case .stagedFiles:
            selectAllStagedItems()
            return !stagedItems.isEmpty
        case .discFiles:
            guard canReadCurrentDiscFiles, !isLoadingDiscSubdirectory else { return false }
            selectAllDiscEntries()
            return !currentDiscEntries.isEmpty
        case nil: return false
        }
    }

    func copyCurrentSelectionToClipboard() -> Bool {
        guard canCopySelection else { return false }
        if showingDiscFiles {
            copySelectedDiscEntriesToClipboard()
            return true
        }
        return copySelectedStagedItemsToClipboard()
    }

    @discardableResult
    func copySelectedStagedItemsToClipboard() -> Bool {
        let selected = stagedItems.filter { selectedStagedIDs.contains($0.id) }
        let urls = selected.filter { !unavailableSourceIDs.contains($0.id) }.compactMap(\.sourceURL)
        guard !urls.isEmpty else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
        showToast(L10n.fmt("toast.copied_paste_format", Int64(urls.count)))
        return true
    }

    func copySelectedDiscEntriesToClipboard(entries overrideEntries: [DiscFileEntry]? = nil) {
        guard !hasModalSheetOpen, let drive = selectedDrive, canReadCurrentDiscFiles else { return }
        let targets = overrideEntries ?? selectedDiscEntries
        guard !targets.isEmpty else {
            showToast(L10n.tr("toast.select_disc_item_first"))
            return
        }

        // Validate mounted URLs and materialize raw entries off the main thread.
        let pasteboardRevision = NSPasteboard.general.changeCount
        let sourceLabel = drive.media.recoveryInfo != nil ? L10n.tr("progress.source.earlier") : L10n.tr("progress.source.disc")
        let cacheRoot = clipboardCacheURLForCurrentDisc()
        let (opID, cancelHandle) = beginOperation(
            kind: .clipboardCopy,
            phase: L10n.tr("progress.copy.phase"),
            message: targets.count == 1
                ? L10n.fmt("progress.copy.reading_one_format", sourceLabel, targets[0].name)
                : L10n.fmt("progress.copy.reading_many_format", sourceLabel, Int64(targets.count))
        )

        Task {
            do {
                let readyURLs = try await BurnEngine.materializeEntriesForClipboard(
                    drive: drive,
                    entries: targets,
                    cacheRoot: cacheRoot,
                    cancelHandle: cancelHandle
                ) { [weak self] update in
                    Task { @MainActor [weak self] in
                        self?.receiveProgressUpdate(update, for: opID)
                    }
                }
                guard activeOperationID == opID, !activeOperationFinished, !cancelHandle.isCancelled else {
                    throw BurnEngineError.cancelled
                }
                let pb = NSPasteboard.general
                guard pb.changeCount == pasteboardRevision else {
                    throw LocalizedUserError(title: L10n.tr("error.command_failed.title"), message: L10n.tr("error.clipboard_changed"))
                }
                pb.clearContents()
                guard pb.writeObjects(readyURLs as [NSURL]) else {
                    throw LocalizedUserError(title: L10n.tr("error.command_failed.title"), message: L10n.tr("error.clipboard_write_failed"))
                }
                lastClipboardPasteboardChangeCount = pb.changeCount

                // Auto-close progress sheet immediately so the user can switch to Finder and press ⌘V right away!
                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: L10n.tr("progress.copy.done_phase"),
                        fractionCompleted: 1.0,
                        message: L10n.fmt("progress.copy.done_msg_format", Int64(readyURLs.count)),
                        isFinished: true,
                        canCancel: false
                    ),
                    burnedItemIDsToRemove: nil
                )
                dismissOperationSheet()
                showToast(L10n.fmt("toast.copied_paste_format", Int64(readyURLs.count)))
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    func openExistingDiscFile(_ entry: DiscFileEntry) {
        guard !hasModalSheetOpen, let drive = selectedDrive, canReadCurrentDiscFiles else { return }
        if entry.isDirectory {
            enterDiscDirectory(entry)
            return
        }
        let sourceLabel = drive.media.recoveryInfo != nil ? L10n.tr("progress.source.earlier") : L10n.tr("progress.source.disc")
        let cacheRoot = clipboardCacheURLForCurrentDisc()
        let (opID, cancelHandle) = beginOperation(
            kind: .clipboardCopy,
            phase: L10n.tr("progress.open.phase"),
            message: L10n.fmt("progress.copy.reading_one_format", sourceLabel, entry.name)
        )
        Task {
            do {
                let urls = try await BurnEngine.materializeEntriesForClipboard(
                    drive: drive,
                    entries: [entry],
                    cacheRoot: cacheRoot,
                    cancelHandle: cancelHandle
                ) { [weak self] update in
                    Task { @MainActor [weak self] in
                        self?.receiveProgressUpdate(update, for: opID)
                    }
                }
                guard activeOperationID == opID, !activeOperationFinished, !cancelHandle.isCancelled else {
                    throw BurnEngineError.cancelled
                }
                guard let first = urls.first else {
                    throw LocalizedUserError(title: L10n.tr("error.command_failed.title"), message: L10n.tr("error.no_file_to_open"))
                }
                _ = try await NSWorkspace.shared.open(first, configuration: NSWorkspace.OpenConfiguration())
                guard activeOperationID == opID, !activeOperationFinished, !cancelHandle.isCancelled else {
                    throw BurnEngineError.cancelled
                }
                finishOperation(
                    for: opID,
                    update: OperationUpdate(phase: L10n.tr("progress.open.done_phase"), fractionCompleted: 1.0, message: L10n.fmt("progress.open.done_msg_format", entry.name), isFinished: true, canCancel: false),
                    burnedItemIDsToRemove: nil
                )
                dismissOperationSheet()
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    func exportSelectedDiscEntries(entries overrideEntries: [DiscFileEntry]? = nil) {
        guard !hasModalSheetOpen, let drive = selectedDrive, canReadCurrentDiscFiles else { return }
        let targets = overrideEntries ?? selectedDiscEntries
        guard !targets.isEmpty else {
            showToast(L10n.tr("toast.select_export_item_first"))
            return
        }
        if targets.count == 1, let single = targets.first {
            exportDiscFileEntry(single)
            return
        }

        let panel = NSOpenPanel()
        panel.title = L10n.fmt("panel.export_many.title_format", Int64(targets.count))
        panel.prompt = L10n.tr("panel.export_here")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let destinationDir = panel.url else { return }

        let (opID, cancelHandle) = beginOperation(
            kind: .extractFiles,
            phase: L10n.tr("progress.export_selected.phase"),
            message: L10n.fmt("progress.export_selected.msg_format", Int64(targets.count))
        )

        Task {
            do {
                _ = try await BurnEngine.extractDiscEntries(
                    drive: drive,
                    entries: targets,
                    toDirectory: destinationDir,
                    ignoreMacOSMetadata: false,
                    cancelHandle: cancelHandle
                ) { [weak self] update in
                    Task { @MainActor [weak self] in
                        self?.receiveProgressUpdate(update, for: opID)
                    }
                }
                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: L10n.tr("progress.export.done_phase"),
                        fractionCompleted: 1.0,
                        message: L10n.fmt("progress.export_selected.done_msg_format", Int64(targets.count), destinationDir.lastPathComponent),
                        isFinished: true,
                        canCancel: false,
                        outputURL: destinationDir
                    ),
                    burnedItemIDsToRemove: nil
                )
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    private func clipboardCacheURLForCurrentDisc() -> URL {
        let key = currentDiscIdentityKey() ?? "default"
        if let existing = clipboardCacheSessions[key] {
            return existing
        }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiscDeck-Clipboard-\(UUID().uuidString)", isDirectory: true)
        clipboardCacheSessions[key] = dir
        return dir
    }

    nonisolated private static func pruneStaleClipboardCaches() {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory
        guard let items = try? fm.contentsOfDirectory(
            at: tmpDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: []
        ) else { return }
        let cutoff = Date().addingTimeInterval(-6 * 3600)
        for url in items where url.lastPathComponent.hasPrefix("DiscDeck-Clipboard-") {
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if mtime < cutoff {
                try? fm.removeItem(at: url)
            }
        }
    }

    func exportDiscFileEntry(_ entry: DiscFileEntry) {
        guard !hasModalSheetOpen, let drive = selectedDrive, canReadCurrentDiscFiles else { return }

        let destinationURL: URL
        if entry.isDirectory {
            let panel = NSOpenPanel()
            panel.title = L10n.fmt("panel.export_folder.title_format", entry.name)
            panel.prompt = L10n.tr("panel.export_here")
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let parentDir = panel.url else { return }
            destinationURL = parentDir
        } else {
            let panel = NSSavePanel()
            panel.title = L10n.fmt("panel.export_file.title_format", entry.name)
            panel.nameFieldStringValue = entry.name
            guard panel.runModal() == .OK, let target = panel.url else { return }
            destinationURL = target
        }

        let (opID, cancelHandle) = beginOperation(
            kind: .extractFiles,
            phase: L10n.tr("progress.export_file.phase"),
            message: L10n.fmt("progress.export_file.msg_format", entry.name)
        )

        Task {
            do {
                let output = entry.isDirectory
                    ? await Task.detached { Self.uniqueDestinationURL(in: destinationURL, preferredName: entry.name) }.value
                    : destinationURL
                try await BurnEngine.extractDiscEntry(
                    drive: drive,
                    entry: entry,
                    destinationURL: output,
                    ignoreMacOSMetadata: false,
                    cancelHandle: cancelHandle
                ) { [weak self] update in
                    Task { @MainActor [weak self] in
                        self?.receiveProgressUpdate(update, for: opID)
                    }
                }
                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: L10n.tr("progress.export.done_phase"),
                        fractionCompleted: 1.0,
                        message: L10n.fmt("progress.export_file.done_msg_format", output.lastPathComponent),
                        isFinished: true,
                        canCancel: false,
                        outputURL: output
                    ),
                    burnedItemIDsToRemove: nil
                )
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    func exportAllDiscFiles() {
        guard !hasModalSheetOpen, let drive = selectedDrive, canReadCurrentDiscFiles else { return }
        let panel = NSOpenPanel()
        panel.title = L10n.tr("panel.export_all.title")
        panel.prompt = L10n.tr("panel.export_here")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let parentDir = panel.url else { return }

        let folderName = StagingPlanner.sanitizeVolumeName(
            drive.media.bestDisplayVolumeName ?? BurnConfiguration.defaultDateVolumeName()
        )
        let ignoreJunk = ignoreMacOSMetadata

        let sourceLabel = drive.media.recoveryInfo != nil ? L10n.tr("progress.source.earlier") : L10n.tr("progress.source.disc")
        let (opID, cancelHandle) = beginOperation(
            kind: .extractFiles,
            phase: L10n.tr("progress.export_all.phase"),
            message: L10n.fmt("progress.export_all.msg_format", sourceLabel)
        )

        Task {
            do {
                let destinationDir = await Task.detached {
                    Self.uniqueDestinationURL(in: parentDir, preferredName: folderName)
                }.value
                try await BurnEngine.extractAllDiscFiles(
                    drive: drive,
                    destinationDirectory: destinationDir,
                    ignoreMacOSMetadata: ignoreJunk,
                    cancelHandle: cancelHandle
                ) { [weak self] update in
                    Task { @MainActor [weak self] in
                        self?.receiveProgressUpdate(update, for: opID)
                    }
                }
                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: L10n.tr("progress.export.done_phase"),
                        fractionCompleted: 1.0,
                        message: L10n.fmt("progress.export_all.done_msg_format", destinationDir.lastPathComponent),
                        isFinished: true,
                        canCancel: false,
                        outputURL: destinationDir
                    ),
                    burnedItemIDsToRemove: nil
                )
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    nonisolated private static func uniqueDestinationURL(in directory: URL, preferredName: String) -> URL {
        let fm = FileManager.default
        let initial = directory.appendingPathComponent(preferredName)
        if !fm.fileExists(atPath: initial.path) {
            return initial
        }
        var counter = 2
        while true {
            let candidate = directory.appendingPathComponent("\(preferredName) \(counter)")
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            counter += 1
        }
    }

    // MARK: - Burn Confirmation & Execution (Target-Bound)

    func requestBurnConfirmation() {
        guard canOpenBurnConfirm, let drive = selectedDrive else { return }
        testBurnOnly = false
        reconcileSpeedAndTestSelection()
        reconcileOversizedRule()
        finalizeAppendSession = false
        activeModal = .burnConfirm(ConfirmedBurnTarget(drive: drive))
    }

    func reconfirmCurrentBurnTarget() {
        guard case .burnConfirm = activeModal, let drive = selectedDrive,
              liveDiscState == .blankWritable
                || (liveDiscState == .appendable && snapshot.toolchain.hasXorriso)
                || isLiveUDFVATWritable else {
            return
        }
        testBurnOnly = false
        reconcileSpeedAndTestSelection()
        reconcileOversizedRule()
        finalizeAppendSession = false
        activeModal = .burnConfirm(ConfirmedBurnTarget(drive: drive))
    }

    func reconfirmCurrentImageBurnTarget(_ pending: PendingImageBurn) {
        guard case .imageBurnConfirm(let live) = activeModal, live.id == pending.id,
              let drive = selectedDrive, !isSelectedDriveDeepProbePending, liveDiscState == .blankWritable else {
            return
        }
        testBurnOnly = false
        reconcileSpeedAndTestSelection()
        var updated = live
        updated.boundTarget = ConfirmedBurnTarget(drive: drive)
        activeModal = .imageBurnConfirm(updated)
    }

    func driveMatchingConfirmedTarget(_ target: ConfirmedBurnTarget) -> DriveInfo? {
        guard !isSelectedDriveDeepProbePending, let current = selectedDrive, current.id == target.driveID,
              target.matches(current) else {
            return nil
        }
        return current
    }

    // MARK: - Damaged Session Revival (Target-Bound)

    func requestReviveDamagedDisc() {
        guard canOpenReviveConfirm, let drive = selectedDrive,
              let target = ConfirmedReviveTarget(drive: drive) else {
            return
        }
        testBurnOnly = false
        reconcileSpeedAndTestSelection()
        activeModal = .reviveConfirm(target)
    }

    func reconfirmCurrentReviveTarget() {
        guard case .reviveConfirm = activeModal,
              let drive = selectedDrive,
              let target = ConfirmedReviveTarget(drive: drive) else {
            return
        }
        testBurnOnly = false
        reconcileSpeedAndTestSelection()
        activeModal = .reviveConfirm(target)
    }

    func driveMatchingReviveTarget(_ target: ConfirmedReviveTarget) -> DriveInfo? {
        guard !isSelectedDriveDeepProbePending, let current = selectedDrive, current.id == target.driveID,
              target.matches(current) else {
            return nil
        }
        return current
    }

    func executeReviveDamagedDisc(boundTarget: ConfirmedReviveTarget) {
        guard case let .reviveConfirm(currentTarget) = activeModal, currentTarget == boundTarget,
              !isScanning, !isSelectedDriveDeepProbePending,
              !isISOBuilderMode,
              let drive = driveMatchingReviveTarget(boundTarget),
              revivalBlockingReason == nil else {
            return
        }
        let strategy = boundTarget.recoveryInfo.strategy
        let isSealOnly: Bool
        let itemsToBurn: [StagedItem]
        let originalPendingDeletes: Set<String>
        let deletesToApply: [String]
        let burnedIDs: Set<UUID>

        switch strategy {
        case .sealDamagedTrackOnly:
            isSealOnly = true
            itemsToBurn = []
            originalPendingDeletes = []
            deletesToApply = []
            burnedIDs = []
        case .appendNewUDFVATSession, .appendOpenPacketUDFVAT:
            isSealOnly = false
            itemsToBurn = effectiveStagedItems
            originalPendingDeletes = pendingUDFDeletes
            deletesToApply = UDFLiveSessionBuilder.collapseRedundantDeletePaths(Array(originalPendingDeletes))
            burnedIDs = Set(itemsToBurn.map(\.id))
        case .appendNewISOSession:
            isSealOnly = false
            itemsToBurn = effectiveStagedItems
            originalPendingDeletes = []
            deletesToApply = []
            burnedIDs = Set(itemsToBurn.map(\.id))
        case .readOnlyOnly:
            return
        }

        let usesSCSI = isSCSIRevivalPath(for: strategy)
        let preset: BurnPreset = boundTarget.recoveryInfo.filesystemKind == .udfVAT ? .liveUDFVAT : .crossPlatformAppendable
        let config = BurnConfiguration(
            volumeName: boundTarget.recoveryInfo.recoveredVolumeName
                ?? drive.media.bestDisplayVolumeName
                ?? BurnConfiguration.defaultDateVolumeName(),
            preset: preset,
            finalizeDisc: false,
            verifyAfterBurn: verifyAfterBurn,
            ejectAfterBurn: usesSCSI ? false : ejectAfterBurn,
            ignoreMacOSMetadata: ignoreMacOSMetadata,
            requestedSpeed: usesSCSI ? nil : validatedRequestedSpeedKBps,
            testBurnOnly: false
        )
        let request = DiscRevivalRequest(
            driveID: boundTarget.driveID,
            expectedMediaRegistryID: boundTarget.expectedMediaRegistryID,
            expectedSessionCount: boundTarget.expectedSessionCount,
            expectedTrackCount: boundTarget.expectedTrackCount,
            expectedBlocksUsed: boundTarget.expectedBlocksUsed,
            recoveryInfo: boundTarget.recoveryInfo,
            stagedItems: itemsToBurn,
            udfDeletePaths: deletesToApply,
            volumeNameOverride: nil,
            config: config
        )

        let (opID, cancelHandle) = beginOperation(
            kind: .reviveDisc,
            phase: isSealOnly ? L10n.tr("progress.revive.prepare_seal") : L10n.tr("progress.revive.prepare_repair"),
            message: isSealOnly ? L10n.tr("progress.revive.msg_seal") : L10n.tr("progress.revive.msg_repair")
        )

        Task {
            do {
                let outcome = try await resolvingConflicts(for: opID, cancelHandle: cancelHandle) { policy in
                    try await BurnEngine.reviveDamagedSessionDisc(
                        request: request,
                        drive: drive,
                        conflictPolicy: policy,
                        cancelHandle: cancelHandle
                    ) { [weak self] update in
                        Task { @MainActor [weak self] in
                            self?.receiveProgressUpdate(update, for: opID)
                        }
                    }
                }
                guard activeOperationID == opID, !activeOperationFinished else { return }
                if outcome.mustForceRescan {
                    needsPostOperationRefresh = true
                }
                if outcome.shouldConsumeStagedItems && !originalPendingDeletes.isEmpty {
                    pendingUDFDeletes.subtract(originalPendingDeletes)
                }

                let phase: String
                let message: String
                let isError: Bool
                let warningMsg: String? = outcome.warningMessage.flatMap { raw in
                    let hasCJK = raw.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
                    return (!hasCJK || L10n.activeLanguage == "zh-Hans") ? raw : nil
                }
                switch outcome.completedStep {
                case .sessionWrittenAndVerified:
                    phase = L10n.tr("progress.revive.done_repaired")
                    isError = false
                    message = Self.repairMessage(outcome)
                case .sessionWritten:
                    phase = L10n.tr("progress.revive.done_unverified")
                    isError = true
                    message = warningMsg ?? L10n.tr("progress.revive.msg_unverified")
                case .damagedTrackSealed:
                    phase = L10n.tr("progress.revive.done_sealed")
                    isError = false
                    message = warningMsg ?? L10n.tr("progress.revive.msg_sealed")
                case .mutatedMediaUncertainState:
                    phase = L10n.tr("progress.revive.done_uncertain")
                    isError = true
                    message = warningMsg ?? L10n.tr("progress.revive.msg_uncertain")
                case .none:
                    phase = L10n.tr("progress.revive.done_none")
                    isError = true
                    message = warningMsg ?? L10n.tr("progress.revive.msg_none")
                }

                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: phase,
                        fractionCompleted: 1.0,
                        message: message,
                        isFinished: true,
                        isError: isError,
                        canCancel: false,
                        technicalDetail: outcome.technicalDetail
                    ),
                    burnedItemIDsToRemove: outcome.shouldConsumeStagedItems ? burnedIDs : nil,
                    unconfirmed: outcome.completedStep == .sessionWritten || outcome.completedStep == .mutatedMediaUncertainState
                )
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    private static func ejectionMessage(_ succeeded: Bool) -> String {
        succeeded ? L10n.tr("progress.eject_ok") : L10n.tr("progress.eject_failed")
    }

    static func savedMessage(_ outcome: LiveUDFWriteOutcome, finalized: Bool) -> String {
        let status = finalized ? L10n.tr("progress.finalized_note") : ""
        let sep = status.isEmpty || L10n.isChineseLocale || L10n.activeLanguage == "ja" ? "" : " "
        if let ejected = outcome.ejectSucceeded { return status + sep + ejectionMessage(ejected) }
        if outcome.remountAttempted && !outcome.remountSucceeded {
            return status + sep + L10n.tr("progress.remount_failed_note")
        }
        return finalized ? status : L10n.tr("progress.reloading_disc")
    }

    static func repairMessage(_ outcome: DiscRevivalOutcome) -> String {
        let status = L10n.tr("progress.repair_ok_msg")
        let sep = L10n.isChineseLocale || L10n.activeLanguage == "ja" ? "" : " "
        if let ejected = outcome.ejectSucceeded {
            return ejected ? L10n.tr("progress.repair_ejected_msg") : status + sep + ejectionMessage(false)
        }
        if outcome.remountAttempted && !outcome.remountSucceeded {
            return status + sep + L10n.tr("progress.remount_failed_note")
        }
        if let raw = outcome.warningMessage {
            let hasCJK = raw.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            if !hasCJK || L10n.activeLanguage == "zh-Hans" { return raw }
        }
        return status
    }

    func executeBurnStagedItems(boundTarget: ConfirmedBurnTarget, intendedTestBurn: Bool) {
        guard case .burnConfirm(boundTarget) = activeModal, intendedTestBurn == testBurnOnly,
              !isOperationRunning, !isSelectedDriveDeepProbePending,
              !isISOBuilderMode,
              pendingStagingTasks == 0,
              burnBlockingReason == nil,
              let drive = driveMatchingConfirmedTarget(boundTarget) else {
            return
        }
        if intendedTestBurn && (!drive.supportsHardwareTestWriteForCurrentMedia || selectedBlankModeUsesRewritableLiveUDF) {
            return
        }

        if selectedBlankModeUsesRewritableLiveUDF {
            guard !intendedTestBurn,
                  formatLiveUDFBlockingReason(for: drive, includeStagedFiles: true) == nil,
                  !effectiveStagedItems.isEmpty else { return }
            startFormatRewritableAsLiveUDF(drive: drive, includeStagedFiles: true)
            return
        }

        let itemsToBurn = effectiveStagedItems
        let originalPendingDeletes = boundTarget.isUDFVAT ? pendingUDFDeletes : []
        let deletesToApply = boundTarget.isUDFVAT
            ? UDFLiveSessionBuilder.collapseRedundantDeletePaths(Array(originalPendingDeletes))
            : []
        let movesToApply = boundTarget.isUDFVAT ? pendingMoves : [:]
        let newLabel = boundTarget.isUDFVAT ? pendingVolumeName : nil
        guard !itemsToBurn.isEmpty || !deletesToApply.isEmpty || !movesToApply.isEmpty || newLabel != nil else { return }
        let burnedIDs = Set(itemsToBurn.map(\.id))

        var config = effectiveBurnConfig
        if boundTarget.isUDFVAT {
            config.volumeName = newLabel ?? ""
        }
        config.testBurnOnly = intendedTestBurn
        finalizeAppendSession = false

        let liveState = DiscDiagnosisEngine.classify(drive: drive, snapshot: snapshot)
        let isLiveUDFSync = liveState == .windowsUDFVAT && drive.media.supportsLiveUDFAppend
        guard isLiveUDFSync || liveState == .blankWritable || liveState == .appendable else { return }
        let isAppend = liveState == .appendable
        let kind: ActiveOperationKind = intendedTestBurn
            ? .testBurn
            : (drive.media.isErasable ? .burnRewritable : .burnWriteOnce)

        let phaseTitle = intendedTestBurn
            ? L10n.tr("progress.burn.prepare_test")
            : (isLiveUDFSync ? L10n.tr("progress.burn.prepare_save") : (isAppend ? L10n.tr("progress.burn.prepare_append") : L10n.tr("progress.burn.prepare")))
        let (opID, cancelHandle) = beginOperation(
            kind: kind,
            phase: phaseTitle,
            message: intendedTestBurn ? L10n.tr("progress.burn.msg_test") : L10n.tr("progress.burn.msg_prepare")
        )

        Task {
            do {
                var liveOutcome = LiveUDFWriteOutcome()
                if isLiveUDFSync {
                    let mutations = deletesToApply.map { UDFLiveMutation.delete(relativePath: $0) }
                        + movesToApply.sorted { $0.key < $1.key }.map { .moveWithoutReplacing(fromPath: $0.key, toPath: $0.value) }
                    liveOutcome = try await resolvingConflicts(for: opID, cancelHandle: cancelHandle) { policy in
                        try await BurnEngine.syncUDFLiveDisc(
                            stagedItems: itemsToBurn,
                            extraMutations: mutations,
                            conflictPolicy: policy,
                            drive: drive,
                            config: config,
                            cancelHandle: cancelHandle
                        ) { [weak self] update in
                            Task { @MainActor [weak self] in
                                self?.receiveProgressUpdate(update, for: opID)
                            }
                        }
                    }
                } else {
                    try await BurnEngine.burnStagedItems(
                        items: itemsToBurn,
                        drive: drive,
                        config: config,
                        cancelHandle: cancelHandle
                    ) { [weak self] update in
                        Task { @MainActor [weak self] in
                            self?.receiveProgressUpdate(update, for: opID)
                        }
                    }
                }
                guard activeOperationID == opID, !activeOperationFinished else { return }
                if isLiveUDFSync && !intendedTestBurn {
                    pendingUDFDeletes.subtract(originalPendingDeletes)
                    for (old, new) in movesToApply where pendingMoves[old] == new { pendingMoves[old] = nil }
                }
                let completionPhase = intendedTestBurn
                    ? L10n.tr("progress.burn.done_test")
                    : (isLiveUDFSync ? L10n.tr("progress.burn.done_save") : (isAppend ? L10n.tr("progress.burn.done_append") : L10n.tr("progress.burn.done")))
                let completionMessage: String
                if intendedTestBurn {
                    completionMessage = L10n.tr("progress.burn.done_test_msg")
                } else if isLiveUDFSync {
                    completionMessage = Self.savedMessage(liveOutcome, finalized: config.finalizeDisc)
                } else {
                    completionMessage = L10n.tr("progress.burn.done_msg")
                }
                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: completionPhase,
                        fractionCompleted: 1.0,
                        message: completionMessage,
                        isFinished: true,
                        canCancel: false
                    ),
                    burnedItemIDsToRemove: intendedTestBurn ? nil : burnedIDs
                )
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    func requestFormatRewritableAsLiveUDF() {
        guard canFormatSelectedRewritableAsLiveUDF, let drive = selectedDrive else { return }
        activeModal = .formatLiveUDFConfirm(ConfirmedBurnTarget(drive: drive))
    }

    func switchBurnConfirmToFormatLiveUDF(from boundTarget: ConfirmedBurnTarget) {
        guard case .burnConfirm(boundTarget) = activeModal, !isOperationRunning,
              !isISOBuilderMode, !isSelectedDriveDeepProbePending,
              let drive = driveMatchingConfirmedTarget(boundTarget),
              drive.media.state == .present,
              drive.media.supportsRewritableLiveUDFFormat,
              drive.capabilities.canWrite(mediaType: drive.media.mediaType, mediaClass: drive.media.mediaClass),
              drive.media.isBlank || (drive.media.deepProbeCompleted && !drive.media.latestSessionReadFailed && drive.media.recoveryInfo == nil)
        else { return }
        activeModal = .formatLiveUDFConfirm(ConfirmedBurnTarget(drive: drive))
    }

    func formatLiveUDFBlockingReason(for drive: DriveInfo?, includeStagedFiles: Bool) -> String? {
        guard let drive, drive.media.supportsRewritableLiveUDFFormat else {
            return L10n.tr("block.format_unsupported")
        }
        if (drive.media.registryEntryID ?? 0) == 0 {
            return L10n.tr("block.format_unidentified")
        }
        if !drive.media.isBlank {
            if probeTracker.isInFlight(driveID: drive.id) || !drive.media.deepProbeCompleted {
                return L10n.tr("block.format_probing")
            }
            if drive.media.latestSessionReadFailed || drive.media.recoveryInfo != nil {
                return L10n.tr("block.format_incomplete_read")
            }
        }
        guard includeStagedFiles else { return nil }
        if let stagingSizeIssue { return stagingSizeIssue }
        if !missingSourceIDs.isEmpty {
            return L10n.fmt("block.missing_sources_format", Int64(missingSourceIDs.count))
        }
        let capacityBytes = max(
            drive.media.totalCapacityBytes,
            max(drive.media.overwritableBytes, drive.media.availableWritableBytes)
        )
        if capacityBytes > 0 {
            let mediaClass = drive.media.mediaClass == .unknown ? .dvd : drive.media.mediaClass
            let summary = StagingPlanner.summarize(
                items: effectiveStagedItems,
                targetCapacityBytes: capacityBytes,
                mediaClass: mediaClass,
                isMultiSession: false
            )
            if summary.exceedsCapacity {
                return L10n.fmt("block.format_exceeds_format", ByteFormatting.string(from: summary.excessBytes))
            }
        }
        return nil
    }

    func executeFormatRewritableAsLiveUDF(boundTarget: ConfirmedBurnTarget, includeStagedFiles: Bool) {
        guard case .formatLiveUDFConfirm(boundTarget) = activeModal, !isOperationRunning,
              let drive = driveMatchingConfirmedTarget(boundTarget),
              formatLiveUDFBlockingReason(for: drive, includeStagedFiles: includeStagedFiles) == nil else { return }
        startFormatRewritableAsLiveUDF(drive: drive, includeStagedFiles: includeStagedFiles)
    }

    private func startFormatRewritableAsLiveUDF(drive: DriveInfo, includeStagedFiles: Bool) {
        let itemsToWrite = includeStagedFiles ? effectiveStagedItems : []
        let burnedIDs = includeStagedFiles ? Set(itemsToWrite.map(\.id)) : nil
        let targetName = StagingPlanner.sanitizeUDFVolumeName(volumeName)
        let ignoreJunk = ignoreMacOSMetadata

        let (opID, cancelHandle) = beginOperation(
            kind: .burnRewritable,
            phase: L10n.tr("progress.format.prepare"),
            message: L10n.tr("progress.format.msg_prepare"),
            canCancel: true
        )

        Task {
            do {
                let outcome = try await BurnEngine.formatRewritableAsLiveUDF(
                    drive: drive,
                    volumeName: targetName,
                    stagedItems: itemsToWrite,
                    ignoreMacOSMetadata: ignoreJunk,
                    cancelHandle: cancelHandle
                ) { [weak self] update in
                    Task { @MainActor [weak self] in
                        self?.receiveProgressUpdate(update, for: opID)
                    }
                }
                let doneMessage: String
                if outcome.remountAttempted && !outcome.remountSucceeded {
                    doneMessage = L10n.tr("progress.format.done_remount_fail")
                } else if drive.media.isCDRW {
                    doneMessage = L10n.tr("progress.format.done_cdrw")
                } else {
                    doneMessage = L10n.tr("progress.format.done_usb")
                }
                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: L10n.tr("progress.format.done_phase"),
                        fractionCompleted: 1.0,
                        message: doneMessage,
                        isFinished: true,
                        canCancel: false
                    ),
                    burnedItemIDsToRemove: burnedIDs
                )
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    func startExportCrossPlatformISO() {
        guard !hasModalSheetOpen, stagingSizeIssue == nil else { return }
        let itemsToExport = effectiveStagedItems
        guard !itemsToExport.isEmpty else {
            showInfoAlert(title: L10n.tr("alert.no_valid_export.title"), message: L10n.tr("alert.no_valid_export.message"))
            return
        }
        guard missingSourceIDs.isEmpty else {
            showInfoAlert(title: L10n.tr("alert.missing_source_export.title"), message: L10n.tr("alert.missing_source_export.message"))
            return
        }

        let panel = NSSavePanel()
        panel.title = L10n.tr("panel.save_iso.title")
        let defaultName = StagingPlanner.sanitizeVolumeName(imageVolumeName)
        panel.nameFieldStringValue = "\(defaultName).iso"
        panel.allowedContentTypes = [UTType(filenameExtension: "iso") ?? .data]
        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }

        let config = BurnConfiguration(
            volumeName: defaultName,
            preset: .crossPlatformArchive,
            finalizeDisc: true,
            ignoreMacOSMetadata: ignoreMacOSMetadata
        )
        let (opID, cancelHandle) = beginOperation(
            kind: .buildISO,
            phase: L10n.tr("progress.iso.building"),
            message: L10n.tr("progress.iso.organizing")
        )

        Task {
            do {
                _ = try await BurnEngine.buildCrossPlatformISO(
                    items: itemsToExport,
                    config: config,
                    destinationURL: destinationURL,
                    cancelHandle: cancelHandle
                ) { [weak self] update in
                    Task { @MainActor [weak self] in
                        self?.receiveProgressUpdate(update, for: opID)
                    }
                }
                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: L10n.tr("progress.iso.done_phase"),
                        fractionCompleted: 1.0,
                        message: L10n.fmt("progress.iso.done_msg_format", destinationURL.lastPathComponent),
                        isFinished: true,
                        canCancel: false,
                        outputURL: destinationURL
                    ),
                    burnedItemIDsToRemove: nil
                )
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    func pickImageFileToBurn() {
        guard !hasModalSheetOpen else { return }
        let panel = NSOpenPanel()
        panel.title = L10n.tr("panel.pick_image.title")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.diskImage]
        if let iso = UTType(filenameExtension: "iso") { types.append(iso) }
        if let cdr = UTType(filenameExtension: "cdr") { types.append(cdr) }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        prepareImageBurnConfirmation(for: url)
    }

    func prepareImageBurnConfirmation(for url: URL) {
        guard !hasModalSheetOpen else { return }
        testBurnOnly = false
        reconcileSpeedAndTestSelection()
        let initialTarget: ConfirmedBurnTarget? = (liveDiscState == .blankWritable ? selectedDrive.map(ConfirmedBurnTarget.init) : nil)
        let pending = PendingImageBurn(url: url, fileSizeBytes: 0, requiredDiscBytes: nil, analysis: nil, boundTarget: initialTarget)
        activeModal = .imageBurnConfirm(pending)
        let pendingID = pending.id
        Task { [weak self] in
            do {
                let (version, analysis, bytes) = try await Task.detached(priority: .userInitiated) {
                    let version = try SourceFileVersion(source: url)
                    guard version.size > 0 else {
                        throw LocalizedUserError(title: L10n.tr("error.burn_failed.title"), message: L10n.tr("error.image_empty"))
                    }
                    let format = OpticalFormatInspector.inspect(url: url)
                    guard let bytes = BurnEngine.estimateImageBurnBytes(for: url) else {
                        throw LocalizedUserError(title: L10n.tr("error.burn_failed.title"), message: L10n.tr("error.image_size_unknown"))
                    }
                    guard try SourceFileVersion(source: url) == version else {
                        throw BurnEngineError.sourceChanged(url.lastPathComponent)
                    }
                    return (version, format, bytes)
                }.value
                guard case .imageBurnConfirm(var current) = self?.activeModal, current.id == pendingID else { return }
                current.fileSizeBytes = UInt64(version.size)
                current.version = version
                current.analysis = analysis
                current.requiredDiscBytes = bytes
                self?.activeModal = .imageBurnConfirm(current)
            } catch {
                guard case .imageBurnConfirm(let current) = self?.activeModal, current.id == pendingID else { return }
                self?.dismissNonRunningModal()
                self?.showError(error)
            }
        }
    }

    func confirmAndExecuteImageBurn(_ pending: PendingImageBurn, intendedTestBurn: Bool) {
        guard case .imageBurnConfirm(pending) = activeModal, pending.ready, intendedTestBurn == testBurnOnly,
              !isOperationRunning,
              let boundTarget = pending.boundTarget,
              let drive = driveMatchingConfirmedTarget(boundTarget),
              DiscDiagnosisEngine.classify(drive: drive, snapshot: snapshot) == .blankWritable else {
            return
        }
        if intendedTestBurn && !drive.supportsHardwareTestWriteForCurrentMedia {
            return
        }
        let available = drive.media.availableWritableBytes
        if available > 0 && pending.effectiveRequiredBytes > available {
            return
        }

        let imageURL = pending.url
        let config = BurnConfiguration(
            volumeName: effectiveVolumeNameForDisplay,
            preset: .crossPlatformArchive,
            finalizeDisc: true,
            verifyAfterBurn: verifyAfterBurn,
            ejectAfterBurn: ejectAfterBurn,
            ignoreMacOSMetadata: ignoreMacOSMetadata,
            requestedSpeed: validatedRequestedSpeedKBps,
            testBurnOnly: intendedTestBurn
        )
        let kind: ActiveOperationKind = intendedTestBurn
            ? .testBurn
            : (drive.media.isErasable ? .burnRewritable : .burnWriteOnce)
        let (opID, cancelHandle) = beginOperation(
            kind: kind,
            phase: intendedTestBurn ? L10n.tr("progress.burn.prepare_test") : L10n.tr("progress.image_burn.prepare"),
            message: intendedTestBurn ? L10n.fmt("progress.image_burn.msg_test_format", imageURL.lastPathComponent) : L10n.fmt("progress.image_burn.msg_burn_format", imageURL.lastPathComponent)
        )

        Task {
            do {
                try await BurnEngine.burnImageFile(
                    imageURL: imageURL,
                    expectedVersion: pending.version,
                    drive: drive,
                    config: config,
                    cancelHandle: cancelHandle
                ) { [weak self] update in
                    Task { @MainActor [weak self] in
                        self?.receiveProgressUpdate(update, for: opID)
                    }
                }
                if !intendedTestBurn {
                    isISOBuilderMode = false
                }
                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: intendedTestBurn ? L10n.tr("progress.burn.done_test") : L10n.tr("progress.image_burn.done_phase"),
                        fractionCompleted: 1.0,
                        message: intendedTestBurn
                            ? L10n.tr("progress.image_burn.done_test_msg")
                            : L10n.fmt("progress.image_burn.done_msg_format", imageURL.lastPathComponent),
                        isFinished: true,
                        canCancel: false
                    ),
                    burnedItemIDsToRemove: nil
                )
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    func startBackupCurrentDiscToISO() {
        guard !hasModalSheetOpen, let drive = selectedDrive else { return }
        guard canReadCurrentDiscFiles else {
            if drive.media.latestSessionReadFailed {
                showInfoAlert(title: L10n.tr("alert.backup_incomplete.title"), message: L10n.tr("alert.backup_incomplete.message"))
            } else {
                showInfoAlert(title: L10n.tr("alert.disc_not_ready.title"), message: L10n.tr("alert.disc_not_ready.message"))
            }
            return
        }

        let panel = NSSavePanel()
        panel.title = L10n.tr("panel.backup_iso.title")
        let baseName = StagingPlanner.sanitizeVolumeName(drive.media.bestDisplayVolumeName ?? BurnConfiguration.defaultDateVolumeName())
        panel.nameFieldStringValue = "\(baseName).iso"
        panel.allowedContentTypes = [UTType(filenameExtension: "iso") ?? .data]
        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }

        let ignoreJunk = ignoreMacOSMetadata
        let backupMsg: String
        if drive.media.recoveryInfo != nil {
            backupMsg = L10n.tr("progress.backup.msg_earlier")
        } else if drive.media.usesRawSessionReader {
            backupMsg = L10n.tr("progress.backup.msg_raw")
        } else {
            backupMsg = L10n.tr("progress.backup.msg_default")
        }
        let (opID, cancelHandle) = beginOperation(
            kind: .backupISO,
            phase: L10n.tr("progress.backup.phase"),
            message: backupMsg
        )

        Task {
            do {
                _ = try await BurnEngine.backupDiscToISO(
                    drive: drive,
                    destinationURL: destinationURL,
                    ignoreMacOSMetadata: ignoreJunk,
                    cancelHandle: cancelHandle
                ) { [weak self] update in
                    Task { @MainActor [weak self] in
                        self?.receiveProgressUpdate(update, for: opID)
                    }
                }
                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: L10n.tr("progress.backup.done_phase"),
                        fractionCompleted: 1.0,
                        message: L10n.fmt("progress.iso.done_msg_format", destinationURL.lastPathComponent),
                        isFinished: true,
                        canCancel: false,
                        outputURL: destinationURL
                    ),
                    burnedItemIDsToRemove: nil
                )
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    func requestEraseCurrentDisc() {
        guard canEraseCurrentDisc, let drive = selectedDrive else { return }
        guard (drive.media.registryEntryID ?? 0) != 0 else {
            showError(BurnEngineError.cannotIdentifyMedia)
            return
        }
        activeModal = .eraseConfirm(drive)
    }

    func switchImageBurnConfirmToErase(from pending: PendingImageBurn) {
        guard case .imageBurnConfirm(let live) = activeModal, live.id == pending.id,
              let drive = selectedDrive, canEraseDiscIgnoringModal(drive) else { return }
        guard (drive.media.registryEntryID ?? 0) != 0 else {
            showError(BurnEngineError.cannotIdentifyMedia)
            return
        }
        activeModal = .eraseConfirm(drive)
    }

    func isEraseTargetStillInserted(_ drive: DriveInfo) -> Bool {
        guard !isSelectedDriveDeepProbePending, let current = selectedDrive, current.id == drive.id,
              !probeTracker.isInFlight(driveID: current.id),
              drive.media.isSameInsertedDisc(as: current.media),
              DiscRecoveryPolicy(drive: current).canEraseDisc else {
            return false
        }
        return true
    }

    func executeErase(drive: DriveInfo, complete: Bool) {
        guard case .eraseConfirm(drive) = activeModal, !isOperationRunning, !isSelectedDriveDeepProbePending,
              isEraseTargetStillInserted(drive) else { return }

        let (opID, cancelHandle) = beginOperation(
            kind: .erase,
            phase: complete ? L10n.tr("progress.erase.complete_phase") : L10n.tr("progress.erase.quick_phase"),
            message: L10n.tr("progress.erase.msg"),
            canCancel: false
        )

        Task {
            do {
                try await BurnEngine.eraseDisc(
                    drive: drive,
                    complete: complete,
                    cancelHandle: cancelHandle
                ) { [weak self] update in
                    Task { @MainActor [weak self] in
                        self?.receiveProgressUpdate(update, for: opID)
                    }
                }
                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: L10n.tr("progress.erase.done_phase"),
                        fractionCompleted: 1.0,
                        message: L10n.tr("progress.erase.done_msg"),
                        isFinished: true,
                        canCancel: false
                    ),
                    burnedItemIDsToRemove: nil
                )
            } catch {
                failOperation(for: opID, error: error)
            }
        }
    }

    // MARK: - Operation Lifecycle & Race Guards

    private func beginOperation(
        kind: ActiveOperationKind,
        phase: String,
        message: String,
        canCancel: Bool = true
    ) -> (UUID, OperationCancelHandle) {
        let opID = UUID()
        let cancelHandle = OperationCancelHandle()
        activeOperationID = opID
        activeOperationFinished = false
        activeOperationKind = kind
        operationResult = nil
        activeCancelHandle = cancelHandle
        frozenDiscState = liveDiscState
        frozenIsLiveUDFVATWritable = isLiveUDFVATWritable
        frozenDrive = selectedDrive
        frozenRecoveryPolicy = recoveryPolicy
        needsPostOperationRefresh = kind.isHardwareWrite
        activeOperation = OperationUpdate(
            phase: phase,
            message: message,
            canCancel: canCancel
        )
        activeModal = .operationProgress
        record(.begin)
        startProgressWatch(for: opID)

        sleepActivityToken = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .userInitiated],
            reason: "DiscDeck optical disc operation"
        )
        return (opID, cancelHandle)
    }

    private func startProgressWatch(for id: UUID) {
        stopProgressWatch()
        lastProgress = .now
        let delay = progressDelay
        inactivityTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let stamp = self?.lastProgress else { return }
                try? await Task.sleep(until: max(stamp.advanced(by: delay), ContinuousClock.now.advanced(by: delay / 4)),
                                      clock: .continuous)
                guard !Task.isCancelled, let self, self.activeOperationID == id, !self.activeOperationFinished else { return }
                if self.lastProgress.duration(to: .now) >= delay && self.nameConflicts == nil {
                    if !self.operationDelayed { self.record(.delayed) }
                    self.operationDelayed = true
                }
            }
        }
    }

    private func stopProgressWatch() {
        inactivityTask?.cancel()
        inactivityTask = nil
        cancelGraceTask?.cancel()
        cancelGraceTask = nil
        operationDelayed = false
        cancellationPending = false
    }

    private func cancelRunningOperation() {
        guard isOperationRunning, let id = activeOperationID, let handle = activeCancelHandle,
              !cancellationPending else { return }
        cancellationPending = true
        record(.cancelled)
        handle.cancel()
        // Once cancelled, a preflight cannot cross beginMediaOperation().
        // A submitted writer must remain attached to its firmware observer.
        let preparing = activeOperationKind?.hasCancellablePreflight == true && !handle.hasBegunMediaOperation
        let mounted = activeOperationKind?.isMountedOperation == true
        guard activeOperationKind?.isHardwareWrite == false || preparing || mounted else { return }
        let delay = cancelGraceDelay
        cancelGraceTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.activeOperationID == id, self.isOperationRunning else { return }
            if self.activeOperationKind != .buildISO, let id = self.frozenDrive?.id {
                DriveIOGate.shared.notifyWhenReleased(driveID: id, pendingMediaChange: mounted && !preparing)
                self.needsPostOperationRefresh = true
            }
            if mounted {
                self.failOperation(for: id, error: BurnEngineError.mountedOperationPending)
                return
            }
            self.failOperation(for: id, error: preparing
                ? BurnEngineError.operationTimedOut(L10n.tr("error.prep_stopped_timeout"))
                : LocalizedUserError(title: L10n.tr("error.command_failed.title"), message: L10n.tr("error.stop_pending_file")))
        }
    }

    private func receiveProgressUpdate(_ update: OperationUpdate, for opID: UUID) {
        guard activeOperationID == opID, !activeOperationFinished, nameConflicts == nil else { return }
        if update.isFinished || update == activeOperation { return }
        operationDelayed = false
        lastProgress = .now
        if !update.canCancel || update.check != nil {
            showCancelBurnConfirm = false
        }
        activeOperation = update
    }

    private func finishOperation(
        for opID: UUID,
        update: OperationUpdate,
        burnedItemIDsToRemove: Set<UUID>?,
        unconfirmed: Bool = false
    ) {
        guard activeOperationID == opID, !activeOperationFinished else { return }
        operationResult = unconfirmed ? .notConfirmed : update.isError ? .failed : .success
        record(unconfirmed ? .unconfirmed : update.isError ? .failed : .finished)
        activeOperationFinished = true
        stopProgressWatch()
        showCancelBurnConfirm = false
        endSleepActivity()
        activeOperation = update
        if let burnedIDs = burnedItemIDsToRemove, !burnedIDs.isEmpty {
            stagedItems.removeAll { burnedIDs.contains($0.id) }
            selectedStagedIDs.subtract(burnedIDs)
            reconcileOversizedRule()
        }
        if let reply = terminationCompletionHandler {
            terminationCompletionHandler = nil
            if isHardwareOperationInProgress { reply(false) }
            else {
                cleanupOnTerminate()
                reply(true)
                return
            }
        }
        if needsPostOperationRefresh {
            schedulePostOperationRescan()
        }
    }

    private func failOperation(for opID: UUID, error: Error) {
        guard activeOperationID == opID, !activeOperationFinished else { return }
        let submitted = activeOperationKind?.isHardwareWrite == true && activeOperationKind != .testBurn
            && activeCancelHandle?.hasBegunMediaOperation == true
        let failure = OperationResult.failure(error, submitted: submitted)
        operationResult = failure.result
        if operationResult != .stopped { record(operationResult == .notConfirmed ? .unconfirmed : .failed) }
        activeOperationFinished = true
        stopProgressWatch()
        showCancelBurnConfirm = false
        endSleepActivity()
        let info = error is CancellationError ? BurnEngineError.cancelled.presentableInfo : BurnEngineError.presentable(from: error)
        let interrupted = failure.interrupted
        activeOperation = OperationUpdate(
            phase: interrupted ? L10n.tr("progress.revive.done_uncertain") : info.title,
            message: interrupted ? L10n.tr("progress.interrupted_msg") : info.message,
            isFinished: true,
            isError: true,
            canCancel: false,
            technicalDetail: info.technicalDetail
        )
        if let reply = terminationCompletionHandler {
            terminationCompletionHandler = nil
            if isHardwareOperationInProgress { reply(false) }
            else {
                cleanupOnTerminate()
                reply(true)
                return
            }
        }
        if needsPostOperationRefresh || (error as? BurnEngineError).map({
            if case .mediaChanged = $0 { return true }
            if case .driveDisconnected = $0 { return true }
            return false
        }) == true {
            schedulePostOperationRescan()
        }
    }

    private func schedulePostOperationRescan() {
        needsPostOperationRefresh = false
        pendingRescanID = UUID()
        Task { await refreshHardware(bypassCache: true) }
    }

    private func endSleepActivity() {
        if let token = sleepActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            sleepActivityToken = nil
        }
    }

    func requestCancelActiveOperation() {
        guard !activeOperationFinished, activeOperation?.canCancel == true,
              activeOperation?.check != .verifyFiles else { return }
        // During verification, writing & session close are already finished and the disc is intact.
        if (activeOperationKind == .burnWriteOnce || activeOperationKind == .reviveDisc)
            && activeOperation?.check == nil {
            showCancelBurnConfirm = true
        } else {
            confirmCancelActiveOperation()
        }
    }

    func confirmCancelActiveOperation() {
        showCancelBurnConfirm = false
        guard isOperationRunning, activeOperation?.canCancel == true,
              activeOperation?.check != .verifyFiles else { return }
        cancelRunningOperation()
    }

    func dismissOperationSheet() {
        guard isOperationSheetPresented, activeOperationFinished else { return }
        activeModal = nil
        activeOperation = nil
        operationResult = nil
        activeOperationKind = nil
        activeOperationID = nil
        activeCancelHandle = nil
        activeOperationFinished = false
        frozenDiscState = nil
        frozenIsLiveUDFVATWritable = nil
        frozenDrive = nil
        frozenRecoveryPolicy = nil
        showCancelBurnConfirm = false
        reconcileDiscBrowserContext()
        reconcileSpeedAndTestSelection()
        reconcileOversizedRule()
    }

    // MARK: - Utilities & Diagnostics

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copyXorrisoInstallCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("brew install xorriso", forType: .string)
        showToast(L10n.tr("toast.copied_install_cmd"))
    }

    @discardableResult
    func copyDiagnosticsReport() -> Bool {
        let report = diagnosticsReport()
        NSPasteboard.general.clearContents()
        let copied = NSPasteboard.general.setString(report, forType: .string)
        if !isOperationSheetPresented { showToast(copied ? L10n.tr("toast.copied_diagnostics_ok") : L10n.tr("toast.copied_diagnostics_fail")) }
        return copied
    }

    func diagnosticsReport() -> String {
        var lines: [String] = []
        lines.append("DiscDeck Diagnostics (\(ISO8601DateFormatter().string(from: Date())))")
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
            lines.append("DiscDeck \(version) (\(build)) · Locale: \(L10n.activeLanguage)")
        } else {
            lines.append("Locale: \(L10n.activeLanguage)")
        }
        lines.append("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        if let update = activeOperation, update.isFinished && update.isError {
            lines.append("Last Result: \(update.phase)")
        }
        if !recentEvents.isEmpty {
            lines.append("Recent Events (UTC):")
            lines += recentEvents
        }
        let liveStatusText = isLiveUDFVATWritable ? L10n.tr("disc_state.vat.writable") : liveDiscState.statusLabel
        lines.append("State: \(liveDiscState.rawValue) (\(liveStatusText))")
        lines.append("Drives: \(drives.count)")
        for drive in drives {
            lines.append("--- Drive: \(drive.name) ---")
            lines.append("  Model/Firmware: \(drive.vendor ?? "-") \(drive.product ?? "-") / \(drive.firmwareRevision ?? "-")")
            lines.append("  Interconnect/Source: \(drive.interconnect ?? "-") / \(drive.source)")
            lines.append("  Can Write: \(drive.capabilities.canWrite ? "yes" : "no") (\(drive.capabilities.supportedMediaTags.joined(separator: ", ")))")
            if !drive.burnSpeedOptions.isEmpty {
                lines.append("  Supported Speeds: \(drive.burnSpeedOptions.map(\.label).joined(separator: ", "))")
            }
            lines.append("  Hardware Test Write: \(drive.supportsHardwareTestWriteForCurrentMedia ? "yes" : "no")")
            let m = drive.media
            lines.append("  Media: \(m.state.rawValue), type=\(m.mediaType ?? "-"), blank=\(m.isBlank), appendable=\(m.isAppendable), erasable=\(m.isErasable), overwritable=\(m.isOverwritable)")
            lines.append("  Sessions/Tracks: \(m.sessionCount) / \(m.trackCount), used=\(ByteFormatting.string(from: m.usedBytes)), available=\(ByteFormatting.string(from: m.availableWritableBytes))")
            lines.append("  Device: \(m.bsdName ?? "-"), mount=\(m.volumePath ?? "-"), label=\(m.bestDisplayVolumeName ?? "-"), readOnly=\(m.volumeIsReadOnly.map(String.init) ?? "-")")
            if let recovery = m.recoveryInfo {
                lines.append("  Session Recovery: session=\(recovery.baseline.recoveredSessionNumber) (startLBA=\(recovery.baseline.recoveredSessionStartLBA), fs=\(recovery.filesystemKind.rawValue), entries=\(recovery.recoveredEntryCount), strategy=\(recovery.strategy))")
                for skipped in recovery.skippedSessions {
                    lines.append("    Skipped S\(skipped.sessionNumber) (Tracks \(skipped.trackNumbers)): LBA \(skipped.startLBA)..\(skipped.endLBA) [\(skipped.evidence.rawValue)] \(skipped.detail)")
                }
            } else if m.latestSessionReadFailed {
                lines.append("  Raw Session Read: failed (no recoverable earlier session)")
            } else if m.usesRawSessionReader {
                lines.append("  Raw Session Read: enabled (startLBA=\(m.latestSessionStartLBA), entries=\(m.rawSessionEntryTotalCount ?? m.existingFiles.count), finderMountedOlderSession=\(m.finderMountedOlderSession))")
            }
            if let analysis = m.formatAnalysis {
                lines.append("  Filesystem: \(analysis.detectedFormatTags.joined(separator: " + "))")
            }
            if !m.tracks.isEmpty {
                for t in m.tracks {
                    lines.append("  Track \(t.trackNumber) (S\(t.sessionNumber)): start=\(t.startLBA), size=\(t.trackSizeBlocks), nwa=\(t.nextWritableAddress.map(String.init) ?? "-"), open=\(t.isOpen)")
                }
            }
        }
        lines.append("Toolchain: hdiutil=\(snapshot.toolchain.hdiutilPath ?? "none"), drutil=\(snapshot.toolchain.drutilPath ?? "none"), xorriso=\(snapshot.toolchain.xorrisoPath ?? "none")")
        if let ver = snapshot.toolchain.xorrisoVersion {
            lines.append("xorriso Version: \(ver)")
        }
        if !snapshot.usbDevices.isEmpty {
            lines.append("USB Devices:")
            for usb in snapshot.usbDevices {
                lines.append("  - \(usb.name) [\(usb.vendorProductID ?? "-")] \(usb.modeLabel)")
            }
        }
        if !snapshot.warnings.isEmpty {
            lines.append("System Warnings:")
            for w in snapshot.warnings {
                lines.append("  - \(w)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func isDiscImageURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "iso" || ext == "cdr" || ext == "dmg"
    }

    private func showError(_ error: Error) {
        let info = BurnEngineError.presentable(from: error)
        showInfoAlert(title: info.title, message: info.message)
    }

    func showInfoAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
        isAlertPresented = true
    }

    func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(3.0))
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}
