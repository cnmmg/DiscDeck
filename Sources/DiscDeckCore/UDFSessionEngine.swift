import CryptoKit
import Darwin
import Foundation

// MARK: - Public Models for Live UDF ("U-Disk Mode" / Windows Live File System)

public enum UDFPartitionKind: String, Codable, Sendable, Equatable {
    case physical
    case virtualVAT
    case sparable
    case metadata
}

public struct UDFVolumeInfo: Codable, Sendable, Equatable {
    public var volumeName: String
    public var udfRevision: UInt16
    public var tagSerialNumber: UInt16
    public var sectorSize: Int
    public var sessionStartLBA: UInt64
    public var avdpLBA: UInt64
    public var mainVDS: UDFSpec.ExtentAd
    public var reserveVDS: UDFSpec.ExtentAd
    public var integrityExtent: UDFSpec.ExtentAd
    public var partitionStartLBA: UInt32
    public var partitionLengthBlocks: UInt32
    public var partitionAccessType: UInt32
    public var hasVirtualPartition: Bool
    public var physicalPartitionRef: UInt16
    public var virtualPartitionRef: UInt16?
    public var metadataPartitionRef: UInt16?
    public var fsdLocation: UDFSpec.LBAddr
    public var rootDirectoryICB: UDFSpec.LongAd
    public var vatICBLBA: UInt64?
    public var vatICBPBN: UInt32?
    public var previousVATICBPBN: UInt32?
    public var vatIsUDF200: Bool
    public var vatEntryCount: Int
    public var numberOfFiles: UInt32
    public var numberOfDirectories: UInt32
    public var nextUniqueID: UInt64
    /// Whether the VAT search passed unreadable sectors, nonzero padding, or more than 32 zero sectors.
    public var vatRecoveredFromOlderSnapshot: Bool = false
    public var vatICBSectorSHA256: String? = nil
    public var vatPayloadSHA256: String? = nil
    public var vdsTagSerialConsistent: Bool = false
    public var vatExtentPhysicalRuns: [UDFPhysicalExtentRun] = []

    public var revisionString: String {
        let major = (udfRevision >> 8) & 0xFF
        let minor = udfRevision & 0xFF
        return String(format: "%x.%02x", major, minor)
    }
}

extension UDFVolumeInfo {
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            volumeName: try values.decode(String.self, forKey: .volumeName),
            udfRevision: try values.decode(UInt16.self, forKey: .udfRevision),
            tagSerialNumber: try values.decode(UInt16.self, forKey: .tagSerialNumber),
            sectorSize: try values.decode(Int.self, forKey: .sectorSize),
            sessionStartLBA: try values.decode(UInt64.self, forKey: .sessionStartLBA),
            avdpLBA: try values.decode(UInt64.self, forKey: .avdpLBA),
            mainVDS: try values.decode(UDFSpec.ExtentAd.self, forKey: .mainVDS),
            reserveVDS: try values.decode(UDFSpec.ExtentAd.self, forKey: .reserveVDS),
            integrityExtent: try values.decode(UDFSpec.ExtentAd.self, forKey: .integrityExtent),
            partitionStartLBA: try values.decode(UInt32.self, forKey: .partitionStartLBA),
            partitionLengthBlocks: try values.decode(UInt32.self, forKey: .partitionLengthBlocks),
            partitionAccessType: try values.decode(UInt32.self, forKey: .partitionAccessType),
            hasVirtualPartition: try values.decode(Bool.self, forKey: .hasVirtualPartition),
            physicalPartitionRef: try values.decode(UInt16.self, forKey: .physicalPartitionRef),
            virtualPartitionRef: try values.decodeIfPresent(UInt16.self, forKey: .virtualPartitionRef),
            metadataPartitionRef: try values.decodeIfPresent(UInt16.self, forKey: .metadataPartitionRef),
            fsdLocation: try values.decode(UDFSpec.LBAddr.self, forKey: .fsdLocation),
            rootDirectoryICB: try values.decode(UDFSpec.LongAd.self, forKey: .rootDirectoryICB),
            vatICBLBA: try values.decodeIfPresent(UInt64.self, forKey: .vatICBLBA),
            vatICBPBN: try values.decodeIfPresent(UInt32.self, forKey: .vatICBPBN),
            previousVATICBPBN: try values.decodeIfPresent(UInt32.self, forKey: .previousVATICBPBN),
            vatIsUDF200: try values.decode(Bool.self, forKey: .vatIsUDF200),
            vatEntryCount: try values.decode(Int.self, forKey: .vatEntryCount),
            numberOfFiles: try values.decode(UInt32.self, forKey: .numberOfFiles),
            numberOfDirectories: try values.decode(UInt32.self, forKey: .numberOfDirectories),
            nextUniqueID: try values.decode(UInt64.self, forKey: .nextUniqueID),
            vatRecoveredFromOlderSnapshot: try values.decodeIfPresent(Bool.self, forKey: .vatRecoveredFromOlderSnapshot) ?? false,
            vatICBSectorSHA256: try values.decodeIfPresent(String.self, forKey: .vatICBSectorSHA256),
            vatPayloadSHA256: try values.decodeIfPresent(String.self, forKey: .vatPayloadSHA256),
            vdsTagSerialConsistent: try values.decodeIfPresent(Bool.self, forKey: .vdsTagSerialConsistent) ?? false,
            vatExtentPhysicalRuns: try values.decodeIfPresent([UDFPhysicalExtentRun].self, forKey: .vatExtentPhysicalRuns) ?? []
        )
    }
}

public struct UDFVATSnapshotSummary: Codable, Sendable, Equatable {
    public var index: Int
    public var vatICBLBA: UInt64
    public var vatICBPBN: UInt32
    public var previousVATICBPBN: UInt32
    public var volumeName: String
    public var numberOfFiles: UInt32
    public var numberOfDirectories: UInt32
    public var vatEntryCount: Int
    public var timestamp: Date?
}

public struct UDFDiscEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String { relativePath }
    public var name: String
    public var relativePath: String
    public var isDirectory: Bool
    public var isSymlink: Bool
    public var sizeBytes: UInt64
    public var modifiedAt: Date?
    public var icb: UDFSpec.LongAd
    public var uniqueID: UInt64

    public init(
        name: String,
        relativePath: String,
        isDirectory: Bool,
        isSymlink: Bool = false,
        sizeBytes: UInt64,
        modifiedAt: Date?,
        icb: UDFSpec.LongAd,
        uniqueID: UInt64
    ) {
        self.name = name
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.icb = icb
        self.uniqueID = uniqueID
    }
}

public struct UDFNameConflicts: Error, Sendable, Equatable {
    public let paths: [String]
    public init(paths: [String]) { self.paths = paths }
}

/// Explicitly scoped to the paths shown for one save. Offline image tools retain
/// their existing add-or-replace semantics when no policy is supplied.
public enum UDFConflictPolicy: Sendable, Equatable {
    case ask
    case keepBoth
    case replace(UDFNameConflicts)
}

public enum UDFLiveMutation: Sendable {
    case addOrReplaceFile(relativePath: String, sourceURL: URL)
    case addOrReplaceData(relativePath: String, data: Data)
    case createDirectory(relativePath: String)
    case delete(relativePath: String)
    case rename(fromPath: String, toPath: String)
    case moveWithoutReplacing(fromPath: String, toPath: String)
    case setVolumeLabel(String)
}

public struct UDFBuildResult: Sendable {
    public var outputURL: URL
    public var startLBA: UInt64
    public var totalBlocks: UInt64
    public var lastRecordedLBA: UInt64
    public var vatICBLBA: UInt64?
    package var emittedPayloadSHA256: String?
    public var previousVATICBLBA: UInt64?
    /// Exact 2048-byte raw sector of the prior VAT ICB read when constructing an incremental VAT session,
    /// used to verify disc identity byte-for-byte inside the exclusive SCSI lock before writing.
    public var previousVATICBSectorData: Data?
    public var previousVATICBSectorSHA256: String?
    public var previousVATPayloadSHA256: String?
    public var previousVATPhysicalExtents: [UDFPhysicalExtentRun]
    public var volumeName: String
    public var numberOfFiles: UInt32
    public var numberOfDirectories: UInt32
    public var includedSessionHeader: Bool

    public init(
        outputURL: URL,
        startLBA: UInt64,
        totalBlocks: UInt64,
        lastRecordedLBA: UInt64,
        vatICBLBA: UInt64?,
        emittedPayloadSHA256: String? = nil,
        previousVATICBLBA: UInt64? = nil,
        previousVATICBSectorData: Data? = nil,
        previousVATICBSectorSHA256: String? = nil,
        previousVATPayloadSHA256: String? = nil,
        previousVATPhysicalExtents: [UDFPhysicalExtentRun] = [],
        volumeName: String,
        numberOfFiles: UInt32,
        numberOfDirectories: UInt32,
        includedSessionHeader: Bool
    ) {
        self.outputURL = outputURL
        self.startLBA = startLBA
        self.totalBlocks = totalBlocks
        self.lastRecordedLBA = lastRecordedLBA
        self.vatICBLBA = vatICBLBA
        self.emittedPayloadSHA256 = emittedPayloadSHA256
        self.previousVATICBLBA = previousVATICBLBA
        self.previousVATICBSectorData = previousVATICBSectorData
        self.previousVATICBSectorSHA256 = previousVATICBSectorSHA256
        self.previousVATPayloadSHA256 = previousVATPayloadSHA256
        self.previousVATPhysicalExtents = previousVATPhysicalExtents
        self.volumeName = volumeName
        self.numberOfFiles = numberOfFiles
        self.numberOfDirectories = numberOfDirectories
        self.includedSessionHeader = includedSessionHeader
    }
}

// MARK: - Sector-Aligned Block Backend & Internal Reader

/// Strict 2048-byte sector-aligned block reader abstraction for UDF images, raw optical devices,
/// and deterministic offline mock tests.
package protocol UDFBlockReadable {
    var sectorSize: Int { get }
    var totalSectorsIfRegularFile: UInt64? { get }
    func readAlignedSectors(lba: UInt64, count: Int) throws -> Data
}

/// An incremental directory can refer to older recorded tracks. Reject reads covering any unrecorded gap.
struct RecordedSectorBackend: UDFBlockReadable {
    let base: any UDFBlockReadable
    let ranges: [ClosedRange<UInt64>]

    var sectorSize: Int { base.sectorSize }
    var totalSectorsIfRegularFile: UInt64? { base.totalSectorsIfRegularFile }

    func readAlignedSectors(lba: UInt64, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        guard recordedRangesCover(ranges, lba: lba, sectorCount: UInt64(count)) else {
            throw BurnEngineError.multiSessionOffsetsUnavailable
        }
        let (end, overflow) = lba.addingReportingOverflow(UInt64(count - 1))
        guard !overflow else { throw BurnEngineError.multiSessionOffsetsUnavailable }
        var result = Data()
        var cursor = lba
        // Split a read at track boundaries when the recorded tracks are contiguous.
        while let range = ranges.first(where: { $0.contains(cursor) }) {
            let last = min(range.upperBound, end)
            result.append(try base.readAlignedSectors(lba: cursor, count: Int(last - cursor + 1)))
            if last == end { return result }
            cursor = last + 1
        }
        throw BurnEngineError.multiSessionOffsetsUnavailable
    }
}

func recordedRangesCover(_ ranges: [ClosedRange<UInt64>], lba: UInt64, sectorCount: UInt64) -> Bool {
    guard sectorCount > 0 else { return true }
    let (end, overflow) = lba.addingReportingOverflow(sectorCount - 1)
    guard !overflow else { return false }
    var cursor = lba
    while let range = ranges.first(where: { $0.contains(cursor) }) {
        if end <= range.upperBound { return true }
        cursor = range.upperBound + 1
    }
    return false
}

func opticalSectorSHA256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// Production backend backed by `RawSectorReader` (`O_RDONLY | O_NONBLOCK`, DVD/BD aligned `pread`,
/// and CD 2352-byte `DKIOCCDREAD` user-data extraction).
package final class RawSectorReaderBackend: UDFBlockReadable {
    private let rawReader: RawSectorReader

    package var sectorSize: Int { RawSectorReader.sectorSize }
    package var isRegularFile: Bool { rawReader.isRegularFile }
    package var totalSectorsIfRegularFile: UInt64? {
        rawReader.isDevice ? nil : (rawReader.totalBytes / UInt64(RawSectorReader.sectorSize))
    }

    package init(url: URL) throws {
        do {
            self.rawReader = try RawSectorReader(url: url)
        } catch {
            throw BurnEngineError.commandFailed("无法打开 UDF 介质或镜像：\(error.localizedDescription)")
        }
    }

    package func readAlignedSectors(lba: UInt64, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        guard count <= 32 * 1024 * 1024 / sectorSize, lba <= UInt64.max - UInt64(count) else {
            throw BurnEngineError.commandFailed("UDF 扇区读取范围无效。")
        }
        var out = Data()
        out.reserveCapacity(count * sectorSize)
        var cursorLBA = lba
        var remaining = count
        while remaining > 0 {
            let chunk = min(remaining, 512)
            guard let data = rawReader.readSectors(startLBA: cursorLBA, count: chunk),
                  data.count == chunk * sectorSize else {
                throw BurnEngineError.commandFailed("读取 UDF 扇区失败 (LBA=\(cursorLBA), count=\(chunk))。")
            }
            out.append(data)
            cursorLBA += UInt64(chunk)
            remaining -= chunk
        }
        return out
    }
}

private final class UDFSectorReader {
    let backend: any UDFBlockReadable
    var maxReadableLBA: UInt64?

    var sectorSize: Int { backend.sectorSize }
    var totalSectorsIfRegularFile: UInt64? { backend.totalSectorsIfRegularFile }

    init(url: URL) throws {
        self.backend = try RawSectorReaderBackend(url: url)
    }

    init(backend: any UDFBlockReadable) {
        self.backend = backend
    }

    func readSectors(lba: UInt64, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        if let maxReadableLBA, lba > maxReadableLBA || UInt64(count - 1) > maxReadableLBA - lba {
            throw BurnEngineError.multiSessionOffsetsUnavailable
        }
        guard sectorSize == UDFSpec.sectorSize, count <= 32 * 1024 * 1024 / sectorSize else {
            throw BurnEngineError.commandFailed("UDF 扇区长度或读取范围无效。")
        }
        let byteCount = count * sectorSize
        let data = try backend.readAlignedSectors(lba: lba, count: count)
        guard data.count == byteCount else {
            throw BurnEngineError.commandFailed("读取 UDF 扇区 \(lba) 截断（预期 \(byteCount) 字节，实得 \(data.count) 字节）。")
        }
        return data.startIndex == 0 ? data : Data(data)
    }

    func tryReadSector(lba: UInt64) -> Data? {
        try? readSectors(lba: lba, count: 1)
    }

    /// Reads an arbitrary byte length from a sequence of logical blocks resolved block-by-block through
    /// `resolveBlock`, coalescing contiguous physical LBAs into 2048-byte-aligned reads and slicing exact bytes.
    func streamResolvedExtent(
        startBlock: UInt32,
        byteLength: UInt64,
        resolveBlock: (UInt32) throws -> UInt64,
        cancelHandle: OperationCancelHandle? = nil,
        consumer: (Data) throws -> Void
    ) throws {
        guard byteLength > 0 else { return }
        guard sectorSize == UDFSpec.sectorSize else { throw BurnEngineError.multiSessionOffsetsUnavailable }
        let secSize = UInt64(sectorSize)
        let totalBlocks = 1 + (byteLength - 1) / secSize
        var remainingBytes = byteLength
        var blockOffset: UInt64 = 0
        let maxBatchSectors = 256

        while blockOffset < totalBlocks {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            guard UInt64(startBlock) + blockOffset <= UInt64(UInt32.max) else {
                throw BurnEngineError.commandFailed("UDF 逻辑块号溢出（startBlock=\(startBlock), offset=\(blockOffset)）。")
            }
            let firstLBN = startBlock &+ UInt32(blockOffset)
            let runStartLBA = try resolveBlock(firstLBN)
            var runBlocks = 1
            while blockOffset + UInt64(runBlocks) < totalBlocks && runBlocks < maxBatchSectors {
                guard UInt64(startBlock) + blockOffset + UInt64(runBlocks) <= UInt64(UInt32.max) else { break }
                let nextLBN = startBlock &+ UInt32(blockOffset + UInt64(runBlocks))
                let nextLBA = try resolveBlock(nextLBN)
                if nextLBA >= runStartLBA && nextLBA - runStartLBA == UInt64(runBlocks) {
                    runBlocks += 1
                } else {
                    break
                }
            }

            let raw = try readSectors(lba: runStartLBA, count: runBlocks)
            let bytesToDeliver = Int(min(remainingBytes, UInt64(raw.count)))
            if bytesToDeliver == raw.count {
                try consumer(raw)
            } else {
                try consumer(raw.subdata(in: 0..<bytesToDeliver))
            }
            remainingBytes -= UInt64(bytesToDeliver)
            blockOffset += UInt64(runBlocks)
        }
    }
}

private struct ParsedExtent: Sendable {
    var partitionRef: UInt16
    var logicalBlockNumber: UInt32
    var byteLength: UInt32
    var isSparseZero: Bool
}

private struct ParsedICB: Sendable {
    var isExtended: Bool
    var tagLocation: UInt32
    var fileType: UInt8
    var adType: UInt16
    var fileLinkCount: UInt16
    var informationLength: UInt64
    var modifiedAt: Date?
    var uniqueID: UInt64
    var inlineData: Data?
    var extents: [ParsedExtent]
    var rawSector: Data
}

private struct ParsedPartitionMap {
    var refNumber: UInt16
    var kind: UDFPartitionKind
    var physicalPartitionNumber: UInt16
    // Sparable
    var packetLength: UInt16 = 0
    var sparingTableSizeBytes: UInt32 = UInt32(UDFSpec.sectorSize)
    var sparingTableLocations: [UInt32] = []
    // Metadata
    var metadataFileLoc: UInt32 = 0
    var metadataMirrorLoc: UInt32 = 0
}

struct MissingUDFRootEntries: LocalizedError {
    var errorDescription: String? { L10n.tr("diag.latest_failed.root_missing") }
}

private struct ParsedVolumeContext {
    var integrityClosed: Bool
    var expectsRootEntries: Bool
    var info: UDFVolumeInfo
    var partitionMaps: [UInt16: ParsedPartitionMap]
    var vatEntries: [UInt32]
    var vatICBRawSector: Data?
    var sparingMap: [UInt32: UInt32] // original packet start -> mapped physical block
    var metadataExtents: [ParsedExtent]

    /// Translates a logical block `(partRef, lbn)` to an absolute disc sector LBA.
    func resolveLBA(partRef: UInt16, lbn: UInt32) throws -> UInt64 {
        guard let map = partitionMaps[partRef] else {
            throw BurnEngineError.commandFailed("UDF 分区引用号 \(partRef) 不存在。")
        }
        switch map.kind {
        case .physical:
            return UInt64(info.partitionStartLBA) + UInt64(lbn)

        case .virtualVAT:
            let idx = Int(lbn)
            guard idx >= 0, idx < vatEntries.count else {
                throw BurnEngineError.commandFailed("UDF VAT 虚拟块索引 \(lbn) 越界（VAT 项数 \(vatEntries.count)）。")
            }
            let pbn = vatEntries[idx]
            guard pbn != UDFSpec.unallocatedVATEntry else {
                throw BurnEngineError.commandFailed("UDF VAT 虚拟块 \(lbn) 已释放（0xFFFFFFFF）。")
            }
            return UInt64(info.partitionStartLBA) + UInt64(pbn)

        case .sparable:
            if map.packetLength > 0 {
                let pktLen = UInt32(map.packetLength)
                let pktBase = (lbn / pktLen) * pktLen
                if let remapped = sparingMap[pktBase] {
                    return UInt64(remapped) + UInt64(lbn - pktBase)
                }
            }
            return UInt64(info.partitionStartLBA) + UInt64(lbn)

        case .metadata:
            var blockOffset = UInt64(lbn)
            for ext in metadataExtents {
                let extBlocks = (UInt64(ext.byteLength) + UInt64(info.sectorSize) - 1) / UInt64(info.sectorSize)
                if blockOffset < extBlocks {
                    return UInt64(info.partitionStartLBA) + UInt64(ext.logicalBlockNumber) + blockOffset
                }
                blockOffset -= extBlocks
            }
            throw BurnEngineError.commandFailed("UDF Metadata Partition 块 \(lbn) 超出元数据文件范围。")
        }
    }
}

// MARK: - UDFSessionReader (Universal UDF 1.50 - 2.60 Reader & Extractor)

public enum UDFSessionReader {

    public struct OfflinePinnedVATSnapshot: Sendable, Equatable {
        public let vatICBLBA: UInt64
        public let vatICBSectorSHA256: String
        public let vatPayloadSHA256: String
    }

    /// Reads and hashes a single exact VAT ICB sector from a regular offline image file (verified via `fstat`
    /// on the opened file descriptor, rejecting device nodes). Never falls back to scanning older sectors.
    public static func pinOfflineImageVAT(
        fileURL: URL,
        sessionStartLBA: UInt64 = 0,
        lastRecordedLBA: UInt64? = nil,
        pinnedVATLBA: UInt64,
        allowSession1Anchor: Bool = true
    ) throws -> OfflinePinnedVATSnapshot {
        let backend = try RawSectorReaderBackend(url: fileURL)
        return try pinOfflineImageVAT(
            backend: backend,
            sessionStartLBA: sessionStartLBA,
            lastRecordedLBA: lastRecordedLBA,
            pinnedVATLBA: pinnedVATLBA,
            allowSession1Anchor: allowSession1Anchor
        )
    }

    package static func pinOfflineImageVAT(
        backend: RawSectorReaderBackend,
        sessionStartLBA: UInt64 = 0,
        lastRecordedLBA: UInt64? = nil,
        pinnedVATLBA: UInt64,
        allowSession1Anchor: Bool = true
    ) throws -> OfflinePinnedVATSnapshot {
        guard backend.isRegularFile else {
            throw BurnEngineError.burnFailed("--pinned-vat-lba 自动指纹计算仅支持普通本地镜像文件，拒绝直接作用于设备节点。")
        }
        let reader = UDFSectorReader(backend: backend)
        let fileEndLBA: UInt64? = reader.totalSectorsIfRegularFile.flatMap { $0 > 0 ? $0 - 1 : nil }
        let boundN: UInt64?
        if let lastRecordedLBA, let fileEndLBA {
            boundN = min(lastRecordedLBA, fileEndLBA)
        } else {
            boundN = lastRecordedLBA ?? fileEndLBA
        }
        reader.maxReadableLBA = boundN
        guard sessionStartLBA <= UInt64(UInt32.max) else {
            throw BurnEngineError.commandFailed("UDF 区段起始扇区（\(sessionStartLBA)）超出 32 位逻辑扇区上限。")
        }
        var avdpCandidates: [(lba: UInt64, expectedTagLoc: UInt32)] = []
        func appendAVDPCandidate(_ lba: UInt64) {
            guard lba <= UInt64(UInt32.max), lba <= (boundN ?? UInt64.max),
                  !avdpCandidates.contains(where: { $0.lba == lba }) else { return }
            avdpCandidates.append((lba, UInt32(lba)))
        }
        let (s256, ov256) = sessionStartLBA.addingReportingOverflow(256)
        if !ov256 { appendAVDPCandidate(s256) }
        if sessionStartLBA != 0, allowSession1Anchor { appendAVDPCandidate(256) }
        let (s512, ov512) = sessionStartLBA.addingReportingOverflow(512)
        if !ov512 { appendAVDPCandidate(s512) }
        if let boundN {
            if boundN >= 256, boundN - 256 >= sessionStartLBA { appendAVDPCandidate(boundN - 256) }
            if boundN >= sessionStartLBA { appendAVDPCandidate(boundN) }
        }
        var foundAVDP: (lba: UInt64, sector: Data)?
        for cand in avdpCandidates {
            if let sec = reader.tryReadSector(lba: cand.lba),
               UDFSpec.parseAndVerifyTag(sec, expectedTagID: .anchorVolumeDescriptorPointer, expectedLocation: cand.expectedTagLoc) != nil {
                foundAVDP = (cand.lba, sec)
                break
            }
        }
        guard let avdp = foundAVDP else {
            throw BurnEngineError.commandFailed("未在离线镜像中找到有效的 UDF AVDP 锚点描述符。")
        }
        let mainVDS = UDFSpec.readExtentAd(avdp.sector, 16)
        let reserveVDS = UDFSpec.readExtentAd(avdp.sector, 24)
        let vdsParsed: ParsedVDS
        if let main = try? parseVDS(reader: reader, extent: mainVDS) {
            vdsParsed = main
        } else if reserveVDS.length > 0, let res = try? parseVDS(reader: reader, extent: reserveVDS) {
            vdsParsed = res
        } else {
            throw BurnEngineError.commandFailed("无法解析离线镜像的 UDF 卷描述符序列（VDS）。")
        }
        var physicalRef: UInt16 = 0
        var hasVirtualVAT = false
        for (ref, pm) in vdsParsed.partitionMaps {
            switch pm.kind {
            case .physical: physicalRef = ref
            case .virtualVAT: hasVirtualVAT = true
            case .sparable, .metadata: break
            }
        }
        guard hasVirtualVAT, let searchStart = boundN else {
            throw BurnEngineError.burnFailed("离线镜像不包含有效的 UDF VAT 虚拟分区。")
        }
        let partitionStart = UInt64(vdsParsed.partitionStart)
        let sessionFloor = max(sessionStartLBA, partitionStart)
        guard pinnedVATLBA >= sessionFloor, pinnedVATLBA <= searchStart,
              let pbn = UInt32(exactly: pinnedVATLBA - partitionStart),
              let sector = reader.tryReadSector(lba: pinnedVATLBA),
              let parsed = try? parseVATAtSector(
                  sector: sector, expectedPBN: pbn, reader: reader,
                  partitionStart: vdsParsed.partitionStart, physicalPartRef: physicalRef
              ) else {
            throw BurnEngineError.burnFailed("指定扇区 LBA \(pinnedVATLBA) 不是有效的 UDF VAT ICB。")
        }
        return OfflinePinnedVATSnapshot(
            vatICBLBA: pinnedVATLBA,
            vatICBSectorSHA256: opticalSectorSHA256(sector),
            vatPayloadSHA256: parsed.payloadSHA256
        )
    }

