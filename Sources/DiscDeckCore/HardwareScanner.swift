import Darwin
import DiscRecording
import DiskArbitration
import Foundation
import IOKit

public struct DiscProbeFingerprint: Hashable, Sendable {
    let driveID: String
    let registryEntryID: UInt64?
    let bsdName: String?
    let mediaType: String?
    let isBlank: Bool
    let isAppendable: Bool
    let isOverwritable: Bool
    let canWrite: Bool
    let hasXorriso: Bool
    let blocksUsed: UInt64
    let blocksFree: UInt64
    let sessionCount: Int
    let trackCount: Int
    let volumePath: String?
    let format: String?
    let readOnly: Bool?
    let isErasable: Bool
    let volumeName: String?
    let state: MediaPresenceState
    let reserved: Bool
    let overwritableBlocks: UInt64

    public init(drive: DriveInfo, hasXorriso: Bool) {
        let media = drive.media
        driveID = drive.id
        registryEntryID = media.registryEntryID
        bsdName = media.bsdName
        mediaType = media.mediaType
        isBlank = media.isBlank
        isAppendable = media.isAppendable
        isOverwritable = media.isOverwritable
        canWrite = drive.capabilities.canWrite(mediaType: media.mediaType, mediaClass: media.mediaClass)
        self.hasXorriso = hasXorriso
        blocksUsed = media.blocksUsed
        blocksFree = media.blocksFree
        sessionCount = media.sessionCount
        trackCount = media.trackCount
        volumePath = media.volumePath
        format = media.volumeFormat
        readOnly = media.volumeIsReadOnly
        isErasable = media.isErasable
        volumeName = media.volumeName
        state = media.state
        reserved = media.isReserved
        overwritableBlocks = media.blocksOverwritable
    }
}

private struct CachedDiscProbe {
    let tracks: [TrackInfo]
    let formatAnalysis: OpticalFormatAnalysis?
    let existingFiles: [DiscFileEntry]
    let latestSessionStartLBA: UInt64
    let latestSessionLastRecordedLBA: UInt64?
    let appendBaseline: DiscRecoveryBaselineContent?
    let usesRawSessionReader: Bool
    let usesUDFSessionReader: Bool
    let finderMountedOlderSession: Bool
    let latestSessionReadFailed: Bool
    let rawSessionEntryTotalCount: Int?
    let deepProbeCompleted: Bool
    let recoveryInfo: DiscRecoverySessionInfo?

    init(_ media: MediaInfo) {
        tracks = media.tracks
        formatAnalysis = media.formatAnalysis
        existingFiles = media.existingFiles
        latestSessionStartLBA = media.latestSessionStartLBA
        latestSessionLastRecordedLBA = media.latestSessionLastRecordedLBA
        appendBaseline = media.appendBaseline
        usesRawSessionReader = media.usesRawSessionReader
        usesUDFSessionReader = media.usesUDFSessionReader
        finderMountedOlderSession = media.finderMountedOlderSession
        latestSessionReadFailed = media.latestSessionReadFailed
        rawSessionEntryTotalCount = media.rawSessionEntryTotalCount
        deepProbeCompleted = media.deepProbeCompleted
        recoveryInfo = media.recoveryInfo
    }
}

private final class DiscProbeCache: @unchecked Sendable {
    static let shared = DiscProbeCache()

    private let lock = NSLock()
    private var entries: [String: (fingerprint: DiscProbeFingerprint, probe: CachedDiscProbe)] = [:]

    func get(for fingerprint: DiscProbeFingerprint) -> CachedDiscProbe? {
        lock.lock()
        defer { lock.unlock() }
        guard fingerprint.registryEntryID != nil,
              let item = entries[fingerprint.driveID], item.fingerprint == fingerprint else {
            return nil
        }
        return item.probe
    }

    func set(_ probe: CachedDiscProbe, for fingerprint: DiscProbeFingerprint) {
        guard fingerprint.registryEntryID != nil, probe.deepProbeCompleted,
              !probe.latestSessionReadFailed || probe.recoveryInfo != nil else { return }
        lock.lock()
        entries[fingerprint.driveID] = (fingerprint, probe)
        lock.unlock()
    }

    func invalidate(driveID: String? = nil) {
        lock.lock()
        if let driveID {
            entries.removeValue(forKey: driveID)
        } else {
            entries.removeAll()
        }
        lock.unlock()
    }
}

public enum HardwareScanner {
    public static func invalidateProbeCache(forDriveID driveID: String? = nil) {
        DiscProbeCache.shared.invalidate(driveID: driveID)
    }

    package static func seedProbeCacheForTesting(drive: DriveInfo, hasXorriso: Bool) {
        let fp = DiscProbeFingerprint(drive: drive, hasXorriso: hasXorriso)
        DiscProbeCache.shared.set(CachedDiscProbe(drive.media), for: fp)
    }

    package static func hasCachedProbeForTesting(drive: DriveInfo, hasXorriso: Bool) -> Bool {
        let fp = DiscProbeFingerprint(drive: drive, hasXorriso: hasXorriso)
        return DiscProbeCache.shared.get(for: fp) != nil
    }

