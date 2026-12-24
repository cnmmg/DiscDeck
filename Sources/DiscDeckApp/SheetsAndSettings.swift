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
        if state.selectedBlankModeUsesRewritableLiveUDF { return "自动核对目录 · 保留在光驱中" }
        if state.testBurnOnly { return "只模拟，不写入" }
        let checked = state.verifyAfterBurn ? "刻录后检查" : "不做可选检查"
        return state.ejectAfterBurn ? checked + " · 自动弹出" : checked
    }

    private var title: String {
        if state.testBurnOnly { return "核对模拟刻录" }
        return isLiveUDFSync ? "核对光盘更改" : "核对刻录内容"
    }

    private var actionName: String {
        if state.selectedBlankModeUsesRewritableLiveUDF { return "初始化并写入" }
        if state.testBurnOnly { return "开始模拟" }
        if state.finalizeAppendSession && (isAppend || isLiveUDFSync) { return "写入并封盘" }
        if isLiveUDFSync && !state.pendingUDFDeletes.isEmpty { return "保存并删除所选项目" }
        return isLiveUDFSync ? "保存到光盘" : (isAppend ? "继续刻录" : "开始刻录")
    }

    private var destination: String {
        guard let drive = liveMatchedDrive else { return "请重新核对光驱和光盘。" }
        let label = drive.media.mediaType ?? "光盘"
        let cap = drive.media.availableWritableBytes
        return "\(drive.name) · \(boundTarget.isBlank ? "空白 " : "")\(label)" + (cap > 0 ? " · 可用 \(ByteFormatting.string(from: cap))" : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: title, subtitle: destination)
            if !targetIsValid {
                DiscNotice(text: "光盘已取出、更换或暂时无法使用。请确认光驱中的光盘。", symbol: "exclamationmark.triangle.fill", tone: .orange)
                if state.liveDiscState == .blankWritable || (state.liveDiscState == .appendable && state.snapshot.toolchain.hasXorriso)
                    || state.isLiveUDFVATWritable {
                    Button("重新核对当前光盘") { state.reconfirmCurrentBurnTarget() }
                        .disabled(state.isSelectedDriveDeepProbePending)
                }
            } else {
                options
                let summary = state.stagingSummary
                if state.fitsOnlyWhenFinalized {
                    DiscNotice(text: "当前方式需要预留更多空间。选“一次刻完”可放下这些文件，但以后不能再添加。", tone: .orange)
                } else if let block = state.burnBlockingReason {
                    DiscNotice(text: block, symbol: "exclamationmark.circle.fill", tone: .red)
                } else {
                    HStack(spacing: 12) {
                        Text(state.changeSummary(summary, includeDeletes: isLiveUDFSync, includeMoves: isLiveUDFSync))
                            .fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if summary.targetCapacityBytes > 0 && summary.itemCount > 0 {
                            Text("预计剩余 \(ByteFormatting.string(from: summary.remainingBytes))")
                                .foregroundStyle(.secondary).fixedSize()
                        }
                    }
                    .font(.callout).monospacedDigit()
                }
            }
            HStack {
                Button("返回修改") { state.dismissNonRunningModal() }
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
                    Text("光盘名称").fontWeight(.medium)
                    if state.isVolumeNameLocked || isLiveUDFSync {
                        Text(state.sanitizedVolumeNamePreview).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    } else {
                        TextField("输入光盘名称", text: $state.volumeName)
                            .textFieldStyle(.roundedBorder).controlSize(.large)
                            .accessibilityLabel("光盘名称")
                    }
                }
                if state.sanitizedVolumeNamePreview != state.effectiveVolumeNameForDisplay && !state.isVolumeNameLocked && !isLiveUDFSync {
                    Text("实际写入的名称为“\(state.sanitizedVolumeNamePreview)”。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if isLiveUDFSync || isAppend {
                    if isLiveUDFSync && !state.pendingUDFDeletes.isEmpty {
                        DiscNotice(text: "保存后将从目录中删除 \(state.pendingUDFDeletes.count) 项，已占用的空间不会释放。",
                                   symbol: "trash.fill", tone: .orange)
                        DetailDisclosure(title: "查看待删除项目", isExpanded: $showDeletes) {
                            ForEach(state.pendingUDFDeletes.sorted(), id: \.self) { name in
                                Text(name).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                            }
                        }
                    }
                    if isLiveUDFSync && !state.pendingMoves.isEmpty {
                        DetailDisclosure(title: "查看改名和移动的项目", isExpanded: $showMoves) {
                            ForEach(state.pendingMoves.keys.sorted(), id: \.self) { name in
                                Text("\(name) → \(state.pendingMoves[name] ?? "")")
                                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                            }
                        }
                    }
                    Toggle("这次写完就封盘，以后不能再添加文件", isOn: $state.finalizeAppendSession)
                        .toggleStyle(.checkbox)
                } else if state.isBlankRandomWritable {
                    if liveMatchedDrive?.media.supportsRewritableLiveUDFFormat == true {
                        Text("这张可擦写光盘怎么用？").font(.headline)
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
                        DiscNotice(text: "这次将整盘刻录。以后要重新使用这张盘，需要先擦除。")
                    }
                } else if !state.blankSupportsMultiSession {
                    DiscNotice(text: "这张光盘只能一次刻完。刻录后不能再添加文件。")
                } else {
                    Text("这张光盘以后怎么用？").font(.headline)
                    let media = liveMatchedDrive?.media
                    VStack(spacing: 0) {
                        ForEach(BlankWriteMode.allCases, id: \.self) { mode in
                            if mode != .isoMultiSession { Divider().padding(.leading, 40) }
                            let unavailable = hasOversizedFile && mode == .isoMultiSession
                            ChoiceRow(title: mode.displayTitle(for: media),
                                      detail: unavailable ? "单个文件超过 4 GB，不能选这种方式。" : mode.displayExplanation(for: media),
                                      selected: state.blankWriteMode == mode) {
                                state.setBlankWriteMode(mode)
                            }.disabled(unavailable)
                        }
                    }
                    .discPanel(radius: 12)
                }
                DetailDisclosure(title: "更多选项", isExpanded: $advanced, summary: summaryOfOptions) {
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
                Text("初始化后会自动核对光盘目录并保持挂载，方便直接增删文件。")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("跳过 Mac 自动生成的隐藏文件", isOn: $state.ignoreMacOSMetadata)
                    .disabled(state.stagedItems.isEmpty)
            } else {
                if !isLiveUDFSync && !isAppend && state.effectiveBurnConfig.finalizeDisc {
                    Picker("光盘格式", selection: Binding(
                        get: { hasOversizedFile || state.finalizedUsesUDF },
                        set: { state.finalizedUsesUDF = $0 })) {
                        Text("通用格式（推荐）").tag(true)
                        Text("兼容老设备（单个文件不超过 4 GB）").tag(false)
                    }
                    .disabled(hasOversizedFile)
                    .help("通用格式包含 UDF 1.50、ISO 9660 和 Joliet。兼容老设备时只使用 ISO 9660 和 Joliet。")
                }
                BurnSpeedField(state: state, drive: drive, automaticOnly: isOpenPacket)
                Toggle("刻录后检查文件", isOn: $state.verifyAfterBurn).disabled(state.testBurnOnly)
                Toggle("刻录后自动弹出光盘", isOn: $state.ejectAfterBurn).disabled(state.testBurnOnly)
                Toggle("跳过 Mac 自动生成的隐藏文件", isOn: $state.ignoreMacOSMetadata)
                    .disabled(state.stagedItems.isEmpty)
                if supportsTest {
                    Toggle("只模拟刻录，不写入光盘", isOn: $state.testBurnOnly)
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
            LabeledContent("刻录速度", value: "光驱自动选择")
        } else {
            Picker("刻录速度", selection: Binding<Double?>(
                get: { state.validatedRequestedSpeedKBps },
                set: { state.requestedSpeedKBps = $0 }
            )) {
                Text("自动").tag(Double?.none)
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
            SheetHeading(title: "想怎样使用这个镜像？", subtitle: url.lastPathComponent, symbol: "opticaldisc")
            VStack(spacing: 0) {
                choice("刻录镜像里的内容", "用来制作安装盘或还原光盘。下一步会核对镜像和光盘。", asDisc: true)
                Divider()
                choice("把镜像当作一个文件", "加入当前列表，和其他文件一起备份。", asDisc: false)
            }
            .discPanel(radius: 12)
            if !state.stagedItems.isEmpty {
                DiscNotice(text: "单独刻录镜像内容时，不会一起写入列表中的 \(state.stagedItems.count) 项。")
            }
            HStack {
                Spacer()
                Button("取消") { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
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
        guard let preview else { return "核对写入内容" }
        return "将 \(preview.names.count) 项（\(ByteFormatting.string(from: preview.totalBytes))）写入光盘？"
    }

    var body: some View {
        let drive = state.confirmedImportDrive(request)
        let available = drive?.media.mountedAvailableBytes
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: title, subtitle: drive?.name ?? "光盘或目标位置已变化")
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("写入位置").font(.headline)
                    Spacer()
                    if let available {
                        Text("盘上可用约 \(ByteFormatting.string(from: available))").foregroundStyle(.secondary)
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
                        Text("同名的新文件已自动改名，盘上的原文件会保留。").font(.callout)
                    }
                    if preview.skipped > 0 {
                        Text("已跳过 \(preview.skipped) 项隐藏文件或链接。").font(.callout)
                    }
                } else if failure == nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在检查 \(request.urls.count) 项，统计文件大小…")
                    }
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).discPanel(radius: 12)

            if drive == nil {
                DiscNotice(text: "请取消，重新选择光盘和文件夹。", symbol: "exclamationmark.triangle.fill", tone: .orange)
            } else if let failure {
                DiscNotice(text: failure, symbol: "exclamationmark.circle.fill", tone: .red)
            } else if let preview, let available, preview.totalBytes > available {
                DiscNotice(text: "按上次检测的容量，预计还差 \(ByteFormatting.string(from: preview.totalBytes - available))。请减少文件或重新检测光盘。",
                           symbol: "exclamationmark.triangle.fill", tone: .orange)
            } else {
                DiscNotice(text: "当前光盘为 U 盘模式（可直接读写）。确认后立即写入，无需再点刻录。")
            }
            HStack {
                Spacer()
                Button("取消") { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
                Button("写入光盘") {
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
            return "用较早的文件列表修复光盘，这次不封盘。"
        case .sealDamagedTrackOnly:
            return "结束上次未完成的刻录，再检查光盘。"
        case .readOnlyOnly:
            return "只能读取文件，暂时无法修复。"
        }
    }

    var body: some View {
        let drive = liveMatchedDrive
        let changes = state.changeSummary(state.stagingSummary, includeDeletes: isUDFRevival, includeMoves: false)
        let label = recovery.recoveredVolumeName ?? drive?.media.bestDisplayVolumeName ?? "未命名光盘"
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: isSealOnly ? "结束上次中断的刻录？" : "用较早的目录修复光盘？",
                         subtitle: [drive?.name, drive?.media.mediaType, label].compactMap { $0 }.joined(separator: " · "),
                         symbol: "clock.arrow.circlepath", tint: .orange)
            if !targetIsValid {
                DiscNotice(text: "光盘状态已变化，请重新核对光盘。", symbol: "exclamationmark.triangle.fill", tone: .orange)
                if canReconfirmCurrent {
                    Button("重新核对当前光盘") { state.reconfirmCurrentReviveTarget() }
                        .disabled(state.isSelectedDriveDeepProbePending)
                }
            } else {
                BoundedSheetContent(limit: 354) {
                    VStack(alignment: .leading, spacing: 14) {
                        DiscNotice(text: "请先备份能打开的文件。此操作会改写光盘，不能找回上次未写完的文件。",
                                   symbol: "exclamationmark.triangle.fill", tone: .orange)
                        Text(actionDescription).font(.headline)
                        if isSealOnly {
                            Text("这次不会添加新文件。列表中的文件会保留在 DiscDeck 里。")
                        } else {
                            Text("可读取的版本含 \(recovery.recoveredEntryCount) 项，保留原光盘名称。")
                            Text(changes.isEmpty ? "本次没有要添加或删除的文件。" : changes)
                            if isUDFRevival && !state.pendingUDFDeletes.isEmpty {
                                DetailDisclosure(title: "查看待删除项目（不会腾出空间）", isExpanded: $showDeletes) {
                                    ForEach(state.pendingUDFDeletes.sorted(), id: \.self) { name in
                                        Text(name).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                                    }
                                }
                            }
                            DetailDisclosure(title: "更多选项", isExpanded: $showAdvanced) {
                                VStack(alignment: .leading, spacing: 10) {
                                    BurnSpeedField(state: state, drive: drive, automaticOnly: usesSCSI)
                                    if !usesSCSI {
                                        Toggle("刻录后检查文件", isOn: $state.verifyAfterBurn)
                                        Toggle("刻录后自动弹出光盘", isOn: $state.ejectAfterBurn)
                                    }
                                    if !state.stagedItems.isEmpty {
                                        Toggle("跳过 Mac 自动生成的隐藏文件", isOn: $state.ignoreMacOSMetadata)
                                    }
                                }.toggleStyle(.checkbox).padding(.top, 8)
                            }
                        }
                        DetailDisclosure(title: "查看技术详情", isExpanded: $showDetails) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(recovery.failureSummary)
                                Text("读取第 \(recovery.baseline.recoveredSessionNumber) 区段")
                                if let pin = recovery.baseline.content.pinnedVATLBA { Text("VAT LBA \(pin)") }
                                ForEach(Array(recovery.skippedSessions.enumerated()), id: \.offset) { _, skipped in
                                    Text("跳过第 \(skipped.sessionNumber) 区段（LBA \(skipped.startLBA)…\(skipped.endLBA)）· \(skipped.detail)")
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
                Button("取消") { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
                Button(isSealOnly ? "结束上次刻录" : "修复光盘") { state.executeReviveDamagedDisc(boundTarget: boundTarget) }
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
                Text("光盘上已有 \(conflicts.paths.count) 个同名文件").font(.headline)
                Text("保留两份会给新文件改名。替换后，原文件将不再显示。")
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(conflicts.paths, id: \.self) { path in
                            Text(path).textSelection(.enabled)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 112)
                HStack {
                    Button("替换", role: .destructive) { state.resolveNameConflicts(.replace(conflicts)) }
                    Spacer()
                    Button("取消") { state.resolveNameConflicts(nil) }.keyboardShortcut(.cancelAction)
                    Button("保留两份") { state.resolveNameConflicts(.keepBoth) }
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
        let update = state.activeOperation ?? OperationUpdate(phase: "准备中", message: "请稍候…")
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
                    Text("已保留列表中的 \(state.stagedItems.count) 项。")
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
                        Text(disconnected ? "光驱连接中断" : state.cancellationPending ? "正在停止操作" :
                             state.operationDelayed ? "仍在等待响应" : update.phase)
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
                DetailDisclosure(title: "查看技术详情", isExpanded: $showTechnicalDetail) {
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
                        Button(copied ? "已拷贝诊断信息" : "拷贝诊断信息") {
                            copied = state.copyDiagnosticsReport()
                        }
                        .help("拷贝到本机剪贴板。包含设备型号、光盘名称和路径，分享前请检查。")
                    }
                    Spacer()
                    if let url = update.outputURL {
                        Button("在访达中显示") { state.revealInFinder(url) }
                    }
                    Button(result.dismissTitle) { state.dismissOperationSheet() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            } else if !state.cancellationPending && update.canCancel && update.check != .verifyFiles {
                HStack {
                    Spacer()
                    Button(update.check == .readBackDisc ? "停止检查" : "停止") {
                        state.requestCancelActiveOperation()
                    }
                }
            }
        }
        .padding(24).frame(width: 484)
        .interactiveDismissDisabled(!update.isFinished)
        .confirmationDialog("要停止刻录吗？", isPresented: $state.showCancelBurnConfirm, titleVisibility: .visible) {
            Button("停止刻录", role: .destructive) { state.confirmCancelActiveOperation() }
            Button("继续刻录", role: .cancel) {}
        } message: {
            Text("如果已经开始写入，停止刻录可能会让光盘无法再使用。")
        }
    }

    private func runningMessage(_ update: OperationUpdate, disconnected: Bool) -> String {
        if disconnected {
            return "正在确认这次操作的结果。请检查连接和供电，保留原文件，先不要重复操作。"
        }
        if state.cancellationPending {
            return state.activeOperationKind == .buildISO ? "正在等待文件操作停止。" : "请保持光驱连接，等系统确认操作已停止。"
        }
        if state.operationDelayed {
            return state.isHardwareOperationInProgress
                ? "光驱还没有更新进度。请保持供电，等待系统返回结果。"
                : "文件读取时间较长，请检查来源和目标设备是否仍然可用。"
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
            return "模拟刻录不会写入光盘。"
        }
        if let analysis = pending.analysis, !analysis.windowsReadable {
            return "刻录完成后会封盘，不能再添加文件。这个镜像可能只能在 Mac 上打开。"
        }
        return "刻录完成后会封盘，不能再添加文件。"
    }

    var body: some View {
        let supportsTest = pending.boundTarget?.supportsTestWrite == true && boundDrive?.supportsHardwareTestWriteForCurrentMedia == true
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: state.testBurnOnly ? "模拟刻录镜像" : "刻录镜像里的内容",
                         subtitle: pending.url.lastPathComponent)
            VStack(alignment: .leading, spacing: 10) {
                if pending.ready {
                    LabeledContent("镜像文件", value: ByteFormatting.string(from: pending.fileSizeBytes))
                    if let required = pending.requiredDiscBytes, required != pending.fileSizeBytes {
                        LabeledContent("展开后需要", value: ByteFormatting.string(from: required))
                    }
                } else {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("正在检查镜像…")
                    }
                }
                Divider()
                if let drive = boundDrive, isBlankReady {
                    LabeledContent("目标光驱", value: drive.name)
                    LabeledContent("空白光盘", value: (drive.media.mediaType ?? "光盘")
                                   + (availableBytes > 0 ? " · 可用 \(ByteFormatting.string(from: availableBytes))" : ""))
                } else if !targetInvalidated, let current = state.selectedDrive, state.canEraseDiscIgnoringModal(current) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("当前是已有内容的 \(current.media.mediaType ?? "可擦写光盘")。先擦除为空白盘，就能刻录这个镜像。")
                            .fixedSize(horizontal: false, vertical: true)
                        Button("去擦除这张光盘…") {
                            state.switchImageBurnConfirmToErase(from: pending)
                        }
                    }
                } else {
                    Text(targetInvalidated ? "光盘已取出或更换，请重新核对。" :
                            state.selectedDrive == nil ? "请连接光驱并放入空白光盘。" : "请放入可刻录的空白光盘。")
                    if state.liveDiscState == .blankWritable && !state.isSelectedDriveDeepProbePending {
                        Button("核对当前光盘") { state.reconfirmCurrentImageBurnTarget(pending) }
                    }
                }
            }
            .monospacedDigit().padding(14).discPanel(radius: 12)

            if exceedsDisc {
                DiscNotice(text: "镜像展开后超出光盘容量，请换一张容量更大的光盘。",
                           symbol: "exclamationmark.circle.fill", tone: .red)
            } else {
                DiscNotice(text: footerNote + (state.stagedItems.isEmpty || state.testBurnOnly ? "" :
                                               "列表里的 \(state.stagedItems.count) 项不会一起写入。"))
            }
            DetailDisclosure(title: "更多选项", isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 10) {
                    if let tags = pending.analysis?.detectedFormatTags, !tags.isEmpty {
                        LabeledContent("镜像格式", value: tags.joined(separator: " + "))
                    }
                    BurnSpeedField(state: state, drive: boundDrive)
                    Toggle("刻录后检查文件", isOn: $state.verifyAfterBurn).disabled(state.testBurnOnly)
                    Toggle("刻录后自动弹出光盘", isOn: $state.ejectAfterBurn).disabled(state.testBurnOnly)
                    if supportsTest {
                        Toggle("只模拟刻录，不写入光盘", isOn: $state.testBurnOnly)
                    }
                }
                .toggleStyle(.checkbox).padding(.top, 10)
            }
            HStack {
                Spacer()
                Button("取消") { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
                Button(state.testBurnOnly ? "开始模拟" : "开始刻录") {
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
            SheetHeading(title: "从光盘删除 \(entries.count) 项？",
                         subtitle: state.workspaceDrive?.media.bestDisplayVolumeName ?? state.workspaceDrive?.name ?? "光盘",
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
                     ? "文件夹里的内容也会被删除。此操作无法撤销。"
                     : "文件会直接从光盘删除，无法从废纸篓恢复。")
            } else {
                Text("无法确认所选项目。请取消并刷新光盘。")
            }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { state.dismissNonRunningModal() }
                    .keyboardShortcut(.cancelAction)
                Button("从光盘删除", role: .destructive) { state.deleteMountedFiles(target, entries: entries) }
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
        drive.media.bestDisplayVolumeName ?? drive.media.mediaType ?? "可擦写光盘"
    }

    private var targetStillPresent: Bool {
        state.isEraseTargetStillInserted(drive)
    }

    @State private var complete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: targetStillPresent ? "擦除“\(discLabel)”？" : "光盘已更换",
                         subtitle: "\(drive.name) · \(drive.media.mediaType ?? "可擦写光盘")",
                         symbol: "trash.fill", tint: targetStillPresent ? .red : .orange)
            if targetStillPresent {
                DiscNotice(text: "整张光盘上的文件都会被清空，无法撤销。请先备份需要的文件。", symbol: "exclamationmark.triangle.fill", tone: .red)
                Picker("擦除方式", selection: $complete) {
                    Text("快速擦除").tag(false)
                    Text("完全擦除（用时较长）").tag(true)
                }
                .pickerStyle(.radioGroup)
            } else {
                Text("请取消并重新选择要擦除的光盘。").foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("取消") { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
                Button(complete ? "完全擦除光盘" : "快速擦除光盘", role: .destructive) {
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

    enum Topic: String, CaseIterable {
        case firstDisc = "第一次刻录，应该怎么选？"
        case existing = "添加文件会马上写入吗？"
        case missing = "找不到光驱，或连接突然中断"
        case waiting = "进度长时间不动，能直接拔线吗？"
        case unknown = "结果未确认，或程序意外退出"
        case space = "还有空间，为什么放不下？"

        var answer: String {
            switch self {
            case .firstDisc:
                "放入空白盘选文件点“下一步”：以后加文件选“以后继续添加”；需整理或改名选“U 盘模式（可改名和整理）”；归档选“一次刻完”。可擦写盘可直接点“初始化为 U 盘模式…”。"
            case .existing:
                "在“本次添加”里只是在列清单，核对后才会写入。已设为 U 盘模式且可直接读写的可擦写光盘会先显示目标文件夹，点“写入光盘”就会立即写入。同名的新文件会自动改名。取盘时若有“检查并弹出”，请优先使用。"
            case .missing:
                "先检查光驱供电和数据线。连接中断后，程序会等连接稳定再自动检测。列表里的本地文件会保留，盘上的改名或删除需要重新核对。确认没有正在写入或擦除的任务后，可尝试将光驱直接接到 Mac，再按 ⌘R。"
            case .waiting:
                "请保持连接和供电。整理目录、检查文件或擦除时，光驱可能一段时间不报告进度。只有看到“停止”时才能请求停止。刻录途中停止可能使光盘无法继续使用。先等光驱确认操作结束。"
            case .unknown:
                "保留原文件，先别重复刻录、擦除或初始化。保持光驱连接，等操作结束后重新读盘。若程序已退出，可重新打开 DiscDeck。先备份能读出的文件，再逐个打开重要文件检查内容。若 Mac 也发生重启，请暂停使用这套设备，保留故障时间和系统报告。"
            case .space:
                "写入还要为光盘目录和后续追加预留空间。可以从列表移除部分文件，或换更大的光盘。只有确定以后不用再加文件时，才考虑“一次刻完”。在一次写入的光盘上删除目录项也不会腾出空间。"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: "刻录与排障指南", subtitle: "选择遇到的情况，查看处理方法。", symbol: "questionmark.circle")
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Topic.allCases, id: \.self) { topic in
                        if topic != .firstDisc { Divider() }
                        DetailDisclosure(title: topic.rawValue, isExpanded: Binding(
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
            Text("诊断信息会拷贝到本机剪贴板，包含光驱型号、光盘名称和挂载路径。分享前请检查。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(copied ? "已拷贝诊断信息" : "拷贝诊断信息") { copied = state.copyDiagnosticsReport() }
                Spacer()
                Button("关闭") { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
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
                Text("光盘与光驱技术详情")
                    .font(.headline)
                Spacer()
                Button("拷贝诊断信息") {
                    state.copyDiagnosticsReport()
                }
                .controlSize(.small)
                Button("关闭") {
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
                    DetailDisclosure(title: "最近的操作与异常（UTC）", isExpanded: $showEvents) {
                        Text(state.recentEvents.reversed().joined(separator: "\n"))
                            .font(.caption.monospacedDigit())
                            .textSelection(.enabled)
                    }
                }
                if let drive = state.selectedDrive {
                    Section("光驱") {
                        LabeledContent("名称", value: drive.name)
                        if let firmware = drive.firmwareRevision, !firmware.isEmpty {
                            LabeledContent("固件版本", value: firmware)
                        }
                        if let interconnect = drive.interconnect, !interconnect.isEmpty {
                            LabeledContent("连接方式", value: interconnect)
                        }
                        LabeledContent("刻录能力", value: drive.capabilities.canWrite ? "支持刻录" : "仅支持读取")
                        if !drive.capabilities.supportedMediaTags.isEmpty {
                            LabeledContent("支持盘片", value: drive.capabilities.supportedMediaTags.joined(separator: " / "))
                        }
                        if !drive.burnSpeedOptions.isEmpty {
                            LabeledContent("当前盘倍速", value: drive.burnSpeedOptions.map(\.label).joined(separator: "、"))
                        }
                    }

                    let media = drive.media
                    Section("当前光盘") {
                        LabeledContent("当前状态", value: state.effectiveDiscStatusLabel)
                        LabeledContent("介质类型", value: media.mediaType ?? "无")
                        if media.state == .present {
                            LabeledContent("区段 / 轨道", value: "\(media.sessionCount) / \(media.trackCount)")
                            LabeledContent("已用 / 可用", value: "\(ByteFormatting.string(from: media.usedBytes)) / \(ByteFormatting.string(from: media.availableWritableBytes))")
                            if let bsd = media.bsdName {
                                LabeledContent("设备节点", value: "/dev/\(bsd)")
                            }
                            if let path = media.volumePath {
                                LabeledContent("挂载路径", value: path)
                            }
                            if let ro = media.volumeIsReadOnly {
                                LabeledContent("挂载权限", value: ro ? "只读" : "可读写")
                            }
                            if let analysis = media.formatAnalysis, !analysis.detectedFormatTags.isEmpty {
                                LabeledContent("文件系统", value: analysis.detectedFormatTags.joined(separator: " + "))
                            }
                            if let recovery = media.recoveryInfo {
                                LabeledContent("历史区段恢复") {
                                    Text("第 \(recovery.baseline.recoveredSessionNumber) 区段（LBA \(recovery.baseline.recoveredSessionStartLBA)，共 \(recovery.recoveredEntryCount) 项）")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                                if let pin = recovery.baseline.content.pinnedVATLBA {
                                    LabeledContent("锁定 VAT LBA", value: "\(pin)")
                                }
                                ForEach(Array(recovery.skippedSessions.enumerated()), id: \.offset) { _, skipped in
                                    let trackList = skipped.trackNumbers.map(String.init).joined(separator: ",")
                                    LabeledContent("跳过受损区段 \(skipped.sessionNumber)") {
                                        Text("轨 \(trackList) · LBA \(skipped.startLBA)…\(skipped.endLBA) [\(skipped.evidence.rawValue)]")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } else if media.latestSessionReadFailed {
                                LabeledContent("最新区段直读") {
                                    Text("读取失败（未找到可恢复的历史区段，请刷新重试）")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                            } else if media.usesRawSessionReader {
                                LabeledContent("最新区段直读") {
                                    Text("LBA \(media.latestSessionStartLBA)（共 \(media.rawSessionEntryTotalCount ?? media.existingFiles.count) 项）")
                                        .foregroundStyle(.secondary)
                                }
                                if media.finderMountedOlderSession {
                                    LabeledContent("访达挂载状态") {
                                        Text("访达和 DiscDeck 显示的文件列表不一致")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Section("光驱") {
                        Text("当前未检测到光驱。")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("组件与诊断") {
                    LabeledContent("刻录组件") {
                        if let path = state.snapshot.toolchain.xorrisoPath {
                            Text(path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else {
                            Text("未安装")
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
            Text("安装刻录组件")
                .font(.headline)

            Text("DiscDeck 需要 xorriso 来保留盘内文件，并添加新文件。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text("1. 打开 Mac 上的「终端」应用")
                Text("2. 粘贴命令，按回车键运行。安装完成后，回到这里点“重新检测”。")
            }
            .font(.callout)

            HStack {
                Text("brew install xorriso")
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                Spacer()
                Button("拷贝命令") {
                    state.copyXorrisoInstallCommand()
                }
                .controlSize(.small)
            }
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))

            HStack {
                Spacer()
                Button("重新检测") {
                    Task {
                        await state.refreshHardware(bypassCache: true)
                        if state.snapshot.toolchain.hasXorriso {
                            state.dismissNonRunningModal()
                        }
                    }
                }
                Button("完成") {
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
            SheetHeading(title: blank ? "初始化为 U 盘模式？" : "清空并初始化为 U 盘模式？",
                         subtitle: [liveDrive?.name, liveDrive?.media.mediaType, liveDrive?.media.bestDisplayVolumeName]
                            .compactMap { $0 }.joined(separator: " · "),
                         symbol: "opticaldisc", tint: blank ? .accentColor : .red)
            if liveDrive != nil {
                if !blank {
                    DiscNotice(text: "初始化会清空整张光盘。请先备份需要的文件，此操作无法撤销。",
                               symbol: "exclamationmark.triangle.fill", tone: .red)
                }
                Text(liveDrive?.media.isCDRW == true
                     ? "空白 CD-RW 初始化为 U 盘模式可能需要几十分钟。能否直接增删文件取决于光驱和系统支持。"
                     : "初始化后，可像 U 盘一样直接添加或删除文件（改名和新建文件夹可在访达中操作）。")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("光盘名称")
                    TextField("光盘名称", text: $state.volumeName).textFieldStyle(.roundedBorder)
                }
                if actualLabel != state.volumeName {
                    Text("实际写入的名称为“\(actualLabel)”。").font(.callout).foregroundStyle(.secondary)
                }
                if count > 0 || state.pendingStagingTasks > 0 {
                    Toggle("同时写入列表中的 \(count) 项", isOn: $includeStagedFiles).toggleStyle(.checkbox)
                    if !includeStagedFiles {
                        Text("本次只初始化光盘，列表中的文件不会写入。").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            if let blocking {
                DiscNotice(text: blocking, symbol: "exclamationmark.circle.fill", tone: .orange)
            }
            HStack {
                Spacer()
                Button("取消") { state.dismissNonRunningModal() }.keyboardShortcut(.cancelAction)
                if blank {
                    Button(includeStagedFiles ? "初始化并写入" : "初始化为 U 盘模式") {
                        state.executeFormatRewritableAsLiveUDF(boundTarget: boundTarget, includeStagedFiles: includeStagedFiles)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(liveDrive == nil || blocking != nil || state.isOperationRunning)
                } else {
                    Button(includeStagedFiles ? "清空并写入" : "清空并初始化", role: .destructive) {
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
            Toggle("刻录后检查文件", isOn: $state.verifyAfterBurn)
            Toggle("刻录后自动弹出光盘", isOn: $state.ejectAfterBurn)
            Toggle("跳过 Mac 自动生成的隐藏文件", isOn: $state.ignoreMacOSMetadata)
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 165)
    }
}
