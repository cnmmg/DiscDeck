import AppKit
import DiscDeckCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var state: AppState

    var body: some View {
        Group {
            if state.isISOBuilderMode {
                ISOBuilderView(state: state)
            } else if state.connectionUnstable && !state.isOperationSheetPresented {
                DriveStatusView(state: state, title: L10n.tr("status.disconnected.title"),
                                detail: L10n.tr("status.disconnected.detail"),
                                badge: "cable.connector", waiting: L10n.tr("status.disconnected.waiting"))
            } else if !state.isOperationSheetPresented, let reason = state.selectedReadFailure {
                DriveStatusView(state: state, title: state.waitingForDriveRelease ? L10n.tr("status.busy.title") : L10n.tr("status.read_failed.title"),
                                detail: reason, badge: "exclamationmark", warning: true,
                                waiting: state.waitingForDriveRelease ? L10n.tr("status.busy.waiting") : nil,
                                action: state.waitingForDriveRelease ? nil : .retry)
            } else if !state.isOperationSheetPresented && state.readingSelectedDrive {
                DriveStatusView(state: state, title: state.drives.isEmpty ? L10n.tr("status.scanning.title") : L10n.tr("status.reading_disc.title"),
                                detail: L10n.tr("status.keep_connected"), waiting: L10n.tr("status.checking"))
            } else {
                driveWorkspace
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.refreshSourcePresence()
        }
        .navigationTitle("DiscDeck")
        .navigationSubtitle(state.windowSubtitle)
        .toolbar {
            workspaceToolbar
        }
        .background(
            WindowCloseGuard(
                isBusy: { state.isHardwareOperationInProgress }
            )
        )
        .background(
            WindowKeyCommandMonitor(
                onCopy: { state.copyCurrentSelectionToClipboard() },
                onPaste: { state.pasteFilesFromClipboardIfAppropriate() },
                onSelectAll: { state.selectAllInActivePane() },
                onNavigateUp: { state.navigateDiscUp() }
            )
        )
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if state.pendingStagingTasks > 0 {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(L10n.tr("staging.measuring"))
                    Button(L10n.tr("staging.stop_measuring")) { state.cancelStaging() }
                }
                .padding(.bottom, 12)
            } else if state.needsStagingMeasurement && (state.visibleFilePane == .stagedFiles || state.hasIncrementalPanes) {
                HStack(spacing: 10) {
                    Label(L10n.tr("staging.stopped_kept"), systemImage: "pause.circle")
                    Button(L10n.tr("staging.remeasure")) { state.retryStagingMeasurement() }.buttonStyle(.borderedProminent)
                }
                .padding(.bottom, 12)
            } else if let toast = state.toastMessage {
                Text(toast)
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 16).padding(.bottom, 10)
                    .transition(.opacity)
            }
        }
        .task {
            await state.refreshHardware()
        }
        .sheet(isPresented: Binding(
            get: { state.activeModal != nil },
            set: { if !$0 { state.dismissNonRunningModal() } }
        )) {
            activeModalContent
        }
        .alert(state.alertTitle, isPresented: $state.isAlertPresented) {
            Button(L10n.tr("common.ok"), role: .cancel) {}
        } message: {
            Text(state.alertMessage)
        }
    }

    @ViewBuilder
    private var activeModalContent: some View {
        switch state.activeModal {
        case .importFiles(let request):
            DiscImportSheet(state: state, request: request)
        case .imageChoice(let url):
            ImageChoiceSheet(state: state, url: url)
        case .burnConfirm(let target):
            BurnConfirmSheet(state: state, boundTarget: target)
        case .reviveConfirm(let target):
            ReviveDiscConfirmSheet(state: state, boundTarget: target)
        case .imageBurnConfirm(let pending):
            ImageBurnConfirmSheet(state: state, pending: pending)
        case .formatLiveUDFConfirm(let target):
            FormatLiveUDFConfirmSheet(state: state, boundTarget: target)
        case let .deleteConfirm(target, entries):
            DeleteFilesSheet(state: state, target: target, entries: entries)
        case .eraseConfirm(let drive):
            EraseConfirmSheet(state: state, drive: drive)
        case .operationProgress:
            OperationProgressSheet(state: state)
        case .technicalDetails:
            TechnicalDetailsSheet(state: state)
        case .userGuide:
            UserGuideSheet(state: state)
        case .xorrisoGuide:
            XorrisoInstallSheet(state: state)
        case nil:
            EmptyView()
        }
    }

    // MARK: - Native macOS Toolbar

    @ToolbarContentBuilder
    private var workspaceToolbar: some ToolbarContent {
        if state.isISOBuilderMode {
            ToolbarItem(placement: .navigation) {
                Button { state.exitISOBuilderMode() } label: {
                    Label(L10n.tr("toolbar.back_to_disc"), systemImage: "chevron.left")
                }
                .help(L10n.tr("toolbar.back_to_disc.help"))
            }
        } else if state.drives.count > 1 {
            ToolbarItem(placement: .navigation) {
                Picker(L10n.tr("toolbar.drive_picker"), selection: Binding(get: { state.selectedDriveID }, set: { state.selectDrive(id: $0) })) {
                    ForEach(state.drives) { drive in
                        Text(drive.name).tag(Optional(drive.id))
                    }
                }
                .labelsHidden().frame(maxWidth: 200)
                .disabled(state.hasModalSheetOpen || state.isEjecting || state.connectionUnstable)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if !state.isISOBuilderMode && state.canEjectCurrentDisc &&
                state.discState != .unreadable && state.discState != .readOnlyDrive {
                Button { state.performPreferredEject() } label: {
                    if state.checksBeforeEject {
                        Label(L10n.tr("toolbar.check_and_eject"), systemImage: "eject").labelStyle(.titleAndIcon)
                    } else {
                        Label(L10n.tr("toolbar.eject"), systemImage: "eject")
                    }
                }
                .help(state.checksBeforeEject ? L10n.tr("toolbar.check_and_eject.help") : L10n.tr("toolbar.eject.help"))
            }
            Menu {
                if !state.isISOBuilderMode {
                    Button(L10n.tr("menu.make_iso")) { state.enterISOBuilderMode() }
                    Button(L10n.tr("toolbar.burn_existing_image")) { state.pickImageFileToBurn() }
                    if state.canReadCurrentDiscFiles {
                        Divider()
                        let readableOnly = state.effectiveRecoveryInfo != nil || state.workspaceDrive?.media.latestSessionReadFailed == true
                        Button(readableOnly ? L10n.tr("toolbar.save_readable_to_mac") : L10n.tr("toolbar.save_all_to_mac")) { state.exportAllDiscFiles() }
                        Button(L10n.tr("toolbar.backup_disc_to_iso")) { state.startBackupCurrentDiscToISO() }
                        if let media = state.workspaceDrive?.media, media.volumePath != nil,
                           !media.finderMountedOlderSession, !media.latestSessionReadFailed,
                           state.effectiveRecoveryInfo == nil {
                            Button(L10n.tr("common.open_in_finder")) { state.openMountedVolumeInFinder() }
                        }
                    }
                    if state.checksBeforeEject && state.canEjectCurrentDisc {
                        Button(L10n.tr("toolbar.skip_check_and_eject")) { state.ejectSelectedDrive() }
                    }
                    Divider()
                    Button(L10n.tr("menu.redetect_drives")) { Task { await state.refreshHardware(bypassCache: true) } }
                        .disabled(!state.canRetryDetection)
                }
                Button(L10n.tr("menu.guide")) { state.openUserGuide() }
                Button(L10n.tr("menu.technical_details")) { state.openTechnicalDetails() }
                if state.canFormatSelectedRewritableAsLiveUDF || state.canEraseCurrentDisc {
                    Divider()
                    if state.canFormatSelectedRewritableAsLiveUDF {
                        Button(state.discState == .writableUDF ? L10n.tr("toolbar.reinit_usb_mode") : L10n.tr("toolbar.init_usb_mode")) {
                            state.requestFormatRewritableAsLiveUDF()
                        }
                    }
                    if state.canEraseCurrentDisc {
                        Button(L10n.tr("toolbar.erase_disc"), role: .destructive) { state.requestEraseCurrentDisc() }
                    }
                }
            } label: {
                Label(L10n.tr("toolbar.more"), systemImage: "ellipsis.circle")
            }
            .disabled(state.hasModalSheetOpen)
            .help(L10n.tr("toolbar.more.help"))
        }
    }

    @ViewBuilder
    private var driveWorkspace: some View {
        switch state.discState {
        case .noDrive:
            DriveStatusView(state: state, title: L10n.tr("status.no_drive.title"), detail: L10n.tr("status.no_drive.detail"),
                            badge: "cable.connector", action: .retry, offersISO: true)
        case .unrecognizedUSBDrive:
            DriveStatusView(state: state, title: L10n.tr("status.unrecognized_usb.title"),
                            detail: L10n.tr("status.unrecognized_usb.detail"),
                            badge: "cable.connector", warning: true, action: .retry, offersISO: true)
        case .noDisc:
            DriveStatusView(state: state, title: L10n.tr("status.no_disc.title"),
                            detail: L10n.tr("status.no_disc.detail"),
                            badge: "plus", action: state.workspaceDrive?.capabilities.canOpenTray == true ? .tray : .retry,
                            offersISO: true)
        case .loading:
            DriveStatusView(state: state, title: state.loadingTimedOut ? L10n.tr("status.loading_long.title") : L10n.tr("status.reading_disc.title"),
                            detail: state.loadingTimedOut ? L10n.tr("status.loading_long.detail") : L10n.tr("status.keep_connected"),
                            waiting: state.loadingTimedOut ? nil : L10n.tr("status.identifying_disc"), action: state.loadingTimedOut ? .retry : nil)
        case .unreadable:
            DriveStatusView(state: state, title: L10n.tr("status.unreadable.title"),
                            detail: L10n.tr("status.unreadable.detail"),
                            badge: "exclamationmark", warning: true, action: state.canEjectCurrentDisc ? .eject : .retry)
        case .readOnlyDrive:
            DriveStatusView(state: state, title: L10n.tr("status.readonly_drive.title"), detail: L10n.tr("status.readonly_drive.detail"),
                            badge: "lock.fill", action: state.canEjectCurrentDisc ? .eject : .retry, offersISO: true)
        case .blankWritable, .appendable:
            WritableDiscView(state: state)
        case .windowsUDFVAT:
            if state.effectiveIsLiveUDFVATWritable { WritableDiscView(state: state) }
            else { DiscBrowserView(state: state) }
        case .writableUDF, .erasableClosed, .readOnly:
            if state.effectiveIsRevivalStagingWorkspace { RecoveryWorkspaceView(state: state) }
            else { DiscBrowserView(state: state) }
        }
    }
}

