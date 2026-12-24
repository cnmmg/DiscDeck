
// Compiled alongside AppState in the same file by check-app-state.sh so the
// operation lifecycle remains private to the view model in the shipping app.
extension AppState {
    static func checkErasedDVDPlusRW() {
        let state = AppState(startMonitoring: false)
        let media = MediaInfo(state: .present, mediaType: "DVD+RW", mediaClass: .dvd,
                              isBlank: true, isAppendable: true, isOverwritable: true, isErasable: true,
                              blocksFree: 2295104, blocksOverwritable: 2295104, bsdName: "fake", registryEntryID: 101)
        var drive = DriveInfo(id: "dvd", name: "DVD", capabilities: DriveCapabilities(
            canWrite: true, writesDVD: true, writesDVDPlusRW: true), media: media)
        state.snapshot.drives = [drive]
        state.selectedDriveID = drive.id
        state.reconcileDiscBrowserContext()
        precondition(state.canFormatSelectedRewritableAsLiveUDF)
        state.requestFormatRewritableAsLiveUDF()
        guard case .formatLiveUDFConfirm(let target) = state.activeModal else {
            preconditionFailure("Missing initialization confirmation")
        }
        precondition(state.driveMatchingConfirmedTarget(target) != nil)
        precondition(state.formatLiveUDFBlockingReason(for: drive, includeStagedFiles: false) == nil)
        var unbound = drive
        unbound.media.registryEntryID = nil
        precondition(state.formatLiveUDFBlockingReason(for: unbound, includeStagedFiles: false) != nil)
        drive.media.registryEntryID = 102
        state.snapshot.drives = [drive]
        precondition(state.driveMatchingConfirmedTarget(target) == nil)
        print("PASS  Erased DVD+RW initialization confirmation expires after replacement")
    }

    static func checkCDRW() {
        let state = AppState(startMonitoring: false)
        var media = MediaInfo(state: .present, mediaType: "CD-RW", mediaClass: .cd,
                              isBlank: true, isErasable: true, blocksFree: 290_000, registryEntryID: 101)
        var drive = DriveInfo(id: "cd", name: "CD", capabilities: DriveCapabilities(
            canWrite: true, writesCD: true, writesCDRW: true), media: media)
        state.snapshot.drives = [drive]
        state.selectedDriveID = drive.id
        state.reconcileDiscBrowserContext()
        precondition(state.canFormatSelectedRewritableAsLiveUDF && state.blankSupportsMultiSession)
        precondition(state.formatLiveUDFBlockingReason(for: drive, includeStagedFiles: false) == nil)
        drive.media.registryEntryID = nil
        precondition(state.formatLiveUDFBlockingReason(for: drive, includeStagedFiles: false) != nil)
        media.isBlank = false
        media.isAppendable = true
        precondition(!media.supportsRewritableLiveUDFFormat && DiscDiagnosisEngine.classify(media: media) == .appendable)
        media.formatAnalysis = OpticalFormatAnalysis(hasUDF: true, hasUDFSparable: true)
        media.volumeIsReadOnly = true
        precondition(DiscDiagnosisEngine.classify(media: media) == .erasableClosed)
        media.volumeIsReadOnly = false
        precondition(DiscDiagnosisEngine.classify(media: media) == .writableUDF)
        media.mediaType = "CD-R"
        media.isBlank = true
        precondition(!media.supportsRewritableLiveUDFFormat)
        print("PASS  CD-RW blank, unbound, recorded, fixed-packet read-only and writable states")
    }

    static func checkMountedDeletion() {
        let state = AppState(startMonitoring: false)
        let entry = DiscFileEntry(name: "示例", relativePath: "示例", isDirectory: false, sizeBytes: 8)
        var media = MediaInfo(state: .present, mediaType: "DVD+RW", mediaClass: .dvd,
                              bsdName: "fake", registryEntryID: 101, deepProbeCompleted: true)
        media.volumePath = "/Volumes/TEST_UDF_RW"
        media.volumeFormat = "UDF"
        media.volumeIsReadOnly = false
        media.existingFiles = [entry]
        var drive = DriveInfo(id: "dvd", name: "DVD", capabilities: DriveCapabilities(
            canWrite: true, writesDVD: true, writesDVDPlusRW: true), media: media)
        state.snapshot.drives = [drive]
        state.selectedDriveID = drive.id
        state.reconcileDiscBrowserContext()
        precondition(state.canAddFiles && state.canEditMountedFiles && !state.canMarkUDFDeletes)
        state.isISOBuilderMode = true
        precondition(state.canAddFiles && !state.canEditMountedFiles)
        state.isISOBuilderMode = false
        state.requestMountedDeletion([entry])
        guard case let .deleteConfirm(target, entries) = state.activeModal else {
            preconditionFailure("Missing delete confirmation")
        }
        precondition(!state.canAddFiles && !state.canEditMountedFiles)
        precondition(state.confirmedDeletionDrive(target, entries: entries) != nil)
        precondition(state.confirmedDeletionDrive(target, entries: []) == nil)
        drive.media.registryEntryID = 102
        state.snapshot.drives = [drive]
        precondition(state.confirmedDeletionDrive(target, entries: entries) == nil)
        state.dismissNonRunningModal()
        drive.media.volumeIsReadOnly = true
        state.snapshot.drives = [drive]
        precondition(!state.canAddFiles && !drive.canDeleteMountedFiles)
        drive.media.volumeIsReadOnly = false
        drive.media.usesRawSessionReader = true
        precondition(!drive.canDeleteMountedFiles)
        drive.media.usesRawSessionReader = false
        drive.media.formatAnalysis = OpticalFormatAnalysis(hasUDF: true, hasUDFVAT: true)
        precondition(!drive.canDeleteMountedFiles)
        print("PASS  Mounted deletion binds the selection and disc, excludes read-only, raw and VAT")
    }

    static func checkDVDExchangeEligibility() {
        var media = MediaInfo(state: .present, mediaType: "DVD+RW", mediaClass: .dvd,
                              bsdName: "fake", registryEntryID: 101, deepProbeCompleted: true)
        media.volumePath = "/Volumes/TEST_UDF_RW"
        media.volumeFormat = "UDF"
        media.volumeIsReadOnly = false
        precondition(media.canCheckDVDExchange)
        media.volumeIsReadOnly = true
        precondition(!media.canCheckDVDExchange)
        media.volumeIsReadOnly = false
        media.mediaType = "DVD+R"
        precondition(!media.canCheckDVDExchange)
        media.mediaType = "DVD+RW"
        media.registryEntryID = nil
        precondition(!media.canCheckDVDExchange)
        media.registryEntryID = 102
        media.state = .none
        precondition(!media.canCheckDVDExchange)
        print("PASS  Only identified writable UDF DVD+RW enables directory check")
    }

    static func checkRenameAndEjection() {
        let state = AppState(startMonitoring: false)
        var media = MediaInfo(state: .present, mediaType: "DVD+R", mediaClass: .dvd, isAppendable: true,
            blocksFree: 50000, bsdName: "fake", registryEntryID: 101, volumeName: "OLD",
            formatAnalysis: OpticalFormatAnalysis(hasUDF: true, udfVersion: "2.01", hasUDFVAT: true),
            latestSessionLastRecordedLBA: 319, deepProbeCompleted: true)
        media.appendBaseline = .udfVAT(pinnedVATLBA: 319, vatICBPBN: 47, vatICBSectorSHA256: "icb",
            vatPayloadSHA256: "payload", udfRevision: 0x0201, tagSerialNumber: 1, vatIsUDF200: true,
            vdsTagSerialConsistent: true)
        media.tracks = [
            TrackInfo(sessionNumber: 1, trackNumber: 1, startLBA: 0, trackSizeBlocks: 320, isOpen: false,
                      damageKnown: true, blankKnown: true),
            TrackInfo(sessionNumber: 2, trackNumber: 2, startLBA: 2368, trackSizeBlocks: 50000,
                      nextWritableAddress: 2368, isOpen: true, isBlankTrack: true, damageKnown: true, blankKnown: true)
        ]
        state.snapshot.drives = [DriveInfo(id: "test", name: "test", capabilities: DriveCapabilities(
            canWrite: true, writesDVD: true, writesDVDPlusR: true), media: media)]
        state.selectedDriveID = "test"
        state.reconcileDiscBrowserContext()
        precondition(state.isLiveUDFVATWritable && !state.hasPendingDiscEdits)
        state.queueRename(from: "父目录/原文件", to: "新名称")
        precondition(state.pendingMoves["父目录/原文件"] == "父目录/新名称")
        state.queueMove(from: "父目录/原文件", to: "其他/名称")
        state.queueRename(from: "父目录/原文件", to: "修改")
        precondition(state.pendingMoves["父目录/原文件"] == "其他/修改")
        state.queueRename(from: "父目录/原文件", to: "非法/名称")
        precondition(state.pendingMoves["父目录/原文件"] == "其他/修改")
        state.pendingMoves = [:]
        state.enterISOBuilderMode()
        state.imageVolumeName = "ISO"
        state.exitISOBuilderMode()
        precondition(state.volumeName == "OLD" && state.pendingVolumeName == nil)
        print("PASS  Renaming preserves the intended parent and editing the ISO name never renames the disc")
        state.volumeName = "NEW"
        precondition(state.pendingVolumeName == "NEW" && state.canOpenBurnConfirm)
        precondition(state.changeSummary(state.stagingSummary, includeDeletes: true, includeMoves: true) == L10n.tr("summary.rename_disc"))
        state.volumeName = "OLD"
        precondition(!state.canOpenBurnConfirm)
        state.volumeName = "  "
        precondition(!state.canOpenBurnConfirm && state.burnBlockingReason != nil)
        precondition(savedMessage(LiveUDFWriteOutcome(ejectSucceeded: true), finalized: false) == L10n.tr("progress.eject_ok"))
        let failed = savedMessage(LiveUDFWriteOutcome(ejectSucceeded: false), finalized: true)
        precondition(failed.contains(L10n.tr("progress.eject_failed")) && failed.contains(L10n.tr("progress.finalized_note")) && !failed.contains(L10n.tr("progress.reloading_disc")))
        print("PASS  Label-only edits, no-op, blank name and automatic ejection results")
    }