    public static func scan(allowDeepProbe: Bool = true, bypassCache: Bool = false,
                            includeToolVersion: Bool = true) -> OpticalSnapshot {
        let toolchain = ToolchainDetector.detect(includeVersion: includeToolVersion)
        var snapshot = OpticalSnapshot(scannedAt: Date(), toolchain: toolchain)
        var usbDevices: [UInt64: USBDeviceSummary] = [:]
        var drives: [String: DriveInfo] = [:]
        var driveIDsByRegistryID: [UInt64: String] = [:]
        var drDriveIndices: [String: Int] = [:]

        // 1. Scan USB host devices (pure IOKit metadata — zero device I/O)
        if let err = Registry.visit("IOUSBHostDevice", { entry in
            guard let id = Registry.id(entry), Registry.number(entry, "bDeviceClass") != 9 else { return }
            let name = Registry.value(entry, "USB Product Name") as? String ?? Registry.name(entry) ?? L10n.tr("common.usb_device")
            let vendor = Registry.number(entry, "idVendor")
            let product = Registry.number(entry, "idProduct")
            let vidpid = vendor.flatMap { v in product.map { String(format: "%04X:%04X", v, $0) } }
            usbDevices[id] = USBDeviceSummary(id: id, name: name, vendorProductID: vidpid)
        }) {
            snapshot.warnings.append(L10n.fmt("warning.scanner.usb_failed_format", String(err)))
        }

        if let err = Registry.visit("IOUSBHostInterface", { entry in
            guard Registry.number(entry, "bInterfaceClass") == 8, let usbID = Registry.usbID(entry) else { return }
            usbDevices[usbID]?.hasMassStorageInterface = true
            if Registry.number(entry, "bInterfaceSubClass") == 2 {
                usbDevices[usbID]?.hasOpticalSubClass = true
            }
        }) {
            snapshot.warnings.append(L10n.fmt("warning.scanner.usb_msc_failed_format", String(err)))
        }

        // Mark generic block storage & empty USB card readers (SCSI Type 00 / IOBlockStorageServices)
        // so empty dock card readers are never misclassified as unrecognized optical drives.
        for service in ["IOSCSIPeripheralDeviceType00", "IOUserSCSIPeripheralDeviceType00", "IOBlockStorageServices"] {
            if let err = Registry.visit(service, { entry in
                guard let usbID = Registry.usbID(entry), Registry.opticalDriveID(entry) == nil else { return }
                usbDevices[usbID]?.hasGenericStorage = true
            }) {
                snapshot.warnings.append(L10n.fmt("warning.scanner.service_failed_format", service, String(err)))
            }
        }

        // 2. Scan DiscRecording optical drives (fast metadata only — defer trackinfo/raw reads to gated probe stage)
        let drDevices = (DRDevice.devices() ?? []).compactMap { $0 as? DRDevice }
        for (index, device) in drDevices.enumerated() where device.isValid() {
            let info = device.info() as? [String: Any] ?? [:]
            let status = device.status() as? [String: Any] ?? [:]
            let path = info[DRDeviceIORegistryEntryPathKey] as? String
            let entry = path.map { IORegistryEntryFromPath(kIOMainPortDefault, $0) } ?? 0
            defer { if entry != 0 { IOObjectRelease(entry) } }

            let registryID = entry == 0 ? nil : Registry.opticalDriveID(entry) ?? Registry.id(entry)
            let usbID = entry == 0 ? nil : Registry.usbID(entry)
            let id = registryID.map(String.init) ?? path ?? "DiscRecording-\(index)"
            if let registryID { driveIDsByRegistryID[registryID] = id }
            if let usbID { usbDevices[usbID]?.hasOpticalStorage = true }
            drDriveIndices[id] = index + 1

            let vendor = (info[DRDeviceVendorNameKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let product = (info[DRDeviceProductNameKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let firmware = (info[DRDeviceFirmwareRevisionKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let interconnect = info[DRDevicePhysicalInterconnectKey] as? String

            let writeCaps = info[DRDeviceWriteCapabilitiesKey] as? [String: Any] ?? [:]
            let speeds = burnSpeeds(from: status)
            let capabilities = DriveCapabilities(
                canWrite: writeCaps[DRDeviceCanWriteKey] as? Bool ?? false,
                writesCD: writeCaps[DRDeviceCanWriteCDKey] as? Bool ?? false,
                writesCDR: writeCaps[DRDeviceCanWriteCDRKey] as? Bool ?? false,
                writesCDRW: writeCaps[DRDeviceCanWriteCDRWKey] as? Bool ?? false,
                writesDVD: writeCaps[DRDeviceCanWriteDVDKey] as? Bool ?? false,
                writesDVDR: writeCaps[DRDeviceCanWriteDVDRKey] as? Bool ?? false,
                writesDVDRW: writeCaps[DRDeviceCanWriteDVDRWKey] as? Bool ?? false,
                writesDVDPlusR: writeCaps[DRDeviceCanWriteDVDPlusRKey] as? Bool ?? false,
                writesDVDPlusRW: writeCaps[DRDeviceCanWriteDVDPlusRWKey] as? Bool ?? false,
                writesDVDRAM: writeCaps[DRDeviceCanWriteDVDRAMKey] as? Bool ?? false,
                writesBD: writeCaps[DRDeviceCanWriteBDKey] as? Bool ?? false,
                writesBDR: writeCaps[DRDeviceCanWriteBDRKey] as? Bool ?? false,
                writesBDRE: writeCaps[DRDeviceCanWriteBDREKey] as? Bool ?? false,
                canOpenTray: info[DRDeviceLoadingMechanismCanOpenKey] as? Bool ?? false,
                canCloseTray: info[DRDeviceLoadingMechanismCanInjectKey] as? Bool ?? false,
                canEject: info[DRDeviceLoadingMechanismCanEjectKey] as? Bool ?? true,
                canTestWriteCD: writeCaps[DRDeviceCanTestWriteCDKey] as? Bool ?? false,
                canTestWriteDVD: writeCaps[DRDeviceCanTestWriteDVDKey] as? Bool ?? false,
                writeBufferBytes: (info[DRDeviceWriteBufferSizeKey] as? NSNumber)?.uint64Value,
                supportedBurnSpeeds: speeds
            )

            let media = readMedia(from: status)
            let displayName = [vendor, product]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " ")

            drives[id] = DriveInfo(
                id: id,
                name: displayName.isEmpty ? (device.displayName() ?? L10n.tr("common.optical_drive")) : displayName,
                vendor: vendor,
                product: product,
                firmwareRevision: firmware,
                interconnect: interconnect,
                ioRegistryPath: path,
                usbID: usbID,
                source: "DiscRecording",
                trayIsOpen: device.trayIsOpen(),
                capabilities: capabilities,
                media: media
            )
        }

        // 3. Fallback IOKit optical drives not reported by DiscRecording
        for service in ["IOSCSIPeripheralDeviceType05", "IOUserSCSIPeripheralDeviceType05", "IOCDBlockStorageDevice"] {
            if let err = Registry.visit(service, { entry in
                guard let registryID = Registry.opticalDriveID(entry), driveIDsByRegistryID[registryID] == nil else { return }
                let usbID = Registry.usbID(entry)
                let id = String(registryID)
                driveIDsByRegistryID[registryID] = id
                if let usbID { usbDevices[usbID]?.hasOpticalStorage = true }
                drives[id] = DriveInfo(
                    id: id,
                    name: usbID.flatMap { usbDevices[$0]?.name } ?? Registry.name(entry) ?? L10n.tr("common.optical_drive"),
                    interconnect: usbID == nil ? nil : "USB",
                    usbID: usbID,
                    source: "IOKit",
                    media: MediaInfo(state: .unknown)
                )
            }) {
                snapshot.warnings.append(L10n.fmt("warning.scanner.service_failed_format", service, String(err)))
            }
        }

        // 4a. Match IOMedia + DiskArbitration volume metadata ONLY (never opens /dev/rdisk* or lists files here)
        let session = DASessionCreate(kCFAllocatorDefault)
        if session == nil {
            snapshot.warnings.append(L10n.tr("warning.scanner.da_unavailable"))
        }

        if let err = Registry.visit("IOMedia", { entry in
            guard let bsdName = Registry.value(entry, "BSD Name") as? String else { return }
            let usbID = Registry.usbID(entry)
            let driveID = Registry.firstAncestor(entry) { ancestor in
                Registry.id(ancestor).flatMap { driveIDsByRegistryID[$0] }
            }
            let opticalType = Registry.firstAncestor(entry, matching: Registry.opticalMediaType)
            guard usbID != nil || opticalType != nil || driveID != nil else { return }

            let whole = Registry.value(entry, "Whole") as? Bool == true
            if let usbID, whole {
                if opticalType != nil || driveID != nil {
                    usbDevices[usbID]?.hasOpticalStorage = true
                } else {
                    usbDevices[usbID]?.hasGenericStorage = true
                }
            }

            let disk = session.flatMap { DADiskCreateFromIOMedia(kCFAllocatorDefault, $0, entry) }
            let description = disk.flatMap(DADiskCopyDescription) as? [String: Any] ?? [:]
            let reported = description[kDADiskDescriptionVolumePathKey as String] as? URL
            let volumeName = description[kDADiskDescriptionVolumeNameKey as String] as? String
            let rawFormat = description[kDADiskDescriptionVolumeKindKey as String] as? String
            let volumeFormat = rawFormat?.lowercased() == "udf" ? "UDF" : rawFormat
            // A stale DA volume path can now be an ordinary directory on the
            // Mac, or belong to a different disk. Do not touch it to find out.
            let optical = driveID != nil || opticalType != nil
            let mount = optical ? reported.flatMap { cachedMount(path: $0.path, disk: bsdName) } : nil
            let readOnly = mount?.readOnly
            let volumeURL = optical && readOnly == nil ? nil : reported

            if let driveID, var drive = drives[driveID] {
                if drive.source == "IOKit", whole {
                    drive.media.state = .present
                    if drive.media.mediaType == nil {
                        drive.media.mediaType = opticalType
                    }
                }
                if drive.media.bsdName == nil, whole || volumeURL != nil {
                    drive.media.bsdName = bsdName
                }
                if drive.media.bsdName == bsdName {
                    drive.media.registryEntryID = Registry.id(entry)
                }
                if let volumeURL {
                    drive.media.volumeName = volumeName
                    drive.media.volumePath = volumeURL.path
                    drive.media.volumeFormat = volumeFormat
                    drive.media.volumeIsReadOnly = readOnly
                    drive.media.mountedAvailableBytes = mount?.available
                }
                drives[driveID] = drive
            } else if whole || volumeURL != nil {
                snapshot.standaloneMedia.append(
                    MountedMediaSummary(
                        id: bsdName,
                        usbID: usbID,
                        driveID: driveID,
                        opticalType: opticalType,
                        isWhole: whole,
                        volumeName: volumeName,
                        volumePath: volumeURL?.path,
                        volumeFormat: volumeFormat,
                        volumeIsReadOnly: readOnly
                    )
                )
            }
        }) {
            snapshot.warnings.append(L10n.fmt("warning.scanner.media_failed_format", String(err)))
        }

        // 4b. Gated & cached deep disc probe ONLY for present, non-blank discs.
        // Blank, empty, or in-transition discs NEVER spawn `drutil` and NEVER open `/dev/rdisk*`.
        for (id, var drive) in drives {
            if bypassCache { DiscProbeCache.shared.invalidate(driveID: id) }
            guard drive.media.state == .present, !drive.media.isBlank else {
                DiscProbeCache.shared.invalidate(driveID: id)
                if drive.media.state == .present, drive.media.isBlank, allowDeepProbe {
                    drive.media.deepProbeCompleted = true
                    drives[id] = drive
                }
                continue
            }

            let fingerprint = DiscProbeFingerprint(drive: drive, hasXorriso: toolchain.xorrisoPath != nil)

            if !bypassCache, let cached = DiscProbeCache.shared.get(for: fingerprint) {
                applyProbe(cached, to: &drive.media)
                drives[id] = drive
                continue
            }

            guard allowDeepProbe else { continue }

            guard let lease = DriveIOGate.shared.tryAcquire(driveID: id, kind: .probe) else {
                if DriveIOGate.shared.isProbeStalled(for: id) {
                    snapshot.warnings.append(L10n.fmt("warning.scanner.drive_unresponsive_format", drive.name))
                } else if DriveIOGate.shared.activeKind(for: id) == .stalledBurn {
                    snapshot.warnings.append(L10n.fmt("warning.scanner.drive_finishing_format", drive.name))
                }
                continue
            }
            defer { DriveIOGate.shared.release(driveID: id, token: lease) }

            let effectiveDrutilIndex = drDriveIndices[id]
            let probed = probeNonBlankMedia(
                drive: drive,
                drDriveIndex: effectiveDrutilIndex,
                toolchain: toolchain
            )
            applyProbe(probed, to: &drive.media)
            DiscProbeCache.shared.set(probed, for: fingerprint)
            drives[id] = drive
        }

        // 5. Run diagnosis engine for every detected drive
        for (id, var drive) in drives {
            drive.media.diagnosis = DiscDiagnosisEngine.diagnose(
                media: drive.media,
                toolchain: toolchain,
                canWriteDrive: drive.capabilities.canWrite(mediaType: drive.media.mediaType, mediaClass: drive.media.mediaClass)
            )
            drives[id] = drive
        }

        snapshot.usbDevices = usbDevices.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        snapshot.drives = drives.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        snapshot.standaloneMedia.sort { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        return snapshot
    }

    /// Runs deep probing for a single non-blank drive independently (used by AppState's non-blocking two-phase refresh
    /// so one slow/faulty optical drive never blocks fast metadata updates for other drives or USB hotplugs).
    public static func probeDrive(
        _ drive: DriveInfo,
        totalDriveCount: Int,
        toolchain: ToolchainStatus,
        bypassCache: Bool = false
    ) -> (media: MediaInfo, warning: String?) {
        if bypassCache { DiscProbeCache.shared.invalidate(driveID: drive.id) }
        guard drive.media.state == .present, !drive.media.isBlank else {
            DiscProbeCache.shared.invalidate(driveID: drive.id)
            var media = drive.media
            media.deepProbeCompleted = media.state == .present && media.isBlank
            return (media, nil)
        }

        let fingerprint = DiscProbeFingerprint(drive: drive, hasXorriso: toolchain.xorrisoPath != nil)

        var updatedMedia = drive.media
        if !bypassCache, let cached = DiscProbeCache.shared.get(for: fingerprint) {
            applyProbe(cached, to: &updatedMedia)
            updatedMedia.diagnosis = DiscDiagnosisEngine.diagnose(
                media: updatedMedia,
                toolchain: toolchain,
                canWriteDrive: drive.capabilities.canWrite(mediaType: updatedMedia.mediaType, mediaClass: updatedMedia.mediaClass)
            )
            return (updatedMedia, nil)
        }

        guard let lease = DriveIOGate.shared.tryAcquire(driveID: drive.id, kind: .probe) else {
            let warning: String?
            if DriveIOGate.shared.isProbeStalled(for: drive.id) {
                warning = L10n.fmt("warning.scanner.drive_unresponsive_format", drive.name)
            } else if DriveIOGate.shared.activeKind(for: drive.id) == .stalledBurn {
                warning = L10n.fmt("warning.scanner.drive_finishing_format", drive.name)
            } else {
                warning = nil
            }
            return (updatedMedia, warning)
        }
        defer { DriveIOGate.shared.release(driveID: drive.id, token: lease) }

        let drIndex = findDRDriveIndex(forDriveID: drive.id)
        let probed = probeNonBlankMedia(drive: drive, drDriveIndex: drIndex, toolchain: toolchain)
        applyProbe(probed, to: &updatedMedia)
        DiscProbeCache.shared.set(probed, for: fingerprint)
        updatedMedia.diagnosis = DiscDiagnosisEngine.diagnose(
            media: updatedMedia,
            toolchain: toolchain,
            canWriteDrive: drive.capabilities.canWrite(mediaType: updatedMedia.mediaType, mediaClass: updatedMedia.mediaClass)
        )
        return (updatedMedia, nil)
    }

    private static func findDRDriveIndex(forDriveID driveID: String) -> Int? {
        let drDevices = (DRDevice.devices() ?? []).compactMap { $0 as? DRDevice }
        for (index, device) in drDevices.enumerated() where device.isValid() {
            let info = device.info() as? [String: Any] ?? [:]
            let path = info[DRDeviceIORegistryEntryPathKey] as? String
            let entry = path.map { IORegistryEntryFromPath(kIOMainPortDefault, $0) } ?? 0
            defer { if entry != 0 { IOObjectRelease(entry) } }
            let registryID = entry == 0 ? nil : Registry.opticalDriveID(entry) ?? Registry.id(entry)
            let id = registryID.map(String.init) ?? path ?? "DiscRecording-\(index)"
            if id == driveID || path == driveID {
                return index + 1
            }
        }
        return nil
    }

    private static func applyProbe(_ probe: CachedDiscProbe, to media: inout MediaInfo) {
        media.tracks = probe.tracks
        media.formatAnalysis = probe.formatAnalysis
        media.existingFiles = probe.existingFiles
        media.latestSessionStartLBA = probe.latestSessionStartLBA
        media.latestSessionLastRecordedLBA = probe.latestSessionLastRecordedLBA
        media.appendBaseline = probe.appendBaseline
        media.usesRawSessionReader = probe.usesRawSessionReader
        media.usesUDFSessionReader = probe.usesUDFSessionReader
        media.finderMountedOlderSession = probe.finderMountedOlderSession
        media.latestSessionReadFailed = probe.latestSessionReadFailed
        media.rawSessionEntryTotalCount = probe.rawSessionEntryTotalCount
        media.deepProbeCompleted = probe.deepProbeCompleted
        media.recoveryInfo = probe.recoveryInfo
    }

    private static func probeNonBlankMedia(
        drive: DriveInfo, drDriveIndex: Int?, toolchain: ToolchainStatus
    ) -> CachedDiscProbe {
        var media = drive.media
        media.tracks = []
        if let drDriveIndex, let drutilPath = toolchain.drutilPath {
            media.tracks = queryDrutilTrackInfo(drutilPath: drutilPath, driveIndex: drDriveIndex)
        }
        let backend = media.bsdName.flatMap {
            try? RawSectorReaderBackend(url: URL(fileURLWithPath: "/dev/r\($0)"))
        }
        guard let backend else {
            media.recoveryInfo = nil
            media.latestSessionReadFailed = media.sessionCount > 1 || media.volumePath == nil
                || media.tracks.contains { $0.lifecycleState == .damagedUnclosed || $0.lifecycleState == .openRecorded }
            media.deepProbeCompleted = false
            if !media.latestSessionReadFailed, let path = media.volumePath {
                applyMountedDirectory(at: URL(fileURLWithPath: path), to: &media)
            }
            return CachedDiscProbe(media)
        }

        let canWrite = drive.capabilities.canWrite(mediaType: media.mediaType, mediaClass: media.mediaClass)
        var probed = probeRecordedMedia(media, backend: backend, canWriteDrive: canWrite,
                                        hasXorriso: toolchain.xorrisoPath != nil)
        if !probed.latestSessionReadFailed, let volumePath = probed.volumePath {
            applyMountedDirectory(at: URL(fileURLWithPath: volumePath), to: &probed)
        }
        return CachedDiscProbe(probed)
    }

    /// Probes recorded tracks in reverse order, keeping the failed latest session distinct from the read source.
    package static func probeRecordedMedia(
        _ input: MediaInfo, backend: any UDFBlockReadable, canWriteDrive: Bool, hasXorriso: Bool
    ) -> MediaInfo {
        var media = input
        media.recoveryInfo = nil
        media.latestSessionReadFailed = false
        media.existingFiles = []
        media.deepProbeCompleted = true
        media.formatAnalysis = nil
        media.latestSessionStartLBA = 0
        media.latestSessionLastRecordedLBA = nil
        media.appendBaseline = nil
        media.usesRawSessionReader = false
        media.usesUDFSessionReader = false
        media.finderMountedOlderSession = false
        media.rawSessionEntryTotalCount = nil
        guard !input.isBlank else { return media }

        let tracks = input.tracks.filter { $0.lifecycleState != .blankWritable }
        let grouped = Dictionary(grouping: tracks, by: \.sessionNumber)
        let sessions = grouped.keys.sorted(by: >).compactMap { grouped[$0]?.sorted { $0.startLBA < $1.startLBA } }
        guard let latest = sessions.first?.first else {
            // Single-session mounted media remains usable when the drive does not expose track descriptors.
            guard input.sessionCount <= 1, input.trackCount <= 1 else {
                media.latestSessionReadFailed = true
                return media
            }
            if input.blocksUsed > 0 {
                let bound = input.blocksUsed - 1
                let ranges: [ClosedRange<UInt64>] = [0...bound]
                let candidate = probeSession(backend: backend, ranges: ranges, start: 0, end: bound,
                    firstEnd: bound, isOpenPacket: false, allowMountedFallback: input.volumePath != nil && !input.isAppendable)
                if let candidate {
                    install(candidate, in: &media, mountedAvailable: input.volumePath != nil)
                    media.latestSessionLastRecordedLBA = candidate.udf?.vatICBLBA ?? bound
                    if candidate.udf?.vatRecoveredFromOlderSnapshot == true { media.latestSessionReadFailed = true }
                    return media
                }
            }
            media.latestSessionReadFailed = input.volumePath == nil || (input.isAppendable && input.sessionCount > 0)
            return media
        }

        media.latestSessionStartLBA = latest.startLBA
        media.latestSessionLastRecordedLBA = sessions.first?.last?.closedRecordedEndLBA
        var skipped: [SkippedSessionAssessment] = []
        let provenRanges = recordedRanges(from: input.tracks, through: UInt64.max)
        let blankSessions = input.tracks.filter { $0.lifecycleState == .blankWritable }.map(\.sessionNumber)
        let expectedFromBlank = blankSessions.max().flatMap { $0 > 1 ? $0 - 1 : nil } ?? 0
        let expectedFromDR = (input.sessionCount > latest.sessionNumber && !blankSessions.contains(input.sessionCount))
            ? input.sessionCount
            : 0
        var expectedSession = max(latest.sessionNumber, max(expectedFromBlank, expectedFromDR))
        let maxTrackNumber = input.tracks.map(\.trackNumber).max() ?? 0
        let listedTrackNumbers = Set(input.tracks.map(\.trackNumber))
        let hasDuplicateTrackNumbers = listedTrackNumbers.count != input.tracks.count
        let hasMissingTrackNumbers = maxTrackNumber <= 0 || listedTrackNumbers.min() != 1
            || maxTrackNumber != listedTrackNumbers.count
        let recordedSessionNumbers = Set(tracks.map(\.sessionNumber))
        let hasMissingIntermediateSession = latest.sessionNumber <= 0 || recordedSessionNumbers.min() != 1
            || recordedSessionNumbers.count != latest.sessionNumber
        let hasUnlistedTracks = input.trackCount > 0 && input.trackCount > input.tracks.count
        let hasUnknownTracks = input.tracks.contains { $0.lifecycleState == .unknown }
        let hasTrackAccountingGap = hasDuplicateTrackNumbers || hasMissingTrackNumbers
            || hasMissingIntermediateSession || hasUnlistedTracks || hasUnknownTracks
        var exhausted = false
        for session in sessions.prefix(9) {
            guard let first = session.first, let last = session.last else { continue }
            while expectedSession > first.sessionNumber, skipped.count < 9 {
                skipped.append(SkippedSessionAssessment(
                    sessionNumber: expectedSession, trackNumbers: [], startLBA: 0, endLBA: 0,
                    evidence: .inconclusiveMissing, detail: L10n.tr("recovery.detail.missing_track_range")
                ))
                expectedSession -= 1
            }
            if skipped.isEmpty && hasTrackAccountingGap {
                skipped.append(SkippedSessionAssessment(
                    sessionNumber: max(expectedSession, first.sessionNumber), trackNumbers: [], startLBA: 0, endLBA: 0,
                    evidence: .inconclusiveMissing, detail: L10n.tr("recovery.detail.track_gap")
                ))
            }
            exhausted = exhausted || expectedSession > first.sessionNumber
            expectedSession = first.sessionNumber > 0 ? first.sessionNumber - 1 : 0
            let openPacket = session.count == 1 && first.lifecycleState == .openRecorded
            let closed = session.allSatisfy { $0.lifecycleState == .closed }
            let canInferNormalEnd = skipped.isEmpty && sessions.count == 1
            let end = last.closedRecordedEndLBA
                ?? (openPacket ? last.nextWritableAddress.map { $0 - 1 } : nil)
                ?? (closed && canInferNormalEnd && last.lastRecordedAddress == nil ? last.endOfTrackLBA : nil)
            let ranges: [ClosedRange<UInt64>]
            if let end, canInferNormalEnd {
                ranges = recordedRanges(from: input.tracks, through: end, allowInferredEnd: true)
            } else if let end {
                ranges = provenRanges.filter { $0.lowerBound <= end }.map { $0.lowerBound...min(end, $0.upperBound) }
            } else {
                ranges = []
            }
            let readAudit = SessionReadAudit(backend: backend)

            if (closed || openPacket), let end, end >= first.startLBA,
               let candidate = probeSession(backend: readAudit, ranges: ranges, start: first.startLBA, end: end,
                                            firstEnd: ranges.first(where: { $0.lowerBound == 0 })?.upperBound,
                                            isOpenPacket: openPacket, allowMountedFallback: closed && canInferNormalEnd
                                                && input.volumePath != nil && !input.isAppendable) {
                let staleVAT = candidate.udf?.vatRecoveredFromOlderSnapshot == true
                // A generic image reader has no proof that a long zero run is track padding.
                // Only promote a verified latest DVD+R session, never a recovered older session.
                let padding = staleVAT && skipped.isEmpty && closed && session.count == 1
                    && !candidate.analysis.hasISO9660 && !candidate.session1BridgeUnverified
                    && !readAudit.readFailed(in: first.startLBA...end)
                    && UDFSessionReader.confirmClosedPadding(candidate.udf, media: input, track: last, end: end,
                        backend: RecordedSectorBackend(base: readAudit, ranges: ranges))
                if skipped.isEmpty && (!staleVAT || padding) {
                    install(candidate, in: &media, mountedAvailable: input.volumePath != nil)
                    if candidate.udf != nil { media.appendBaseline = candidate.content }
                    media.latestSessionLastRecordedLBA = candidate.udf?.vatICBLBA ?? end
                    return media
                }

                if staleVAT, let pin = candidate.udf?.vatICBLBA, pin < end {
                    let evidence: DiscSessionFailureEvidence
                    if readAudit.readFailed(in: (pin + 1)...end) {
                        evidence = .readIOError
                    } else if last.verifiedLastRecordedLBA == end, pin >= last.startLBA {
                        evidence = UDFSessionReader.assessFailedUDFSession(backend: backend, startLBA: pin + 1,
                            endLBA: end, allowVolumeRecognitionSequence: false)
                    } else {
                        evidence = .inconclusiveMissing
                    }
                    skipped.append(SkippedSessionAssessment(
                        sessionNumber: first.sessionNumber, trackNumbers: [last.trackNumber], startLBA: pin + 1,
                        endLBA: end, evidence: evidence, detail: L10n.tr("recovery.detail.trailing_after_vat")
                    ))
                }
                if let content = candidate.content {
                    install(candidate, in: &media)
                    media.latestSessionReadFailed = true
                    media.finderMountedOlderSession = false
                    let udfRange = candidate.udf.map {
                        UInt64($0.partitionStartLBA)..<(UInt64($0.partitionStartLBA) + UInt64($0.partitionLengthBlocks))
                    }
                    var recovery = DiscRecoverySessionInfo(
                        filesystemKind: candidate.udf != nil ? .udfVAT : .iso9660,
                        skippedSessions: skipped,
                        baseline: DiscRecoveryBaselineFingerprint(recoveredSessionNumber: first.sessionNumber,
                            recoveredSessionStartLBA: first.startLBA,
                            recoveredLastRecordedLBA: candidate.udf?.vatICBLBA ?? end, content: content),
                        recoveredVolumeName: candidate.volumeName, recoveredEntryCount: candidate.entryCount,
                        recoveredFromOpenPacketTrack: openPacket && staleVAT,
                        strategy: .readOnlyOnly(reason: "尚未复核原地续写条件。"), searchExhausted: exhausted,
                        failureSummary: L10n.fmt("recovery.failure_summary_format", Int64(latest.sessionNumber), Int64(first.sessionNumber))
                    )
                    recovery.strategy = StagingPlanner.resolveRevivalStrategy(
                        media: media, recovery: recovery, canWriteDrive: canWriteDrive, hasXorriso: hasXorriso,
                        udfPartitionRange: udfRange, isoRecoveryWritable: candidate.iso?.writable == true
                    )
                    if candidate.udf?.metadataPartitionRef != nil {
                        recovery.strategy = .readOnlyOnly(reason: "当前版本无法在 UDF Metadata 分区上安全续写。")
                    }
                    if candidate.analysis.hasISO9660 && candidate.analysis.hasUDF {
                        recovery.strategy = .readOnlyOnly(reason: "ISO + UDF Bridge 混合光盘在恢复态仅支持只读。")
                    } else if candidate.session1BridgeUnverified {
                        recovery.strategy = .readOnlyOnly(reason: "无法完整读取首区段描述符以排除 ISO + UDF 混合格式，恢复态仅支持只读。")
                    }
                    media.recoveryInfo = recovery
                    return media
                }
            }
            skipped.append(assess(session: session, backend: readAudit, ranges: provenRanges))
        }

        media.latestSessionReadFailed = true
        return media
    }

    /// Ranges used by raw readers can include old recorded tracks referenced by a newer filesystem.
    package static func recordedRanges(
        from tracks: [TrackInfo], through upperBound: UInt64, allowInferredEnd: Bool = false
    ) -> [ClosedRange<UInt64>] {
        let ordered = tracks.sorted { $0.startLBA < $1.startLBA }
        return ordered.enumerated().compactMap { index, track in
            guard track.lifecycleState == .closed || track.lifecycleState == .openRecorded,
                  track.startLBA <= upperBound else { return nil }
            let inferredEnd: UInt64?
            if track.lifecycleState == .openRecorded {
                inferredEnd = track.nextWritableAddress.map { min($0 - 1, track.endOfTrackLBA ?? UInt64.max) }
            } else {
                inferredEnd = (allowInferredEnd && track.lastRecordedAddress == nil) ? track.endOfTrackLBA : nil
            }
            guard let end = track.closedRecordedEndLBA ?? inferredEnd, end >= track.startLBA,
                  index + 1 == ordered.count || end < ordered[index + 1].startLBA else { return nil }
            return track.startLBA...min(end, upperBound)
        }
    }

    private struct SessionProbe {
        let analysis: OpticalFormatAnalysis
        let entries: [DiscFileEntry]
        let entryCount: Int
        let volumeName: String?
        var udf: UDFVolumeInfo?
        var iso: ISORecoveryBaseline?
        var requiresMountedSource = false
        var missingRootEntries = false
        var session1BridgeUnverified = false

        var content: DiscRecoveryBaselineContent? {
            if let udf, let lba = udf.vatICBLBA, let pbn = udf.vatICBPBN,
               let icbHash = udf.vatICBSectorSHA256, let payloadHash = udf.vatPayloadSHA256 {
                return .udfVAT(pinnedVATLBA: lba, vatICBPBN: pbn, vatICBSectorSHA256: icbHash,
                    vatPayloadSHA256: payloadHash, udfRevision: udf.udfRevision,
                    tagSerialNumber: udf.tagSerialNumber, vatIsUDF200: udf.vatIsUDF200,
                    vdsTagSerialConsistent: udf.vdsTagSerialConsistent)
            }
            return iso?.content
        }
    }

    private static func probeSession(
        backend: any UDFBlockReadable, ranges: [ClosedRange<UInt64>], start: UInt64, end: UInt64,
        firstEnd: UInt64?, isOpenPacket: Bool, allowMountedFallback: Bool
    ) -> SessionProbe? {
        guard let headerEnd = ranges.first(where: { $0.lowerBound == start })?.upperBound else { return nil }
        let bounded = RecordedSectorBackend(base: backend, ranges: ranges)
        var analysis = OpticalFormatInspector.inspect(
            totalSize: 0, sessionStartLBA: start, maxReadableLBA: headerEnd,
            allowSession1Anchor: isOpenPacket,
            readSector: { try? bounded.readAlignedSectors(lba: $0, count: $1) }
        )
        if analysis.hasUDFVAT || (analysis.hasUDF && !analysis.hasISO9660) || isOpenPacket {
            do {
                let result = try UDFSessionReader.listEntries(backend: bounded, sessionStartLBA: start,
                lastRecordedLBA: end, allowSession1Anchor: isOpenPacket)
                analysis.hasUDF = true
                analysis.hasUDFVAT = result.info.hasVirtualPartition
                analysis.udfLabel = result.info.volumeName
                analysis.udfVersion = result.info.revisionString
                var session1BridgeUnverified = false
                if start > 0, !analysis.hasISO9660 {
                    if let firstEnd, firstEnd >= 16 {
                        let s1 = OpticalFormatInspector.inspectWithDescriptorStatus(
                            totalSize: 0, sessionStartLBA: 0, maxReadableLBA: firstEnd,
                            allowSession1Anchor: false,
                            readSector: { try? bounded.readAlignedSectors(lba: $0, count: $1) }
                        )
                        if s1.analysis.hasISO9660 {
                            analysis.hasISO9660 = true
                        } else if s1.descriptorScanIncomplete {
                            session1BridgeUnverified = true
                        }
                    } else {
                        session1BridgeUnverified = true
                    }
                }
                let entries = result.entries.prefix(300).map { BurnEngine.discFileEntry(from: $0) }
                return SessionProbe(analysis: analysis, entries: entries, entryCount: result.entries.count,
                                    volumeName: result.info.volumeName, udf: result.info,
                                    session1BridgeUnverified: session1BridgeUnverified)
            } catch let error as MissingUDFRootEntries {
                analysis.inspectionError = error.localizedDescription
                return SessionProbe(analysis: analysis, entries: [], entryCount: 0,
                                    volumeName: analysis.udfLabel, missingRootEntries: true)
            } catch {
                // Other formats may still provide a readable session below.
            }
        }
        if analysis.hasISO9660, !analysis.hasUDFVAT, !isOpenPacket,
           let iso = try? ISOSessionReader.recoveryBaseline(backend: bounded, startLBA: start, endLBA: headerEnd,
               firstSessionEndLBA: firstEnd, recordedRanges: ranges) {
            return SessionProbe(analysis: analysis, entries: iso.listing.entries,
                                entryCount: iso.listing.totalEntryCount, volumeName: iso.listing.volumeLabel, iso: iso)
        }
        if allowMountedFallback, !analysis.hasISO9660, !analysis.hasUDF {
            return SessionProbe(analysis: analysis, entries: [], entryCount: 0, volumeName: nil,
                                requiresMountedSource: true)
        }
        return nil
    }

    private static func install(_ candidate: SessionProbe, in media: inout MediaInfo, mountedAvailable: Bool = false) {
        media.formatAnalysis = candidate.analysis
        if candidate.missingRootEntries {
            media.latestSessionReadFailed = true
            return
        }
        media.existingFiles = candidate.entries
        media.rawSessionEntryTotalCount = candidate.entryCount
        let mountedUDF = mountedAvailable && candidate.udf != nil && !candidate.analysis.hasUDFVAT
        media.usesRawSessionReader = !candidate.requiresMountedSource && !mountedUDF
        media.usesUDFSessionReader = media.usesRawSessionReader && candidate.udf != nil
    }

    private final class SessionReadAudit: UDFBlockReadable {
        private let backend: any UDFBlockReadable
        private var failedRanges: [ClosedRange<UInt64>] = []
        var sectorSize: Int { backend.sectorSize }
        var totalSectorsIfRegularFile: UInt64? { backend.totalSectorsIfRegularFile }

        init(backend: any UDFBlockReadable) { self.backend = backend }

        func readAlignedSectors(lba: UInt64, count: Int) throws -> Data {
            do {
                let data = try backend.readAlignedSectors(lba: lba, count: count)
                guard data.count == count * sectorSize else { throw BurnEngineError.multiSessionOffsetsUnavailable }
                return data
            } catch {
                failedRanges.append(lba...(lba + UInt64(count - 1)))
                throw error
            }
        }

        func readFailed(in range: ClosedRange<UInt64>) -> Bool {
            failedRanges.contains { $0.overlaps(range) }
        }
    }

    private static func assess(
        session: [TrackInfo], backend: SessionReadAudit, ranges: [ClosedRange<UInt64>]
    ) -> SkippedSessionAssessment {
        let first = session[0]
        let evidence: DiscSessionFailureEvidence
        if session.count == 1, first.lifecycleState == .damagedUnclosed {
            evidence = .mmcDamagedTrack
        } else {
            var failures = Set<DiscSessionFailureEvidence>()
            for track in session {
                guard track.lifecycleState == .closed || track.lifecycleState == .openRecorded,
                      let end = track.closedRecordedEndLBA,
                      ranges.contains(where: { $0.lowerBound == track.startLBA && $0.upperBound >= end }) else {
                    failures.insert(.inconclusiveMissing)
                    continue
                }
                if backend.readFailed(in: track.startLBA...end) {
                    failures.insert(.readIOError)
                    break
                }
                let verdict = UDFSessionReader.assessFailedUDFSession(
                    backend: backend, startLBA: track.startLBA, endLBA: end
                )
                failures.insert(verdict)
                if verdict == .readIOError { break }
            }
            evidence = [.readIOError, .unsupportedStructure, .inconclusiveMissing, .emptyOrCorruptVerified]
                .first(where: { failures.contains($0) }) ?? .inconclusiveMissing
        }
        let detail: String
        switch evidence {
        case .mmcDamagedTrack: detail = L10n.tr("recovery.detail.mmc_damaged")
        case .emptyOrCorruptVerified: detail = L10n.tr("recovery.detail.empty_or_corrupt")
        case .readIOError: detail = L10n.tr("recovery.detail.read_io_error")
        case .unsupportedStructure: detail = L10n.tr("recovery.detail.unsupported_structure")
        case .inconclusiveMissing: detail = L10n.tr("recovery.detail.inconclusive")
        }
        return SkippedSessionAssessment(
            sessionNumber: first.sessionNumber, trackNumbers: session.map(\.trackNumber), startLBA: first.startLBA,
            endLBA: session.last?.closedRecordedEndLBA ?? session.last?.startLBA ?? first.startLBA,
            evidence: evidence, detail: detail
        )
    }

    /// Read the kernel's mount table without issuing a synchronous statfs on a
    /// potentially dead USB device. Only an exact mount point may match.
    package static func mountedReadOnly(path: String, disk: String?) -> Bool? {
        cachedMount(path: path, disk: disk)?.readOnly
    }

    package static func availableVolumeBytes(_ mount: statfs) -> UInt64? {
        guard let size = UInt64(exactly: mount.f_bsize), size > 0,
              let blocks = UInt64(exactly: mount.f_bavail), blocks <= UInt64.max / size,
              mount.f_blocks > 0, mount.f_bavail <= mount.f_blocks else { return nil }
        return blocks * size
    }

    private static func cachedMount(path: String, disk: String?) -> (readOnly: Bool, available: UInt64?)? {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0, count < 16_384 else { return nil }
        var mounts = Array(repeating: statfs(), count: Int(count) + 8)
        let bytes = Int32(mounts.count * MemoryLayout<statfs>.stride)
        let actual = getfsstat(&mounts, bytes, MNT_NOWAIT)
        guard actual > 0, actual <= mounts.count else { return nil }
        func name<T>(_ field: T) -> String? {
            withUnsafeBytes(of: field) { String(bytes: $0.prefix { $0 != 0 }, encoding: .utf8) }
        }
        for mount in mounts.prefix(Int(actual)) where name(mount.f_mntonname) == path {
            if let disk {
                guard let from = name(mount.f_mntfromname), matchesMount(source: from, disk: disk) else { return nil }
            }
            return (mount.f_flags & UInt32(MNT_RDONLY) != 0, availableVolumeBytes(mount))
        }
        return nil
    }

    package static func matchesMount(source: String, disk: String) -> Bool {
        guard !disk.isEmpty, source.hasPrefix("/dev/" + disk) else { return false }
        let suffix = source.dropFirst(5 + disk.count)
        // DiscRecording may identify the whole disc while DA mounts a slice.
        return suffix.isEmpty || (suffix.first == "s" && suffix.count > 1 &&
            suffix.dropFirst().utf8.allSatisfy { (48...57).contains($0) })
    }

    public static func volumeIsReadOnly(_ url: URL) -> Bool? {
        mountedReadOnly(path: url.path, disk: nil)
    }

    public static func hasCurrentMount(_ drive: DriveInfo) -> Bool {
        guard let path = drive.media.volumePath, let disk = drive.media.bsdName,
              let expected = drive.media.registryEntryID, expected != 0,
              mountedReadOnly(path: path, disk: disk) != nil else { return false }
        return registryEntryID(forBSDName: disk, inDrive: drive.id) == expected
    }

    package static func applyMountedDirectory(at url: URL, to media: inout MediaInfo) {
        do {
            let mounted = try checkedVolumeEntries(at: url)
            if media.usesRawSessionReader {
                let mountedNames = Set(mounted.map { "\($0.name)|\($0.isDirectory)|\($0.sizeBytes)" })
                let rawNames = Set(media.existingFiles.map { "\($0.name)|\($0.isDirectory)|\($0.sizeBytes)" })
                media.finderMountedOlderSession = media.latestSessionStartLBA > 0
                    && media.rawSessionEntryTotalCount == media.existingFiles.count
                    && mountedNames != rawNames
            } else {
                media.existingFiles = mounted
            }
        } catch {
            guard !media.usesRawSessionReader else { return }
            media.latestSessionReadFailed = true
            var analysis = media.formatAnalysis ?? OpticalFormatAnalysis()
            analysis.inspectionError = L10n.tr("error.scanner.open_dir_failed")
            media.formatAnalysis = analysis
        }
    }

    /// Bounded directory listing that stops immediately at `limit` entries (does not read entire huge directories).
    public static func listVolumeEntries(at volumeURL: URL, relativeBase: String = "", limit: Int = 300) -> [DiscFileEntry] {
        (try? checkedVolumeEntries(at: volumeURL, relativeBase: relativeBase, limit: limit)) ?? []
    }

    static func checkedVolumeEntries(at volumeURL: URL, relativeBase: String = "", limit: Int = 300,
                                     cancel: OperationCancelHandle? = nil) throws -> [DiscFileEntry] {
        if cancel?.isCancelled == true { throw BurnEngineError.cancelled }
        guard limit > 0 else { return [] }
        let fm = FileManager.default
        var listingError: Error?
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .fileIdentifierKey]
        guard let enumerator = fm.enumerator(
            at: volumeURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants],
            errorHandler: { _, error in
                listingError = error
                return false
            }
        ) else {
            throw CocoaError(.fileReadUnknown)
        }

        var entries: [DiscFileEntry] = []
        entries.reserveCapacity(min(limit, 64))
        for case let url as URL in enumerator {
            if cancel?.isCancelled == true { throw BurnEngineError.cancelled }
            let values = try url.resourceValues(forKeys: keys)
            let isDir = values.isDirectory ?? false
            let size = UInt64(max(values.fileSize ?? 0, 0))
            let name = url.lastPathComponent
            let rel = relativeBase.isEmpty ? name : "\(relativeBase)/\(name)"
            entries.append(
                DiscFileEntry(
                    name: name,
                    relativePath: rel,
                    isDirectory: isDir,
                    sizeBytes: isDir ? 0 : size,
                    modifiedAt: values.contentModificationDate,
                    mountedFileID: values.fileIdentifier
                )
            )
            if entries.count >= limit { break }
        }
        if let listingError { throw listingError }
        return entries.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory && !$1.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// Parses `drutil trackinfo` output into structured track & LBA descriptors
    /// (needed for exact multi-session `-C prevStart,nextWritable` offsets).
    /// Supports both the native macOS `drutil` format (`Track N info:`, `trackNumber:`, `sessionNumber:`,
    /// `trackStartAddress:`, `nextWritableAddress: N (valid|not valid)`, `trackSize:`) and legacy spaced labels.
    public static func parseDrutilTrackInfo(_ output: String) -> [TrackInfo] {
        var tracks: [TrackInfo] = []
        var currentTrack: Int?
        var currentSession: Int = 1
        var currentStart: UInt64 = 0
        var currentSize: UInt64 = 0
        var currentNextWritable: UInt64?
        var nextWritableIsValid: Bool?
        var currentLastRecorded: UInt64?
        var lastRecordedIsValid: Bool?
        var damage: Bool?
        var blank: Bool?
        var malformed = false
        var seen = Set<String>()
        let maxLBA = UInt64(UInt32.max)

        func flush() {
            guard let trackNo = currentTrack else { return }
            let nextWritable = nextWritableIsValid == false ? nil : currentNextWritable
            let lastRecorded = lastRecordedIsValid == false ? nil : currentLastRecorded
            guard (1...Int(UInt16.max)).contains(trackNo), (1...Int(UInt16.max)).contains(currentSession),
                  currentStart <= maxLBA, currentSize <= maxLBA + 1 - currentStart,
                  (nextWritable ?? 0) <= maxLBA, (lastRecorded ?? 0) <= maxLBA,
                  seen.insert("\(currentSession)-\(trackNo)").inserted else {
                malformed = true
                return
            }
            tracks.append(
                TrackInfo(
                    sessionNumber: currentSession,
                    trackNumber: trackNo,
                    startLBA: currentStart,
                    trackSizeBlocks: currentSize,
                    nextWritableAddress: nextWritable,
                    lastRecordedAddress: lastRecorded,
                    isOpen: nextWritableIsValid == true || nextWritable != nil,
                    isDamaged: damage == true, isBlankTrack: blank == true,
                    damageKnown: damage != nil, blankKnown: blank != nil
                )
            )
        }

        func startNewTrack(_ trackNo: Int?, session: Int = 1) {
            flush()
            if trackNo == nil { malformed = true }
            currentTrack = trackNo
            currentSession = session
            currentStart = 0
            currentSize = 0
            currentNextWritable = nil
            nextWritableIsValid = nil
            currentLastRecorded = nil
            lastRecordedIsValid = nil
            damage = nil
            blank = nil
        }

        for rawLine in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            // Native macOS `/usr/bin/drutil trackinfo` block header: "Track 1 info:"
            if let match = firstRegexMatch(line, pattern: #"(?i)^Track\s+(\d+)\s+info\s*:"#) {
                startNewTrack(Int(match[1]))
                continue
            }

            // Alternate header: "Track 1: Session 1"
            if let match = firstRegexMatch(line, pattern: #"(?i)^Track\s+(\d+)\s*:\s*Session\s+(\d+)"#) {
                startNewTrack(Int(match[1]), session: Int(match[2]) ?? 0)
                continue
            }

            // "trackNumber: 1" or "Track Number: 1" (updates current block if already opened by "Track 1 info:")
            if let match = firstRegexMatch(line, pattern: #"(?i)^Track\s*Number\s*:\s*(\d+)"#) {
                guard let trackNo = Int(match[1]) else { return [] }
                if currentTrack == nil {
                    startNewTrack(trackNo)
                } else if currentTrack != trackNo {
                    startNewTrack(trackNo)
                }
                continue
            }

            if let match = firstRegexMatch(line, pattern: #"(?i)^Session\s*Number\s*:\s*(\d+)"#) {
                guard let session = Int(match[1]) else { return [] }
                currentSession = session
            } else if let match = firstRegexMatch(line, pattern: #"(?i)^Track\s*Start\s*Address\s*:\s*(0x[0-9a-fA-F]+|\d+)"#) {
                guard let value = parseIntegerToken(match[1]) else { return [] }
                currentStart = value
            } else if let match = firstRegexMatch(line, pattern: #"(?i)^Track\s*Size\s*:\s*(0x[0-9a-fA-F]+|\d+)"#) {
                guard let value = parseIntegerToken(match[1]) else { return [] }
                currentSize = value
            } else if let match = firstRegexMatch(
                line,
                pattern: #"(?i)^Next\s*Writable\s*Address\s*:\s*(0x[0-9a-fA-F]+|\d+)(?:\s*\(\s*(valid|not\s+valid)\s*\))?"#
            ) {
                guard let value = parseIntegerToken(match[1]) else { return [] }
                currentNextWritable = value
                if match.count > 2 {
                    let validity = match[2].lowercased()
                    nextWritableIsValid = (validity == "valid")
                }
            } else if let match = firstRegexMatch(line, pattern: #"(?i)^Next\s*Writable\s*Address\s*Valid\s*:\s*(yes|no|true|false|[01])"#) {
                nextWritableIsValid = ["yes", "true", "1"].contains(match[1].lowercased())
            } else if let match = firstRegexMatch(
                line,
                pattern: #"(?i)^Last\s*Recorded\s*Address\s*:\s*(0x[0-9a-fA-F]+|\d+)(?:\s*\(\s*(valid|not\s+valid)\s*\))?"#
            ) {
                guard let value = parseIntegerToken(match[1]) else { return [] }
                currentLastRecorded = value
                if match.count > 2 {
                    let validity = match[2].lowercased()
                    lastRecordedIsValid = (validity == "valid")
                }
            } else if let match = firstRegexMatch(line, pattern: #"(?i)^Last\s*Recorded\s*Address\s*Valid\s*:\s*(yes|no|true|false|[01])"#) {
                lastRecordedIsValid = ["yes", "true", "1"].contains(match[1].lowercased())
            } else if let match = firstRegexMatch(line, pattern: #"(?i)^(damage|blank)\s*:\s*(yes|no|true|false|[01])\b"#) {
                let value = ["yes", "true", "1"].contains(match[2].lowercased())
                if match[1].lowercased() == "damage" { damage = value } else { blank = value }
            }
        }
        flush()
        return malformed ? [] : tracks
    }

    static func queryTracks(forDriveID driveID: String, drutilPath: String?, cancelHandle: OperationCancelHandle? = nil) -> [TrackInfo] {
        guard let drutilPath else { return [] }
        let drDevices = (DRDevice.devices() ?? []).compactMap { $0 as? DRDevice }
        for (index, device) in drDevices.enumerated() where device.isValid() {
            let info = device.info() as? [String: Any] ?? [:]
            let path = info[DRDeviceIORegistryEntryPathKey] as? String
            let entry = path.map { IORegistryEntryFromPath(kIOMainPortDefault, $0) } ?? 0
            defer { if entry != 0 { IOObjectRelease(entry) } }
            let registryID = entry == 0 ? nil : Registry.opticalDriveID(entry) ?? Registry.id(entry)
            let id = registryID.map(String.init) ?? path ?? "DiscRecording-\(index)"
            if id == driveID || path == driveID {
                return queryDrutilTrackInfo(drutilPath: drutilPath, driveIndex: index + 1, cancelHandle: cancelHandle)
            }
        }
        return []
    }

    private static func queryDrutilTrackInfo(
        drutilPath: String,
        driveIndex: Int,
        cancelHandle: OperationCancelHandle? = nil
    ) -> [TrackInfo] {
        guard let result = try? SubprocessTracker.shared.runSync(
            executablePath: drutilPath,
            arguments: ["-drive", "\(driveIndex)", "trackinfo"],
            timeoutSeconds: 8.0,
            captureStdout: true,
            captureStderr: false,
            maxOutputBytes: 512 * 1024,
            cancelHandle: cancelHandle
        ), !result.timedOut, !result.cancelled, result.terminationStatus == 0 else {
            return []
        }
        return parseDrutilTrackInfo(String(decoding: result.stdout, as: UTF8.self))
    }

    private static func firstRegexMatch(_ text: String, pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        var groups: [String] = []
        for idx in 0..<match.numberOfRanges {
            let r = match.range(at: idx)
            if r.location != NSNotFound, let swiftRange = Range(r, in: text) {
                groups.append(String(text[swiftRange]))
            }
        }
        return groups
    }

    private static func parseIntegerToken(_ token: String) -> UInt64? {
        if token.lowercased().hasPrefix("0x") {
            return UInt64(token.dropFirst(2), radix: 16)
        }
        return UInt64(token)
    }

    static func discLabel(_ disc: [String: Any]) -> String? {
        let type = disc[DRDeviceMediaTypeKey] as? String
        switch type {
        case DRDeviceMediaTypeCDROM: return "CD-ROM"
        case DRDeviceMediaTypeCDR: return "CD-R"
        case DRDeviceMediaTypeCDRW: return "CD-RW"
        case DRDeviceMediaTypeDVDROM: return "DVD-ROM"
        case DRDeviceMediaTypeDVDRAM: return "DVD-RAM"
        case DRDeviceMediaTypeDVDR: return "DVD-R"
        case DRDeviceMediaTypeDVDRDualLayer: return "DVD-R DL"
        case DRDeviceMediaTypeDVDRW: return "DVD-RW"
        case DRDeviceMediaTypeDVDRWDualLayer: return "DVD-RW DL"
        case DRDeviceMediaTypeDVDPlusR: return "DVD+R"
        case DRDeviceMediaTypeDVDPlusRDoubleLayer: return "DVD+R DL"
        case DRDeviceMediaTypeDVDPlusRW: return "DVD+RW"
        case DRDeviceMediaTypeDVDPlusRWDoubleLayer: return "DVD+RW DL"
        case DRDeviceMediaTypeBDROM: return "BD-ROM"
        case DRDeviceMediaTypeBDR: return "BD-R"
        case DRDeviceMediaTypeBDRE: return "BD-RE"
        default:
            let cls = discClass(disc)
            return cls == .unknown ? nil : cls.rawValue
        }
    }

    private static func discClass(_ disc: [String: Any]) -> OpticalMediaClass {
        switch disc[DRDeviceMediaClassKey] as? String {
        case DRDeviceMediaClassCD: return .cd
        case DRDeviceMediaClassDVD: return .dvd
        case DRDeviceMediaClassBD: return .bluRay
        default: return .unknown
        }
    }

    package static func readMedia(from status: [String: Any]) -> MediaInfo {
        let state: MediaPresenceState
        switch status[DRDeviceMediaStateKey] as? String {
        case DRDeviceMediaStateNone: state = .none
        case DRDeviceMediaStateInTransition: state = .inTransition
        case DRDeviceMediaStateMediaPresent: state = .present
        default: state = .unknown
        }
        guard state == .present else { return MediaInfo(state: state) }

        guard let disc = status[DRDeviceMediaInfoKey] as? [String: Any], !disc.isEmpty else {
            return MediaInfo(state: .unknown)
        }
        // Invalid, negative and fractional status values can appear during a disconnect.
        // Never reinterpret them as large unsigned capacities or a writable empty disc.
        func count(_ key: String, maximum: UInt64 = UInt64(UInt32.max) + 1) -> UInt64? {
            guard let raw = disc[key] else { return 0 }
            guard let number = raw as? NSNumber, let n = UInt64(exactly: number.doubleValue),
                  n <= maximum else { return nil }
            return n
        }
        guard let used = count(DRDeviceMediaBlocksUsedKey),
              let free = count(DRDeviceMediaBlocksFreeKey),
              let overwrite = count(DRDeviceMediaBlocksOverwritableKey),
              let sessions = count(DRDeviceMediaSessionCountKey, maximum: UInt64(UInt16.max)),
              let tracks = count(DRDeviceMediaTrackCountKey, maximum: UInt64(UInt16.max)) else {
            return MediaInfo(state: .unknown)
        }
        let bsdName = disc[DRDeviceMediaBSDNameKey] as? String
        return MediaInfo(
            state: state,
            mediaType: discLabel(disc),
            mediaClass: discClass(disc),
            isBlank: disc[DRDeviceMediaIsBlankKey] as? Bool ?? false,
            isAppendable: disc[DRDeviceMediaIsAppendableKey] as? Bool ?? false,
            isOverwritable: disc[DRDeviceMediaIsOverwritableKey] as? Bool ?? false,
            isErasable: disc[DRDeviceMediaIsErasableKey] as? Bool ?? false,
            isReserved: disc[DRDeviceMediaIsReservedKey] as? Bool ?? false,
            blocksUsed: used,
            blocksFree: free,
            blocksOverwritable: overwrite,
            sessionCount: Int(sessions),
            trackCount: Int(tracks),
            bsdName: bsdName,
            registryEntryID: bsdName.flatMap { registryEntryID(forBSDName: $0) }
        )
    }

    package static func burnSpeeds(from status: [String: Any]) -> [Double] {
        let media = status[DRDeviceMediaInfoKey] as? [String: Any]
        let speeds = media?[DRDeviceBurnSpeedsKey] ?? status[DRDeviceBurnSpeedsKey]
        return (speeds as? [NSNumber] ?? []).map(\.doubleValue).filter {
            $0.isFinite && $0 > 0 && $0 <= Double(UInt32.max)
        }
    }

    static func registryEntryID(forBSDName name: String, inDrive driveID: String? = nil) -> UInt64? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, name) else { return nil }
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        if let driveID, Registry.opticalDriveID(entry).map(String.init) != driveID { return nil }
        return Registry.id(entry)
    }

    /// An optical drive must have exactly one whole IOMedia for a live instance to be provable.
    public static func liveMediaRegistryID(forOpticalDriveRegistryID driveID: UInt64) -> UInt64? {
        try? checkedMediaRegistryID(forOpticalDriveRegistryID: driveID)
    }

    // During DRBurn the driver can detach IOMedia. Never treat an enumeration
    // failure or an ambiguous match as evidence of that expected absence.
    static func checkedMediaRegistryID(forOpticalDriveRegistryID driveID: UInt64) throws -> UInt64? {
        var ids = Set<UInt64>()
        var unidentified = false
        let error = Registry.visit("IOMedia") { entry in
            guard Registry.isWholeMedia(entry, inOpticalDrive: driveID) else { return }
            guard let id = Registry.id(entry), id != 0 else { unidentified = true; return }
            ids.insert(id)
        }
        guard error == nil, !unidentified, ids.count <= 1 else {
            throw BurnEngineError.mediaChanged(technicalDetail: "无法唯一确定光驱中的 IOMedia。")
        }
        return ids.first
    }

    static func opticalDriveRegistryID(for device: DRDevice) -> UInt64? {
        guard let path = device.info()[DRDeviceIORegistryEntryPathKey] as? String else { return nil }
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, path)
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        return Registry.opticalDriveID(entry) ?? Registry.id(entry)
    }

    static func findDRDevice(matchingDriveID driveID: String) -> DRDevice? {
        let drDevices = (DRDevice.devices() ?? []).compactMap { $0 as? DRDevice }
        for (index, device) in drDevices.enumerated() where device.isValid() {
            let info = device.info() as? [String: Any] ?? [:]
            let path = info[DRDeviceIORegistryEntryPathKey] as? String
            let entry = path.map { IORegistryEntryFromPath(kIOMainPortDefault, $0) } ?? 0
            defer { if entry != 0 { IOObjectRelease(entry) } }
            let registryID = entry == 0 ? nil : Registry.opticalDriveID(entry) ?? Registry.id(entry)
            let id = registryID.map(String.init) ?? path ?? "DiscRecording-\(index)"
            if id == driveID || path == driveID {
                return device
            }
        }
        return nil
    }
}

/// Subscribes before unloading the volume, including changes that arrive while exclusive access is obtained.
final class OpticalMediaInstanceMonitor: @unchecked Sendable {
    private final class State {
        let driveID: UInt64
        let expectedID: UInt64
        var observedDifferentMedia = false

