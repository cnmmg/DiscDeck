import DiscDeckCore
import SwiftUI

// On macOS the native disclosure triangle is a small hit target. Keep its keyboard
// behavior and let people click anywhere on the label, including the summary.
private struct DetailDisclosure<Content: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    var summary: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            content()
        } label: {
            HStack {
                Text(title)
                if !isExpanded, let summary {
                    Spacer()
                    Text(summary).font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { isExpanded.toggle() }
        }
    }
}

// MARK: - Pre-Burn Configuration & Confirmation Sheet (Target-Bound, Nero + macOS Finder Style)

struct BurnConfirmSheet: View {
    @Bindable var state: AppState
    let boundTarget: ConfirmedBurnTarget

    private var liveMatchedDrive: DriveInfo? {
        state.driveMatchingConfirmedTarget(boundTarget)
    }

    private var targetIsValid: Bool {
        guard let drive = liveMatchedDrive else { return false }
        let discState = DiscDiagnosisEngine.classify(drive: drive, snapshot: state.snapshot)
        let writable = discState == .blankWritable
            || (discState == .appendable && state.snapshot.toolchain.hasXorriso)
            || (discState == .windowsUDFVAT && drive.media.supportsLiveUDFAppend)
        if !writable { return false }
        if state.testBurnOnly && (!drive.supportsHardwareTestWriteForCurrentMedia || state.selectedBlankModeUsesRewritableLiveUDF) {
            return false
        }
        return true
    }

    private var isLiveUDFSync: Bool {
        boundTarget.isUDFVAT && boundTarget.isAppendable && !boundTarget.isBlank
    }

    private var isAppend: Bool {
        boundTarget.isAppendable && !boundTarget.isBlank && !boundTarget.isUDFVAT
    }

    private var hasOversizedFile: Bool {
        state.stagingSummary.hasOversizedSingleFileForISO9660
    }

    private var canStartNow: Bool {
        let hasChanges = !state.effectiveStagedItems.isEmpty || (isLiveUDFSync && state.hasPendingDiscEdits)
        return targetIsValid
            && !state.isISOBuilderMode
            && state.burnBlockingReason == nil
            && hasChanges
            && !state.isOperationRunning
    }

    @State var advanced = false
    @State private var showDeletes = false
    @State private var showMoves = false

    private var summaryOfOptions: String {
        if state.selectedBlankModeUsesRewritableLiveUDF { return L10n.tr("sheet.burn.summary_rw_usb") }
        if state.testBurnOnly { return L10n.tr("sheet.burn.summary_test") }
        let checked = state.verifyAfterBurn ? L10n.tr("sheet.burn.summary_verify") : L10n.tr("sheet.burn.summary_no_verify")
        return state.ejectAfterBurn ? checked + L10n.tr("sheet.burn.summary_auto_eject_suffix") : checked
    }

    private var title: String {
        if state.testBurnOnly { return L10n.tr("sheet.burn.title_test") }
        return isLiveUDFSync ? L10n.tr("sheet.burn.title_live_sync") : L10n.tr("sheet.burn.title_default")
    }

    private var actionName: String {
        if state.selectedBlankModeUsesRewritableLiveUDF { return L10n.tr("sheet.burn.action_init_write") }
        if state.testBurnOnly { return L10n.tr("sheet.burn.action_test") }
        if state.finalizeAppendSession && (isAppend || isLiveUDFSync) { return L10n.tr("sheet.burn.action_write_finalize") }
        if isLiveUDFSync && !state.pendingUDFDeletes.isEmpty { return L10n.tr("sheet.burn.action_save_delete") }
        return isLiveUDFSync ? L10n.tr("sheet.burn.action_save") : (isAppend ? L10n.tr("sheet.burn.action_append") : L10n.tr("sheet.burn.action_burn"))
    }

