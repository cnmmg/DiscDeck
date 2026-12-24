import CSCSITaskBridge
import Foundation

extension DriveInfo {
    public var canDeleteMountedFiles: Bool { canEditMountedFiles }

    public var canEditMountedFiles: Bool {
        guard case .mountedVolume = media.resolvedReadSource else { return false }
        return DiscDiagnosisEngine.classify(media: media) == .writableUDF
            && capabilities.canWrite(mediaType: media.mediaType, mediaClass: media.mediaClass)
            && media.deepProbeCompleted && !media.finderMountedOlderSession
            && media.volumeFormat?.uppercased() == "UDF"
            && (media.registryEntryID ?? 0) != 0 && media.bsdName != nil
    }
}

extension BurnEngine {
    public static func deleteMountedFiles(drive: DriveInfo, entries: [DiscFileEntry],
                                          cancelHandle: OperationCancelHandle? = nil) throws {
        try withMountedVolume(drive, kind: .deleteFiles) { path, device, checkDisc in
            try MountedUDF.remove(entries, root: path, device: device, cancel: cancelHandle, checkDisc: checkDisc)
        }
    }

    static func withMountedVolume<T>(_ drive: DriveInfo, kind: DriveIOGate.AccessKind,
                                     perform: (String, dev_t, () throws -> Void) throws -> T) throws -> T {
        let media = drive.media
        guard drive.canEditMountedFiles, let path = media.volumePath,
              let bsd = media.bsdName, let expected = media.registryEntryID else {
            throw BurnEngineError.cannotIdentifyMedia
        }
        return try DriveIOGate.shared.withExclusiveAccess(driveID: drive.id, kind: kind) {
            defer { HardwareScanner.invalidateProbeCache(forDriveID: drive.id) }
            func checkDisc() throws {
                guard HardwareScanner.registryEntryID(forBSDName: bsd, inDrive: drive.id) == expected else {
                    throw BurnEngineError.mediaChanged
                }
            }
            try checkDisc()
            var device = stat()
            guard stat("/dev/" + bsd, &device) == 0, device.st_mode & S_IFMT == S_IFBLK else {
                throw BurnEngineError.mediaChanged
            }
            return try perform(path, device.st_rdev, checkDisc)
        }
    }
}

struct MountedFileError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

package enum MountedUDF {
    static func openFolder(root: String, parent: String, device: dev_t) throws -> Int32 {
        if !parent.isEmpty {
            let parts = parent.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.allSatisfy({ StagingPlanner.isValidStagedName(String($0)) }) else {
                throw CocoaError(.fileReadInvalidFileName)
            }
        }
        let folder = parent.isEmpty ? root : root + "/" + parent
        let fd = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw MountedFileError(message: L10n.tr("error.mounted.open_folder")) }
        var directory = stat()
        var volume = statfs()
        guard fstat(fd, &directory) == 0, directory.st_dev == device,
              fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_RDONLY) == 0 else {
            close(fd)
            throw BurnEngineError.mediaChanged
        }

        return fd
    }

    // All selections come from one listing. Pin its directory so remounts and symlinks
    // cannot redirect a confirmed operation to a different volume or parent folder.
    package static func remove(_ entries: [DiscFileEntry], root: String, device: dev_t,
                               cancel: OperationCancelHandle? = nil,
                               checkDisc: () throws -> Void) throws {
        if cancel?.isCancelled == true { throw BurnEngineError.cancelled }
        guard let first = entries.first else { return }
        let parts = first.relativePath.split(separator: "/", omittingEmptySubsequences: false)
        let parent = parts.dropLast().joined(separator: "/")
        let prefix = parent.isEmpty ? "" : parent + "/"
        guard entries.allSatisfy({ StagingPlanner.isValidStagedName($0.name) && $0.relativePath == prefix + $0.name }) else { throw CocoaError(.fileReadInvalidFileName) }

        let fd = try openFolder(root: root, parent: parent, device: device)
        defer { close(fd) }

        func validate(_ entry: DiscFileEntry) throws {
            if cancel?.isCancelled == true { throw BurnEngineError.cancelled }
            var file = stat()
            guard fstatat(fd, entry.name, &file, AT_SYMLINK_NOFOLLOW) == 0,
                  file.st_dev == device, file.st_ino == entry.mountedFileID,
                  file.st_mode & S_IFMT == (entry.isDirectory ? S_IFDIR : S_IFREG),
                  entry.isDirectory || UInt64(exactly: file.st_size) == entry.sizeBytes,
                  let date = entry.modifiedAt,
                  abs(date.timeIntervalSince1970 - Double(file.st_mtimespec.tv_sec)
                      - Double(file.st_mtimespec.tv_nsec) / 1e9) < 0.00001 else {
                throw MountedFileError(message: L10n.fmt("error.mounted.entry_changed_format", entry.name))
            }
        }
        try checkDisc()
        try entries.forEach(validate)
        for (index, entry) in entries.enumerated() {
            do {
                try checkDisc()
                try validate(entry)
                try cancel?.beginMediaOperation()
                let result = entry.isDirectory
                    ? removefileat(fd, entry.name, nil, UInt32(REMOVEFILE_RECURSIVE))
                    : unlinkat(fd, entry.name, 0)
                guard result == 0 else {
                    throw MountedFileError(message: L10n.fmt("error.mounted.delete_incomplete_format", entry.name))
                }
            } catch {
                guard index > 0 else { throw error }
                throw MountedFileError(message: L10n.fmt("error.mounted.partial_delete_format", Int64(index), error.localizedDescription))
            }
        }
        do {
            try checkDisc()
        } catch {
            throw MountedFileError(message: L10n.tr("error.mounted.connection_changed"))
        }
    }
}
