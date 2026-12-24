import Foundation

/// Geometry and in-memory updates for a newly constructed UDF sparable partition.
/// Original locations are partition-relative. Replacement locations are disc-relative.
/// The caller owns I/O and publication of both tables. No discovery or device access here.
package struct UDFSparingMap: Sendable {
    package enum Failure: Error { case invalidPacket, alreadyMapped, exhausted }
    package let packetBlocks: UInt32
    package let partition: Range<UInt32>
    package let tables: [UInt32]
    package let spares: [UInt32]
    private let serial: UInt16
    private var entries: [UInt32: UInt32] = [:] // spare LBA -> original LBN or unusable marker
    private var sequence: UInt32 = 0

    init(packetBlocks: UInt32, partition: Range<UInt32>, tables: [UInt32], spares: [UInt32], serial: UInt16) {
        self.packetBlocks = packetBlocks
        self.partition = partition
        self.tables = tables
        self.spares = spares
        self.serial = serial
    }

    /// Only for a newly failed packet whose entire original payload is available.
    /// false retires a confirmed bad spare. Any ambiguous I/O error must throw.
    package mutating func relocate(packet: UInt32, verifyCopy: (UInt32) throws -> Bool) throws -> UInt32 {
        guard partition.contains(packet), packet % packetBlocks == 0,
              partition.upperBound - packet >= packetBlocks else { throw Failure.invalidPacket }
        let original = packet - partition.lowerBound
        guard !entries.values.contains(original) else { throw Failure.alreadyMapped }
        for spare in spares where entries[spare] == nil {
            let verified = try verifyCopy(spare)
            entries[spare] = verified ? original : 0xFFFF_FFF0
            sequence += 1
            if verified { return spare }
        }
        throw Failure.exhausted
    }

    package func encodedTables() -> [(lba: UInt32, data: Data)] {
        let rows = spares.map { (entries[$0] ?? UInt32.max, $0) }.sorted { $0 < $1 }
        return tables.map { lba in
            (lba, UDFSpec.buildSparingTable(location: lba, entries: rows, sequence: sequence,
                                             udfRevision: UDFSpec.revision201, serialNumber: serial))
        }
    }
}

extension UDFSpec {
    static func streamICB(_ block: UInt32) -> LongAd {
        LongAd(byteLength: UInt32(sectorSize), location: LBAddr(logicalBlockNumber: block, partitionReferenceNumber: 0))
    }

    // UDF §3.3.7.2. Both tables and all spare packets are outside the partition.
    // Never publish a freshly formatted volume with known in-partition defects.
    static func emptyDefectStream(at block: UInt32, timestamp: Date) throws -> Data {
        guard block < UInt32.max else { throw BurnEngineError.multiSessionOffsetsUnavailable }
        let parent = buildFID(tagLocation: block, fileCharacteristics: 0x0A, icb: streamICB(block), name: nil)
        let stream = buildFID(tagLocation: block, fileCharacteristics: 0x10, icb: streamICB(block + 1),
                              name: "*UDF Non-Allocatable Space")
        let directory = try buildFileEntry(extended: true, tagLocation: block, fileType: .streamDirectory,
            adType: .inlineData, fileLinkCount: 1, informationLength: UInt64(parent.count + stream.count),
            logicalBlocksRecorded: 0, timestamp: timestamp, uniqueID: 0, allocationDescriptors: parent + stream)
        return try directory + buildFileEntry(extended: true, tagLocation: block + 1, fileType: .randomAccessByteFile,
            adType: .shortAD, fileLinkCount: 1, informationLength: 0, logicalBlocksRecorded: 0,
            timestamp: timestamp, uniqueID: 0, allocationDescriptors: Data(), system: true)
    }
}