        init(driveID: UInt64, expectedID: UInt64) {
            self.driveID = driveID
            self.expectedID = expectedID
        }

        func drain(_ iterator: io_iterator_t) {
            while case let entry = IOIteratorNext(iterator), entry != 0 {
                if Registry.isWholeMedia(entry, inOpticalDrive: driveID), Registry.id(entry) != expectedID {
                    observedDifferentMedia = true
                }
                IOObjectRelease(entry)
            }
        }
    }

    private let queue = DispatchQueue(label: "DiscDeck.optical-media-instance")
    private let state: State
    private let port: IONotificationPortRef
    private let iterator: io_iterator_t

    init(driveID: UInt64, expectedID: UInt64) throws {
        let state = State(driveID: driveID, expectedID: expectedID)
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            throw BurnEngineError.mediaChanged(technicalDetail: "无法创建 IOMedia 连续性通知端口。")
        }
        var iterator: io_iterator_t = 0
        let result = IOServiceAddMatchingNotification(
            port, kIOFirstMatchNotification, IOServiceMatching("IOMedia"),
            { context, iterator in
                guard let context else { return }
                Unmanaged<State>.fromOpaque(context).takeUnretainedValue().drain(iterator)
            },
            Unmanaged.passUnretained(state).toOpaque(), &iterator
        )
        guard result == KERN_SUCCESS else {
            IONotificationPortDestroy(port)
            throw BurnEngineError.mediaChanged(technicalDetail: "无法注册 IOMedia 连续性监控（IOKit \(result)）。")
        }
        self.state = state
        self.port = port
        self.iterator = iterator
        state.drain(iterator)
        IONotificationPortSetDispatchQueue(port, queue)
    }

