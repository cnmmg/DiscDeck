import Foundation

/// Built only from the selected sources and already-listed names, without contacting the drive.
/// The writer repeats the same checks against the actual folder before creating any files.
public struct MountedImportPreview: Sendable, Equatable {
    public let names: [String]
    public let totalBytes: UInt64
    public let skipped: Int
    public let renamed: Bool
    fileprivate let entries: [ImportEntry]

    fileprivate struct ImportEntry: Sendable, Equatable {
        let path: String
        let source: URL?
        let version: SourceFileVersion?
    }

    public init(urls: [URL], existingNames: [String], ignoreMacOSMetadata: Bool,
                cancel: OperationCancelHandle) throws {
        var allocator = StagingPlanner.NameAllocator(existingNames: existingNames)
        var didRename = false
        var items: [StagedItem] = []
        for url in urls {
            if cancel.isCancelled { throw BurnEngineError.cancelled }
            guard url.isFileURL, StagingPlanner.isValidStagedName(url.lastPathComponent) else {
                throw CocoaError(.fileReadInvalidFileName)
            }
            if ignoreMacOSMetadata && StagingPlanner.isMacOSMetadataJunk(url.lastPathComponent) { continue }
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            if values.isSymbolicLink == true { continue }
            let name = allocator.reserve(url.lastPathComponent)
            didRename = didRename || name != url.lastPathComponent
            items.append(StagedItem(name: name, sourceURL: url, isDirectory: values.isDirectory == true, sizeBytes: 0))
        }
        guard !items.isEmpty else { throw MountedFileError(message: L10n.tr("error.mounted.no_files")) }

        // Snapshot the tree before creating anything, even for copies within the same disc.
        let mutations = try UDFLiveSessionBuilder.mutations(fromStagedItems: items, ignoreMacOSMetadata: ignoreMacOSMetadata, cancelHandle: cancel)
        var plan: [ImportEntry] = []
        var seen = Set<String>()
        var total: UInt64 = 0
        for mutation in mutations {
            if cancel.isCancelled { throw BurnEngineError.cancelled }
            let entry: ImportEntry
            switch mutation {
            case .createDirectory(let path):
                entry = ImportEntry(path: path, source: nil, version: nil)
            case .addOrReplaceFile(let path, let source):
                let version = try SourceFileVersion(source: source)
                total = total.addingFileSize(UInt64(version.size))
                entry = ImportEntry(path: path, source: source, version: version)
            default:
                throw CocoaError(.fileReadInvalidFileName)
            }
            try DVDDirectory.checkName(entry.path, seen: &seen)
            plan.append(entry)
        }
        guard plan.lazy.filter({ !$0.path.contains("/") }).count == items.count else {
            throw MountedFileError(message: L10n.tr("error.mounted.selection_changed"))
        }
        if cancel.isCancelled { throw BurnEngineError.cancelled }
        names = items.map(\.name)
        totalBytes = total
        entries = plan
        skipped = urls.count - items.count
        renamed = didRename
    }
}

extension BurnEngine {
    public static func addMountedFiles(
        drive: DriveInfo, urls: [URL], directory: String, ignoreMacOSMetadata: Bool,
        expected: MountedImportPreview? = nil, cancelHandle: OperationCancelHandle,
        progress: @Sendable (OperationUpdate) -> Void
    ) throws -> [String] {
        try withMountedVolume(drive, kind: .addFiles) { root, device, checkDisc in
            if cancelHandle.isCancelled { throw BurnEngineError.cancelled }
            return try MountedUDF.add(urls, root: root, parent: directory, device: device,
                               ignoreMacOSMetadata: ignoreMacOSMetadata, expected: expected, cancel: cancelHandle,
                               checkDisc: checkDisc, progress: progress)
        }
    }
}