private struct DriveStatusView: View {
    enum Action {
        case retry
        case tray
        case eject

        var title: String {
            switch self {
            case .retry: return L10n.tr("status.action.retry")
            case .tray: return L10n.tr("status.action.tray")
            case .eject: return L10n.tr("status.action.eject")
            }
        }
    }

    @Bindable var state: AppState
    let title: String
    let detail: String
    var badge: String? = nil
    var warning = false
    var waiting: String? = nil
    var action: Action? = nil
    var offersISO = false

    var body: some View {
        VStack(spacing: 0) {
            DiscArtwork(size: 102, badge: badge, tint: warning ? .orange : .accentColor)
                .padding(.bottom, 23)
            Text(title).font(.system(size: 23, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(detail).foregroundStyle(.secondary).lineSpacing(3)
                .multilineTextAlignment(.center).frame(maxWidth: 396).padding(.top, 8)
            if !state.stagedItems.isEmpty {
                Text(L10n.fmt("status.staged_retained_format", Int64(state.stagedItems.count))).font(.callout.weight(.medium))
                    .padding(.top, 10)
            }
            if let waiting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(waiting)
                }
                .padding(.top, 24)
            } else if let action {
                Button {
                    switch action {
                    case .retry: Task { await state.refreshHardware(bypassCache: true) }
                    case .tray: state.openTraySelectedDrive()
                    case .eject: state.ejectSelectedDrive()
                    }
                } label: {
                    Text(state.isEjecting ? L10n.tr("status.operating_drive") : state.isScanning ? L10n.tr("status.detecting") : action.title)
                        .frame(minWidth: 110)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(action == .eject ? !state.canEjectCurrentDisc : !state.canRetryDetection)
                .padding(.top, 24)
            }
            if offersISO {
                Button(L10n.tr("status.make_iso_without_disc")) { state.enterISOBuilderMode() }
                    .buttonStyle(.link).padding(.top, 16)
            } else if warning && !state.waitingForDriveRelease {
                Button(L10n.tr("common.view_technical_details_ellipsis")) { state.openTechnicalDetails() }
                    .buttonStyle(.link).padding(.top, 16)
            }
        }
        .padding(24)
    }
}

// MARK: - Writing files and making an image

private struct WritableDiscView: View {
    @Bindable var state: AppState
    private var live: Bool { state.effectiveIsLiveUDFVATWritable }
    private var incremental: Bool { state.hasIncrementalPanes }
    private var media: MediaInfo? { state.workspaceDrive?.media }
    private var hasChanges: Bool { !state.stagedItems.isEmpty || (live && state.hasPendingDiscEdits) }
    private var capacity: String {
        state.effectiveTargetCapacityBytes > 0
            ? L10n.fmt("workspace.available_format", ByteFormatting.string(from: state.effectiveTargetCapacityBytes))
            : L10n.tr("workspace.capacity_unknown")
    }
    private var subtitle: String {
        if incremental {
            return [media?.mediaType, live ? L10n.tr("workspace.usb_mode_short") : nil, capacity, live ? L10n.tr("workspace.save_after_review") : L10n.tr("workspace.appendable_short")]
                .compactMap { $0 }.joined(separator: " · ")
        }
        return L10n.fmt("workspace.blank_disc_subtitle_format", media?.mediaType ?? L10n.tr("common.disc"), capacity)
    }

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(title: incremental ? media?.bestDisplayVolumeName ?? L10n.tr("workspace.continue_adding") : L10n.tr("workspace.burn_files"),
                            detail: subtitle, badge: incremental ? "plus" : nil) {
                if !incremental {
                    HStack(spacing: 8) {
                        if state.canFormatSelectedRewritableAsLiveUDF {
                            Button(L10n.tr("toolbar.init_usb_mode")) { state.requestFormatRewritableAsLiveUDF() }
                                .help(L10n.tr("workspace.init_usb_help"))
                        }
                        if state.stagedItems.isEmpty {
                            Button(L10n.tr("workspace.burn_iso_button")) { state.pickImageFileToBurn() }
                                .help(L10n.tr("workspace.burn_iso_help"))
                        }
                    }
                }
            }
            VStack(spacing: 12) {
                if state.discState == .appendable && !state.snapshot.toolchain.hasXorriso {
                    HStack {
                        DiscNotice(text: L10n.tr("workspace.xorriso_needed_notice"), symbol: "exclamationmark.triangle.fill", tone: .orange)
                        Button(L10n.tr("workspace.install_guide_button")) { state.openXorrisoGuide() }
                    }
                } else if incremental && media?.latestSessionReadFailed == true {
                    DiscNotice(text: L10n.tr("workspace.latest_session_incomplete"), symbol: "exclamationmark.triangle.fill", tone: .orange)
                } else if incremental && media?.finderMountedOlderSession == true {
                    DiscNotice(text: L10n.tr("workspace.finder_older_session"))
                } else if !incremental && !state.needsStagingMeasurement && state.autoSwitchedToFinalizeForLargeFile && state.blankSupportsMultiSession {
                    DiscNotice(text: L10n.tr("workspace.oversized_auto_finalize"))
                }

                if incremental {
                    HStack {
                        let count = media?.rawSessionEntryTotalCount ?? media?.existingFiles.count ?? 0
                        Picker(L10n.tr("workspace.view_files_picker"), selection: $state.incrementalPane) {
                            Text(media?.latestSessionReadFailed == true ? L10n.tr("workspace.pane.on_disc") : L10n.fmt("workspace.pane.on_disc_count_format", Int64(count))).tag(ActiveFilePane.discFiles)
                            Text(L10n.fmt("workspace.pane.to_add_count_format", Int64(state.stagedItems.count))).tag(ActiveFilePane.stagedFiles)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        Spacer()
                        if state.showingDiscFiles {
                            Button { state.pickFilesToStage() } label: { Label(L10n.tr("workspace.add_new_files"), systemImage: "plus") }
                                .disabled(!state.canAddFiles)
                                .buttonStyle(.borderedProminent).tint(hasChanges ? .secondary : .accentColor)
                        }
                    }
                }

                Group {
                    if incremental && state.showingDiscFiles {
                        DiscFileBrowserList(state: state, compact: true).discPanel()
                    } else {
                        StagingListView(state: state)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if live {
                    HStack {
                        Text(L10n.tr("workspace.disc_name")).foregroundStyle(.secondary)
                        TextField(L10n.tr("workspace.disc_name"), text: $state.volumeName)
                            .textFieldStyle(.roundedBorder).frame(maxWidth: 174)
                        Spacer()
                        Text(L10n.tr("workspace.vat_edit_hint"))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                if hasChanges || (live && state.burnBlockingReason != nil) {
                    reviewFooter
                } else if incremental && state.showingDiscFiles && !live {
                    Text(L10n.tr("workspace.append_drag_hint"))
                        .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 20)
        }
        .acceptFiles(state: state)
    }

    private var reviewFooter: some View {
        let summary = state.stagingSummary
        let changes = state.changeSummary(summary, includeDeletes: live, includeMoves: live)
        return HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                if !changes.isEmpty {
                    Text(changes).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }
                if !state.needsStagingMeasurement && summary.targetCapacityBytes > 0 && summary.itemCount > 0 {
                    ProgressView(value: min(1, summary.utilizationFraction))
                        .tint(summary.exceedsCapacity ? .red : .accentColor)
                        .accessibilityLabel(L10n.tr("workspace.capacity_accessibility"))
                }
                if state.fitsOnlyWhenFinalized {
                    Label(L10n.tr("workspace.fits_only_finalized_hint"), systemImage: "exclamationmark.circle")
                        .font(.callout)
                } else if let reason = state.burnBlockingReason, state.pendingStagingTasks == 0, !state.needsStagingMeasurement {
                    let text = summary.exceedsCapacity ? L10n.fmt("workspace.exceeds_capacity_advice_format", reason) : reason
                    Label(text, systemImage: "exclamationmark.circle.fill")
                        .font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                } else if !state.needsStagingMeasurement && summary.targetCapacityBytes > 0 && summary.itemCount > 0 {
                    Text(L10n.fmt("workspace.estimated_remaining_format", ByteFormatting.string(from: summary.remainingBytes)))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            Button { state.requestBurnConfirmation() } label: {
                Text(incremental ? L10n.tr("workspace.review_changes") : L10n.tr("workspace.next_step")).frame(minWidth: 88)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(!state.canOpenBurnConfirm)
            .help(L10n.tr("workspace.next_step_help"))
        }
    }
}

private struct ISOBuilderView: View {
    @Bindable var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(title: L10n.tr("workspace.iso.title"), detail: L10n.tr("workspace.iso.detail"), badge: "doc.fill") {
                if state.discState == .blankWritable {
                    Button(L10n.tr("workspace.iso.switch_to_burn")) { state.exitISOBuilderMode() }
                }
            }
            VStack(spacing: 14) {
                StagingListView(state: state)
                if !state.stagedItems.isEmpty {
                    if let reason = state.burnBlockingReason, state.pendingStagingTasks == 0, !state.needsStagingMeasurement {
                        DiscNotice(text: reason, symbol: "exclamationmark.circle.fill", tone: .orange)
                    }
                    HStack(spacing: 12) {
                        Text(L10n.tr("workspace.iso.name")).foregroundStyle(.secondary)
                        TextField(L10n.tr("workspace.iso.name"), text: $state.imageVolumeName)
                            .textFieldStyle(.roundedBorder).frame(width: 178)
                        Text(state.isoCapacityHint).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.tr("workspace.iso.save_button")) { state.startExportCrossPlatformISO() }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                            .disabled(state.effectiveStagedItems.isEmpty || state.burnBlockingReason != nil || state.hasModalSheetOpen)
                    }
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 20)
        }
        .acceptFiles(state: state)
    }
}

private struct FileDropZone: ViewModifier {
    var state: AppState
    @State private var targeted = false

    private var dropHint: String {
        if state.canEditMountedFiles { return L10n.tr("workspace.drop.check_destination") }
        if state.hasIncrementalPanes && state.showingDiscFiles && !state.discBrowsePathComponents.isEmpty {
            return L10n.tr("workspace.drop.stage_root")
        }
        return L10n.tr("workspace.drop.stage_default")
    }

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .overlay {
                if targeted && state.canAddFiles {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color.accentColor.opacity(0.1))
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .overlay {
                            Text(dropHint)
                                .font(.headline).padding(12).background(.regularMaterial, in: Capsule())
                        }
                        .padding(6).allowsHitTesting(false)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                let fileURLs = urls.filter(\.isFileURL)
                guard state.canAddFiles, !fileURLs.isEmpty else { return false }
                state.handleIncomingURLs(fileURLs)
                return true
            } isTargeted: { targeted = $0 }
    }
}

private extension View {
    func acceptFiles(state: AppState) -> some View { modifier(FileDropZone(state: state)) }
}

// MARK: - Shared Drag-and-Drop / Native List Staging Area

private struct StagingListView: View {
    @Bindable var state: AppState
    @State private var asksToClear = false

    var body: some View {
        if state.stagedItems.isEmpty {
            VStack(spacing: 9) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 46, weight: .regular))
                    .symbolRenderingMode(.hierarchical).foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text(L10n.tr("staging.empty.title")).font(.title3.weight(.semibold))
                Text(state.isISOBuilderMode ? L10n.tr("staging.empty.subtitle_iso") : L10n.tr("staging.empty.subtitle_disc"))
                    .font(.callout).foregroundStyle(.secondary)
                Button { state.pickFilesToStage() } label: { Text(L10n.tr("staging.choose_files")).frame(minWidth: 100) }
                    .controlSize(.large).buttonStyle(.borderedProminent)
                    .disabled(!state.canAddFiles).padding(.top, 7)
                    .help(L10n.tr("staging.choose_files.help"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                let border = RoundedRectangle(cornerRadius: 16)
                border.fill(Color(nsColor: .textBackgroundColor).opacity(0.75))
                border.fill(Color.accentColor.opacity(0.035))
                border.strokeBorder(Color.accentColor.opacity(0.37), style: StrokeStyle(lineWidth: 1.25, dash: [6, 5]))
            }
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    let total = state.stagedItems.count
                    let selected = state.selectedStagedIDs.count
                    Text(selected == 0 ? L10n.fmt("staging.header_count_format", Int64(total)) : L10n.fmt("staging.header_selected_format", Int64(selected), Int64(total)))
                        .font(.headline).monospacedDigit()
                    Spacer()
                    if !state.selectedStagedIDs.isEmpty {
                        Button(L10n.tr("staging.remove_selected")) { state.removeSelectedStagedItems() }
                            .help(L10n.tr("staging.remove_selected.help"))
                    }
                    Button(L10n.tr("staging.clear_list_ellipsis")) { asksToClear = true }
                        .buttonStyle(.link).foregroundStyle(.secondary)
                        .confirmationDialog(L10n.fmt("staging.clear_confirm_title_format", Int64(state.stagedItems.count)), isPresented: $asksToClear,
                                            titleVisibility: .visible) {
                            Button(L10n.tr("staging.clear_list"), role: .destructive) { state.clearStagedItems() }
                            Button(L10n.tr("common.cancel"), role: .cancel) {}
                        } message: {
                            Text(L10n.tr("staging.clear_confirm_message"))
                        }
                    Button { state.pickFilesToStage() } label: { Label(L10n.tr("staging.add_files"), systemImage: "plus") }
                        .disabled(!state.canAddFiles)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                Divider()
                let missingIDs = state.missingSourceIDs
                let conflictingIDs = state.conflictingItemIDs
                let oversizedIDs = state.oversizedForCurrentModeIDs
                let filteredIDs = state.filteredOutTopLevelIDs
                let unmeasured = state.unmeasuredStagedIDs

                Table(state.stagedItems, selection: $state.selectedStagedIDs) {
                    TableColumn(L10n.tr("staging.column_title")) { item in
                        StagedItemRow(
                            item: item,
                            isMissing: missingIDs.contains(item.id),
                            isConflicting: conflictingIDs.contains(item.id),
                            isOversized: !unmeasured.contains(item.id) && oversizedIDs.contains(item.id),
                            isFilteredJunk: filteredIDs.contains(item.id),
                            needsMeasurement: unmeasured.contains(item.id),
                            onRemove: { state.removeStagedItems([item.id]) }
                        )
                    }
                }
                .tableColumnHeaders(.hidden)
                .tableStyle(.inset(alternatesRowBackgrounds: false))
                .onDeleteCommand {
                    state.removeSelectedStagedItems()
                }
                .contextMenu(forSelectionType: UUID.self) { selection in
                    if !selection.isEmpty {
                        Button(selection.count > 1 ? L10n.fmt("staging.context.copy_many_format", Int64(selection.count)) : L10n.tr("staging.context.copy_one")) {
                            state.selectedStagedIDs = selection
                            _ = state.copySelectedStagedItemsToClipboard()
                        }
                        Button(L10n.tr("staging.context.remove")) {
                            state.removeStagedItems(selection)
                        }
                        if selection.count == 1,
                           let id = selection.first,
                           let url = state.stagedItems.first(where: { $0.id == id })?.sourceURL {
                            Button(L10n.tr("common.reveal_in_finder")) {
                                state.revealInFinder(url)
                            }
                        }
                    }
                } primaryAction: { selection in
                    if selection.count == 1, let id = selection.first,
                       let url = state.stagedItems.first(where: { $0.id == id })?.sourceURL {
                        state.revealInFinder(url)
                    }
                }
            }
            .discPanel()
        }
    }
}

private struct StagedItemRow: View {
    let item: StagedItem
    let isMissing: Bool
    let isConflicting: Bool
    let isOversized: Bool
    let isFilteredJunk: Bool
    let needsMeasurement: Bool
    let onRemove: () -> Void