    private var destination: String {
        guard let drive = liveMatchedDrive else { return L10n.tr("sheet.burn.recheck_drive_disc") }
        let mediaText: String
        if boundTarget.isBlank {
            if let type = drive.media.mediaType {
                mediaText = L10n.fmt("sheet.burn.blank_media_format", type)
            } else {
                mediaText = L10n.tr("disc_state.blank_writable")
            }
        } else {
            mediaText = drive.media.mediaType ?? L10n.tr("common.disc")
        }
        let cap = drive.media.availableWritableBytes
        let suffix = cap > 0 ? L10n.fmt("sheet.burn.available_suffix_format", ByteFormatting.string(from: cap)) : ""
        return L10n.fmt("sheet.burn.destination_format", drive.name, mediaText, suffix)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: title, subtitle: destination)
            if !targetIsValid {
                DiscNotice(text: L10n.tr("sheet.burn.target_invalid"), symbol: "exclamationmark.triangle.fill", tone: .orange)
                if state.liveDiscState == .blankWritable || (state.liveDiscState == .appendable && state.snapshot.toolchain.hasXorriso)
                    || state.isLiveUDFVATWritable {
                    Button(L10n.tr("sheet.burn.reconfirm_current")) { state.reconfirmCurrentBurnTarget() }
                        .disabled(state.isSelectedDriveDeepProbePending)
                }
            } else {
                options
                let summary = state.stagingSummary
                if state.fitsOnlyWhenFinalized {
                    DiscNotice(text: L10n.tr("sheet.burn.fits_finalized_notice"), tone: .orange)
                } else if let block = state.burnBlockingReason {
                    DiscNotice(text: block, symbol: "exclamationmark.circle.fill", tone: .red)
                } else {
                    HStack(spacing: 12) {
                        Text(state.changeSummary(summary, includeDeletes: isLiveUDFSync, includeMoves: isLiveUDFSync))
                            .fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if summary.targetCapacityBytes > 0 && summary.itemCount > 0 {
                            Text(L10n.fmt("sheet.burn.remaining_format", ByteFormatting.string(from: summary.remainingBytes)))
                                .foregroundStyle(.secondary).fixedSize()
                        }
                    }
                    .font(.callout).monospacedDigit()
                }
            }
            HStack {
                Button(L10n.tr("sheet.burn.back_to_edit")) { state.dismissNonRunningModal() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(actionName) {
                    state.executeBurnStagedItems(boundTarget: boundTarget, intendedTestBurn: state.testBurnOnly)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canStartNow)
            }
            .controlSize(.large)
        }
        .padding(24).frame(width: 526)
    }

    private var options: some View {
        BoundedSheetContent(limit: 454) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text(L10n.tr("workspace.disc_name")).fontWeight(.medium)
                    if state.isVolumeNameLocked || isLiveUDFSync {
                        Text(state.sanitizedVolumeNamePreview).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    } else {
                        TextField(L10n.tr("sheet.burn.volume_placeholder"), text: $state.volumeName)
                            .textFieldStyle(.roundedBorder).controlSize(.large)
                            .accessibilityLabel(L10n.tr("workspace.disc_name"))
                    }
                }
                if state.sanitizedVolumeNamePreview != state.effectiveVolumeNameForDisplay && !state.isVolumeNameLocked && !isLiveUDFSync {
                    Text(L10n.fmt("sheet.burn.sanitized_name_format", state.sanitizedVolumeNamePreview))
                        .font(.callout).foregroundStyle(.secondary)
                }
                if isLiveUDFSync || isAppend {
                    if isLiveUDFSync && !state.pendingUDFDeletes.isEmpty {
                        DiscNotice(text: L10n.fmt("sheet.burn.pending_deletes_notice_format", Int64(state.pendingUDFDeletes.count)),
                                   symbol: "trash.fill", tone: .orange)
                        DetailDisclosure(title: L10n.tr("sheet.burn.view_deletes"), isExpanded: $showDeletes) {
                            ForEach(state.pendingUDFDeletes.sorted(), id: \.self) { name in
                                Text(name).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                            }
                        }
                    }
                    if isLiveUDFSync && !state.pendingMoves.isEmpty {
                        DetailDisclosure(title: L10n.tr("sheet.burn.view_moves"), isExpanded: $showMoves) {
                            ForEach(state.pendingMoves.keys.sorted(), id: \.self) { name in
                                Text("\(name) → \(state.pendingMoves[name] ?? "")")
                                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                            }
                        }
                    }
                    Toggle(L10n.tr("sheet.burn.finalize_toggle"), isOn: $state.finalizeAppendSession)
                        .toggleStyle(.checkbox)
                } else if state.isBlankRandomWritable {
                    if liveMatchedDrive?.media.supportsRewritableLiveUDFFormat == true {
                        Text(L10n.tr("sheet.burn.question_rw")).font(.headline)
                        VStack(spacing: 0) {
                            ForEach(BlankRewritableMode.allCases, id: \.self) { mode in
                                if mode != .usbDriveMode { Divider().padding(.leading, 40) }
                                ChoiceRow(title: mode.title,
                                          detail: mode.explanation,
                                          selected: state.blankRewritableMode == mode) {
                                    state.setBlankRewritableMode(mode)
                                }
                            }
                        }
                        .discPanel(radius: 12)
                    } else {
                        DiscNotice(text: L10n.tr("sheet.burn.rw_whole_disc_notice"))
                    }
                } else if !state.blankSupportsMultiSession {
                    DiscNotice(text: L10n.tr("sheet.burn.single_session_only"))
                } else {
                    Text(L10n.tr("sheet.burn.question_blank")).font(.headline)
                    let media = liveMatchedDrive?.media
                    VStack(spacing: 0) {
                        ForEach(BlankWriteMode.allCases, id: \.self) { mode in
                            if mode != .isoMultiSession { Divider().padding(.leading, 40) }
                            let unavailable = hasOversizedFile && mode == .isoMultiSession
                            ChoiceRow(title: mode.displayTitle(for: media),
                                      detail: unavailable ? L10n.tr("sheet.burn.oversized_disabled") : mode.displayExplanation(for: media),
                                      selected: state.blankWriteMode == mode) {
                                state.setBlankWriteMode(mode)
                            }.disabled(unavailable)
                        }
                    }
                    .discPanel(radius: 12)
                }
                DetailDisclosure(title: L10n.tr("common.more_options"), isExpanded: $advanced, summary: summaryOfOptions) {
                    advancedOptions.padding(.top, 10)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(3)
        }
    }

    private var advancedOptions: some View {
        let drive = liveMatchedDrive
        let isRewritableUSBInit = state.selectedBlankModeUsesRewritableLiveUDF
        let isOpenPacket = isLiveUDFSync && state.isOpenPacketMMCPath(for: drive)
        let supportsTest = !isRewritableUSBInit && !isOpenPacket && boundTarget.supportsTestWrite && drive?.supportsHardwareTestWriteForCurrentMedia == true
        return VStack(alignment: .leading, spacing: 10) {
            if isRewritableUSBInit {
                Text(L10n.tr("sheet.burn.rw_usb_advanced_note"))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(L10n.tr("sheet.burn.ignore_metadata_toggle"), isOn: $state.ignoreMacOSMetadata)
                    .disabled(state.stagedItems.isEmpty)
            } else {
                if !isLiveUDFSync && !isAppend && state.effectiveBurnConfig.finalizeDisc {
                    Picker(L10n.tr("sheet.burn.format_picker"), selection: Binding(
                        get: { hasOversizedFile || state.finalizedUsesUDF },
                        set: { state.finalizedUsesUDF = $0 })) {
                        Text(L10n.tr("sheet.burn.format_universal")).tag(true)
                        Text(L10n.tr("sheet.burn.format_legacy")).tag(false)
                    }
                    .disabled(hasOversizedFile)
                    .help(L10n.tr("sheet.burn.format_help"))
                }
                BurnSpeedField(state: state, drive: drive, automaticOnly: isOpenPacket)
                Toggle(L10n.tr("sheet.burn.verify_toggle"), isOn: $state.verifyAfterBurn).disabled(state.testBurnOnly)
                Toggle(L10n.tr("sheet.burn.eject_toggle"), isOn: $state.ejectAfterBurn).disabled(state.testBurnOnly)
                Toggle(L10n.tr("sheet.burn.ignore_metadata_toggle"), isOn: $state.ignoreMacOSMetadata)
                    .disabled(state.stagedItems.isEmpty)
                if supportsTest {
                    Toggle(L10n.tr("sheet.burn.test_toggle"), isOn: $state.testBurnOnly)
                }
            }
        }
        .toggleStyle(.checkbox)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BurnSpeedField: View {
    @Bindable var state: AppState
    let drive: DriveInfo?
    var automaticOnly = false

    var body: some View {
        if automaticOnly || (drive?.burnSpeedOptions.isEmpty ?? true) {
            LabeledContent(L10n.tr("sheet.burn.speed_label"), value: L10n.tr("sheet.burn.speed_drive_auto"))
        } else {
            Picker(L10n.tr("sheet.burn.speed_label"), selection: Binding<Double?>(
                get: { state.validatedRequestedSpeedKBps },
                set: { state.requestedSpeedKBps = $0 }
            )) {
                Text(L10n.tr("common.auto")).tag(Double?.none)
                ForEach(drive?.burnSpeedOptions ?? []) { option in
                    Text(option.label).tag(Optional(option.speedKBps))
                }
            }
        }
    }
}

/// Let short sheets keep their intrinsic size. The actions stay visible on a small display.
private struct BoundedSheetContent<Content: View>: View {
    var limit: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content().fixedSize(horizontal: false, vertical: true)
            ScrollView { content().frame(maxWidth: .infinity, alignment: .leading) }
                .frame(height: limit)
        }
        .frame(maxHeight: limit)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ChoiceRow: View {
    @Environment(\.isEnabled) private var enabled
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                    .font(.system(size: 15)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.callout).foregroundStyle(enabled ? Color.secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 10).padding(.horizontal, 13)
            .background(selected ? Color.accentColor.opacity(0.075) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

struct ImageChoiceSheet: View {
    @Bindable var state: AppState
    let url: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: L10n.tr("sheet.image_choice.title"), subtitle: url.lastPathComponent, symbol: "opticaldisc")
            VStack(spacing: 0) {
                choice(L10n.tr("sheet.image_choice.as_disc.title"), L10n.tr("sheet.image_choice.as_disc.desc"), asDisc: true)
                Divider()
                choice(L10n.tr("sheet.image_choice.as_file.title"), L10n.tr("sheet.image_choice.as_file.desc"), asDisc: false)
            }
            .discPanel(radius: 12)
            if !state.stagedItems.isEmpty {
                DiscNotice(text: L10n.fmt("sheet.image_choice.staged_excluded_format", Int64(state.stagedItems.count)))
            }
            HStack {
                Spacer()
                Button(L10n.tr("common.cancel")) { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24).frame(width: 480)
    }

    private func choice(_ title: String, _ detail: String, asDisc: Bool) -> some View {
        Button { state.chooseImage(url, asDisc: asDisc) } label: {
            HStack(spacing: 12) {
                Image(systemName: asDisc ? "opticaldisc" : "doc").foregroundStyle(Color.accentColor)
                    .font(.title2).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(14).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct DiscImportSheet: View {
    @Bindable var state: AppState
    let request: PendingDiscImport
    @State private var preview: MountedImportPreview?
    @State private var failure: String?

    private var title: String {
        guard let preview else { return L10n.tr("sheet.import.title_loading") }
        return L10n.fmt("sheet.import.title_ready_format", Int64(preview.names.count), ByteFormatting.string(from: preview.totalBytes))
    }

    var body: some View {
        let drive = state.confirmedImportDrive(request)
        let available = drive?.media.mountedAvailableBytes
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: title, subtitle: drive?.name ?? L10n.tr("sheet.import.target_changed_subtitle"))
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L10n.tr("sheet.import.destination")).font(.headline)
                    Spacer()
                    if let available {
                        Text(L10n.fmt("sheet.import.available_format", ByteFormatting.string(from: available))).foregroundStyle(.secondary)
                    }
                }
                Label(([request.volume] + request.folder).joined(separator: "  ›  "), systemImage: "folder")
                    .textSelection(.enabled).lineLimit(3).truncationMode(.middle)
                    .help(([request.volume] + request.folder).joined(separator: "/"))
                Divider()
                if let preview {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(preview.names, id: \.self) { name in
                                Text(name).lineLimit(1).truncationMode(.middle).help(name)
                                    .textSelection(.enabled).frame(height: 24)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: min(144, CGFloat(preview.names.count) * 24))
                    if preview.renamed {
                        Text(L10n.tr("sheet.import.renamed_note")).font(.callout)
                    }
                    if preview.skipped > 0 {
                        Text(L10n.fmt("sheet.import.skipped_note_format", Int64(preview.skipped))).font(.callout)
                    }
                } else if failure == nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L10n.fmt("sheet.import.measuring_format", Int64(request.urls.count)))
                    }
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).discPanel(radius: 12)

            if drive == nil {
                DiscNotice(text: L10n.tr("sheet.import.target_invalid_notice"), symbol: "exclamationmark.triangle.fill", tone: .orange)
            } else if let failure {
                DiscNotice(text: failure, symbol: "exclamationmark.circle.fill", tone: .red)
            } else if let preview, let available, preview.totalBytes > available {
                DiscNotice(text: L10n.fmt("sheet.import.not_enough_space_format", ByteFormatting.string(from: preview.totalBytes - available)),
                           symbol: "exclamationmark.triangle.fill", tone: .orange)
            } else {
                DiscNotice(text: L10n.tr("sheet.import.direct_notice"))
            }
            HStack {
                Spacer()
                Button(L10n.tr("common.cancel")) { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
                Button(L10n.tr("sheet.import.confirm_button")) {
                    if let preview { state.confirmDiscImport(request, preview: preview) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(drive == nil || preview == nil || (preview?.totalBytes ?? 0) > (available ?? UInt64.max))
            }
            .controlSize(.large)
        }
        .padding(24).frame(width: 488)
        .task(id: request.id) {
            preview = nil
            failure = nil
            do { preview = try await state.previewDiscImport(request) }
            catch is CancellationError { return }
            catch {
                if !Task.isCancelled { failure = BurnEngineError.presentable(from: error).message }
            }
        }
    }
}

// MARK: - Damaged Session Revival Confirmation Sheet (Target-Bound, No Test-Write / No Finalize)

struct ReviveDiscConfirmSheet: View {
    @State private var showDeletes = false
    @State private var showAdvanced = false
    @State private var showDetails = false
    @Bindable var state: AppState
    let boundTarget: ConfirmedReviveTarget

    private var liveMatchedDrive: DriveInfo? {
        state.driveMatchingReviveTarget(boundTarget)
    }

    private var targetIsValid: Bool {
        liveMatchedDrive != nil
    }

    private var recovery: DiscRecoverySessionInfo {
        boundTarget.recoveryInfo
    }

    private var isSealOnly: Bool {
        if case .sealDamagedTrackOnly = recovery.strategy { return true }
        return false
    }

    private var usesSCSI: Bool {
        state.isSCSIRevivalPath(for: recovery.strategy)
    }

    private var isUDFRevival: Bool {
        !isSealOnly && recovery.filesystemKind == .udfVAT
    }

    private var canReconfirmCurrent: Bool {
        guard let drive = state.selectedDrive else { return false }
        return ConfirmedReviveTarget(drive: drive) != nil
    }

    private var canStartNow: Bool {
        targetIsValid
            && !state.isISOBuilderMode
            && !state.isScanning
            && !state.isSelectedDriveDeepProbePending
            && state.revivalBlockingReason == nil
            && !state.isOperationRunning
    }

    private var actionDescription: String {
        switch recovery.strategy {
        case .appendNewUDFVATSession, .appendNewISOSession, .appendOpenPacketUDFVAT:
            return L10n.tr("sheet.revive.desc_append")
        case .sealDamagedTrackOnly:
            return L10n.tr("sheet.revive.desc_seal")
        case .readOnlyOnly:
            return L10n.tr("sheet.revive.desc_readonly")
        }
    }

    var body: some View {
        let drive = liveMatchedDrive
        let changes = state.changeSummary(state.stagingSummary, includeDeletes: isUDFRevival, includeMoves: false)
        let label = recovery.recoveredVolumeName ?? drive?.media.bestDisplayVolumeName ?? L10n.tr("common.untitled_disc")
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: isSealOnly ? L10n.tr("sheet.revive.title_seal") : L10n.tr("sheet.revive.title_repair"),
                         subtitle: [drive?.name, drive?.media.mediaType, label].compactMap { $0 }.joined(separator: " · "),
                         symbol: "clock.arrow.circlepath", tint: .orange)
            if !targetIsValid {
                DiscNotice(text: L10n.tr("sheet.revive.target_changed"), symbol: "exclamationmark.triangle.fill", tone: .orange)
                if canReconfirmCurrent {
                    Button(L10n.tr("sheet.burn.reconfirm_current")) { state.reconfirmCurrentReviveTarget() }
                        .disabled(state.isSelectedDriveDeepProbePending)
                }
            } else {
                BoundedSheetContent(limit: 354) {
                    VStack(alignment: .leading, spacing: 14) {
                        DiscNotice(text: L10n.tr("sheet.revive.warning"),
                                   symbol: "exclamationmark.triangle.fill", tone: .orange)
                        Text(actionDescription).font(.headline)
                        if isSealOnly {
                            Text(L10n.tr("sheet.revive.seal_note"))
                        } else {
                            Text(L10n.fmt("sheet.revive.readable_count_format", Int64(recovery.recoveredEntryCount)))
                            Text(changes.isEmpty ? L10n.tr("sheet.revive.no_changes") : changes)
                            if isUDFRevival && !state.pendingUDFDeletes.isEmpty {
                                DetailDisclosure(title: L10n.tr("sheet.revive.view_deletes"), isExpanded: $showDeletes) {
                                    ForEach(state.pendingUDFDeletes.sorted(), id: \.self) { name in
                                        Text(name).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                                    }
                                }
                            }
                            DetailDisclosure(title: L10n.tr("common.more_options"), isExpanded: $showAdvanced) {
                                VStack(alignment: .leading, spacing: 10) {
                                    BurnSpeedField(state: state, drive: drive, automaticOnly: usesSCSI)
                                    if !usesSCSI {
                                        Toggle(L10n.tr("sheet.burn.verify_toggle"), isOn: $state.verifyAfterBurn)
                                        Toggle(L10n.tr("sheet.burn.eject_toggle"), isOn: $state.ejectAfterBurn)
                                    }
                                    if !state.stagedItems.isEmpty {
                                        Toggle(L10n.tr("sheet.burn.ignore_metadata_toggle"), isOn: $state.ignoreMacOSMetadata)
                                    }
                                }.toggleStyle(.checkbox).padding(.top, 8)
                            }
                        }
                        DetailDisclosure(title: L10n.tr("common.view_technical_details"), isExpanded: $showDetails) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(recovery.failureSummary)
                                Text(L10n.fmt("sheet.revive.session_read_format", Int64(recovery.baseline.recoveredSessionNumber)))
                                if let pin = recovery.baseline.content.pinnedVATLBA { Text("VAT LBA \(pin)") }
                                ForEach(Array(recovery.skippedSessions.enumerated()), id: \.offset) { _, skipped in
                                    Text(L10n.fmt("sheet.revive.skipped_session_format", Int64(skipped.sessionNumber), skipped.startLBA, skipped.endLBA, skipped.detail))
                                }
                            }.font(.caption).textSelection(.enabled).padding(.top, 8)
                        }
                    }.padding(2)
                }
                if let reason = state.revivalBlockingReason {
                    DiscNotice(text: reason, symbol: "exclamationmark.circle.fill", tone: .red)
                }
            }
            HStack {
                Spacer()
                Button(L10n.tr("common.cancel")) { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
                Button(isSealOnly ? L10n.tr("sheet.revive.action_seal") : L10n.tr("sheet.revive.action_repair")) { state.executeReviveDamagedDisc(boundTarget: boundTarget) }
                    .buttonStyle(.borderedProminent).disabled(!canStartNow)
            }
            .controlSize(.large)
        }
        .padding(24).frame(width: 520)
    }
}

