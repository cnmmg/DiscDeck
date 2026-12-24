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
        case .isoMultiSession: "以后继续添加"
        case .liveUDFVAT: "U 盘模式（可改名和整理）"
        case .finalizedArchive: "一次刻完"
        }
    }

    var explanation: String {
        switch self {
        case .isoMultiSession: "保留原文件，下次有足够空间时可以再加。"
        case .liveUDFVAT: "像 U 盘一样添加、改名、移动或删除文件，删除不会腾出空间。"
        case .finalizedArchive: "适合归档或交给别人。写完就封盘，不能再添加文件。"
        }
    }

    func displayTitle(for media: MediaInfo?) -> String {
        if self == .liveUDFVAT && media?.supportsRewritableLiveUDFFormat == true {
            return "U 盘模式（直接读写）"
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
                ? "初始化为直接读写 U 盘（耗时较长，可写性取决于光驱）。"
                : "初始化后像 U 盘一样直接添加或删除文件，删除可腾出空间。"
        case .finalizedArchive:
            return "适合归档或交给别人。写完就封盘，以后要重用需先擦除。"
        }
    }
}

enum BlankRewritableMode: String, CaseIterable, Equatable {
    case usbDriveMode
    case archiveBurn

    var title: String {
        switch self {
        case .usbDriveMode: "U 盘模式（直接读写）"
        case .archiveBurn: "一次刻完（归档）"
        }
    }

