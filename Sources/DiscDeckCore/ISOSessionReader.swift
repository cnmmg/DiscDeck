import Darwin
import Foundation

/// Safe 2048-byte user-data sector reader for regular ISO images, DVD/BD raw devices (`pread`),
/// and CD raw devices (`IOCDMedia` 2352-byte sectors via `DKIOCCDREAD`).
/// Uses POSIX `open(O_RDONLY | O_NONBLOCK)` + `DKIOCGETBLOCKSIZE`/`DKIOCGETBLOCKCOUNT` and NEVER calls `seekToEnd()`.
public final class RawSectorReader {
    public static let sectorSize: Int = 2048

    // Darwin <sys/disk.h> & <IOKit/storage/IOCDMediaBSDClient.h> ioctl codes (LP64):
    // DKIOCGETBLOCKSIZE  = _IOR('d', 24, uint32_t)    = 0x40046418
    // DKIOCGETBLOCKCOUNT = _IOR('d', 25, uint64_t)    = 0x40086419
    // DKIOCCDREAD        = _IOWR('d', 96, dk_cd_read_t) = 0xC0206460 (sizeof(dk_cd_read_t) == 32 on LP64)
    private static let dkiocGetBlockSize: UInt = 0x4004_6418
    private static let dkiocGetBlockCount: UInt = 0x4008_6419
    private static let dkiocCDRead: UInt = 0xC020_6460
    package static let kCDSectorAreaUser: UInt8 = 0x10
    package static let kCDSectorTypeMode1: UInt8 = 0x02
    package static let kCDSectorTypeMode2Form1: UInt8 = 0x04
    private static let kCDSectorSizeWhole: UInt32 = 2352

    package struct DKCDReadRequest {
        package var offset: UInt64
        package var sectorArea: UInt8
        package var sectorType: UInt8
        var reserved0: UInt8 = 0
        var reserved1: UInt8 = 0
        var reserved2: UInt8 = 0
        var reserved3: UInt8 = 0
        var reserved4: UInt8 = 0
        var reserved5: UInt8 = 0
        var reserved6: UInt8 = 0
        var reserved7: UInt8 = 0
        var reserved8: UInt8 = 0
        var reserved9: UInt8 = 0
        package var bufferLength: UInt32
        package var buffer: UnsafeMutableRawPointer?
    }

    package static func cdUserDataSectorTypes(preferred: UInt8?) -> [UInt8] {
        let valid: [UInt8] = [kCDSectorTypeMode1, kCDSectorTypeMode2Form1]
        if let preferred, valid.contains(preferred) {
            return [preferred] + valid.filter { $0 != preferred }
        }
        return valid
    }

    private var fd: Int32
    private var preferredCDSectorType: UInt8 = RawSectorReader.kCDSectorTypeMode1
    private let recordedRanges: [ClosedRange<UInt64>]?
    public let url: URL
    public let isDevice: Bool
    package let isRegularFile: Bool
    public let blockSize: UInt32
    public let usesCDReadIoctl: Bool
    /// Logical total user-data bytes (always in 2048-byte user-data sector units for optical media).
    public let totalBytes: UInt64

    public var totalSectors: UInt64 {
        totalBytes / UInt64(Self.sectorSize)
    }

    public static func isDeviceFile(at url: URL) -> Bool {
        var st = stat()
        guard url.withUnsafeFileSystemRepresentation({ path -> Int32 in
            guard let path else { return -1 }
            return stat(path, &st)
        }) == 0 else {
            return false
        }
        let kind = st.st_mode & S_IFMT
        return kind == S_IFCHR || kind == S_IFBLK
    }

    public convenience init(url: URL) throws {
        try self.init(url: url, recordedRanges: nil)
    }

    init(url: URL, recordedRanges: [ClosedRange<UInt64>]?) throws {
        self.url = url
        self.recordedRanges = recordedRanges
        var openedFD: Int32 = -1
        while true {
            openedFD = url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else {
                    errno = EINVAL
                    return -1
                }
                return open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
            }
            if openedFD >= 0 || errno != EINTR {
                break
            }
        }
        guard openedFD >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [
                NSLocalizedDescriptionKey: "无法打开设备或镜像：\(String(cString: strerror(errno)))"
            ])
        }

        var st = stat()
        guard fstat(openedFD, &st) == 0 else {
            let err = errno
            Darwin.close(openedFD)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: [
                NSLocalizedDescriptionKey: "无法获取设备或镜像状态：\(String(cString: strerror(err)))"
            ])
        }

        let fileType = st.st_mode & S_IFMT
        let deviceFlag = (fileType == S_IFCHR || fileType == S_IFBLK)
        self.isDevice = deviceFlag
        self.isRegularFile = (fileType == S_IFREG)
        self.fd = openedFD

        if deviceFlag {
            var bs: UInt32 = 2048
            var bc: UInt64 = 0
            let bsOK = ioctl(openedFD, Self.dkiocGetBlockSize, &bs) == 0 && bs > 0
            let bcOK = ioctl(openedFD, Self.dkiocGetBlockCount, &bc) == 0
            self.blockSize = bsOK ? bs : 2048
            self.usesCDReadIoctl = (self.blockSize == Self.kCDSectorSizeWhole)
            if bcOK {
                // For CD media (2352-byte physical blocks), DKIOCCDREAD with kCDSectorAreaUser addresses 2048-byte user sectors.
                let logicalSectorBytes: UInt64 = self.usesCDReadIoctl ? UInt64(Self.sectorSize) : UInt64(self.blockSize)
                let (product, overflow) = bc.multipliedReportingOverflow(by: logicalSectorBytes)
                self.totalBytes = overflow ? 0 : product
            } else {
                self.totalBytes = 0
            }
        } else {
            self.blockSize = 2048
            self.usesCDReadIoctl = false
            self.totalBytes = st.st_size > 0 ? UInt64(st.st_size) : 0
        }
    }

    deinit {
        close()
    }

    public func close() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }

    /// Reads 2048-byte-aligned user-data bytes via `DKIOCCDREAD` (on CD 2352-byte raw media) or stateless `pread`.
    public func readBytes(atOffset offset: UInt64, length: Int) -> Data? {
        guard fd >= 0, length > 0 else { return nil }
        guard offset % UInt64(Self.sectorSize) == 0, length % Self.sectorSize == 0 else { return nil }
        guard offset <= UInt64(Int64.max) - UInt64(length - 1),
              length <= 32 * 1024 * 1024 else { return nil }

        let targetLength: Int
        if totalBytes > 0 {
            guard offset < totalBytes else { return nil }
            let remaining = totalBytes - offset
            let clamped = min(UInt64(length), remaining)
            let aligned = isDevice ? (clamped / UInt64(Self.sectorSize)) * UInt64(Self.sectorSize) : clamped
            guard aligned > 0 else { return nil }
            targetLength = Int(aligned)
        } else {
            targetLength = length
        }

        if usesCDReadIoctl {
            return readCDUserBytes(atOffset: offset, length: targetLength)
        }

        var buffer = Data(count: targetLength)
        var totalRead = 0
        let ok = buffer.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            while totalRead < targetLength {
                let n = pread(fd, base.advanced(by: totalRead), targetLength - totalRead, off_t(offset) + off_t(totalRead))
                if n > 0 {
                    totalRead += n
                } else if n == 0 {
                    break
                } else if errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return totalRead > 0
        }
        guard ok else { return nil }
        if totalRead < targetLength {
            buffer.count = totalRead
        }
        return buffer
    }

    private func readCDUserBytes(atOffset offset: UInt64, length: Int) -> Data? {
        guard MemoryLayout<DKCDReadRequest>.size == 32 else { return nil }
        guard length > 0, length <= Int(UInt32.max) else { return nil }
        var buffer = Data(count: length)
        var actualRead = 0
        var matchedSectorType: UInt8?
        let candidates = Self.cdUserDataSectorTypes(preferred: preferredCDSectorType)
        let ok = buffer.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            // Apple IOCDBlockStorageDriver rejects kCDSectorTypeUnknown (0x00) with kCDSectorAreaUser (0x10);
            // data CD tracks require explicit Mode 1 (0x02) or Mode 2 Form 1 (0x04) for 2048-byte user data.
            for sectorType in candidates {
                var req = DKCDReadRequest(
                    offset: offset,
                    sectorArea: Self.kCDSectorAreaUser,
                    sectorType: sectorType,
                    bufferLength: UInt32(length),
                    buffer: base
                )
                while true {
                    let rc = ioctl(fd, Self.dkiocCDRead, &req)
                    if rc == 0 {
                        actualRead = Int(req.bufferLength)
                        if actualRead > 0, actualRead <= length {
                            matchedSectorType = sectorType
                            return true
                        }
                        break
                    }
                    if errno == EINTR { continue }
                    break
                }
            }
            return false
        }
        guard ok else { return nil }
        if let matchedSectorType {
            preferredCDSectorType = matchedSectorType
        }
        if actualRead < length {
            buffer.count = actualRead
        }
        return buffer
    }

    public func readSectors(startLBA: UInt64, count: Int) -> Data? {
        guard count > 0, count <= 512 else { return nil }
        if let recordedRanges, !recordedRangesCover(recordedRanges, lba: startLBA, sectorCount: UInt64(count)) {
            return nil
        }
        let (byteOffset, overflow) = startLBA.multipliedReportingOverflow(by: UInt64(Self.sectorSize))
        guard !overflow else { return nil }
        return readBytes(atOffset: byteOffset, length: count * Self.sectorSize)
    }
}

public struct ISOSessionListing: Sendable, Equatable {
    public let sessionStartLBA: UInt64
    public let volumeLabel: String?
    public let usedJoliet: Bool
    public let entries: [DiscFileEntry]
    public let totalEntryCount: Int