// MARK: - Operation Progress Sheet

struct OperationProgressSheet: View {
    @Bindable var state: AppState
    @State private var showTechnicalDetail = false

    var body: some View {
        if let conflicts = state.nameConflicts {
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.fmt("sheet.conflicts.title_format", Int64(conflicts.paths.count))).font(.headline)
                Text(L10n.tr("sheet.conflicts.detail"))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(conflicts.paths, id: \.self) { path in
                            Text(path).textSelection(.enabled)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 112)
                HStack {
                    Button(L10n.tr("sheet.conflicts.replace"), role: .destructive) { state.resolveNameConflicts(.replace(conflicts)) }
                    Spacer()
                    Button(L10n.tr("common.cancel")) { state.resolveNameConflicts(nil) }.keyboardShortcut(.cancelAction)
                    Button(L10n.tr("sheet.conflicts.keep_both")) { state.resolveNameConflicts(.keepBoth) }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(22)
            .frame(width: 480)
            .interactiveDismissDisabled()
        } else {
            progressContent
        }
    }

    @State private var copied = false

    private var progressContent: some View {
        let update = state.activeOperation ?? OperationUpdate(phase: L10n.tr("sheet.progress.preparing"), message: L10n.tr("sheet.progress.please_wait"))
        let disconnected = state.connectionUnstable && state.activeOperationKind != .buildISO
        let result = state.operationResult ?? (update.isError ? OperationResult.failed : .success)
        let waiting = disconnected || state.cancellationPending || state.operationDelayed

        return VStack(alignment: .leading, spacing: 18) {
            if update.isFinished {
                switch result {
                case .success:
                    SheetHeading(title: update.phase, subtitle: update.message, symbol: "checkmark.circle.fill", tint: .green)
                case .notConfirmed:
                    SheetHeading(title: update.phase, subtitle: update.message, symbol: "exclamationmark.triangle.fill", tint: .orange)
                case .stopped:
                    SheetHeading(title: update.phase, subtitle: update.message, symbol: "stop.circle.fill", tint: .secondary)
                case .failed:
                    SheetHeading(title: update.phase, subtitle: update.message, symbol: "xmark.circle.fill", tint: .red)
                }
                if result == .notConfirmed && !state.stagedItems.isEmpty {
                    Text(L10n.fmt("sheet.progress.staged_retained_format", Int64(state.stagedItems.count)))
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 14) {
                    if waiting {
                        ProgressView().controlSize(.regular).frame(width: 46, height: 46)
                    } else {
                        DiscArtwork(size: 46)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(disconnected ? L10n.tr("status.disconnected.title") : state.cancellationPending ? L10n.tr("sheet.progress.stopping") :
                             state.operationDelayed ? L10n.tr("sheet.progress.still_waiting") : update.phase)
                            .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Text(runningMessage(update, disconnected: disconnected))
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if !waiting, let percent = update.drivePercent {
                        Text("\(percent)%").font(.title2.weight(.medium)).monospacedDigit()
                    }
                }
                if !waiting {
                    if let fraction = update.fractionCompleted {
                        ProgressView(value: fraction).accessibilityLabel(update.phase)
                    } else {
                        ProgressView().progressViewStyle(.linear).accessibilityLabel(update.phase)
                    }
                }
            }

            if update.isError, let detail = update.technicalDetail, !detail.isEmpty {
                DetailDisclosure(title: L10n.tr("common.view_technical_details"), isExpanded: $showTechnicalDetail) {
                    ScrollView {
                        Text(detail).font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(height: 108).discPanel(radius: 10)
                }
                .font(.callout)
            }

            if update.isFinished {
                HStack {
                    if result == .failed || result == .notConfirmed {
                        Button(copied ? L10n.tr("common.copied_diagnostics") : L10n.tr("common.copy_diagnostics")) {
                            copied = state.copyDiagnosticsReport()
                        }
                        .help(L10n.tr("common.copy_diagnostics_help"))
                    }
                    Spacer()
                    if let url = update.outputURL {
                        Button(L10n.tr("common.reveal_in_finder")) { state.revealInFinder(url) }
                    }
                    Button(result.dismissTitle) { state.dismissOperationSheet() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            } else if !state.cancellationPending && update.canCancel && update.check != .verifyFiles {
                HStack {
                    Spacer()
                    Button(update.check == .readBackDisc ? L10n.tr("sheet.progress.stop_check") : L10n.tr("sheet.progress.stop")) {
                        state.requestCancelActiveOperation()
                    }
                }
            }
        }
        .padding(24).frame(width: 484)
        .interactiveDismissDisabled(!update.isFinished)
        .confirmationDialog(L10n.tr("sheet.progress.cancel_burn_title"), isPresented: $state.showCancelBurnConfirm, titleVisibility: .visible) {
            Button(L10n.tr("sheet.progress.cancel_burn_confirm"), role: .destructive) { state.confirmCancelActiveOperation() }
            Button(L10n.tr("sheet.progress.cancel_burn_keep"), role: .cancel) {}
        } message: {
            Text(L10n.tr("sheet.progress.cancel_burn_message"))
        }
    }

    private func runningMessage(_ update: OperationUpdate, disconnected: Bool) -> String {
        if disconnected {
            return L10n.tr("sheet.progress.msg_disconnected")
        }
        if state.cancellationPending {
            return state.activeOperationKind == .buildISO ? L10n.tr("sheet.progress.msg_stopping_iso") : L10n.tr("sheet.progress.msg_stopping_drive")
        }
        if state.operationDelayed {
            return state.isHardwareOperationInProgress
                ? L10n.tr("sheet.progress.msg_delayed_drive")
                : L10n.tr("sheet.progress.msg_delayed_file")
        }
        return update.message
    }
}

// MARK: - Two-Step Target-Bound Image Burn Confirmation Sheet

struct ImageBurnConfirmSheet: View {
    @State private var showAdvanced = false
    @Bindable var state: AppState
    let pending: PendingImageBurn

    private var boundDrive: DriveInfo? {
        guard let target = pending.boundTarget else { return nil }
        return state.driveMatchingConfirmedTarget(target)
    }

    private var targetInvalidated: Bool {
        guard pending.boundTarget != nil else { return false }
        guard let drive = boundDrive else { return true }
        if DiscDiagnosisEngine.classify(drive: drive, snapshot: state.snapshot) != .blankWritable { return true }
        if state.testBurnOnly && !drive.supportsHardwareTestWriteForCurrentMedia { return true }
        return false
    }

    private var isBlankReady: Bool {
        boundDrive != nil && !targetInvalidated
    }

    private var availableBytes: UInt64 {
        boundDrive?.media.availableWritableBytes ?? 0
    }

    private var exceedsDisc: Bool {
        isBlankReady && availableBytes > 0 && pending.effectiveRequiredBytes > availableBytes
    }

    private var canBurnNow: Bool {
        pending.ready && isBlankReady && !exceedsDisc && !state.isOperationRunning
    }

    private var footerNote: String {
        if state.testBurnOnly {
            return L10n.tr("sheet.image_burn.footer_test")
        }
        if let analysis = pending.analysis, !analysis.windowsReadable {
            return L10n.tr("sheet.image_burn.footer_mac_only")
        }
        return L10n.tr("sheet.image_burn.footer_default")
    }

    var body: some View {
        let supportsTest = pending.boundTarget?.supportsTestWrite == true && boundDrive?.supportsHardwareTestWriteForCurrentMedia == true
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: state.testBurnOnly ? L10n.tr("sheet.image_burn.title_test") : L10n.tr("sheet.image_burn.title_burn"),
                         subtitle: pending.url.lastPathComponent)
            VStack(alignment: .leading, spacing: 10) {
                if pending.ready {
                    LabeledContent(L10n.tr("sheet.image_burn.file_size"), value: ByteFormatting.string(from: pending.fileSizeBytes))
                    if let required = pending.requiredDiscBytes, required != pending.fileSizeBytes {
                        LabeledContent(L10n.tr("sheet.image_burn.expanded_size"), value: ByteFormatting.string(from: required))
                    }
                } else {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(L10n.tr("sheet.image_burn.inspecting"))
                    }
                }
                Divider()
                if let drive = boundDrive, isBlankReady {
                    LabeledContent(L10n.tr("sheet.image_burn.target_drive"), value: drive.name)
                    LabeledContent(L10n.tr("sheet.image_burn.blank_disc"), value: (drive.media.mediaType ?? L10n.tr("common.disc"))
                                   + (availableBytes > 0 ? L10n.fmt("sheet.burn.available_suffix_format", ByteFormatting.string(from: availableBytes)) : ""))
                } else if !targetInvalidated, let current = state.selectedDrive, state.canEraseDiscIgnoringModal(current) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.fmt("sheet.image_burn.nonblank_rw_format", current.media.mediaType ?? L10n.tr("common.rewritable_disc")))
                            .fixedSize(horizontal: false, vertical: true)
                        Button(L10n.tr("sheet.image_burn.go_erase")) {
                            state.switchImageBurnConfirmToErase(from: pending)
                        }
                    }
                } else {
                    Text(targetInvalidated ? L10n.tr("sheet.image_burn.target_invalidated") :
                            state.selectedDrive == nil ? L10n.tr("sheet.image_burn.connect_and_insert") : L10n.tr("sheet.image_burn.insert_blank"))
                    if state.liveDiscState == .blankWritable && !state.isSelectedDriveDeepProbePending {
                        Button(L10n.tr("sheet.image_burn.check_current_disc")) { state.reconfirmCurrentImageBurnTarget(pending) }
                    }
                }
            }
            .monospacedDigit().padding(14).discPanel(radius: 12)