    /// Inspects a UDF volume (physical disc `/dev/rdiskN` or local `.img`/`.iso`) and returns full volume & VAT metadata.
    public static func inspectVolume(
        url: URL,
        sessionStartLBA: UInt64 = 0,
        lastRecordedLBA: UInt64? = nil,
        pinnedVATLBA: UInt64? = nil,
        expectedVATICBSectorSHA256: String? = nil,
        expectedVATPayloadSHA256: String? = nil,
        allowSession1Anchor: Bool = true
    ) throws -> UDFVolumeInfo {
        try inspectVolume(
            backend: RawSectorReaderBackend(url: url),
            sessionStartLBA: sessionStartLBA,
            lastRecordedLBA: lastRecordedLBA,
            pinnedVATLBA: pinnedVATLBA,
            expectedVATICBSectorSHA256: expectedVATICBSectorSHA256,
            expectedVATPayloadSHA256: expectedVATPayloadSHA256,
            allowSession1Anchor: allowSession1Anchor
        )
    }

    package static func inspectVolume(
        backend: any UDFBlockReadable,
        sessionStartLBA: UInt64 = 0,
        lastRecordedLBA: UInt64? = nil,
        pinnedVATLBA: UInt64? = nil,
        expectedVATICBSectorSHA256: String? = nil,
        expectedVATPayloadSHA256: String? = nil,
        allowSession1Anchor: Bool = true
    ) throws -> UDFVolumeInfo {
        let reader = UDFSectorReader(backend: backend)
        let ctx = try loadVolumeContext(
            reader: reader, sessionStartLBA: sessionStartLBA, lastRecordedLBA: lastRecordedLBA,
            pinnedVATLBA: pinnedVATLBA,
            expectedVATICBSectorSHA256: expectedVATICBSectorSHA256,
            expectedVATPayloadSHA256: expectedVATPayloadSHA256,
            allowSession1Anchor: allowSession1Anchor
        )
        return ctx.info
    }

    /// Walks the `previousVATICBLocation` chain backwards to list historical VAT snapshots on a write-once UDF+VAT disc.
    public static func inspectVATHistory(
        url: URL,
        sessionStartLBA: UInt64 = 0,
        lastRecordedLBA: UInt64? = nil,
        maxSnapshots: Int = 32
    ) throws -> [UDFVATSnapshotSummary] {
        let reader = try UDFSectorReader(url: url)
        let ctx = try loadVolumeContext(reader: reader, sessionStartLBA: sessionStartLBA, lastRecordedLBA: lastRecordedLBA)
        guard let firstLBA = ctx.info.vatICBLBA, let firstPBN = ctx.info.vatICBPBN else {
            return []
        }

        var results: [UDFVATSnapshotSummary] = []
        var visited: Set<UInt32> = []
        var currentPBN = firstPBN
        var currentLBA = firstLBA

        for idx in 0..<maxSnapshots {
            guard !visited.contains(currentPBN) else { break }
            visited.insert(currentPBN)
            guard let sector = reader.tryReadSector(lba: currentLBA),
                  let vatParsed = try? parseVATAtSector(
                      sector: sector,
                      expectedPBN: currentPBN,
                      reader: reader,
                      partitionStart: ctx.info.partitionStartLBA,
                      physicalPartRef: ctx.info.physicalPartitionRef
                  ) else {
                break
            }
            results.append(UDFVATSnapshotSummary(
                index: idx,
                vatICBLBA: currentLBA,
                vatICBPBN: currentPBN,
                previousVATICBPBN: vatParsed.previousVATICBPBN,
                volumeName: vatParsed.volumeName ?? ctx.info.volumeName,
                numberOfFiles: vatParsed.numberOfFiles,
                numberOfDirectories: vatParsed.numberOfDirectories,
                vatEntryCount: vatParsed.entries.count,
                timestamp: vatParsed.timestamp
            ))
            let prev = vatParsed.previousVATICBPBN
            if prev == UDFSpec.unallocatedVATEntry || prev >= currentPBN {
                break
            }
            currentPBN = prev
            currentLBA = UInt64(ctx.info.partitionStartLBA) + UInt64(prev)
        }
        return results
    }

    /// Lists files and subdirectories inside `directoryPath` (empty string `""` = root directory).
    public static func listEntries(
        url: URL,
        sessionStartLBA: UInt64 = 0,
        lastRecordedLBA: UInt64? = nil,
        pinnedVATLBA: UInt64? = nil,
        expectedVATICBSectorSHA256: String? = nil,
        expectedVATPayloadSHA256: String? = nil,
        directoryPath: String = ""
    ) throws -> (info: UDFVolumeInfo, entries: [UDFDiscEntry]) {
        try listEntries(
            backend: RawSectorReaderBackend(url: url),
            sessionStartLBA: sessionStartLBA,
            lastRecordedLBA: lastRecordedLBA,
            pinnedVATLBA: pinnedVATLBA,
            expectedVATICBSectorSHA256: expectedVATICBSectorSHA256,
            expectedVATPayloadSHA256: expectedVATPayloadSHA256,
            directoryPath: directoryPath
        )
    }

    package static func listEntries(
        backend: any UDFBlockReadable,
        sessionStartLBA: UInt64 = 0,
        lastRecordedLBA: UInt64? = nil,
        pinnedVATLBA: UInt64? = nil,
        expectedVATICBSectorSHA256: String? = nil,
        expectedVATPayloadSHA256: String? = nil,
        allowSession1Anchor: Bool = true,
        directoryPath: String = ""
    ) throws -> (info: UDFVolumeInfo, entries: [UDFDiscEntry]) {
        let reader = UDFSectorReader(backend: backend)
        let ctx = try loadVolumeContext(
            reader: reader, sessionStartLBA: sessionStartLBA, lastRecordedLBA: lastRecordedLBA,
            pinnedVATLBA: pinnedVATLBA,
            expectedVATICBSectorSHA256: expectedVATICBSectorSHA256,
            expectedVATPayloadSHA256: expectedVATPayloadSHA256,
            allowSession1Anchor: allowSession1Anchor
        )
        let components = splitNormalizedPath(directoryPath)
        var currentICB = ctx.info.rootDirectoryICB

        for comp in components {
            let children = try readDirectoryChildren(reader: reader, ctx: ctx, dirICB: currentICB, parentPath: "")
            guard let match = children.first(where: { $0.isDirectory && ($0.name == comp || UDFSpec.normalizeUDFName($0.name) == comp) }) else {
                throw BurnEngineError.commandFailed("UDF 光盘中找不到目录：\(directoryPath)")
            }
            currentICB = match.icb
        }

        let parentPrefix = components.joined(separator: "/")
        let entries = try readDirectoryChildren(reader: reader, ctx: ctx, dirICB: currentICB, parentPath: parentPrefix)
        let sorted = entries.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory && !b.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return (ctx.info, sorted)
    }

    /// Extracts a single file or directory (recursively) from a UDF volume to `destinationURL`.
    public static func extractEntry(
        from url: URL,
        sessionStartLBA: UInt64 = 0,
        lastRecordedLBA: UInt64? = nil,
        pinnedVATLBA: UInt64? = nil,
        expectedVATICBSectorSHA256: String? = nil,
        expectedVATPayloadSHA256: String? = nil,
        allowSession1Anchor: Bool = true,
        relativePath: String,
        to destinationURL: URL,
        cancelHandle: OperationCancelHandle? = nil
    ) throws {
        try extractEntry(
            backend: RawSectorReaderBackend(url: url),
            sessionStartLBA: sessionStartLBA,
            lastRecordedLBA: lastRecordedLBA,
            pinnedVATLBA: pinnedVATLBA,
            expectedVATICBSectorSHA256: expectedVATICBSectorSHA256,
            expectedVATPayloadSHA256: expectedVATPayloadSHA256,
            allowSession1Anchor: allowSession1Anchor,
            relativePath: relativePath,
            to: destinationURL,
            cancelHandle: cancelHandle
        )
    }

    package static func extractEntry(
        backend: any UDFBlockReadable,
        sessionStartLBA: UInt64 = 0,
        lastRecordedLBA: UInt64? = nil,
        pinnedVATLBA: UInt64? = nil,
        expectedVATICBSectorSHA256: String? = nil,
        expectedVATPayloadSHA256: String? = nil,
        allowSession1Anchor: Bool = true,
        relativePath: String,
        to destinationURL: URL,
        cancelHandle: OperationCancelHandle? = nil
    ) throws {
        let reader = UDFSectorReader(backend: backend)
        let ctx = try loadVolumeContext(
            reader: reader, sessionStartLBA: sessionStartLBA, lastRecordedLBA: lastRecordedLBA,
            pinnedVATLBA: pinnedVATLBA,
            expectedVATICBSectorSHA256: expectedVATICBSectorSHA256,
            expectedVATPayloadSHA256: expectedVATPayloadSHA256,
            allowSession1Anchor: allowSession1Anchor
        )
        let components = splitNormalizedPath(relativePath)
        guard !components.isEmpty else {
            try extractAllInternal(reader: reader, ctx: ctx, dirICB: ctx.info.rootDirectoryICB, to: destinationURL, cancelHandle: cancelHandle, depth: 0)
            return
        }

        var currentICB = ctx.info.rootDirectoryICB
        var found: UDFDiscEntry?
        for (idx, comp) in components.enumerated() {
            let children = try readDirectoryChildren(reader: reader, ctx: ctx, dirICB: currentICB, parentPath: "")
            guard let match = children.first(where: { $0.name == comp || UDFSpec.normalizeUDFName($0.name) == comp }) else {
                throw BurnEngineError.commandFailed("UDF 光盘中找不到：\(relativePath)")
            }
            if idx == components.count - 1 {
                found = match
            } else {
                guard match.isDirectory else {
                    throw BurnEngineError.commandFailed("路径中的「\(comp)」不是目录。")
                }
                currentICB = match.icb
            }
        }
        guard let target = found else {
            throw BurnEngineError.commandFailed("UDF 光盘中找不到：\(relativePath)")
        }

        if target.isDirectory {
            try FileManager.default.createDirectory(at: destinationURL, withIntermediateDirectories: true)
            try extractAllInternal(reader: reader, ctx: ctx, dirICB: target.icb, to: destinationURL, cancelHandle: cancelHandle, depth: 0)
        } else {
            try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try extractFileICB(reader: reader, ctx: ctx, icb: target.icb, to: destinationURL, cancelHandle: cancelHandle)
        }
    }

    /// Extracts the entire UDF volume tree to `destinationDirectory`.
    public static func extractAllEntries(
        from url: URL,
        sessionStartLBA: UInt64 = 0,
        lastRecordedLBA: UInt64? = nil,
        pinnedVATLBA: UInt64? = nil,
        expectedVATICBSectorSHA256: String? = nil,
        expectedVATPayloadSHA256: String? = nil,
        allowSession1Anchor: Bool = true,
        to destinationDirectory: URL,
        cancelHandle: OperationCancelHandle? = nil
    ) throws {
        try extractAllEntries(
            backend: RawSectorReaderBackend(url: url),
            sessionStartLBA: sessionStartLBA,
            lastRecordedLBA: lastRecordedLBA,
            pinnedVATLBA: pinnedVATLBA,
            expectedVATICBSectorSHA256: expectedVATICBSectorSHA256,
            expectedVATPayloadSHA256: expectedVATPayloadSHA256,
            allowSession1Anchor: allowSession1Anchor,
            to: destinationDirectory,
            cancelHandle: cancelHandle
        )
    }

    package static func extractAllEntries(
        backend: any UDFBlockReadable,
        sessionStartLBA: UInt64 = 0,
        lastRecordedLBA: UInt64? = nil,
        pinnedVATLBA: UInt64? = nil,
        expectedVATICBSectorSHA256: String? = nil,
        expectedVATPayloadSHA256: String? = nil,
        allowSession1Anchor: Bool = true,
        to destinationDirectory: URL,
        cancelHandle: OperationCancelHandle? = nil
    ) throws {
        let reader = UDFSectorReader(backend: backend)
        let ctx = try loadVolumeContext(
            reader: reader, sessionStartLBA: sessionStartLBA, lastRecordedLBA: lastRecordedLBA,
            pinnedVATLBA: pinnedVATLBA,
            expectedVATICBSectorSHA256: expectedVATICBSectorSHA256,
            expectedVATPayloadSHA256: expectedVATPayloadSHA256,
            allowSession1Anchor: allowSession1Anchor
        )
        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        try extractAllInternal(reader: reader, ctx: ctx, dirICB: ctx.info.rootDirectoryICB, to: destinationDirectory, cancelHandle: cancelHandle, depth: 0)
    }

    // MARK: - Internal Volume Loading

    package static func assessFailedUDFSession(
        backend: any UDFBlockReadable, startLBA: UInt64, endLBA: UInt64,
        maxSectorsToScan: Int = 16_384, allowVolumeRecognitionSequence: Bool = true
    ) -> DiscSessionFailureEvidence {
        guard backend.sectorSize == UDFSpec.sectorSize, maxSectorsToScan > 0, endLBA >= startLBA,
              endLBA - startLBA < UInt64(maxSectorsToScan) else { return .inconclusiveMissing }
        let reader = UDFSectorReader(backend: backend)
        let zero = Data(count: reader.sectorSize)
        var unsupported = false
        var inconclusive = false
        let total = Int(endLBA - startLBA) + 1
        var offset = 0
        while offset < total {
            let count = min(512, total - offset)
            guard let batch = try? reader.readSectors(lba: startLBA + UInt64(offset), count: count) else {
                return .readIOError
            }
            for index in 0..<count {
                let lower = index * reader.sectorSize
                let sector = batch.subdata(in: lower..<(lower + reader.sectorSize))
                if sector == zero { continue }
                let ident = String(decoding: sector[1..<6], as: UTF8.self)
                if allowVolumeRecognitionSequence {
                    switch (offset + index, ident) {
                    case (16, "BEA01"), (17, "NSR02"), (17, "NSR03"), (18, "TEA01"):
                        if sector == UDFSpec.buildVRSSector(identifier: ident) { continue }
                    default:
                        break
                    }
                }
                if ident == "CD001", sector[0] == 0,
                   String(decoding: sector[7..<39], as: UTF8.self).contains("EL TORITO") {
                    unsupported = true
                    continue
                }
                let rawID = UDFSpec.readUInt16LE(sector, 0)
                let version = UDFSpec.readUInt16LE(sector, 2)
                guard let tagID = UDFSpec.TagID(rawValue: rawID), version == 2 || version == 3 else {
                    inconclusive = true
                    continue
                }
                if tagID == .logicalVolumeDescriptor,
                   sector.range(of: Data("*UDF Metadata Partition".utf8), in: 440..<sector.count) != nil {
                    unsupported = true
                } else if tagID == .fileEntry || tagID == .extendedFileEntry,
                          UDFSpec.readUInt64LE(sector, 56) > UDFSpec.maxVATFileSize
                            || (250...252).contains(sector[27]) {
                    unsupported = true
                } else if UDFSpec.parseAndVerifyTag(sector) != nil {
                    // A valid descriptor, including any VAT ICB, prevents an empty/corrupt verdict.
                    inconclusive = true
                }
            }
            offset += count
        }
        if unsupported { return .unsupportedStructure }
        return inconclusive ? .inconclusiveMissing : .emptyOrCorruptVerified
    }

    fileprivate static func loadVolumeContext(
        reader: UDFSectorReader,
        sessionStartLBA: UInt64,
        lastRecordedLBA: UInt64?,
        strictLatestVAT: Bool = false,
        pinnedVATLBA: UInt64? = nil,
        expectedVATICBSectorSHA256: String? = nil,
        expectedVATPayloadSHA256: String? = nil,
        allowSession1Anchor: Bool = true
    ) throws -> ParsedVolumeContext {
        guard sessionStartLBA <= UInt64(UInt32.max) else {
            throw BurnEngineError.commandFailed("UDF 区段起始扇区（\(sessionStartLBA)）超出 32 位逻辑扇区上限。")
        }
        let fileEndLBA: UInt64? = reader.totalSectorsIfRegularFile.flatMap { $0 > 0 ? $0 - 1 : nil }
        let boundN: UInt64?
        if let lastRecordedLBA, let fileEndLBA {
            boundN = min(lastRecordedLBA, fileEndLBA)
        } else {
            boundN = lastRecordedLBA ?? fileEndLBA
        }
        reader.maxReadableLBA = boundN

        // 1. Locate AVDP using standard ECMA-167 §3/8.4.2.1 / OSTA UDF 2.01 anchor priority order (overflow-safe)
        var avdpCandidates: [(lba: UInt64, expectedTagLoc: UInt32)] = []
        func appendAVDPCandidate(_ lba: UInt64) {
            guard lba <= UInt64(UInt32.max), lba <= (boundN ?? UInt64.max),
                  !avdpCandidates.contains(where: { $0.lba == lba }) else { return }
            avdpCandidates.append((lba, UInt32(lba)))
        }
        let (s256, ov256) = sessionStartLBA.addingReportingOverflow(256)
        if !ov256 { appendAVDPCandidate(s256) }
        if sessionStartLBA != 0, allowSession1Anchor {
            appendAVDPCandidate(256)
        }
        let (s512, ov512) = sessionStartLBA.addingReportingOverflow(512)
        if !ov512 { appendAVDPCandidate(s512) }
        if let boundN {
            if boundN >= 256, boundN - 256 >= sessionStartLBA {
                appendAVDPCandidate(boundN - 256)
            }
            if boundN >= sessionStartLBA { appendAVDPCandidate(boundN) }
        }

        var foundAVDP: (lba: UInt64, sector: Data, tag: UDFSpec.DescriptorTag)?
        for cand in avdpCandidates {
            guard let sec = reader.tryReadSector(lba: cand.lba),
                  let tag = UDFSpec.parseAndVerifyTag(sec, expectedTagID: .anchorVolumeDescriptorPointer, expectedLocation: cand.expectedTagLoc) else {
                continue
            }
            foundAVDP = (cand.lba, sec, tag)
            break
        }
        guard let avdp = foundAVDP else {
            if pinnedVATLBA != nil { throw BurnEngineError.mediaChanged }
            throw BurnEngineError.commandFailed("未在光盘/镜像中找到有效的 UDF AVDP 锚点描述符。")
        }

        let mainVDS = UDFSpec.readExtentAd(avdp.sector, 16)
        let reserveVDS = UDFSpec.readExtentAd(avdp.sector, 24)
        let tagSerial = avdp.tag.tagSerialNumber

        // 2. Parse Main VDS (fall back to Reserve VDS if Main VDS is unreadable/incomplete)
        let vdsParsed: ParsedVDS
        if let main = try? parseVDS(reader: reader, extent: mainVDS) {
            vdsParsed = main
        } else if reserveVDS.length > 0, let res = try? parseVDS(reader: reader, extent: reserveVDS) {
            vdsParsed = res
        } else {
            throw BurnEngineError.commandFailed("无法解析 UDF 卷描述符序列（Main/Reserve VDS）。")
        }

        // 3. Parse LVID for initial NextUniqueID / FileCount / DirCount
        var lvidNextUniqueID: UInt64 = 16
        var lvidNumFiles: UInt32 = 0
        var lvidNumDirs: UInt32 = 1
        var closedIntegrity = false
        var verifiedClose = false
        if vdsParsed.integrityExtent.length >= UInt32(UDFSpec.sectorSize) {
            let lvidInfo = parseLatestLVID(reader: reader, extent: vdsParsed.integrityExtent)
            closedIntegrity = lvidInfo.closed
            verifiedClose = lvidInfo.closed && lvidInfo.complete
            lvidNextUniqueID = max(16, lvidInfo.nextUniqueID)
            lvidNumFiles = lvidInfo.numFiles
            lvidNumDirs = max(1, lvidInfo.numDirs)
        }

        // 4. Resolve Sparable Tables & Metadata Partition (if present)
        var sparingMap: [UInt32: UInt32] = [:]
        var metadataExtents: [ParsedExtent] = []
        var physicalRef: UInt16 = 0
        var virtualRef: UInt16?
        var metadataRef: UInt16?

        for (ref, pm) in vdsParsed.partitionMaps {
            switch pm.kind {
            case .physical:
                physicalRef = ref
            case .virtualVAT:
                virtualRef = ref
            case .sparable:
                physicalRef = ref
                let declaredSize = max(UInt32(UDFSpec.sectorSize), pm.sparingTableSizeBytes)
                let tableSectors = min(64, Int((UInt64(declaredSize) + UInt64(reader.sectorSize) - 1) / UInt64(reader.sectorSize)))
                let tableLocations = pm.sparingTableLocations.filter { $0 > 0 }
                var bestTable: (seqNum: UInt32, map: [UInt32: UInt32])?
                for tblLoc in tableLocations {
                    guard let tableData = try? reader.readSectors(lba: UInt64(tblLoc), count: tableSectors),
                          let entryCount = UDFSpec.sparingTableEntryCount(tableData, at: tblLoc) else { continue }
                    let seqNum = UDFSpec.readUInt32LE(tableData, 52)
                    var parsedMap: [UInt32: UInt32] = [:]
                    for i in 0..<entryCount {
                        let off = 56 + i * 8
                        let orig = UDFSpec.readUInt32LE(tableData, off)
                        let mapped = UDFSpec.readUInt32LE(tableData, off + 4)
                        if orig < 0xFFFF_FFF0 {
                            parsedMap[orig] = mapped
                        }
                    }
                    if bestTable == nil || seqNum > bestTable!.seqNum {
                        bestTable = (seqNum, parsedMap)
                    }
                }
                if !tableLocations.isEmpty {
                    guard let chosen = bestTable else {
                        throw BurnEngineError.commandFailed("UDF Sparable 备用表全部损坏或不可读，为防止读出未重映射的错误数据已中止。")
                    }
                    sparingMap = chosen.map
                }
            case .metadata:
                metadataRef = ref
                // Block zero is a valid location relative to the physical partition.
                let candidates: [(UInt32, UDFSpec.ICBFileType)] = [
                    (pm.metadataFileLoc, .metadataFile), (pm.metadataMirrorLoc, .metadataMirrorFile)
                ]
                for (loc, type) in candidates where loc < vdsParsed.partitionLength {
                    let absLBA = UInt64(vdsParsed.partitionStart) + UInt64(loc)
                    if let sec = reader.tryReadSector(lba: absLBA),
                       let icb = try? parseICB(sector: sec, expectedLocation: loc, defaultPartRef: physicalRef, reader: reader, resolveRaw: { pRef, blk in
                           UInt64(vdsParsed.partitionStart) + UInt64(blk)
                       }), icb.fileType == type.rawValue, !icb.extents.isEmpty {
                        metadataExtents = icb.extents
                        break
                    }
                }
            }
        }

        // 5. If Virtual Partition exists, locate and load the latest VAT ICB backwards from BoundN
        var vatEntries: [UInt32] = []
        var vatICBLBA: UInt64?
        var vatICBPBN: UInt32?
        var vatICBRawSector: Data?
        var selectedVAT: ParsedVATData?
        var prevVATPBN: UInt32?
        var vatIs200 = true
        var vatRecoveredFromOlderSnapshot = false
        var resolvedVolName = vdsParsed.volumeName
        var numFiles = lvidNumFiles
        var numDirs = lvidNumDirs
        var nextUniqueID = lvidNextUniqueID

        if pinnedVATLBA != nil, virtualRef == nil { throw BurnEngineError.mediaChanged }
        if virtualRef != nil {
            guard let searchStart = boundN else {
                throw BurnEngineError.commandFailed("UDF Virtual Partition 需要已知的末尾记录扇区（lastRecordedLBA）以定位 VAT。")
            }
            let partitionStart = UInt64(vdsParsed.partitionStart)
            let sessionFloor = max(sessionStartLBA, partitionStart)
            guard searchStart >= sessionFloor else {
                if pinnedVATLBA != nil { throw BurnEngineError.mediaChanged }
                throw BurnEngineError.commandFailed("UDF 末尾记录扇区（\(searchStart)）小于分区起始扇区（\(vdsParsed.partitionStart)）。")
            }
            func parseCandidate(_ lba: UInt64, _ sector: Data) throws -> ParsedVATData? {
                guard let pbn = UInt32(exactly: lba - partitionStart) else { return nil }
                let vat = try parseVATAtSector(sector: sector, expectedPBN: pbn, reader: reader,
                                               partitionStart: vdsParsed.partitionStart, physicalPartRef: physicalRef)
                if vat != nil {
                    vatICBLBA = lba
                    vatICBPBN = pbn
                    vatICBRawSector = sector
                }
                return vat
            }
            let minSearch = max(sessionFloor, searchStart > 1024 ? searchStart - 1024 : 0)
            if let pinnedVATLBA {
                guard pinnedVATLBA >= sessionFloor, pinnedVATLBA <= searchStart,
                      let expectedVATICBSectorSHA256, let expectedVATPayloadSHA256,
                      let sector = reader.tryReadSector(lba: pinnedVATLBA),
                      opticalSectorSHA256(sector) == expectedVATICBSectorSHA256,
                      let parsed = try? parseCandidate(pinnedVATLBA, sector),
                      parsed.payloadSHA256 == expectedVATPayloadSHA256 else {
                    throw BurnEngineError.mediaChanged
                }
                selectedVAT = parsed
                vatRecoveredFromOlderSnapshot = searchStart - pinnedVATLBA > 32
            } else {
                for lba in stride(from: searchStart, through: minSearch, by: -1) {
                    guard let sector = reader.tryReadSector(lba: lba) else {
                        vatRecoveredFromOlderSnapshot = true
                        if lba == minSearch { break }
                        continue
                    }
                    if let vat = try? parseCandidate(lba, sector) {
                        selectedVAT = vat
                        vatRecoveredFromOlderSnapshot = vatRecoveredFromOlderSnapshot || searchStart - lba > 32
                        break
                    }
                    if sector.contains(where: { $0 != 0 }) { vatRecoveredFromOlderSnapshot = true }
                    if lba == minSearch { break }
                }
            }
            guard let vat = selectedVAT else {
                throw BurnEngineError.commandFailed("未在末尾扇区附近（\(minSearch)...\(searchStart)）找到有效的 UDF VAT ICB。")
            }
            if strictLatestVAT && (vatRecoveredFromOlderSnapshot || (pinnedVATLBA != nil && pinnedVATLBA != searchStart)) {
                throw BurnEngineError.burnFailed("光盘末尾存在不可读或损坏的新扇区（位于 LBA \((vatICBLBA ?? minSearch) + 1)...\(searchStart)），为防止基于旧版 VAT 覆盖最新数据已拒绝增量写入。")
            }
            vatEntries = vat.entries
            prevVATPBN = vat.previousVATICBPBN
            vatIs200 = vat.isUDF200
            if let vName = vat.volumeName, !vName.isEmpty {
                resolvedVolName = vName
            }
            if vat.isUDF200 {
                numFiles = vat.numberOfFiles
                numDirs = max(1, vat.numberOfDirectories)
            }
            if vat.vatFEUniqueID >= nextUniqueID {
                let (inc, ov) = vat.vatFEUniqueID.addingReportingOverflow(1)
                nextUniqueID = ov ? UInt64.max : inc
            }
        }

        // 6. Read File Set Descriptor (FSD) to obtain Root Directory ICB
        let provisionalInfo = UDFVolumeInfo(
            volumeName: resolvedVolName,
            udfRevision: vdsParsed.udfRevision,
            tagSerialNumber: tagSerial,
            sectorSize: reader.sectorSize,
            sessionStartLBA: sessionStartLBA,
            avdpLBA: avdp.lba,
            mainVDS: mainVDS,
            reserveVDS: reserveVDS,
            integrityExtent: vdsParsed.integrityExtent,
            partitionStartLBA: vdsParsed.partitionStart,
            partitionLengthBlocks: vdsParsed.partitionLength,
            partitionAccessType: vdsParsed.accessType,
            hasVirtualPartition: virtualRef != nil,
            physicalPartitionRef: physicalRef,
            virtualPartitionRef: virtualRef,
            metadataPartitionRef: metadataRef,
            fsdLocation: vdsParsed.fsdLocation,
            rootDirectoryICB: UDFSpec.LongAd(byteLength: 0, location: UDFSpec.LBAddr(logicalBlockNumber: 0, partitionReferenceNumber: 0)),
            vatICBLBA: vatICBLBA,
            vatICBPBN: vatICBPBN,
            previousVATICBPBN: prevVATPBN,
            vatIsUDF200: vatIs200,
            vatEntryCount: vatEntries.count,
            numberOfFiles: numFiles,
            numberOfDirectories: numDirs,
            nextUniqueID: nextUniqueID,
            vatRecoveredFromOlderSnapshot: vatRecoveredFromOlderSnapshot,
            vatICBSectorSHA256: vatICBRawSector.map(opticalSectorSHA256),
            vatPayloadSHA256: selectedVAT?.payloadSHA256,
            vdsTagSerialConsistent: vdsParsed.serialNumbers == [tagSerial]
                && (selectedVAT?.tagSerialNumber ?? tagSerial) == tagSerial,
            vatExtentPhysicalRuns: selectedVAT?.physicalRuns ?? []
        )
        // Open volumes can legitimately have stale counts while the OS is updating them.
        let expectsEntries = closedIntegrity && virtualRef == nil && metadataRef == nil
            && vdsParsed.accessType == UDFSpec.PartitionAccessType.overwritable.rawValue
            && (lvidNumFiles > 0 || lvidNumDirs > 1)
        var ctx = ParsedVolumeContext(
            integrityClosed: verifiedClose,
            expectsRootEntries: expectsEntries,
            info: provisionalInfo,
            partitionMaps: vdsParsed.partitionMaps,
            vatEntries: vatEntries,
            vatICBRawSector: vatICBRawSector,
            sparingMap: sparingMap,
            metadataExtents: metadataExtents
        )

        let fsdLBA = try ctx.resolveLBA(partRef: vdsParsed.fsdLocation.partitionReferenceNumber, lbn: vdsParsed.fsdLocation.logicalBlockNumber)
        let fsdSec = try reader.readSectors(lba: fsdLBA, count: 1)
        guard UDFSpec.parseAndVerifyTag(fsdSec, expectedTagID: .fileSetDescriptor, expectedLocation: vdsParsed.fsdLocation.logicalBlockNumber) != nil else {
            throw BurnEngineError.commandFailed("UDF File Set Descriptor (LBA \(fsdLBA)) 校验失败。")
        }
        let rootICB = UDFSpec.readLongAd(fsdSec, 400)
        ctx.info.rootDirectoryICB = rootICB
        return ctx
    }