    var observedDifferentMedia: Bool {
        queue.sync {
            state.drain(iterator)
            return state.observedDifferentMedia
        }
    }

    deinit {
        IONotificationPortDestroy(port)
        queue.sync {}
        IOObjectRelease(iterator)
    }
}

/// Observes real-time optical drive connect / disconnect / media change notifications.
/// Filters unrelated internal/disk-image DiskArbitration churn and explicitly unregisters every DA callback on `stop()`.
public final class HardwareEventMonitor: NSObject, @unchecked Sendable {
    private var onChange: (@Sendable () -> Void)?
    private var onDisconnect: (@Sendable () -> Void)?
    private var onRelease: (@Sendable () -> Void)?
    private static let diskEventQueue = DispatchQueue(label: "io.github.cnmmg.discdeck.disk.events", qos: .utility)
    private struct DiskEvent: @unchecked Sendable { let disk: DADisk }
    private var notificationCenter: DRNotificationCenter?
    private var diskSession: DASession?

    private static let appearedCallback: DADiskAppearedCallback = { disk, context in
        HardwareEventMonitor.notify(disk, context: context)
    }

    private static let disappearedCallback: DADiskDisappearedCallback = { disk, context in
        HardwareEventMonitor.notify(disk, context: context)
    }

    private static let changedCallback: DADiskDescriptionChangedCallback = { disk, _, context in
        HardwareEventMonitor.notify(disk, context: context)
    }

