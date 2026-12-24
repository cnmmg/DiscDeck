import Foundation

/// Single source of truth for classifying optical drive & disc state
/// and producing plain-Chinese summaries for UI & diagnostics.
public enum DiscDiagnosisEngine {
    public static func emptyDriveDiagnosis() -> DiscDiagnosis {
        DiscDiagnosis(
            state: .noDisc,
            modeBadge: DiscState.noDisc.statusLabel,
            severity: .info,
            headline: "请放入光盘",
            explanation: "放入光盘后，DiscDeck 会自动读取。",
            windowsCompatibilityNote: "放入光盘后可查看格式。",
            recommendedActions: []
        )
    }

    /// Unified top-level state resolution across snapshot + selected drive.
    public static func classify(drive: DriveInfo?, snapshot: OpticalSnapshot) -> DiscState {
        guard let drive else {
            let hasUnrecognizedOpticalUSB = snapshot.usbDevices.contains { device in
                guard !device.hasOpticalStorage else { return false }
                // Explicit USB Mass Storage ATAPI/MMC-5 optical subclass (0x02) takes priority
                // even on composite USB devices that also expose a generic card reader.
                if device.hasOpticalSubClass { return true }
                guard !device.hasGenericStorage && device.hasMassStorageInterface else { return false }
                let lower = device.name.lowercased()
                let cardReaderKeywords = ["card reader", "sd reader", "tf reader", "smart card", "flash reader"]
                if cardReaderKeywords.contains(where: { lower.contains($0) }) { return false }
                let opticalKeywords = ["dvd", "cd-r", "cd-rw", "cdrw", "dvdr", "bd-r", "blu-ray", "bluray", "optical", "superdrive", "super multi", "disc drive"]
                return opticalKeywords.contains(where: { lower.contains($0) })
            }
            return hasUnrecognizedOpticalUSB ? .unrecognizedUSBDrive : .noDrive
        }
        let canWriteMedia = drive.capabilities.canWrite(mediaType: drive.media.mediaType, mediaClass: drive.media.mediaClass)
        return classify(media: drive.media, canWriteDrive: canWriteMedia)
    }

    /// Unified media state classification enforcing safety priority:
    /// blank -> UDF VAT (always before appendable!) -> writable UDF -> appendable -> erasable -> unreadable -> readOnly.
    public static func classify(media: MediaInfo, canWriteDrive: Bool = true) -> DiscState {
        switch media.state {
        case .none:
            return .noDisc
        case .inTransition:
            return .loading
        case .unknown:
            return .unreadable
        case .present:
            break
        }

        if media.isBlank {
            return canWriteDrive ? .blankWritable : .readOnlyDrive
        }

        if media.latestSessionReadFailed || media.recoveryInfo != nil {
            return media.canBrowseFiles ? .readOnly : .unreadable
        }

        if media.formatAnalysis?.hasUDFVAT == true {
            return .windowsUDFVAT
        }

        // DVD-RW may still be sequential. Check the actual mount before offering Finder edits.
        let fixedCD = media.isCDRW && media.formatAnalysis?.hasUDFSparable == true
        if (media.supportsRewritableLiveUDFFormat || fixedCD) && media.volumeIsReadOnly == false {
            return .writableUDF
        }

        if media.isAppendable && !media.isRandomWritableMedia && !fixedCD {
            if canWriteDrive {
                return .appendable
            }
            return (media.volumePath != nil || media.usesRawSessionReader) ? .readOnly : .readOnlyDrive
        }

        if media.isErasable {
            return canWriteDrive ? .erasableClosed : .readOnly
        }

        if media.volumePath == nil && media.formatAnalysis == nil && media.tracks.isEmpty && media.volumeFormat == nil {
            return .unreadable
        }

        return .readOnly
    }