    private struct ParsedVDS {
        var volumeName: String
        var udfRevision: UInt16
        var partitionStart: UInt32
        var partitionLength: UInt32
        var accessType: UInt32
        var fsdLocation: UDFSpec.LBAddr
        var integrityExtent: UDFSpec.ExtentAd
        var partitionMaps: [UInt16: ParsedPartitionMap]
        var serialNumbers: Set<UInt16>
    }

    private static func parseVDS(reader: UDFSectorReader, extent: UDFSpec.ExtentAd) throws -> ParsedVDS {
        let sectorCount = min(64, Int((UInt64(extent.length) + UInt64(reader.sectorSize) - 1) / UInt64(reader.sectorSize)))
        guard sectorCount > 0 else {
            throw BurnEngineError.commandFailed("UDF VDS 长度为 0。")
        }

        var volumeName = "UDF_DISC"
        var udfRevision: UInt16 = 0
        var partitionStart: UInt32?
        var partitionLength: UInt32 = 0
        var accessType: UInt32 = 1
        var fsdLocation: UDFSpec.LBAddr?
        var integrityExtent = UDFSpec.ExtentAd(length: 0, location: 0)
        var partitionMaps: [UInt16: ParsedPartitionMap] = [:]
        var serialNumbers = Set<UInt16>()

        for i in 0..<sectorCount {
            let lba = UInt64(extent.location) + UInt64(i)
            guard let loc = UInt32(exactly: lba), let sec = reader.tryReadSector(lba: lba),
                  let tag = UDFSpec.parseAndVerifyTag(sec, expectedLocation: loc) else {
                continue
            }
            serialNumbers.insert(tag.tagSerialNumber)
            switch tag.tagID {
            case UDFSpec.TagID.terminatingDescriptor.rawValue:
                break
            case UDFSpec.TagID.primaryVolumeDescriptor.rawValue:
                let pvdName = UDFSpec.decodeDString(sec, offset: 24, length: 32)
                if volumeName == "UDF_DISC" && !pvdName.isEmpty {
                    volumeName = pvdName
                }
            case UDFSpec.TagID.partitionDescriptor.rawValue:
                accessType = UDFSpec.readUInt32LE(sec, 184)
                partitionStart = UDFSpec.readUInt32LE(sec, 188)
                partitionLength = UDFSpec.readUInt32LE(sec, 192)
            case UDFSpec.TagID.logicalVolumeDescriptor.rawValue:
                let lvdName = UDFSpec.decodeDString(sec, offset: 84, length: 128)
                if !lvdName.isEmpty { volumeName = lvdName }
                let rev = UDFSpec.readUInt16LE(sec, 216 + 24)
                if rev >= 0x0102 { udfRevision = rev }
                let fsdLongAd = UDFSpec.readLongAd(sec, 248)
                fsdLocation = fsdLongAd.location
                let mapTableLen = Int(UDFSpec.readUInt32LE(sec, 264))
                let numMaps = Int(UDFSpec.readUInt32LE(sec, 268))
                integrityExtent = UDFSpec.readExtentAd(sec, 432)

                var cursor = 440
                let mapEnd = min(sec.count, 440 + mapTableLen)
                for mapIdx in 0..<numMaps {
                    guard cursor + 2 <= mapEnd else { break }
                    let mapType = sec[cursor]
                    let mapLen = Int(sec[cursor + 1])
                    guard mapLen >= 6, cursor + mapLen <= mapEnd else { break }
                    if mapType == 1 {
                        let partNum = UDFSpec.readUInt16LE(sec, cursor + 4)
                        partitionMaps[UInt16(mapIdx)] = ParsedPartitionMap(
                            refNumber: UInt16(mapIdx),
                            kind: .physical,
                            physicalPartitionNumber: partNum
                        )
                    } else if mapType == 2 && mapLen >= 64 {
                        let idData = sec.subdata(in: (cursor + 5)..<(cursor + 28))
                        let idStr = String(bytes: idData.prefix(while: { $0 != 0 }), encoding: .ascii) ?? ""
                        let partNum = UDFSpec.readUInt16LE(sec, cursor + 38)
                        if idStr == "*UDF Virtual Partition" {
                            partitionMaps[UInt16(mapIdx)] = ParsedPartitionMap(
                                refNumber: UInt16(mapIdx),
                                kind: .virtualVAT,
                                physicalPartitionNumber: partNum
                            )
                        } else if idStr == "*UDF Sparable Partition" {
                            let pktLen = UDFSpec.readUInt16LE(sec, cursor + 40)
                            let numTables = min(4, Int(sec[cursor + 42]))
                            let tblSizeBytes = UDFSpec.readUInt32LE(sec, cursor + 44)
                            var locs: [UInt32] = []
                            for t in 0..<numTables {
                                locs.append(UDFSpec.readUInt32LE(sec, cursor + 48 + t * 4))
                            }
                            partitionMaps[UInt16(mapIdx)] = ParsedPartitionMap(
                                refNumber: UInt16(mapIdx),
                                kind: .sparable,
                                physicalPartitionNumber: partNum,
                                packetLength: pktLen,
                                sparingTableSizeBytes: tblSizeBytes,
                                sparingTableLocations: locs
                            )
                        } else if idStr == "*UDF Metadata Partition" {
                            let metaLoc = UDFSpec.readUInt32LE(sec, cursor + 40)
                            let mirrorLoc = UDFSpec.readUInt32LE(sec, cursor + 44)
                            partitionMaps[UInt16(mapIdx)] = ParsedPartitionMap(
                                refNumber: UInt16(mapIdx),
                                kind: .metadata,
                                physicalPartitionNumber: partNum,
                                metadataFileLoc: metaLoc,
                                metadataMirrorLoc: mirrorLoc
                            )
                        }
                    }
                    cursor += mapLen
                }
            default:
                break
            }
            if tag.tagID == UDFSpec.TagID.terminatingDescriptor.rawValue {
                break
            }
        }

        guard let partStart = partitionStart, let fsd = fsdLocation, !partitionMaps.isEmpty else {
            throw BurnEngineError.commandFailed("UDF VDS 缺少 Partition Descriptor 或 Logical Volume Descriptor。")
        }

        return ParsedVDS(
            volumeName: volumeName,
            udfRevision: udfRevision,
            partitionStart: partStart,
            partitionLength: partitionLength,
            accessType: accessType,
            fsdLocation: fsd,
            integrityExtent: integrityExtent,
            partitionMaps: partitionMaps,
            serialNumbers: serialNumbers
        )
    }

    private static func parseLatestLVID(reader: UDFSectorReader, extent: UDFSpec.ExtentAd) -> (nextUniqueID: UInt64, numFiles: UInt32, numDirs: UInt32, closed: Bool, complete: Bool) {
        var closed = false
        // Recovery can use older counts. Ejection must verify the end of the sequence, too.
        var complete = true
        var nextUID: UInt64 = 16
        var numFiles: UInt32 = 0
        var numDirs: UInt32 = 1
        var curExt = extent
        for _ in 0..<8 {
            let declared = Int((UInt64(curExt.length) + UInt64(reader.sectorSize) - 1) / UInt64(reader.sectorSize))
            let secs = min(32, declared)
            var ended = declared <= secs
            guard secs > 0 else { break }
            var nextExt = UDFSpec.ExtentAd(length: 0, location: 0)
            for i in 0..<secs {
                let lba = UInt64(curExt.location) + UInt64(i)
                guard let location = UInt32(exactly: lba), let sec = reader.tryReadSector(lba: lba) else {
                    complete = false
                    break
                }
                guard let tag = UDFSpec.parseAndVerifyTag(sec, expectedLocation: location) else {
                    if i == 0 || !sec.allSatisfy({ $0 == 0 }) { complete = false }
                    ended = true
                    break
                }
                if tag.tagID == UDFSpec.TagID.terminatingDescriptor.rawValue { ended = true; break }
                if tag.tagID == UDFSpec.TagID.logicalVolumeIntegrityDescriptor.rawValue {
                    closed = false
                    nextExt = UDFSpec.readExtentAd(sec, 32)
                    nextUID = max(nextUID, UDFSpec.readUInt64LE(sec, 40))
                    let nPart = Int(UDFSpec.readUInt32LE(sec, 72))
                    let implLen = Int(UDFSpec.readUInt32LE(sec, 76))
                    let implOff = 80 + nPart * 8
                    if implLen >= 40 && implOff + 40 <= sec.count {
                        closed = UDFSpec.readUInt32LE(sec, 28) == 1
                            && Int(tag.descriptorCRCLength) + 16 >= implOff + 40
                        numFiles = UDFSpec.readUInt32LE(sec, implOff + 32)
                        numDirs = UDFSpec.readUInt32LE(sec, implOff + 36)
                    }
                } else {
                    complete = false
                }
            }
            if !ended { complete = false }
            if nextExt.length > 0 && nextExt.location > 0 {
                curExt = nextExt
            } else {
                return (nextUID, numFiles, numDirs, closed, complete && nextExt.length == 0)
            }
        }
        return (nextUID, numFiles, numDirs, closed, false)
    }

    private struct ParsedVATData {
        var isUDF200: Bool
        var volumeName: String?
        var previousVATICBPBN: UInt32
        var numberOfFiles: UInt32
        var numberOfDirectories: UInt32
        var entries: [UInt32]
        var vatFEUniqueID: UInt64
        var timestamp: Date?
        var tagSerialNumber: UInt16
        var payloadSHA256: String
        var physicalRuns: [UDFPhysicalExtentRun]
    }

    /// Only a known recorded range can distinguish a padded short track from
    /// an incomplete packet. Keep the generic image and pinned-recovery rules strict.
    static func confirmClosedPadding(_ info: UDFVolumeInfo?, media: MediaInfo, track: TrackInfo,
                                     end: UInt64, backend: any UDFBlockReadable) -> Bool {
        guard let info, media.mediaType == "DVD+R", media.isAppendable, !media.isBlank,
              media.state == .present, media.blocksFree > 0,
              track.lifecycleState == .closed, track.blankKnown, !track.isBlankTrack,
              track.sessionNumber == media.sessionCount, track.trackNumber == media.trackCount,
              track.endOfTrackLBA == end, end <= UInt64(UInt32.max),
              let geometry = StagingPlanner.resolveActiveUDFSessionGeometry(from: media.tracks),
              !geometry.isOpenPacketTrack, geometry.sessionStartLBA == track.startLBA,
              geometry.lastRecordedLBA == end, let next = geometry.nextWritableLBA, next > end,
              info.udfRevision == 0x0201, info.vatIsUDF200, info.vdsTagSerialConsistent,
              info.metadataPartitionRef == nil,
              next < UInt64(info.partitionStartLBA) + UInt64(info.partitionLengthBlocks),
              info.avdpLBA == track.startLBA + 256, info.sessionStartLBA == track.startLBA,
              let vat = info.vatICBLBA, vat > info.avdpLBA, vat < end,
              (33...1024).contains(end - vat),
              info.vatExtentPhysicalRuns.allSatisfy({
                  UInt64($0.startLBA) >= track.startLBA && UInt64($0.startLBA) + UInt64($0.sectorCount) <= vat
              }) else { return false }

        // Read all bytes, including the final physical sector. A short read is not padding.
        var cursor = vat + 1
        while cursor <= end {
            let count = Int(min(32, end - cursor + 1))
            guard let data = try? backend.readAlignedSectors(lba: cursor, count: count),
                  data.count == count * UDFSpec.sectorSize, data.allSatisfy({ $0 == 0 }) else { return false }
            cursor += UInt64(count)
        }
        guard (try? verifyPinnedVAT(backend: backend, expected: info)) != nil,
              let previous = info.previousVATICBPBN else { return false }
        if previous == UDFSpec.unallocatedVATEntry { return track.sessionNumber == 1 }
        let priorLBA = UInt64(info.partitionStartLBA) + UInt64(previous)
        let reader = UDFSectorReader(backend: backend)
        reader.maxReadableLBA = track.startLBA > 0 ? track.startLBA - 1 : 0
        guard priorLBA < track.startLBA, let prior = reader.tryReadSector(lba: priorLBA),
              let parsed = try? parseVATAtSector(sector: prior, expectedPBN: previous, reader: reader,
                  partitionStart: info.partitionStartLBA, physicalPartRef: info.physicalPartitionRef),
              parsed.isUDF200 else { return false }
        return true
    }

    static func verifyPinnedVAT(backend: any UDFBlockReadable, expected: UDFVolumeInfo) throws {
        let reader = UDFSectorReader(backend: backend)
        guard let lba = expected.vatICBLBA, let pbn = expected.vatICBPBN,
              let sector = reader.tryReadSector(lba: lba),
              opticalSectorSHA256(sector) == expected.vatICBSectorSHA256,
              let parsed = try? parseVATAtSector(sector: sector, expectedPBN: pbn, reader: reader,
                                                partitionStart: expected.partitionStartLBA,
                                                physicalPartRef: expected.physicalPartitionRef),
              parsed.payloadSHA256 == expected.vatPayloadSHA256,
              parsed.physicalRuns == expected.vatExtentPhysicalRuns else {
            throw BurnEngineError.mediaChanged
        }
    }

    private static func parseVATAtSector(
        sector: Data,
        expectedPBN: UInt32,
        reader: UDFSectorReader,
        partitionStart: UInt32,
        physicalPartRef: UInt16
    ) throws -> ParsedVATData? {
        guard let tag = UDFSpec.parseAndVerifyTag(sector, expectedLocation: expectedPBN) else { return nil }
        guard tag.tagID == UDFSpec.TagID.fileEntry.rawValue || tag.tagID == UDFSpec.TagID.extendedFileEntry.rawValue,
              sector[27] == UDFSpec.ICBFileType.virtualAllocationTable.rawValue
                || sector[27] == UDFSpec.ICBFileType.unspecified.rawValue else {
            return nil
        }
        let icb = try parseICB(
            sector: sector,
            expectedLocation: expectedPBN,
            defaultPartRef: physicalPartRef,
            reader: reader,
            resolveRaw: { ref, blk in
                guard ref == physicalPartRef else { throw BurnEngineError.mediaChanged }
                return UInt64(partitionStart) + UInt64(blk)
            }
        )
        let is200 = icb.fileType == UDFSpec.ICBFileType.virtualAllocationTable.rawValue
        let is150Candidate = icb.fileType == UDFSpec.ICBFileType.unspecified.rawValue
        guard is200 || is150Candidate else { return nil }
        guard icb.informationLength > 0, icb.informationLength <= UDFSpec.maxVATFileSize else { return nil }

        let vatBytes: Data
        var physicalRuns: [UDFPhysicalExtentRun] = []
        if let inline = icb.inlineData {
            let targetLen = Int(icb.informationLength)
            guard inline.count >= targetLen else { return nil }
            vatBytes = Data(inline.prefix(targetLen))
        } else {
            var assembled = Data()
            assembled.reserveCapacity(Int(icb.informationLength))
            var remaining = icb.informationLength
            for ext in icb.extents {
                guard remaining > 0 else { break }
                let toRead = min(remaining, UInt64(ext.byteLength))
                let sectorCount = (toRead + UInt64(reader.sectorSize) - 1) / UInt64(reader.sectorSize)
                guard !ext.isSparseZero, ext.partitionRef == physicalPartRef, sectorCount > 0,
                      let startLBA = UInt32(exactly: UInt64(partitionStart) + UInt64(ext.logicalBlockNumber)),
                      UInt64(startLBA) + sectorCount - 1 <= UInt64(UInt32.max),
                      let runCount = UInt16(exactly: sectorCount) else { return nil }
                physicalRuns.append(UDFPhysicalExtentRun(startLBA: startLBA, sectorCount: runCount))
                let extent = try reader.readSectors(lba: UInt64(startLBA), count: Int(runCount))
                assembled.append(extent.prefix(Int(toRead)))
                remaining -= toRead
            }
            guard remaining == 0, assembled.count == Int(icb.informationLength) else { return nil }
            vatBytes = assembled
        }

        if is200 {
            guard vatBytes.count >= 152 else { return nil }
            let headerLen = Int(UDFSpec.readUInt16LE(vatBytes, 0))
            guard headerLen >= 152, headerLen <= vatBytes.count, (vatBytes.count - headerLen) % 4 == 0 else { return nil }
            let volName = UDFSpec.decodeDString(vatBytes, offset: 4, length: 128)
            let prevVAT = UDFSpec.readUInt32LE(vatBytes, 132)
            let nFiles = UDFSpec.readUInt32LE(vatBytes, 136)
            let nDirs = UDFSpec.readUInt32LE(vatBytes, 140)
            let tableBytes = vatBytes.count - headerLen
            let entryCount = tableBytes / 4
            var entries: [UInt32] = []
            entries.reserveCapacity(entryCount)
            for i in 0..<entryCount {
                entries.append(UDFSpec.readUInt32LE(vatBytes, headerLen + i * 4))
            }
            return ParsedVATData(
                isUDF200: true,
                volumeName: volName.isEmpty ? nil : volName,
                previousVATICBPBN: prevVAT,
                numberOfFiles: nFiles,
                numberOfDirectories: nDirs,
                entries: entries,
                vatFEUniqueID: icb.uniqueID,
                timestamp: icb.modifiedAt,
                tagSerialNumber: tag.tagSerialNumber,
                payloadSHA256: opticalSectorSHA256(vatBytes),
                physicalRuns: physicalRuns
            )
        } else {
            // UDF 1.50 VAT: trailing 36 bytes = 32-byte regid ("*UDF Virtual Alloc Tbl") + 4-byte prevVAT
            guard vatBytes.count >= 36, (vatBytes.count - 36) % 4 == 0 else { return nil }
            let tailStart = vatBytes.count - 36
            let idSlice = vatBytes.subdata(in: (tailStart + 1)..<(tailStart + 24))
            let idStr = String(bytes: idSlice.prefix(while: { $0 != 0 }), encoding: .ascii) ?? ""
            guard idStr == "*UDF Virtual Alloc Tbl" else { return nil }
            let prevVAT = UDFSpec.readUInt32LE(vatBytes, tailStart + 32)
            let entryCount = tailStart / 4
            var entries: [UInt32] = []
            entries.reserveCapacity(entryCount)
            for i in 0..<entryCount {
                entries.append(UDFSpec.readUInt32LE(vatBytes, i * 4))
            }
            return ParsedVATData(
                isUDF200: false,
                volumeName: nil,
                previousVATICBPBN: prevVAT,
                numberOfFiles: 0,
                numberOfDirectories: 1,
                entries: entries,
                vatFEUniqueID: icb.uniqueID,
                timestamp: icb.modifiedAt,
                tagSerialNumber: tag.tagSerialNumber,
                payloadSHA256: opticalSectorSHA256(vatBytes),
                physicalRuns: physicalRuns
            )
        }
    }

    // MARK: - ICB, Directory & File Stream Reading