extension MountedUDF {
    package static func add(
        _ urls: [URL], root: String, parent: String, device: dev_t,
        ignoreMacOSMetadata: Bool = true, expected: MountedImportPreview? = nil,
        cancel: OperationCancelHandle = OperationCancelHandle(),
        checkDisc: () throws -> Void, progress: (OperationUpdate) -> Void = { _ in }
    ) throws -> [String] {
        try checkDisc()
        let folder = try openFolder(root: root, parent: parent, device: device)
        defer { close(folder) }
        let destination = parent.isEmpty ? root : root + "/" + parent
        let current = try MountedImportPreview(
            urls: urls, existingNames: FileManager.default.contentsOfDirectory(atPath: destination),
            ignoreMacOSMetadata: ignoreMacOSMetadata, cancel: cancel)
        if let expected, current != expected {
            throw MountedFileError(message: L10n.tr("error.mounted.preview_mismatch"))
        }
        let plan = current.entries
        let total = current.totalBytes
        var volume = statfs()
        guard fstatfs(folder, &volume) == 0 else { throw BurnEngineError.mediaChanged }
        guard let blocks = UInt64(exactly: volume.f_bavail), let size = UInt64(exactly: volume.f_bsize),
              size > 0, blocks <= UInt64.max / size, total <= blocks * size else {
            throw MountedFileError(message: L10n.tr("error.mounted.no_space"))
        }

        // UDF may reject RENAME_EXCL. Create each destination exclusively and track
        // only the new inodes so cleanup cannot replace or remove existing files.
        var created: [(path: String, id: ino_t, isDirectory: Bool)] = []
        var written: UInt64 = 0
        var lastUpdate = -Double.infinity
        func report(_ bytes: Int, path: String) throws {
            written += UInt64(bytes)
            if cancel.isCancelled { throw BurnEngineError.cancelled }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastUpdate >= 0.15 else { return }
            try checkDisc()
            lastUpdate = now
            progress(OperationUpdate(phase: L10n.tr("engine.progress.adding_files"), fractionCompleted: Double(written) / Double(max(total, 1)),
                                     message: path))
        }

        do {
            for entry in plan {
                try report(0, path: entry.path)
                let (parentFD, name) = try openParent(of: entry.path, in: folder, device: device)
                defer { close(parentFD) }
                let fd: Int32
                try cancel.beginMediaOperation()
                if entry.source == nil {
                    guard mkdirat(parentFD, name, 0o755) == 0 else { throw createError(name) }
                    fd = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                } else {
                    fd = openat(parentFD, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
                }
                guard fd >= 0 else { throw createError(name) }
                defer { close(fd) }
                var output = stat()
                guard fstat(fd, &output) == 0, output.st_dev == device else { throw BurnEngineError.mediaChanged }
                created.append((entry.path, output.st_ino, entry.source == nil))
                guard let source = entry.source, let version = entry.version else { continue }
                let input = open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                guard input >= 0 else { throw BurnEngineError.sourceUnavailable(source.path) }
                defer { close(input) }
                try BurnEngine.copyBytes(from: input, to: fd, source: source, destinationName: name,
                                         cancelHandle: cancel, expected: version) { try report($0, path: entry.path) }
                guard fstat(fd, &output) == 0, output.st_size == version.size, fsync(fd) == 0 else {
                    throw MountedFileError(message: L10n.fmt("error.mounted.save_incomplete_format", name))
                }
            }
            try checkDisc()
            if cancel.isCancelled { throw BurnEngineError.cancelled }
        } catch {
            var incomplete = false
            for item in created.reversed() {
                guard let (fd, name) = try? openParent(of: item.path, in: folder, device: device) else {
                    incomplete = true
                    continue
                }
                defer { close(fd) }
                var file = stat()
                guard fstatat(fd, name, &file, AT_SYMLINK_NOFOLLOW) == 0,
                      file.st_dev == device, file.st_ino == item.id,
                      file.st_mode & S_IFMT == (item.isDirectory ? S_IFDIR : S_IFREG),
                      unlinkat(fd, name, item.isDirectory ? AT_REMOVEDIR : 0) == 0 else {
                    incomplete = true
                    continue
                }
            }
            if incomplete { throw MountedFileError(message: L10n.tr("error.mounted.add_interrupted")) }
            throw error
        }
        return current.names
    }

    private static func openParent(of path: String, in folder: Int32, device: dev_t) throws -> (Int32, String) {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard let name = parts.last, parts.allSatisfy({ StagingPlanner.isValidStagedName(String($0)) }) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let parent = parts.dropLast().joined(separator: "/")
        let fd = openat(folder, parent.isEmpty ? "." : parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw BurnEngineError.mediaChanged }
        var directory = stat()
        guard fstat(fd, &directory) == 0, directory.st_dev == device else {
            close(fd)
            throw BurnEngineError.mediaChanged
        }
        return (fd, String(name))
    }

    private static func createError(_ name: String) -> MountedFileError {
        let reason = String(cString: strerror(errno))
        return MountedFileError(message: L10n.fmt("error.mounted.create_failed_format", name, reason))
    }
}