    public static func diagnose(
        media: MediaInfo,
        toolchain: ToolchainStatus,
        canWriteDrive: Bool = true
    ) -> DiscDiagnosis {
        let resolvedState = classify(media: media, canWriteDrive: canWriteDrive)
        let mediaLabel = media.mediaType ?? media.mediaClass.rawValue
        let analysis = media.formatAnalysis

        if let recovery = media.recoveryInfo, media.canBrowseFiles {
            return diagnoseRecovery(recovery, media: media, canWriteDrive: canWriteDrive)
        }
        if media.latestSessionReadFailed {
            return DiscDiagnosis(state: resolvedState, modeBadge: resolvedState.statusLabel, severity: .warning,
                headline: "无法读取最近保存的内容",
                explanation: analysis?.inspectionError ?? "也没有找到能打开的旧版本。请刷新，或换一台光驱试试。",
                windowsCompatibilityNote: "", recommendedActions: [.ejectDisc])
        }

        switch resolvedState {
        case .noDrive, .unrecognizedUSBDrive, .noDisc:
            return emptyDriveDiagnosis()

        case .loading:
            return DiscDiagnosis(
                state: .loading,
                modeBadge: resolvedState.statusLabel,
                severity: .info,
                headline: "正在读取光盘…",
                explanation: "正在检查光盘里的文件和可用空间。",
                windowsCompatibilityNote: "",
                recommendedActions: []
            )

        case .unreadable:
            return DiscDiagnosis(
                state: .unreadable,
                modeBadge: resolvedState.statusLabel,
                severity: .warning,
                headline: "无法读取此光盘",
                explanation: "请检查光盘表面是否有污渍或划痕，再重新放入光盘。",
                windowsCompatibilityNote: "",
                recommendedActions: [.ejectDisc]
            )

        case .readOnlyDrive:
            return DiscDiagnosis(
                state: .readOnlyDrive,
                modeBadge: resolvedState.statusLabel,
                severity: .info,
                headline: "此光驱只能读盘，无法刻录",
                explanation: "可以用这台光驱查看文件。刻录需要换一台支持写入的光驱。",
                windowsCompatibilityNote: "",
                recommendedActions: [.ejectDisc]
            )

        case .blankWritable:
            let cap = ByteFormatting.string(from: media.availableWritableBytes)
            let explanation = media.isRandomWritableMedia
                ? "这张光盘可反复擦写。拖入文件即可开始。"
                : "拖入文件，再选择刻录方式。"
            return DiscDiagnosis(
                state: .blankWritable,
                modeBadge: resolvedState.statusLabel,
                severity: .ready,
                headline: "空白 \(mediaLabel) · 可用 \(cap)",
                explanation: explanation,
                windowsCompatibilityNote: "通用格式适用于 Windows 和 Mac。",
                recommendedActions: [.burnNewCrossPlatform, .burnISOImage]
            )

        case .windowsUDFVAT:
            if media.supportsLiveUDFAppend && canWriteDrive {
                let freeText = ByteFormatting.string(from: media.freeBytes)
                var actions: [RecommendedAction] = [.appendSession]
                if media.volumePath != nil {
                    actions.append(.openInFinder)
                }
                if media.volumePath != nil || media.usesRawSessionReader {
                    actions.append(.exportISOBackup)
                }
                if media.isErasable {
                    actions.append(.eraseDisc)
                }
                actions.append(.ejectDisc)
                return DiscDiagnosis(
                    state: .windowsUDFVAT,
                    modeBadge: "U 盘模式 · 可读写",
                    severity: .ready,
                    headline: "U 盘模式 · 剩余约 \(freeText)",
                    explanation: "添加或整理文件后，点按“保存到光盘”。",
                    windowsCompatibilityNote: "访达可能以只读方式打开光盘。",
                    recommendedActions: actions
                )
            }

            var actions: [RecommendedAction] = []
            if media.volumePath != nil {
                actions.append(contentsOf: [.openInFinder, .exportISOBackup])
            } else if media.usesRawSessionReader {
                actions.append(.exportISOBackup)
            }
            if media.isErasable && canWriteDrive {
                actions.append(.eraseDisc)
            }
            actions.append(.ejectDisc)

            let explanation = media.isAppendable && canWriteDrive
                ? "暂时无法添加文件。请检查光驱连接，然后点按“刷新”。"
                : "可以查看和导出文件。"
            return DiscDiagnosis(
                state: .windowsUDFVAT,
                modeBadge: "U 盘模式 · 只读",
                severity: media.volumeIsReadOnly == true ? .warning : .info,
                headline: "暂时只能查看文件",
                explanation: explanation,
                windowsCompatibilityNote: "如果光盘出现在访达中，可以在那里查看文件。",
                recommendedActions: actions
            )

        case .writableUDF:
            var actions: [RecommendedAction] = []
            if media.volumePath != nil {
                actions.append(contentsOf: [.openInFinder, .exportISOBackup])
            }
            if media.isErasable && canWriteDrive {
                actions.append(.eraseDisc)
            }
            actions.append(.ejectDisc)
            return DiscDiagnosis(
                state: .writableUDF,
                modeBadge: resolvedState.statusLabel,
                severity: .ready,
                headline: "\(mediaLabel) · U 盘模式（可直接读写）",
                explanation: "可在光盘中像 U 盘一样直接添加或删除文件。",
                windowsCompatibilityNote: "请在目标电脑上确认文件能打开。",
                recommendedActions: actions
            )

        case .appendable:
            let freeText = ByteFormatting.string(from: media.freeBytes)
            var actions: [RecommendedAction] = [.appendSession]
            if media.volumePath != nil {
                actions.append(.openInFinder)
            }
            if !media.latestSessionReadFailed && (media.volumePath != nil || media.usesRawSessionReader) {
                actions.append(.exportISOBackup)
            }
            if !toolchain.hasXorriso {
                actions.append(.installXorriso)
            }
            if media.isErasable {
                actions.append(.eraseDisc)
            }
            let explanation = toolchain.hasXorriso
                ? "拖入新文件即可继续刻录，原有文件会保留。"
                : "需要安装刻录组件，才能在保留原有文件的同时添加新文件。"
            return DiscDiagnosis(
                state: .appendable,
                modeBadge: resolvedState.statusLabel,
                severity: toolchain.hasXorriso ? .ready : .warning,
                headline: "分次刻录 · 剩余约 \(freeText)",
                explanation: explanation,
                windowsCompatibilityNote: "在部分电脑上，可能只能看到较早的文件。",
                recommendedActions: actions
            )

        case .erasableClosed:
            var actions: [RecommendedAction] = []
            if media.volumePath != nil {
                actions.append(.openInFinder)
            }
            if !media.latestSessionReadFailed && (media.volumePath != nil || media.usesRawSessionReader) {
                actions.append(.exportISOBackup)
            }
            actions.append(contentsOf: [.eraseDisc, .ejectDisc])
            return DiscDiagnosis(
                state: .erasableClosed,
                modeBadge: resolvedState.statusLabel,
                severity: .info,
                headline: "可擦除后重新使用",
                explanation: "这张光盘无法继续添加文件。可先备份，再初始化为 U 盘模式或擦除重用。",
                windowsCompatibilityNote: "初始化为 U 盘模式或擦除后可重新使用。",
                recommendedActions: actions
            )

        case .readOnly:
            var actions: [RecommendedAction] = []
            if media.volumePath != nil {
                actions.append(.openInFinder)
            }
            if !media.latestSessionReadFailed && (media.volumePath != nil || media.usesRawSessionReader) {
                actions.append(.exportISOBackup)
            }
            actions.append(.ejectDisc)
            let explanation: String
            if !canWriteDrive && media.isAppendable {
                explanation = "此光驱只能读取文件。要继续刻录，请换一台支持写入的光驱。"
            } else {
                explanation = "可以查看和备份文件，无法继续刻录。"
            }
            return DiscDiagnosis(
                state: .readOnly,
                modeBadge: "只读光盘",
                severity: .info,
                headline: "只能查看和备份文件",
                explanation: explanation,
                windowsCompatibilityNote: analysis?.windowsReadable == false
                    ? "Windows 可能无法打开这张光盘。"
                    : "可在 Windows 和 Mac 上尝试打开。",
                recommendedActions: actions
            )
        }
    }