    private static func parseICB(
        sector: Data,
        expectedLocation: UInt32,
        defaultPartRef: UInt16,
        reader: UDFSectorReader,
        resolveRaw: (UInt16, UInt32) throws -> UInt64
    ) throws -> ParsedICB {
        guard let tag = UDFSpec.parseAndVerifyTag(sector, expectedLocation: expectedLocation) else {
            throw BurnEngineError.commandFailed("UDF ICB 描述符校验失败（location=\(expectedLocation)）。")
        }
        let isExtended: Bool
        let headerSize: Int
        let lenEAOff: Int
        let lenADOff: Int
        let uidOff: Int
        let mtimeOff: Int

        if tag.tagID == UDFSpec.TagID.extendedFileEntry.rawValue {
            isExtended = true
            headerSize = 216
            mtimeOff = 92
            uidOff = 200
            lenEAOff = 208
            lenADOff = 212
        } else if tag.tagID == UDFSpec.TagID.fileEntry.rawValue {
            isExtended = false
            headerSize = 176
            mtimeOff = 84
            uidOff = 160
            lenEAOff = 168
            lenADOff = 172
        } else {
            throw BurnEngineError.commandFailed("意外的 UDF ICB Tag：\(tag.tagID)")
        }

        let fileType = sector[27]
        let icbFlags = UDFSpec.readUInt16LE(sector, 34)
        let adType = icbFlags & 0x07
        let linkCount = UDFSpec.readUInt16LE(sector, 48)
        let infoLength = UDFSpec.readUInt64LE(sector, 56)
        let mtime = UDFSpec.decodeTimestamp(sector, offset: mtimeOff)
        let uniqueID = UDFSpec.readUInt64LE(sector, uidOff)
        let lenEA = Int(UDFSpec.readUInt32LE(sector, lenEAOff))
        let lenAD = Int(UDFSpec.readUInt32LE(sector, lenADOff))

        let adStart = headerSize + lenEA
        guard adStart <= sector.count, adStart + lenAD <= sector.count else {
            throw BurnEngineError.commandFailed("UDF ICB 分配描述符范围越界。")
        }

        if adType == UDFSpec.AllocationDescriptorType.inlineData.rawValue {
            let inline = sector.subdata(in: adStart..<(adStart + lenAD))
            return ParsedICB(
                isExtended: isExtended,
                tagLocation: expectedLocation,
                fileType: fileType,
                adType: adType,
                fileLinkCount: linkCount,
                informationLength: infoLength,
                modifiedAt: mtime,
                uniqueID: uniqueID,
                inlineData: inline,
                extents: [],
                rawSector: sector
            )
        }

        var extents: [ParsedExtent] = []
        var adBlob = sector.subdata(in: adStart..<(adStart + lenAD))
        var visitedAEDs: Set<UInt64> = []

        while !adBlob.isEmpty {
            var nextAED: (partRef: UInt16, lbn: UInt32, length: Int)?
            var cursor = 0
            switch adType {
            case 0: // ShortAd (8 bytes)
                while cursor + 8 <= adBlob.count {
                    let ad = UDFSpec.readShortAd(adBlob, cursor)
                    cursor += 8
                    if ad.byteLength == 0 { break }
                    if ad.extentType == 3 {
                        nextAED = (defaultPartRef, ad.position, Int(ad.byteLength))
                        break
                    }
                    extents.append(ParsedExtent(
                        partitionRef: defaultPartRef,
                        logicalBlockNumber: ad.position,
                        byteLength: ad.byteLength,
                        isSparseZero: ad.extentType != 0
                    ))
                }
            case 1: // LongAd (16 bytes)
                while cursor + 16 <= adBlob.count {
                    let ad = UDFSpec.readLongAd(adBlob, cursor)
                    cursor += 16
                    if ad.byteLength == 0 { break }
                    if ad.extentType == 3 {
                        nextAED = (ad.location.partitionReferenceNumber, ad.location.logicalBlockNumber, Int(ad.byteLength))
                        break
                    }
                    extents.append(ParsedExtent(
                        partitionRef: ad.location.partitionReferenceNumber,
                        logicalBlockNumber: ad.location.logicalBlockNumber,
                        byteLength: ad.byteLength,
                        isSparseZero: ad.extentType != 0
                    ))
                }
            case 2: // ExtendedAd (20 bytes)
                while cursor + 20 <= adBlob.count {
                    let rawLen = UDFSpec.readUInt32LE(adBlob, cursor)
                    let extType = UInt8((rawLen >> 30) & 0x03)
                    let byteLen = rawLen & 0x3FFF_FFFF
                    let lbn = UDFSpec.readUInt32LE(adBlob, cursor + 12)
                    let pRef = UDFSpec.readUInt16LE(adBlob, cursor + 16)
                    cursor += 20
                    if byteLen == 0 { break }
                    if extType == 3 {
                        nextAED = (pRef, lbn, Int(byteLen))
                        break
                    }
                    extents.append(ParsedExtent(
                        partitionRef: pRef,
                        logicalBlockNumber: lbn,
                        byteLength: byteLen,
                        isSparseZero: extType != 0
                    ))
                }
            default:
                throw BurnEngineError.commandFailed("不支持的 UDF 分配描述符类型：\(adType)")
            }

            if let aed = nextAED {
                let aedLBA = try resolveRaw(aed.partRef, aed.lbn)
                guard !visitedAEDs.contains(aedLBA), visitedAEDs.count < 1024 else {
                    throw BurnEngineError.commandFailed("UDF AED 链表循环或超深。")
                }
                visitedAEDs.insert(aedLBA)
                let aedSec = try reader.readSectors(lba: aedLBA, count: 1)
                guard UDFSpec.parseAndVerifyTag(aedSec, expectedTagID: .allocationExtentDescriptor, expectedLocation: aed.lbn) != nil else {
                    throw BurnEngineError.commandFailed("UDF AED 校验失败 (LBA \(aedLBA))。")
                }
                let aedDataLen = Int(UDFSpec.readUInt32LE(aedSec, 20))
                guard 24 + aedDataLen <= aedSec.count else {
                    throw BurnEngineError.commandFailed("UDF AED 长度越界。")
                }
                adBlob = aedSec.subdata(in: 24..<(24 + aedDataLen))
            } else {
                break
            }
        }

        return ParsedICB(
            isExtended: isExtended,
            tagLocation: expectedLocation,
            fileType: fileType,
            adType: adType,
            fileLinkCount: linkCount,
            informationLength: infoLength,
            modifiedAt: mtime,
            uniqueID: uniqueID,
            inlineData: nil,
            extents: extents,
            rawSector: sector
        )
    }

    private static func readICB(reader: UDFSectorReader, ctx: ParsedVolumeContext, icb: UDFSpec.LongAd) throws -> ParsedICB {
        let lba = try ctx.resolveLBA(partRef: icb.location.partitionReferenceNumber, lbn: icb.location.logicalBlockNumber)
        let sec = try reader.readSectors(lba: lba, count: 1)
        return try parseICB(
            sector: sec,
            expectedLocation: icb.location.logicalBlockNumber,
            defaultPartRef: icb.location.partitionReferenceNumber,
            reader: reader,
            resolveRaw: { pRef, blk in try ctx.resolveLBA(partRef: pRef, lbn: blk) }
        )
    }

    private static func readStreamBytes(reader: UDFSectorReader, ctx: ParsedVolumeContext, icb: ParsedICB, maxBytes: UInt64 = 32 * 1024 * 1024) throws -> Data {
        guard icb.informationLength <= maxBytes else {
            throw BurnEngineError.commandFailed("UDF 元数据流过大（\(icb.informationLength) 字节）。")
        }
        let targetLen = Int(icb.informationLength)
        if let inline = icb.inlineData {
            guard inline.count >= targetLen else {
                throw BurnEngineError.commandFailed("UDF 内联元数据流截断（预期 \(targetLen) 字节，实得 \(inline.count) 字节）。")
            }
            return Data(inline.prefix(targetLen))
        }
        var out = Data()
        out.reserveCapacity(targetLen)
        var remaining = icb.informationLength
        for ext in icb.extents {
            guard remaining > 0 else { break }
            let chunkLen = min(remaining, UInt64(ext.byteLength))
            if ext.isSparseZero {
                out.append(Data(count: Int(chunkLen)))
                remaining -= chunkLen
            } else {
                try reader.streamResolvedExtent(
                    startBlock: ext.logicalBlockNumber,
                    byteLength: chunkLen,
                    resolveBlock: { blk in try ctx.resolveLBA(partRef: ext.partitionRef, lbn: blk) }
                ) { chunk in
                    out.append(chunk)
                    remaining -= UInt64(chunk.count)
                }
            }
        }
        guard remaining == 0, out.count == targetLen else {
            throw BurnEngineError.commandFailed("UDF 流数据不完整（预期 \(targetLen) 字节，实得 \(out.count) 字节）。")
        }
        return out
    }

    private static func expectedFIDTagLocation(parsedDir: ParsedICB, streamByteOffset: Int, sectorSize: Int) -> UInt32? {
        if parsedDir.inlineData != nil {
            return parsedDir.tagLocation
        }
        var remaining = UInt64(streamByteOffset)
        for ext in parsedDir.extents {
            let extLen = UInt64(ext.byteLength)
            if remaining < extLen {
                guard !ext.isSparseZero else { return nil }
                let blockOff = remaining / UInt64(sectorSize)
                let sum = UInt64(ext.logicalBlockNumber) + blockOff
                guard sum <= UInt64(UInt32.max) else { return nil }
                return UInt32(sum)
            }
            remaining -= extLen
        }
        return nil
    }

    // Recovery can follow the anchor alone. A disc handed to another OS also needs a complete VRS.
    private static func hasDVDRecognitionSequence(_ reader: UDFSectorReader) -> Bool {
        var inArea = false
        var foundNSR = false
        for lba in 16..<256 {
            guard let sector = reader.tryReadSector(lba: UInt64(lba)), sector.count >= 7 else { return false }
            let id = String(decoding: sector[1..<6], as: UTF8.self)
            if !inArea && id == "CD001" { continue } // ISO/UDF bridge
            guard sector[0] == 0, sector[6] == 1 else { return false }
            switch id {
            case "BEA01" where !inArea: inArea = true
            case "NSR02", "NSR03":
                guard inArea else { return false }
                foundNSR = true
            case "BOOT2" where inArea: continue
            case "TEA01": return foundNSR
            default: return false
            }
        }
        return false
    }

    package static func checkDVDDirectory(_ expected: DVDDirectory, backend: any UDFBlockReadable) throws {
        let reader = UDFSectorReader(backend: backend)
        guard hasDVDRecognitionSequence(reader) else {
            throw DVDCheckError(L10n.tr("error.dvd_check.udf_recognition"))
        }
        let ctx = try loadVolumeContext(reader: reader, sessionStartLBA: 0, lastRecordedLBA: nil)
        guard ctx.integrityClosed, !ctx.info.hasVirtualPartition else {
            throw DVDCheckError(L10n.tr("error.dvd_check.save_unconfirmed"))
        }

        // Removing matched paths detects both resurrected deletions and missing additions.
        var pending = expected.items
        var visited = Set<UDFSpec.LBAddr>()
        func compare(_ icb: UDFSpec.LongAd, prefix: String, depth: Int) throws {
            guard depth < 64, visited.insert(icb.location).inserted else {
                throw DVDCheckError(L10n.tr("error.dvd_check.dir_depth_or_loop"))
            }
            let entries = try readDirectoryChildren(reader: reader, ctx: ctx, dirICB: icb, parentPath: prefix)
            for entry in entries where !DVDDirectory.ignores(entry.name, atRoot: prefix.isEmpty) {
                let actual: DVDDirectory.Item = entry.isDirectory ? .folder : .file(entry.sizeBytes)
                guard !entry.isSymlink, pending.removeValue(forKey: entry.relativePath) == actual else {
                    throw DVDCheckError(L10n.fmt("error.dvd_check.entry_mismatch_format", entry.relativePath))
                }
                if entry.isDirectory { try compare(entry.icb, prefix: entry.relativePath, depth: depth + 1) }
            }
        }
        try compare(ctx.info.rootDirectoryICB, prefix: "", depth: 0)
        if let missing = pending.keys.min() {
            throw DVDCheckError(L10n.fmt("error.dvd_check.entry_missing_format", missing))
        }
    }

    private static func readDirectoryChildren(
        reader: UDFSectorReader,
        ctx: ParsedVolumeContext,
        dirICB: UDFSpec.LongAd,
        parentPath: String
    ) throws -> [UDFDiscEntry] {
        let parsedDir = try readICB(reader: reader, ctx: ctx, icb: dirICB)
        guard parsedDir.fileType == UDFSpec.ICBFileType.directory.rawValue else {
            throw BurnEngineError.commandFailed("目标 ICB 不是目录。")
        }
        let stream = try readStreamBytes(reader: reader, ctx: ctx, icb: parsedDir)
        var entries: [UDFDiscEntry] = []
        var liveNames = Set<String>()
        var cursor = 0
        while cursor < stream.count {
            guard cursor + 38 <= stream.count else {
                throw BurnEngineError.commandFailed("UDF 目录流尾部存在截断的 FID 记录（offset=\(cursor), stream=\(stream.count)）。")
            }
            let characteristics = stream[cursor + 18]
            let lenFI = Int(stream[cursor + 19])
            let childICB = UDFSpec.readLongAd(stream, cursor + 20)
            let lenIU = Int(UDFSpec.readUInt16LE(stream, cursor + 36))
            let unpadded = 38 + lenIU + lenFI
            let padded = (unpadded + 3) & ~3
            guard cursor + padded <= stream.count else {
                throw BurnEngineError.commandFailed("UDF 目录 FID 长度越界（offset=\(cursor), len=\(padded), stream=\(stream.count)）。")
            }

            let expectedLoc = expectedFIDTagLocation(parsedDir: parsedDir, streamByteOffset: cursor, sectorSize: ctx.info.sectorSize)
            let minFIDCRCLength = (38 - 16) + lenIU + lenFI
            guard UDFSpec.parseAndVerifyTag(
                stream,
                at: cursor,
                expectedTagID: .fileIdentifierDescriptor,
                expectedLocation: expectedLoc,
                maxLength: padded,
                minimumCRCLength: minFIDCRCLength
            ) != nil else {
                throw BurnEngineError.commandFailed("UDF 目录 FID 描述符校验失败（offset=\(cursor)）。")
            }

            let isDeleted = (characteristics & 0x04) != 0
            let isParent = (characteristics & 0x08) != 0
            let isDir = (characteristics & 0x02) != 0

            if !isDeleted && !isParent {
                guard lenFI > 0 else {
                    throw BurnEngineError.commandFailed("UDF 目录包含长度为 0 的无效文件名项（offset=\(cursor)），已中止以防数据丢失。")
                }
                let fiData = stream.subdata(in: (cursor + 38 + lenIU)..<(cursor + 38 + lenIU + lenFI))
                let rawName = UDFSpec.decodeCS0(fiData)
                let safeName = sanitizeFilename(rawName)
                guard !safeName.isEmpty else {
                    throw BurnEngineError.commandFailed("UDF 目录包含损坏或非法的文件名项（offset=\(cursor)），已中止以防数据丢失。")
                }
                // Both lookup and table selection use the normalized path.
                // Hard links with distinct names remain independent entries.
                guard liveNames.insert(safeName).inserted else {
                    throw BurnEngineError.commandFailed("UDF 目录包含同名项目，无法安全区分，请保留原盘并检查光盘目录。")
                }
                let childMeta = try readICB(reader: reader, ctx: ctx, icb: childICB)
                let isSymlink = (childMeta.fileType == UDFSpec.ICBFileType.symbolicLink.rawValue)
                let resolvedIsDir = isDir || (childMeta.fileType == UDFSpec.ICBFileType.directory.rawValue)
                let relPath = parentPath.isEmpty ? safeName : "\(parentPath)/\(safeName)"
                entries.append(UDFDiscEntry(
                    name: safeName,
                    relativePath: relPath,
                    isDirectory: resolvedIsDir,
                    isSymlink: isSymlink,
                    sizeBytes: resolvedIsDir ? 0 : childMeta.informationLength,
                    modifiedAt: childMeta.modifiedAt,
                    icb: childICB,
                    uniqueID: childMeta.uniqueID
                ))
            }
            cursor += padded
        }
        if entries.isEmpty, ctx.expectsRootEntries, dirICB.location == ctx.info.rootDirectoryICB.location {
            throw MissingUDFRootEntries()
        }
        return entries
    }