            if exceedsDisc {
                DiscNotice(text: L10n.tr("sheet.image_burn.exceeds_disc"),
                           symbol: "exclamationmark.circle.fill", tone: .red)
            } else {
                DiscNotice(text: footerNote + (state.stagedItems.isEmpty || state.testBurnOnly ? "" :
                                               L10n.fmt("sheet.image_burn.staged_ignored_suffix_format", Int64(state.stagedItems.count))))
            }
            DetailDisclosure(title: L10n.tr("common.more_options"), isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 10) {
                    if let tags = pending.analysis?.detectedFormatTags, !tags.isEmpty {
                        LabeledContent(L10n.tr("sheet.image_burn.image_format"), value: tags.joined(separator: " + "))
                    }
                    BurnSpeedField(state: state, drive: boundDrive)
                    Toggle(L10n.tr("sheet.burn.verify_toggle"), isOn: $state.verifyAfterBurn).disabled(state.testBurnOnly)
                    Toggle(L10n.tr("sheet.burn.eject_toggle"), isOn: $state.ejectAfterBurn).disabled(state.testBurnOnly)
                    if supportsTest {
                        Toggle(L10n.tr("sheet.burn.test_toggle"), isOn: $state.testBurnOnly)
                    }
                }
                .toggleStyle(.checkbox).padding(.top, 10)
            }
            HStack {
                Spacer()
                Button(L10n.tr("common.cancel")) { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
                Button(state.testBurnOnly ? L10n.tr("sheet.burn.action_test") : L10n.tr("sheet.burn.action_burn")) {
                    state.confirmAndExecuteImageBurn(pending, intendedTestBurn: state.testBurnOnly)
                }
                .buttonStyle(.borderedProminent).disabled(!canBurnNow)
            }
            .controlSize(.large)
        }
        .padding(24).frame(width: 504)
    }
}