    public func start(onDisconnect: (@Sendable () -> Void)? = nil,
                      onRelease: (@Sendable () -> Void)? = nil, onChange: @escaping @Sendable () -> Void) {
        guard self.onChange == nil else { return }
        self.onChange = onChange
        self.onDisconnect = onDisconnect
        self.onRelease = onRelease
        NotificationCenter.default.addObserver(self, selector: #selector(handleNotification(_:)),
            name: HardwareLifecycleNotifications.driveReleased, object: nil)
        let center = DRNotificationCenter.currentRunLoop()
        notificationCenter = center
        center?.addObserver(self, selector: #selector(handleNotification(_:)), name: NSNotification.Name.DRDeviceAppeared.rawValue, object: nil)
        center?.addObserver(self, selector: #selector(handleNotification(_:)), name: NSNotification.Name.DRDeviceDisappeared.rawValue, object: nil)
        center?.addObserver(self, selector: #selector(handleNotification(_:)), name: NSNotification.Name.DRDeviceStatusChanged.rawValue, object: nil)

        guard let session = DASessionCreate(kCFAllocatorDefault) else { return }
        diskSession = session
        let context = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskAppearedCallback(session, nil, Self.appearedCallback, context)
        DARegisterDiskDisappearedCallback(session, nil, Self.disappearedCallback, context)
        let volumeKeys = [kDADiskDescriptionVolumePathKey as String, kDADiskDescriptionVolumeNameKey as String] as CFArray
        DARegisterDiskDescriptionChangedCallback(session, nil, volumeKeys, Self.changedCallback, context)
        DASessionSetDispatchQueue(session, .main)
    }

    public func stop() {
        if let diskSession {
            let context = Unmanaged.passUnretained(self).toOpaque()
            DAUnregisterCallback(diskSession, unsafeBitCast(Self.appearedCallback, to: UnsafeMutableRawPointer.self), context)
            DAUnregisterCallback(diskSession, unsafeBitCast(Self.disappearedCallback, to: UnsafeMutableRawPointer.self), context)
            DAUnregisterCallback(diskSession, unsafeBitCast(Self.changedCallback, to: UnsafeMutableRawPointer.self), context)
            DASessionSetDispatchQueue(diskSession, nil)
        }
        diskSession = nil
        NotificationCenter.default.removeObserver(self, name: HardwareLifecycleNotifications.driveReleased, object: nil)
        notificationCenter?.removeObserver(self, name: NSNotification.Name.DRDeviceAppeared.rawValue, object: nil)
        notificationCenter?.removeObserver(self, name: NSNotification.Name.DRDeviceDisappeared.rawValue, object: nil)
        notificationCenter?.removeObserver(self, name: NSNotification.Name.DRDeviceStatusChanged.rawValue, object: nil)
        notificationCenter = nil
        onChange = nil
        onDisconnect = nil
        onRelease = nil
    }

    private static func isRelevantOpticalOrRemovableDisk(_ disk: DADisk) -> Bool {
        guard let desc = DADiskCopyDescription(disk) as? [String: Any] else {
            // Disk may already be gone during disappearance; let debounced scan confirm.
            return true
        }
        if let mediaKind = desc[kDADiskDescriptionMediaKindKey as String] as? String {
            if mediaKind.contains("CDMedia") || mediaKind.contains("DVDMedia") || mediaKind.contains("BDMedia") {
                return true
            }
        }
        if let volumeKind = (desc[kDADiskDescriptionVolumeKindKey as String] as? String)?.lowercased() {
            if volumeKind == "cd9660" || volumeKind == "udf" {
                return true
            }
        }
        if let proto = desc[kDADiskDescriptionDeviceProtocolKey as String] as? String,
           proto == "Disk Image" {
            return false
        }
        let isInternal = desc[kDADiskDescriptionDeviceInternalKey as String] as? Bool ?? false
        let isRemovable = desc[kDADiskDescriptionMediaRemovableKey as String] as? Bool ?? false
        let isEjectable = desc[kDADiskDescriptionMediaEjectableKey as String] as? Bool ?? false
        if isInternal && !isRemovable && !isEjectable {
            return false
        }
        return isRemovable || isEjectable
    }

    private static func notify(_ disk: DADisk, context: UnsafeMutableRawPointer?) {
        // Read the callback pointer only on its registration queue. The worker
        // holds a retained disk and closure, never the unretained session context.
        guard let context, let change = Unmanaged<HardwareEventMonitor>.fromOpaque(context)
            .takeUnretainedValue().onChange else { return }
        let event = DiskEvent(disk: disk)
        diskEventQueue.async {
            guard isRelevantOpticalOrRemovableDisk(event.disk) else { return }
            change()
        }
    }

    @objc private func handleNotification(_ notification: Notification) {
        if notification.name == HardwareLifecycleNotifications.driveReleased, let onRelease {
            onRelease()
            return
        }
        if notification.name == .DRDeviceDisappeared {
            HardwareScanner.invalidateProbeCache()
            onDisconnect?()
        }
        onChange?()
    }

    deinit {
        stop()
    }
}

private enum Registry {
    static func isWholeMedia(_ entry: io_registry_entry_t, inOpticalDrive driveID: UInt64) -> Bool {
        guard value(entry, "Whole") as? Bool == true else { return false }
        return firstAncestor(entry) { id($0) == driveID ? true : nil } ?? false
    }

    static func visit(_ service: String, _ body: (io_service_t) -> Void) -> kern_return_t? {
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(service), &iterator)
        guard result == KERN_SUCCESS else { return result }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            body(entry)
            IOObjectRelease(entry)
        }
        return nil
    }

    static func firstAncestor<Value>(
        _ entry: io_registry_entry_t,
        matching: (io_registry_entry_t) -> Value?
    ) -> Value? {
        var current = entry
        defer { if current != entry { IOObjectRelease(current) } }
        while true {
            if let match = matching(current) { return match }
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
            if current != entry { IOObjectRelease(current) }
            current = parent
        }
    }

    static func id(_ entry: io_registry_entry_t) -> UInt64? {
        var id: UInt64 = 0
        return IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS ? id : nil
    }

    static func name(_ entry: io_registry_entry_t) -> String? {
        var buffer = [CChar](repeating: 0, count: MemoryLayout<io_name_t>.size)
        guard IORegistryEntryGetName(entry, &buffer) == KERN_SUCCESS else { return nil }
        return String(decoding: buffer.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    static func value(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func number(_ entry: io_registry_entry_t, _ key: String) -> Int? {
        (value(entry, key) as? NSNumber)?.intValue
    }

    static func usbID(_ entry: io_registry_entry_t) -> UInt64? {
        firstAncestor(entry) { IOObjectConformsTo($0, "IOUSBHostDevice") == 0 ? nil : id($0) }
    }

    static func opticalDriveID(_ entry: io_registry_entry_t) -> UInt64? {
        let nubID = firstAncestor(entry) { ancestor -> UInt64? in
            guard IOObjectConformsTo(ancestor, "IOSCSIPeripheralDeviceNub") != 0,
                  number(ancestor, "Peripheral Device Type") == 5 else { return nil }
            return id(ancestor)
        }
        return nubID ?? firstAncestor(entry) { ancestor -> UInt64? in
            guard IOObjectConformsTo(ancestor, "IOSCSIPeripheralDeviceType05") != 0
                || IOObjectConformsTo(ancestor, "IOUserSCSIPeripheralDeviceType05") != 0 else { return nil }
            return id(ancestor)
        } ?? firstAncestor(entry) { IOObjectConformsTo($0, "IOCDBlockStorageDevice") == 0 ? nil : id($0) }
    }

    static func opticalMediaType(_ entry: io_registry_entry_t) -> String? {
        if IOObjectConformsTo(entry, "IOBDMedia") != 0 { return "Blu-ray" }
        if IOObjectConformsTo(entry, "IODVDMedia") != 0 { return "DVD" }
        if IOObjectConformsTo(entry, "IOCDMedia") != 0 { return "CD" }
        return nil
    }
}