    private static func extractFileICB(
        reader: UDFSectorReader,
        ctx: ParsedVolumeContext,
        icb: UDFSpec.LongAd,
        to destinationURL: URL,
        cancelHandle: OperationCancelHandle?
    ) throws {
        let parsed = try readICB(reader: reader, ctx: ctx, icb: icb)
        guard parsed.fileType == UDFSpec.ICBFileType.randomAccessByteFile.rawValue
            || parsed.fileType == UDFSpec.ICBFileType.unspecified.rawValue
            || parsed.fileType == UDFSpec.ICBFileType.realTimeFile.rawValue else {
            throw BurnEngineError.commandFailed("不支持导出的 UDF 文件类型：\(parsed.fileType)")
        }

        let fm = FileManager.default
        var isExistingDir: ObjCBool = false
        if fm.fileExists(atPath: destinationURL.path, isDirectory: &isExistingDir), isExistingDir.boolValue {
            throw BurnEngineError.commandFailed("导出目标路径已是目录，拒绝覆盖：\(destinationURL.path)")
        }
        let parentDir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        let tempURL = parentDir.appendingPathComponent(".discdeck-extract-\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: tempURL.path, contents: nil) else {
            throw BurnEngineError.commandFailed("无法创建临时导出文件：\(tempURL.path)")
        }
        var committed = false
        defer {
            if !committed {
                try? fm.removeItem(at: tempURL)
            }
        }

        do {
            let handle = try FileHandle(forWritingTo: tempURL)
            defer { try? handle.close() }

            if let inline = parsed.inlineData {
                let targetLen = Int(parsed.informationLength)
                guard inline.count >= targetLen else {
                    throw BurnEngineError.commandFailed("UDF 内联文件数据截断（预期 \(targetLen) 字节，实得 \(inline.count) 字节）。")
                }
                if targetLen > 0 {
                    try handle.write(contentsOf: inline.prefix(targetLen))
                }
            } else {
                var remaining = parsed.informationLength
                let zeroChunk = Data(count: 1024 * 1024)
                for ext in parsed.extents {
                    if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                    guard remaining > 0 else { break }
                    let extBytes = min(remaining, UInt64(ext.byteLength))
                    if ext.isSparseZero {
                        var sparseRem = extBytes
                        while sparseRem > 0 {
                            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                            let step = Int(min(sparseRem, UInt64(zeroChunk.count)))
                            if step == zeroChunk.count {
                                try handle.write(contentsOf: zeroChunk)
                            } else {
                                try handle.write(contentsOf: Data(count: step))
                            }
                            sparseRem -= UInt64(step)
                            remaining -= UInt64(step)
                        }
                    } else {
                        try reader.streamResolvedExtent(
                            startBlock: ext.logicalBlockNumber,
                            byteLength: extBytes,
                            resolveBlock: { blk in try ctx.resolveLBA(partRef: ext.partitionRef, lbn: blk) },
                            cancelHandle: cancelHandle
                        ) { chunk in
                            try handle.write(contentsOf: chunk)
                            remaining -= UInt64(chunk.count)
                        }
                    }
                }
                guard remaining == 0 else {
                    throw BurnEngineError.commandFailed("UDF 文件数据不完整，缺少 \(remaining) 字节。")
                }
            }
            try handle.synchronize()
        }

        if let mtime = parsed.modifiedAt {
            try? fm.setAttributes([.modificationDate: mtime], ofItemAtPath: tempURL.path)
        }
        if fm.fileExists(atPath: destinationURL.path) {
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destinationURL)
        }
        committed = true
    }

    private static func extractAllInternal(
        reader: UDFSectorReader,
        ctx: ParsedVolumeContext,
        dirICB: UDFSpec.LongAd,
        to directoryURL: URL,
        cancelHandle: OperationCancelHandle?,
        depth: Int
    ) throws {
        guard depth < 64 else {
            throw BurnEngineError.commandFailed("UDF 目录深度超过安全上限（64 层）。")
        }
        let children = try readDirectoryChildren(reader: reader, ctx: ctx, dirICB: dirICB, parentPath: "")
        var seenCaseInsensitive: Set<String> = []
        for child in children {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            if child.isSymlink { continue }
            let key = UDFSpec.normalizeUDFName(child.name).folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            guard seenCaseInsensitive.insert(key).inserted else {
                throw BurnEngineError.commandFailed("目录中存在大小写冲突的文件名「\(child.name)」，已中止导出以避免覆盖。")
            }
            let dest = directoryURL.appendingPathComponent(child.name, isDirectory: child.isDirectory)
            if child.isDirectory {
                try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
                try extractAllInternal(reader: reader, ctx: ctx, dirICB: child.icb, to: dest, cancelHandle: cancelHandle, depth: depth + 1)
            } else {
                try extractFileICB(reader: reader, ctx: ctx, icb: child.icb, to: dest, cancelHandle: cancelHandle)
            }
        }
    }

    // MARK: - Internal Tree Snapshot (for Copy-on-Write Incremental Overlay Builder)

    fileprivate final class OverlayNode {
        var name: String
        var isDirectory: Bool
        var uniqueID: UInt64
        var modifiedAt: Date
        /// Existing ICB on disc (preserved untouched when `!dirty`).
        var existingICB: UDFSpec.LongAd?
        /// Virtual Block Number in Partition 1 if this node uses the Virtual Partition.
        var assignedVBN: UInt32?
        /// Existing data extents (for untouched files or metadata-only updates).
        var existingFileSize: UInt64 = 0
        var existingInlineData: Data?
        var existingExtents: [ParsedExtent] = []
        /// Original raw FE/EFE sector for zero-copy link-count CoW updates on hard-linked files.
        var existingRawFESector: Data?
        var existingFileLinkCount: UInt16 = 1
        var updatedFileLinkCount: UInt16?
        /// New content source (when file is newly added or overwritten).
        var newSourceURL: URL?
        var newInlinePayload: Data?
        /// Children (for directories).
        private(set) var children: [OverlayNode] = []
        // Keep emission order in the array, but normalize each name once.
        // Removals shift array indices. Rebuild lazily on the next lookup.
        private var childIndices: [String: Int]? = nil

        func childIndex(key: String) -> Int? {
            if childIndices == nil {
                var index = [String: Int](minimumCapacity: children.count)
                for (offset, child) in children.enumerated() {
                    let key = UDFSpec.comparisonKey(child.name)
                    if index[key] == nil { index[key] = offset }
                }
                childIndices = index
            }
            return childIndices?[key]
        }

        func child(key: String) -> OverlayNode? {
            childIndex(key: key).map { children[$0] }
        }

        func appendChild(_ child: OverlayNode) {
            if childIndices != nil {
                let key = UDFSpec.comparisonKey(child.name)
                if childIndices?[key] == nil { childIndices?[key] = children.count }
            }
            children.append(child)
        }

        @discardableResult
        func removeChild(at index: Int) -> OverlayNode {
            childIndices = nil
            return children.remove(at: index)
        }

        /// Whether this node's FE/EFE/data must be rewritten in the new session.
        var dirty: Bool = false

        init(name: String, isDirectory: Bool, uniqueID: UInt64, modifiedAt: Date) {
            self.name = name
            self.isDirectory = isDirectory
            self.uniqueID = uniqueID
            self.modifiedAt = modifiedAt
        }
    }

    fileprivate static func loadOverlayTree(
        reader: UDFSectorReader,
        ctx: ParsedVolumeContext
    ) throws -> (root: OverlayNode, maxUniqueID: UInt64) {
        var maxUID = max(16, ctx.info.nextUniqueID)
        var visited = Set<UDFSpec.LBAddr>()

        func walk(name: String, icb: UDFSpec.LongAd, isDir: Bool, depth: Int) throws -> OverlayNode {
            guard depth < 64, !isDir || visited.insert(icb.location).inserted else {
                throw BurnEngineError.commandFailed("UDF 目录深度超限或存在循环。")
            }
            let parsed = try readICB(reader: reader, ctx: ctx, icb: icb)
            if parsed.uniqueID >= maxUID {
                let (inc, ov) = parsed.uniqueID.addingReportingOverflow(1)
                maxUID = ov ? UInt64.max : inc
            }
            let node = OverlayNode(
                name: name,
                isDirectory: isDir,
                uniqueID: parsed.uniqueID,
                modifiedAt: parsed.modifiedAt ?? Date()
            )
            node.existingICB = icb
            node.existingFileLinkCount = parsed.fileLinkCount
            if icb.location.partitionReferenceNumber == ctx.info.virtualPartitionRef {
                node.assignedVBN = icb.location.logicalBlockNumber
            }
            if isDir {
                let kids = try readDirectoryChildren(reader: reader, ctx: ctx, dirICB: icb, parentPath: "")
                var names = Set<String>()
                for k in kids {
                    guard names.insert(UDFSpec.comparisonKey(k.name)).inserted else {
                        throw BurnEngineError.burnFailed("盘内存在无法区分的同名项目，已停止保存以保护原文件。")
                    }
                    let childNode = try walk(name: k.name, icb: k.icb, isDir: k.isDirectory, depth: depth + 1)
                    node.appendChild(childNode)
                }
            } else {
                node.existingFileSize = parsed.informationLength
                node.existingInlineData = parsed.inlineData
                node.existingExtents = parsed.extents
                node.existingRawFESector = parsed.rawSector
            }
            return node
        }

        let root = try walk(name: "", icb: ctx.info.rootDirectoryICB, isDir: true, depth: 0)
        return (root, maxUID)
    }

    fileprivate static func splitNormalizedPath(_ raw: String) -> [String] {
        raw.split(separator: "/")
            .map { UDFSpec.normalizeUDFName(String($0)) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    fileprivate static func sanitizeFilename(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        if trimmed == "." || trimmed == ".." || trimmed.contains("/") || trimmed.contains("\0") {
            return ""
        }
        return trimmed
    }
}

// MARK: - UDFLiveSessionBuilder (Windows 11 Live File System & Dual-RW UDF 2.01 Writer)

/// Sparse write plan for Overwrite UDF 2.01 formatting on large rewritable discs (e.g., 4.7 GB DVD+RW / 25 GB BD-RE)
/// without materializing gigabytes of zero sectors on disk or over USB.
public struct UDFOverwriteWritePlan: Sendable {
    public struct TailExtent: Sendable {
        public let lba: UInt32
        public let data: Data
    }

    public let headImageURL: URL
    public let headBlocks: UInt32
    public let tailExtents: [TailExtent]
    public let totalBlocks: UInt32
    public let volumeName: String
    public var includeSparablePartition: Bool { sparing != nil }
    package let sparing: UDFSparingMap?
    package let filePackets: Set<UInt32>
    let directoryRanges: [Range<UInt32>]

    /// Check the authored directory, including external FIDs, before releasing the drive.
    /// A successful cache flush does not prove that a previous directory was replaced.
    package func verifyDirectory(read: (UInt32, UInt16) throws -> Data) throws {
        let image = try FileHandle(forReadingFrom: headImageURL)
        defer { try? image.close() }
        for range in directoryRanges {
            try image.seek(toOffset: UInt64(range.lowerBound) * UInt64(UDFSpec.sectorSize))
            for start in stride(from: range.lowerBound, to: range.upperBound, by: 16) {
                let count = UInt16(min(16, range.upperBound - start))
                let bytes = Int(count) * UDFSpec.sectorSize
                guard let expected = try image.read(upToCount: bytes), expected.count == bytes,
                      try read(start, count) == expected else {
                    throw BurnEngineError.unconfirmedWrite(written: true, detail: "光盘目录与写入内容不符（扇区 \(start)）。")
                }
            }
        }
    }

    public let numberOfFiles: UInt32
    public let numberOfDirectories: UInt32
}

public enum UDFLiveSessionBuilder {

    /// Collapses redundant child delete paths when an ancestor directory is also deleted
    /// (e.g. `["A/B/file.txt", "A/B"]` -> `["A/B"]`), using NFC + POSIX case-insensitive matching.
    public static func collapseRedundantDeletePaths(_ paths: [String]) -> [String] {
        func keyComponents(_ comps: [String]) -> [String] {
            comps.map { UDFSpec.normalizeUDFName($0).folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX")) }
        }
        let parsed: [(index: Int, comps: [String], keys: [String])] = paths.enumerated().compactMap { idx, raw in
            let comps = UDFSessionReader.splitNormalizedPath(raw)
            guard !comps.isEmpty else { return nil }
            return (idx, comps, keyComponents(comps))
        }
        let sortedByDepth = parsed.sorted { a, b in
            if a.comps.count != b.comps.count { return a.comps.count < b.comps.count }
            return a.index < b.index
        }
        var kept: [(index: Int, comps: [String], keys: [String])] = []
        for item in sortedByDepth {
            let coveredByAncestor = kept.contains { ancestor in
                ancestor.keys.count <= item.keys.count && zip(ancestor.keys, item.keys).allSatisfy(==)
            }
            if !coveredByAncestor {
                kept.append(item)
            }
        }
        return kept.sorted { $0.index < $1.index }.map { $0.comps.joined(separator: "/") }
    }

    /// Converts DiscDeck `StagedItem` entries (including nested directories) into `UDFLiveMutation` operations,
    /// honoring `ignoreMacOSMetadata` to drop `.DS_Store`, `._*`, `__MACOSX`, etc.
    public static func mutations(
        fromStagedItems items: [StagedItem],
        ignoreMacOSMetadata: Bool = true,
        cancelHandle: OperationCancelHandle? = nil
    ) throws -> [UDFLiveMutation] {
        var result: [UDFLiveMutation] = []
        let fm = FileManager.default

        func isSymbolicLinkURL(_ url: URL) -> Bool {
            var st = stat()
            return url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return false }
                return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
            }
        }

        func check(_ depth: Int) throws {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            guard depth < 64 else { throw BurnEngineError.burnFailed("文件夹层级太深，无法写入光盘。") }
        }
        func walkDirectory(sourceDir: URL, relativePrefix: String, depth: Int) throws {
            try check(depth)
            result.append(.createDirectory(relativePath: relativePrefix))
            let children = try fm.contentsOfDirectory(
                at: sourceDir,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []
            ).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

            for child in children {
                try check(depth + 1)
                let name = child.lastPathComponent
                if ignoreMacOSMetadata && StagingPlanner.isMacOSMetadataJunk(name) { continue }
                if isSymbolicLinkURL(child) { continue }
                let rv = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if rv.isSymbolicLink == true { continue }
                let relPath = relativePrefix.isEmpty ? name : "\(relativePrefix)/\(name)"
                if rv.isDirectory == true {
                    try walkDirectory(sourceDir: child, relativePrefix: relPath, depth: depth + 1)
                } else {
                    result.append(.addOrReplaceFile(relativePath: relPath, sourceURL: child))
                }
            }
        }

        func walkStaged(_ item: StagedItem, prefix: String, depth: Int) throws {
            try check(depth)
            guard StagingPlanner.isValidStagedName(item.name) else { throw BurnEngineError.invalidStagedName(item.name) }
            if ignoreMacOSMetadata && StagingPlanner.isMacOSMetadataJunk(item.name) { return }
            let relPath = prefix.isEmpty ? item.name : "\(prefix)/\(item.name)"
            if let sourceURL = item.sourceURL {
                if isSymbolicLinkURL(sourceURL) { return }
                var directory: ObjCBool = false
                guard fm.fileExists(atPath: sourceURL.path, isDirectory: &directory),
                      directory.boolValue == item.isDirectory else {
                    throw BurnEngineError.sourceUnavailable(sourceURL.path)
                }
                if item.isDirectory {
                    try walkDirectory(sourceDir: sourceURL, relativePrefix: relPath, depth: depth)
                } else {
                    result.append(.addOrReplaceFile(relativePath: relPath, sourceURL: sourceURL))
                }
            } else if item.isDirectory {
                result.append(.createDirectory(relativePath: relPath))
                for child in item.children {
                    try walkStaged(child, prefix: relPath, depth: depth + 1)
                }
            } else {
                throw BurnEngineError.sourceUnavailable(item.name)
            }
        }

        for item in items {
            try walkStaged(item, prefix: "", depth: 1)
        }
        return result
    }

    /// Builds an initial Session 1 **UDF 2.01 + VAT** image for blank WORM media (`DVD+R` / `DVD-R` / `CD-R`),
    /// compatible with Windows Live File System and macOS `fsck_udf` / `udf.kext`.
    /// - Parameters:
    ///   - volumeName: Disc volume label (supports full Unicode / Chinese / Emoji via OSTA CS0).
    ///   - mediaCapacityBlocks: Total disc capacity in 2048-byte sectors (e.g. `2_295_104` for DVD+R, or smaller for test images).
    ///   - mutations: Initial files / directories to populate in Session 1.
    ///   - eccAlignmentBlocks: ECC block alignment (16 for DVD, 32 for BD). Final track length is an exact multiple of this, with VAT ICB at the very last sector `LRA`.
    ///   - outputURL: Destination file path for the generated Session 1 image.
    public static func buildInitialVATSession(
        volumeName: String,
        mediaCapacityBlocks: UInt32,
        mutations: [UDFLiveMutation] = [],
        eccAlignmentBlocks: UInt64 = UDFSpec.dvdECCBlockSectors,
        timestamp: Date = Date(),
        serialNumber: UInt16 = 1,
        minimumClosedBlocks: UInt64 = 320,
        outputURL: URL,
        cancelHandle: OperationCancelHandle? = nil
    ) throws -> UDFBuildResult {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        let partitionStart: UInt32 = 272
        guard mediaCapacityBlocks > partitionStart + 64 else {
            throw BurnEngineError.burnFailed("介质容量过小，无法初始化 UDF 2.01 + VAT 文件系统。")
        }
        let partitionLength = mediaCapacityBlocks - partitionStart

        // 1. Build in-memory directory tree starting from empty root (vbn = 1, uniqueID = 0)
        let root = UDFSessionReader.OverlayNode(name: "", isDirectory: true, uniqueID: 0, modifiedAt: timestamp)
        root.assignedVBN = 1
        root.dirty = true
        var nextUniqueID: UInt64 = 16
        let normalizedInitName = UDFSpec.normalizeUDFName(volumeName)
        var resolvedName = normalizedInitName.isEmpty ? "DISCDECK_UDF" : normalizedInitName
        var vatEntries: [UInt32] = [0, UDFSpec.unallocatedVATEntry] // vat[0] = FSD (pbn 0), vat[1] = Root Dir

        try applyMutations(
            mutations,
            to: root,
            volumeName: &resolvedName,
            nextUniqueID: &nextUniqueID,
            vatEntries: &vatEntries,
            timestamp: timestamp, cancelHandle: cancelHandle
        )

        // 2. Prepare output file and write Volume Space (Sectors 0..271)
        let writer = try SectorFileWriter(url: outputURL, maximumSectors: UInt64(mediaCapacityBlocks), cancelHandle: cancelHandle)
        defer { writer.close() }

        // Sectors 0..15: zeroes
        try writer.writeZeroSectors(count: 16)
        // Sectors 16..18: VRS (BEA01, NSR03, TEA01)
        try writer.writeSector(UDFSpec.buildVRSSector(identifier: "BEA01"))
        try writer.writeSector(UDFSpec.buildVRSSector(identifier: "NSR03"))
        try writer.writeSector(UDFSpec.buildVRSSector(identifier: "TEA01"))
        // Sector 19: zero
        try writer.writeZeroSectors(count: 1)

        // Recount files/dirs for LVID & VAT Header
        let counts = countLiveFilesAndDirs(root)
        let (numFiles, numDirs) = (counts.files, counts.dirs)

        // Sectors 20..23: Logical Volume Integrity Sequence (LVID Open + TD)
        // Per OSTA UDF 2.01 §2.2.6.4 (matching macOS `newfs_udf -r 2.01 -m var-packet -t wo` and Windows UDF),
        // an open VAT volume uses IntegrityType = 0 (Open) with NumberOfPartitions == 2.
        let lvid = try UDFSpec.buildLVID(
            location: 20,
            timestamp: timestamp,
            integrityType: 0,
            nextUniqueID: nextUniqueID,
            freeSpaceTable: [UDFSpec.unallocatedVATEntry, UDFSpec.unallocatedVATEntry],
            sizeTable: [partitionLength, UDFSpec.unallocatedVATEntry],
            numberOfFiles: numFiles,
            numberOfDirectories: numDirs,
            udfRevision: UDFSpec.revision201,
            serialNumber: serialNumber
        )
        try writer.writeSector(lvid)
        try writer.writeSector(UDFSpec.buildTD(location: 21, serialNumber: serialNumber))
        try writer.writeZeroSectors(count: 2)
        // Sectors 24..31: zero
        try writer.writeZeroSectors(count: 8)

        let volSetID = String(format: "%08XDiscDeckUDF", UInt32(truncatingIfNeeded: Int(timestamp.timeIntervalSince1970)))
        let fsdLongAd = UDFSpec.LongAd(byteLength: UInt32(UDFSpec.sectorSize), location: UDFSpec.LBAddr(logicalBlockNumber: 0, partitionReferenceNumber: 1))
        let integrityExt = UDFSpec.ExtentAd(length: UInt32(4 * UDFSpec.sectorSize), location: 20)

        func writeVDS(at baseLBA: UInt32) throws {
            try writer.writeSector(UDFSpec.buildPVD(location: baseLBA + 0, vdsNumber: 1, volumeIdentifier: resolvedName, volumeSetIdentifier: volSetID, timestamp: timestamp, serialNumber: serialNumber))
            try writer.writeSector(UDFSpec.buildIUVD(location: baseLBA + 1, vdsNumber: 2, logicalVolumeIdentifier: resolvedName, udfRevision: UDFSpec.revision201, serialNumber: serialNumber))
            try writer.writeSector(UDFSpec.buildPD(location: baseLBA + 2, vdsNumber: 3, partitionNumber: 0, accessType: .writeOnce, partitionStart: partitionStart, partitionLength: partitionLength, serialNumber: serialNumber))
            try writer.writeSector(UDFSpec.buildLVD(location: baseLBA + 3, vdsNumber: 4, logicalVolumeIdentifier: resolvedName, fsdLocation: fsdLongAd, integrityExtent: integrityExt, includeVirtualPartitionMap: true, udfRevision: UDFSpec.revision201, serialNumber: serialNumber))
            try writer.writeSector(UDFSpec.buildUSD(location: baseLBA + 4, vdsNumber: 5, serialNumber: serialNumber))
            try writer.writeSector(UDFSpec.buildTD(location: baseLBA + 5, serialNumber: serialNumber))
            try writer.writeZeroSectors(count: 10)
        }

        // Sectors 32..47: Main VDS; Sectors 48..63: Reserve VDS
        try writeVDS(at: 32)
        try writeVDS(at: 48)
        // Sectors 64..255: zero
        try writer.writeZeroSectors(count: 192)
        // Sector 256: AVDP
        try writer.writeSector(UDFSpec.buildAVDP(
            location: 256,
            mainVDS: UDFSpec.ExtentAd(length: UInt32(16 * UDFSpec.sectorSize), location: 32),
            reserveVDS: UDFSpec.ExtentAd(length: UInt32(16 * UDFSpec.sectorSize), location: 48),
            serialNumber: serialNumber
        ))
        // Sectors 257..271: zero (15 sectors -> next sector is exact LBA 272 = partitionStart!)
        try writer.writeZeroSectors(count: 15)
        guard writer.sectorsWritten == UInt64(partitionStart) else { throw BurnEngineError.burnFailed("UDF 描述符位置异常，已停止生成镜像。") }

        // 3. Sector 272 (pbn = 0): File Set Descriptor (TagLocation = 0 in Virtual Partition 1, vat[0] = 0)
        let rootLongAd = UDFSpec.LongAd(byteLength: UInt32(UDFSpec.sectorSize), location: UDFSpec.LBAddr(logicalBlockNumber: 1, partitionReferenceNumber: 1), uniqueID: 0)
        let fsdSector = UDFSpec.buildFSD(
            tagLocation: 0,
            timestamp: timestamp,
            logicalVolumeIdentifier: resolvedName,
            rootDirectoryICB: rootLongAd,
            udfRevision: UDFSpec.revision201,
            serialNumber: serialNumber
        )
        try writer.writeSector(fsdSector)
        vatEntries[0] = 0

        // 4. Write dirty nodes (all files & directories) + VAT 2.00 + ECC-aligned trailing VAT ICB
        let vatResult = try emitDirtySubtreeAndVAT(
            writer: writer,
            sessionStartLBA: 0,
            partitionStart: partitionStart,
            virtualPartRef: 1,
            physicalPartRef: 0,
            root: root,
            vatEntries: &vatEntries,
            previousVATICBPBN: UDFSpec.unallocatedVATEntry,
            volumeName: resolvedName,
            numberOfFiles: numFiles,
            numberOfDirectories: numDirs,
            nextUniqueID: nextUniqueID,
            eccAlignmentBlocks: eccAlignmentBlocks,
            minimumTotalBlocks: min(464, max(320, minimumClosedBlocks)),
            serialNumber: serialNumber,
            timestamp: timestamp
        )

        let totalWrittenSectors = writer.sectorsWritten
        guard totalWrittenSectors <= UInt64(mediaCapacityBlocks),
              vatResult.vatICBLBA < UInt64(mediaCapacityBlocks) else {
            throw BurnEngineError.burnFailed("初始 UDF VAT 镜像（\(totalWrittenSectors) 扇区）超出指定介质容量上限（\(mediaCapacityBlocks) 扇区）。")
        }
        try writer.commit()

        return UDFBuildResult(
            outputURL: outputURL,
            startLBA: 0,
            totalBlocks: totalWrittenSectors,
            lastRecordedLBA: vatResult.vatICBLBA,
            vatICBLBA: vatResult.vatICBLBA,
            emittedPayloadSHA256: vatResult.payloadSHA256,
            previousVATICBLBA: nil,
            volumeName: resolvedName,
            numberOfFiles: numFiles,
            numberOfDirectories: numDirs,
            includedSessionHeader: true
        )
    }

    /// Builds a Copy-on-Write **Incremental UDF 2.01 + VAT** update image for an existing Windows Live File System
    /// or DiscDeck VAT disc starting at `nextWritableLBA`.
    /// - Parameters:
    ///   - previousDiscURL: Existing raw optical device (`/dev/rdiskN`) or `.img` file.
    ///   - previousSessionStartLBA: Start LBA of the previous closed session.
    ///   - previousLastRecordedLBA: Last recorded LBA of the previous session (where the previous VAT ICB resides).
    ///   - nextWritableLBA: Exact NWA where the new session/packet will be burned.
    ///   - mutations: U-disk-style operations (`addOrReplaceFile`, `createDirectory`, `delete`, `rename`, `setVolumeLabel`).
    ///   - includeSessionHeader: `true` for a new Session (writes Windows 11's 257-sector VRS + updated AVDP at `nextWritableLBA + 256`!);
    ///     `false` for an in-session 32 KB incremental packet inside an already-open track.
    ///   - eccAlignmentBlocks: Alignment granularity (16 sectors = 32 KiB for DVD, 32 sectors = 64 KiB for BD).
    private static func ensureDistinctInputOutputFiles(input: URL, output: URL) throws {
        let normIn = input.resolvingSymlinksInPath().standardizedFileURL
        let normOut = output.resolvingSymlinksInPath().standardizedFileURL
        if normIn == normOut {
            throw BurnEngineError.burnFailed("UDF 增量构建的输入与输出不能指向同一路径：\(output.path)")
        }
        var inSt = stat()
        var outSt = stat()
        let inOK = normIn.withUnsafeFileSystemRepresentation { $0.map { stat($0, &inSt) == 0 } ?? false }
        let outOK = normOut.withUnsafeFileSystemRepresentation { $0.map { stat($0, &outSt) == 0 } ?? false }
        if inOK && outOK && inSt.st_dev == outSt.st_dev && inSt.st_ino == outSt.st_ino {
            throw BurnEngineError.burnFailed("UDF 增量构建的输入与输出指向同一文件（inode 相同），已中止以防覆盖源镜像。")
        }
    }

    /// Opens an offline regular image file ONCE (`fstat` `S_ISREG` verified on the opened fd), computes the exact
    /// single-point VAT ICB + payload SHA-256 hashes at `pinnedVATLBA`, and builds the incremental session on the
    /// exact same file descriptor (eliminating path TOCTOU).
    public static func buildIncrementalVATSessionFromOfflinePinnedVAT(
        previousDiscURL: URL,
        previousSessionStartLBA: UInt64,
        previousLastRecordedLBA: UInt64?,
        nextWritableLBA: UInt64,
        mutations: [UDFLiveMutation],
        includeSessionHeader: Bool = true,
        eccAlignmentBlocks: UInt64 = UDFSpec.dvdECCBlockSectors,
        timestamp: Date = Date(),
        pinnedVATLBA: UInt64,
        allowSession1Anchor: Bool = true,
        outputURL: URL,
        cancelHandle: OperationCancelHandle? = nil
    ) throws -> UDFBuildResult {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        try ensureDistinctInputOutputFiles(input: previousDiscURL, output: outputURL)
        let backend = try RawSectorReaderBackend(url: previousDiscURL)
        let pinned = try UDFSessionReader.pinOfflineImageVAT(
            backend: backend,
            sessionStartLBA: previousSessionStartLBA,
            lastRecordedLBA: previousLastRecordedLBA,
            pinnedVATLBA: pinnedVATLBA,
            allowSession1Anchor: allowSession1Anchor
        )
        return try buildIncrementalVATSession(
            previousBackend: backend,
            previousSessionStartLBA: previousSessionStartLBA,
            previousLastRecordedLBA: previousLastRecordedLBA,
            nextWritableLBA: nextWritableLBA,
            mutations: mutations,
            includeSessionHeader: includeSessionHeader,
            eccAlignmentBlocks: eccAlignmentBlocks,
            timestamp: timestamp,
            pinnedVATLBA: pinned.vatICBLBA,
            expectedVATICBSectorSHA256: pinned.vatICBSectorSHA256,
            expectedVATPayloadSHA256: pinned.vatPayloadSHA256,
            allowRecoveryFromOlderSnapshot: true,
            allowSession1Anchor: allowSession1Anchor,
            outputURL: outputURL, cancelHandle: cancelHandle
        )
    }

    public static func buildIncrementalVATSession(
        previousDiscURL: URL,
        previousSessionStartLBA: UInt64,
        previousLastRecordedLBA: UInt64?,
        nextWritableLBA: UInt64,
        mutations: [UDFLiveMutation],
        includeSessionHeader: Bool = true,
        eccAlignmentBlocks: UInt64 = UDFSpec.dvdECCBlockSectors,
        timestamp: Date = Date(),
        pinnedVATLBA: UInt64? = nil,
        expectedVATICBSectorSHA256: String? = nil,
        expectedVATPayloadSHA256: String? = nil,
        allowRecoveryFromOlderSnapshot: Bool = false,
        allowSession1Anchor: Bool = true,
        outputURL: URL,
        cancelHandle: OperationCancelHandle? = nil
    ) throws -> UDFBuildResult {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        try ensureDistinctInputOutputFiles(input: previousDiscURL, output: outputURL)
        let backend = try RawSectorReaderBackend(url: previousDiscURL)
        return try buildIncrementalVATSession(
            previousBackend: backend,
            previousSessionStartLBA: previousSessionStartLBA,
            previousLastRecordedLBA: previousLastRecordedLBA,
            nextWritableLBA: nextWritableLBA,
            mutations: mutations,
            includeSessionHeader: includeSessionHeader,
            eccAlignmentBlocks: eccAlignmentBlocks,
            timestamp: timestamp,
            pinnedVATLBA: pinnedVATLBA,
            expectedVATICBSectorSHA256: expectedVATICBSectorSHA256,
            expectedVATPayloadSHA256: expectedVATPayloadSHA256,
            allowRecoveryFromOlderSnapshot: allowRecoveryFromOlderSnapshot,
            allowSession1Anchor: allowSession1Anchor,
            outputURL: outputURL, cancelHandle: cancelHandle
        )
    }

    package static func buildIncrementalVATSession(
        previousBackend: any UDFBlockReadable,
        conflictPolicy: UDFConflictPolicy? = nil,
        minimumClosedBlocks: UInt64 = 320,
        previousSessionStartLBA: UInt64,
        previousLastRecordedLBA: UInt64?,
        nextWritableLBA: UInt64,
        mutations: [UDFLiveMutation],
        includeSessionHeader: Bool = true,
        eccAlignmentBlocks: UInt64 = UDFSpec.dvdECCBlockSectors,
        timestamp: Date = Date(),
        pinnedVATLBA: UInt64? = nil,
        expectedVATICBSectorSHA256: String? = nil,
        expectedVATPayloadSHA256: String? = nil,
        allowRecoveryFromOlderSnapshot: Bool = false,
        allowSession1Anchor: Bool = true,
        outputURL: URL,
        cancelHandle: OperationCancelHandle? = nil
    ) throws -> UDFBuildResult {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        let reader = UDFSectorReader(backend: previousBackend)
        let ctx = try UDFSessionReader.loadVolumeContext(
            reader: reader,
            sessionStartLBA: previousSessionStartLBA,
            lastRecordedLBA: previousLastRecordedLBA,
            strictLatestVAT: !(allowRecoveryFromOlderSnapshot && pinnedVATLBA != nil),
            pinnedVATLBA: pinnedVATLBA,
            expectedVATICBSectorSHA256: expectedVATICBSectorSHA256,
            expectedVATPayloadSHA256: expectedVATPayloadSHA256,
            allowSession1Anchor: allowSession1Anchor
        )
        guard ctx.info.hasVirtualPartition,
              let virtualPartRef = ctx.info.virtualPartitionRef,
              let prevVATPBN = ctx.info.vatICBPBN else {
            throw BurnEngineError.burnFailed("现有光盘不包含 UDF Virtual Allocation Table (VAT)，无法执行增量 VAT 更新。")
        }
        guard ctx.info.udfRevision == 0x0201, ctx.info.vatIsUDF200, ctx.info.vdsTagSerialConsistent else {
            throw BurnEngineError.burnFailed("增量写入需要 UDF 2.01、VAT 2.00 和一致的描述符序列号。")
        }
        guard nextWritableLBA >= UInt64(ctx.info.partitionStartLBA) else {
            throw BurnEngineError.burnFailed("新写入起点 LBA (\(nextWritableLBA)) 小于分区起点 (\(ctx.info.partitionStartLBA))。")
        }
        guard let previousVATLBA = ctx.info.vatICBLBA,
              nextWritableLBA > (previousLastRecordedLBA ?? previousVATLBA) else {
            throw BurnEngineError.multiSessionOffsetsUnavailable
        }
        guard nextWritableLBA < UInt64(ctx.info.partitionStartLBA) + UInt64(ctx.info.partitionLengthBlocks) else {
            throw BurnEngineError.burnFailed("新写入起点超出 UDF 物理分区范围。")
        }

        // 1. Load existing overlay tree & VAT entries
        let loaded = try UDFSessionReader.loadOverlayTree(reader: reader, ctx: ctx)
        let root = loaded.root
        var nextUniqueID = max(ctx.info.nextUniqueID, loaded.maxUniqueID)
        var vatEntries = ctx.vatEntries
        var resolvedName = ctx.info.volumeName

        // 2. Apply U-disk mutations (marks ONLY affected files & parent dirs dirty; untouched files keep old extents!)
        try applyMutations(
            mutations,
            to: root,
            volumeName: &resolvedName,
            conflictPolicy: conflictPolicy,
            nextUniqueID: &nextUniqueID,
            vatEntries: &vatEntries,
            timestamp: timestamp, cancelHandle: cancelHandle
        )

        let counts = countLiveFilesAndDirs(root)
        let serialNumber = ctx.info.tagSerialNumber

        // 3. Write incremental track image starting at `nextWritableLBA`
        let writer = try SectorFileWriter(url: outputURL, maximumSectors: UInt64(ctx.info.partitionStartLBA) + UInt64(ctx.info.partitionLengthBlocks) - nextWritableLBA, cancelHandle: cancelHandle)
        defer { writer.close() }

        if includeSessionHeader {
            // OSTA UDF 2.01 multi-session compatibility 257-sector session header
            // (required by Windows Live File System and multi-session UDF readers):
            //   +0..15: zeroes
            //   +16..18: VRS (BEA01, NSR03, TEA01)
            //   +19..255: zeroes
            //   +256: AVDP with TagLocation = nextWritableLBA + 256, pointing to original Main/Reserve VDS!
            try writer.writeZeroSectors(count: 16)
            try writer.writeSector(UDFSpec.buildVRSSector(identifier: "BEA01"))
            try writer.writeSector(UDFSpec.buildVRSSector(identifier: "NSR03"))
            try writer.writeSector(UDFSpec.buildVRSSector(identifier: "TEA01"))
            try writer.writeZeroSectors(count: 237)
            guard let avdpLoc = UInt32(exactly: nextWritableLBA + 256) else {
                throw BurnEngineError.multiSessionOffsetsUnavailable
            }
            try writer.writeSector(UDFSpec.buildAVDP(
                location: avdpLoc,
                mainVDS: ctx.info.mainVDS,
                reserveVDS: ctx.info.reserveVDS,
                serialNumber: serialNumber
            ))
            guard writer.sectorsWritten == 257 else { throw BurnEngineError.burnFailed("UDF 描述符位置异常，已停止生成镜像。") }
        }

        // 4. Emit ONLY dirty nodes + updated VAT 2.00 + ECC-aligned VAT ICB at exact final sector LRA
        let vatResult = try emitDirtySubtreeAndVAT(
            writer: writer,
            sessionStartLBA: nextWritableLBA,
            partitionStart: ctx.info.partitionStartLBA,
            virtualPartRef: virtualPartRef,
            physicalPartRef: ctx.info.physicalPartitionRef,
            root: root,
            vatEntries: &vatEntries,
            previousVATICBPBN: prevVATPBN,
            volumeName: resolvedName,
            numberOfFiles: counts.files,
            numberOfDirectories: counts.dirs,
            nextUniqueID: nextUniqueID,
            eccAlignmentBlocks: eccAlignmentBlocks,
            minimumTotalBlocks: includeSessionHeader ? minimumClosedBlocks : 0,
            serialNumber: serialNumber,
            timestamp: timestamp
        )

        guard UInt64(vatResult.vatICBLBA) < UInt64(ctx.info.partitionStartLBA) + UInt64(ctx.info.partitionLengthBlocks) else {
            throw BurnEngineError.burnFailed("增量区段超出 UDF 物理分区上限。")
        }

        let totalWrittenSectors = writer.sectorsWritten
        try writer.commit()

        return UDFBuildResult(
            outputURL: outputURL,
            startLBA: nextWritableLBA,
            totalBlocks: totalWrittenSectors,
            lastRecordedLBA: vatResult.vatICBLBA,
            vatICBLBA: vatResult.vatICBLBA,
            emittedPayloadSHA256: vatResult.payloadSHA256,
            previousVATICBLBA: ctx.info.vatICBLBA,
            previousVATICBSectorData: ctx.vatICBRawSector,
            previousVATICBSectorSHA256: ctx.info.vatICBSectorSHA256,
            previousVATPayloadSHA256: ctx.info.vatPayloadSHA256,
            previousVATPhysicalExtents: ctx.info.vatExtentPhysicalRuns,
            volumeName: resolvedName,
            numberOfFiles: counts.files,
            numberOfDirectories: counts.dirs,
            includedSessionHeader: includeSessionHeader
        )
    }

    /// Shared by full images and direct writes. A system may replace the entire packet
    /// containing the LVID on unmount, so it must never contain the VRS or either VDS.
    private static func writeOverwriteHeader(
        _ writer: SectorFileWriter, name: String, timestamp: Date, serial: UInt16,
        partitionStart: UInt32, partitionLength: UInt32, bitmapBytes: Int, fsdPBN: UInt32,
        sparing: (packetLength: UInt16, tableSizeBytes: UInt32, tableLocations: [UInt32])?,
        cdFixedPacket: Bool, freeBlocks: UInt32, nextUniqueID: UInt64, counts: (files: UInt32, dirs: UInt32)
    ) throws -> (main: UDFSpec.ExtentAd, reserve: UDFSpec.ExtentAd, integrity: UDFSpec.ExtentAd) {
        let packet = cdFixedPacket ? UDFSpec.cdPacketBlocks : UInt32(UDFSpec.dvdECCBlockSectors)
        let vdsLength = UInt32(16 * UDFSpec.sectorSize)
        let main = UDFSpec.ExtentAd(length: vdsLength, location: 32)
        let reserve = UDFSpec.ExtentAd(length: vdsLength, location: main.location + packet)
        let integrity = UDFSpec.ExtentAd(length: packet * UInt32(UDFSpec.sectorSize), location: reserve.location + packet)
        let volumeSet = String(format: "%08XDiscDeckRW", UInt32(truncatingIfNeeded: Int(timestamp.timeIntervalSince1970)))
        let fsd = UDFSpec.LongAd(byteLength: UInt32(UDFSpec.sectorSize),
                                 location: .init(logicalBlockNumber: fsdPBN, partitionReferenceNumber: 0))
        let bitmap = UDFSpec.ShortAd(byteLength: UInt32(24 + bitmapBytes), position: 0)

        try writer.writeZeroSectors(count: 16)
        for id in ["BEA01", "NSR03", "TEA01"] {
            try writer.writeSector(UDFSpec.buildVRSSector(identifier: id))
        }
        for base in [main.location, reserve.location] {
            try writer.writeZeroSectors(count: Int(base) - Int(writer.sectorsWritten))
            try writer.writeSector(UDFSpec.buildPVD(location: base, vdsNumber: 1, volumeIdentifier: name,
                volumeSetIdentifier: volumeSet, timestamp: timestamp, serialNumber: serial))
            try writer.writeSector(UDFSpec.buildIUVD(location: base + 1, vdsNumber: 2,
                logicalVolumeIdentifier: name, udfRevision: UDFSpec.revision201, serialNumber: serial))
            try writer.writeSector(UDFSpec.buildPD(location: base + 2, vdsNumber: 3, partitionNumber: 0,
                accessType: .overwritable, partitionStart: partitionStart, partitionLength: partitionLength,
                unallocatedSpaceBitmap: bitmap, serialNumber: serial))
            try writer.writeSector(UDFSpec.buildLVD(location: base + 3, vdsNumber: 4, logicalVolumeIdentifier: name,
                fsdLocation: fsd, integrityExtent: integrity, includeVirtualPartitionMap: false,
                sparableConfig: sparing, udfRevision: UDFSpec.revision201, serialNumber: serial))
            try writer.writeSector(UDFSpec.buildUSD(location: base + 4, vdsNumber: 5, serialNumber: serial))
            try writer.writeSector(UDFSpec.buildTD(location: base + 5, serialNumber: serial))
        }
        try writer.writeZeroSectors(count: Int(integrity.location) - Int(writer.sectorsWritten))
        try writer.writeSector(UDFSpec.buildLVID(location: integrity.location, timestamp: timestamp,
            integrityType: 1, nextUniqueID: nextUniqueID, freeSpaceTable: [freeBlocks], sizeTable: [partitionLength],
            numberOfFiles: counts.files, numberOfDirectories: counts.dirs,
            udfRevision: UDFSpec.revision201, serialNumber: serial))
        try writer.writeSector(UDFSpec.buildTD(location: integrity.location + 1, serialNumber: serial))
        try writer.writeZeroSectors(count: 256 - Int(writer.sectorsWritten))
        try writer.writeSector(UDFSpec.buildAVDP(location: 256, mainVDS: main, reserveVDS: reserve, serialNumber: serial))
        try writer.writeZeroSectors(count: Int(packet) - 1)
        return (main, reserve, integrity)
    }

    /// Builds a complete **UDF 2.01 Overwrite (Plain or Sparable + Space Bitmap, NO Mirrored Metadata Partition)** image
    /// for random-writable optical media (`DVD+RW` / `DVD-RAM` / `BD-RE` / Restricted Overwrite `DVD-RW`) or block devices.
    /// For CD-RW use buildOverwriteUDFPlan with cdFixedPacket enabled instead.
    public static func buildOverwriteUDFImage(
        volumeName: String,
        totalBlocks: UInt32,
        mutations: [UDFLiveMutation] = [],
        includeSparablePartition: Bool = false,
        eccAlignmentBlocks: UInt64 = UDFSpec.dvdECCBlockSectors,
        timestamp: Date = Date(),
        outputURL: URL,
        cancelHandle: OperationCancelHandle? = nil
    ) throws -> UDFBuildResult {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        let ecc = UInt32(max(1, min(eccAlignmentBlocks, 64)))
        let packetLen: UInt16 = 16 // 32 KiB DVD ECC packet
        let sparePacketCount: UInt32 = includeSparablePartition ? 8 : 0 // 128 blocks spare area
        let spareTable1LBA: UInt32 = 272
        let spareTableBytes = UInt32(56 + Int(sparePacketCount) * 8)
        let spareTableSectors = (spareTableBytes + UInt32(UDFSpec.sectorSize) - 1) / UInt32(UDFSpec.sectorSize)
        let spareTableAligned = ((spareTableSectors + ecc - 1) / ecc) * ecc
        let spareAreaStartLBA: UInt32 = spareTable1LBA + spareTableAligned // 288 for 16-sector DVD ECC
        let partitionStart: UInt32 = includeSparablePartition ? (spareAreaStartLBA + sparePacketCount * UInt32(packetLen)) : 272
        let minRequiredBlocks = partitionStart + 512 + ecc * 4
        guard totalBlocks >= minRequiredBlocks else {
            throw BurnEngineError.burnFailed("UDF 可擦写镜像容量过小（至少需要 \(minRequiredBlocks) 扇区）。")
        }
        // Reserve ECC-aligned trailing area for Sparing Table 2 (if sparable) + Reserve AVDP (N - 256) + Last AVDP (N)
        let lastLBA = totalBlocks - 1
        let avdpMinus256 = lastLBA - 256
        let avdpMinus256BlockStart = (avdpMinus256 / ecc) * ecc
        let spareTable2LBA = ((avdpMinus256BlockStart - spareTableAligned) / ecc) * ecc
        let partitionEndLBA = includeSparablePartition ? spareTable2LBA : avdpMinus256BlockStart
        guard partitionEndLBA > partitionStart + 64 else {
            throw BurnEngineError.burnFailed("UDF 可擦写分区可用空间不足。")
        }
        let rawPartLen = partitionEndLBA - partitionStart
        let partitionLength = includeSparablePartition ? ((rawPartLen / UInt32(packetLen)) * UInt32(packetLen)) : rawPartLen
        let serialNumber: UInt16 = 1

        let sparePacketLBAs: [UInt32] = (0..<sparePacketCount).map { spareAreaStartLBA + $0 * UInt32(packetLen) }
        let sparableTuple: (packetLength: UInt16, tableSizeBytes: UInt32, tableLocations: [UInt32])? = includeSparablePartition
            ? (packetLength: packetLen, tableSizeBytes: spareTableBytes, tableLocations: [spareTable1LBA, spareTable2LBA])
            : nil

        let root = UDFSessionReader.OverlayNode(name: "", isDirectory: true, uniqueID: 0, modifiedAt: timestamp)
        root.dirty = true
        var nextUniqueID: UInt64 = 16
        let normalizedRWName = UDFSpec.normalizeUDFName(volumeName)
        var resolvedName = normalizedRWName.isEmpty ? "DISCDECK_RW" : normalizedRWName
        var dummyVAT: [UInt32] = []
        try applyMutations(mutations, to: root, volumeName: &resolvedName, nextUniqueID: &nextUniqueID, vatEntries: &dummyVAT, timestamp: timestamp, cancelHandle: cancelHandle)
        let counts = countLiveFilesAndDirs(root)

        // Pre-compute Space Bitmap size in blocks (placed at pbn 0 inside Partition 0)
        let bitmapBytes = Int((UInt64(partitionLength) + 7) / 8)
        let bitmapBlocks = UInt32((24 + bitmapBytes + UDFSpec.sectorSize - 1) / UDFSpec.sectorSize)
        let fsdPBN = bitmapBlocks
        let firstAllocPBN = fsdPBN + 1

        // Pre-write Partition 0 payload (starting at firstAllocPBN) into a temporary file
        let payloadTempURL = outputURL.deletingLastPathComponent().appendingPathComponent(".udf-ow-payload-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: payloadTempURL) }
        let payloadWriter = try SectorFileWriter(url: payloadTempURL, maximumSectors: UInt64(partitionLength), cancelHandle: cancelHandle)

        func nextPayloadPBN() throws -> UInt32 {
            let sum = UInt64(firstAllocPBN) + payloadWriter.sectorsWritten
            guard sum <= UInt64(partitionLength) else {
                throw BurnEngineError.burnFailed("待写入文件超过可擦写 UDF 分区容量。")
            }
            return UInt32(sum)
        }

        func writeOverwriteNode(_ node: UDFSessionReader.OverlayNode, parentPBN: UInt32?) throws -> UInt32 {
            if node.isDirectory {
                let myPBN = try nextPayloadPBN()
                try payloadWriter.writeZeroSectors(count: 1) // placeholder for directory EFE
                var childICBs: [(node: UDFSessionReader.OverlayNode, pbn: UInt32)] = []
                var subDirCount: UInt16 = 0
                for child in node.children {
                    if child.isDirectory {
                        guard subDirCount < UInt16.max - 1 else { throw BurnEngineError.burnFailed("单个目录的子文件夹数量超出 UDF 上限。") }
                        subDirCount += 1
                    }
                    let childPBN = try writeOverwriteNode(child, parentPBN: myPBN)
                    childICBs.append((child, childPBN))
                }

                let myParentPBN = parentPBN ?? myPBN
                var fidEntries: [(char: UInt8, icb: UDFSpec.LongAd, name: String?)] = [
                    (0x0A, UDFSpec.LongAd(byteLength: UInt32(UDFSpec.sectorSize), location: UDFSpec.LBAddr(logicalBlockNumber: myParentPBN, partitionReferenceNumber: 0), uniqueID: 0), nil)
                ]
                for (child, childPBN) in childICBs {
                    fidEntries.append((
                        child.isDirectory ? 0x02 : 0x00,
                        UDFSpec.LongAd(byteLength: UInt32(UDFSpec.sectorSize), location: UDFSpec.LBAddr(logicalBlockNumber: childPBN, partitionReferenceNumber: 0), uniqueID: UInt32(truncatingIfNeeded: child.uniqueID)),
                        child.name
                    ))
                }
                let estStreamLen = fidEntries.reduce(0) { sum, e in
                    let nLen = e.name.map { UDFSpec.encodeCS0($0, maxBytes: 255).count } ?? 0
                    return sum + ((38 + nLen + 3) & ~3)
                }

                let maxInlineAD = UDFSpec.maxInlineAllocationDescriptorBytes(extended: true)
                let dirEFE: Data
                if estStreamLen <= maxInlineAD {
                    let stream = try encodeFIDStream(entries: fidEntries, baseTagLocation: myPBN, serialNumber: serialNumber)
                    dirEFE = try UDFSpec.buildFileEntry(
                        extended: true,
                        tagLocation: myPBN,
                        fileType: .directory,
                        adType: .inlineData,
                        fileLinkCount: 1 + subDirCount,
                        informationLength: UInt64(stream.count),
                        logicalBlocksRecorded: 0,
                        timestamp: node.modifiedAt,
                        uniqueID: node.uniqueID,
                        permissions: 0x7FFF, // rwxrwxrwx + chattr + delete (cross-platform RW)
                        allocationDescriptors: stream,
                        serialNumber: serialNumber
                    )
                } else {
                    let extPBN = try nextPayloadPBN()
                    let stream = try encodeFIDStream(entries: fidEntries, baseTagLocation: extPBN, serialNumber: serialNumber)
                    let paddedSectors = (stream.count + UDFSpec.sectorSize - 1) / UDFSpec.sectorSize
                    var padded = stream
                    if padded.count < paddedSectors * UDFSpec.sectorSize {
                        padded.append(Data(count: paddedSectors * UDFSpec.sectorSize - padded.count))
                    }
                    try payloadWriter.writeRaw(padded)
                    let ads = try UDFSpec.encodeShortADs(startingPBN: extPBN, byteLength: UInt64(stream.count))
                    guard ads.count <= maxInlineAD else {
                        throw BurnEngineError.burnFailed("目录「\(node.name)」项数过多，单扇区分配描述符超出上限。")
                    }
                    dirEFE = try UDFSpec.buildFileEntry(
                        extended: true,
                        tagLocation: myPBN,
                        fileType: .directory,
                        adType: .shortAD,
                        fileLinkCount: 1 + subDirCount,
                        informationLength: UInt64(stream.count),
                        logicalBlocksRecorded: UInt64(paddedSectors),
                        timestamp: node.modifiedAt,
                        uniqueID: node.uniqueID,
                        permissions: 0x7FFF, // rwxrwxrwx + chattr + delete (cross-platform RW)
                        allocationDescriptors: ads,
                        serialNumber: serialNumber
                    )
                }
                try payloadWriter.patchSector(atIndex: UInt64(myPBN - firstAllocPBN), data: dirEFE)
                return myPBN
            } else {
                // File: single-pass write data blocks (if any), then EFE
                let dataStartPBN = try nextPayloadPBN()
                let (fileBytes, dataBlocks) = try writeNodeFilePayload(node, to: payloadWriter)
                let myPBN = try nextPayloadPBN()
                let ads = try UDFSpec.encodeShortADs(startingPBN: dataStartPBN, byteLength: fileBytes)
                guard ads.count <= UDFSpec.maxInlineAllocationDescriptorBytes(extended: true) else {
                    throw BurnEngineError.burnFailed("文件「\(node.name)」体积过大，超出单扇区分配描述符上限（\(ads.count) 字节）。")
                }
                let efe = try UDFSpec.buildFileEntry(
                    extended: true,
                    tagLocation: myPBN,
                    fileType: .randomAccessByteFile,
                    adType: .shortAD,
                    fileLinkCount: 1,
                    informationLength: fileBytes,
                    logicalBlocksRecorded: dataBlocks,
                    timestamp: node.modifiedAt,
                    uniqueID: node.uniqueID,
                    permissions: 0x7BDE, // rw-rw-rw- + chattr + delete (cross-platform RW)
                    allocationDescriptors: ads,
                    serialNumber: serialNumber
                )
                try payloadWriter.writeSector(efe)
                return myPBN
            }
        }

        let rootPBN = try writeOverwriteNode(root, parentPBN: nil)
        let usedPartitionBlocksU64 = UInt64(firstAllocPBN) + payloadWriter.sectorsWritten
        try payloadWriter.commit()

        guard usedPartitionBlocksU64 <= UInt64(partitionLength) else {
            throw BurnEngineError.burnFailed("待写入文件超过可擦写 UDF 分区容量。")
        }
        let usedPartitionBlocks = UInt32(usedPartitionBlocksU64)
        let freeBlocks = partitionLength - usedPartitionBlocks

        // Assemble final Overwrite UDF 2.01 image
        let writer = try SectorFileWriter(url: outputURL, maximumSectors: UInt64(totalBlocks), cancelHandle: cancelHandle)
        defer { writer.close() }

        let (mainVDSExt, resVDSExt, _) = try writeOverwriteHeader(
            writer, name: resolvedName, timestamp: timestamp, serial: serialNumber,
            partitionStart: partitionStart, partitionLength: partitionLength, bitmapBytes: bitmapBytes,
            fsdPBN: fsdPBN, sparing: sparableTuple, cdFixedPacket: false,
            freeBlocks: freeBlocks, nextUniqueID: nextUniqueID, counts: counts
        )

        if includeSparablePartition {
            guard writer.sectorsWritten == UInt64(spareTable1LBA) else { throw BurnEngineError.burnFailed("UDF 描述符位置异常，已停止生成镜像。") }
            try writer.writeRaw(UDFSpec.buildSparingTable(location: spareTable1LBA, sparingPacketLocations: sparePacketLBAs, serialNumber: serialNumber))
            if writer.sectorsWritten < UInt64(partitionStart) {
                try writer.writeZeroSectors(count: Int(UInt64(partitionStart) - writer.sectorsWritten))
            }
        }
        guard writer.sectorsWritten == UInt64(partitionStart) else { throw BurnEngineError.burnFailed("UDF 描述符位置异常，已停止生成镜像。") }

        // Partition 0: Space Bitmap (pbn 0..<bitmapBlocks), FSD (pbn = fsdPBN), then payload blocks
        let bitmapData = UDFSpec.buildSpaceBitmap(
            tagLocation: 0,
            totalPartitionBlocks: partitionLength,
            allocatedRanges: [0..<usedPartitionBlocks],
            serialNumber: serialNumber
        )
        try writer.writeRaw(bitmapData)
        let rootLongAd = UDFSpec.LongAd(byteLength: UInt32(UDFSpec.sectorSize), location: UDFSpec.LBAddr(logicalBlockNumber: rootPBN, partitionReferenceNumber: 0), uniqueID: 0)
        try writer.writeSector(UDFSpec.buildFSD(
            tagLocation: fsdPBN,
            timestamp: timestamp,
            logicalVolumeIdentifier: resolvedName,
            rootDirectoryICB: rootLongAd,
            udfRevision: UDFSpec.revision201,
            serialNumber: serialNumber
        ))
        try writer.appendFileContents(from: payloadTempURL)

        if includeSparablePartition {
            if writer.sectorsWritten < UInt64(spareTable2LBA) {
                try writer.writeZeroSectors(count: Int(UInt64(spareTable2LBA) - writer.sectorsWritten))
            }
            try writer.writeRaw(UDFSpec.buildSparingTable(location: spareTable2LBA, sparingPacketLocations: sparePacketLBAs, serialNumber: serialNumber))
        }

        // Fill remaining blocks + trailing AVDP at (totalBlocks - 257) and (totalBlocks - 1)
        if writer.sectorsWritten < UInt64(avdpMinus256) {
            try writer.writeZeroSectors(count: Int(UInt64(avdpMinus256) - writer.sectorsWritten))
        }
        try writer.writeSector(UDFSpec.buildAVDP(location: avdpMinus256, mainVDS: mainVDSExt, reserveVDS: resVDSExt, serialNumber: serialNumber))
        if writer.sectorsWritten < UInt64(lastLBA) {
            try writer.writeZeroSectors(count: Int(UInt64(lastLBA) - writer.sectorsWritten))
        }
        try writer.writeSector(UDFSpec.buildAVDP(location: lastLBA, mainVDS: mainVDSExt, reserveVDS: resVDSExt, serialNumber: serialNumber))

        let totalWrittenSectors = writer.sectorsWritten
        try writer.commit()

        return UDFBuildResult(
            outputURL: outputURL,
            startLBA: 0,
            totalBlocks: totalWrittenSectors,
            lastRecordedLBA: UInt64(lastLBA),
            vatICBLBA: nil,
            previousVATICBLBA: nil,
            volumeName: resolvedName,
            numberOfFiles: counts.files,
            numberOfDirectories: counts.dirs,
            includedSessionHeader: true
        )
    }

    /// Builds an ECC-aligned sparse Overwrite UDF 2.01 write plan (head file starting at LBA 0 + ECC-aligned
    /// non-overlapping trailing Sparing Table 2 & AVDPs) so formatting a 4.7 GB DVD+RW, Restricted Overwrite DVD-RW,
    /// or 25 GB BD-RE over SCSI MMC finishes in seconds with strict ECC-block write alignment (16 for DVD, 32 for BD).
    public static func buildOverwriteUDFPlan(
        volumeName: String,
        totalBlocks: UInt32,
        mutations: [UDFLiveMutation] = [],
        includeSparablePartition: Bool = false,
        eccAlignmentBlocks: UInt64 = UDFSpec.dvdECCBlockSectors,
        cdFixedPacket: Bool = false,
        timestamp: Date = Date(),
        headOutputURL: URL,
        cancelHandle: OperationCancelHandle? = nil
    ) throws -> UDFOverwriteWritePlan {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        let ecc = UInt32(max(1, min(eccAlignmentBlocks, 64)))
        guard !cdFixedPacket || (includeSparablePartition && eccAlignmentBlocks == UInt64(UDFSpec.cdPacketBlocks)
                                 && totalBlocks.isMultiple(of: UDFSpec.cdPacketBlocks)) else {
            throw BurnEngineError.burnFailed("CD-RW 需要按 32 个扇区对齐的固定包。")
        }
        let packetLen: UInt16 = cdFixedPacket ? UInt16(UDFSpec.cdPacketBlocks) : 16
        let spareTable1LBA = 256 + UInt32(packetLen)
        let sparePacketCount: UInt32 = includeSparablePartition ? min(64, max(8, (totalBlocks / 50) / UInt32(packetLen))) : 0
        let spareTableBytes = UInt32(56 + Int(sparePacketCount) * 8)
        let spareTableSectors = (spareTableBytes + UInt32(UDFSpec.sectorSize) - 1) / UInt32(UDFSpec.sectorSize)
        let spareTableAligned = ((spareTableSectors + ecc - 1) / ecc) * ecc
        let spareAreaStartLBA: UInt32 = spareTable1LBA + spareTableAligned
        let partitionStart: UInt32 = includeSparablePartition ? (spareAreaStartLBA + sparePacketCount * UInt32(packetLen)) : 272
        let minRequiredBlocks = partitionStart + 512 + ecc * 4
        guard totalBlocks >= minRequiredBlocks else {
            throw BurnEngineError.burnFailed("UDF 可擦写镜像容量过小（至少需要 \(minRequiredBlocks) 扇区）。")
        }

        let lastLBA = totalBlocks - 1
        let avdpMinus256 = lastLBA - 256
        let lastBlockStart = (lastLBA / ecc) * ecc
        let avdpMinus256BlockStart = (avdpMinus256 / ecc) * ecc
        guard avdpMinus256BlockStart + ecc <= lastBlockStart else {
            throw BurnEngineError.burnFailed("UDF 末尾 AVDP ECC 块布局冲突。")
        }
        let spareTable2LBA = ((avdpMinus256BlockStart - spareTableAligned) / ecc) * ecc
        let partitionEndLBA = includeSparablePartition ? spareTable2LBA : avdpMinus256BlockStart
        guard partitionEndLBA > partitionStart + 64 else {
            throw BurnEngineError.burnFailed("UDF 可擦写分区可用空间不足。")
        }
        let rawPartLen = partitionEndLBA - partitionStart
        let partitionLength = includeSparablePartition ? ((rawPartLen / UInt32(packetLen)) * UInt32(packetLen)) : rawPartLen
        let serialNumber: UInt16 = 1

        let sparePacketLBAs: [UInt32] = (0..<sparePacketCount).map { spareAreaStartLBA + $0 * UInt32(packetLen) }
        let sparableTuple: (packetLength: UInt16, tableSizeBytes: UInt32, tableLocations: [UInt32])? = includeSparablePartition
            ? (packetLength: packetLen, tableSizeBytes: spareTableBytes, tableLocations: [spareTable1LBA, spareTable2LBA])
            : nil

        let root = UDFSessionReader.OverlayNode(name: "", isDirectory: true, uniqueID: 0, modifiedAt: timestamp)
        root.dirty = true
        var nextUniqueID: UInt64 = 16
        let normalizedPlanName = UDFSpec.normalizeUDFName(volumeName)
        var resolvedName = normalizedPlanName.isEmpty ? "DISCDECK_RW" : normalizedPlanName
        var dummyVAT: [UInt32] = []
        try applyMutations(mutations, to: root, volumeName: &resolvedName, nextUniqueID: &nextUniqueID, vatEntries: &dummyVAT, timestamp: timestamp, cancelHandle: cancelHandle)
        let counts = countLiveFilesAndDirs(root)

        let bitmapBytes = Int((UInt64(partitionLength) + 7) / 8)
        let bitmapBlocks = UInt32((24 + bitmapBytes + UDFSpec.sectorSize - 1) / UDFSpec.sectorSize)
        let fsdPBN = bitmapBlocks
        let firstAllocPBN = fsdPBN + (cdFixedPacket ? 3 : 1)

        let payloadTempURL = headOutputURL.deletingLastPathComponent().appendingPathComponent(".udf-ow-plan-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: payloadTempURL) }
        let payloadWriter = try SectorFileWriter(url: payloadTempURL, maximumSectors: UInt64(partitionLength), cancelHandle: cancelHandle)

        func nextPayloadPBN() throws -> UInt32 {
            let sum = UInt64(firstAllocPBN) + payloadWriter.sectorsWritten
            guard sum <= UInt64(partitionLength) else {
                throw BurnEngineError.burnFailed("待写入文件超过可擦写 UDF 分区容量。")
            }
            return UInt32(sum)
        }

        var filePackets = Set<UInt32>()
        var externalRoot: Range<UInt32>?
        func writeOverwriteNode(_ node: UDFSessionReader.OverlayNode, parentPBN: UInt32?) throws -> UInt32 {
            if node.isDirectory {
                let myPBN = try nextPayloadPBN()
                try payloadWriter.writeZeroSectors(count: 1)
                var childICBs: [(node: UDFSessionReader.OverlayNode, pbn: UInt32)] = []
                var subDirCount: UInt16 = 0
                for child in node.children {
                    if child.isDirectory {
                        guard subDirCount < UInt16.max - 1 else { throw BurnEngineError.burnFailed("单个目录的子文件夹数量超出 UDF 上限。") }
                        subDirCount += 1
                    }
                    let childPBN = try writeOverwriteNode(child, parentPBN: myPBN)
                    childICBs.append((child, childPBN))
                }
                let myParentPBN = parentPBN ?? myPBN
                var fidEntries: [(char: UInt8, icb: UDFSpec.LongAd, name: String?)] = [
                    (0x0A, UDFSpec.LongAd(byteLength: UInt32(UDFSpec.sectorSize), location: UDFSpec.LBAddr(logicalBlockNumber: myParentPBN, partitionReferenceNumber: 0), uniqueID: 0), nil)
                ]
                for (child, childPBN) in childICBs {
                    fidEntries.append((
                        child.isDirectory ? 0x02 : 0x00,
                        UDFSpec.LongAd(byteLength: UInt32(UDFSpec.sectorSize), location: UDFSpec.LBAddr(logicalBlockNumber: childPBN, partitionReferenceNumber: 0), uniqueID: UInt32(truncatingIfNeeded: child.uniqueID)),
                        child.name
                    ))
                }
                let estStreamLen = fidEntries.reduce(0) { sum, e in
                    let nLen = e.name.map { UDFSpec.encodeCS0($0, maxBytes: 255).count } ?? 0
                    return sum + ((38 + nLen + 3) & ~3)
                }
                let maxInlineAD = UDFSpec.maxInlineAllocationDescriptorBytes(extended: true)
                let dirEFE: Data
                if estStreamLen <= maxInlineAD {
                    let stream = try encodeFIDStream(entries: fidEntries, baseTagLocation: myPBN, serialNumber: serialNumber)
                    dirEFE = try UDFSpec.buildFileEntry(
                        extended: true, tagLocation: myPBN, fileType: .directory, adType: .inlineData,
                        fileLinkCount: 1 + subDirCount, informationLength: UInt64(stream.count), logicalBlocksRecorded: 0,
                        timestamp: node.modifiedAt, uniqueID: node.uniqueID, permissions: 0x7FFF,
                        allocationDescriptors: stream, serialNumber: serialNumber
                    )
                } else {
                    let extPBN = try nextPayloadPBN()
                    let stream = try encodeFIDStream(entries: fidEntries, baseTagLocation: extPBN, serialNumber: serialNumber)
                    let paddedSectors = (stream.count + UDFSpec.sectorSize - 1) / UDFSpec.sectorSize
                    if parentPBN == nil {
                        guard UInt64(extPBN) + UInt64(paddedSectors) <= UInt64(partitionLength) else {
                            throw BurnEngineError.burnFailed("光盘空间不足，无法保存目录。")
                        }
                        let start = partitionStart + extPBN
                        externalRoot = start..<(start + UInt32(paddedSectors))
                    }
                    var padded = stream
                    if padded.count < paddedSectors * UDFSpec.sectorSize {
                        padded.append(Data(count: paddedSectors * UDFSpec.sectorSize - padded.count))
                    }
                    try payloadWriter.writeRaw(padded)
                    let ads = try UDFSpec.encodeShortADs(startingPBN: extPBN, byteLength: UInt64(stream.count))
                    guard ads.count <= maxInlineAD else {
                        throw BurnEngineError.burnFailed("目录「\(node.name)」项数过多，单扇区分配描述符超出上限。")
                    }
                    dirEFE = try UDFSpec.buildFileEntry(
                        extended: true, tagLocation: myPBN, fileType: .directory, adType: .shortAD,
                        fileLinkCount: 1 + subDirCount, informationLength: UInt64(stream.count), logicalBlocksRecorded: UInt64(paddedSectors),
                        timestamp: node.modifiedAt, uniqueID: node.uniqueID, permissions: 0x7FFF,
                        allocationDescriptors: ads, serialNumber: serialNumber
                    )
                }
                try payloadWriter.patchSector(atIndex: UInt64(myPBN - firstAllocPBN), data: dirEFE)
                return myPBN
            } else {
                let dataStartPBN = try nextPayloadPBN()
                let (fileBytes, dataBlocks) = try writeNodeFilePayload(node, to: payloadWriter)
                let myPBN = try nextPayloadPBN()
                if cdFixedPacket {
                    let first = (dataStartPBN + ecc - 1) / ecc
                    for packet in first..<max(first, myPBN / ecc) {
                        filePackets.insert(partitionStart + packet * ecc)
                    }
                }
                let ads = try UDFSpec.encodeShortADs(startingPBN: dataStartPBN, byteLength: fileBytes)
                guard ads.count <= UDFSpec.maxInlineAllocationDescriptorBytes(extended: true) else {
                    throw BurnEngineError.burnFailed("文件「\(node.name)」体积过大，超出单扇区分配描述符上限（\(ads.count) 字节）。")
                }
                let efe = try UDFSpec.buildFileEntry(
                    extended: true, tagLocation: myPBN, fileType: .randomAccessByteFile, adType: .shortAD,
                    fileLinkCount: 1, informationLength: fileBytes, logicalBlocksRecorded: dataBlocks,
                    timestamp: node.modifiedAt, uniqueID: node.uniqueID, permissions: 0x7BDE,
                    allocationDescriptors: ads, serialNumber: serialNumber
                )
                try payloadWriter.writeSector(efe)
                return myPBN
            }
        }

        let rootPBN = try writeOverwriteNode(root, parentPBN: nil)
        let usedPartitionBlocksU64 = UInt64(firstAllocPBN) + payloadWriter.sectorsWritten
        try payloadWriter.commit()

        guard usedPartitionBlocksU64 <= UInt64(partitionLength) else {
            throw BurnEngineError.burnFailed("待写入文件超过可擦写 UDF 分区容量。")
        }
        let usedPartitionBlocks = UInt32(usedPartitionBlocksU64)
        let freeBlocks = partitionLength - usedPartitionBlocks

        let writer = try SectorFileWriter(url: headOutputURL, maximumSectors: UInt64(partitionEndLBA), cancelHandle: cancelHandle)
        defer { writer.close() }

        let (mainVDSExt, resVDSExt, integrityExt) = try writeOverwriteHeader(
            writer, name: resolvedName, timestamp: timestamp, serial: serialNumber,
            partitionStart: partitionStart, partitionLength: partitionLength, bitmapBytes: bitmapBytes,
            fsdPBN: fsdPBN, sparing: sparableTuple, cdFixedPacket: cdFixedPacket,
            freeBlocks: freeBlocks, nextUniqueID: nextUniqueID, counts: counts
        )

        if includeSparablePartition {
            try writer.writeRaw(UDFSpec.buildSparingTable(location: spareTable1LBA, sparingPacketLocations: sparePacketLBAs, serialNumber: serialNumber))
            if writer.sectorsWritten < UInt64(partitionStart) {
                try writer.writeZeroSectors(count: Int(UInt64(partitionStart) - writer.sectorsWritten))
            }
        }

        let bitmapData = UDFSpec.buildSpaceBitmap(
            tagLocation: 0, totalPartitionBlocks: partitionLength, allocatedRanges: [0..<usedPartitionBlocks], serialNumber: serialNumber
        )
        try writer.writeRaw(bitmapData)
        let rootLongAd = UDFSpec.LongAd(byteLength: UInt32(UDFSpec.sectorSize), location: UDFSpec.LBAddr(logicalBlockNumber: rootPBN, partitionReferenceNumber: 0), uniqueID: 0)
        try writer.writeSector(UDFSpec.buildFSD(
            tagLocation: fsdPBN, timestamp: timestamp, logicalVolumeIdentifier: resolvedName,
            rootDirectoryICB: rootLongAd,
            systemStreamDirectory: cdFixedPacket ? UDFSpec.streamICB(fsdPBN + 1) : nil,
            udfRevision: UDFSpec.revision201, serialNumber: serialNumber
        ))
        if cdFixedPacket {
            try writer.writeRaw(UDFSpec.emptyDefectStream(at: fsdPBN + 1, timestamp: timestamp))
        }
        try writer.appendFileContents(from: payloadTempURL)

        let rem = writer.sectorsWritten % UInt64(ecc)
        if rem != 0 {
            let pad = UInt64(ecc) - rem
            guard writer.sectorsWritten + pad <= UInt64(partitionEndLBA) else {
                throw BurnEngineError.burnFailed("头部镜像 ECC 对齐填充超出分区上限。")
            }
            try writer.writeZeroSectors(count: Int(pad))
        }
        let headBlocks = UInt32(writer.sectorsWritten)
        try writer.commit()

        func makeAlignedTailExtent(blockStart: UInt32, blockCount: UInt32, payloadLBA: UInt32, payload: Data) -> UDFOverwriteWritePlan.TailExtent {
            var buf = Data(count: Int(blockCount) * UDFSpec.sectorSize)
            let offsetBytes = Int(payloadLBA - blockStart) * UDFSpec.sectorSize
            buf.replaceSubrange(offsetBytes..<(offsetBytes + payload.count), with: payload)
            return .init(lba: blockStart, data: buf)
        }

        var tailExtents: [UDFOverwriteWritePlan.TailExtent] = []
        if includeSparablePartition {
            let spareTable2Data = UDFSpec.buildSparingTable(
                location: spareTable2LBA,
                sparingPacketLocations: sparePacketLBAs,
                serialNumber: serialNumber
            )
            tailExtents.append(makeAlignedTailExtent(
                blockStart: spareTable2LBA,
                blockCount: spareTableAligned,
                payloadLBA: spareTable2LBA,
                payload: spareTable2Data
            ))
        }
        let avdp256Data = UDFSpec.buildAVDP(location: avdpMinus256, mainVDS: mainVDSExt, reserveVDS: resVDSExt, serialNumber: serialNumber)
        tailExtents.append(makeAlignedTailExtent(
            blockStart: avdpMinus256BlockStart,
            blockCount: ecc,
            payloadLBA: avdpMinus256,
            payload: avdp256Data
        ))
        // Only emit the trailing N-1 AVDP when the enclosing ECC packet fits completely within totalBlocks;
        // never emit a truncated partial-ECC tail packet that Restricted Overwrite drives reject after LBA 0 was written.
        // Per OSTA UDF 2.01 §2.2.3, AVDPs at 256 (in headImage) and N-256 (full ECC packet above) already satisfy UDF.
        if UInt64(lastBlockStart) + UInt64(ecc) <= UInt64(totalBlocks) {
            let lastAVDPData = UDFSpec.buildAVDP(location: lastLBA, mainVDS: mainVDSExt, reserveVDS: resVDSExt, serialNumber: serialNumber)
            var lastPacket = makeAlignedTailExtent(
                blockStart: lastBlockStart,
                blockCount: ecc,
                payloadLBA: lastLBA,
                payload: lastAVDPData
            )
            if cdFixedPacket {
                var bytes = lastPacket.data
                for (index, id) in ["BEA01", "NSR03", "TEA01"].enumerated() {
                    let start = (Int(ecc) - 17 + index) * UDFSpec.sectorSize
                    bytes.replaceSubrange(start..<(start + UDFSpec.sectorSize), with: UDFSpec.buildVRSSector(identifier: id))
                }
                lastPacket = .init(lba: lastBlockStart, data: bytes)
            }
            tailExtents.append(lastPacket)
        }

        // VRS and integrity descriptor, primary VDS, anchor, bitmap header, FSD and root ICB.
        var directoryRanges: [Range<UInt32>] = [
            16..<19, mainVDSExt.location..<(mainVDSExt.location + 6), resVDSExt.location..<(resVDSExt.location + 6),
            integrityExt.location..<(integrityExt.location + 2), 256..<257, partitionStart..<(partitionStart + 1),
            (partitionStart + fsdPBN)..<(partitionStart + rootPBN + 1)
        ]
        if let externalRoot { directoryRanges.append(externalRoot) }
        return UDFOverwriteWritePlan(
            headImageURL: headOutputURL,
            headBlocks: headBlocks,
            tailExtents: tailExtents,
            totalBlocks: totalBlocks,
            volumeName: resolvedName,
            sparing: sparableTuple.map {
                UDFSparingMap(packetBlocks: UInt32($0.packetLength), partition: partitionStart..<(partitionStart + partitionLength),
                              tables: $0.tableLocations, spares: sparePacketLBAs, serial: serialNumber)
            },
            filePackets: filePackets,
            directoryRanges: directoryRanges,
            numberOfFiles: counts.files,
            numberOfDirectories: counts.dirs
        )
    }

    // MARK: - Copy-on-Write Overlay Mutation Engine

    private static func applyMutations(
        _ mutations: [UDFLiveMutation],
        to root: UDFSessionReader.OverlayNode,
        volumeName: inout String,
        conflictPolicy: UDFConflictPolicy? = nil,
        nextUniqueID: inout UInt64,
        vatEntries: inout [UInt32],
        timestamp: Date,
        cancelHandle: OperationCancelHandle?
    ) throws {
        // Collapse contiguous `.delete` runs so ancestor + descendant deletes never conflict regardless of order.
        var normalizedMutations: [UDFLiveMutation] = []
        var deleteRun: [String] = []
        func flushDeleteRun() {
            guard !deleteRun.isEmpty else { return }
            for path in collapseRedundantDeletePaths(deleteRun) {
                normalizedMutations.append(.delete(relativePath: path))
            }
            deleteRun.removeAll(keepingCapacity: true)
        }
        for m in mutations {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            if case .delete(let rawPath) = m {
                deleteRun.append(rawPath)
            } else {
                flushDeleteRun()
                normalizedMutations.append(m)
            }
        }
        flushDeleteRun()

        func nameKey(_ raw: String) -> String {
            UDFSpec.comparisonKey(raw)
        }

        func validateComponents(_ comps: [String]) throws {
            guard comps.count < 64 else { throw BurnEngineError.burnFailed("文件夹层级太深，无法写入光盘。") }
            for comp in comps {
                _ = try UDFSpec.encodeCS0Strict(comp, maxBytes: 255)
            }
        }

        func allocUniqueID() throws -> UInt64 {
            guard nextUniqueID < UInt64.max else {
                throw BurnEngineError.burnFailed("UDF UniqueID 已达到 64 位上限。")
            }
            let uid = nextUniqueID
            nextUniqueID += 1
            return uid
        }

        func allocVBN() -> UInt32 {
            let vbn = UInt32(vatEntries.count)
            vatEntries.append(UDFSpec.unallocatedVATEntry)
            return vbn
        }

        func collectVBNs(in node: UDFSessionReader.OverlayNode, into set: inout Set<UInt32>) {
            if let vbn = node.assignedVBN {
                set.insert(vbn)
            }
            for child in node.children {
                collectVBNs(in: child, into: &set)
            }
        }

        func buildSurvivingVBNIndex() -> [UInt32: [UDFSessionReader.OverlayNode]] {
            var index: [UInt32: [UDFSessionReader.OverlayNode]] = [:]
            func visit(_ node: UDFSessionReader.OverlayNode) {
                if let vbn = node.assignedVBN {
                    index[vbn, default: []].append(node)
                }
                for child in node.children {
                    visit(child)
                }
            }
            visit(root)
            return index
        }

        /// Releases VBNs for a removed subtree ONLY when no surviving hard link still references the VBN.
        /// For hard-linked files that still have surviving links, keeps the VBN live and decrements `fileLinkCount` via CoW.
        func releaseRemovedSubtreeVBNs(_ removed: UDFSessionReader.OverlayNode) {
            guard !vatEntries.isEmpty else { return }
            var removedVBNs: Set<UInt32> = []
            collectVBNs(in: removed, into: &removedVBNs)
            guard !removedVBNs.isEmpty else { return }
            let surviving = buildSurvivingVBNIndex()
            for vbn in removedVBNs {
                if let remainingNodes = surviving[vbn], !remainingNodes.isEmpty {
                    let newLinkCount = UInt16(min(Int(UInt16.max), remainingNodes.count))
                    for survivor in remainingNodes {
                        survivor.updatedFileLinkCount = newLinkCount
                        survivor.dirty = true
                    }
                } else if Int(vbn) < vatEntries.count, vbn > 1 {
                    vatEntries[Int(vbn)] = UDFSpec.unallocatedVATEntry
                }
            }
        }

        /// If `target` shares its VBN with sibling hard links, detaches `target` onto a brand-new VBN
        /// and updates the surviving siblings' link count so overwriting `target` never mutates siblings.
        func detachIfSharedHardLink(_ target: UDFSessionReader.OverlayNode, parent: UDFSessionReader.OverlayNode) {
            guard !vatEntries.isEmpty, let oldVBN = target.assignedVBN else { return }
            let surviving = buildSurvivingVBNIndex()
            guard let peers = surviving[oldVBN], peers.count > 1 else { return }
            let remainingPeers = peers.filter { $0 !== target }
            guard !remainingPeers.isEmpty else { return }
            target.assignedVBN = allocVBN()
            target.existingRawFESector = nil
            target.existingFileLinkCount = 1
            target.updatedFileLinkCount = nil
            parent.dirty = true
            let newLinkCount = UInt16(min(Int(UInt16.max), remainingPeers.count))
            for peer in remainingPeers {
                peer.updatedFileLinkCount = newLinkCount
                peer.dirty = true
            }
        }

        func ensureDirectoryPath(_ components: [String]) throws -> UDFSessionReader.OverlayNode {
            try validateComponents(components)
            var current = root
            for comp in components {
                let compKey = nameKey(comp)
                if let existing = current.child(key: compKey) {
                    guard existing.isDirectory else {
                        throw BurnEngineError.burnFailed("路径冲突：「\(comp)」已是文件，无法作为目录使用。")
                    }
                    current = existing
                } else {
                    let uid = try allocUniqueID()
                    let dir = UDFSessionReader.OverlayNode(name: comp, isDirectory: true, uniqueID: uid, modifiedAt: timestamp)
                    if !vatEntries.isEmpty { dir.assignedVBN = allocVBN() }
                    dir.dirty = true
                    current.appendChild(dir)
                    current.dirty = true
                    current.modifiedAt = timestamp
                    current = dir
                }
            }
            return current
        }

        func findParentAndChild(_ components: [String]) -> (parent: UDFSessionReader.OverlayNode, index: Int)? {
            guard !components.isEmpty else { return nil }
            var current = root
            for comp in components.dropLast() {
                let key = nameKey(comp)
                guard let next = current.child(key: key), next.isDirectory else { return nil }
                current = next
            }
            let leafKey = nameKey(components.last!)
            guard let idx = current.childIndex(key: leafKey) else { return nil }
            return (current, idx)
        }

        // Work against the complete tree, after explicit deletes and moves. No
        // image or physical write starts until all collisions have been resolved.
        var collisions: [String] = []
        var seenInputs = Set<String>()
        var reserved: [String: Set<String>] = [:]
        var allocators: [ObjectIdentifier: StagingPlanner.NameAllocator] = [:]
        if conflictPolicy == .keepBoth {
            for mutation in normalizedMutations {
                switch mutation {
                case .addOrReplaceFile(let path, _), .addOrReplaceData(let path, _), .createDirectory(let path):
                    let components = UDFSessionReader.splitNormalizedPath(path)
                    if let name = components.last {
                        let parent = nameKey(components.dropLast().joined(separator: "/"))
                        reserved[parent, default: []].insert(name)
                    }
                default: break
                }
            }
        }
        func destination(_ original: String, components: [String], parent: UDFSessionReader.OverlayNode) throws -> String {
            guard let conflictPolicy else { return original }
            let path = components.joined(separator: "/")
            guard seenInputs.insert(nameKey(path)).inserted else {
                throw BurnEngineError.burnFailed("待保存的文件中有重名项，请先重命名“\(path)”。")
            }
            let key = nameKey(original)
            guard let match = parent.child(key: key), !match.isDirectory else {
                return original
            }
            if conflictPolicy == .keepBoth {
                let prefix = nameKey(components.dropLast().joined(separator: "/"))
                let id = ObjectIdentifier(parent)
                if allocators[id] == nil {
                    let used = Set(parent.children.map(\.name)).union(reserved[prefix] ?? [])
                    allocators[id] = StagingPlanner.NameAllocator(existingNames: used)
                }
                guard let candidate = allocators[id]?.reserve(original) else {
                    throw BurnEngineError.burnFailed("无法保留两份文件，请先重命名。")
                }
                try validateComponents([candidate])
                guard parent.childIndex(key: nameKey(candidate)) == nil else {
                    throw BurnEngineError.burnFailed("无法自动保留两份文件，请先重命名“\(path)”。")
                }
                return candidate
            }
            collisions.append(path)
            return original
        }

        for mutation in normalizedMutations {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            switch mutation {
            case .setVolumeLabel(let newLabel):
                let normalizedLabel = UDFSpec.normalizeUDFName(newLabel)
                if !normalizedLabel.isEmpty { volumeName = normalizedLabel }

            case .createDirectory(let rawPath):
                let comps = UDFSessionReader.splitNormalizedPath(rawPath)
                guard !comps.isEmpty else { continue }
                _ = try ensureDirectoryPath(comps)

            case .addOrReplaceFile(let rawPath, let sourceURL):
                let comps = UDFSessionReader.splitNormalizedPath(rawPath)
                guard let original = comps.last else {
                    throw BurnEngineError.burnFailed("无效的文件路径：\(rawPath)")
                }
                try validateComponents(comps)
                let parent = try ensureDirectoryPath(Array(comps.dropLast()))
                let fileName = try destination(original, components: comps, parent: parent)
                let fileKey = nameKey(fileName)
                if let existingIdx = parent.childIndex(key: fileKey) {
                    let existing = parent.children[existingIdx]
                    guard !existing.isDirectory else {
                        throw BurnEngineError.burnFailed("无法用文件覆盖同名目录：\(rawPath)")
                    }
                    detachIfSharedHardLink(existing, parent: parent)
                    if existing.name != fileName {
                        existing.name = fileName
                        parent.dirty = true
                        parent.modifiedAt = timestamp
                    }
                    existing.newSourceURL = sourceURL
                    existing.newInlinePayload = nil
                    existing.modifiedAt = (try? sourceURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? timestamp
                    existing.dirty = true
                    if !vatEntries.isEmpty && existing.assignedVBN == nil {
                        existing.assignedVBN = allocVBN()
                        parent.dirty = true
                    }
                } else {
                    let uid = try allocUniqueID()
                    let mtime = (try? sourceURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? timestamp
                    let fileNode = UDFSessionReader.OverlayNode(name: fileName, isDirectory: false, uniqueID: uid, modifiedAt: mtime)
                    if !vatEntries.isEmpty { fileNode.assignedVBN = allocVBN() }
                    fileNode.newSourceURL = sourceURL
                    fileNode.dirty = true
                    parent.appendChild(fileNode)
                    parent.dirty = true
                    parent.modifiedAt = timestamp
                }

            case .addOrReplaceData(let rawPath, let data):
                let comps = UDFSessionReader.splitNormalizedPath(rawPath)
                guard let original = comps.last else {
                    throw BurnEngineError.burnFailed("无效的文件路径：\(rawPath)")
                }
                try validateComponents(comps)
                let parent = try ensureDirectoryPath(Array(comps.dropLast()))
                let fileName = try destination(original, components: comps, parent: parent)
                let fileKey = nameKey(fileName)
                if let existingIdx = parent.childIndex(key: fileKey) {
                    let existing = parent.children[existingIdx]
                    guard !existing.isDirectory else {
                        throw BurnEngineError.burnFailed("无法用文件覆盖同名目录：\(rawPath)")
                    }
                    detachIfSharedHardLink(existing, parent: parent)
                    if existing.name != fileName {
                        existing.name = fileName
                        parent.dirty = true
                        parent.modifiedAt = timestamp
                    }
                    existing.newSourceURL = nil
                    existing.newInlinePayload = data
                    existing.modifiedAt = timestamp
                    existing.dirty = true
                    if !vatEntries.isEmpty && existing.assignedVBN == nil {
                        existing.assignedVBN = allocVBN()
                        parent.dirty = true
                    }
                } else {
                    let uid = try allocUniqueID()
                    let fileNode = UDFSessionReader.OverlayNode(name: fileName, isDirectory: false, uniqueID: uid, modifiedAt: timestamp)
                    if !vatEntries.isEmpty { fileNode.assignedVBN = allocVBN() }
                    fileNode.newInlinePayload = data
                    fileNode.dirty = true
                    parent.appendChild(fileNode)
                    parent.dirty = true
                    parent.modifiedAt = timestamp
                }

            case .delete(let rawPath):
                allocators.removeAll()
                let comps = UDFSessionReader.splitNormalizedPath(rawPath)
                guard let (parent, idx) = findParentAndChild(comps) else {
                    throw BurnEngineError.burnFailed("找不到待删除项：\(rawPath)")
                }
                let removed = parent.removeChild(at: idx)
                releaseRemovedSubtreeVBNs(removed)
                parent.dirty = true
                parent.modifiedAt = timestamp

            case .rename(let fromRaw, let toRaw), .moveWithoutReplacing(let fromRaw, let toRaw):
                allocators.removeAll()
                let fromComps = UDFSessionReader.splitNormalizedPath(fromRaw)
                let toComps = UDFSessionReader.splitNormalizedPath(toRaw)
                guard let (oldParent, oldIdx) = findParentAndChild(fromComps), let newName = toComps.last else {
                    throw BurnEngineError.burnFailed("找不到待重命名项：\(fromRaw)")
                }
                try validateComponents(toComps)
                let moving = oldParent.children[oldIdx]

                let fromKeys = fromComps.map(nameKey)
                let toKeys = toComps.map(nameKey)
                if moving.isDirectory && toKeys.count > fromKeys.count && zip(fromKeys, toKeys).allSatisfy(==) {
                    throw BurnEngineError.burnFailed("无法将目录移动到其自身子目录中：\(fromRaw) -> \(toRaw)")
                }
                if moving.isDirectory && toKeys.count > fromKeys.count {
                    var nodes = [(moving, toKeys.count)]
                    while let (node, depth) = nodes.popLast() {
                        guard depth < 64 else { throw BurnEngineError.burnFailed("移动后文件夹层级太深。") }
                        for child in node.children { nodes.append((child, depth + 1)) }
                    }
                }
                if fromKeys == toKeys {
                    // Case-only rename (or no-op) within the same parent: update name in place without self-deletion!
                    if moving.name != newName {
                        moving.name = newName
                        oldParent.dirty = true
                        oldParent.modifiedAt = timestamp
                    }
                    continue
                }

                let newParent = try ensureDirectoryPath(Array(toComps.dropLast()))
                let newNameKey = nameKey(newName)
                if let conflictIdx = newParent.childIndex(key: newNameKey), newParent.children[conflictIdx] !== moving {
                    if case .moveWithoutReplacing = mutation {
                        throw BurnEngineError.burnFailed("目标位置已有同名项目，请换一个名称。")
                    }
                    let conflict = newParent.children[conflictIdx]
                    guard conflict.isDirectory == moving.isDirectory else {
                        throw BurnEngineError.burnFailed("无法重命名：目标路径「\(toRaw)」已存在不同类型的项目。")
                    }
                    if conflict.isDirectory && !conflict.children.isEmpty {
                        throw BurnEngineError.burnFailed("无法重命名：目标目录「\(toRaw)」非空。")
                    }
                    let replaced = newParent.removeChild(at: conflictIdx)
                    releaseRemovedSubtreeVBNs(replaced)
                }

                if let currentOldIdx = oldParent.children.firstIndex(where: { $0 === moving }) {
                    oldParent.removeChild(at: currentOldIdx)
                }
                oldParent.dirty = true
                oldParent.modifiedAt = timestamp

                moving.name = newName
                // If a directory moved to a different parent, its `..` parent FID must be updated!
                if moving.isDirectory && oldParent !== newParent {
                    moving.dirty = true
                }
                newParent.appendChild(moving)
                newParent.dirty = true
                newParent.modifiedAt = timestamp
            }
        }
        if !collisions.isEmpty {
            let conflict = UDFNameConflicts(paths: collisions.sorted())
            guard conflictPolicy == .replace(conflict) else { throw conflict }
        }
    }

    // MARK: - Dirty Node + VAT Emission

    private static func emitDirtySubtreeAndVAT(
        writer: SectorFileWriter,
        sessionStartLBA: UInt64,
        partitionStart: UInt32,
        virtualPartRef: UInt16,
        physicalPartRef: UInt16,
        root: UDFSessionReader.OverlayNode,
        vatEntries: inout [UInt32],
        previousVATICBPBN: UInt32,
        volumeName: String,
        numberOfFiles: UInt32,
        numberOfDirectories: UInt32,
        nextUniqueID: UInt64,
        eccAlignmentBlocks: UInt64,
        minimumTotalBlocks: UInt64 = 0,
        serialNumber: UInt16,
        timestamp: Date
    ) throws -> (vatICBLBA: UInt64, vatICBPBN: UInt32, payloadSHA256: String) {
        func currentPBN() throws -> UInt32 {
            let absLBA = sessionStartLBA + writer.sectorsWritten
            guard absLBA >= UInt64(partitionStart) else {
                throw BurnEngineError.burnFailed("写入位置（LBA \(absLBA)）早于分区起点（\(partitionStart)）。")
            }
            let pbn = absLBA - UInt64(partitionStart)
            guard pbn <= UInt64(UInt32.max) else {
                throw BurnEngineError.burnFailed("UDF 物理块号超出 32 位上限（\(pbn)）。")
            }
            return UInt32(pbn)
        }

        func resolveNodeICB(_ node: UDFSessionReader.OverlayNode) -> UDFSpec.LongAd {
            if let vbn = node.assignedVBN {
                return UDFSpec.LongAd(
                    byteLength: UInt32(UDFSpec.sectorSize),
                    location: UDFSpec.LBAddr(logicalBlockNumber: vbn, partitionReferenceNumber: virtualPartRef),
                    uniqueID: UInt32(truncatingIfNeeded: node.uniqueID)
                )
            }
            return node.existingICB ?? UDFSpec.LongAd(byteLength: UInt32(UDFSpec.sectorSize), location: UDFSpec.LBAddr(logicalBlockNumber: 0, partitionReferenceNumber: virtualPartRef))
        }

        var emittedSharedVBNs: Set<UInt32> = []

        func emitNode(_ node: UDFSessionReader.OverlayNode, parentICB: UDFSpec.LongAd) throws {
            let myICB = resolveNodeICB(node)
            if node.isDirectory {
                for child in node.children {
                    try emitNode(child, parentICB: myICB)
                }
                guard node.dirty else { return }
                guard let myVBN = node.assignedVBN else {
                    throw BurnEngineError.burnFailed("目录「\(node.name)」缺少虚拟块号（VBN）。")
                }

                guard let subDirCount = UInt16(exactly: node.children.filter(\.isDirectory).count), subDirCount < UInt16.max else {
                    throw BurnEngineError.burnFailed("单个目录的子文件夹数量超出 UDF 上限。")
                }
                var fidEntries: [(char: UInt8, icb: UDFSpec.LongAd, name: String?)] = [
                    (0x0A, UDFSpec.LongAd(byteLength: UInt32(UDFSpec.sectorSize), location: parentICB.location, uniqueID: 0), nil)
                ]
                for child in node.children {
                    let cICB = resolveNodeICB(child)
                    fidEntries.append((child.isDirectory ? 0x02 : 0x00, cICB, child.name))
                }
                let estStreamLen = fidEntries.reduce(0) { sum, e in
                    let nLen = e.name.map { UDFSpec.encodeCS0($0, maxBytes: 255).count } ?? 0
                    return sum + ((38 + nLen + 3) & ~3)
                }

                let maxInlineAD = UDFSpec.maxInlineAllocationDescriptorBytes(extended: true)
                let dirEFE: Data
                if estStreamLen <= maxInlineAD {
                    // Inline directory inside Virtual Partition EFE: FID TagLocation = dir's VBN!
                    let stream = try encodeFIDStream(entries: fidEntries, baseTagLocation: myVBN, serialNumber: serialNumber)
                    dirEFE = try UDFSpec.buildFileEntry(
                        extended: true,
                        tagLocation: myVBN,
                        fileType: .directory,
                        adType: .inlineData,
                        fileLinkCount: 1 + subDirCount,
                        informationLength: UInt64(stream.count),
                        logicalBlocksRecorded: 0,
                        timestamp: node.modifiedAt,
                        uniqueID: node.uniqueID,
                        permissions: 0x7FFF, // rwxrwxrwx + chattr + delete (cross-platform RW)
                        allocationDescriptors: stream,
                        serialNumber: serialNumber
                    )
                } else {
                    // External directory stream stored in Physical Partition 0, referenced via LongAd(partRef: physicalPartRef)!
                    let extPBN = try currentPBN()
                    let stream = try encodeFIDStream(entries: fidEntries, baseTagLocation: extPBN, serialNumber: serialNumber)
                    let paddedSectors = (stream.count + UDFSpec.sectorSize - 1) / UDFSpec.sectorSize
                    var padded = stream
                    if padded.count < paddedSectors * UDFSpec.sectorSize {
                        padded.append(Data(count: paddedSectors * UDFSpec.sectorSize - padded.count))
                    }
                    try writer.writeRaw(padded)
                    let ads = try UDFSpec.encodeLongADs(startingPBN: extPBN, byteLength: UInt64(stream.count), partitionRef: physicalPartRef)
                    guard ads.count <= maxInlineAD else {
                        throw BurnEngineError.burnFailed("目录「\(node.name)」项数过多，单扇区分配描述符超出上限。")
                    }
                    dirEFE = try UDFSpec.buildFileEntry(
                        extended: true,
                        tagLocation: myVBN,
                        fileType: .directory,
                        adType: .longAD,
                        fileLinkCount: 1 + subDirCount,
                        informationLength: UInt64(stream.count),
                        logicalBlocksRecorded: UInt64(paddedSectors),
                        timestamp: node.modifiedAt,
                        uniqueID: node.uniqueID,
                        permissions: 0x7FFF, // rwxrwxrwx + chattr + delete (cross-platform RW)
                        allocationDescriptors: ads,
                        serialNumber: serialNumber
                    )
                }

                let fePBN = try currentPBN()
                try writer.writeSector(dirEFE)
                vatEntries[Int(myVBN)] = fePBN
            } else {
                guard node.dirty else { return }
                guard let myVBN = node.assignedVBN else {
                    throw BurnEngineError.burnFailed("文件「\(node.name)」缺少虚拟块号（VBN）。")
                }

                // Metadata-only hard-link-count update (zero-copy: preserve original FE/EFE + extents, patch only fileLinkCount at offset 48).
                if node.newSourceURL == nil && node.newInlinePayload == nil,
                   let updatedLinkCount = node.updatedFileLinkCount {
                    if emittedSharedVBNs.contains(myVBN) { return }
                    emittedSharedVBNs.insert(myVBN)
                    guard var patchedSector = node.existingRawFESector, patchedSector.count == UDFSpec.sectorSize else {
                        return
                    }
                    UDFSpec.writeUInt16LE(&patchedSector, 48, updatedLinkCount)
                    let crcLen = Int(UDFSpec.readUInt16LE(patchedSector, 10))
                    if crcLen > 0 && 16 + crcLen <= patchedSector.count {
                        let newCRC = UDFSpec.crc16(patchedSector, start: 16, length: crcLen)
                        UDFSpec.writeUInt16LE(&patchedSector, 8, newCRC)
                    }
                    patchedSector[4] = UDFSpec.tagChecksum(patchedSector, at: 0)
                    let fePBN = try currentPBN()
                    try writer.writeSector(patchedSector)
                    vatEntries[Int(myVBN)] = fePBN
                    return
                }

                let dataStartPBN = try currentPBN()
                let (fileBytes, dataBlocks) = try writeNodeFilePayload(node, to: writer)

                // File EFE lives in Virtual Partition 1 (TagLocation = myVBN); data lives in Physical Partition 0 via LongAd!
                let ads = try UDFSpec.encodeLongADs(startingPBN: dataStartPBN, byteLength: fileBytes, partitionRef: physicalPartRef)
                guard ads.count <= UDFSpec.maxInlineAllocationDescriptorBytes(extended: true) else {
                    throw BurnEngineError.burnFailed("文件「\(node.name)」体积过大，超出单扇区分配描述符上限（\(ads.count) 字节）。")
                }
                let feSector = try UDFSpec.buildFileEntry(
                    extended: true,
                    tagLocation: myVBN,
                    fileType: .randomAccessByteFile,
                    adType: .longAD,
                    fileLinkCount: 1,
                    informationLength: fileBytes,
                    logicalBlocksRecorded: dataBlocks,
                    timestamp: node.modifiedAt,
                    uniqueID: node.uniqueID,
                    permissions: 0x7BDE, // rw-rw-rw- + chattr + delete (cross-platform RW)
                    allocationDescriptors: ads,
                    serialNumber: serialNumber
                )
                let fePBN = try currentPBN()
                try writer.writeSector(feSector)
                vatEntries[Int(myVBN)] = fePBN
            }
        }

        let rootICB = resolveNodeICB(root)
        try emitNode(root, parentICB: rootICB)

        // Build VAT 2.00 payload
        let vatData = UDFSpec.buildVAT200Data(
            logicalVolumeIdentifier: volumeName,
            previousVATICBLocation: previousVATICBPBN,
            numberOfFiles: numberOfFiles,
            numberOfDirectories: numberOfDirectories,
            entries: vatEntries,
            udfRevision: UDFSpec.revision201,
            includeImplementationUse: true
        )
        guard UInt64(vatData.count) <= UDFSpec.maxVATFileSize else {
            throw BurnEngineError.burnFailed("VAT 表体积超过 Windows 16 MiB 上限。")
        }

        // Write external VAT data blocks if VAT exceeds inline File Entry capacity (2048 - 176 = 1872 bytes)
        let maxVATInline = UDFSpec.maxInlineAllocationDescriptorBytes(extended: false)
        let vatFitsInline = vatData.count <= maxVATInline
        var vatDataStartPBN: UInt32 = 0
        var vatDataBlocks: UInt64 = 0
        if !vatFitsInline {
            vatDataStartPBN = try currentPBN()
            let sectors = (vatData.count + UDFSpec.sectorSize - 1) / UDFSpec.sectorSize
            var padded = vatData
            if padded.count < sectors * UDFSpec.sectorSize {
                padded.append(Data(count: sectors * UDFSpec.sectorSize - padded.count))
            }
            try writer.writeRaw(padded)
            vatDataBlocks = UInt64(sectors)
        }

        // Pad with zero sectors BEFORE the VAT ICB so that total track length satisfies any minimum session length
        // (e.g. >= 320 sectors for CD-R/DVD/BD compatibility) AND is an exact multiple of `eccAlignmentBlocks`,
        // AND the VAT ICB itself lands on the VERY LAST SECTOR (`LRA`) of the track!
        guard (1...64).contains(eccAlignmentBlocks), minimumTotalBlocks <= UInt32.max else {
            throw BurnEngineError.burnFailed("UDF 镜像的块对齐或最小轨道长度无效。")
        }
        let align = eccAlignmentBlocks
        var neededAfterVAT = writer.sectorsWritten + 1
        if minimumTotalBlocks > neededAfterVAT {
            try writer.writeZeroSectors(count: Int(minimumTotalBlocks - neededAfterVAT))
            neededAfterVAT = writer.sectorsWritten + 1
        }
        let remainder = neededAfterVAT % align
        if remainder != 0 {
            let padSectors = Int(align - remainder)
            try writer.writeZeroSectors(count: padSectors)
        }

        let vatICBLBA = sessionStartLBA + writer.sectorsWritten
        let vatICBPBN = try currentPBN()
        // Per OSTA UDF 2.01 §2.2.11 (compatible with Windows UDF and macOS `newfs_udf`):
        // VAT ICB is a Tag 261 File Entry with FileType = 248 (0xF8), TagLocation = physical PBN in Partition 0!
        let vatADs: Data
        let vatADType: UDFSpec.AllocationDescriptorType
        if vatFitsInline {
            vatADs = vatData
            vatADType = .inlineData
        } else {
            vatADs = try UDFSpec.encodeShortADs(startingPBN: vatDataStartPBN, byteLength: UInt64(vatData.count))
            vatADType = .shortAD
        }
        guard vatADs.count <= maxVATInline else {
            throw BurnEngineError.burnFailed("VAT ICB 分配描述符超出单扇区上限。")
        }
        let vatICB = try UDFSpec.buildFileEntry(
            extended: false,
            tagLocation: vatICBPBN,
            fileType: .virtualAllocationTable,
            adType: vatADType,
            fileLinkCount: 0,
            informationLength: UInt64(vatData.count),
            logicalBlocksRecorded: vatDataBlocks,
            timestamp: timestamp,
            uniqueID: nextUniqueID,
            permissions: 0,
            allocationDescriptors: vatADs,
            serialNumber: serialNumber
        )
        try writer.writeSector(vatICB)
        return (vatICBLBA, vatICBPBN, opticalSectorSHA256(vatData))
    }

    private static func encodeFIDStream(
        entries: [(char: UInt8, icb: UDFSpec.LongAd, name: String?)],
        baseTagLocation: UInt32,
        serialNumber: UInt16
    ) throws -> Data {
        var stream = Data()
        for entry in entries {
            let sectorOffset = UInt64(stream.count / UDFSpec.sectorSize)
            guard let location = UInt32(exactly: UInt64(baseTagLocation) + sectorOffset) else {
                throw BurnEngineError.burnFailed("UDF 目录扇区地址超出范围。")
            }
            let fid = UDFSpec.buildFID(
                tagLocation: location,
                fileCharacteristics: entry.char,
                icb: entry.icb,
                name: entry.name,
                serialNumber: serialNumber
            )
            stream.append(fid)
        }
        return stream
    }

    private static func countLiveFilesAndDirs(_ root: UDFSessionReader.OverlayNode) -> (files: UInt32, dirs: UInt32) {
        var files: UInt32 = 0
        var dirs: UInt32 = 0
        func walk(_ node: UDFSessionReader.OverlayNode) {
            if node.isDirectory {
                dirs += 1
                for child in node.children { walk(child) }
            } else {
                files += 1
            }
        }
        walk(root)
        return (files, dirs)
    }

    private static func writeNodeFilePayload(
        _ node: UDFSessionReader.OverlayNode,
        to writer: SectorFileWriter
    ) throws -> (byteLength: UInt64, blocksWritten: UInt64) {
        if let inline = node.newInlinePayload {
            let len = UInt64(inline.count)
            guard !inline.isEmpty else { return (0, 0) }
            let blocks = (inline.count + UDFSpec.sectorSize - 1) / UDFSpec.sectorSize
            var padded = inline
            if padded.count < blocks * UDFSpec.sectorSize {
                padded.append(Data(count: blocks * UDFSpec.sectorSize - padded.count))
            }
            try writer.writeRaw(padded)
            return (len, UInt64(blocks))
        }
        if let url = node.newSourceURL {
            var fd: Int32 = -1
            while true {
                fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
                    guard let path else {
                        errno = EINVAL
                        return -1
                    }
                    return Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                }
                if fd >= 0 || errno != EINTR { break }
            }
            guard fd >= 0 else {
                throw BurnEngineError.burnFailed("无法打开源文件「\(url.lastPathComponent)」：\(String(cString: strerror(errno)))")
            }
            defer { Darwin.close(fd) }

            var st = stat()
            guard fstat(fd, &st) == 0 else {
                throw BurnEngineError.burnFailed("无法读取源文件状态「\(url.lastPathComponent)」：\(String(cString: strerror(errno)))")
            }
            guard (st.st_mode & S_IFMT) == S_IFREG else {
                throw BurnEngineError.burnFailed("源文件「\(url.lastPathComponent)」不是普通文件（已拒绝符号链接或特殊文件）。")
            }

            let version = try SourceFileVersion(st, source: url)
            try writer.checkSpace(for: UInt64(version.size))
            let chunkSize = 1024 * 1024
            var buf = Data(count: chunkSize)
            var totalBytes: UInt64 = 0
            while true {
                let n: ssize_t = buf.withUnsafeMutableBytes { raw -> ssize_t in
                    guard let base = raw.baseAddress else { return -1 }
                    return Darwin.read(fd, base, chunkSize)
                }
                if n > 0 {
                    guard totalBytes + UInt64(n) <= UInt64(version.size) else {
                        throw BurnEngineError.sourceChanged(url.lastPathComponent)
                    }
                    if n == chunkSize {
                        try writer.writeRaw(buf)
                    } else {
                        try writer.writeRaw(buf.subdata(in: 0..<Int(n)))
                    }
                    totalBytes += UInt64(n)
                } else if n == 0 {
                    break
                } else if errno == EINTR {
                    continue
                } else {
                    throw BurnEngineError.burnFailed("读取源文件「\(url.lastPathComponent)」失败：\(String(cString: strerror(errno)))")
                }
            }
            try version.check(source: url, descriptor: fd, bytesRead: totalBytes)
            if totalBytes == 0 { return (0, 0) }
            let rem = Int(totalBytes % UInt64(UDFSpec.sectorSize))
            if rem != 0 {
                try writer.writeRaw(Data(count: UDFSpec.sectorSize - rem))
            }
            let blocks = (totalBytes + UInt64(UDFSpec.sectorSize) - 1) / UInt64(UDFSpec.sectorSize)
            return (totalBytes, blocks)
        }
        throw BurnEngineError.burnFailed("待写入文件「\(node.name)」缺少有效的数据来源。")
    }
}

// MARK: - Atomic Sector-Aligned File Writer Helper

private final class SectorFileWriter {
    let url: URL
    private let tempURL: URL
    private let cancelHandle: OperationCancelHandle?
    private let maximumBytes: UInt64
    private var handle: FileHandle?
    private var committed: Bool = false
    private(set) var bytesWritten: UInt64 = 0

    var sectorsWritten: UInt64 {
        bytesWritten / UInt64(UDFSpec.sectorSize)
    }

    init(url: URL, maximumSectors: UInt64, cancelHandle: OperationCancelHandle?) throws {
        guard maximumSectors > 0, maximumSectors <= UInt64(UInt32.max) + 1 else {
            throw BurnEngineError.burnFailed("UDF 输出容量无效。")
        }
        self.cancelHandle = cancelHandle
        self.maximumBytes = maximumSectors * UInt64(UDFSpec.sectorSize)
        self.url = url
        let fm = FileManager.default
        var isExistingDir: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isExistingDir), isExistingDir.boolValue {
            throw BurnEngineError.burnFailed("输出路径已是目录，拒绝覆盖：\(url.path)")
        }
        let parentDir = url.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        let staging = parentDir.appendingPathComponent(".discdeck-udf-\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: staging.path, contents: nil) else {
            throw BurnEngineError.burnFailed("无法创建临时 UDF 镜像文件：\(staging.path)")
        }
        self.tempURL = staging
        do {
            self.handle = try FileHandle(forWritingTo: staging)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    deinit {
        close()
        if !committed {
            try? FileManager.default.removeItem(at: tempURL)
        }
    }

    func close() {
        try? handle?.close()
        handle = nil
    }

    func checkSpace(for bytes: UInt64 = 0) throws {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        guard bytesWritten <= maximumBytes, bytes <= maximumBytes - bytesWritten else {
            throw BurnEngineError.burnFailed("待写入内容超出光盘可用容量，已停止生成镜像。")
        }
    }

    func commit() throws {
        guard !committed else { return }
        try checkSpace()
        guard bytesWritten.isMultiple(of: UInt64(UDFSpec.sectorSize)) else {
            throw BurnEngineError.burnFailed("UDF 输出未按 2048 字节对齐。")
        }
        if let handle {
            try handle.synchronize()
            try handle.close()
            self.handle = nil
        }
        try checkSpace()
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: url)
        }
        committed = true
    }

    func writeSector(_ sector: Data) throws {
        guard sector.count == UDFSpec.sectorSize else { throw BurnEngineError.burnFailed("UDF 扇区长度错误。") }
        try checkSpace(for: UInt64(sector.count))
        guard let handle else { throw BurnEngineError.burnFailed("镜像输出句柄已关闭。") }
        try handle.write(contentsOf: sector)
        bytesWritten += UInt64(sector.count)
    }

    func writeZeroSectors(count: Int) throws {
        guard count >= 0, count <= UInt64(UInt32.max) + 1 else { throw BurnEngineError.burnFailed("UDF 填充长度错误。") }
        guard count > 0 else { return }
        try checkSpace(for: UInt64(count) * UInt64(UDFSpec.sectorSize))
        guard let handle else { throw BurnEngineError.burnFailed("镜像输出句柄已关闭。") }
        let chunkSectors = 256
        let zeroChunk = Data(count: chunkSectors * UDFSpec.sectorSize)
        var remaining = count
        while remaining > 0 {
            try checkSpace()
            let step = min(remaining, chunkSectors)
            if step == chunkSectors {
                try handle.write(contentsOf: zeroChunk)
            } else {
                try handle.write(contentsOf: Data(count: step * UDFSpec.sectorSize))
            }
            bytesWritten += UInt64(step * UDFSpec.sectorSize)
            remaining -= step
        }
    }

    func writeRaw(_ data: Data) throws {
        guard !data.isEmpty else { return }
        try checkSpace(for: UInt64(data.count))
        guard let handle else { throw BurnEngineError.burnFailed("镜像输出句柄已关闭。") }
        try handle.write(contentsOf: data)
        bytesWritten += UInt64(data.count)
    }

    func appendFileContents(from sourceURL: URL) throws {
        let src = try FileHandle(forReadingFrom: sourceURL)
        defer { try? src.close() }
        while true {
            guard let chunk = try src.read(upToCount: 1024 * 1024), !chunk.isEmpty else { break }
            try writeRaw(chunk)
        }
    }

    func patchSector(atIndex sectorIndex: UInt64, data: Data) throws {
        guard data.count == UDFSpec.sectorSize, sectorIndex < sectorsWritten else {
            throw BurnEngineError.burnFailed("UDF 扇区更新范围错误。")
        }
        try checkSpace()
        guard let handle else { throw BurnEngineError.burnFailed("镜像输出句柄已关闭。") }
        let savedOffset = bytesWritten
        try handle.seek(toOffset: sectorIndex * UInt64(UDFSpec.sectorSize))
        try handle.write(contentsOf: data)
        try handle.seek(toOffset: savedOffset)
    }
}
