import Darwin
import Foundation

/// A source can be rewritten in place, truncated, or atomically replaced while
/// a slow optical copy is in flight. Check both the open file and its pathname.
public struct SourceFileVersion: Equatable, Sendable {
    private let device: dev_t
    private let inode: ino_t
    public let size: Int64
    private let modifiedSeconds: Int
    private let modifiedNanoseconds: Int
    private let changedSeconds: Int
    private let changedNanoseconds: Int

    init(_ info: stat, source: URL) throws {
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0 else {
            throw BurnEngineError.sourceUnavailable(source.path)
        }
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanoseconds = info.st_ctimespec.tv_nsec
    }

    public init(source: URL) throws {
        try self.init(source: source, descriptor: nil)
    }

    init(source: URL, descriptor: Int32?) throws {
        var info = stat()
        let result = descriptor.map { fstat($0, &info) } ?? lstat(source.path, &info)
        guard result == 0 else { throw BurnEngineError.sourceUnavailable(source.path) }
        try self.init(info, source: source)
    }

    func check(source: URL, descriptor: Int32, bytesRead: UInt64) throws {
        guard bytesRead == UInt64(size) else { throw BurnEngineError.sourceChanged(source.lastPathComponent) }
        try requireUnchanged(source: source, descriptor: descriptor)
    }

    func requireUnchanged(source: URL, descriptor: Int32) throws {
        guard try SourceFileVersion(source: source, descriptor: descriptor) == self,
              try SourceFileVersion(source: source) == self else {
            throw BurnEngineError.sourceChanged(source.lastPathComponent)
        }
    }
}