// MARK: - File and disc deletion confirmations

struct DeleteFilesSheet: View {
    let state: AppState
    let target: ConfirmedBurnTarget
    let entries: [DiscFileEntry]

    var body: some View {
        let valid = state.confirmedDeletionDrive(target, entries: entries) != nil
        VStack(alignment: .leading, spacing: 14) {
            SheetHeading(title: L10n.fmt("sheet.delete.title_format", Int64(entries.count)),
                         subtitle: state.workspaceDrive?.media.bestDisplayVolumeName ?? state.workspaceDrive?.name ?? L10n.tr("common.disc"),
                         symbol: "trash.fill", tint: .red)
            if !entries.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(entries) { entry in
                            Label(entry.relativePath, systemImage: entry.isDirectory ? "folder" : "doc").textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(CGFloat(entries.count) * 24, 144))
            }
            if valid {
                Text(entries.contains(where: \.isDirectory)
                     ? L10n.tr("sheet.delete.message_with_dir")
                     : L10n.tr("sheet.delete.message_files"))
            } else {
                Text(L10n.tr("sheet.delete.invalid"))
            }
            HStack {
                Spacer()
                Button(L10n.tr("common.cancel"), role: .cancel) { state.dismissNonRunningModal() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("sheet.delete.confirm"), role: .destructive) { state.deleteMountedFiles(target, entries: entries) }
                    .buttonStyle(.borderedProminent).tint(.red)
                    .disabled(!valid)
            }
        }
        .padding(24)
        .frame(width: 464)
    }
}