    var explanation: String {
        switch self {
        case .usbDriveMode: "初始化后像 U 盘一样直接添加或删除文件，删除可腾出空间。"
        case .archiveBurn: "整盘刻录，兼容更多设备。以后要重用这张盘，需要先擦除。"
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
        volume = drive.media.bestDisplayVolumeName ?? drive.media.mediaType ?? "光盘"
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
        case .success: "完成"
        case .notConfirmed: "我知道了"
        case .stopped, .failed: "关闭"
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
        case .burnWriteOnce: "刻录"
        case .burnRewritable: "写入可擦写盘"
        case .reviveDisc: "恢复光盘"
        case .testBurn: "模拟刻录"
        case .erase: "擦除"
        case .buildISO: "制作镜像"
        case .backupISO: "备份光盘"
        case .extractFiles: "导出"
        case .clipboardCopy: "读取所选文件"
        case .checkAndEject: "检查并弹出"
        case .deleteFiles: "删除"
        case .addFiles: "添加文件"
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
    private enum Event: String {
        case started = "应用启动", disconnected = "光驱断开", sleep = "系统即将休眠", wake = "系统已唤醒"
        case discoveryFailed = "无法检测光驱", scanTimedOut = "检测光驱超时", discovered = "重新检测完成"
        case probeFailed = "读取盘片失败", probeTimedOut = "读取盘片超时", loading = "光盘长时间未就绪"
        case folderTimedOut = "读取目录超时", trayTimedOut = "托盘响应超时", released = "光驱占用已解除"
        case begin = "开始操作", cancelled = "请求停止", delayed = "长时间没有进度"
        case failed = "操作未完成", finished = "操作完成", unconfirmed = "结果尚未确认", forcedQuit = "请求强制退出"
    }
    @ObservationIgnored private var eventLogger: Logger?
    private(set) var recentEvents: [String] = []

    private func record(_ event: Event) {
        let operation = isOperationRunning ? activeOperationKind?.diagnosticName : nil
        let label = event.rawValue + (operation.map { " · \($0)" } ?? "")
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
        if pendingStagingTasks > 0 { return "正在统计文件大小…" }
        if needsStagingMeasurement { return "文件大小尚未确认，请返回列表重新统计。" }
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
            showToast("名称里不能有“/”。要更改文件夹，请选择“移动到…”。")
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
            showToast("请输入文件名，或用“文件夹/文件名”指定位置。")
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
            return "光驱还没有结束上一次写入。请保持供电，等光驱释放后再检测。"
        }
        if DriveIOGate.shared.waitingForRelease(driveID: drive.id) {
            return "系统仍在等待光驱结束上一次操作。请保持连接，操作结束后会自动重新检测。"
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
        showToast("光盘状态有变化，请检查光驱和光盘后重新确认。")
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

    var ejectActionLabel: String { checksBeforeEject ? "检查并弹出" : "弹出光盘" }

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
                return "上次刻录未完成"
            }
            if effectiveRecoveryPolicy.canReviveInPlace {
                return "可修复光盘"
            }
            return "仅能查看较早的文件"
        }
        if discState == .windowsUDFVAT {
            return effectiveIsLiveUDFVATWritable ? "U 盘模式 · 可整理文件" : "U 盘模式 · 仅可读取"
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
            let amount = needsStagingMeasurement ? "" : "（\(ByteFormatting.string(from: summary.payloadBytes))）"
            changes.append("待写入 \(summary.itemCount) 项\(amount)")
        }
        if includeMoves && pendingVolumeName != nil {
            changes.append("修改光盘名称")
        }
        if includeMoves && !pendingMoves.isEmpty {
            changes.append("重命名或移动 \(pendingMoves.count) 项")
        }
        if includeDeletes && !pendingUDFDeletes.isEmpty {
            changes.append("删除 \(pendingUDFDeletes.count) 项")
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
        if !isISOBuilderMode && connectionUnstable { return "光驱已断开，正在重新检测…" }
        if isLiveUDFVATWritable && volumeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请输入光盘名称。"
        }
        if isLiveUDFVATWritable && moveConflict { return "有文件要同时移动、删除或覆盖，请撤销其中一项。" }
        let hasLiveUDFEdits = isLiveUDFVATWritable && hasPendingDiscEdits
        guard !stagedItems.isEmpty || hasLiveUDFEdits else { return nil }
        if let stagingSizeIssue { return stagingSizeIssue }
        if effectiveStagedItems.isEmpty && !hasLiveUDFEdits {
            return "已忽略所有文件。请添加其他文件，或在设置中关闭忽略选项。"
        }
        if !missingSourceIDs.isEmpty {
            return "找不到 \(missingSourceIDs.count) 个文件，请从列表移除后重新添加。"
        }
        if !isISOBuilderMode {
            if liveDiscState == .appendable && !snapshot.toolchain.hasXorriso {
                return "缺少刻录组件，请查看安装说明。"
            }
            if !isLiveUDFVATWritable && !conflictingItemIDs.isEmpty {
                return "有 \(conflictingItemIDs.count) 项与盘内文件重名，请改名或从列表移除。"
            }
            if !oversizedForCurrentModeIDs.isEmpty {
                return "这种刻录方式不支持超过 4 GB 的单个文件。"
            }
            if stagingSummary.exceedsCapacity {
                return "超出剩余空间约 \(ByteFormatting.string(from: stagingSummary.excessBytes))"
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
            return "找不到 \(missingSourceIDs.count) 个文件，请从列表移除后重新添加。"
        }
        if case .appendNewISOSession = recovery.strategy {
            if !snapshot.toolchain.hasXorriso {
                return "需要安装刻录组件才能修复这张光盘。"
            }
            if !conflictingItemIDs.isEmpty {
                return "有 \(conflictingItemIDs.count) 项与盘内文件重名，请改名或从列表移除。"
            }
            if !oversizedForCurrentModeIDs.isEmpty {
                return "修复时无法添加超过 4 GB 的单个文件。"
            }
        }
        if !effectiveStagedItems.isEmpty && stagingSummary.exceedsCapacity {
            return "超出剩余空间约 \(ByteFormatting.string(from: stagingSummary.excessBytes))"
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
        if isISOBuilderMode { return "存到 Mac" }
        if drives.count > 1 { return "" }
        return workspaceDrive?.name ?? ""
    }

    var isoCapacityHint: String {
        if pendingStagingTasks > 0 { return "正在统计文件大小…" }
        if needsStagingMeasurement { return "大小待确认" }
        let items = effectiveStagedItems
        let bytes = stagingSummary.payloadBytes
        guard !items.isEmpty else { return "添加文件，制作 ISO 镜像" }
        let formatted = ByteFormatting.string(from: bytes)
        return "共 \(items.count) 项 · \(formatted)"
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
                    self.probeFailures[driveID] = (signature, "光驱未能读出盘片数据。请检查盘面和连接后重新检测。")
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
        panel.title = target != nil ? "选择要写入光盘的文件或文件夹" : "选择文件或文件夹"
        panel.prompt = target != nil ? "下一步" : "添加"
        if target != nil { panel.message = "下一步会显示写入位置，确认后才会写入光盘。" }
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        guard target == (canEditMountedFiles ? selectedDrive.map(ConfirmedBurnTarget.init) : nil),
              folder == discBrowsePathComponents else {
            showToast("目标已改变，请重新选择文件。")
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
              request.volume == (drive.media.bestDisplayVolumeName ?? drive.media.mediaType ?? "光盘")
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
            let skippedNotice = "已跳过 \(skipped) 项 Mac 隐藏文件。"
            if result.failures > 0 {
                var lines = result.examples
                if result.failures > lines.count { lines.append("另有 \(result.failures - lines.count) 项未能添加。") }
                if skipped > 0 { lines.append(skippedNotice) }
                lines.append("请检查原文件是否可用，再重新选择。")
                showInfoAlert(title: "\(result.failures) 项未能添加", message: lines.joined(separator: "\n"))
            } else if skipped > 0 {
                showToast(skippedNotice)
            } else if droppedWhileInSubfolder && !additions.isEmpty {
                showToast(isLiveUDFVATWritable
                          ? "已添加到列表；新文件会写入光盘最外层，保存后也可移动到文件夹。"
                          : "已添加到列表；新文件会写入光盘最外层。")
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
        showToast("请先拷贝文件或文件夹。")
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
            showToast("单个文件超过 4 GB，请选“\(usbTitle)”或“一次刻完”。")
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
        let (opID, cancel) = beginOperation(kind: .addFiles, phase: "正在准备文件",
                                          message: "正在检查文件名和可用空间…")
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
                    phase: "已添加 \(added.count) 项", fractionCompleted: 1, message: "",
                    isFinished: true, canCancel: false), burnedItemIDsToRemove: nil)
                dismissOperationSheet()
                let message = added.count == 1 ? "已添加“\(added[0])”" : "已添加 \(added.count) 项"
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
        let (opID, cancel) = beginOperation(kind: .deleteFiles, phase: "正在删除",
                                       message: "请保持光驱连接。", canCancel: false)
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
                    phase: "已删除 \(entries.count) 项", fractionCompleted: 1, message: "",
                    isFinished: true, canCancel: false), burnedItemIDsToRemove: nil)
                dismissOperationSheet()
                showToast("已从光盘删除 \(entries.count) 项")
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
            self.showInfoAlert(title: "光驱没有确认弹出", message: "请等待光驱结束操作，检查托盘状态后再重新检测。")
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
            kind: .checkAndEject, phase: "正在保存并核对目录",
            message: "正在检查文件名和大小。请等光盘弹出后再断开光驱。", canCancel: false)
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try BurnEngine.checkAndEjectDVD(drive, cancelHandle: cancel)
                }.value
                finishOperation(for: opID, update: OperationUpdate(
                    phase: "光盘已弹出", fractionCompleted: 1,
                    message: "光盘上的文件名、文件夹和大小与访达一致。", isFinished: true,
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
            showInfoAlert(title: "访达暂时打不开光盘", message: "请稍后刷新光驱再试。")
            return
        }
        let generation = connectionGeneration
        Task { [weak self] in
            let mounted = await Task.detached { HardwareScanner.hasCurrentMount(drive) }.value
            guard let self, self.connectionGeneration == generation, self.selectedDriveID == drive.id,
                  self.selectedDrive?.media.registryEntryID == drive.media.registryEntryID,
                  self.selectedDrive?.media.volumePath == path, !self.isOperationRunning else { return }
            guard mounted else {
                self.showInfoAlert(title: "光盘挂载状态已变化", message: "请重新检测光驱，再打开访达。")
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
            self.showInfoAlert(title: "读取目录超时", message: "已返回光盘根目录。请检查连接，等待光驱停止读取后再试。")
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
        showToast("已拷贝 \(urls.count) 项，在目标文件夹按 ⌘V 粘贴")
        return true
    }

    func copySelectedDiscEntriesToClipboard(entries overrideEntries: [DiscFileEntry]? = nil) {
        guard !hasModalSheetOpen, let drive = selectedDrive, canReadCurrentDiscFiles else { return }
        let targets = overrideEntries ?? selectedDiscEntries
        guard !targets.isEmpty else {
            showToast("请先在光盘文件列表中选择至少一项")
            return
        }

        // Validate mounted URLs and materialize raw entries off the main thread.
        let pasteboardRevision = NSPasteboard.general.changeCount
        let sourceLabel = drive.media.recoveryInfo != nil ? "较早的版本" : "光盘"
        let cacheRoot = clipboardCacheURLForCurrentDisc()
        let (opID, cancelHandle) = beginOperation(
            kind: .clipboardCopy,
            phase: "正在准备拷贝",
            message: targets.count == 1
                ? "正在从\(sourceLabel)读取「\(targets[0].name)」…"
                : "正在从\(sourceLabel)读取选中的 \(targets.count) 项…"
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
                    throw BurnEngineError.commandFailed("剪贴板已有新内容，未覆盖。请重新选择要拷贝的文件。")
                }
                pb.clearContents()
                guard pb.writeObjects(readyURLs as [NSURL]) else {
                    throw BurnEngineError.commandFailed("无法写入剪贴板，请重新拷贝文件。")
                }
                lastClipboardPasteboardChangeCount = pb.changeCount

                // Auto-close progress sheet immediately so the user can switch to Finder and press ⌘V right away!
                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: "已拷贝到剪贴板",
                        fractionCompleted: 1.0,
                        message: "已拷贝 \(readyURLs.count) 项，在目标文件夹按 ⌘V 粘贴。",
                        isFinished: true,
                        canCancel: false
                    ),
                    burnedItemIDsToRemove: nil
                )
                dismissOperationSheet()
                showToast("已拷贝 \(readyURLs.count) 项，在目标文件夹按 ⌘V 粘贴")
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
        let sourceLabel = drive.media.recoveryInfo != nil ? "较早的版本" : "光盘"
        let cacheRoot = clipboardCacheURLForCurrentDisc()
        let (opID, cancelHandle) = beginOperation(
            kind: .clipboardCopy,
            phase: "正在打开文件",
            message: "正在从\(sourceLabel)读取「\(entry.name)」…"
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
                    throw BurnEngineError.commandFailed("没有可打开的文件，请重新读取光盘。")
                }
                _ = try await NSWorkspace.shared.open(first, configuration: NSWorkspace.OpenConfiguration())
                guard activeOperationID == opID, !activeOperationFinished, !cancelHandle.isCancelled else {
                    throw BurnEngineError.cancelled
                }
                finishOperation(
                    for: opID,
                    update: OperationUpdate(phase: "已打开", fractionCompleted: 1.0, message: "已打开「\(entry.name)」。", isFinished: true, canCancel: false),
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
            showToast("请先选择要导出的文件或文件夹")
            return
        }
        if targets.count == 1, let single = targets.first {
            exportDiscFileEntry(single)
            return
        }

        let panel = NSOpenPanel()
        panel.title = "为选中的 \(targets.count) 项选择导出位置"
        panel.prompt = "导出到此处"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let destinationDir = panel.url else { return }

        let (opID, cancelHandle) = beginOperation(
            kind: .extractFiles,
            phase: "正在导出选中的文件",
            message: "正在导出选中的 \(targets.count) 项文件…"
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
                        phase: "导出完成",
                        fractionCompleted: 1.0,
                        message: "已将选中的 \(targets.count) 项导出到「\(destinationDir.lastPathComponent)」。",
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
            panel.title = "选择「\(entry.name)」的导出位置"
            panel.prompt = "导出到此处"
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let parentDir = panel.url else { return }
            destinationURL = parentDir
        } else {
            let panel = NSSavePanel()
            panel.title = "导出「\(entry.name)」"
            panel.nameFieldStringValue = entry.name
            guard panel.runModal() == .OK, let target = panel.url else { return }
            destinationURL = target
        }

        let (opID, cancelHandle) = beginOperation(
            kind: .extractFiles,
            phase: "正在导出文件",
            message: "正在从光盘导出「\(entry.name)」…"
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
                        phase: "导出完成",
                        fractionCompleted: 1.0,
                        message: "已导出为「\(output.lastPathComponent)」。",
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
        panel.title = "选择导出位置"
        panel.prompt = "导出到此处"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let parentDir = panel.url else { return }

        let folderName = StagingPlanner.sanitizeVolumeName(
            drive.media.bestDisplayVolumeName ?? BurnConfiguration.defaultDateVolumeName()
        )
        let ignoreJunk = ignoreMacOSMetadata

        let sourceLabel = drive.media.recoveryInfo != nil ? "较早的版本" : "光盘"
        let (opID, cancelHandle) = beginOperation(
            kind: .extractFiles,
            phase: "正在导出全部文件",
            message: "正在从\(sourceLabel)导出全部文件…"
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
                        phase: "导出完成",
                        fractionCompleted: 1.0,
                        message: "已将文件导出到“\(destinationDir.lastPathComponent)”。",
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
            phase: isSealOnly ? "准备结束上次刻录" : "准备修复光盘",
            message: isSealOnly ? "正在检查上次刻录的状态…" : "正在检查可读取的文件…"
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
                switch outcome.completedStep {
                case .sessionWrittenAndVerified:
                    phase = "光盘已修复"
                    isError = false
                    message = Self.repairMessage(outcome)
                case .sessionWritten:
                    phase = "已写入，尚未确认文件是否完整"
                    isError = true
                    message = outcome.warningMessage ?? "请等光盘重新加载后检查文件，不要重复写入。"
                case .damagedTrackSealed:
                    phase = "上次刻录已结束"
                    isError = false
                    message = outcome.warningMessage ?? "待刻录的文件已保留。正在检查这张光盘能否继续添加文件。"
                case .mutatedMediaUncertainState:
                    phase = "操作中断，结果尚未确认"
                    isError = true
                    message = outcome.warningMessage ?? "请等光盘重新加载后检查文件，不要重复写入。待刻录列表已保留。"
                case .none:
                    phase = "未开始写入"
                    isError = true
                    message = outcome.warningMessage ?? "没有写入任何文件。正在重新读取光盘。"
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
        succeeded ? "光盘已弹出。" : "未能自动弹出，请稍后手动弹出。无需再次刻录。"
    }

    static func savedMessage(_ outcome: LiveUDFWriteOutcome, finalized: Bool) -> String {
        let status = finalized ? "光盘已封盘，不能再添加文件。" : ""
        if let ejected = outcome.ejectSucceeded { return status + ejectionMessage(ejected) }
        if outcome.remountAttempted && !outcome.remountSucceeded {
            return status + "访达暂时打不开光盘，请稍后刷新，不要重复写入。"
        }
        return finalized ? status : "正在重新读取光盘，请稍候。"
    }

    static func repairMessage(_ outcome: DiscRevivalOutcome) -> String {
        let status = "光盘目录已更新。请打开重要文件，检查内容是否完整。"
        if let ejected = outcome.ejectSucceeded {
            return ejected ? "光盘已弹出。请重新放入光盘，检查重要文件是否完整。" : status + ejectionMessage(false)
        }
        return outcome.warningMessage ?? status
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
            ? "准备模拟刻录"
            : (isLiveUDFSync ? "准备保存" : (isAppend ? "准备添加文件" : "准备刻录"))
        let (opID, cancelHandle) = beginOperation(
            kind: kind,
            phase: phaseTitle,
            message: intendedTestBurn ? "只做测试，不会写入光盘。" : "正在准备文件…"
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
                    ? "模拟刻录完成"
                    : (isLiveUDFSync ? "已保存到光盘" : (isAppend ? "文件已添加" : "刻录完成"))
                let completionMessage: String
                if intendedTestBurn {
                    completionMessage = "测试通过，未写入光盘。取消勾选“模拟刻录”后即可正式刻录。"
                } else if isLiveUDFSync {
                    completionMessage = Self.savedMessage(liveOutcome, finalized: config.finalizeDisc)
                } else {
                    completionMessage = "文件已写入光盘。"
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
            return "请放入支持 U 盘模式的可擦写光盘。"
        }
        if (drive.media.registryEntryID ?? 0) == 0 {
            return "无法确认这张可擦写光盘的身份。请等待光驱稳定后重新检测。"
        }
        if !drive.media.isBlank {
            if probeTracker.isInFlight(driveID: drive.id) || !drive.media.deepProbeCompleted {
                return "正在检查光盘…"
            }
            if drive.media.latestSessionReadFailed || drive.media.recoveryInfo != nil {
                return "无法读全盘内文件。为保护原有数据，暂时不能初始化。"
            }
        }
        guard includeStagedFiles else { return nil }
        if let stagingSizeIssue { return stagingSizeIssue }
        if !missingSourceIDs.isEmpty {
            return "找不到 \(missingSourceIDs.count) 个文件，请从列表移除后重新添加。"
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
                return "待写入文件超出光盘容量约 \(ByteFormatting.string(from: summary.excessBytes))"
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
            phase: "准备初始化光盘",
            message: "正在检查光盘和文件…",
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
                    doneMessage = "光盘已初始化。访达暂时打不开光盘，请稍后刷新，不要再次初始化。"
                } else if drive.media.isCDRW {
                    doneMessage = "CD-RW 已初始化并读回核对。刷新后可查看访达是否允许修改。"
                } else {
                    doneMessage = "光盘已设为 U 盘模式，可以直接添加或删除文件。"
                }
                finishOperation(
                    for: opID,
                    update: OperationUpdate(
                        phase: "初始化完成",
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
            showInfoAlert(title: "没有可导出的有效文件", message: "请先添加至少一个有效文件或文件夹。")
            return
        }
        guard missingSourceIDs.isEmpty else {
            showInfoAlert(title: "部分源文件不可用", message: "列表中有文件已被移动或删除，请先移出后再导出。")
            return
        }

        let panel = NSSavePanel()
        panel.title = "保存为 ISO 镜像"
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
            phase: "正在制作 ISO",
            message: "正在整理要打包的文件…"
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
                        phase: "ISO 镜像已生成",
                        fractionCompleted: 1.0,
                        message: "已保存为“\(destinationURL.lastPathComponent)”。",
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
        panel.title = "选择要刻录的光盘镜像"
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
                    guard version.size > 0 else { throw BurnEngineError.burnFailed("所选镜像为空。") }
                    let format = OpticalFormatInspector.inspect(url: url)
                    guard let bytes = BurnEngine.estimateImageBurnBytes(for: url) else {
                        throw BurnEngineError.burnFailed("无法确认镜像所需空间。请检查文件格式与内容。")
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
            phase: intendedTestBurn ? "准备模拟刻录" : "准备刻录镜像",
            message: intendedTestBurn ? "正在模拟测试「\(imageURL.lastPathComponent)」…" : "正在准备刻录「\(imageURL.lastPathComponent)」…"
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
                        phase: intendedTestBurn ? "模拟刻录完成" : "镜像刻录完成",
                        fractionCompleted: 1.0,
                        message: intendedTestBurn
                            ? "测试通过，未写入光盘。"
                            : "「\(imageURL.lastPathComponent)」已完整刻录到光盘。",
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
                showInfoAlert(title: "暂时无法备份", message: "无法读全盘内文件。请刷新光驱后再试。")
            } else {
                showInfoAlert(title: "光盘尚未就绪", message: "暂时无法读取光盘，请稍后刷新光驱。")
            }
            return
        }

        let panel = NSSavePanel()
        panel.title = "备份光盘为 ISO 镜像"
        let baseName = StagingPlanner.sanitizeVolumeName(drive.media.bestDisplayVolumeName ?? BurnConfiguration.defaultDateVolumeName())
        panel.nameFieldStringValue = "\(baseName).iso"
        panel.allowedContentTypes = [UTType(filenameExtension: "iso") ?? .data]
        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }

        let ignoreJunk = ignoreMacOSMetadata
        let backupMsg: String
        if drive.media.recoveryInfo != nil {
            backupMsg = "正在备份较早版本中可读取的文件…"
        } else if drive.media.usesRawSessionReader {
            backupMsg = "正在读取盘内文件…"
        } else {
            backupMsg = "正在读取光盘文件…"
        }
        let (opID, cancelHandle) = beginOperation(
            kind: .backupISO,
            phase: "正在备份光盘",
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
                        phase: "光盘备份完成",
                        fractionCompleted: 1.0,
                        message: "已保存为「\(destinationURL.lastPathComponent)」。",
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
            phase: complete ? "正在完全擦除" : "正在快速擦除",
            message: "正在清空可擦写光盘，请勿拔出光驱…",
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
                        phase: "擦除完成",
                        fractionCompleted: 1.0,
                        message: "光盘已清空，可以重新刻录文件。",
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
                ? BurnEngineError.operationTimedOut("已停止准备，未提交写入或擦除。请等待光驱恢复。")
                : BurnEngineError.commandFailed("已请求停止，系统仍在结束文件操作。请等待设备响应后再试，并核对目标文件。"))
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
            phase: interrupted ? "操作中断，结果尚未确认" : info.title,
            message: interrupted ? "请保留原文件并保持光驱供电。等重新读盘后核对内容，先不要重复操作。" : info.message,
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
        showToast("已拷贝安装命令")
    }

    @discardableResult
    func copyDiagnosticsReport() -> Bool {
        let report = diagnosticsReport()
        NSPasteboard.general.clearContents()
        let copied = NSPasteboard.general.setString(report, forType: .string)
        if !isOperationSheetPresented { showToast(copied ? "已拷贝诊断信息到剪贴板" : "拷贝失败，请重试。") }
        return copied
    }

    func diagnosticsReport() -> String {
        var lines: [String] = []
        lines.append("DiscDeck 诊断信息 (\(ISO8601DateFormatter().string(from: Date())))")
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
            lines.append("DiscDeck \(version) (\(build))")
        }
        lines.append("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        if let update = activeOperation, update.isFinished && update.isError {
            lines.append("最近的结果 \(update.phase)")
        }
        if !recentEvents.isEmpty {
            lines.append("最近的操作与异常（UTC）")
            lines += recentEvents
        }
        let liveStatusText = isLiveUDFVATWritable ? "可整理文件，保存后生效" : liveDiscState.statusLabel
        lines.append("当前状态: \(liveDiscState.rawValue) (\(liveStatusText))")
        lines.append("光驱数量: \(drives.count)")
        for drive in drives {
            lines.append("--- 光驱: \(drive.name) ---")
            lines.append("  型号/固件: \(drive.vendor ?? "-") \(drive.product ?? "-") / \(drive.firmwareRevision ?? "-")")
            lines.append("  接口/来源: \(drive.interconnect ?? "-") / \(drive.source)")
            lines.append("  支持写入: \(drive.capabilities.canWrite ? "是" : "否") (\(drive.capabilities.supportedMediaTags.joined(separator: ", ")))")
            if !drive.burnSpeedOptions.isEmpty {
                lines.append("  支持倍速: \(drive.burnSpeedOptions.map(\.label).joined(separator: ", "))")
            }
            lines.append("  当前盘支持硬件模拟测试: \(drive.supportsHardwareTestWriteForCurrentMedia ? "是" : "否")")
            let m = drive.media
            lines.append("  盘片状态: \(m.state.rawValue), 类型=\(m.mediaType ?? "-"), blank=\(m.isBlank), appendable=\(m.isAppendable), erasable=\(m.isErasable), overwritable=\(m.isOverwritable)")
            lines.append("  区段/轨道: \(m.sessionCount) / \(m.trackCount), 已用=\(ByteFormatting.string(from: m.usedBytes)), 可用=\(ByteFormatting.string(from: m.availableWritableBytes))")
            lines.append("  设备节点: \(m.bsdName ?? "-"), 挂载路径=\(m.volumePath ?? "-"), 卷标=\(m.bestDisplayVolumeName ?? "-"), 只读=\(m.volumeIsReadOnly.map(String.init) ?? "-")")
            if let recovery = m.recoveryInfo {
                lines.append("  受损区段恢复: 已回溯到第 \(recovery.baseline.recoveredSessionNumber) 区段 (startLBA=\(recovery.baseline.recoveredSessionStartLBA), fs=\(recovery.filesystemKind.rawValue), entries=\(recovery.recoveredEntryCount), strategy=\(recovery.strategy))")
                for skipped in recovery.skippedSessions {
                    lines.append("    跳过区段 S\(skipped.sessionNumber) (Tracks \(skipped.trackNumbers)): LBA \(skipped.startLBA)..\(skipped.endLBA) [\(skipped.evidence.rawValue)] \(skipped.detail)")
                }
            } else if m.latestSessionReadFailed {
                lines.append("  最新区段直读: 失败（未找到可恢复的历史区段，需刷新重试）")
            } else if m.usesRawSessionReader {
                lines.append("  最新区段直读: 已启用（startLBA=\(m.latestSessionStartLBA), 文件项=\(m.rawSessionEntryTotalCount ?? m.existingFiles.count), 访达仅挂旧区段=\(m.finderMountedOlderSession)）")
            }
            if let analysis = m.formatAnalysis {
                lines.append("  文件系统: \(analysis.detectedFormatTags.joined(separator: " + "))")
            }
            if !m.tracks.isEmpty {
                for t in m.tracks {
                    lines.append("  Track \(t.trackNumber) (S\(t.sessionNumber)): start=\(t.startLBA), size=\(t.trackSizeBlocks), nwa=\(t.nextWritableAddress.map(String.init) ?? "-"), open=\(t.isOpen)")
                }
            }
        }
        lines.append("工具链: hdiutil=\(snapshot.toolchain.hdiutilPath ?? "无"), drutil=\(snapshot.toolchain.drutilPath ?? "无"), xorriso=\(snapshot.toolchain.xorrisoPath ?? "无")")
        if let ver = snapshot.toolchain.xorrisoVersion {
            lines.append("xorriso 版本: \(ver)")
        }
        if !snapshot.usbDevices.isEmpty {
            lines.append("USB 设备:")
            for usb in snapshot.usbDevices {
                lines.append("  - \(usb.name) [\(usb.vendorProductID ?? "-")] \(usb.modeLabel)")
            }
        }
        if !snapshot.warnings.isEmpty {
            lines.append("系统警告:")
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
