import Foundation

/// Single source of truth for classifying optical drive & disc state
/// and producing localized user-facing summaries for UI & diagnostics.
public enum DiscDiagnosisEngine {
    public static func emptyDriveDiagnosis() -> DiscDiagnosis {
        DiscDiagnosis(
            state: .noDisc,
            modeBadge: DiscState.noDisc.statusLabel,
            severity: .info,
            headline: L10n.tr("diag.empty.headline"),
            explanation: L10n.tr("diag.empty.explanation"),
            windowsCompatibilityNote: L10n.tr("diag.empty.compat"),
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
        let mediaLabel = media.mediaType ?? media.mediaClass.localizedName
        let analysis = media.formatAnalysis

        if let recovery = media.recoveryInfo, media.canBrowseFiles {
            return diagnoseRecovery(recovery, media: media, canWriteDrive: canWriteDrive)
        }
        if media.latestSessionReadFailed {
            let rawInspection = analysis?.inspectionError
            let localizedInspection: String?
            if let raw = rawInspection, !raw.isEmpty {
                let isKnownLocalized = raw == L10n.tr("diag.latest_failed.root_missing")
                    || raw == L10n.tr("error.scanner.open_dir_failed")
                let containsCJK = raw.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
                localizedInspection = (isKnownLocalized || !containsCJK || L10n.activeLanguage == "zh-Hans") ? raw : nil
            } else {
                localizedInspection = nil
            }
            return DiscDiagnosis(state: resolvedState, modeBadge: resolvedState.statusLabel, severity: .warning,
                headline: L10n.tr("diag.latest_failed.headline"),
                explanation: localizedInspection ?? L10n.tr("diag.latest_failed.explanation"),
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
                headline: L10n.tr("diag.loading.headline"),
                explanation: L10n.tr("diag.loading.explanation"),
                windowsCompatibilityNote: "",
                recommendedActions: []
            )

        case .unreadable:
            return DiscDiagnosis(
                state: .unreadable,
                modeBadge: resolvedState.statusLabel,
                severity: .warning,
                headline: L10n.tr("diag.unreadable.headline"),
                explanation: L10n.tr("diag.unreadable.explanation"),
                windowsCompatibilityNote: "",
                recommendedActions: [.ejectDisc]
            )

        case .readOnlyDrive:
            return DiscDiagnosis(
                state: .readOnlyDrive,
                modeBadge: resolvedState.statusLabel,
                severity: .info,
                headline: L10n.tr("diag.readonly_drive.headline"),
                explanation: L10n.tr("diag.readonly_drive.explanation"),
                windowsCompatibilityNote: "",
                recommendedActions: [.ejectDisc]
            )

        case .blankWritable:
            let cap = ByteFormatting.string(from: media.availableWritableBytes)
            let explanation = media.isRandomWritableMedia
                ? L10n.tr("diag.blank.rw_explanation")
                : L10n.tr("diag.blank.w_explanation")
            return DiscDiagnosis(
                state: .blankWritable,
                modeBadge: resolvedState.statusLabel,
                severity: .ready,
                headline: L10n.fmt("diag.blank.headline_format", mediaLabel, cap),
                explanation: explanation,
                windowsCompatibilityNote: L10n.tr("diag.blank.compat"),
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
                    modeBadge: L10n.tr("diag.vat.badge_rw"),
                    severity: .ready,
                    headline: L10n.fmt("diag.vat.headline_format", freeText),
                    explanation: L10n.tr("diag.vat.explanation_rw"),
                    windowsCompatibilityNote: L10n.tr("diag.vat.compat_rw"),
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
                ? L10n.tr("diag.vat.explanation_ro_retry")
                : L10n.tr("diag.vat.explanation_ro_view")
            return DiscDiagnosis(
                state: .windowsUDFVAT,
                modeBadge: L10n.tr("diag.vat.badge_ro"),
                severity: media.volumeIsReadOnly == true ? .warning : .info,
                headline: L10n.tr("diag.vat.headline_ro"),
                explanation: explanation,
                windowsCompatibilityNote: L10n.tr("diag.vat.compat_ro"),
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
                headline: L10n.fmt("diag.writable_udf.headline_format", mediaLabel),
                explanation: L10n.tr("diag.writable_udf.explanation"),
                windowsCompatibilityNote: L10n.tr("diag.writable_udf.compat"),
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
                ? L10n.tr("diag.appendable.explanation_ok")
                : L10n.tr("diag.appendable.explanation_no_xorriso")
            return DiscDiagnosis(
                state: .appendable,
                modeBadge: resolvedState.statusLabel,
                severity: toolchain.hasXorriso ? .ready : .warning,
                headline: L10n.fmt("diag.appendable.headline_format", freeText),
                explanation: explanation,
                windowsCompatibilityNote: L10n.tr("diag.appendable.compat"),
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
                headline: L10n.tr("diag.erasable_closed.headline"),
                explanation: L10n.tr("diag.erasable_closed.explanation"),
                windowsCompatibilityNote: L10n.tr("diag.erasable_closed.compat"),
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
                explanation = L10n.tr("diag.readonly.explanation_ro_drive")
            } else {
                explanation = L10n.tr("diag.readonly.explanation_disc")
            }
            return DiscDiagnosis(
                state: .readOnly,
                modeBadge: L10n.tr("diag.readonly.badge"),
                severity: .info,
                headline: L10n.tr("diag.readonly.headline"),
                explanation: explanation,
                windowsCompatibilityNote: analysis?.windowsReadable == false
                    ? L10n.tr("diag.readonly.compat_mac_only")
                    : L10n.tr("diag.readonly.compat_both"),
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
            headline = L10n.tr("diag.recovery.seal.headline")
            nextStep = L10n.tr("diag.recovery.seal.next")
        } else if policy.canReviveInPlace {
            headline = L10n.tr("diag.recovery.revivable.headline")
            nextStep = L10n.tr("diag.recovery.revivable.next")
        } else {
            headline = L10n.tr("diag.recovery.earlier.headline")
            nextStep = canWriteDrive ? L10n.tr("diag.recovery.earlier.next_rw") : L10n.tr("diag.recovery.earlier.next_ro")
        }
        let count = recovery.skippedSessions.count
        let issue = count > 1
            ? L10n.fmt("diag.recovery.skipped_many_format", Int64(count))
            : L10n.tr("diag.recovery.skipped_one")
        let details = [issue, L10n.tr("diag.recovery.detail_prefix"), nextStep]
        return DiscDiagnosis(state: .readOnly, modeBadge: headline, severity: .warning, headline: headline,
            explanation: details.joined(separator: ""), windowsCompatibilityNote: L10n.tr("diag.recovery.compat"),
            recommendedActions: [.exportISOBackup, .ejectDisc])
    }
}