struct EraseConfirmSheet: View {
    @Bindable var state: AppState
    let drive: DriveInfo

    private var discLabel: String {
        drive.media.bestDisplayVolumeName ?? drive.media.mediaType ?? L10n.tr("common.rewritable_disc")
    }

    private var targetStillPresent: Bool {
        state.isEraseTargetStillInserted(drive)
    }

    @State private var complete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: targetStillPresent ? L10n.fmt("sheet.erase.title_format", discLabel) : L10n.tr("sheet.erase.disc_changed"),
                         subtitle: "\(drive.name) · \(drive.media.mediaType ?? L10n.tr("common.rewritable_disc"))",
                         symbol: "trash.fill", tint: targetStillPresent ? .red : .orange)
            if targetStillPresent {
                DiscNotice(text: L10n.tr("sheet.erase.warning"), symbol: "exclamationmark.triangle.fill", tone: .red)
                Picker(L10n.tr("sheet.erase.method"), selection: $complete) {
                    Text(L10n.tr("sheet.erase.quick")).tag(false)
                    Text(L10n.tr("sheet.erase.complete")).tag(true)
                }
                .pickerStyle(.radioGroup)
            } else {
                Text(L10n.tr("sheet.erase.reselect")).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(L10n.tr("common.cancel")) { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
                Button(complete ? L10n.tr("sheet.erase.confirm_complete") : L10n.tr("sheet.erase.confirm_quick"), role: .destructive) {
                    state.executeErase(drive: drive, complete: complete)
                }
                .buttonStyle(.borderedProminent).tint(.red)
                .disabled(!targetStillPresent || state.isOperationRunning)
            }
            .controlSize(.large)
        }
        .padding(24).frame(width: 474)
    }
}

// MARK: - Offline help

struct UserGuideSheet: View {
    @Bindable var state: AppState
    @State var expanded: Topic? = nil
    @State private var copied = false

    enum Topic: CaseIterable {
        case firstDisc
        case existing
        case missing
        case waiting
        case unknown
        case space

        var title: String {
            switch self {
            case .firstDisc: L10n.tr("sheet.guide.first_disc.q")
            case .existing: L10n.tr("sheet.guide.existing.q")
            case .missing: L10n.tr("sheet.guide.missing.q")
            case .waiting: L10n.tr("sheet.guide.waiting.q")
            case .unknown: L10n.tr("sheet.guide.unknown.q")
            case .space: L10n.tr("sheet.guide.space.q")
            }
        }

