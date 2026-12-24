import AppKit
import DiscDeckCore
import SwiftUI

private struct CLIUsageError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { self.errorDescription = message }
}

@main
enum DiscDeckEntry {
    @MainActor
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        do {
            if try runCLI(args) {
                return
            }
        } catch let usage as CLIUsageError {
            fputs("DiscDeck error: \(usage.errorDescription ?? L10n.tr("cli.error_default"))\n", stderr)
            Darwin.exit(1)
        } catch {
            let info = BurnEngineError.presentable(from: error)
            if let detail = info.technicalDetail, !detail.isEmpty, detail != info.message {
                fputs("DiscDeck error: \(detail)\n", stderr)
            } else {
                fputs("DiscDeck error: \(info.message)\n", stderr)
            }
            Darwin.exit(1)
        }
        DiscDeckMainApp.main()
    }

    @MainActor
    private static func runCLI(_ args: [String]) throws -> Bool {
        if args.first == OpticalReadWorker.flag {
            let reply = try OpticalReadWorker.respond(to: Array(args.dropFirst()))
            try FileHandle.standardOutput.write(contentsOf: reply)
            return true
        }
        guard let action = args.first, action.hasPrefix("--") else { return false }
        let mutations = try validateOptions(args, action: action)
        if action == "--scan" {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(HardwareScanner.scan())
            print(String(decoding: data, as: UTF8.self))
            return true
        }
        if action == "--inspect-iso" {
            let url = try parsePositionalPathArg(args, at: 1, usage: L10n.tr("cli.usage.inspect_iso"))
            let analysis = OpticalFormatInspector.inspect(url: url)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(analysis)
            print(String(decoding: data, as: UTF8.self))
            return true
        }
        if action == "--scsi-probe" {
            let reports = SCSIMMCSession.probeAllDrives()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(reports)
            print(String(decoding: data, as: UTF8.self))
            return true
        }
        if action == "--udf-inspect" {
            let url = try parsePositionalPathArg(args, at: 1, usage: L10n.tr("cli.usage.udf_inspect"))
            let sess = try parseValidatedLBAArg(args, flag: "--session") ?? 0
            let lra = try parseValidatedLBAArg(args, flag: "--lra")
            let listing = try UDFSessionReader.listEntries(url: url, sessionStartLBA: sess, lastRecordedLBA: lra)
            let history = (try? UDFSessionReader.inspectVATHistory(url: url, sessionStartLBA: sess, lastRecordedLBA: lra)) ?? []
            struct UDFInspectOutput: Encodable {
                let volume: UDFVolumeInfo
                let vatHistory: [UDFVATSnapshotSummary]
                let rootEntries: [UDFDiscEntry]
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(UDFInspectOutput(volume: listing.info, vatHistory: history, rootEntries: listing.entries))
            print(String(decoding: data, as: UTF8.self))
            return true
        }
        if action == "--udf-init" {
            let outURL = try parsePositionalPathArg(args, at: 1, usage: L10n.tr("cli.usage.udf_init"))
            let name = try parseOptionalStringArg(args, flag: "--name") ?? "DISCDECK_UDF"
            let requested = try parseValidatedLBAArg(args, flag: "--blocks") ?? 4096
            guard let blocks = UInt32(exactly: requested), blocks > 0 else {
                throw CLIUsageError(L10n.tr("cli.error.invalid_blocks"))
            }
            let overwrite = args.contains("--overwrite")
            let sparable = args.contains("--sparable")
            let res: UDFBuildResult
            if overwrite {
                res = try UDFLiveSessionBuilder.buildOverwriteUDFImage(
                    volumeName: name,
                    totalBlocks: blocks,
                    mutations: mutations,
                    includeSparablePartition: sparable,
                    outputURL: outURL
                )
            } else {
                res = try UDFLiveSessionBuilder.buildInitialVATSession(volumeName: name, mediaCapacityBlocks: blocks, mutations: mutations, outputURL: outURL)
            }
            print("UDF_INIT_OK path=\(res.outputURL.path) startLBA=\(res.startLBA) totalBlocks=\(res.totalBlocks) lra=\(res.lastRecordedLBA) vatLBA=\(res.vatICBLBA.map(String.init) ?? "none") files=\(res.numberOfFiles) dirs=\(res.numberOfDirectories)")
            return true
        }
        if action == "--udf-append" {
            let usage = L10n.tr("cli.usage.udf_append")
            let prevURL = try parsePositionalPathArg(args, at: 1, usage: usage)
            let outURL = try parsePositionalPathArg(args, at: 2, usage: usage)
            if prevURL.resolvingSymlinksInPath().standardizedFileURL == outURL.resolvingSymlinksInPath().standardizedFileURL {
                throw CLIUsageError(L10n.tr("cli.error.same_io_path"))
            }
            guard let nwa = try parseValidatedLBAArg(args, flag: "--nwa") else {
                throw CLIUsageError(L10n.tr("cli.error.missing_nwa"))
            }
            let prevSess = try parseValidatedLBAArg(args, flag: "--prev-session") ?? 0
            let prevLRA = try parseValidatedLBAArg(args, flag: "--prev-lra")
            let pinnedVAT = try parseValidatedLBAArg(args, flag: "--pinned-vat-lba")
            let expectedICBHash = try parseOptionalStringArg(args, flag: "--vat-icb-sha256")
            let expectedPayloadHash = try parseOptionalStringArg(args, flag: "--vat-payload-sha256")
            let includeHeader = !args.contains("--no-session-header")
            let res: UDFBuildResult
            if let pinnedVAT, expectedICBHash == nil && expectedPayloadHash == nil {
                res = try UDFLiveSessionBuilder.buildIncrementalVATSessionFromOfflinePinnedVAT(
                    previousDiscURL: prevURL,
                    previousSessionStartLBA: prevSess,
                    previousLastRecordedLBA: prevLRA,
                    nextWritableLBA: nwa,
                    mutations: mutations,
                    includeSessionHeader: includeHeader,
                    pinnedVATLBA: pinnedVAT,
                    outputURL: outURL
                )
            } else {
                if pinnedVAT != nil && ((expectedICBHash == nil) != (expectedPayloadHash == nil)) {
                    throw CLIUsageError(L10n.tr("cli.error.vat_hash_pair"))
                }
                res = try UDFLiveSessionBuilder.buildIncrementalVATSession(
                    previousDiscURL: prevURL,
                    previousSessionStartLBA: prevSess,
                    previousLastRecordedLBA: prevLRA,
                    nextWritableLBA: nwa,
                    mutations: mutations,
                    includeSessionHeader: includeHeader,
                    pinnedVATLBA: pinnedVAT,
                    expectedVATICBSectorSHA256: expectedICBHash,
                    expectedVATPayloadSHA256: expectedPayloadHash,
                    allowRecoveryFromOlderSnapshot: pinnedVAT != nil,
                    outputURL: outURL
                )
            }
            print("UDF_APPEND_OK path=\(res.outputURL.path) startLBA=\(res.startLBA) totalBlocks=\(res.totalBlocks) lra=\(res.lastRecordedLBA) vatLBA=\(res.vatICBLBA.map(String.init) ?? "none") files=\(res.numberOfFiles) dirs=\(res.numberOfDirectories)")
            return true
        }
        return false
    }

    private static func parsePositionalPathArg(_ args: [String], at index: Int, usage: String) throws -> URL {
        guard index < args.count else {
            throw CLIUsageError(usage)
        }
        let raw = args[index]
        guard !raw.isEmpty, !raw.hasPrefix("--") else {
            throw CLIUsageError(usage)
        }
        return URL(fileURLWithPath: raw)
    }

    private static func parseOptionalStringArg(_ args: [String], flag: String) throws -> String? {
        guard let idx = args.firstIndex(of: flag) else { return nil }
        guard idx + 1 < args.count, !args[idx + 1].isEmpty, !args[idx + 1].hasPrefix("--") else {
            throw CLIUsageError(L10n.fmt("cli.error.missing_string_value_format", flag))
        }
        return args[idx + 1]
    }

    private static func parseValidatedLBAArg(_ args: [String], flag: String) throws -> UInt64? {
        guard let idx = args.firstIndex(of: flag) else { return nil }
        guard idx + 1 < args.count, let value = UInt64(args[idx + 1]) else {
            throw CLIUsageError(L10n.fmt("cli.error.missing_int_value_format", flag))
        }
        guard value <= UInt64(UInt32.max) - 512 else {
            throw CLIUsageError(L10n.fmt("cli.error.lba_range_format", flag, value))
        }
        return value
    }

    // Validate the full command before any discovery or output creation.
    // A misspelled option must not silently yield a successful, empty image.
    private static func validateOptions(_ args: [String], action: String) throws -> [UDFLiveMutation] {
        let paths: Int
        let values: Set<String>
        let switches: Set<String>
        let operations: Set<String> = ["--add", "--mkdir", "--rename", "--delete", "--relabel"]
        switch action {
        case "--scan", "--scsi-probe": (paths, values, switches) = (0, [], [])
        case "--inspect-iso": (paths, values, switches) = (1, [], [])
        case "--udf-inspect": (paths, values, switches) = (1, ["--session", "--lra"], [])
        case "--udf-init": (paths, values, switches) = (1, ["--name", "--blocks"], ["--overwrite", "--sparable"])
        case "--udf-append":
            paths = 2
            values = ["--nwa", "--prev-session", "--prev-lra", "--pinned-vat-lba", "--vat-icb-sha256", "--vat-payload-sha256"]
            switches = ["--no-session-header"]
        default: throw CLIUsageError(L10n.fmt("cli.error.unknown_action_format", action))
        }
        let buildsImage = action == "--udf-init" || action == "--udf-append"
        var mutations: [UDFLiveMutation] = []
        var seen = Set<String>()
        var i = paths + 1
        while i < args.count {
            let flag = args[i]
            let operation = buildsImage && operations.contains(flag)
            guard operation || values.contains(flag) || switches.contains(flag) else {
                throw CLIUsageError(L10n.fmt("cli.error.unsupported_flag_format", action, flag))
            }
            guard operation || seen.insert(flag).inserted else { throw CLIUsageError(L10n.fmt("cli.error.duplicate_flag_format", flag)) }
            i += 1
            if switches.contains(flag) { continue }
            guard i < args.count, !args[i].isEmpty, !args[i].hasPrefix("--") else {
                throw CLIUsageError(L10n.fmt("cli.error.missing_value_format", flag))
            }
            let value = args[i]
            i += 1
            switch flag {
            case "--add", "--rename":
                let pair = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty else {
                    throw CLIUsageError(L10n.tr("cli.error.add_rename_syntax"))
                }
                if flag == "--add" {
                    let source = URL(fileURLWithPath: pair[1])
                    let output = URL(fileURLWithPath: args[paths])
                    guard source.resolvingSymlinksInPath().standardizedFileURL != output.resolvingSymlinksInPath().standardizedFileURL else {
                        throw CLIUsageError(L10n.tr("cli.error.output_as_source"))
                    }
                    mutations.append(.addOrReplaceFile(relativePath: pair[0], sourceURL: source))
                } else {
                    mutations.append(.rename(fromPath: pair[0], toPath: pair[1]))
                }
            case "--mkdir": mutations.append(.createDirectory(relativePath: value))
            case "--delete": mutations.append(.delete(relativePath: value))
            case "--relabel": mutations.append(.setVolumeLabel(value))
            default: break
            }
        }
        if seen.contains("--sparable") && !seen.contains("--overwrite") {
            throw CLIUsageError(L10n.tr("cli.error.sparable_needs_overwrite"))
        }
        if (seen.contains("--vat-icb-sha256") || seen.contains("--vat-payload-sha256")) && !seen.contains("--pinned-vat-lba") {
            throw CLIUsageError(L10n.tr("cli.error.vat_hash_needs_pin"))
        }
        return mutations
    }
}