    public init(
        sessionStartLBA: UInt64,
        volumeLabel: String?,
        usedJoliet: Bool,
        entries: [DiscFileEntry],
        totalEntryCount: Int
    ) {
        self.sessionStartLBA = sessionStartLBA
        self.volumeLabel = volumeLabel
        self.usedJoliet = usedJoliet
        self.entries = entries
        self.totalEntryCount = totalEntryCount
    }
}

public struct SparseMirrorSummary: Sendable, Equatable {
    public let copiedSectors: Int
    public let logicalBytes: UInt64
    public let directoryCount: Int
}

struct ISORecoveryBaseline {
    let content: DiscRecoveryBaselineContent
    let pvdLBA: UInt64
    let writable: Bool
    let listing: ISOSessionListing
}

/// Pure-Swift ISO 9660 / Joliet multi-session reader, extractor, independent merge verifier,
/// and APFS sparse metadata mirror builder.
public enum ISOSessionReader {
    private static let sectorSize = RawSectorReader.sectorSize
    private static let maxDirectoryBytes: UInt64 = 16 * 1024 * 1024
    private static let maxMetadataSectors: Int = 65_536
    private static let maxRecursionDepth: Int = 64
    private static let maxCESectors: Int = 64

    private struct VolumeDescriptorSummary {
        let isJoliet: Bool
        let volumeLabel: String?
        let volumeSpaceBlocks: UInt64
        let pathTableSize: UInt64
        let pathTableL: UInt64
        let optionalPathTableL: UInt64
        let pathTableM: UInt64
        let optionalPathTableM: UInt64
        let rootExtentLBA: UInt64
        let rootDataLength: UInt64
    }

    private struct ParsedVolumeDescriptors {
        let pvd: VolumeDescriptorSummary?
        let svd: VolumeDescriptorSummary?
        let hasElToritoBootRecord: Bool
        let vdsSectorCount: Int
        let primarySectorLBA: UInt64?
        let primarySector: Data?
        let terminated: Bool

        var preferred: VolumeDescriptorSummary? {
            svd ?? pvd
        }
    }

    package struct FileExtent: Equatable, Hashable, Sendable {
        package let lba: UInt64
        package let length: UInt64
    }

    private struct FileExtentSignature: Hashable {
        let extents: [FileExtent]
        let totalSizeBytes: UInt64
    }

    private struct ParsedEntry {
        let name: String
        let relativePath: String
        let isDirectory: Bool
        let extents: [FileExtent]
        let modifiedAt: Date?
        let versionNumber: Int

        var totalSizeBytes: UInt64 {
            extents.reduce(0) { $0 + $1.length }
        }

        var primaryExtentLBA: UInt64 {
            extents.first?.lba ?? 0
        }
    }

    private struct ContinuationAreaRef: Hashable {
        let lba: UInt64
        let offset: Int
        let length: Int
    }

    private final class SectorCache {
        private var cache: [UInt64: Data] = [:]
        private let maxEntries = 256

        func readSectors(
            startLBA: UInt64,
            count: Int,
            fetch: (UInt64, Int) -> Data?
        ) -> Data? {
            if count == 1, let cached = cache[startLBA] {
                return cached
            }
            guard let data = fetch(startLBA, count) else { return nil }
            if count == 1 && data.count == RawSectorReader.sectorSize {
                if cache.count >= maxEntries {
                    cache.removeAll(keepingCapacity: true)
                }
                cache[startLBA] = data
            }
            return data
        }
    }

    // MARK: - Public APIs

    static func recoveryBaseline(
        backend: any UDFBlockReadable, startLBA: UInt64, endLBA: UInt64,
        firstSessionEndLBA: UInt64?, recordedRanges: [ClosedRange<UInt64>],
        cancelHandle: OperationCancelHandle? = nil
    ) throws -> ISORecoveryBaseline {
        let read: (UInt64, Int) -> Data? = { try? backend.readAlignedSectors(lba: $0, count: $1) }
        let descriptors = try parseVolumeDescriptors(readSectors: read, sessionStartLBA: startLBA,
                                                     lastRecordedLBA: endLBA, cancelHandle: cancelHandle)
        guard descriptors.terminated, let pvd = descriptors.pvd, let preferred = descriptors.preferred,
              let pvdSector = descriptors.primarySector, pvdSector.count == sectorSize,
              let pvdLBA = descriptors.primarySectorLBA else {
            throw BurnEngineError.commandFailed("无法完整读取历史 ISO 卷描述符。")
        }
        let tree = try collectFullTree(readSectors: read, sectorCache: SectorCache(), desc: preferred,
                                       cancelHandle: cancelHandle, strict: true)
        func allExtentsRecorded(_ entries: [String: ParsedEntry]) -> Bool {
            entries.values.allSatisfy { entry in
                entry.extents.allSatisfy {
                    recordedRangesCover(recordedRanges, lba: $0.lba,
                                        sectorCount: ceilDiv($0.length, UInt64(sectorSize)))
                }
            }
        }
        guard allExtentsRecorded(tree) else { throw BurnEngineError.multiSessionOffsetsUnavailable }
        let primaryTree = descriptors.svd == nil ? tree : try collectFullTree(
            readSectors: read, sectorCache: SectorCache(), desc: pvd, cancelHandle: cancelHandle, strict: true
        )
        let first: ParsedVolumeDescriptors?
        if startLBA == 0 {
            first = descriptors
        } else if let firstSessionEndLBA {
            first = try parseVolumeDescriptors(readSectors: read, sessionStartLBA: 0,
                                               lastRecordedLBA: firstSessionEndLBA, cancelHandle: cancelHandle)
        } else {
            first = nil
        }
        let elToritoFree = !descriptors.hasElToritoBootRecord && first?.hasElToritoBootRecord == false
        let currentFormat = OpticalFormatInspector.inspect(totalSize: 0, sessionStartLBA: startLBA,
            maxReadableLBA: endLBA, allowSession1Anchor: false, readSector: read)
        let firstFormat = startLBA == 0 ? currentFormat : firstSessionEndLBA.map {
            OpticalFormatInspector.inspect(totalSize: 0, sessionStartLBA: 0,
                                           maxReadableLBA: $0, allowSession1Anchor: false, readSector: read)
        }
        let top = tree.values.filter { !$0.relativePath.contains("/") }.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        let entries = top.prefix(300).map { entry in
            DiscFileEntry(name: entry.name, relativePath: entry.relativePath, isDirectory: entry.isDirectory,
                          sizeBytes: entry.isDirectory ? 0 : entry.totalSizeBytes,
                          modifiedAt: entry.modifiedAt, extentLBA: entry.primaryExtentLBA)
        }
        let writable = elToritoFree && first?.terminated == true && first?.pvd != nil
            && !currentFormat.hasUDF && firstFormat?.hasUDF == false && allExtentsRecorded(primaryTree)
        return ISORecoveryBaseline(
            content: .iso9660(pvdSectorSHA256: opticalSectorSHA256(pvdSector),
                              hasJoliet: descriptors.svd != nil, isElToritoFree: elToritoFree),
            pvdLBA: pvdLBA, writable: writable,
            listing: ISOSessionListing(sessionStartLBA: startLBA, volumeLabel: preferred.volumeLabel,
                                       usedJoliet: preferred.isJoliet, entries: entries, totalEntryCount: top.count)
        )
    }

    /// Checks quickly whether Session `latestStartLBA`'s volume descriptor / root directory differs from Session 1 (LBA 0).
    /// Catches multi-session appends that added files inside an existing top-level directory (where top-level names stayed identical).
    public static func session1DiffersFromSession(url: URL, latestStartLBA: UInt64) -> Bool {
        guard latestStartLBA > 0 else { return false }
        guard let reader = try? RawSectorReader(url: url) else { return false }
        defer { reader.close() }
        guard let s1 = try? parseVolumeDescriptors(reader: reader, sessionStartLBA: 0, cancelHandle: nil).preferred,
              let latest = try? parseVolumeDescriptors(reader: reader, sessionStartLBA: latestStartLBA, cancelHandle: nil).preferred else {
            return true
        }
        return s1.volumeSpaceBlocks != latest.volumeSpaceBlocks
            || s1.rootExtentLBA != latest.rootExtentLBA
            || s1.rootDataLength != latest.rootDataLength
    }

    /// Lists files and folders from the specified ISO 9660 / Joliet session LBA (root or any subfolder path).
    public static func listEntries(
        url: URL,
        sessionStartLBA: UInt64,
        directoryPath: String = "",
        limit: Int = 300,
        cancelHandle: OperationCancelHandle? = nil,
        lastRecordedLBA: UInt64? = nil,
        recordedRanges: [ClosedRange<UInt64>]? = nil
    ) throws -> ISOSessionListing {
        let reader = try RawSectorReader(url: url, recordedRanges: recordedRanges)
        defer { reader.close() }

        let vds = try parseVolumeDescriptors(reader: reader, sessionStartLBA: sessionStartLBA,
                                             cancelHandle: cancelHandle, lastRecordedLBA: lastRecordedLBA)
        guard let desc = vds.preferred else {
            throw BurnEngineError.commandFailed("在区段 LBA \(sessionStartLBA) 未找到有效的 ISO 9660 / Joliet 卷描述符。")
        }

        let sectorCache = SectorCache()
        let components = directoryPath.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        let targetLBA: UInt64
        let targetLen: UInt64
        let parentPath: String

        if components.isEmpty {
            targetLBA = desc.rootExtentLBA
            targetLen = desc.rootDataLength
            parentPath = ""
        } else {
            let folder = try resolveEntry(
                reader: reader,
                sectorCache: sectorCache,
                root: desc,
                components: components,
                expectedExtentLBA: nil,
                cancelHandle: cancelHandle
            )
            guard folder.isDirectory, let ext = folder.extents.first else {
                throw BurnEngineError.sourceUnavailable(directoryPath)
            }
            targetLBA = ext.lba
            targetLen = ext.length
            parentPath = folder.relativePath
        }

        let parsed = try readDirectory(
            readSectors: { lba, count in reader.readSectors(startLBA: lba, count: count) },
            sectorCache: sectorCache,
            extentLBA: targetLBA,
            dataLength: targetLen,
            isJoliet: desc.isJoliet,
            parentPath: parentPath,
            cancelHandle: cancelHandle
        )

        let sorted = parsed.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory && !$1.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }

        var seenIDs = Set<String>()
        let limited = sorted.prefix(max(0, limit)).map { entry -> DiscFileEntry in
            var entryID = entry.relativePath
            if !seenIDs.insert(entryID).inserted {
                entryID = "\(entry.relativePath)#\(entry.primaryExtentLBA)"
                seenIDs.insert(entryID)
            }
            return DiscFileEntry(
                id: entryID,
                name: entry.name,
                relativePath: entry.relativePath,
                isDirectory: entry.isDirectory,
                sizeBytes: entry.isDirectory ? 0 : entry.totalSizeBytes,
                modifiedAt: entry.modifiedAt,
                extentLBA: entry.primaryExtentLBA
            )
        }

        return ISOSessionListing(
            sessionStartLBA: sessionStartLBA,
            volumeLabel: desc.volumeLabel,
            usedJoliet: desc.isJoliet,
            entries: Array(limited),
            totalEntryCount: sorted.count
        )
    }

    /// Lists top-level files and folders from the specified ISO 9660 / Joliet session LBA.
    public static func listTopLevelEntries(
        url: URL,
        sessionStartLBA: UInt64,
        limit: Int = 300,
        cancelHandle: OperationCancelHandle? = nil
    ) throws -> ISOSessionListing {
        try listEntries(url: url, sessionStartLBA: sessionStartLBA, directoryPath: "", limit: limit, cancelHandle: cancelHandle)
    }

    /// Extracts a single file or folder (by `relativePath`, disambiguated by `expectedExtentLBA` when supplied)
    /// from the given ISO session to `destinationURL`.
    public static func extractEntry(
        from url: URL,
        sessionStartLBA: UInt64,
        relativePath: String,
        expectedExtentLBA: UInt64? = nil,
        to destinationURL: URL,
        ignoreMacOSMetadata: Bool = false,
        cancelHandle: OperationCancelHandle? = nil,
        progress: (@Sendable (Double, String) -> Void)? = nil,
        lastRecordedLBA: UInt64? = nil,
        recordedRanges: [ClosedRange<UInt64>]? = nil
    ) throws {
        let reader = try RawSectorReader(url: url, recordedRanges: recordedRanges)
        defer { reader.close() }

        let vds = try parseVolumeDescriptors(reader: reader, sessionStartLBA: sessionStartLBA,
                                             cancelHandle: cancelHandle, lastRecordedLBA: lastRecordedLBA)
        guard let desc = vds.preferred else {
            throw BurnEngineError.commandFailed("无法读取光盘区段目录结构。")
        }

        let components = relativePath.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard !components.isEmpty else {
            throw BurnEngineError.invalidStagedName(relativePath)
        }

        let sectorCache = SectorCache()
        let target = try resolveEntry(
            reader: reader,
            sectorCache: sectorCache,
            root: desc,
            components: components,
            expectedExtentLBA: expectedExtentLBA,
            cancelHandle: cancelHandle
        )

        if target.isDirectory {
            var visitedDirs = Set<UInt64>()
            let totalBytes = try computeTreeBytes(
                reader: reader,
                sectorCache: sectorCache,
                entry: target,
                isJoliet: desc.isJoliet,
                ignoreMacOSMetadata: ignoreMacOSMetadata,
                depth: 0,
                visitedDirs: &visitedDirs,
                cancelHandle: cancelHandle
            )
            var copiedBytes: UInt64 = 0
            var extractVisited = Set<UInt64>()
            try extractDirectory(
                reader: reader,
                sectorCache: sectorCache,
                entry: target,
                isJoliet: desc.isJoliet,
                destinationURL: destinationURL,
                ignoreMacOSMetadata: ignoreMacOSMetadata,
                depth: 0,
                visitedDirs: &extractVisited,
                totalBytes: max(totalBytes, 1),
                copiedBytes: &copiedBytes,
                cancelHandle: cancelHandle,
                progress: progress
            )
        } else {
            var copiedBytes: UInt64 = 0
            try extractFile(
                reader: reader,
                entry: target,
                destinationURL: destinationURL,
                totalBytes: max(target.totalSizeBytes, 1),
                copiedBytes: &copiedBytes,
                cancelHandle: cancelHandle,
                progress: progress
            )
        }
    }

    /// Extracts every file and directory from the given ISO session into `destinationRoot`.
    /// Rejects case-insensitive filename collisions on macOS APFS instead of silently overwriting files.
    public static func extractAllEntries(
        from url: URL,
        sessionStartLBA: UInt64,
        to destinationRoot: URL,
        ignoreMacOSMetadata: Bool = true,
        cancelHandle: OperationCancelHandle? = nil,
        progress: (@Sendable (Double, String) -> Void)? = nil,
        lastRecordedLBA: UInt64? = nil,
        recordedRanges: [ClosedRange<UInt64>]? = nil
    ) throws {
        let reader = try RawSectorReader(url: url, recordedRanges: recordedRanges)
        defer { reader.close() }

        let vds = try parseVolumeDescriptors(reader: reader, sessionStartLBA: sessionStartLBA,
                                             cancelHandle: cancelHandle, lastRecordedLBA: lastRecordedLBA)
        guard let desc = vds.preferred else {
            throw BurnEngineError.commandFailed("无法读取光盘区段目录结构。")
        }

        let rootEntry = ParsedEntry(
            name: "",
            relativePath: "",
            isDirectory: true,
            extents: [FileExtent(lba: desc.rootExtentLBA, length: desc.rootDataLength)],
            modifiedAt: nil,
            versionNumber: 1
        )

        let sectorCache = SectorCache()
        var sizeVisited = Set<UInt64>()
        let totalBytes = try computeTreeBytes(
            reader: reader,
            sectorCache: sectorCache,
            entry: rootEntry,
            isJoliet: desc.isJoliet,
            ignoreMacOSMetadata: ignoreMacOSMetadata,
            depth: 0,
            visitedDirs: &sizeVisited,
            cancelHandle: cancelHandle
        )

        var copiedBytes: UInt64 = 0
        var extractVisited = Set<UInt64>()
        try extractDirectory(
            reader: reader,
            sectorCache: sectorCache,
            entry: rootEntry,
            isJoliet: desc.isJoliet,
            destinationURL: destinationRoot,
            ignoreMacOSMetadata: ignoreMacOSMetadata,
            depth: 0,
            visitedDirs: &extractVisited,
            totalBytes: max(totalBytes, 1),
            copiedBytes: &copiedBytes,
            cancelHandle: cancelHandle,
            progress: progress
        )
    }

    /// Creates a lightweight APFS sparse file at `destinationURL` mirroring ONLY the ISO 9660/Joliet/Rock Ridge
    /// metadata sectors (Session 1 VDS, Previous Session VDS, Main & Optional Path Tables, all directories,
    /// and properly offset SUSP CE continuation blocks) up to `nextWritableLBA * 2048` logical bytes, then closes
    /// `/dev/rdiskN` immediately before `xorriso` runs. Rejects El Torito bootable discs that cannot be safely preserved.
    public static func createSparseMetadataMirror(
        fromRawDevice url: URL,
        previousSessionStartLBA: UInt64,
        nextWritableLBA: UInt64,
        destinationURL: URL,
        cancelHandle: OperationCancelHandle? = nil,
        recordedRanges: [ClosedRange<UInt64>]? = nil
    ) throws -> SparseMirrorSummary {
        guard nextWritableLBA > previousSessionStartLBA else {
            throw BurnEngineError.multiSessionOffsetsUnavailable
        }
        let (logicalBytes, sizeOverflow) = nextWritableLBA.multipliedReportingOverflow(by: UInt64(sectorSize))
        guard !sizeOverflow, logicalBytes <= UInt64(Int64.max) else {
            throw BurnEngineError.multiSessionOffsetsUnavailable
        }

        let reader = try RawSectorReader(url: url, recordedRanges: recordedRanges)
        defer { reader.close() }

        let vds = try parseVolumeDescriptors(reader: reader, sessionStartLBA: previousSessionStartLBA, cancelHandle: cancelHandle)
        guard vds.pvd != nil else {
            throw BurnEngineError.burnFailed("未能读取原区段的 ISO 9660 主卷描述符，已停止多区段合并。")
        }
        if vds.hasElToritoBootRecord {
            throw BurnEngineError.burnFailed("原光盘包含可引导启动记录（El Torito），继续追加会破坏启动结构，已停止追加。")
        }

        let outFD = destinationURL.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else {
                errno = EINVAL
                return -1
            }
            return open(path, O_RDWR | O_CREAT | O_TRUNC, 0o600)
        }
        guard outFD >= 0 else {
            throw BurnEngineError.commandFailed("无法创建临时元数据镜像：\(String(cString: strerror(errno)))")
        }

        var succeeded = false
        defer {
            Darwin.close(outFD)
            if !succeeded {
                try? FileManager.default.removeItem(at: destinationURL)
            }
        }

        guard ftruncate(outFD, off_t(logicalBytes)) == 0 else {
            throw BurnEngineError.commandFailed("无法初始化稀疏元数据镜像：\(String(cString: strerror(errno)))")
        }

        var copiedSectors = Set<UInt64>()
        func copySectors(startLBA: UInt64, count: Int) throws {
            guard count > 0 else { return }
            let (endLBA, endOv) = startLBA.addingReportingOverflow(UInt64(count))
            guard !endOv, endLBA <= nextWritableLBA else {
                throw BurnEngineError.burnFailed("原区段目录地址超出光盘已写范围（LBA \(startLBA) + \(count) > \(nextWritableLBA)）。")
            }

            var cursor = 0
            while cursor < count {
                if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                let lba = startLBA + UInt64(cursor)
                if copiedSectors.contains(lba) {
                    cursor += 1
                    continue
                }
                var run = 1
                while cursor + run < count && run < 64 && !copiedSectors.contains(startLBA + UInt64(cursor + run)) {
                    run += 1
                }
                guard copiedSectors.count + run <= maxMetadataSectors else {
                    throw BurnEngineError.burnFailed("原区段目录元数据过大，已中止以避免耗尽临时空间。")
                }
                guard let chunk = reader.readSectors(startLBA: lba, count: run),
                      chunk.count == run * sectorSize else {
                    throw BurnEngineError.burnFailed("读取原光盘区段元数据扇区（LBA \(lba)）失败。")
                }
                try writeAll(fd: outFD, data: chunk, atOffset: lba * UInt64(sectorSize))
                for offset in 0..<run {
                    copiedSectors.insert(lba + UInt64(offset))
                }
                cursor += run
            }
        }

        // 1. Copy Session 1 VDS (LBA 16..31) when appending beyond Session 1.
        if previousSessionStartLBA > 0 {
            let s1End = min(UInt64(32), nextWritableLBA)
            if s1End > 16 {
                for lba in UInt64(16)..<s1End {
                    if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                    guard let sector = reader.readSectors(startLBA: lba, count: 1), sector.count == sectorSize else {
                        break
                    }
                    let ident = asciiString(sector, offset: 1, length: 5)
                    if ident == "CD001" && sector[0] == 0 && asciiString(sector, offset: 7, length: 23).contains("EL TORITO") {
                        throw BurnEngineError.burnFailed("原光盘包含可引导启动记录（El Torito），继续追加会破坏启动结构，已停止追加。")
                    }
                    try writeAll(fd: outFD, data: sector, atOffset: lba * UInt64(sectorSize))
                    copiedSectors.insert(lba)
                    if ident == "CD001" && sector[0] == 255 {
                        break
                    }
                }
            }
        }

        // 2. Copy Previous Session VDS (including terminator sector).
        let (prevVDSStart, prevVDSOv) = previousSessionStartLBA.addingReportingOverflow(16)
        guard !prevVDSOv else { throw BurnEngineError.multiSessionOffsetsUnavailable }
        try copySectors(startLBA: prevVDSStart, count: max(vds.vdsSectorCount, 1))

        // 3. Copy Main & Optional Path Tables and every directory extent (+ properly offset SUSP CE blocks) for PVD & SVD.
        var visitedDirs = Set<UInt64>()
        var visitedCE = Set<ContinuationAreaRef>()
        let ceSectorCache = SectorCache()

        for desc in [vds.pvd, vds.svd].compactMap({ $0 }) {
            let ptSectors = Int(ceilDiv(desc.pathTableSize, UInt64(sectorSize)))
            if ptSectors > 0 {
                for ptLBA in [desc.pathTableL, desc.optionalPathTableL, desc.pathTableM, desc.optionalPathTableM] where ptLBA > 0 {
                    try copySectors(startLBA: ptLBA, count: ptSectors)
                }
            }

            var queue: [(lba: UInt64, length: UInt64)] = [(desc.rootExtentLBA, desc.rootDataLength)]
            while !queue.isEmpty {
                if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                let current = queue.removeFirst()
                guard current.lba > 0, current.length > 0, !visitedDirs.contains(current.lba) else { continue }
                guard current.length <= maxDirectoryBytes else {
                    throw BurnEngineError.burnFailed("原光盘目录尺寸异常（超过 16 MB），已停止合并。")
                }
                visitedDirs.insert(current.lba)

                let dirSectors = Int(ceilDiv(current.length, UInt64(sectorSize)))
                try copySectors(startLBA: current.lba, count: dirSectors)

                let dirData = try readContiguousSectors(
                    readSectors: { lba, count in reader.readSectors(startLBA: lba, count: count) },
                    startLBA: current.lba,
                    sectorCount: dirSectors,
                    cancelHandle: cancelHandle
                )
                let scanResult = scanDirectoryRawStructure(
                    dirData: dirData,
                    validLength: Int(min(current.length, UInt64(dirData.count))),
                    collectSUSPCE: !desc.isJoliet
                )
                for childDir in scanResult.childDirectories where !visitedDirs.contains(childDir.lba) {
                    queue.append(childDir)
                }

                // Follow Rock Ridge / SUSP CE chains using exact sector-offset math (actualLBA = ce.lba + offset/2048).
                var ceQueue = scanResult.continuationAreas
                while !ceQueue.isEmpty {
                    let ce = ceQueue.removeFirst()
                    guard ce.lba > 0, ce.length > 0, ce.offset >= 0, !visitedCE.contains(ce) else { continue }
                    visitedCE.insert(ce)

                    let extraSectors = UInt64(ce.offset / sectorSize)
                    let inSectorOffset = ce.offset % sectorSize
                    let (actualLBA, lbaOv) = ce.lba.addingReportingOverflow(extraSectors)
                    let ceSectors = Int(ceilDiv(UInt64(inSectorOffset + ce.length), UInt64(sectorSize)))
                    guard !lbaOv, ceSectors > 0, ceSectors <= maxCESectors else {
                        throw BurnEngineError.burnFailed("原光盘 Rock Ridge 扩展元数据超出安全范围，已停止追加以保护数据。")
                    }

                    try copySectors(startLBA: actualLBA, count: ceSectors)
                    guard let ceData = ceSectorCache.readSectors(startLBA: actualLBA, count: ceSectors, fetch: { lba, cnt in
                        try? readContiguousSectors(
                            readSectors: { s, c in reader.readSectors(startLBA: s, count: c) },
                            startLBA: lba,
                            sectorCount: cnt,
                            cancelHandle: cancelHandle
                        )
                    }), inSectorOffset + ce.length <= ceData.count else {
                        throw BurnEngineError.burnFailed("无法完整读取原光盘 Rock Ridge 延续区元数据，已停止追加。")
                    }
                    let nestedCEs = extractSUSPCEEntries(in: ceData, start: inSectorOffset, end: inSectorOffset + ce.length)
                    for nested in nestedCEs where !visitedCE.contains(nested) {
                        ceQueue.append(nested)
                    }
                }
            }
        }

        succeeded = true
        return SparseMirrorSummary(
            copiedSectors: copiedSectors.count,
            logicalBytes: logicalBytes,
            directoryCount: visitedDirs.count
        )
    }

    /// Independently verifies a newly generated `xorriso` incremental track ISO against BOTH:
    /// 1. The previous session's actual on-disc directory tree (checking EVERY historical file's path, type, size, and exact payload extents,
    ///    and rejecting hybrid Joliet/Rock-Ridge discs where Rock Ridge holds files absent from Joliet!).
    /// 2. The staged payload directory (ensuring NO newly added file was silently dropped from the Joliet tree by path length or encoding limits!).
    package static func verifyMergedTrack(
        previousImageOrDevice: URL,
        outputISO: URL,
        offsets: MultiSessionOffsets,
        stagedDirectory: URL,
        preferJolietImport: Bool,
        cancelHandle: OperationCancelHandle? = nil,
        allowEmptyBaseline: Bool = false,
        recordedRanges: [ClosedRange<UInt64>]? = nil
    ) throws {
        let prevReader = try RawSectorReader(url: previousImageOrDevice, recordedRanges: recordedRanges)
        defer { prevReader.close() }
        let outReader = try RawSectorReader(url: outputISO)
        defer { outReader.close() }

        let prevVDS = try parseVolumeDescriptors(reader: prevReader, sessionStartLBA: offsets.previousSessionStartLBA, cancelHandle: cancelHandle)
        let outVDS = try parseVolumeDescriptors(reader: outReader, sessionStartLBA: 0, cancelHandle: cancelHandle)

        guard let prevPreferred = prevVDS.preferred, let outPreferred = outVDS.preferred else {
            throw BurnEngineError.burnFailed("无法独立核对合并后的目录结构，已停止追加以保护原有数据。")
        }

        if prevVDS.hasElToritoBootRecord {
            throw BurnEngineError.burnFailed("原光盘包含可引导启动记录（El Torito），已停止追加以保护启动结构。")
        }

        let prevReadBlock: (UInt64, Int) -> Data? = { lba, count in
            prevReader.readSectors(startLBA: lba, count: count)
        }
        // In the generated incremental track ISO, directory extents >= nextWritableLBA live at (lba - nextWritableLBA)
        // inside `outputISO`; untouched directory extents < nextWritableLBA live in `previousImageOrDevice`.
        let mergedReadBlock: (UInt64, Int) -> Data? = { lba, count in
            if lba >= offsets.nextWritableLBA {
                return outReader.readSectors(startLBA: lba - offsets.nextWritableLBA, count: count)
            }
            return prevReader.readSectors(startLBA: lba, count: count)
        }

        let prevCache = SectorCache()
        let prevTree = try collectFullTree(
            readSectors: prevReadBlock,
            sectorCache: prevCache,
            desc: prevPreferred,
            cancelHandle: cancelHandle
        )
        guard allowEmptyBaseline || !prevTree.isEmpty else {
            throw BurnEngineError.burnFailed("原区段目录为空或无法解析，已停止追加以保护原有数据。")
        }

        // If the previous disc has BOTH Joliet SVD and PVD (possibly with Rock Ridge),
        // verify PVD does not contain files that are absent from Joliet when importing Joliet (`-read_fs norock`).
        if preferJolietImport, let pvd = prevVDS.pvd, prevVDS.svd != nil {
            let prevPVDTree = try collectFullTree(
                readSectors: prevReadBlock,
                sectorCache: prevCache,
                desc: pvd,
                cancelHandle: cancelHandle
            )
            let prevJolietFileSignatures = Set(
                prevTree.values
                    .filter { !$0.isDirectory }
                    .map { FileExtentSignature(extents: $0.extents, totalSizeBytes: $0.totalSizeBytes) }
            )
            for (_, pvdEntry) in prevPVDTree where !pvdEntry.isDirectory {
                let sig = FileExtentSignature(extents: pvdEntry.extents, totalSizeBytes: pvdEntry.totalSizeBytes)
                if !prevJolietFileSignatures.contains(sig) {
                    throw BurnEngineError.burnFailed("原区段包含仅存在于 Rock Ridge/ISO 9660 而不在 Joliet 目录中的历史文件（\(pvdEntry.relativePath)），为避免追加后丢失该文件，已停止追加。")
                }
            }
        }

        let mergedCache = SectorCache()
        let mergedTree = try collectFullTree(
            readSectors: mergedReadBlock,
            sectorCache: mergedCache,
            desc: outPreferred,
            cancelHandle: cancelHandle
        )

        // 1. Preserve every previous entry and the exact extents of all file data.
        for (path, oldEntry) in prevTree {
            guard let newEntry = mergedTree[path] else {
                throw BurnEngineError.burnFailed("独立校验发现合并后的 Joliet/ISO 目录缺少历史文件「\(path)」，追加已停止。")
            }
            guard newEntry.isDirectory == oldEntry.isDirectory else {
                throw BurnEngineError.burnFailed("独立校验发现历史项「\(path)」类型发生变化，追加已停止。")
            }
            if !oldEntry.isDirectory {
                // xorriso can share a placeholder sector between zero-byte files
                // on re-import. There are no payload bytes at that address.
                // Keep multi-extent records strict, even when their total is zero.
                let size = oldEntry.totalSizeBytes
                let emptyPlaceholder = size == 0 && oldEntry.extents.count == 1 && newEntry.extents.count == 1
                guard newEntry.totalSizeBytes == size, emptyPlaceholder || newEntry.extents == oldEntry.extents else {
                    throw BurnEngineError.burnFailed("独立校验发现历史文件「\(path)」数据地址或大小被改动，追加已停止。")
                }
            }
        }

        // 2. Verify EVERY newly staged file/directory actually appears in the merged Joliet/ISO tree
        // (catches silent Joliet >240-char path exclusions or unsupported filename truncation!).
        let stagedExpected = try collectLocalStagedRelativePaths(at: stagedDirectory, cancelHandle: cancelHandle)
        for stagedItem in stagedExpected {
            guard let mergedEntry = mergedTree[stagedItem.relativePath],
                  mergedEntry.isDirectory == stagedItem.isDirectory else {
                throw BurnEngineError.burnFailed("新增文件「\(stagedItem.relativePath)」未能完整写入跨平台 Joliet 目录（可能路径过长或名称受限），已停止刻录以免漏刻。")
            }
            if !stagedItem.isDirectory {
                guard mergedEntry.totalSizeBytes == stagedItem.sizeBytes else {
                    throw BurnEngineError.burnFailed("新增文件「\(stagedItem.relativePath)」在合并镜像中的大小与源文件不一致，已停止刻录。")
                }
                // Newly staged non-empty file extents MUST lie at or after offsets.nextWritableLBA!
                if stagedItem.sizeBytes > 0 {
                    guard mergedEntry.extents.allSatisfy({ $0.lba >= offsets.nextWritableLBA }) else {
                        throw BurnEngineError.burnFailed("新增文件「\(stagedItem.relativePath)」的数据扇区偏移异常，已停止刻录。")
                    }
                }
            }
        }
    }

    private struct StagedVerificationItem {
        let relativePath: String
        let isDirectory: Bool
        let sizeBytes: UInt64
    }

    private static func collectLocalStagedRelativePaths(
        at root: URL,
        cancelHandle: OperationCancelHandle?
    ) throws -> [StagedVerificationItem] {
        var results: [StagedVerificationItem] = []
        func walk(dir: URL, prefix: String) throws {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            let children = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            for child in children {
                var st = stat()
                let rc = child.withUnsafeFileSystemRepresentation { path -> Int32 in
                    guard let path else { return -1 }
                    return lstat(path, &st)
                }
                guard rc == 0 else { continue }
                let fileType = st.st_mode & S_IFMT
                let isSymlink = (fileType == S_IFLNK)
                let isDir = !isSymlink && (fileType == S_IFDIR)
                let rel = prefix.isEmpty ? child.lastPathComponent : "\(prefix)/\(child.lastPathComponent)"
                if isSymlink {
                    // Symlinks are stored in Rock Ridge only; skip Joliet regular-file check.
                    continue
                }
                results.append(StagedVerificationItem(
                    relativePath: rel,
                    isDirectory: isDir,
                    sizeBytes: isDir ? 0 : UInt64(max(st.st_size, 0))
                ))
                if isDir {
                    try walk(dir: child, prefix: rel)
                }
            }
        }
        try walk(dir: root, prefix: "")
        return results
    }

    private static func collectFullTree(
        readSectors: (UInt64, Int) -> Data?,
        sectorCache: SectorCache,
        desc: VolumeDescriptorSummary,
        cancelHandle: OperationCancelHandle?,
        strict: Bool = false
    ) throws -> [String: ParsedEntry] {
        var map: [String: ParsedEntry] = [:]
        var visitedDirs = Set<UInt64>()

        func walk(lba: UInt64, length: UInt64, parentPath: String, depth: Int) throws {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            guard depth < maxRecursionDepth else {
                throw BurnEngineError.commandFailed("光盘目录嵌套层数超过安全上限（\(maxRecursionDepth) 层）。")
            }
            guard lba > 0, length > 0, visitedDirs.insert(lba).inserted else {
                if strict { throw BurnEngineError.commandFailed("ISO 目录地址无效或存在循环。") }
                return
            }

            let children = try readDirectory(
                readSectors: readSectors,
                sectorCache: sectorCache,
                extentLBA: lba,
                dataLength: length,
                isJoliet: desc.isJoliet,
                parentPath: parentPath,
                cancelHandle: cancelHandle, strict: strict
            )
            for child in children {
                map[child.relativePath] = child
                if child.isDirectory, let ext = child.extents.first {
                    try walk(lba: ext.lba, length: ext.length, parentPath: child.relativePath, depth: depth + 1)
                }
            }
        }

        try walk(lba: desc.rootExtentLBA, length: desc.rootDataLength, parentPath: "", depth: 0)
        return map
    }

    // MARK: - Internal ISO 9660 / Joliet / SUSP Parsing Helpers

    private static func parseVolumeDescriptors(
        reader: RawSectorReader,
        sessionStartLBA: UInt64,
        cancelHandle: OperationCancelHandle?,
        lastRecordedLBA: UInt64? = nil
    ) throws -> ParsedVolumeDescriptors {
        try parseVolumeDescriptors(readSectors: reader.readSectors, sessionStartLBA: sessionStartLBA,
                                   lastRecordedLBA: lastRecordedLBA, cancelHandle: cancelHandle)
    }

    private static func parseVolumeDescriptors(
        readSectors: (UInt64, Int) -> Data?, sessionStartLBA: UInt64,
        lastRecordedLBA: UInt64?, cancelHandle: OperationCancelHandle?
    ) throws -> ParsedVolumeDescriptors {
        let (vdsBase, baseOv) = sessionStartLBA.addingReportingOverflow(16)
        guard !baseOv else {
            throw BurnEngineError.commandFailed("无效的光盘区段起始地址（\(sessionStartLBA)）。")
        }

        var pvd: VolumeDescriptorSummary?
        var svd: VolumeDescriptorSummary?
        var hasElTorito = false
        var sectorsRead = 0
        var primarySectorLBA: UInt64?
        var primarySector: Data?
        var terminated = false
        let maxVDS = 64

        for offset in 0..<maxVDS {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            let (lba, ov) = vdsBase.addingReportingOverflow(UInt64(offset))
            guard !ov, lba <= (lastRecordedLBA ?? UInt64.max),
                  let sector = readSectors(lba, 1),
                  sector.count >= 190 else {
                break
            }
            let ident = asciiString(sector, offset: 1, length: 5)
            guard ident == "CD001" else {
                break
            }
            sectorsRead = offset + 1
            let type = sector[0]
            if type == 0 {
                let bootSystemID = asciiString(sector, offset: 7, length: 32)
                if bootSystemID.contains("EL TORITO") {
                    hasElTorito = true
                }
            } else if type == 1 && pvd == nil {
                primarySectorLBA = lba
                primarySector = sector
                let label = asciiString(sector, offset: 40, length: 32).trimmingCharacters(in: .whitespacesAndNewlines)
                pvd = VolumeDescriptorSummary(
                    isJoliet: false,
                    volumeLabel: label.isEmpty ? nil : label,
                    volumeSpaceBlocks: UInt64(readUInt32LE(sector, offset: 80)),
                    pathTableSize: UInt64(readUInt32LE(sector, offset: 132)),
                    pathTableL: UInt64(readUInt32LE(sector, offset: 140)),
                    optionalPathTableL: UInt64(readUInt32LE(sector, offset: 144)),
                    pathTableM: UInt64(readUInt32BE(sector, offset: 148)),
                    optionalPathTableM: UInt64(readUInt32BE(sector, offset: 152)),
                    rootExtentLBA: UInt64(readUInt32LE(sector, offset: 158)),
                    rootDataLength: UInt64(readUInt32LE(sector, offset: 166))
                )
            } else if type == 2 && svd == nil {
                if sector[88] == 0x25, sector[89] == 0x2F,
                   (sector[90] == 0x40 || sector[90] == 0x43 || sector[90] == 0x45) {
                    let label = decodeUTF16BE(sector.subdata(in: 40..<72))
                    svd = VolumeDescriptorSummary(
                        isJoliet: true,
                        volumeLabel: label,
                        volumeSpaceBlocks: UInt64(readUInt32LE(sector, offset: 80)),
                        pathTableSize: UInt64(readUInt32LE(sector, offset: 132)),
                        pathTableL: UInt64(readUInt32LE(sector, offset: 140)),
                        optionalPathTableL: UInt64(readUInt32LE(sector, offset: 144)),
                        pathTableM: UInt64(readUInt32BE(sector, offset: 148)),
                        optionalPathTableM: UInt64(readUInt32BE(sector, offset: 152)),
                        rootExtentLBA: UInt64(readUInt32LE(sector, offset: 158)),
                        rootDataLength: UInt64(readUInt32LE(sector, offset: 166))
                    )
                }
            } else if type == 255 {
                terminated = true
                break
            }
        }

        return ParsedVolumeDescriptors(pvd: pvd, svd: svd, hasElToritoBootRecord: hasElTorito,
                                       vdsSectorCount: sectorsRead, primarySectorLBA: primarySectorLBA,
                                       primarySector: primarySector, terminated: terminated)
    }

    private static func readDirectory(
        readSectors: (UInt64, Int) -> Data?,
        sectorCache: SectorCache,
        extentLBA: UInt64,
        dataLength: UInt64,
        isJoliet: Bool,
        parentPath: String,
        cancelHandle: OperationCancelHandle?,
        strict: Bool = false
    ) throws -> [ParsedEntry] {
        guard extentLBA > 0, dataLength > 0 else {
            return []
        }
        guard dataLength <= maxDirectoryBytes else {
            throw BurnEngineError.commandFailed("光盘目录尺寸超过安全上限（16 MB），无法完整解析。")
        }
        let sectorCount = Int(ceilDiv(dataLength, UInt64(sectorSize)))
        let dirData = try readContiguousSectors(readSectors: readSectors, startLBA: extentLBA, sectorCount: sectorCount, cancelHandle: cancelHandle)
        let validLen = Int(min(dataLength, UInt64(dirData.count)))
        if strict {
            guard validLen >= 34, dirData[0] >= 34, dirData[0] <= sectorSize,
                  dirData[32] == 1, dirData[33] == 0 else {
                throw BurnEngineError.commandFailed("ISO 目录缺少有效的自引用记录。")
            }
        }

        var rawEntries: [ParsedEntry] = []
        var pendingName: String?
        var pendingVersion: Int = 1
        var pendingExtents: [FileExtent] = []
        var pendingModifiedAt: Date?

        var pos = 0
        while pos < validLen {
            let recLen = Int(dirData[pos])
            if recLen == 0 {
                let nextSector = ((pos / sectorSize) + 1) * sectorSize
                pos = nextSector
                continue
            }
            let sectorEnd = min(((pos / sectorSize) + 1) * sectorSize, validLen)
            guard recLen >= 34, pos + recLen <= sectorEnd else {
                if strict { throw BurnEngineError.commandFailed("ISO 目录记录长度无效。") }
                pos = sectorEnd
                continue
            }

            let eaRecordLength = UInt64(dirData[pos + 1])
            let rawChildLBA = UInt64(readUInt32LE(dirData, offset: pos + 2))
            let childLen = UInt64(readUInt32LE(dirData, offset: pos + 10))
            let modifiedAt = parseISORecordingDate(dirData, offset: pos + 18)
            let flags = dirData[pos + 25]
            let fileUnitSize = dirData[pos + 26]
            let interleaveGapSize = dirData[pos + 27]
            let isDirectory = (flags & 0x02) != 0
            let isAssociatedFile = (flags & 0x04) != 0
            let isMultiExtent = (flags & 0x80) != 0
            let nameLen = Int(dirData[pos + 32])
            let nameStart = pos + 33
            let nameEnd = nameStart + nameLen

            let currentRecordEnd = pos + recLen
            pos = currentRecordEnd

            guard nameEnd <= currentRecordEnd else {
                if strict { throw BurnEngineError.commandFailed("ISO 目录记录的文件名越界。") }
                continue
            }

            // Skip "." (0x00), ".." (0x01), and ISO 9660 Associated Files (bit 2, e.g. Apple Resource Forks).
            if isAssociatedFile { continue }
            if nameLen == 1 && (dirData[nameStart] == 0x00 || dirData[nameStart] == 0x01) { continue }

            if fileUnitSize != 0 || interleaveGapSize != 0 {
                throw BurnEngineError.commandFailed("光盘包含交错存储文件（Interleaved ISO 9660），为避免读取损坏数据，已停止直接读取。")
            }

            let (dataStartLBA, lbaOv) = rawChildLBA.addingReportingOverflow(eaRecordLength)
            guard !lbaOv else {
                throw BurnEngineError.commandFailed("光盘目录记录的扇区偏移异常（整数溢出）。")
            }

            let nameSlice = dirData.subdata(in: nameStart..<nameEnd)
            let decoded: (name: String, version: Int)?
            if isJoliet {
                decoded = decodeJolietFilenameWithVersion(nameSlice)
            } else {
                let suStart = nameEnd + (nameLen % 2 == 0 ? 1 : 0)
                if let rrName = extractRockRidgeNMName(
                    readSectors: readSectors,
                    sectorCache: sectorCache,
                    data: dirData,
                    suStart: suStart,
                    suEnd: currentRecordEnd
                ) {
                    decoded = (rrName, 1)
                } else {
                    decoded = decodeISO9660FilenameWithVersion(nameSlice, isDirectory: isDirectory)
                }
            }

            guard let clean = decoded, StagingPlanner.isValidStagedName(clean.name) else {
                if strict { throw BurnEngineError.commandFailed("ISO 目录包含无法解析的文件名。") }
                continue
            }

            let extent = FileExtent(lba: dataStartLBA, length: childLen)
            if !isDirectory && isMultiExtent {
                if let existingPending = pendingName, existingPending != clean.name {
                    throw BurnEngineError.commandFailed("光盘目录中多段文件「\(existingPending)」缺少结尾段，文件结构不完整。")
                }
                if pendingName == clean.name {
                    pendingExtents.append(extent)
                } else {
                    pendingName = clean.name
                    pendingVersion = clean.version
                    pendingExtents = [extent]
                    pendingModifiedAt = modifiedAt
                }
                continue
            }

            let finalExtents: [FileExtent]
            let finalModified: Date?
            let finalVersion: Int
            if !isDirectory, let existingPending = pendingName {
                guard existingPending == clean.name else {
                    throw BurnEngineError.commandFailed("光盘目录中多段文件「\(existingPending)」缺少结尾段，文件结构不完整。")
                }
                pendingExtents.append(extent)
                finalExtents = pendingExtents
                finalModified = pendingModifiedAt ?? modifiedAt
                finalVersion = max(pendingVersion, clean.version)
                pendingName = nil
                pendingExtents = []
                pendingModifiedAt = nil
            } else {
                finalExtents = [extent]
                finalModified = modifiedAt
                finalVersion = clean.version
            }

            let relPath = parentPath.isEmpty ? clean.name : "\(parentPath)/\(clean.name)"
            rawEntries.append(
                ParsedEntry(
                    name: clean.name,
                    relativePath: relPath,
                    isDirectory: isDirectory,
                    extents: finalExtents,
                    modifiedAt: finalModified,
                    versionNumber: finalVersion
                )
            )
        }

        if let unclosed = pendingName {
            throw BurnEngineError.commandFailed("光盘目录中多段文件「\(unclosed)」缺少结尾段，文件结构不完整。")
        }

        // Deduplicate ISO 9660 multi-version records (`FILE.TXT;1` vs `FILE.TXT;2`) by keeping the highest version number.
        var byExactName: [String: ParsedEntry] = [:]
        var orderedNames: [String] = []
        for entry in rawEntries {
            if let existing = byExactName[entry.name] {
                if entry.versionNumber >= existing.versionNumber {
                    byExactName[entry.name] = entry
                }
            } else {
                byExactName[entry.name] = entry
                orderedNames.append(entry.name)
            }
        }
        return orderedNames.compactMap { byExactName[$0] }
    }

    private static func resolveEntry(
        reader: RawSectorReader,
        sectorCache: SectorCache,
        root: VolumeDescriptorSummary,
        components: [String],
        expectedExtentLBA: UInt64?,
        cancelHandle: OperationCancelHandle?
    ) throws -> ParsedEntry {
        var currentLBA = root.rootExtentLBA
        var currentLen = root.rootDataLength
        var currentPath = ""
        var resolved: ParsedEntry?

        for (index, component) in components.enumerated() {
            let children = try readDirectory(
                readSectors: { lba, count in reader.readSectors(startLBA: lba, count: count) },
                sectorCache: sectorCache,
                extentLBA: currentLBA,
                dataLength: currentLen,
                isJoliet: root.isJoliet,
                parentPath: currentPath,
                cancelHandle: cancelHandle
            )
            let isLast = (index + 1 == components.count)
            let exactMatches = children.filter { $0.name == component }
            let matched: ParsedEntry?
            if isLast, let expectedExtentLBA,
               let byExtent = exactMatches.first(where: { $0.primaryExtentLBA == expectedExtentLBA }) {
                matched = byExtent
            } else if exactMatches.count == 1 {
                matched = exactMatches.first
            } else if exactMatches.count > 1 {
                matched = exactMatches.max(by: { $0.versionNumber < $1.versionNumber })
            } else {
                let folded = component.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
                let ciMatches = children.filter { $0.name.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX")) == folded }
                matched = ciMatches.count == 1 ? ciMatches.first : nil
            }
            guard let found = matched else {
                throw BurnEngineError.sourceUnavailable(components.joined(separator: "/"))
            }
            resolved = found
            if !isLast {
                guard found.isDirectory, let firstExtent = found.extents.first else {
                    throw BurnEngineError.sourceUnavailable(components.joined(separator: "/"))
                }
                currentLBA = firstExtent.lba
                currentLen = firstExtent.length
                currentPath = found.relativePath
            }
        }

        guard let resolved else {
            throw BurnEngineError.sourceUnavailable(components.joined(separator: "/"))
        }
        return resolved
    }

    private static func computeTreeBytes(
        reader: RawSectorReader,
        sectorCache: SectorCache,
        entry: ParsedEntry,
        isJoliet: Bool,
        ignoreMacOSMetadata: Bool,
        depth: Int,
        visitedDirs: inout Set<UInt64>,
        cancelHandle: OperationCancelHandle?
    ) throws -> UInt64 {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        if !entry.isDirectory {
            return entry.totalSizeBytes
        }
        guard depth < maxRecursionDepth else {
            throw BurnEngineError.commandFailed("光盘目录嵌套超过 \(maxRecursionDepth) 层，无法安全完整导出。")
        }
        guard let ext = entry.extents.first, ext.lba > 0 else { return 0 }
        guard visitedDirs.insert(ext.lba).inserted else { return 0 }
        let children = try readDirectory(
            readSectors: { lba, count in reader.readSectors(startLBA: lba, count: count) },
            sectorCache: sectorCache,
            extentLBA: ext.lba,
            dataLength: ext.length,
            isJoliet: isJoliet,
            parentPath: entry.relativePath,
            cancelHandle: cancelHandle
        )
        var total: UInt64 = 0
        for child in children {
            if ignoreMacOSMetadata && StagingPlanner.isMacOSMetadataJunk(child.name) { continue }
            total += try computeTreeBytes(
                reader: reader,
                sectorCache: sectorCache,
                entry: child,
                isJoliet: isJoliet,
                ignoreMacOSMetadata: ignoreMacOSMetadata,
                depth: depth + 1,
                visitedDirs: &visitedDirs,
                cancelHandle: cancelHandle
            )
        }
        return total
    }

    private static func extractDirectory(
        reader: RawSectorReader,
        sectorCache: SectorCache,
        entry: ParsedEntry,
        isJoliet: Bool,
        destinationURL: URL,
        ignoreMacOSMetadata: Bool,
        depth: Int,
        visitedDirs: inout Set<UInt64>,
        totalBytes: UInt64,
        copiedBytes: inout UInt64,
        cancelHandle: OperationCancelHandle?,
        progress: (@Sendable (Double, String) -> Void)?
    ) throws {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        guard depth < maxRecursionDepth else {
            throw BurnEngineError.commandFailed("光盘目录嵌套超过 \(maxRecursionDepth) 层，已停止导出以免遗漏子目录。")
        }
        guard let ext = entry.extents.first, ext.lba > 0 else { return }
        guard visitedDirs.insert(ext.lba).inserted else { return }

        try FileManager.default.createDirectory(at: destinationURL, withIntermediateDirectories: true)
        let children = try readDirectory(
            readSectors: { lba, count in reader.readSectors(startLBA: lba, count: count) },
            sectorCache: sectorCache,
            extentLBA: ext.lba,
            dataLength: ext.length,
            isJoliet: isJoliet,
            parentPath: entry.relativePath,
            cancelHandle: cancelHandle
        )

        // Prevent silent overwrites on macOS default case-insensitive APFS when a disc holds case-variant siblings.
        let locale = Locale(identifier: "en_US_POSIX")
        var seenFoldedNames: [String: String] = [:]

        for child in children {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            if ignoreMacOSMetadata && StagingPlanner.isMacOSMetadataJunk(child.name) { continue }
            guard StagingPlanner.isValidStagedName(child.name) else {
                throw BurnEngineError.invalidStagedName(child.name)
            }
            let folded = child.name.folding(options: .caseInsensitive, locale: locale)
            if let existing = seenFoldedNames[folded] {
                throw BurnEngineError.commandFailed("光盘目录中存在仅大小写不同的重名项（\(existing) 与 \(child.name)），为避免在 macOS 文件系统上相互覆盖，已停止导出。")
            }
            seenFoldedNames[folded] = child.name

            let childDest = destinationURL.appendingPathComponent(child.name, isDirectory: child.isDirectory)
            if child.isDirectory {
                try extractDirectory(
                    reader: reader,
                    sectorCache: sectorCache,
                    entry: child,
                    isJoliet: isJoliet,
                    destinationURL: childDest,
                    ignoreMacOSMetadata: ignoreMacOSMetadata,
                    depth: depth + 1,
                    visitedDirs: &visitedDirs,
                    totalBytes: totalBytes,
                    copiedBytes: &copiedBytes,
                    cancelHandle: cancelHandle,
                    progress: progress
                )
            } else {
                try extractFile(
                    reader: reader,
                    entry: child,
                    destinationURL: childDest,
                    totalBytes: totalBytes,
                    copiedBytes: &copiedBytes,
                    cancelHandle: cancelHandle,
                    progress: progress
                )
            }
        }
    }

    private static func extractFile(
        reader: RawSectorReader,
        entry: ParsedEntry,
        destinationURL: URL,
        totalBytes: UInt64,
        copiedBytes: inout UInt64,
        cancelHandle: OperationCancelHandle?,
        progress: (@Sendable (Double, String) -> Void)?
    ) throws {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        let fm = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let tempFile = parentDir.appendingPathComponent(".\(destinationURL.lastPathComponent).discdeck-tmp-\(UUID().uuidString)")
        let outFD = tempFile.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else {
                errno = EINVAL
                return -1
            }
            return open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        }
        guard outFD >= 0 else {
            throw BurnEngineError.commandFailed("无法创建目标文件「\(destinationURL.lastPathComponent)」：\(String(cString: strerror(errno)))")
        }

        var finished = false
        defer {
            Darwin.close(outFD)
            if !finished {
                try? fm.removeItem(at: tempFile)
            }
        }

        let chunkSectors = 128 // 256 KB per aligned read
        var writeOffset: UInt64 = 0

        for extent in entry.extents {
            var remaining = extent.length
            var currentLBA = extent.lba

            while remaining > 0 {
                if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                let sectorsToRead = Int(min(UInt64(chunkSectors), ceilDiv(remaining, UInt64(sectorSize))))
                guard let raw = reader.readSectors(startLBA: currentLBA, count: sectorsToRead), !raw.isEmpty else {
                    throw BurnEngineError.commandFailed("读取光盘文件「\(entry.name)」扇区（LBA \(currentLBA)）失败。")
                }
                let validCount = Int(min(remaining, UInt64(raw.count)))
                guard validCount > 0 else {
                    throw BurnEngineError.commandFailed("读取光盘文件「\(entry.name)」提前结束。")
                }
                let slice = validCount == raw.count ? raw : raw.prefix(validCount)
                try writeAll(fd: outFD, data: slice, atOffset: writeOffset)
                writeOffset += UInt64(validCount)
                copiedBytes += UInt64(validCount)
                remaining -= UInt64(validCount)
                currentLBA += UInt64(sectorsToRead)

                let fraction = min(Double(copiedBytes) / Double(max(totalBytes, 1)), 1.0)
                progress?(fraction, entry.name)
            }
        }

        if let modified = entry.modifiedAt {
            try? fm.setAttributes([.modificationDate: modified], ofItemAtPath: tempFile.path)
        }

        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tempFile)
        } else {
            try fm.moveItem(at: tempFile, to: destinationURL)
        }
        finished = true
    }

    private struct RawDirectoryScan {
        let childDirectories: [(lba: UInt64, length: UInt64)]
        let continuationAreas: [ContinuationAreaRef]
    }

    private static func scanDirectoryRawStructure(
        dirData: Data,
        validLength: Int,
        collectSUSPCE: Bool
    ) -> RawDirectoryScan {
        var childDirs: [(lba: UInt64, length: UInt64)] = []
        var ceAreas: [ContinuationAreaRef] = []

        var pos = 0
        while pos < validLength {
            let recLen = Int(dirData[pos])
            if recLen == 0 {
                pos = ((pos / sectorSize) + 1) * sectorSize
                continue
            }
            let sectorEnd = min(((pos / sectorSize) + 1) * sectorSize, validLength)
            guard recLen >= 34, pos + recLen <= sectorEnd else {
                pos = sectorEnd
                continue
            }
            let childLBA = UInt64(readUInt32LE(dirData, offset: pos + 2))
            let childLen = UInt64(readUInt32LE(dirData, offset: pos + 10))
            let flags = dirData[pos + 25]
            let isDirectory = (flags & 0x02) != 0
            let nameLen = Int(dirData[pos + 32])
            let nameStart = pos + 33
            let nameEnd = nameStart + nameLen

            if nameEnd <= pos + recLen {
                let isDotOrDotDot = (nameLen == 1) && (dirData[nameStart] == 0x00 || dirData[nameStart] == 0x01)
                if isDirectory && !isDotOrDotDot && childLBA > 0 && childLen > 0 {
                    childDirs.append((lba: childLBA, length: childLen))
                }
                if collectSUSPCE {
                    let suStart = nameEnd + (nameLen % 2 == 0 ? 1 : 0)
                    if suStart + 4 <= pos + recLen {
                        ceAreas.append(contentsOf: extractSUSPCEEntries(in: dirData, start: suStart, end: pos + recLen))
                    }
                }
            }
            pos += recLen
        }
        return RawDirectoryScan(childDirectories: childDirs, continuationAreas: ceAreas)
    }

    private static func extractSUSPCEEntries(in data: Data, start: Int, end: Int) -> [ContinuationAreaRef] {
        var results: [ContinuationAreaRef] = []
        var cursor = start
        while cursor + 4 <= end {
            let sig0 = data[cursor]
            let sig1 = data[cursor + 1]
            let len = Int(data[cursor + 2])
            guard len >= 4, cursor + len <= end else { break }
            if sig0 == 0x43 && sig1 == 0x45 && len >= 28 { // 'C', 'E'
                let ceLBA = UInt64(readUInt32LE(data, offset: cursor + 4))
                let ceOffset = Int(readUInt32LE(data, offset: cursor + 12))
                let ceLength = Int(readUInt32LE(data, offset: cursor + 20))
                if ceLBA > 0 && ceLength > 0 && ceOffset >= 0 {
                    results.append(ContinuationAreaRef(lba: ceLBA, offset: ceOffset, length: ceLength))
                }
            } else if sig0 == 0x53 && sig1 == 0x54 { // 'S', 'T' terminator
                break
            }
            cursor += len
        }
        return results
    }

    private static func extractRockRidgeNMName(
        readSectors: (UInt64, Int) -> Data?,
        sectorCache: SectorCache,
        data: Data,
        suStart: Int,
        suEnd: Int
    ) -> String? {
        guard suStart + 4 <= suEnd else { return nil }
        var nameBytes = Data()
        var foundNM = false
        var visitedCE = Set<ContinuationAreaRef>()

        func walk(buffer: Data, start: Int, end: Int, depth: Int) {
            guard depth < 8 else { return }
            var cursor = start
            var pendingCE: ContinuationAreaRef?
            while cursor + 4 <= end {
                let sig0 = buffer[cursor]
                let sig1 = buffer[cursor + 1]
                let len = Int(buffer[cursor + 2])
                guard len >= 4, cursor + len <= end else { break }
                if sig0 == 0x4E && sig1 == 0x4D && len >= 5 { // 'N', 'M'
                    let flags = buffer[cursor + 4]
                    if (flags & 0x06) == 0 {
                        foundNM = true
                        if len > 5 {
                            nameBytes.append(buffer.subdata(in: (cursor + 5)..<(cursor + len)))
                        }
                    }
                } else if sig0 == 0x43 && sig1 == 0x45 && len >= 28 { // 'C', 'E'
                    let ceLBA = UInt64(readUInt32LE(buffer, offset: cursor + 4))
                    let ceOffset = Int(readUInt32LE(buffer, offset: cursor + 12))
                    let ceLength = Int(readUInt32LE(buffer, offset: cursor + 20))
                    if ceLBA > 0 && ceLength > 0 && ceOffset >= 0 {
                        pendingCE = ContinuationAreaRef(lba: ceLBA, offset: ceOffset, length: ceLength)
                    }
                } else if sig0 == 0x53 && sig1 == 0x54 { // 'S', 'T'
                    break
                }
                cursor += len
            }
            if let ce = pendingCE, visitedCE.insert(ce).inserted {
                // Exact SUSP CE addressing: advance LBA by offset / 2048 and read only the needed sectors.
                let extraSectors = UInt64(ce.offset / sectorSize)
                let inSectorOffset = ce.offset % sectorSize
                let (actualLBA, lbaOv) = ce.lba.addingReportingOverflow(extraSectors)
                let neededSectors = Int(ceilDiv(UInt64(inSectorOffset + ce.length), UInt64(sectorSize)))
                if !lbaOv, neededSectors > 0, neededSectors <= maxCESectors,
                   let ceBuf = sectorCache.readSectors(startLBA: actualLBA, count: neededSectors, fetch: readSectors),
                   inSectorOffset + ce.length <= ceBuf.count {
                    walk(buffer: ceBuf, start: inSectorOffset, end: inSectorOffset + ce.length, depth: depth + 1)
                }
            }
        }

        walk(buffer: data, start: suStart, end: suEnd, depth: 0)
        guard foundNM, !nameBytes.isEmpty else { return nil }
        return String(decoding: nameBytes, as: UTF8.self)
    }

    private static func readContiguousSectors(
        readSectors: (UInt64, Int) -> Data?,
        startLBA: UInt64,
        sectorCount: Int,
        cancelHandle: OperationCancelHandle?
    ) throws -> Data {
        var result = Data()
        result.reserveCapacity(sectorCount * sectorSize)
        var offset = 0
        while offset < sectorCount {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            let batch = min(sectorCount - offset, 128)
            let (lba, ov) = startLBA.addingReportingOverflow(UInt64(offset))
            guard !ov,
                  let chunk = readSectors(lba, batch),
                  chunk.count == batch * sectorSize else {
                throw BurnEngineError.commandFailed("读取光盘目录扇区（LBA \(startLBA) + \(offset)）失败。")
            }
            result.append(chunk)
            offset += batch
        }
        return result
    }

    private static func writeAll(fd: Int32, data: Data, atOffset offset: UInt64) throws {
        var written = 0
        try data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            while written < data.count {
                let n = pwrite(fd, base.advanced(by: written), data.count - written, off_t(offset) + off_t(written))
                if n > 0 {
                    written += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    throw BurnEngineError.commandFailed("写入本地文件失败：\(String(cString: strerror(errno)))")
                }
            }
        }
    }

    /// Decodes a UTF-16BE Joliet filename and strips Windows IMAPI2 / ISO 9660 `;1` version suffixes.
    package static func decodeJolietFilename(_ raw: Data) -> String? {
        decodeJolietFilenameWithVersion(raw)?.name
    }

    private static func decodeJolietFilenameWithVersion(_ raw: Data) -> (name: String, version: Int)? {
        guard raw.count >= 2 else { return nil }
        var units: [UInt16] = []
        units.reserveCapacity(raw.count / 2)
        var i = 0
        while i + 1 < raw.count {
            let code = (UInt16(raw[i]) << 8) | UInt16(raw[i + 1])
            if code == 0 { break }
            units.append(code)
            i += 2
        }
        guard !units.isEmpty else { return nil }
        let decoded = String(decoding: units, as: UTF16.self)
        return splitISOVersionSuffix(decoded, stripTrailingDot: false)
    }

    package static func decodeISO9660Filename(_ raw: Data, isDirectory: Bool) -> String? {
        decodeISO9660FilenameWithVersion(raw, isDirectory: isDirectory)?.name
    }

    private static func decodeISO9660FilenameWithVersion(_ raw: Data, isDirectory: Bool) -> (name: String, version: Int)? {
        guard !raw.isEmpty else { return nil }
        let decoded = String(decoding: raw, as: UTF8.self)
        return splitISOVersionSuffix(decoded, stripTrailingDot: !isDirectory)
    }

    package static func stripISOVersionSuffix(_ raw: String, stripTrailingDot: Bool) -> String {
        splitISOVersionSuffix(raw, stripTrailingDot: stripTrailingDot).name
    }

    private static func splitISOVersionSuffix(_ raw: String, stripTrailingDot: Bool) -> (name: String, version: Int) {
        var name = raw
        var version = 1
        if let semiIdx = name.lastIndex(of: ";") {
            let suffix = name[name.index(after: semiIdx)...]
            if !suffix.isEmpty && suffix.allSatisfy(\.isASCII) && suffix.allSatisfy(\.isNumber),
               let parsedVer = Int(suffix) {
                version = parsedVer
                name = String(name[..<semiIdx])
            }
        }
        if stripTrailingDot && name.hasSuffix(".") && name.count > 1 {
            name.removeLast()
        }
        return (name, version)
    }

    private static func decodeUTF16BE(_ data: Data) -> String? {
        guard data.count >= 2 else { return nil }
        var units: [UInt16] = []
        units.reserveCapacity(data.count / 2)
        var i = 0
        while i + 1 < data.count {
            let code = (UInt16(data[i]) << 8) | UInt16(data[i + 1])
            if code == 0 { break }
            units.append(code)
            i += 2
        }
        let decoded = String(decoding: units, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    private static func parseISORecordingDate(_ data: Data, offset: Int) -> Date? {
        guard offset + 7 <= data.count else { return nil }
        let year = 1900 + Int(data[offset])
        let month = Int(data[offset + 1])
        let day = Int(data[offset + 2])
        let hour = Int(data[offset + 3])
        let minute = Int(data[offset + 4])
        let second = Int(data[offset + 5])
        let tzQuarterHours = Int(Int8(bitPattern: data[offset + 6]))
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }

        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone(secondsFromGMT: tzQuarterHours * 15 * 60) ?? TimeZone(secondsFromGMT: 0)
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return comps.date
    }

    private static func asciiString(_ data: Data, offset: Int, length: Int) -> String {
        guard offset >= 0, offset + length <= data.count else { return "" }
        let slice = data.subdata(in: offset..<(offset + length))
        let trimmed = slice.prefix(while: { $0 != 0 })
        return String(decoding: trimmed, as: UTF8.self)
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt32BE(_ data: Data, offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }

    private static func ceilDiv(_ value: UInt64, _ divisor: UInt64) -> UInt64 {
        guard value > 0 else { return 0 }
        return (value - 1) / divisor + 1
    }
}