        var answer: String {
            switch self {
            case .firstDisc: L10n.tr("sheet.guide.first_disc.a")
            case .existing: L10n.tr("sheet.guide.existing.a")
            case .missing: L10n.tr("sheet.guide.missing.a")
            case .waiting: L10n.tr("sheet.guide.waiting.a")
            case .unknown: L10n.tr("sheet.guide.unknown.a")
            case .space: L10n.tr("sheet.guide.space.a")
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: L10n.tr("sheet.guide.title"), subtitle: L10n.tr("sheet.guide.subtitle"), symbol: "questionmark.circle")
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Topic.allCases, id: \.self) { topic in
                        if topic != .firstDisc { Divider() }
                        DetailDisclosure(title: topic.title, isExpanded: Binding(
                            get: { expanded == topic },
                            set: { expanded = $0 ? topic : nil }
                        )) {
                            Text(topic.answer).lineSpacing(4).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 6)
                        }
                        .padding(.vertical, 9).padding(.horizontal, 14)
                    }
                }
                .discPanel(radius: 12)
            }
            .frame(height: 352)
            Text(L10n.tr("sheet.guide.diagnostics_note"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(copied ? L10n.tr("common.copied_diagnostics") : L10n.tr("common.copy_diagnostics")) { copied = state.copyDiagnosticsReport() }
                Spacer()
                Button(L10n.tr("common.close")) { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24).frame(width: 514)
        .onAppear {
            if expanded == nil {
                expanded = state.connectionUnstable || state.selectedReadFailure != nil ? .missing : .firstDisc
            }
        }
    }
}

// MARK: - On-Demand Technical Details Sheet (⌘I / •••)

