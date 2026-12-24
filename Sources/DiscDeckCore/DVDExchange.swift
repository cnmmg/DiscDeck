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
            throw DVDCheckError("「\(path)」和另一个文件在 Windows 上重名。请先改名。")
        }
        guard (try? UDFSpec.encodeCS0Strict(name)) != nil else {
            throw DVDCheckError("文件名太长，请先缩短「\(name)」。")
        }
        let stem = name.prefix { $0 != "." }.trimmingCharacters(in: .whitespaces).uppercased()
        let reserved = ["CON", "PRN", "AUX", "NUL"].contains(stem)
            || (stem.count == 4 && (stem.hasPrefix("COM") || stem.hasPrefix("LPT"))
                && "123456789¹²³".contains(stem.suffix(1)))
        guard !reserved, !name.hasSuffix("."), !name.hasSuffix(" "),
              !name.unicodeScalars.contains(where: { $0.value < 32 || "<>:\"/\\|?*".unicodeScalars.contains($0) }) else {
            throw DVDCheckError("Windows 可能无法打开「\(name)」。请先改名。")
        }
    }

    package static func mounted(at root: URL) throws -> Self {
        var result = Self()
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        func visit(_ directory: URL, prefix: String, depth: Int) throws {
            guard depth < 64 else { throw DVDCheckError("文件夹层级太深，无法核对。") }
            let children = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
            var names = Set<String>()
            for child in children {
                let name = child.lastPathComponent
                if ignores(name, atRoot: depth == 0) { continue }
                let path = prefix + name
                try checkName(path, seen: &names)
                let values = try child.resourceValues(forKeys: keys)
                guard values.isSymbolicLink == false else { throw DVDCheckError("无法核对链接「\(path)」。") }
                if values.isDirectory == true {
                    result.items[path] = .folder
                    try visit(child, prefix: path + "/", depth: depth + 1)
                } else if values.isRegularFile == true, let size = values.fileSize, size >= 0 {
                    result.items[path] = .file(UInt64(size))
                } else {
                    throw DVDCheckError("无法读取「\(path)」的文件信息。")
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
                    throw DVDCheckError("检查已中断。请保留原文件，重新检测并核对光盘的挂载状态。")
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
                    throw DVDCheckError("光盘的挂载状态已改变。请刷新后重试。")
                }
            }
            try checkIdentity(mounted: true)
            let directory = try DVDDirectory.mounted(at: URL(fileURLWithPath: path))
            try checkIdentity(mounted: true)
            try cancelHandle?.beginMediaOperation()
            guard SCSIMMCSession.unmount(disk, session: session, timeoutSeconds: 90) else {
                throw DVDCheckError("光盘仍被占用或保存超时。请关闭正在使用光盘的文件，再试一次。")
            }
            try checkIdentity(mounted: false)
            do {
                let source = try RawSectorReaderBackend(url: URL(fileURLWithPath: "/dev/r" + bsd))
                try UDFSessionReader.checkDVDDirectory(directory, backend: source)
            } catch {
                throw DVDCheckError("光盘已卸载，目录核对未通过。请保留原文件。\n" + error.localizedDescription)
            }
            try checkIdentity(mounted: false)
            try cancelHandle?.beginMediaOperation()
            guard device.ejectMedia() else { throw DVDCheckError("目录核对通过，但光驱未弹出。请再试一次。") }
        }
    }
}
