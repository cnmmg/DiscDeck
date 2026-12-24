import Darwin
import Foundation

/// Keep DiscRecording's data and verification passes independent of the
/// original volume. The caller owns a new temporary directory until completion.
package enum BurnSnapshot {
    @discardableResult
    package static func copyRegular(_ source: URL, to destination: URL,
                                    expected: SourceFileVersion? = nil,
                                    preserveAttributes: Bool = false,
                                    allowClone: Bool = true,
                                    cancel: OperationCancelHandle?) throws -> UInt64 {
        if cancel?.isCancelled == true { throw BurnEngineError.cancelled }
        let fd = open(source.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw BurnEngineError.sourceUnavailable(source.path) }
        defer { Darwin.close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { throw BurnEngineError.sourceUnavailable(source.path) }
        let version = try SourceFileVersion(st, source: source)
        if let expected, version != expected { throw BurnEngineError.sourceChanged(source.lastPathComponent) }
        // An immutable clone could not be removed during normal cleanup.
        let restricted = st.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND) != 0
        let cloned = allowClone && !restricted &&
            fclonefileat(fd, AT_FDCWD, destination.path, UInt32(CLONE_NOOWNERCOPY)) == 0
        if !cloned {
            let out = open(destination.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard out >= 0 else {
                throw BurnEngineError.commandFailed("无法暂存「\(destination.lastPathComponent)」：\(String(cString: strerror(errno)))")
            }
            var closed = false
            defer { if !closed { Darwin.close(out) } }
            try BurnEngine.copyBytes(from: fd, to: out, source: source, destinationName: destination.lastPathComponent,
                                     cancelHandle: cancel, expected: version)
            if preserveAttributes && fcopyfile(fd, out, nil, copyfile_flags_t(COPYFILE_XATTR)) != 0 {
                throw BurnEngineError.commandFailed("无法暂存「\(destination.lastPathComponent)」的扩展属性。")
            }
            closed = true
            guard Darwin.close(out) == 0 else {
                throw BurnEngineError.commandFailed("暂存「\(destination.lastPathComponent)」未完成，请检查可用空间。")
            }
            let date = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: destination.path)
        }
        if cancel?.isCancelled == true { throw BurnEngineError.cancelled }
        try version.requireUnchanged(source: source, descriptor: fd)
        guard try SourceFileVersion(source: destination).size == version.size else {
            throw BurnEngineError.sourceChanged(source.lastPathComponent)
        }
        return UInt64(version.size)
    }

    @discardableResult
    package static func stage(_ items: [StagedItem], in root: URL, suppressMacJunk: Bool,
                              cancel: OperationCancelHandle?, maximumBytes: UInt64? = nil,
                              singleFileLimit: UInt64? = nil) throws -> [StagedItem] {
        let fm = FileManager.default
        var staging = stat()
        guard lstat(root.path, &staging) == 0, staging.st_mode & S_IFMT == S_IFDIR else {
            throw BurnEngineError.commandFailed("无法建立临时文件夹。")
        }
        var total: UInt64 = 0
        func check(_ depth: Int) throws {
            if cancel?.isCancelled == true { throw BurnEngineError.cancelled }
            guard depth < 64 else { throw BurnEngineError.burnFailed("文件夹层级太深，无法写入光盘。") }
        }
        func copy(_ source: URL, _ destination: URL, expectedDirectory: Bool?, depth: Int) throws {
            try check(depth)
            var before = stat()
            guard source.isFileURL, lstat(source.path, &before) == 0 else {
                throw BurnEngineError.sourceUnavailable(source.path)
            }
            let type = before.st_mode & S_IFMT
            guard expectedDirectory == nil || expectedDirectory == (type == S_IFDIR) else {
                throw BurnEngineError.sourceChanged(source.lastPathComponent)
            }
            switch type {
            case S_IFDIR:
                guard before.st_dev != staging.st_dev || before.st_ino != staging.st_ino else {
                    throw BurnEngineError.commandFailed("源文件夹包含程序的临时目录，请改选需要的子文件夹。")
                }
                try fm.createDirectory(at: destination, withIntermediateDirectories: false)
                for child in try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
                    let name = child.lastPathComponent
                    if suppressMacJunk && StagingPlanner.isMacOSMetadataJunk(name) { continue }
                    try copy(child, destination.appendingPathComponent(name), expectedDirectory: nil, depth: depth + 1)
                }
                var after = stat()
                guard lstat(source.path, &after) == 0, before.st_dev == after.st_dev, before.st_ino == after.st_ino,
                      before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
                      before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else {
                    throw BurnEngineError.sourceChanged(source.lastPathComponent)
                }
            case S_IFLNK:
                let target = try fm.destinationOfSymbolicLink(atPath: source.path)
                try fm.createSymbolicLink(atPath: destination.path, withDestinationPath: target)
            case S_IFREG:
                let version = try SourceFileVersion(before, source: source)
                let size = UInt64(version.size)
                if let singleFileLimit, size > singleFileLimit {
                    throw BurnEngineError.singleFileExceedsISO9660Limit(source.lastPathComponent)
                }
                total = total.addingFileSize(size)
                if let maximumBytes, total > maximumBytes {
                    throw BurnEngineError.burnFailed("待写入文件超过光盘可用容量。")
                }
                try copyRegular(source, to: destination, expected: version,
                                preserveAttributes: !suppressMacJunk, cancel: cancel)
            default:
                throw BurnEngineError.sourceUnavailable(source.path)
            }
        }
        func visit(_ item: StagedItem, parent: URL, depth: Int) throws -> URL? {
            try check(depth)
            if suppressMacJunk && StagingPlanner.isMacOSMetadataJunk(item.name) { return nil }
            guard StagingPlanner.isValidStagedName(item.name) else { throw BurnEngineError.invalidStagedName(item.name) }
            let dest = parent.appendingPathComponent(item.name, isDirectory: item.isDirectory)
            if let source = item.sourceURL {
                try copy(source, dest, expectedDirectory: item.isDirectory, depth: depth)
            } else if item.isDirectory {
                try fm.createDirectory(at: dest, withIntermediateDirectories: false)
                for child in item.children { _ = try visit(child, parent: dest, depth: depth + 1) }
            } else {
                throw BurnEngineError.sourceUnavailable(item.name)
            }
            return dest
        }
        var prepared: [StagedItem] = []
        for item in items {
            guard let dest = try visit(item, parent: root, depth: 1) else { continue }
            prepared.append(StagedItem(id: item.id, name: item.name, sourceURL: dest,
                                       isDirectory: item.isDirectory, sizeBytes: item.recursiveSizeBytes,
                                       maxSingleFileBytes: item.recursiveMaxSingleFileBytes))
        }
        return prepared
    }
}