    static func checkConflictSheet() async {
        let conflict = UDFNameConflicts(paths: ["Photos/One.jpg"])
        for choice in [UDFConflictPolicy.keepBoth, .replace(conflict), nil] {
            let state = AppState(startMonitoring: false)
            let (id, handle) = state.beginOperation(kind: .burnWriteOnce, phase: "prepare", message: "")
            let decision = Task { @MainActor in
                while state.nameConflicts == nil { await Task.yield() }
                precondition(state.nameConflicts == conflict)
                state.resolveNameConflicts(choice)
                state.resolveNameConflicts(nil)
            }
            do {
                let applied = try await state.resolvingConflicts(for: id, cancelHandle: handle) { policy in
                    if policy == .ask { throw conflict }
                    return policy
                }
                precondition(applied == choice)
            } catch BurnEngineError.cancelled {
                precondition(choice == nil)
            } catch { preconditionFailure("Unexpected conflict resolution failure \(error)") }
            await decision.value
            precondition(state.nameConflicts == nil)
            state.needsPostOperationRefresh = false
            state.failOperation(for: id, error: BurnEngineError.cancelled)
            state.dismissOperationSheet()
        }
        print("PASS  Conflict choices, cancellation and duplicate replies")
    }

    private static func fixtureDrive(_ registryID: UInt64? = 101, blank: Bool = false) -> DriveInfo {
        DriveInfo(id: "fixture", name: "Offline DVD",
                  capabilities: DriveCapabilities(canWrite: true, writesDVD: true, writesDVDPlusRW: true),
                  media: MediaInfo(state: .present, mediaType: "DVD+RW", mediaClass: .dvd,
                                  isBlank: blank, isAppendable: blank, isOverwritable: true, isErasable: true,
                                  blocksUsed: blank ? 0 : 104, blocksFree: 1000, blocksOverwritable: 1104,
                                  bsdName: "fixture", registryEntryID: registryID))
    }

    static func checkReadFailuresAndRetry() async {
        let state = AppState(startMonitoring: false)
        let drive = fixtureDrive()
        var probes = 0
        state.scanHardware = { _, _ in OpticalSnapshot(drives: [drive]) }
        state.probeHardware = { drive, _ in
            probes += 1
            if probes == 1 { throw OpticalReadWorker.Failure.timeout }
            var media = drive.media
            media.deepProbeCompleted = true
            return media
        }
        await state.refreshHardware()
        await state.activeDriveProbes[drive.id]?.value
        precondition(!state.readingSelectedDrive && state.selectedReadFailure == OpticalReadWorker.Failure.timeout.errorDescription)
        precondition(!state.canEraseCurrentDisc && !state.canOpenBurnConfirm && !state.canReadCurrentDiscFiles)
        for _ in 0..<150 { await state.refreshHardware() }
        precondition(probes == 1 && state.activeDriveProbes.isEmpty && state.selectedReadFailure != nil)
        await state.refreshHardware(bypassCache: true)
        await state.activeDriveProbes[drive.id]?.value
        precondition(probes == 2 && state.selectedReadFailure == nil && state.canEraseCurrentDisc)
        for _ in 0..<100 { await state.refreshHardware() }
        precondition(probes == 2 && state.activeDriveProbes.isEmpty)
        state.requestEraseCurrentDisc()
        precondition(state.activeModal != nil)
        state.scanHardware = { _, _ in throw OpticalReadWorker.Failure.unavailable }
        await state.refreshHardware()
        precondition(!state.isScanning && state.scanFailure != nil && state.activeModal == nil)
        precondition(!state.isEraseTargetStillInserted(drive) && state.selectedDrive == nil)
        state.scanHardware = { _, _ in OpticalSnapshot(drives: [drive, drive]) }
        await state.refreshHardware(bypassCache: true)
        precondition(state.scanFailure != nil && !state.isScanning)
        state.scanHardware = { _, _ in OpticalSnapshot() }
        await state.refreshHardware(bypassCache: true)
        precondition(state.scanFailure == nil && state.pendingRescanID == nil && state.drives.isEmpty)
        print("PASS  Read timeout is visible, automatic retries stop, manual retry and cache work")
        print("PASS  Discovery failure and duplicate drives expire erase confirmation and allow recovery")
    }

    static func checkReplacementDuringProbe() async {
        let state = AppState(startMonitoring: false)
        var fixture = fixtureDrive()
        var slow: CheckedContinuation<MediaInfo, Never>?
        var probes = 0
        state.scanHardware = { _, _ in OpticalSnapshot(drives: [fixture]) }
        state.probeHardware = { drive, _ in
            probes += 1
            if probes == 1 { return await withCheckedContinuation { slow = $0 } }
            var media = drive.media
            media.deepProbeCompleted = true
            return media
        }
        await state.refreshHardware()
        for _ in 0..<100 where slow == nil { await Task.yield() }
        guard let slow, let oldTask = state.activeDriveProbes[fixture.id] else { preconditionFailure() }
        var old = fixture.media
        old.deepProbeCompleted = true
        fixture = fixtureDrive(102)
        await state.refreshHardware()
        for _ in 0..<40 { await state.refreshHardware(bypassCache: true) }
        precondition(probes == 1 && !state.canEraseCurrentDisc && state.readingSelectedDrive)
        slow.resume(returning: old)
        await oldTask.value
        await state.activeDriveProbes[fixture.id]?.value
        precondition(state.selectedDrive?.media.registryEntryID == 102 && state.canEraseCurrentDisc)
        precondition(probes == 2 && state.activeDriveProbes.isEmpty)
        print("PASS  Replacement during a slow probe coalesces 40 requests and discards previous media")
    }

    static func checkSleepAndCancelledDiscovery() async {
        let state = AppState(startMonitoring: false)
        let first = fixtureDrive(101, blank: true)
        let second = fixtureDrive(102, blank: true)
        var old: CheckedContinuation<OpticalSnapshot, Never>?
        var token: OperationCancelHandle?
        state.scanHardware = { _, cancel in
            token = cancel
            return await withCheckedContinuation { old = $0 }
        }
        let previous = Task { await state.refreshHardware() }
        for _ in 0..<100 where old == nil { await Task.yield() }
        guard let old else { preconditionFailure() }
        state.handleSystemWillSleep()
        precondition(token?.isCancelled == true && !state.isScanning)
        var newScans = 0
        state.scanHardware = { bypass, _ in
            precondition(bypass)
            newScans += 1
            return OpticalSnapshot(drives: [second])
        }
        await state.refreshHardware()
        precondition(newScans == 0)
        state.handleSystemDidWake()
        state.hardwareDebounceTask?.cancel()
        await state.refreshHardware()
        old.resume(returning: OpticalSnapshot(drives: [first]))
        await previous.value
        precondition(state.selectedDrive == second && !state.isScanning && newScans == 1)
        state.requestFormatRewritableAsLiveUDF()
        precondition(state.activeModal != nil)
        state.driveDisconnected()
        precondition(state.activeModal == nil && !state.canFormatSelectedRewritableAsLiveUDF)
        state.reconnectTask?.cancel()
        print("PASS  Sleep cancels the reader, wake ignores old results and unplug expires formatting")
    }