@MainActor
final class AppLifecycleDelegate: NSObject, NSApplicationDelegate {
    private var terminationAlertWindow: NSWindow?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let state = AppState.sharedForLifecycle else {
            SubprocessTracker.shared.terminateAll(enteringShutdown: true)
            return .terminateNow
        }
        guard state.isHardwareOperationInProgress, state.nameConflicts == nil || DriveIOGate.shared.hasPendingFirmware else {
            state.cleanupOnTerminate(enteringShutdown: true)
            return .terminateNow
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = state.activeOperationKind == .checkAndEject
            ? L10n.tr("quit.check_and_eject.title")
            : L10n.tr("quit.busy.title")
        alert.informativeText = L10n.tr("quit.busy.message")
        alert.addButton(withTitle: L10n.tr("quit.continue_waiting"))
        let forceBtn = alert.addButton(withTitle: L10n.tr("quit.force_quit"))
        forceBtn.hasDestructiveAction = true

        // Only register async termination completion inside the `.terminateLater` sheet path!
        if let baseWindow = sender.keyWindow ?? sender.mainWindow ?? sender.windows.first(where: { $0.isVisible }) {
            var replied = false
            let finishReply: (Bool) -> Void = { [weak self] shouldTerminate in
                guard !replied else { return }
                replied = true
                state.clearPendingTermination()
                if let sheetWin = self?.terminationAlertWindow, let parent = sheetWin.sheetParent {
                    parent.endSheet(sheetWin)
                }
                self?.terminationAlertWindow = nil
                sender.reply(toApplicationShouldTerminate: shouldTerminate)
            }

            state.registerPendingTermination { shouldTerminate in
                finishReply(shouldTerminate)
            }

            let hostWindow = baseWindow.attachedSheet ?? baseWindow
            terminationAlertWindow = alert.window
            alert.beginSheetModal(for: hostWindow) { response in
                guard !replied else { return }
                if response == .alertSecondButtonReturn || !state.isHardwareOperationInProgress {
                    state.forceAbortAndPrepareForTermination()
                    finishReply(true)
                } else {
                    finishReply(false)
                }
            }
            return .terminateLater
        }

        // Synchronous fallback when no visible window is available (e.g. minimized in Dock):
        // never calls `reply(toApplicationShouldTerminate:)` before returning.
        let response = alert.runModal()
        if response == .alertSecondButtonReturn || !state.isHardwareOperationInProgress {
            state.forceAbortAndPrepareForTermination()
            return .terminateNow
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.sharedForLifecycle?.cleanupOnTerminate(enteringShutdown: true)
        SubprocessTracker.shared.terminateAll(enteringShutdown: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

struct DiscDeckMainApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self) private var appDelegate
    @State private var state = AppState()

    var body: some Scene {
        Window("DiscDeck", id: "discdeck-v2") {
            ContentView(state: state)
                .frame(minWidth: 680, minHeight: 480)
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .defaultSize(width: 760, height: 520)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(state.canEditMountedFiles ? L10n.tr("menu.write_files") : L10n.tr("menu.add_files_or_folders")) {
                    state.pickFilesToStage()
                }
                .keyboardShortcut("o")
                .disabled(!state.canAddFiles)

                Divider()

                Button(L10n.tr("menu.make_iso")) {
                    state.enterISOBuilderMode()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(state.hasModalSheetOpen || state.isISOBuilderMode)

                Button(L10n.tr("menu.burn_image")) {
                    state.pickImageFileToBurn()
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(state.hasModalSheetOpen || state.isISOBuilderMode)

                Divider()

                Button(state.ejectActionLabel) {
                    state.performPreferredEject()
                }
                .keyboardShortcut("e")
                .disabled(state.isISOBuilderMode || !state.canEjectCurrentDisc)
            }

            CommandGroup(after: .pasteboard) {
                Divider()

                Button(L10n.tr("menu.copy_selected")) {
                    _ = state.copyCurrentSelectionToClipboard()
                }
                .disabled(!state.canCopySelection)

                Button(L10n.tr("menu.paste_files")) {
                    _ = state.pasteFilesFromClipboardIfAppropriate()
                }
                .disabled(!state.canAddFiles)

                Button(L10n.tr("menu.export_selected")) {
                    state.exportSelectedDiscEntries()
                }
                .disabled(!state.showingDiscFiles || state.selectedDiscEntries.isEmpty || !state.canReadCurrentDiscFiles || state.hasModalSheetOpen)

                if state.showingDiscFiles && state.workspaceDrive?.canDeleteMountedFiles == true {
                    Button(L10n.tr("menu.delete_from_disc")) {
                        state.requestMountedDeletion(state.selectedDiscEntries)
                    }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(!state.canEditMountedFiles || state.selectedDiscEntries.isEmpty)
                }

                if state.showingDiscFiles && !state.discBrowsePathComponents.isEmpty {
                    Button(L10n.tr("menu.parent_folder")) {
                        _ = state.navigateDiscUp()
                    }
                    .keyboardShortcut(.upArrow, modifiers: .command)
                }
            }

            CommandGroup(replacing: .help) {
                Button(L10n.tr("menu.guide")) { state.openUserGuide() }
                    .keyboardShortcut("?", modifiers: [.command])
                    .disabled(state.hasModalSheetOpen)
            }

            CommandGroup(after: .toolbar) {
                Button(L10n.tr("menu.redetect_drives")) {
                    Task { await state.refreshHardware(bypassCache: true) }
                }
                .keyboardShortcut("r")
                .disabled(!state.canRetryDetection)

                Button(L10n.tr("menu.technical_details")) {
                    state.openTechnicalDetails()
                }
                .keyboardShortcut("i")
                .disabled(state.hasModalSheetOpen)
            }
        }

        Settings {
            SettingsView(state: state)
        }
    }
}
