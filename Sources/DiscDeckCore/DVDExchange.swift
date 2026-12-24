import Foundation
import DiskArbitration
import IOKit

extension MediaInfo {
    public var canCheckDVDExchange: Bool {
        state == .present && !isBlank && mediaType?.uppercased().hasPrefix("DVD+RW") == true
            && volumeIsReadOnly == false && volumePath != nil && bsdName != nil && (registryEntryID ?? 0) > 0
            && (volumeFormat?.uppercased() == "UDF" || formatAnalysis?.hasUDF == true)
            && formatAnalysis?.hasUDFVAT != true && !latestSessionReadFailed && recoveryInfo == nil
    }
}

/// Compare Finder's final directory tree with the on-disc tree, without the UI's 300-item limit.
package struct DVDDirectory {
    enum Item: Equatable {
        case folder
        case file(UInt64)
    }

    var items: [String: Item] = [:]

    static func ignores(_ name: String, atRoot: Bool) -> Bool {
        StagingPlanner.isMacOSMetadataJunk(name)
            || (atRoot && (name == "System Volume Information" || name == "$RECYCLE.BIN"))
    }

    package static func checkName(_ path: String, seen: inout Set<String>) throws {
        let name = String(path.split(separator: "/").last ?? "")
        let key = path.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        guard seen.insert(key).inserted else {
            throw DVDCheckError(L10n.fmt("error.dvd_check.case_conflict_format", path))
        }
        guard (try? UDFSpec.encodeCS0Strict(name)) != nil else {
            throw DVDCheckError(L10n.fmt("error.dvd_check.name_too_long_format", name))
        }
        let stem = name.prefix { $0 != "." }.trimmingCharacters(in: .whitespaces).uppercased()
        let reserved = ["CON", "PRN", "AUX", "NUL"].contains(stem)
            || (stem.count == 4 && (stem.hasPrefix("COM") || stem.hasPrefix("LPT"))
                && "123456789¹²³".contains(stem.suffix(1)))
        guard !reserved, !name.hasSuffix("."), !name.hasSuffix(" "),
              !name.unicodeScalars.contains(where: { $0.value < 32 || "<>:\"/\\|?*".unicodeScalars.contains($0) }) else {
            throw DVDCheckError(L10n.fmt("error.dvd_check.windows_invalid_format", name))
        }
    }

    package static func mounted(at root: URL) throws -> Self {
        var result = Self()
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        func visit(_ directory: URL, prefix: String, depth: Int) throws {
            guard depth < 64 else { throw DVDCheckError(L10n.tr("error.dvd_check.depth_limit")) }
            let children = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
            var names = Set<String>()
            for child in children {
                let name = child.lastPathComponent
                if ignores(name, atRoot: depth == 0) { continue }
                let path = prefix + name
                try checkName(path, seen: &names)
                let values = try child.resourceValues(forKeys: keys)
                guard values.isSymbolicLink == false else { throw DVDCheckError(L10n.fmt("error.dvd_check.symlink_format", path)) }
                if values.isDirectory == true {
                    result.items[path] = .folder
                    try visit(child, prefix: path + "/", depth: depth + 1)
                } else if values.isRegularFile == true, let size = values.fileSize, size >= 0 {
                    result.items[path] = .file(UInt64(size))
                } else {
                    throw DVDCheckError(L10n.fmt("error.dvd_check.stat_failed_format", path))
                }
            }
        }
        try visit(root, prefix: "", depth: 0)
        return result
    }
}

struct DVDCheckError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension BurnEngine {
    public static func checkAndEjectDVD(_ drive: DriveInfo, cancelHandle: OperationCancelHandle? = nil) throws {
        try DriveIOGate.shared.withExclusiveAccess(driveID: drive.id, kind: .eject) {
            defer { HardwareScanner.invalidateProbeCache(forDriveID: drive.id) }
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            let media = drive.media
            guard media.canCheckDVDExchange, let path = media.volumePath, let bsd = media.bsdName,
                  let expected = media.registryEntryID, expected != 0,
                  let session = DASessionCreate(nil),
                  let disk = DADiskCreateFromVolumePath(nil, session, URL(fileURLWithPath: path) as CFURL),
                  let device = HardwareScanner.findDRDevice(matchingDriveID: drive.id) else {
                throw BurnEngineError.cannotIdentifyMedia
            }
            func checkIdentity(mounted: Bool) throws {
                if cancelHandle?.isCancelled == true {
                    throw DVDCheckError(L10n.tr("error.dvd_check.interrupted"))
                }
                let service = DADiskCopyIOMedia(disk)
                guard service != 0 else { throw BurnEngineError.driveDisconnected }
                defer { IOObjectRelease(service) }
                var entry: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(service, &entry) == KERN_SUCCESS, entry == expected,
                      HardwareScanner.registryEntryID(forBSDName: bsd, inDrive: drive.id) == expected,
                      device.isValid(), !device.trayIsOpen() else { throw BurnEngineError.mediaChanged }
                // Use a fresh DA description so a remount cannot pass as a completed flush.
                guard let currentSession = DASessionCreate(nil),
                      let current = DADiskCreateFromBSDName(nil, currentSession, bsd),
                      let info = DADiskCopyDescription(current) as? [String: Any] else {
                    throw BurnEngineError.cannotIdentifyMedia
                }
                let mount = info[kDADiskDescriptionVolumePathKey as String] as? URL
                guard mount?.path == (mounted ? path : nil) else {
                    throw DVDCheckError(L10n.tr("error.dvd_check.mount_changed"))
                }
            }
            try checkIdentity(mounted: true)
            let directory = try DVDDirectory.mounted(at: URL(fileURLWithPath: path))
            try checkIdentity(mounted: true)
            try cancelHandle?.beginMediaOperation()
            guard SCSIMMCSession.unmount(disk, session: session, timeoutSeconds: 90) else {
                throw DVDCheckError(L10n.tr("error.dvd_check.busy_unmount"))
            }
            try checkIdentity(mounted: false)
            do {
                let source = try RawSectorReaderBackend(url: URL(fileURLWithPath: "/dev/r" + bsd))
                try UDFSessionReader.checkDVDDirectory(directory, backend: source)
            } catch {
                throw DVDCheckError(L10n.fmt("error.dvd_check.mismatch_format", error.localizedDescription))
            }
            try checkIdentity(mounted: false)
            try cancelHandle?.beginMediaOperation()
            guard device.ejectMedia() else { throw DVDCheckError(L10n.tr("error.dvd_check.eject_failed")) }
        }
    }
}