    private static func diagnoseRecovery(
        _ recovery: DiscRecoverySessionInfo, media: MediaInfo, canWriteDrive: Bool
    ) -> DiscDiagnosis {
        let policy = DiscRecoveryPolicy(media: media, canWriteDrive: canWriteDrive)
        let headline: String
        let nextStep: String
        if policy.requiresIndependentSeal {
            headline = "上次刻录未完成"
            nextStep = "请先备份文件。结束上次刻录后，才能检查能否继续添加文件。"
        } else if policy.canReviveInPlace {
            headline = "可以尝试修复光盘"
            nextStep = "修复前请先备份能打开的文件。"
        } else {
            headline = "只能查看较早的文件"
            nextStep = canWriteDrive ? "请先备份能打开的文件。" : "此光驱只能读取文件，请先备份。"
        }
        let count = recovery.skippedSessions.count
        let issue = count > 1 ? "连续 \(count) 次保存的内容都没能完整读取。" : "最近保存的内容没能完整读取。"
        let details = [issue, "当前显示的是较早的版本，可能缺少部分更改。", nextStep]
        return DiscDiagnosis(state: .readOnly, modeBadge: headline, severity: .warning, headline: headline,
            explanation: details.joined(separator: ""), windowsCompatibilityNote: "备份只包含当前能读取的文件。",
            recommendedActions: [.exportISOBackup, .ejectDisc])
    }
}
