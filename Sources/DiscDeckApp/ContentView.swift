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
                DriveStatusView(state: state, title: "光驱连接中断",
                                detail: "请检查连接线和供电，保持光驱连接。",
                                badge: "cable.connector", waiting: "等待连接稳定后自动检测…")
            } else if !state.isOperationSheetPresented, let reason = state.selectedReadFailure {
                DriveStatusView(state: state, title: state.waitingForDriveRelease ? "光驱还在忙" : "暂时无法读取光驱",
                                detail: reason, badge: "exclamationmark", warning: true,
                                waiting: state.waitingForDriveRelease ? "等待光驱结束操作…" : nil,
                                action: state.waitingForDriveRelease ? nil : .retry)
            } else if !state.isOperationSheetPresented && state.readingSelectedDrive {
                DriveStatusView(state: state, title: state.drives.isEmpty ? "正在检测光驱" : "正在读取光盘",
                                detail: "请保持光驱连接。", waiting: "正在检查…")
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
                    Text("正在统计文件大小…")
                    Button("停止统计") { state.cancelStaging() }
                }
                .padding(.bottom, 12)
            } else if state.needsStagingMeasurement && (state.visibleFilePane == .stagedFiles || state.hasIncrementalPanes) {
                HStack(spacing: 10) {
                    Label("统计已停止，文件清单已保留。", systemImage: "pause.circle")
                    Button("重新统计") { state.retryStagingMeasurement() }.buttonStyle(.borderedProminent)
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
            Button("好", role: .cancel) {}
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
                    Label("返回光盘", systemImage: "chevron.left")
                }
                .help("返回光盘，保留已选文件")
            }
        } else if state.drives.count > 1 {
            ToolbarItem(placement: .navigation) {
                Picker("光驱", selection: Binding(get: { state.selectedDriveID }, set: { state.selectDrive(id: $0) })) {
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
                        Label("检查并弹出", systemImage: "eject").labelStyle(.titleAndIcon)
                    } else {
                        Label("弹出光盘", systemImage: "eject")
                    }
                }
                .help(state.checksBeforeEject ? "核对文件名和大小后弹出光盘 (⌘E)" : "弹出光盘 (⌘E)")
            }
            Menu {
                if !state.isISOBuilderMode {
                    Button("制作 ISO 镜像…") { state.enterISOBuilderMode() }
                    Button("刻录已有镜像…") { state.pickImageFileToBurn() }
                    if state.canReadCurrentDiscFiles {
                        Divider()
                        let readableOnly = state.effectiveRecoveryInfo != nil || state.workspaceDrive?.media.latestSessionReadFailed == true
                        Button(readableOnly ? "将可读文件存到 Mac…" : "将全部文件存到 Mac…") { state.exportAllDiscFiles() }
                        Button("备份光盘为 ISO…") { state.startBackupCurrentDiscToISO() }
                        if let media = state.workspaceDrive?.media, media.volumePath != nil,
                           !media.finderMountedOlderSession, !media.latestSessionReadFailed,
                           state.effectiveRecoveryInfo == nil {
                            Button("在访达中打开") { state.openMountedVolumeInFinder() }
                        }
                    }
                    if state.checksBeforeEject && state.canEjectCurrentDisc {
                        Button("跳过检查并弹出") { state.ejectSelectedDrive() }
                    }
                    Divider()
                    Button("重新检测光驱") { Task { await state.refreshHardware(bypassCache: true) } }
                        .disabled(!state.canRetryDetection)
                }
                Button("刻录与排障指南…") { state.openUserGuide() }
                Button("技术详情…") { state.openTechnicalDetails() }
                if state.canFormatSelectedRewritableAsLiveUDF || state.canEraseCurrentDisc {
                    Divider()
                    if state.canFormatSelectedRewritableAsLiveUDF {
                        Button(state.discState == .writableUDF ? "重新初始化为 U 盘模式…" : "初始化为 U 盘模式…") {
                            state.requestFormatRewritableAsLiveUDF()
                        }
                    }
                    if state.canEraseCurrentDisc {
                        Button("擦除光盘…", role: .destructive) { state.requestEraseCurrentDisc() }
                    }
                }
            } label: {
                Label("更多", systemImage: "ellipsis.circle")
            }
            .disabled(state.hasModalSheetOpen)
            .help("更多操作")
        }
    }

    @ViewBuilder
    private var driveWorkspace: some View {
        switch state.discState {
        case .noDrive:
            DriveStatusView(state: state, title: "先连接光驱", detail: "用数据线把光驱接到 Mac，再放入光盘。",
                            badge: "cable.connector", action: .retry, offersISO: true)
        case .unrecognizedUSBDrive:
            DriveStatusView(state: state, title: "还没认出光驱",
                            detail: "Mac 已找到 USB 设备。请检查光驱的数据线和供电，再重新检测。",
                            badge: "cable.connector", warning: true, action: .retry, offersISO: true)
        case .noDisc:
            DriveStatusView(state: state, title: "请放入光盘",
                            detail: "放入空白光盘可以开始刻录。放入有内容的光盘可以查看文件。",
                            badge: "plus", action: state.workspaceDrive?.capabilities.canOpenTray == true ? .tray : .retry,
                            offersISO: true)
        case .loading:
            DriveStatusView(state: state, title: state.loadingTimedOut ? "读取时间较长" : "正在读取光盘",
                            detail: state.loadingTimedOut ? "请检查光驱连接，或弹出光盘检查盘面。" : "请保持光驱连接。",
                            waiting: state.loadingTimedOut ? nil : "正在识别光盘…", action: state.loadingTimedOut ? .retry : nil)
        case .unreadable:
            DriveStatusView(state: state, title: "读不出这张光盘",
                            detail: "请弹出光盘，检查盘面是否有污渍或划痕。详细原因可在“更多”中查看。",
                            badge: "exclamationmark", warning: true, action: state.canEjectCurrentDisc ? .eject : .retry)
        case .readOnlyDrive:
            DriveStatusView(state: state, title: "此光驱只能读盘", detail: "要刻录文件，请换用支持刻录的光驱。",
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
    enum Action: String {
        case retry = "重新检测光驱"
        case tray = "打开光驱托盘"
        case eject = "弹出光盘"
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
                Text("已保留列表中的 \(state.stagedItems.count) 项").font(.callout.weight(.medium))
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
                    Text(state.isEjecting ? "正在操作光驱…" : state.isScanning ? "正在检测…" : action.rawValue)
                        .frame(minWidth: 110)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(action == .eject ? !state.canEjectCurrentDisc : !state.canRetryDetection)
                .padding(.top, 24)
            }
            if offersISO {
                Button("无需光盘，先制作 ISO 镜像…") { state.enterISOBuilderMode() }
                    .buttonStyle(.link).padding(.top, 16)
            } else if warning && !state.waitingForDriveRelease {
                Button("查看技术详情…") { state.openTechnicalDetails() }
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
            ? "可用 \(ByteFormatting.string(from: state.effectiveTargetCapacityBytes))"
            : "容量暂时未知"
    }
    private var subtitle: String {
        if incremental {
            return [media?.mediaType, live ? "U 盘模式" : nil, capacity, live ? "核对后才会保存更改" : "可继续刻录"]
                .compactMap { $0 }.joined(separator: " · ")
        }
        return "空白 \(media?.mediaType ?? "光盘") · \(capacity)"
    }

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(title: incremental ? media?.bestDisplayVolumeName ?? "继续添加文件" : "刻录文件",
                            detail: subtitle, badge: incremental ? "plus" : nil) {
                if !incremental {
                    HStack(spacing: 8) {
                        if state.canFormatSelectedRewritableAsLiveUDF {
                            Button("初始化为 U 盘模式…") { state.requestFormatRewritableAsLiveUDF() }
                                .help("将可擦写光盘初始化为 U 盘模式，像 U 盘一样直接增删文件")
                        }
                        if state.stagedItems.isEmpty {
                            Button("刻录 ISO 镜像…") { state.pickImageFileToBurn() }
                                .help("把已有的 ISO、DMG 或 CDR 镜像内容刻到光盘上")
                        }
                    }
                }
            }
            VStack(spacing: 12) {
                if state.discState == .appendable && !state.snapshot.toolchain.hasXorriso {
                    HStack {
                        DiscNotice(text: "保留旧文件并继续刻录需要安装刻录组件。", symbol: "exclamationmark.triangle.fill", tone: .orange)
                        Button("安装说明…") { state.openXorrisoGuide() }
                    }
                } else if incremental && media?.latestSessionReadFailed == true {
                    DiscNotice(text: "没有读全最近写入的文件。请从“更多”中重新检测光驱。", symbol: "exclamationmark.triangle.fill", tone: .orange)
                } else if incremental && media?.finderMountedOlderSession == true {
                    DiscNotice(text: "访达显示的是较早的版本。这里显示最近保存的内容。")
                } else if !incremental && !state.needsStagingMeasurement && state.autoSwitchedToFinalizeForLargeFile && state.blankSupportsMultiSession {
                    DiscNotice(text: "有文件超过 4 GB。已预选“一次刻完”，下一步可以更改。")
                }

                if incremental {
                    HStack {
                        let count = media?.rawSessionEntryTotalCount ?? media?.existingFiles.count ?? 0
                        Picker("查看文件", selection: $state.incrementalPane) {
                            Text(media?.latestSessionReadFailed == true ? "盘上已有" : "盘上已有 \(count)").tag(ActiveFilePane.discFiles)
                            Text("本次添加 \(state.stagedItems.count)").tag(ActiveFilePane.stagedFiles)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        Spacer()
                        if state.showingDiscFiles {
                            Button { state.pickFilesToStage() } label: { Label("添加新文件…", systemImage: "plus") }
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
                        Text("光盘名称").foregroundStyle(.secondary)
                        TextField("光盘名称", text: $state.volumeName)
                            .textFieldStyle(.roundedBorder).frame(maxWidth: 174)
                        Spacer()
                        Text("选中或右键文件可改名、移动或标记删除。删除不会腾出空间。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                if hasChanges || (live && state.burnBlockingReason != nil) {
                    reviewFooter
                } else if incremental && state.showingDiscFiles && !live {
                    Text("把文件拖到窗口即可添加。下一步可以核对清单。")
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
                        .accessibilityLabel("预计占用可用空间的比例")
                }
                if state.fitsOnlyWhenFinalized {
                    Label("按当前方式放不下。下一步可选“一次刻完”，也可以移除部分文件。", systemImage: "exclamationmark.circle")
                        .font(.callout)
                } else if let reason = state.burnBlockingReason, state.pendingStagingTasks == 0, !state.needsStagingMeasurement {
                    let text = summary.exceedsCapacity ? "\(reason)。请移除部分文件或换一张容量更大的光盘。" : reason
                    Label(text, systemImage: "exclamationmark.circle.fill")
                        .font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                } else if !state.needsStagingMeasurement && summary.targetCapacityBytes > 0 && summary.itemCount > 0 {
                    Text("预计剩余 \(ByteFormatting.string(from: summary.remainingBytes))，已预留刻录所需空间。")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            Button { state.requestBurnConfirmation() } label: {
                Text(incremental ? "核对更改…" : "下一步…").frame(minWidth: 88)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(!state.canOpenBurnConfirm)
            .help("核对本次写入的内容与刻录方式，确认后再开始")
        }
    }
}

private struct ISOBuilderView: View {
    @Bindable var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(title: "制作 ISO 镜像", detail: "把文件打包成一个 .iso 文件，保存在 Mac 上。不会写入光盘。", badge: "doc.fill") {
                if state.discState == .blankWritable {
                    Button("改为刻录到光盘") { state.exitISOBuilderMode() }
                }
            }
            VStack(spacing: 14) {
                StagingListView(state: state)
                if !state.stagedItems.isEmpty {
                    if let reason = state.burnBlockingReason, state.pendingStagingTasks == 0, !state.needsStagingMeasurement {
                        DiscNotice(text: reason, symbol: "exclamationmark.circle.fill", tone: .orange)
                    }
                    HStack(spacing: 12) {
                        Text("镜像名称").foregroundStyle(.secondary)
                        TextField("镜像名称", text: $state.imageVolumeName)
                            .textFieldStyle(.roundedBorder).frame(width: 178)
                        Text(state.isoCapacityHint).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("保存 ISO…") { state.startExportCrossPlatformISO() }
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
        if state.canEditMountedFiles { return "松开后核对写入位置" }
        if state.hasIncrementalPanes && state.showingDiscFiles && !state.discBrowsePathComponents.isEmpty {
            return "松开后添加到列表（写入光盘最外层）"
        }
        return "松开即可添加到列表"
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
                Text("把文件或文件夹拖到这里").font(.title3.weight(.semibold))
                Text(state.isISOBuilderMode ? "也可以在访达里拷贝文件，再按 ⌘V 粘贴。" : "先选文件，核对并确认后才会写入光盘。")
                    .font(.callout).foregroundStyle(.secondary)
                Button { state.pickFilesToStage() } label: { Text("选择文件…").frame(minWidth: 100) }
                    .controlSize(.large).buttonStyle(.borderedProminent)
                    .disabled(!state.canAddFiles).padding(.top, 7)
                    .help("选择文件或文件夹 (⌘O)，也可以按 ⌘V 粘贴")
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
                    Text(selected == 0 ? "文件清单 · \(total) 项" : "选中 \(selected) 项，共 \(total) 项")
                        .font(.headline).monospacedDigit()
                    Spacer()
                    if !state.selectedStagedIDs.isEmpty {
                        Button("移除所选") { state.removeSelectedStagedItems() }
                            .help("仅从列表移除，原文件不会被删除")
                    }
                    Button("清空列表…") { asksToClear = true }
                        .buttonStyle(.link).foregroundStyle(.secondary)
                        .confirmationDialog("清空这 \(state.stagedItems.count) 项？", isPresented: $asksToClear,
                                            titleVisibility: .visible) {
                            Button("清空列表", role: .destructive) { state.clearStagedItems() }
                            Button("取消", role: .cancel) {}
                        } message: {
                            Text("只清空本次添加的列表。Mac 和光盘上的原文件不会被删除。")
                        }
                    Button { state.pickFilesToStage() } label: { Label("添加文件…", systemImage: "plus") }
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
                    TableColumn("待刻录文件") { item in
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
                        Button("拷贝 \(selection.count > 1 ? "\(selection.count) 项 " : "")(⌘C)") {
                            state.selectedStagedIDs = selection
                            _ = state.copySelectedStagedItemsToClipboard()
                        }
                        Button("从列表移除") {
                            state.removeStagedItems(selection)
                        }
                        if selection.count == 1,
                           let id = selection.first,
                           let url = state.stagedItems.first(where: { $0.id == id })?.sourceURL {
                            Button("在访达中显示") {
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
        if isMissing { return "找不到原文件" }
        if isConflicting { return "与盘内已有文件重名" }
        if isOversized { return "有文件超过 4 GB" }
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
                    Text("Mac 隐藏文件，刻录时会跳过")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Text(needsMeasurement ? "大小待确认" : ByteFormatting.string(from: item.recursiveSizeBytes))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .opacity(isHovering ? 1 : 0.5)
            .accessibilityLabel("从列表移除\(item.name)")
            .help("从列表移除")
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
                            detail: "上次刻录中断 · 只能读取较早的版本", badge: "clock.arrow.circlepath") {
                Button("先备份文件到 Mac…") { state.exportAllDiscFiles() }
                    .disabled(!state.canReadCurrentDiscFiles || state.hasModalSheetOpen)
                    .buttonStyle(.borderedProminent)
            }
            VStack(spacing: 12) {
                DiscNotice(text: "修复会把较早的文件目录重新写到光盘上。上次没写完的文件无法通过修复找回。请先备份能读取的文件。",
                           symbol: "exclamationmark.triangle.fill", tone: .orange)
                HStack {
                    Picker("查看文件", selection: $state.incrementalPane) {
                        Text("可读取的文件").tag(ActiveFilePane.discFiles)
                        Text("本次添加 \(state.stagedItems.count)").tag(ActiveFilePane.stagedFiles)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    if state.showingDiscFiles {
                        Button { state.pickFilesToStage() } label: { Label("添加文件…", systemImage: "plus") }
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
                            Text("修复时\(changes)").fontWeight(.medium)
                        } else {
                            Text("可以只修复光盘，也可以先添加文件。")
                        }
                        if summary.targetCapacityBytes > 0 {
                            Text("可用 \(ByteFormatting.string(from: summary.targetCapacityBytes))")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("核对修复内容…") { state.requestReviveDamagedDisc() }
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
        if needSeal { return type + "上次刻录中断" }
        if recovery != nil { return type + "只能读取较早的版本" }
        if media?.canBrowseFiles != true { return type + "暂时无法读取文件" }
        if direct {
            let available = media?.mountedAvailableBytes.map { "可用约 \(ByteFormatting.string(from: $0)) · " } ?? ""
            return type + available + "U 盘模式 · 可直接读写，写入前会先确认位置"
        }
        if state.discState == .erasableClosed { return type + "只能读取 · 可备份、擦除或设为 U 盘模式" }
        if drive?.capabilities.canWrite == false && media?.isAppendable == true { return type + "当前光驱只能读盘" }
        return type + "只能读取 · 可以把文件保存到 Mac"
    }

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceHeader(title: media?.bestDisplayVolumeName ?? "光盘文件", detail: detail, badge: direct ? "pencil" : "lock.fill") {
                if media?.volumePath != nil && media?.canBrowseFiles == true &&
                    media?.finderMountedOlderSession != true && media?.latestSessionReadFailed != true && recovery == nil {
                    Button("在访达中打开") { state.openMountedVolumeInFinder() }
                        .disabled(state.isSelectedDriveDeepProbePending)
                }
            }
            VStack(spacing: 12) {
                if needSeal {
                    DiscNotice(text: "请先备份能读取的文件。结束上次刻录后才能重新检查这张盘，未写完的文件可能无法找回。",
                               symbol: "exclamationmark.triangle.fill", tone: .orange)
                } else if recovery != nil {
                    DiscNotice(text: "最近的更改可能不完整。请先把能读取的文件备份到 Mac。",
                               symbol: "exclamationmark.triangle.fill", tone: .orange)
                } else if media?.finderMountedOlderSession == true {
                    DiscNotice(text: "访达显示的是较早的版本。这里显示最近保存的内容。")
                }

                if media?.canBrowseFiles == true {
                    DiscFileBrowserList(state: state, compact: false).discPanel()
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                        Text(media?.latestSessionReadFailed == true ? "没能读全最近保存的内容" : "暂时看不到盘上的文件")
                            .font(.headline)
                        Text("请重新读取，或弹出光盘检查盘面。").foregroundStyle(.secondary)
                        Button("重新读取光盘") { Task { await state.refreshHardware(bypassCache: true) } }
                            .disabled(!state.canRetryDetection)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).discPanel()
                }
                if direct || media?.canBrowseFiles == true || needSeal {
                    HStack(spacing: 12) {
                        if direct {
                            Text(state.checksBeforeEject
                                 ? "改名或新建文件夹可在访达中操作；取盘请点工具栏“检查并弹出”。"
                                 : "可将文件拖到这里，写入当前文件夹；改名或新建文件夹可在访达中操作。")
                                .font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button { state.pickFilesToStage() } label: { Label("写入文件…", systemImage: "plus") }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                                .disabled(!state.canEditMountedFiles)
                        } else {
                            if needSeal {
                                Button("结束上次刻录…") { state.requestReviveDamagedDisc() }
                                    .disabled(!state.canOpenReviveConfirm)
                            } else if state.discState == .erasableClosed {
                                if state.canFormatSelectedRewritableAsLiveUDF {
                                    Button("初始化为 U 盘模式…") { state.requestFormatRewritableAsLiveUDF() }
                                        .controlSize(.large)
                                        .help("清空并初始化为 U 盘模式，像 U 盘一样直接添加或删除文件")
                                }
                                if state.canEraseCurrentDisc {
                                    Button("擦除光盘…") { state.requestEraseCurrentDisc() }
                                        .controlSize(.large)
                                        .help("清空整张可擦写光盘，恢复为空白光盘")
                                }
                            }
                            Spacer()
                            if media?.canBrowseFiles == true {
                                let selected = state.selectedDiscEntryIDs.count
                                let exportTitle = recovery == nil && media?.latestSessionReadFailed != true
                                    ? "将整张盘的文件存到 Mac…" : "将可读文件存到 Mac…"
                                Button(selected == 0 ? exportTitle : "将所选 \(selected) 项存到 Mac…") {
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
                    .accessibilityLabel("返回上一级").help("返回上一级 (⌘↑)")

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            Button("光盘") {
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
                    let rootLabel = state.discState == .appendable ? "盘上原文件（刻录时保留）" :
                        "光盘上的文件 · \(state.currentDiscEntriesTotalCount) 项"
                    Text(selectedCount > 0 ? "已选 \(selectedCount) 项" : rootLabel)
                        .font(.body.weight(.medium)).lineLimit(1)
                }

                Spacer()

                if selectedCount > 0 {
                    if state.workspaceDrive?.canDeleteMountedFiles == true {
                        Button(role: .destructive) {
                            state.requestMountedDeletion(selected)
                        } label: {
                            Label("删除…", systemImage: "trash")
                        }
                        .controlSize(.small)
                        .disabled(!state.canEditMountedFiles)
                        .help("从光盘删除所选项目 (⌘⌫)")
                    }
                    if state.canMarkUDFDeletes && !state.isOperationRunning {
                        if state.isLiveUDFVATWritable, selectedCount == 1, let item = selected.first,
                           let drive = state.selectedDrive {
                            Button("重命名…") { edit(item, on: drive, rename: true) }
                                .controlSize(.small)
                            Button("移动到…") { edit(item, on: drive, rename: false) }
                                .controlSize(.small)
                        }
                        let allMarked = selected.allSatisfy { state.pendingUDFDeletes.contains($0.relativePath) }
                        Button(allMarked ? "撤销删除" : "标记删除", role: allMarked ? nil : .destructive) {
                            for item in selected {
                                if allMarked {
                                    state.pendingUDFDeletes.remove(item.relativePath)
                                } else {
                                    state.pendingUDFDeletes.insert(item.relativePath)
                                }
                            }
                        }
                        .controlSize(.small)
                        .help(allMarked ? "取消待删除标记" : "标记为保存后从目录删除（不释放空间）")
                    }
                    Button {
                        state.copySelectedDiscEntriesToClipboard()
                    } label: {
                        Label("拷贝", systemImage: "doc.on.doc")
                    }
                    .controlSize(.small)
                    .disabled(state.isOperationRunning)
                    .help("按 ⌘C 拷贝，在目标文件夹按 ⌘V 粘贴")

                    if compact || state.canEditMountedFiles {
                        Button(state.canMarkUDFDeletes ? "导出…" : "将所选存到 Mac…") { state.exportSelectedDiscEntries() }
                            .controlSize(.small)
                            .disabled(!state.canReadCurrentDiscFiles || state.hasModalSheetOpen)
                    }
                } else if !entries.isEmpty {
                    Button("全选") {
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
                Text("共 \(state.currentDiscEntriesTotalCount) 项，仅显示前 \(entries.count) 项。全选只包括已显示的项目。")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 6)
                Divider()
            }
            if state.isLoadingDiscSubdirectory {
                VStack(spacing: 8) {
                    Spacer()
                    ProgressView()
                        .controlSize(.small)
                    Text("正在读取文件夹…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Text(state.workspaceDrive?.media.latestSessionReadFailed == true ? "暂时读不到文件列表" :
                            state.discBrowsePathComponents.isEmpty ? "光盘上还没有可显示的文件" : "此文件夹为空")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(entries, selection: $state.selectedDiscEntryIDs) {
                    TableColumn("光盘文件") { entry in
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
                                Text("待删除")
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
                        Button(resolved.count == 1 ? "拷贝「\(resolved[0].name)」(⌘C)" : "拷贝选中的 \(resolved.count) 项 (⌘C)") {
                            state.selectedDiscEntryIDs = selection
                            state.copySelectedDiscEntriesToClipboard(entries: resolved)
                        }
                        .disabled(state.isOperationRunning)

                        Button(resolved.count == 1 ? "导出到本地…" : "导出选中的 \(resolved.count) 项…") {
                            state.selectedDiscEntryIDs = selection
                            state.exportSelectedDiscEntries(entries: resolved)
                        }
                        .disabled(state.isOperationRunning)

                        if state.workspaceDrive?.canDeleteMountedFiles == true {
                            Divider()
                            Button("从光盘删除…", role: .destructive) {
                                state.requestMountedDeletion(resolved)
                            }
                            .disabled(!state.canEditMountedFiles)
                        }

                        if state.canMarkUDFDeletes && !state.isOperationRunning {
                            Divider()
                            if state.isLiveUDFVATWritable, resolved.count == 1, let item = resolved.first,
                               let drive = state.selectedDrive {
                                Button("重命名…") { edit(item, on: drive, rename: true) }
                                Button("移动到…") { edit(item, on: drive, rename: false) }
                                if state.pendingMoves[item.relativePath] != nil {
                                    Button("撤销重命名或移动") { state.pendingMoves[item.relativePath] = nil }
                                }
                            }
                            let allMarked = resolved.allSatisfy { state.pendingUDFDeletes.contains($0.relativePath) }
                            Button(allMarked ? "撤销删除标记" : (resolved.count == 1 ? "标记删除“\(resolved[0].name)”" : "标记删除所选的 \(resolved.count) 项"), role: allMarked ? nil : .destructive) {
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
                            Button(single.isDirectory ? "打开文件夹" : "打开文件") {
                                state.openExistingDiscFile(single)
                            }
                            .disabled(state.isOperationRunning)
                        }

                        Divider()
                        Button("全选 (⌘A)") {
                            state.selectAllDiscEntries()
                        }
                    } else {
                        Button("全选 (⌘A)") {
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
        .alert(renameOnly ? "重命名" : "移动到文件夹", isPresented: $editingMove) {
            TextField(renameOnly ? "新名称" : "照片/旅行.jpg", text: $moveDestination)
            Button("取消", role: .cancel) {}
            Button("确定") {
                guard let moveTarget, state.showingDiscFiles,
                      state.driveMatchingConfirmedTarget(moveTarget) != nil else { return }
                if renameOnly { state.queueRename(from: moveSource, to: moveDestination) }
                else { state.queueMove(from: moveSource, to: moveDestination) }
            }
            .disabled(moveDestination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                      (renameOnly && moveDestination.contains("/")))
        } message: {
            Text(renameOnly ? "输入新名称。保留所在文件夹，确认保存到光盘后生效。" :
                    "从光盘最外层开始，输入“文件夹/文件名”。只输入文件名会移动到最外层。确认保存后生效。")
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