    @State private var isHovering = false

    private var issueText: String? {
        if isMissing { return L10n.tr("staging.issue.missing") }
        if isConflicting { return L10n.tr("staging.issue.conflict") }
        if isOversized { return L10n.tr("staging.issue.oversized") }
        return nil
    }

    var body: some View {
        HStack(spacing: 10) {
            DiscFileIcon(name: item.name, folder: item.isDirectory, problem: issueText != nil)
                .opacity(isFilteredJunk ? 0.45 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .lineLimit(1).truncationMode(.middle).help(item.name)
                    .foregroundStyle(issueText != nil ? .red : (isFilteredJunk ? .secondary : .primary))

                if let issueText {
                    Text(issueText)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if isFilteredJunk {
                    Text(L10n.tr("staging.issue.filtered_junk"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Text(needsMeasurement ? L10n.tr("staging.size_unconfirmed") : ByteFormatting.string(from: item.recursiveSizeBytes))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .opacity(isHovering ? 1 : 0.5)
            .accessibilityLabel(L10n.fmt("staging.remove_item_a11y_format", item.name))
            .help(L10n.tr("staging.context.remove"))
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

// MARK: - Recovery and browsing

private struct RecoveryWorkspaceView: View {
    @Bindable var state: AppState

    var body: some View {
        let summary = state.stagingSummary
        let includesDeletes = state.effectiveIsRevivalUDFVATWorkspace
        let changes = state.changeSummary(summary, includeDeletes: includesDeletes, includeMoves: false)
        VStack(spacing: 0) {
            WorkspaceHeader(title: state.effectiveVolumeNameForDisplay,
                            detail: L10n.tr("recovery.subtitle"), badge: "clock.arrow.circlepath") {
                Button(L10n.tr("recovery.backup_first")) { state.exportAllDiscFiles() }
                    .disabled(!state.canReadCurrentDiscFiles || state.hasModalSheetOpen)
                    .buttonStyle(.borderedProminent)
            }
            VStack(spacing: 12) {
                DiscNotice(text: L10n.tr("recovery.notice"),
                           symbol: "exclamationmark.triangle.fill", tone: .orange)
                HStack {
                    Picker(L10n.tr("workspace.view_files_picker"), selection: $state.incrementalPane) {
                        Text(L10n.tr("recovery.pane.readable")).tag(ActiveFilePane.discFiles)
                        Text(L10n.fmt("workspace.pane.to_add_count_format", Int64(state.stagedItems.count))).tag(ActiveFilePane.stagedFiles)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    if state.showingDiscFiles {
                        Button { state.pickFilesToStage() } label: { Label(L10n.tr("staging.add_files"), systemImage: "plus") }
                            .disabled(!state.canAddFiles)
                    }
                }
                if state.showingDiscFiles {
                    DiscFileBrowserList(state: state, compact: true).discPanel()
                } else {
                    StagingListView(state: state)
                }
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let reason = state.revivalBlockingReason {
                            Label(reason, systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
                        } else if !changes.isEmpty {
                            Text(L10n.fmt("recovery.changes_prefix_format", changes)).fontWeight(.medium)
                        } else {
                            Text(L10n.tr("recovery.empty_changes_hint"))
                        }
                        if summary.targetCapacityBytes > 0 {
                            Text(L10n.fmt("workspace.available_format", ByteFormatting.string(from: summary.targetCapacityBytes)))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L10n.tr("recovery.review_button")) { state.requestReviveDamagedDisc() }
                        .controlSize(.large).disabled(!state.canOpenReviveConfirm)
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 20)
        }
        .acceptFiles(state: state)
    }
}

private struct DiscBrowserView: View {
    @Bindable var state: AppState
    private var drive: DriveInfo? { state.workspaceDrive }
    private var media: MediaInfo? { drive?.media }
    private var recovery: DiscRecoverySessionInfo? { state.effectiveRecoveryInfo }
    private var direct: Bool { drive?.canEditMountedFiles == true && state.discState == .writableUDF }
    private var needSeal: Bool { state.effectiveRecoveryPolicy.requiresIndependentSeal }
    private var detail: String {
        let type = (media?.mediaType).map { "\($0) · " } ?? ""
        if needSeal { return type + L10n.tr("browser.subtitle.interrupted") }
        if recovery != nil { return type + L10n.tr("browser.subtitle.earlier_only") }
        if media?.canBrowseFiles != true { return type + L10n.tr("browser.subtitle.unreadable_files") }
        if direct {
            let available = media?.mountedAvailableBytes.map { L10n.fmt("browser.subtitle.available_approx_format", ByteFormatting.string(from: $0)) } ?? ""
            return type + available + L10n.tr("browser.subtitle.direct_usb")
        }
        if state.discState == .erasableClosed { return type + L10n.tr("browser.subtitle.erasable_closed") }
        if drive?.capabilities.canWrite == false && media?.isAppendable == true { return type + L10n.tr("browser.subtitle.readonly_drive") }
        return type + L10n.tr("browser.subtitle.readonly_disc")
    }

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(title: media?.bestDisplayVolumeName ?? L10n.tr("browser.default_title"), detail: detail, badge: direct ? "pencil" : "lock.fill") {
                if media?.volumePath != nil && media?.canBrowseFiles == true &&
                    media?.finderMountedOlderSession != true && media?.latestSessionReadFailed != true && recovery == nil {
                    Button(L10n.tr("common.open_in_finder")) { state.openMountedVolumeInFinder() }
                        .disabled(state.isSelectedDriveDeepProbePending)
                }
            }
            VStack(spacing: 12) {
                if needSeal {
                    DiscNotice(text: L10n.tr("browser.notice.need_seal"),
                               symbol: "exclamationmark.triangle.fill", tone: .orange)
                } else if recovery != nil {
                    DiscNotice(text: L10n.tr("browser.notice.incomplete_changes"),
                               symbol: "exclamationmark.triangle.fill", tone: .orange)
                } else if media?.finderMountedOlderSession == true {
                    DiscNotice(text: L10n.tr("workspace.finder_older_session"))
                }

                if media?.canBrowseFiles == true {
                    DiscFileBrowserList(state: state, compact: false).discPanel()
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                        Text(media?.latestSessionReadFailed == true ? L10n.tr("browser.unreadable_latest") : L10n.tr("browser.no_visible_files"))
                            .font(.headline)
                        Text(L10n.tr("browser.reload_hint")).foregroundStyle(.secondary)
                        Button(L10n.tr("browser.reload_button")) { Task { await state.refreshHardware(bypassCache: true) } }
                            .disabled(!state.canRetryDetection)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).discPanel()
                }
                if direct || media?.canBrowseFiles == true || needSeal {
                    HStack(spacing: 12) {
                        if direct {
                            Text(state.checksBeforeEject
                                 ? L10n.tr("browser.direct_hint_check_eject")
                                 : L10n.tr("browser.direct_hint_plain"))
                                .font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button { state.pickFilesToStage() } label: { Label(L10n.tr("browser.write_files_button"), systemImage: "plus") }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                                .disabled(!state.canEditMountedFiles)
                        } else {
                            if needSeal {
                                Button(L10n.tr("browser.finish_previous_burn")) { state.requestReviveDamagedDisc() }
                                    .disabled(!state.canOpenReviveConfirm)
                            } else if state.discState == .erasableClosed {
                                if state.canFormatSelectedRewritableAsLiveUDF {
                                    Button(L10n.tr("toolbar.init_usb_mode")) { state.requestFormatRewritableAsLiveUDF() }
                                        .controlSize(.large)
                                        .help(L10n.tr("browser.init_usb_erasable_help"))
                                }
                                if state.canEraseCurrentDisc {
                                    Button(L10n.tr("toolbar.erase_disc")) { state.requestEraseCurrentDisc() }
                                        .controlSize(.large)
                                        .help(L10n.tr("browser.erase_disc_help"))
                                }
                            }
                            Spacer()
                            if media?.canBrowseFiles == true {
                                let selected = state.selectedDiscEntryIDs.count
                                let exportTitle = recovery == nil && media?.latestSessionReadFailed != true
                                    ? L10n.tr("browser.export_all_to_mac") : L10n.tr("browser.export_readable_to_mac")
                                Button(selected == 0 ? exportTitle : L10n.fmt("browser.export_selected_count_format", Int64(selected))) {
                                    if selected == 0 { state.exportAllDiscFiles() }
                                    else { state.exportSelectedDiscEntries() }
                                }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                                .disabled(!state.canReadCurrentDiscFiles || state.hasModalSheetOpen || state.isLoadingDiscSubdirectory ||
                                          (selected == 0 && media?.existingFiles.isEmpty == true))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 20)
        }
        .acceptFiles(state: state)
    }
}

// MARK: - Finder-Style Multi-Select Disc File Browser (⌘A / ⌘C / Breadcrumbs / Batch Export)

private struct DiscFileBrowserList: View {
    @Bindable var state: AppState
    let compact: Bool
    @State private var moveSource = ""
    @State private var moveDestination = ""
    @State private var moveTarget: ConfirmedBurnTarget?
    @State private var editingMove = false
    @State private var renameOnly = true

    private func edit(_ entry: DiscFileEntry, on drive: DriveInfo, rename: Bool) {
        moveSource = entry.relativePath
        let destination = state.pendingMoves[moveSource] ?? moveSource
        moveDestination = rename ? (destination as NSString).lastPathComponent : destination
        moveTarget = ConfirmedBurnTarget(drive: drive)
        renameOnly = rename
        editingMove = true
    }

    var body: some View {
        let entries = state.currentDiscEntries
        let selected = state.selectedDiscEntries
        let selectedCount = selected.count

        VStack(spacing: 0) {
            // Contextual Finder-like action & breadcrumb bar
            HStack(spacing: 8) {
                if !state.discBrowsePathComponents.isEmpty {
                    Button {
                        _ = state.navigateDiscUp()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel(L10n.tr("browser.nav.up_a11y")).help(L10n.tr("browser.nav.up_help"))

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            Button(L10n.tr("common.disc")) {
                                state.navigateDiscToBreadcrumb(index: -1)
                            }
                            .buttonStyle(.plain)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                            ForEach(Array(state.discBrowsePathComponents.enumerated()), id: \.offset) { idx, part in
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                Button(part) {
                                    state.navigateDiscToBreadcrumb(index: idx)
                                }
                                .buttonStyle(.plain)
                                .font(.caption.weight(idx == state.discBrowsePathComponents.count - 1 ? .semibold : .regular))
                                .foregroundStyle(idx == state.discBrowsePathComponents.count - 1 ? .primary : .secondary)
                            }
                        }
                    }
                } else {
                    let rootLabel = state.discState == .appendable ? L10n.tr("browser.root_appendable") :
                        L10n.fmt("browser.root_count_format", Int64(state.currentDiscEntriesTotalCount))
                    Text(selectedCount > 0 ? L10n.fmt("browser.selected_count_format", Int64(selectedCount)) : rootLabel)
                        .font(.body.weight(.medium)).lineLimit(1)
                }

                Spacer()

                if selectedCount > 0 {
                    if state.workspaceDrive?.canDeleteMountedFiles == true {
                        Button(role: .destructive) {
                            state.requestMountedDeletion(selected)
                        } label: {
                            Label(L10n.tr("common.delete_ellipsis"), systemImage: "trash")
                        }
                        .controlSize(.small)
                        .disabled(!state.canEditMountedFiles)
                        .help(L10n.tr("browser.delete_selected_help"))
                    }
                    if state.canMarkUDFDeletes && !state.isOperationRunning {
                        if state.isLiveUDFVATWritable, selectedCount == 1, let item = selected.first,
                           let drive = state.selectedDrive {
                            Button(L10n.tr("browser.rename")) { edit(item, on: drive, rename: true) }
                                .controlSize(.small)
                            Button(L10n.tr("browser.move_to")) { edit(item, on: drive, rename: false) }
                                .controlSize(.small)
                        }
                        let allMarked = selected.allSatisfy { state.pendingUDFDeletes.contains($0.relativePath) }
                        Button(allMarked ? L10n.tr("browser.undo_delete") : L10n.tr("browser.mark_delete"), role: allMarked ? nil : .destructive) {
                            for item in selected {
                                if allMarked {
                                    state.pendingUDFDeletes.remove(item.relativePath)
                                } else {
                                    state.pendingUDFDeletes.insert(item.relativePath)
                                }
                            }
                        }
                        .controlSize(.small)
                        .help(allMarked ? L10n.tr("browser.undo_delete_help") : L10n.tr("browser.mark_delete_help"))
                    }
                    Button {
                        state.copySelectedDiscEntriesToClipboard()
                    } label: {
                        Label(L10n.tr("common.copy"), systemImage: "doc.on.doc")
                    }
                    .controlSize(.small)
                    .disabled(state.isOperationRunning)
                    .help(L10n.tr("browser.copy_help"))

                    if compact || state.canEditMountedFiles {
                        Button(state.canMarkUDFDeletes ? L10n.tr("common.export_short") : L10n.tr("browser.export_selected_to_mac")) { state.exportSelectedDiscEntries() }
                            .controlSize(.small)
                            .disabled(!state.canReadCurrentDiscFiles || state.hasModalSheetOpen)
                    }
                } else if !entries.isEmpty {
                    Button(L10n.tr("common.select_all")) {
                        state.selectAllDiscEntries()
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.35))

            Divider()

            if !state.isLoadingDiscSubdirectory && state.currentDiscEntriesTotalCount > entries.count {
                Text(L10n.fmt("browser.truncated_listing_format", Int64(entries.count), Int64(state.currentDiscEntriesTotalCount)))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 6)
                Divider()
            }
            if state.isLoadingDiscSubdirectory {
                VStack(spacing: 8) {
                    Spacer()
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.tr("browser.loading_folder"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Text(state.workspaceDrive?.media.latestSessionReadFailed == true ? L10n.tr("browser.list_unavailable") :
                            state.discBrowsePathComponents.isEmpty ? L10n.tr("browser.empty_disc") : L10n.tr("browser.empty_folder"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(entries, selection: $state.selectedDiscEntryIDs) {
                    TableColumn(L10n.tr("browser.column_title")) { entry in
                        let markedDelete = state.effectiveCanMarkUDFDeletes && state.pendingUDFDeletes.contains(entry.relativePath)
                        HStack(spacing: 8) {
                            DiscFileIcon(name: entry.name, folder: entry.isDirectory)
                                .opacity(markedDelete ? 0.55 : 1)
                            Text(entry.name)
                                .lineLimit(1).truncationMode(.middle).help(entry.name)
                                .strikethrough(markedDelete, color: .red)
                                .foregroundStyle(markedDelete ? .secondary : .primary)
                            if let destination = state.pendingMoves[entry.relativePath] {
                                Text("→ \(destination)").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(destination)
                            }
                            if markedDelete {
                                Text(L10n.tr("browser.badge.pending_delete"))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.red)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.red.opacity(0.12), in: Capsule())
                            }
                            Spacer()
                            if entry.isDirectory {
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            } else {
                                Text(ByteFormatting.string(from: entry.sizeBytes))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .font(.body)
                        .padding(.vertical, compact ? 4 : 6)
                        .contentShape(Rectangle())
                    }
                }
                .tableColumnHeaders(.hidden)
                .tableStyle(.inset(alternatesRowBackgrounds: false))
                .contextMenu(forSelectionType: String.self) { selection in
                    let resolved = entries.filter { selection.contains($0.id) }
                    if !resolved.isEmpty {
                        Button(resolved.count == 1 ? L10n.fmt("browser.context.copy_one_format", resolved[0].name) : L10n.fmt("browser.context.copy_many_format", Int64(resolved.count))) {
                            state.selectedDiscEntryIDs = selection
                            state.copySelectedDiscEntriesToClipboard(entries: resolved)
                        }
                        .disabled(state.isOperationRunning)

                        Button(resolved.count == 1 ? L10n.tr("browser.context.export_one") : L10n.fmt("browser.context.export_many_format", Int64(resolved.count))) {
                            state.selectedDiscEntryIDs = selection
                            state.exportSelectedDiscEntries(entries: resolved)
                        }
                        .disabled(state.isOperationRunning)

                        if state.workspaceDrive?.canDeleteMountedFiles == true {
                            Divider()
                            Button(L10n.tr("menu.delete_from_disc"), role: .destructive) {
                                state.requestMountedDeletion(resolved)
                            }
                            .disabled(!state.canEditMountedFiles)
                        }

                        if state.canMarkUDFDeletes && !state.isOperationRunning {
                            Divider()
                            if state.isLiveUDFVATWritable, resolved.count == 1, let item = resolved.first,
                               let drive = state.selectedDrive {
                                Button(L10n.tr("browser.rename")) { edit(item, on: drive, rename: true) }
                                Button(L10n.tr("browser.move_to")) { edit(item, on: drive, rename: false) }
                                if state.pendingMoves[item.relativePath] != nil {
                                    Button(L10n.tr("browser.context.undo_move")) { state.pendingMoves[item.relativePath] = nil }
                                }
                            }
                            let allMarked = resolved.allSatisfy { state.pendingUDFDeletes.contains($0.relativePath) }
                            Button(allMarked ? L10n.tr("browser.context.undo_delete_mark") : (resolved.count == 1 ? L10n.fmt("browser.context.mark_delete_one_format", resolved[0].name) : L10n.fmt("browser.context.mark_delete_many_format", Int64(resolved.count))), role: allMarked ? nil : .destructive) {
                                for item in resolved {
                                    if allMarked {
                                        state.pendingUDFDeletes.remove(item.relativePath)
                                    } else {
                                        state.pendingUDFDeletes.insert(item.relativePath)
                                    }
                                }
                            }
                            .disabled(state.isOperationRunning)
                        }

                        if resolved.count == 1, let single = resolved.first {
                            Divider()
                            Button(single.isDirectory ? L10n.tr("browser.context.open_folder") : L10n.tr("browser.context.open_file")) {
                                state.openExistingDiscFile(single)
                            }
                            .disabled(state.isOperationRunning)
                        }

                        Divider()
                        Button(L10n.tr("common.select_all_shortcut")) {
                            state.selectAllDiscEntries()
                        }
                    } else {
                        Button(L10n.tr("common.select_all_shortcut")) {
                            state.selectAllDiscEntries()
                        }
                        .disabled(entries.isEmpty)
                    }
                } primaryAction: { selection in
                    if selection.count == 1,
                       let id = selection.first,
                       let entry = entries.first(where: { $0.id == id }) {
                        state.openExistingDiscFile(entry)
                    }
                }
            }
        }
        .alert(renameOnly ? L10n.tr("browser.alert.rename_title") : L10n.tr("browser.alert.move_title"), isPresented: $editingMove) {
            TextField(renameOnly ? L10n.tr("browser.alert.rename_placeholder") : L10n.tr("browser.alert.move_placeholder"), text: $moveDestination)
            Button(L10n.tr("common.cancel"), role: .cancel) {}
            Button(L10n.tr("common.confirm")) {
                guard let moveTarget, state.showingDiscFiles,
                      state.driveMatchingConfirmedTarget(moveTarget) != nil else { return }
                if renameOnly { state.queueRename(from: moveSource, to: moveDestination) }
                else { state.queueMove(from: moveSource, to: moveDestination) }
            }
            .disabled(moveDestination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                      (renameOnly && moveDestination.contains("/")))
        } message: {
            Text(renameOnly ? L10n.tr("browser.alert.rename_message") :
                    L10n.tr("browser.alert.move_message"))
        }
    }
}

// MARK: - AppKit Helpers (Finder-Style ⌘C/⌘V/⌘A/⌘↑ Monitor & Window Close Guard)

private struct WindowKeyCommandMonitor: NSViewRepresentable {
    let onCopy: () -> Bool
    let onPaste: () -> Bool
    let onSelectAll: () -> Bool
    let onNavigateUp: () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(onCopy: onCopy, onPaste: onPaste, onSelectAll: onSelectAll, onNavigateUp: onNavigateUp)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.hostView = view
        context.coordinator.start()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.onCopy = onCopy
        context.coordinator.onPaste = onPaste
        context.coordinator.onSelectAll = onSelectAll
        context.coordinator.onNavigateUp = onNavigateUp
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator {
        var onCopy: () -> Bool
        var onPaste: () -> Bool
        var onSelectAll: () -> Bool
        var onNavigateUp: () -> Bool
        weak var hostView: NSView?
        private var monitor: Any?

        init(
            onCopy: @escaping () -> Bool,
            onPaste: @escaping () -> Bool,
            onSelectAll: @escaping () -> Bool,
            onNavigateUp: @escaping () -> Bool
        ) {
            self.onCopy = onCopy
            self.onPaste = onPaste
            self.onSelectAll = onSelectAll
            self.onNavigateUp = onNavigateUp
        }

        func start() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self,
                      let hostWindow = self.hostView?.window,
                      hostWindow.isKeyWindow,
                      hostWindow.attachedSheet == nil else {
                    return event
                }
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let isEditingText = hostWindow.firstResponder is NSTextView

                if flags == .command {
                    let key = event.charactersIgnoringModifiers?.lowercased()
                    if key == "v", !isEditingText {
                        if self.onPaste() { return nil }
                    } else if key == "c", !isEditingText {
                        if self.onCopy() { return nil }
                    } else if key == "a", !isEditingText {
                        if self.onSelectAll() { return nil }
                    } else if event.keyCode == 126, !isEditingText { // ⌘↑ (Finder parent folder)
                        if self.onNavigateUp() { return nil }
                    }
                }
                return event
            }
        }

        func stop() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}

private struct WindowCloseGuard: NSViewRepresentable {
    let isBusy: () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isBusy: isBusy)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            context.coordinator.attach(to: view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isBusy = isBusy
        if nsView.window != nil {
            context.coordinator.attach(to: nsView.window)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate {
        var isBusy: () -> Bool
        private weak var attachedWindow: NSWindow?
        nonisolated(unsafe) private weak var originalDelegate: NSWindowDelegate?

        init(isBusy: @escaping () -> Bool) {
            self.isBusy = isBusy
        }

        func attach(to window: NSWindow?) {
            guard let window, attachedWindow !== window else { return }
            attachedWindow = window
            if let existing = window.delegate, existing !== self {
                originalDelegate = existing
            }
            window.delegate = self
        }

        override func responds(to aSelector: Selector!) -> Bool {
            if super.responds(to: aSelector) { return true }
            return originalDelegate?.responds(to: aSelector) ?? false
        }

        override func forwardingTarget(for aSelector: Selector!) -> Any? {
            if let originalDelegate, originalDelegate.responds(to: aSelector) {
                return originalDelegate
            }
            return super.forwardingTarget(for: aSelector)
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard isBusy() else {
                return originalDelegate?.windowShouldClose?(sender) ?? true
            }
            // Route busy main-window close through the SINGLE unified application termination flow
            // (eliminates double confirmation alerts and prevents tearing down monitors if user chooses "继续等待").
            NSApp.terminate(nil)
            return false
        }
    }
}