    static func checkLoadingAndUnboundIdentity() async {
        let state = AppState(startMonitoring: false)
        var drive = fixtureDrive(nil, blank: true)
        let unbound = ConfirmedBurnTarget(drive: drive)
        precondition(!unbound.matches(fixtureDrive(103, blank: true)))
        drive.media.state = .inTransition
        state.loadingDelay = .milliseconds(20)
        state.scanHardware = { _, _ in OpticalSnapshot(drives: [drive]) }
        await state.refreshHardware()
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(6))
            await state.refreshHardware()
        }
        precondition(state.loadingTimedOut && state.canEjectCurrentDisc)
        drive.media.state = .none
        await state.refreshHardware()
        precondition(!state.loadingTimedOut && !state.canEjectCurrentDisc)
        print("PASS  Transition timeout survives status changes and an unbound target cannot match a new ID")
    }

    private static func waitForTest(_ ready: () -> Bool) async {
        for _ in 0..<800 {
            if ready() { return }
            try? await Task.sleep(for: .milliseconds(3))
        }
        preconditionFailure("Timed out waiting for an offline test")
    }

    static func checkMountedFolderAfterProbe() async {
        let state = AppState(startMonitoring: false)
        var drive = fixtureDrive()
        drive.media.deepProbeCompleted = true
        drive.media.volumePath = "/fixture"
        drive.media.volumeFormat = "UDF"
        drive.media.volumeIsReadOnly = false
        state.snapshot.drives = [drive]
        state.selectedDriveID = drive.id
        state.reconcileDiscBrowserContext()
        state.discBrowsePathComponents = ["资料"]
        let updated = DiscFileEntry(name: "新文件", relativePath: "资料/新文件", isDirectory: false, sizeBytes: 9)
        var order: [String] = []
        state.scanHardware = { _, _ in
            var fast = drive
            fast.media.deepProbeCompleted = false
            return OpticalSnapshot(drives: [fast])
        }
        state.probeHardware = { current, _ in
            order.append("probe")
            var media = current.media
            media.deepProbeCompleted = true
            return media
        }
        state.readDirectory = { current, path, _ in
            precondition(path == "资料" && current.canEditMountedFiles)
            order.append("folder")
            return ([updated], 1)
        }
        await state.refreshHardware(bypassCache: true)
        await state.activeDriveProbes[drive.id]?.value
        await state.discBrowseTask?.value
        precondition(order == ["probe", "folder"] && state.discSubdirectoryEntries == [updated])
        drive.media.registryEntryID = 900
        await state.refreshHardware(bypassCache: true)
        await state.activeDriveProbes[drive.id]?.value
        precondition(order == ["probe", "folder", "probe"] && state.discBrowsePathComponents.isEmpty)
        print("PASS  Mounted subfolder refresh follows detection and never follows a replacement disc")
    }

    static func checkBrowseAndTrayTimeout() async {
        let state = AppState(startMonitoring: false)
        var drive = fixtureDrive()
        drive.media.deepProbeCompleted = true
        drive.media.volumePath = "/fixture"
        state.selectedDriveID = drive.id
        state.snapshot.drives = [drive]
        state.reconcileDiscBrowserContext()
        state.browseDelay = .milliseconds(35)
        let entry = DiscFileEntry(name: "new", relativePath: "new/file", isDirectory: false, sizeBytes: 10)
        var lateDirectory: CheckedContinuation<(entries: [DiscFileEntry], totalCount: Int), Never>?
        var directoryToken: OperationCancelHandle?
        state.readDirectory = { _, path, cancel in
            if path == "new" { return ([entry], 1) }
            directoryToken = cancel
            return await withCheckedContinuation { lateDirectory = $0 }
        }
        state.loadDiscDirectory(components: ["old"], on: drive)
        let oldJob = state.discBrowseTask
        await waitForTest { lateDirectory != nil }
        await state.browseTimeoutTask?.value
        precondition(directoryToken?.isCancelled == true && state.isAlertPresented)
        precondition(!state.isLoadingDiscSubdirectory && state.discBrowsePathComponents.isEmpty)
        state.isAlertPresented = false
        state.loadDiscDirectory(components: ["new"], on: drive)
        await state.discBrowseTask?.value
        lateDirectory?.resume(returning: ([], 0))
        await oldJob?.value
        precondition(state.discSubdirectoryEntries == [entry] && state.discBrowsePathComponents == ["new"])
        print("PASS  Stuck directory read can be abandoned and its late result is ignored")

        state.trayDelay = .milliseconds(35)
        var firstTray: CheckedContinuation<Void, Never>?
        var trayToken: OperationCancelHandle?
        state.runTray = { _, open, cancel in
            precondition(!open)
            trayToken = cancel
            await withCheckedContinuation { firstTray = $0 }
        }
        state.ejectSelectedDrive()
        await waitForTest { firstTray != nil }
        await state.trayTimeout?.value
        precondition(!state.isEjecting && trayToken?.isCancelled == true && state.alertTitle == L10n.tr("alert.eject_unconfirmed.title"))
        var secondTray: CheckedContinuation<Void, Never>?
        state.trayDelay = .seconds(1)
        state.runTray = { _, _, _ in await withCheckedContinuation { secondTray = $0 } }
        state.ejectSelectedDrive()
        await waitForTest { secondTray != nil }
        firstTray?.resume()
        for _ in 0..<10 { await Task.yield() }
        precondition(state.isEjecting)
        secondTray?.resume()
        await waitForTest { !state.isEjecting }
        print("PASS  Missing eject acknowledgement and late callbacks cannot clear a new tray command")
    }

    static func checkStalledReadCancellation() async {
        let state = AppState(startMonitoring: false)
        let drive = fixtureDrive()
        state.snapshot.drives = [drive]
        state.selectedDriveID = drive.id
        state.progressDelay = .milliseconds(20)
        state.cancelGraceDelay = .milliseconds(25)
        let gate = DriveIOGate.shared
        let lease = gate.tryAcquire(driveID: drive.id, kind: .backup)!
        let (operation, cancel) = state.beginOperation(kind: .backupISO, phase: "backup", message: "test")
        await waitForTest { state.operationDelayed }
        state.receiveProgressUpdate(OperationUpdate(phase: "copy", fractionCompleted: .nan, message: "test"), for: operation)
        precondition(!state.operationDelayed && state.activeOperation?.fractionCompleted == nil)
        state.requestCancelActiveOperation()
        precondition(cancel.isCancelled && state.cancellationPending)
        await state.cancelGraceTask?.value
        precondition(state.activeOperation?.isError == true && gate.waitingForRelease(driveID: drive.id))
        precondition(gate.tryAcquire(driveID: drive.id, kind: .eject) == nil)
        state.dismissOperationSheet()
        let (next, _) = state.beginOperation(kind: .clipboardCopy, phase: "new", message: "")
        state.finishOperation(for: operation, update: OperationUpdate(phase: "late", message: "", isFinished: true),
                              burnedItemIDsToRemove: nil)
        precondition(state.activeOperation?.phase == "new" && state.isOperationRunning)
        gate.release(driveID: drive.id, token: lease)
        precondition(!gate.waitingForRelease(driveID: drive.id))
        state.failOperation(for: next, error: BurnEngineError.cancelled)
        state.dismissOperationSheet()
        print("PASS  Cancelled backup leaves the UI without releasing the drive early or completing another operation")

        let writer = AppState(startMonitoring: false)
        writer.snapshot.drives = [drive]
        writer.selectedDriveID = drive.id
        let token = gate.tryAcquire(driveID: drive.id, kind: .erase)!
        let (erase, _) = writer.beginOperation(kind: .erase, phase: "erase", message: "", canCancel: false)
        var termination: Bool?
        writer.registerPendingTermination { termination = $0 }
        gate.markStalled(driveID: drive.id, token: token)
        writer.failOperation(for: erase, error: BurnEngineError.recordingStatusLost)
        writer.dismissOperationSheet()
        precondition(termination == false && writer.isHardwareOperationInProgress)
        precondition(!writer.canEjectCurrentDisc && !writer.canOpenBurnConfirm)
        gate.release(driveID: drive.id, token: token)
        precondition(!writer.isHardwareOperationInProgress)
        print("PASS  Missing erase status keeps quit, eject and write protections after closing the result")
    }

    static func checkDisconnectedBeforeWrite() async {
        let state = AppState(startMonitoring: false)
        let drive = fixtureDrive()
        state.snapshot.drives = [drive]
        state.selectedDriveID = drive.id
        state.cancelGraceDelay = .milliseconds(20)
        let gate = DriveIOGate.shared
        let token = gate.tryAcquire(driveID: drive.id, kind: .burn)!
        let (old, handle) = state.beginOperation(kind: .burnWriteOnce, phase: "prepare", message: "")
        state.driveDisconnected()
        precondition(handle.isCancelled && state.cancellationPending && !handle.hasBegunMediaOperation)
        await state.cancelGraceTask?.value
        precondition(!state.isOperationRunning && gate.waitingForRelease(driveID: drive.id))
        state.reconnectTask?.cancel()
        state.dismissOperationSheet()
        let (newID, _) = state.beginOperation(kind: .buildISO, phase: "new", message: "")
        state.finishOperation(for: old, update: OperationUpdate(phase: "late", message: "", isFinished: true),
                              burnedItemIDsToRemove: nil)
        precondition(state.activeOperationID == newID && state.isOperationRunning)
        gate.release(driveID: drive.id, token: token)
        state.failOperation(for: newID, error: BurnEngineError.cancelled)
        state.dismissOperationSheet()
        print("PASS  Disconnect during preparation cancels future writes and preserves ownership until release")
    }

    static func checkEventHistory() {
        let state = AppState(startMonitoring: false)
        let privateName = "sample-private-source.txt"
        for _ in 0..<30 {
            let (id, _) = state.beginOperation(kind: .buildISO, phase: privateName, message: privateName)
            state.failOperation(for: id, error: BurnEngineError.sourceChanged(privateName))
            state.dismissOperationSheet()
        }
        let report = state.diagnosticsReport()
        precondition(state.recentEvents.count == 48 && !report.contains(privateName))
        precondition(report.contains("\(L10n.tr("event.failed")) · \(L10n.tr("op.build_iso"))") && report.contains("macOS"))
        state.driveDisconnected()
        for _ in 0..<100 { state.driveDisconnected() }
        precondition(state.recentEvents.count == 48 && state.recentEvents.filter { $0.contains(L10n.tr("event.disconnected")) }.count == 1)
        precondition(state.eventLogger == nil)
        state.reconnectTask?.cancel()
        print("PASS  Local incident history is bounded, excludes paths and coalesces disconnects")
    }

    static func checkInterruptedMountedOperations() async {
        let gate = DriveIOGate.shared
        let drive = fixtureDrive()
        for (kind, access) in [(ActiveOperationKind.addFiles, DriveIOGate.AccessKind.addFiles),
                               (.deleteFiles, .deleteFiles), (.checkAndEject, .eject)] {
            let state = AppState(startMonitoring: false)
            state.snapshot.drives = [drive]
            state.selectedDriveID = drive.id
            state.cancelGraceDelay = .milliseconds(20)
            let token = gate.tryAcquire(driveID: drive.id, kind: access)!
            let (old, handle) = state.beginOperation(kind: kind, phase: "mounted", message: "", canCancel: false)
            state.driveDisconnected()
            precondition(handle.isCancelled && state.cancellationPending)
            await state.cancelGraceTask?.value
            precondition(!state.isOperationRunning && state.activeOperation?.isError == true)
            precondition(gate.waitingForRelease(driveID: drive.id) && !state.canEjectCurrentDisc)
            state.reconnectTask?.cancel()
            state.dismissOperationSheet()
            state.finishOperation(for: old, update: OperationUpdate(phase: "late", message: "", isFinished: true),
                                  burnedItemIDsToRemove: nil)
            precondition(state.activeOperation == nil && !state.isHardwareOperationInProgress)
            // If a mutation was already submitted, even a second release request
            // and a late unrelated token must preserve the quit guard.
            precondition(gate.notifyWhenReleased(driveID: drive.id, pendingMediaChange: true))
            gate.notifyWhenReleased(driveID: drive.id)
            gate.release(driveID: drive.id, token: UUID())
            precondition(state.isHardwareOperationInProgress)
            gate.release(driveID: drive.id, token: token)
            precondition(!state.isHardwareOperationInProgress)
        }
        print("PASS  A lost mounted operation skips subsequent changes and retains the drive until return")
    }

    static func checkStagingAndImageRead() async throws {
        let state = AppState(startMonitoring: false)
        let first = StagedItem(name: "lost", sourceURL: URL(fileURLWithPath: "/fixture/lost", isDirectory: false),
                               isDirectory: false, sizeBytes: 1)
        let second = StagedItem(name: "present", sourceURL: URL(fileURLWithPath: "/fixture/present", isDirectory: false),
                                isDirectory: false, sizeBytes: 1)
        state.sourceExists = { source in
            precondition(!Thread.isMainThread)
            return source.lastPathComponent != "lost"
        }
        state.stagedItems = [first, second]
        await state.presenceTask?.value
        for _ in 0..<2_000 { precondition(state.missingSourceIDs == [first.id]) }
        state.stagedItems = [second]
        await state.presenceTask?.value
        precondition(state.missingSourceIDs.isEmpty)
        for _ in 0..<100 {
            let previous = state.metadataJobID.flatMap { state.stagingJobs[$0] }
            state.recalculateStagedItemsForMetadataChange()
            precondition(previous?.isCancelled != false && state.pendingStagingTasks == 1)
        }
        state.cancelStaging()
        precondition(state.metadataJobID == nil && state.pendingStagingTasks == 0)
        print("PASS  Repeated metadata recalculation cancels superseded directory walks")
        state.addStagedURLs([first.sourceURL!])
        state.clearStagedItems()
        for _ in 0..<30 { await Task.yield() }
        precondition(state.pendingStagingTasks == 0 && state.stagedItems.isEmpty && !state.isAlertPresented)
        print("PASS  Repeated UI reads use cached presence and clearing the list invalidates late staging")

        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("offline-image-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let file = work.appendingPathComponent("sample.txt")
        let image = work.appendingPathComponent("written.iso")
        try Data("offline".utf8).write(to: file)
        let item = try StagingPlanner.makeStagedItem(from: file)!
        _ = try await BurnEngine.buildCrossPlatformISO(items: [item], config: .init(), destinationURL: image) { _ in }
        state.prepareImageBurnConfirmation(for: image)
        guard case .imageBurnConfirm(let waiting) = state.activeModal else { preconditionFailure() }
        precondition(!waiting.ready)
        await waitForTest {
            guard case .imageBurnConfirm(let current) = state.activeModal else { return true }
            return current.ready
        }
        guard case .imageBurnConfirm(let pending) = state.activeModal else { preconditionFailure(state.alertMessage) }
        let original = try SourceFileVersion(source: image)
        precondition(pending.ready && pending.version == original && pending.analysis?.hasISO9660 == true)
        let bytes = try Data(contentsOf: image)
        try bytes.write(to: image, options: .atomic)
        let replacement = try SourceFileVersion(source: image)
        precondition(replacement != pending.version)
        state.dismissNonRunningModal()
        print("PASS  A real local ISO is checked before confirmation and same-size image replacement is detected")
    }

    static func checkContinuingNotifications() async throws {
        let state = AppState(startMonitoring: false)
        var scans = 0
        state.scanHardware = { _, _ in scans += 1; return OpticalSnapshot() }
        for _ in 0..<12 {
            state.scheduleDebouncedHardwareRefresh()
            try await Task.sleep(for: .milliseconds(40))
        }
        precondition(scans >= 1 && scans < 4)
        await state.hardwareDebounceTask?.value
        precondition(state.hardwareDebounceTask == nil && scans >= 2)
        print("PASS  A continuous stream of hardware notifications cannot postpone detection forever")
    }

    static func checkScanBackoff() async throws {
        let state = AppState(startMonitoring: false)
        var scans = 0
        state.scanHardware = { _, _ in
            scans += 1
            if scans == 1 {
                for _ in 0..<100 { state.scheduleDebouncedHardwareRefresh() }
            }
            if scans == 2 { throw OpticalReadWorker.Failure.timeout }
            return OpticalSnapshot()
        }
        defer { state.scanHardware = { _, _ in OpticalSnapshot() } }
        await state.refreshHardware()
        precondition(scans == 1 && !state.isScanning && state.hardwareDebounceTask != nil)
        await state.hardwareDebounceTask?.value
        precondition(scans == 2 && !state.isScanning && state.scanFailure != nil)
        for _ in 0..<100 { state.scheduleDebouncedHardwareRefresh() }
        try await Task.sleep(for: .milliseconds(400))
        precondition(scans == 2 && state.hardwareDebounceTask != nil && !state.isScanning)
        await state.refreshHardware(bypassCache: true)
        precondition(scans == 3 && state.scanFailure == nil && !state.isScanning)
        precondition(state.hardwareDebounceTask == nil)
        state.invalidateDiscovery()
        print("PASS  Slow discovery coalesces events, a timeout limits retries and manual refresh remains immediate")
    }

    static func checkDisconnectStorm() async {
        let state = AppState(startMonitoring: false)
        var scans = 0
        state.reconnectDelay = .milliseconds(30)
        state.scanHardware = { bypass, _ in
            scans += 1
            if scans == 1 {
                state.driveDisconnected()
                return OpticalSnapshot()
            }
            precondition(bypass && state.connectionUnstable)
            return OpticalSnapshot()
        }
        state.scheduleDebouncedHardwareRefresh()
        await state.refreshHardware()
        let pending = state.pendingRescanID
        for _ in 0..<100 {
            state.driveDisconnected()
            state.scheduleDebouncedHardwareRefresh()
            await state.refreshHardware(bypassCache: true)
        }
        precondition(scans == 1 && state.hardwareDebounceTask == nil)
        precondition(pending != nil && state.pendingRescanID == pending && state.connectionUnstable)
        await state.reconnectTask?.value
        precondition(scans == 2 && !state.connectionUnstable && state.pendingRescanID == nil)
        print("PASS  Disconnect during scan, 100 repeated disconnects, one recovery scan")
    }

    static func checkNewUserFlows() async throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("disc-choices-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let file = work.appendingPathComponent("新文件.pdf")
        let image = work.appendingPathComponent("安装盘.ISO")
        try Data("offline".utf8).write(to: file)
        try Data("archive".utf8).write(to: image)

        var media = MediaInfo(state: .present, mediaType: "DVD-R", mediaClass: .dvd,
                              isBlank: true, isAppendable: true, blocksFree: 100_000,
                              bsdName: "fixture", registryEntryID: 101)
        var drive = DriveInfo(id: "test", name: "Test", capabilities: DriveCapabilities(
            canWrite: true, writesDVD: true, writesDVDR: true), media: media)
        let state = AppState(startMonitoring: false)
        state.snapshot.drives = [drive]
        state.snapshot.toolchain = ToolchainStatus(xorrisoPath: "/fixture")
        state.selectedDriveID = drive.id
        state.reconcileDiscBrowserContext()
        precondition(state.blankSupportsMultiSession && state.visibleFilePane == .stagedFiles)
        state.handleIncomingURLs([image])
        precondition(state.activeModal == .imageChoice(image) && !state.canAddFiles)
        state.chooseImage(file, asDisc: false)
        precondition(state.activeModal == .imageChoice(image) && state.pendingStagingTasks == 0)
        state.chooseImage(image, asDisc: false)
        state.chooseImage(image, asDisc: false)
        await waitForTest { state.pendingStagingTasks == 0 }
        precondition(state.activeModal == nil && state.stagedItems.map(\.sourceURL) == [image])
        state.clearStagedItems()
        for ext in ["dmg", "CDR", "iso"] {
            let url = work.appendingPathComponent("image.\(ext)")
            state.handleIncomingURLs([url])
            precondition(state.activeModal == .imageChoice(url))
            state.dismissNonRunningModal()
            state.chooseImage(url, asDisc: true)
            precondition(state.activeModal == nil)
        }
        state.enterISOBuilderMode()
        state.imageVolumeName = "ISO_TEST"
        state.handleIncomingURLs([image])
        await waitForTest { state.pendingStagingTasks == 0 }
        precondition(state.activeModal == nil && state.stagedItems.count == 1 && state.effectiveVolumeNameForDisplay == "ISO_TEST")
        state.exitISOBuilderMode()
        precondition(state.volumeName != "ISO_TEST")
        print("PASS  Single images ask how to use them, repeated replies are ignored and the ISO builder stages images normally")

        state.stagedItems = [StagedItem(name: "full", isDirectory: false, sizeBytes: 200_000_000)]
        precondition(state.stagingSummary.exceedsCapacity && state.fitsOnlyWhenFinalized)
        precondition(state.canOpenBurnConfirm && state.burnBlockingReason != nil)
        state.requestBurnConfirmation()
        guard case .burnConfirm(let target) = state.activeModal else { preconditionFailure("Review should open") }
        precondition(state.blankWriteMode == .isoMultiSession && !state.effectiveBurnConfig.finalizeDisc)
        state.executeBurnStagedItems(boundTarget: target, intendedTestBurn: false)
        precondition(state.activeModal == .burnConfirm(target) && !state.isOperationRunning)
        state.setBlankWriteMode(.finalizedArchive)
        precondition(state.burnBlockingReason == nil && !state.stagingSummary.exceedsCapacity)
        state.dismissNonRunningModal()
        state.stagedItems = [StagedItem(name: "huge", isDirectory: false, sizeBytes: 300_000_000)]
        precondition(!state.fitsOnlyWhenFinalized && !state.canOpenBurnConfirm)
        state.clearStagedItems()
        precondition(ByteFormatting.string(from: 0) == L10n.fmt("common.bytes_format", UInt64(0)))
        print("PASS  Review can change a near-full disc to one session but the writer stays blocked until it fits")

        let oversized = StagedItem(name: "large.mov", isDirectory: false,
                                   sizeBytes: StagingPlanner.iso9660MaxSingleFileBytes + 1)
        for clearAll in [false, true] {
            state.setBlankWriteMode(.isoMultiSession)
            state.stagedItems = [oversized]
            state.reconcileOversizedRule()
            precondition(state.autoSwitchedToFinalizeForLargeFile && state.blankWriteMode == .finalizedArchive)
            if clearAll { state.clearStagedItems() } else { state.removeStagedItems([oversized.id]) }
            precondition(!state.autoSwitchedToFinalizeForLargeFile && state.blankWriteMode == .isoMultiSession)
        }
        state.stagedItems = [oversized]
        state.reconcileOversizedRule()
        state.setBlankWriteMode(.finalizedArchive)
        state.clearStagedItems()
        precondition(state.blankWriteMode == .finalizedArchive)
        print("PASS  Removing large files resets only an automatic single-session choice")

        media.isBlank = false
        media.usesRawSessionReader = true
        media.deepProbeCompleted = true
        media.formatAnalysis = OpticalFormatAnalysis(hasISO9660: true)
        media.existingFiles = [DiscFileEntry(name: "原文件", relativePath: "原文件", isDirectory: false, sizeBytes: 8)]
        drive.media = media
        state.snapshot.drives = [drive]
        state.reconcileDiscBrowserContext()
        precondition(state.discState == .appendable && state.showingDiscFiles)
        precondition(state.selectAllInActivePane() && state.selectedDiscEntries.count == 1)
        state.handleIncomingURLs([file])
        await waitForTest { state.pendingStagingTasks == 0 }
        precondition(state.incrementalPane == .stagedFiles && state.selectedDiscEntryIDs.isEmpty && !state.canCopySelection)
        precondition(state.selectAllInActivePane() && state.selectedStagedIDs == Set(state.stagedItems.map(\.id)))
        precondition(state.canCopySelection && state.selectedDiscEntryIDs.isEmpty)
        state.discBrowsePathComponents = ["隐藏目录"]
        precondition(!state.navigateDiscUp())
        state.incrementalPane = .discFiles
        precondition(state.selectedStagedIDs.isEmpty && !state.canCopySelection)
        state.toastMessage = nil
        state.handleIncomingURLs([image])
        await waitForTest { state.pendingStagingTasks == 0 }
        precondition(state.stagedItems.count == 2 && state.activeModal == nil && state.incrementalPane == .stagedFiles)
        precondition(state.toastMessage == L10n.tr("toast.dropped_root_append"))
        state.incrementalPane = .discFiles
        precondition(state.navigateDiscUp() && state.discBrowsePathComponents.isEmpty)
        state.driveDisconnected()
        precondition(!state.canRetryDetection && !state.canEjectCurrentDisc && !state.selectAllInActivePane())
        precondition(!state.canCopySelection && !state.canAddFiles && state.stagedItems.count == 2)
        state.reconnectTask?.cancel()
        print("PASS  Added files reveal their own tab, hidden selections and navigation never override the visible list")
    }

    static func checkInterruptedMeasurement() async throws {
        let state = AppState(startMonitoring: false)
        let media = MediaInfo(state: .present, mediaType: "DVD-R", mediaClass: .dvd, isBlank: true,
                              isAppendable: true, blocksFree: 100_000, bsdName: "fixture", registryEntryID: 101)
        let drive = DriveInfo(id: "test", name: "Test", capabilities: DriveCapabilities(
            canWrite: true, writesDVD: true, writesDVDR: true), media: media)
        state.snapshot.drives = [drive]
        state.selectedDriveID = drive.id
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("measure-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let file = dir.appendingPathComponent("file.txt")
        let hidden = dir.appendingPathComponent("__MACOSX")
        try Data("demo".utf8).write(to: file)
        try Data().write(to: hidden)
        let handle = try FileHandle(forWritingTo: hidden)
        try handle.truncate(atOffset: 220_000_000)
        try handle.close()
        state.handleIncomingURLs([dir])
        await waitForTest { state.pendingStagingTasks == 0 }
        precondition(state.stagingSummary.payloadBytes == 4 && state.canOpenBurnConfirm)
        state.ignoreMacOSMetadata = false
        state.cancelStaging()
        precondition(state.pendingStagingTasks == 0 && state.needsStagingMeasurement)
        precondition(!state.canOpenBurnConfirm && !state.fitsOnlyWhenFinalized && state.burnBlockingReason != nil)
        let displayed = state.changeSummary(state.stagingSummary, includeDeletes: false, includeMoves: false)
        precondition(displayed == L10n.fmt("summary.staged_format", Int64(1), ""))
        state.enterISOBuilderMode()
        precondition(state.burnBlockingReason != nil && state.isoCapacityHint == L10n.tr("staging.size_unconfirmed"))
        state.exitISOBuilderMode()
        state.retryStagingMeasurement()
        state.retryStagingMeasurement()
        precondition(state.pendingStagingTasks == 1)
        await waitForTest { state.pendingStagingTasks == 0 }
        precondition(!state.needsStagingMeasurement && state.stagingSummary.payloadBytes == 220_000_004)
        precondition(!state.canOpenBurnConfirm && state.stagingSummary.exceedsCapacity)
        state.ignoreMacOSMetadata = true
        state.cancelStaging()
        state.removeStagedItems(Set(state.stagedItems.map(\.id)))
        precondition(!state.needsStagingMeasurement && state.stagedItems.isEmpty)
        print("PASS  Stopped metadata scans block stale capacity, retry measures all files, removal clears the warning")
        let missing = (0..<400).map { dir.appendingPathComponent("missing-\($0).txt") }
        state.handleIncomingURLs(missing + [file, hidden])
        await waitForTest { state.pendingStagingTasks == 0 }
        precondition(state.stagedItems.map(\.sourceURL) == [file] && state.isAlertPresented)
        precondition(state.alertTitle == L10n.fmt("alert.add_failed.title_format", Int64(400))
                     && state.alertMessage.contains(L10n.fmt("alert.add_failed.more_format", Int64(397))))
        precondition(state.alertMessage.contains(L10n.fmt("toast.skipped_hidden_format", Int64(1)))
                     && state.alertMessage.split(separator: "\n").count == 6)
        state.clearStagedItems()
        print("PASS  400 missing files leave a bounded alert with three examples and preserve the valid selection")
    }

    static func checkImportReview() async throws {
        let state = AppState(startMonitoring: false)
        var drive = fixtureDrive()
        drive.media.deepProbeCompleted = true
        drive.media.volumeName = "演示光盘"
        drive.media.volumePath = "/fixture"
        drive.media.volumeFormat = "UDF"
        drive.media.volumeIsReadOnly = false
        drive.media.mountedAvailableBytes = 64000
        state.snapshot.drives = [drive]
        state.selectedDriveID = drive.id
        state.reconcileDiscBrowserContext()
        precondition(state.checksBeforeEject && state.ejectActionLabel == L10n.tr("toolbar.check_and_eject"))
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("disc-review-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let image = work.appendingPathComponent("archive.iso")
        try Data("example".utf8).write(to: image)
        state.discBrowsePathComponents = ["照片"]
        state.discSubdirectoryEntries = [.init(name: "archive.iso", relativePath: "照片/archive.iso",
                                               isDirectory: false, sizeBytes: 8)]
        state.handleIncomingURLs([image])
        guard case let .importFiles(request) = state.activeModal else { preconditionFailure("Missing direct review") }
        precondition(request.folder == ["照片"] && request.volume == "演示光盘" && request.urls == [image])
        precondition(!state.canEditMountedFiles && !state.isOperationRunning && state.confirmedImportDrive(request) == drive)
        let preview = try await state.previewDiscImport(request)
        precondition(preview.renamed && preview.names == ["archive 2.iso"] && preview.totalBytes == 7)
        state.discBrowsePathComponents = []
        state.confirmDiscImport(request, preview: preview)
        precondition(!state.isOperationRunning && state.confirmedImportDrive(request) == nil)
        state.discBrowsePathComponents = request.folder
        state.snapshot.drives[0].media.volumePath = "/changed"
        precondition(state.confirmedImportDrive(request) == nil)
        state.snapshot.drives[0] = drive
        state.snapshot.drives[0].media.registryEntryID = 500
        precondition(state.confirmedImportDrive(request) == nil)
        state.snapshot.drives[0] = drive
        state.dismissNonRunningModal()
        state.handleIncomingURLs([image])
        precondition(state.confirmedImportDrive(request) == nil)
        state.confirmDiscImport(request, preview: preview)
        precondition(!state.isOperationRunning)
        state.driveDisconnected()
        precondition(state.activeModal == nil && !state.canRetryDetection)
        state.reconnectTask?.cancel()
        print("PASS  Direct import previews real file sizes and expires on folder, mount, disc, sheet or connection changes")
    }

    static func checkResultSemantics() {
        let reported = OperationUpdate(phase: "read", fractionCompleted: 0.437, reportedByDrive: true, message: "")
        precondition(reported.drivePercent == 43)
        precondition(OperationUpdate(phase: "preparing", fractionCompleted: 0.2, message: "").drivePercent == nil)
        for bad in [Double.infinity, -.infinity, .nan, -1] {
            precondition(OperationUpdate(phase: "", fractionCompleted: bad, reportedByDrive: true, message: "").drivePercent == nil)
        }
        let interruptions: [BurnEngineError] = [.mediaChanged, .driveDisconnected, .operationTimedOut("test"), .cancelled]
        for issue in interruptions {
            let submitted = OperationResult.failure(issue, submitted: true)
            precondition(submitted.result == .notConfirmed && submitted.interrupted)
            precondition(OperationResult.failure(issue, submitted: false).result != .notConfirmed)
        }
        let model = AppState(startMonitoring: false)
        let errors: [(BurnEngineError, OperationResult)] = [
            (.recordingStatusLost, .notConfirmed), (.burnAbortPendingFirmware, .notConfirmed),
            (.unconfirmedWrite(written: true, detail: "offline"), .notConfirmed),
            (.mountedOperationPending, .notConfirmed), (.cancelled, .stopped), (.sourceChanged("test"), .failed)]
        for (error, result) in errors {
            let (id, _) = model.beginOperation(kind: .burnWriteOnce, phase: "read", message: "")
            precondition(model.operationResult == nil && model.activeOperation?.fractionCompleted == nil)
            model.needsPostOperationRefresh = false
            model.failOperation(for: id, error: error)
            model.receiveProgressUpdate(reported, for: id)
            precondition(model.operationResult == result && result.dismissTitle != L10n.tr("common.done"))
            precondition(model.activeOperation?.drivePercent == nil && model.activeOperation?.isFinished == true)
            model.dismissOperationSheet()
            precondition(model.activeOperation == nil && model.operationResult == nil)
        }
        let (id, _) = model.beginOperation(kind: .buildISO, phase: "create", message: "")
        model.finishOperation(for: id, update: .init(phase: "done", message: "", isFinished: true),
                              burnedItemIDsToRemove: nil)
        precondition(model.operationResult == .success && model.operationResult?.dismissTitle == L10n.tr("common.done"))
        model.dismissOperationSheet()
        print("PASS  Separate uncertain writes, cancellations, failures and success, only measured drive progress is numeric")
    }

    static func checkResultSheet() {
        precondition(BlankWriteMode.allCases.map(\.title) == [
            L10n.tr("mode.blank.multi_session.title"),
            L10n.tr("mode.blank.vat.title"),
            L10n.tr("mode.blank.finalize.title")
        ])
        precondition(BlankWriteMode.liveUDFVAT.explanation == L10n.tr("mode.blank.vat.desc"))
        precondition(BlankWriteMode.finalizedArchive.explanation == L10n.tr("mode.blank.finalize.desc"))
        L10n.withLanguage("en") {
            precondition(BlankWriteMode.liveUDFVAT.title == "USB Drive Mode (Rename & Organize)")
        }
        L10n.withLanguage("zh-Hans") {
            precondition(BlankWriteMode.liveUDFVAT.title == "U 盘模式（可改名和整理）")
        }
        for check in [OperationUpdate.Check.verifyFiles, .readBackDisc] {
            let model = AppState(startMonitoring: false)
            let (operation, handle) = model.beginOperation(kind: .reviveDisc, phase: "prepare", message: "")
            model.requestCancelActiveOperation()
            precondition(model.showCancelBurnConfirm)
            model.receiveProgressUpdate(OperationUpdate(phase: "different wording", check: check, message: ""), for: operation)
            precondition(!model.showCancelBurnConfirm)
            model.requestCancelActiveOperation()
            precondition(handle.isCancelled == (check == .readBackDisc) && !model.showCancelBurnConfirm)
            model.needsPostOperationRefresh = false
            model.failOperation(for: operation, error: BurnEngineError.cancelled)
            model.dismissOperationSheet()
        }
        print("PASS  Mode labels and verification cancellation independent of display text")
        let state = AppState(startMonitoring: false)
        state.pendingUDFDeletes = ["old"]
        precondition(state.changeSummary(state.stagingSummary, includeDeletes: true, includeMoves: true) == L10n.fmt("summary.deletes_format", Int64(1)))
        state.pendingUDFDeletes = []
        state.pendingMoves = ["file": "new"]
        precondition(state.changeSummary(state.stagingSummary, includeDeletes: true, includeMoves: true) == L10n.fmt("summary.moves_format", Int64(1)))
        state.pendingMoves = [:]
        print("PASS  Delete-only and rename-only summaries omit empty additions")
        let file = DiscFileEntry(name: "one", relativePath: "one", isDirectory: false, sizeBytes: 42)
        let recovery = DiscRecoverySessionInfo(filesystemKind: .iso9660,
            skippedSessions: [SkippedSessionAssessment(sessionNumber: 2, trackNumbers: [2], startLBA: 512,
                endLBA: 975, evidence: .emptyOrCorruptVerified, detail: "empty")],
            baseline: DiscRecoveryBaselineFingerprint(recoveredSessionNumber: 1, recoveredSessionStartLBA: 0,
                recoveredLastRecordedLBA: 319, content: .iso9660(pvdSectorSHA256: "iso", hasJoliet: true, isElToritoFree: true)),
            recoveredVolumeName: "Archive", recoveredEntryCount: 1, recoveredFromOpenPacketTrack: false,
            strategy: .appendNewISOSession(targetTrackNumber: 3, nextWritableLBA: 1280),
            searchExhausted: false, failureSummary: "unreadable")
        let media = MediaInfo(state: .present, mediaType: "DVD+R", mediaClass: .dvd, isAppendable: true,
            blocksUsed: 784, blocksFree: 40000, sessionCount: 2, trackCount: 2, registryEntryID: 123,
            existingFiles: [file], latestSessionReadFailed: true, deepProbeCompleted: true, recoveryInfo: recovery)
        let drive = DriveInfo(id: "test", name: "Optical", media: media)
        state.snapshot.drives = [drive]
        state.selectedDriveID = drive.id
        let subtitle = state.windowSubtitle
        let (id, _) = state.beginOperation(kind: .reviveDisc, phase: "prepare", message: "")
        state.requestCancelActiveOperation()
        precondition(state.showCancelBurnConfirm)
        state.receiveProgressUpdate(OperationUpdate(phase: "close", message: "", canCancel: false), for: id)
        precondition(!state.showCancelBurnConfirm)
        state.snapshot.drives[0].media = MediaInfo(state: .none)
        state.reconcileDiscBrowserContext()
        precondition(state.workspaceDrive == drive && state.selectedDrive?.media.state == MediaPresenceState.none)
        state.dismissOperationSheet()
        precondition(state.isOperationRunning)
        // No real rescan is needed for this synthetic empty tray.
        state.needsPostOperationRefresh = false
        state.failOperation(for: id, error: BurnEngineError.burnFailed("test"))
        let terminal = state.activeOperation
        state.receiveProgressUpdate(OperationUpdate(phase: "late", message: ""), for: id)
        state.finishOperation(for: id, update: OperationUpdate(phase: "late success", message: ""), burnedItemIDsToRemove: nil)
        precondition(state.activeOperation == terminal && terminal?.isError == true)
        precondition(state.windowSubtitle == subtitle && state.effectiveVolumeNameForDisplay == "Archive")
        precondition(state.currentDiscEntries == [file] && state.currentDiscEntriesTotalCount == 1)
        precondition(state.effectiveTargetCapacityBytes == 40000 * 2048 && !state.canOpenReviveConfirm)
        state.dismissOperationSheet()
        precondition(!state.isOperationSheetPresented && state.currentDiscEntries.isEmpty)
        precondition(state.effectiveRecoveryInfo == nil && state.effectiveTargetCapacityBytes == 0)
        state.snapshot.drives = [drive]
        state.pendingRescanID = UUID()
        precondition(state.isSelectedDriveDeepProbePending)
        state.pendingRescanID = nil
        state.stagedItems = [StagedItem(name: "local", isDirectory: false, sizeBytes: 10)]
        let target = ConfirmedBurnTarget(drive: drive)
        precondition(state.driveMatchingConfirmedTarget(target) != nil)
        state.finalizeAppendSession = true
        state.dismissNonRunningModal()
        precondition(!state.finalizeAppendSession)
        state.pendingMoves = ["old": "Straße"]
        state.pendingUDFDeletes = ["Strasse"]
        precondition(state.moveConflict)
        state.finalizeAppendSession = true
        state.snapshot.drives.append(DriveInfo(id: "other", name: "Other", media: media))
        state.selectDrive(id: "other")
        precondition(state.selectedDriveID == "other" && !state.hasPendingDiscEdits && !state.finalizeAppendSession)
        precondition(state.stagedItems.count == 1)
        state.selectDrive(id: drive.id)
        print("PASS  Switching drives drops disc-specific edits but retains local files")
        print("PASS  Finalization reset and Unicode move conflicts")
        state.driveDisconnected()
        state.driveDisconnected()
        precondition(state.connectionUnstable && state.isSelectedDriveDeepProbePending)
        precondition(!state.canOpenBurnConfirm && state.driveMatchingConfirmedTarget(target) == nil)
        precondition(state.stagedItems.count == 1 && state.burnBlockingReason != nil)
        state.reconnectTask?.cancel()
        print("PASS  Repeated drive disconnects block confirmation and retain staged items")
        print("PASS  Result sheet snapshot, late updates, cancel confirmation, dismissal and rescan gate")
    }

    static func checkUSBDriveModeTransitions() {
        let state = AppState(startMonitoring: false)
        let caps = DriveCapabilities(canWrite: true, writesDVD: true, writesDVDR: true, writesDVDRW: true, writesDVDPlusR: true, writesDVDPlusRW: true)
        let blankRW = DriveInfo(
            id: "rw-1", name: "OpticalDrive", capabilities: caps,
            media: MediaInfo(state: .present, mediaType: "DVD+RW", mediaClass: .dvd, isBlank: true, isOverwritable: true, isErasable: true,
                             blocksFree: 2_295_104, blocksOverwritable: 2_295_104, bsdName: "disk4", registryEntryID: 1001)
        )
        state.snapshot.drives = [blankRW]
        state.selectedDriveID = blankRW.id
        precondition(state.canFormatSelectedRewritableAsLiveUDF && state.isBlankRandomWritable)

        // Blank DVD+RW defaults to direct-RW U-disk mode inside BurnConfirmSheet (1-step flow)
        state.stagedItems = [StagedItem(name: "doc.txt", isDirectory: false, sizeBytes: 128)]
        precondition(state.blankRewritableMode == .usbDriveMode && state.selectedBlankModeUsesRewritableLiveUDF)
        state.setBlankRewritableMode(.archiveBurn)
        precondition(!state.selectedBlankModeUsesRewritableLiveUDF)
        state.setBlankRewritableMode(.usbDriveMode)
        precondition(state.selectedBlankModeUsesRewritableLiveUDF)

        // Missing registryEntryID blocks direct-RW U-disk mode even inside BurnConfirmSheet
        var unboundRW = blankRW
        unboundRW.media.registryEntryID = nil
        state.snapshot.drives = [unboundRW]
        precondition(state.burnBlockingReason != nil)
        state.snapshot.drives = [blankRW]
        precondition(state.burnBlockingReason == nil && state.canOpenBurnConfirm)

        // Switching directly from BurnConfirmSheet -> FormatLiveUDFConfirmSheet on a blank DVD+RW
        state.requestBurnConfirmation()
        guard case .burnConfirm(let target) = state.activeModal else {
            preconditionFailure("Expected burnConfirm modal for blank DVD+RW")
        }
        state.switchBurnConfirmToFormatLiveUDF(from: target)
        guard case .formatLiveUDFConfirm(let fmtTarget) = state.activeModal, fmtTarget.registryEntryID == 1001 else {
            preconditionFailure("Expected transition from burnConfirm to formatLiveUDFConfirm")
        }
        state.dismissNonRunningModal()

        // Blank DVD-RW / CD-RW unify U-disk choice to direct-RW (no competing VAT mode) and clear testBurnOnly
        let blankDVDRW = DriveInfo(
            id: "rw-seq", name: "OpticalDrive",
            capabilities: DriveCapabilities(canWrite: true, writesCD: true, writesCDRW: true, writesDVD: true, writesDVDRW: true, canTestWriteDVD: true),
            media: MediaInfo(state: .present, mediaType: "DVD-RW", mediaClass: .dvd, isBlank: true, isAppendable: true, isErasable: true,
                             blocksFree: 2_298_496, bsdName: "disk4", registryEntryID: 1501)
        )
        state.snapshot.drives = [blankDVDRW]
        state.selectedDriveID = blankDVDRW.id
        precondition(BlankWriteMode.liveUDFVAT.displayTitle(for: blankDVDRW.media) == L10n.tr("mode.blank.rw_direct.title"))
        precondition(BlankWriteMode.liveUDFVAT.displayExplanation(for: blankDVDRW.media) == L10n.tr("mode.blank.rw_direct.desc"))
        state.setBlankWriteMode(.isoMultiSession)
        precondition(!state.selectedBlankModeUsesRewritableLiveUDF)
        state.testBurnOnly = true
        state.setBlankWriteMode(.liveUDFVAT)
        precondition(state.selectedBlankModeUsesRewritableLiveUDF && !state.testBurnOnly)
        state.setBlankWriteMode(.finalizedArchive)
        precondition(!state.selectedBlankModeUsesRewritableLiveUDF)
        var blankCDRW = blankDVDRW
        blankCDRW.media.mediaType = "CD-RW"
        blankCDRW.media.mediaClass = .cd
        precondition(BlankWriteMode.liveUDFVAT.displayTitle(for: blankCDRW.media) == L10n.tr("mode.blank.rw_direct.title"))
        precondition(BlankWriteMode.liveUDFVAT.displayExplanation(for: blankCDRW.media) == L10n.tr("mode.blank.cdrw_direct.desc"))

        // Restore blankRW for swap check
        state.snapshot.drives = [blankRW]
        state.selectedDriveID = blankRW.id

        // Must refuse transition if the disc was swapped while BurnConfirmSheet was open
        state.requestBurnConfirmation()
        guard case .burnConfirm(let staleTarget) = state.activeModal else {
            preconditionFailure("Expected burnConfirm before swap check")
        }
        var swapped = blankRW
        swapped.media.registryEntryID = 1002
        state.snapshot.drives = [swapped]
        state.switchBurnConfirmToFormatLiveUDF(from: staleTarget)
        if case .formatLiveUDFConfirm = state.activeModal {
            preconditionFailure("Swapped disc must not transition to formatLiveUDFConfirm")
        }
        state.dismissNonRunningModal()

        // Non-blank erasableClosed DVD+RW exposes U-disk init & erase only after healthy deep probe,
        // and ImageBurnConfirmSheet can cleanly jump to eraseConfirm for non-blank erasable discs.
        var closedRW = blankRW
        closedRW.media.isBlank = false
        closedRW.media.blocksFree = 0
        closedRW.media.blocksUsed = 2_295_104
        closedRW.media.volumeIsReadOnly = true
        closedRW.media.deepProbeCompleted = false
        state.snapshot.drives = [closedRW]
        precondition(!state.canFormatSelectedRewritableAsLiveUDF && !state.canEraseCurrentDisc)
        closedRW.media.deepProbeCompleted = true
        state.snapshot.drives = [closedRW]
        precondition(state.discState == .erasableClosed && state.canFormatSelectedRewritableAsLiveUDF && state.canEraseCurrentDisc)
        let pendingImage = PendingImageBurn(url: URL(fileURLWithPath: "/fixture/os.iso"), fileSizeBytes: 1024, boundTarget: nil)
        state.activeModal = .imageBurnConfirm(pendingImage)
        precondition(!state.canEraseCurrentDisc && state.canEraseDiscIgnoringModal(closedRW))
        state.switchImageBurnConfirmToErase(from: pendingImage)
        guard case .eraseConfirm(let eraseDrive) = state.activeModal, eraseDrive.media.registryEntryID == 1001 else {
            preconditionFailure("Expected imageBurnConfirm -> eraseConfirm transition for non-blank erasable disc")
        }
        state.dismissNonRunningModal()
        closedRW.media.latestSessionReadFailed = true
        state.snapshot.drives = [closedRW]
        precondition(!state.canFormatSelectedRewritableAsLiveUDF)

        // Write-once DVD-R must never expose rewritable live UDF format
        let blankDVDR = DriveInfo(
            id: "r-1", name: "OpticalDrive", capabilities: caps,
            media: MediaInfo(state: .present, mediaType: "DVD-R", mediaClass: .dvd, isBlank: true, isAppendable: true,
                             blocksFree: 2_298_496, bsdName: "disk4", registryEntryID: 2001)
        )
        state.snapshot.drives = [blankDVDR]
        state.selectedDriveID = blankDVDR.id
        precondition(!state.canFormatSelectedRewritableAsLiveUDF && !state.selectedBlankModeUsesRewritableLiveUDF)
        precondition(BlankWriteMode.liveUDFVAT.displayTitle(for: blankDVDR.media) == L10n.tr("mode.blank.vat.title"))
        precondition(BurnPreset.liveUDFVAT.title == L10n.tr("preset.live_udf"))
        precondition(DiscState.writableUDF.statusLabel == L10n.tr("disc_state.writable_udf"))
        print("PASS  USB-drive mode unified blank/rewritable flows, erase jump and transition guards")
    }

    static func checkMultiLanguageUIModel() {
        let nonCJK = Set(["en", "ko", "de", "fr", "es", "pt-BR", "ru"])
        let state = AppState(startMonitoring: false)
        for lang in L10n.supportedLanguages {
            L10n.withLanguage(lang) {
                let titles = BlankWriteMode.allCases.map(\.title) + BlankRewritableMode.allCases.map(\.title)
                precondition(titles.allSatisfy { !$0.isEmpty && !$0.contains(".") })
                let staged = [
                    StagedItem(name: "a.txt", isDirectory: false, sizeBytes: 1024),
                    StagedItem(name: "b.txt", isDirectory: false, sizeBytes: 1024)
                ]
                let summary = state.changeSummary(
                    StagingPlanner.summarize(items: staged, targetCapacityBytes: 100_000, mediaClass: .dvd, isMultiSession: false),
                    includeDeletes: false, includeMoves: false
                )
                precondition(summary.contains("2"))
                let report = state.diagnosticsReport()
                precondition(report.contains("Locale: \(lang)"))
                let remountFail = DiscRevivalOutcome(
                    completedStep: .sessionWrittenAndVerified, shouldConsumeStagedItems: true,
                    mustForceRescan: true, remountAttempted: true, remountSucceeded: false,
                    ejectSucceeded: nil, verifiedTargetLBA: 100,
                    warningMessage: "操作已完成。访达暂时打不开光盘，请稍后刷新，不要重复写入。",
                    technicalDetail: nil
                )
                let repairMsg = AppState.repairMessage(remountFail)
                precondition(repairMsg.contains(L10n.tr("progress.repair_ok_msg"))
                             && repairMsg.contains(L10n.tr("progress.remount_failed_note")),
                             "repairMessage must preserve remount warning in \(lang): \(repairMsg)")
                if nonCJK.contains(lang) {
                    let hasHan = (titles.joined() + repairMsg).unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
                    precondition(!hasHan, "Unexpected Han character in \(lang): \(titles)")
                }
            }
        }
        print("PASS  AppState localized modes, summaries and diagnostics across all 10 languages")
    }
}

@main
struct AppStateChecks {
    @MainActor static func main() async throws {
        try await AppState.checkNewUserFlows()
        try await AppState.checkInterruptedMeasurement()
        try await AppState.checkImportReview()
        AppState.checkResultSemantics()
        await AppState.checkBrowseAndTrayTimeout()
        await AppState.checkMountedFolderAfterProbe()
        await AppState.checkStalledReadCancellation()
        await AppState.checkDisconnectedBeforeWrite()
        await AppState.checkInterruptedMountedOperations()
        AppState.checkEventHistory()
        try await AppState.checkStagingAndImageRead()
        await AppState.checkDisconnectStorm()
        try await AppState.checkContinuingNotifications()
        try await AppState.checkScanBackoff()
        await AppState.checkReadFailuresAndRetry()
        await AppState.checkReplacementDuringProbe()
        await AppState.checkSleepAndCancelledDiscovery()
        await AppState.checkLoadingAndUnboundIdentity()
        AppState.checkResultSheet()
        AppState.checkUSBDriveModeTransitions()
        AppState.checkErasedDVDPlusRW()
        AppState.checkCDRW()
        AppState.checkMountedDeletion()
        AppState.checkDVDExchangeEligibility()
        AppState.checkRenameAndEjection()
        AppState.checkMultiLanguageUIModel()
        await AppState.checkConflictSheet()
    }
}