struct TechnicalDetailsSheet: View {
    @Bindable var state: AppState
    @State private var showEvents = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.tr("sheet.tech.title"))
                    .font(.headline)
                Spacer()
                Button(L10n.tr("common.copy_diagnostics")) {
                    state.copyDiagnosticsReport()
                }
                .controlSize(.small)
                Button(L10n.tr("common.close")) {
                    state.dismissNonRunningModal()
                }
                .keyboardShortcut(.cancelAction)
                .controlSize(.small)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            Divider()

            Form {
                if !state.recentEvents.isEmpty {
                    DetailDisclosure(title: L10n.tr("sheet.tech.recent_events"), isExpanded: $showEvents) {
                        Text(state.recentEvents.reversed().joined(separator: "\n"))
                            .font(.caption.monospacedDigit())
                            .textSelection(.enabled)
                    }
                }
                if let drive = state.selectedDrive {
                    Section(L10n.tr("sheet.tech.section_drive")) {
                        LabeledContent(L10n.tr("sheet.tech.name"), value: drive.name)
                        if let firmware = drive.firmwareRevision, !firmware.isEmpty {
                            LabeledContent(L10n.tr("sheet.tech.firmware"), value: firmware)
                        }
                        if let interconnect = drive.interconnect, !interconnect.isEmpty {
                            LabeledContent(L10n.tr("sheet.tech.interconnect"), value: interconnect)
                        }
                        LabeledContent(L10n.tr("sheet.tech.write_cap"), value: drive.capabilities.canWrite ? L10n.tr("sheet.tech.can_write") : L10n.tr("sheet.tech.read_only"))
                        if !drive.capabilities.supportedMediaTags.isEmpty {
                            LabeledContent(L10n.tr("sheet.tech.supported_media"), value: drive.capabilities.supportedMediaTags.joined(separator: " / "))
                        }
                        if !drive.burnSpeedOptions.isEmpty {
                            LabeledContent(L10n.tr("sheet.tech.burn_speeds"), value: drive.burnSpeedOptions.map(\.label).joined(separator: ", "))
                        }
                    }

                    let media = drive.media
                    Section(L10n.tr("sheet.tech.section_disc")) {
                        LabeledContent(L10n.tr("sheet.tech.current_state"), value: state.effectiveDiscStatusLabel)
                        LabeledContent(L10n.tr("sheet.tech.media_type"), value: media.mediaType ?? L10n.tr("common.none"))
                        if media.state == .present {
                            LabeledContent(L10n.tr("sheet.tech.sessions_tracks"), value: "\(media.sessionCount) / \(media.trackCount)")
                            LabeledContent(L10n.tr("sheet.tech.used_available"), value: "\(ByteFormatting.string(from: media.usedBytes)) / \(ByteFormatting.string(from: media.availableWritableBytes))")
                            if let bsd = media.bsdName {
                                LabeledContent(L10n.tr("sheet.tech.device_node"), value: "/dev/\(bsd)")
                            }
                            if let path = media.volumePath {
                                LabeledContent(L10n.tr("sheet.tech.mount_path"), value: path)
                            }
                            if let ro = media.volumeIsReadOnly {
                                LabeledContent(L10n.tr("sheet.tech.mount_access"), value: ro ? L10n.tr("sheet.tech.mount_ro") : L10n.tr("sheet.tech.mount_rw"))
                            }
                            if let analysis = media.formatAnalysis, !analysis.detectedFormatTags.isEmpty {
                                LabeledContent(L10n.tr("sheet.tech.filesystem"), value: analysis.detectedFormatTags.joined(separator: " + "))
                            }
                            if let recovery = media.recoveryInfo {
                                LabeledContent(L10n.tr("sheet.tech.recovery_section")) {
                                    Text(L10n.fmt("sheet.tech.recovery_detail_format", Int64(recovery.baseline.recoveredSessionNumber), recovery.baseline.recoveredSessionStartLBA, Int64(recovery.recoveredEntryCount)))
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                                if let pin = recovery.baseline.content.pinnedVATLBA {
                                    LabeledContent(L10n.tr("sheet.tech.pinned_vat"), value: "\(pin)")
                                }
                                ForEach(Array(recovery.skippedSessions.enumerated()), id: \.offset) { _, skipped in
                                    let trackList = skipped.trackNumbers.map(String.init).joined(separator: ",")
                                    LabeledContent(L10n.fmt("sheet.tech.skipped_session_label_format", Int64(skipped.sessionNumber))) {
                                        Text(L10n.fmt("sheet.tech.skipped_tracks_detail_format", trackList, skipped.startLBA, skipped.endLBA, skipped.evidence.rawValue))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } else if media.latestSessionReadFailed {
                                LabeledContent(L10n.tr("sheet.tech.raw_session_read")) {
                                    Text(L10n.tr("sheet.tech.raw_session_failed"))
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                            } else if media.usesRawSessionReader {
                                LabeledContent(L10n.tr("sheet.tech.raw_session_read")) {
                                    Text(L10n.fmt("sheet.tech.raw_session_ok_format", media.latestSessionStartLBA, Int64(media.rawSessionEntryTotalCount ?? media.existingFiles.count)))
                                        .foregroundStyle(.secondary)
                                }
                                if media.finderMountedOlderSession {
                                    LabeledContent(L10n.tr("sheet.tech.finder_mount_state")) {
                                        Text(L10n.tr("sheet.tech.finder_mismatch"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Section(L10n.tr("sheet.tech.section_drive")) {
                        Text(L10n.tr("sheet.tech.no_drive"))
                            .foregroundStyle(.secondary)
                    }
                }

                Section(L10n.tr("sheet.tech.section_tools")) {
                    LabeledContent(L10n.tr("sheet.tech.xorriso_label")) {
                        if let path = state.snapshot.toolchain.xorrisoPath {
                            Text(path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else {
                            Text(L10n.tr("sheet.tech.not_installed"))
                                .foregroundStyle(.orange)
                        }
                    }
                    if !state.snapshot.usbDevices.isEmpty {
                        ForEach(state.snapshot.usbDevices) { usb in
                            LabeledContent(usb.name) {
                                Text("\(usb.modeLabel)\(usb.vendorProductID.map { " (\($0))" } ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !state.snapshot.warnings.isEmpty {
                        ForEach(state.snapshot.warnings, id: \.self) { warning in
                            Text(warning)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 520, height: 440)
    }
}

// MARK: - Fallback Xorriso Install Guide (Only shown if bundled helper & Homebrew are both missing)

struct XorrisoInstallSheet: View {
    @Bindable var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.tr("sheet.xorriso.title"))
                .font(.headline)

            Text(L10n.tr("sheet.xorriso.detail"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.tr("sheet.xorriso.step1"))
                Text(L10n.tr("sheet.xorriso.step2"))
            }
            .font(.callout)

            HStack {
                Text("brew install xorriso")
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                Spacer()
                Button(L10n.tr("sheet.xorriso.copy_cmd")) {
                    state.copyXorrisoInstallCommand()
                }
                .controlSize(.small)
            }
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))

            HStack {
                Spacer()
                Button(L10n.tr("sheet.xorriso.redetect")) {
                    Task {
                        await state.refreshHardware(bypassCache: true)
                        if state.snapshot.toolchain.hasXorriso {
                            state.dismissNonRunningModal()
                        }
                    }
                }
                Button(L10n.tr("common.done")) {
                    state.dismissNonRunningModal()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

// MARK: - Dual-RW Live UDF 2.01 Rewritable Format Sheet

struct FormatLiveUDFConfirmSheet: View {
    @Bindable var state: AppState
    let boundTarget: ConfirmedBurnTarget
    @State private var includeStagedFiles: Bool

    init(state: AppState, boundTarget: ConfirmedBurnTarget) {
        self.state = state
        self.boundTarget = boundTarget
        _includeStagedFiles = State(initialValue: boundTarget.isBlank && !state.effectiveStagedItems.isEmpty)
    }

    private var liveDrive: DriveInfo? {
        state.driveMatchingConfirmedTarget(boundTarget)
    }

    var body: some View {
        let actualLabel = StagingPlanner.sanitizeUDFVolumeName(state.volumeName)
        let blocking = state.formatLiveUDFBlockingReason(for: liveDrive, includeStagedFiles: includeStagedFiles)
        let blank = liveDrive?.media.isBlank == true
        let count = state.effectiveStagedItems.count
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: blank ? L10n.tr("sheet.format_udf.title_blank") : L10n.tr("sheet.format_udf.title_nonblank"),
                         subtitle: [liveDrive?.name, liveDrive?.media.mediaType, liveDrive?.media.bestDisplayVolumeName]
                            .compactMap { $0 }.joined(separator: " · "),
                         symbol: "opticaldisc", tint: blank ? .accentColor : .red)
            if liveDrive != nil {
                if !blank {
                    DiscNotice(text: L10n.tr("sheet.format_udf.warning"),
                               symbol: "exclamationmark.triangle.fill", tone: .red)
                }
                Text(liveDrive?.media.isCDRW == true
                     ? L10n.tr("sheet.format_udf.desc_cdrw")
                     : L10n.tr("sheet.format_udf.desc_default"))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(L10n.tr("workspace.disc_name"))
                    TextField(L10n.tr("workspace.disc_name"), text: $state.volumeName).textFieldStyle(.roundedBorder)
                }
                if actualLabel != state.volumeName {
                    Text(L10n.fmt("sheet.burn.sanitized_name_format", actualLabel)).font(.callout).foregroundStyle(.secondary)
                }
                if count > 0 || state.pendingStagingTasks > 0 {
                    Toggle(L10n.fmt("sheet.format_udf.include_staged_format", Int64(count)), isOn: $includeStagedFiles).toggleStyle(.checkbox)
                    if !includeStagedFiles {
                        Text(L10n.tr("sheet.format_udf.init_only_note")).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            if let blocking {
                DiscNotice(text: blocking, symbol: "exclamationmark.circle.fill", tone: .orange)
            }
            HStack {
                Spacer()
                Button(L10n.tr("common.cancel")) { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
                if blank {
                    Button(includeStagedFiles ? L10n.tr("sheet.format_udf.action_init_write") : L10n.tr("sheet.format_udf.action_init")) {
                        state.executeFormatRewritableAsLiveUDF(boundTarget: boundTarget, includeStagedFiles: includeStagedFiles)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(liveDrive == nil || blocking != nil || state.isOperationRunning)
                } else {
                    Button(includeStagedFiles ? L10n.tr("sheet.format_udf.action_wipe_write") : L10n.tr("sheet.format_udf.action_wipe"), role: .destructive) {
                        state.executeFormatRewritableAsLiveUDF(boundTarget: boundTarget, includeStagedFiles: includeStagedFiles)
                    }
                    .buttonStyle(.borderedProminent).tint(.red)
                    .disabled(liveDrive == nil || blocking != nil || state.isOperationRunning)
                }
            }
            .controlSize(.large)
        }
        .padding(24).frame(width: 492)
    }
}

// MARK: - Native macOS Settings Window (⌘,)

struct SettingsView: View {
    @Bindable var state: AppState

    var body: some View {
        Form {
            Toggle(L10n.tr("sheet.burn.verify_toggle"), isOn: $state.verifyAfterBurn)
            Toggle(L10n.tr("sheet.burn.eject_toggle"), isOn: $state.ejectAfterBurn)
            Toggle(L10n.tr("sheet.burn.ignore_metadata_toggle"), isOn: $state.ignoreMacOSMetadata)
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 165)
    }
}
