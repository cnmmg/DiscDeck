import DiscDeckCore
import Foundation

enum LabError: Error {
    case invalid(String), wrongState, verify(UInt32), eraseFailed, unexpected(String)
}

func require(_ condition: Bool, _ why: String) throws {
    if !condition { throw LabError.unexpected(why) }
}

/// Only an in-memory medium. Never forwards commands to another transport.
final class MemoryDrive: SCSIMMCTransport {
    enum Fault { case write, read, corrupt, short, disconnect, changed }
    static let blocks: UInt32 = 8192
    static let size = UDFSpec.sectorSize
    private(set) var bytes = Data(count: Int(blocks) * size)
    var fixedBlocks: UInt32?
    var faults: [UInt32: Fault] = [:]
    private(set) var hasExclusiveAccess = false
    func isExclusiveAccessAvailable() -> Bool { true }
    func obtainExclusiveOnce() -> Int32 { hasExclusiveAccess = true; return 0 }
    func releaseExclusive() { hasExclusiveAccess = false }
    func close() { releaseExclusive() }

    // Quick erase invalidates the directory only. A full erase can fail part way.
    func clear(through end: UInt32) throws {
        guard end <= Self.blocks else { throw LabError.invalid("erase range") }
        bytes.resetBytes(in: 0..<Int(end) * Self.size)
    }

    func execCDB(_ cdb: [UInt8], direction: SCSIDataDirection, data: inout Data, timeoutMs: UInt32)
        -> (rc: Int32, ioReturn: Int32, transferred: UInt64, status: UInt32, sense: SCSISenseInfo) {
        let ok = SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0)
        let invalid = (Int32(0), Int32(0), UInt64(0), UInt32(2), SCSISenseInfo(senseKey: 5, asc: 0x21, ascq: 0))
        guard hasExclusiveAccess, cdb.count == 10 else { return invalid }
        let write = cdb[0] == 0x2A
        guard (write && direction == .write) || (cdb[0] == 0x28 && direction == .read) else { return invalid }
        let start = cdb[2...5].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let count = UInt32(cdb[7]) << 8 | UInt32(cdb[8])
        guard count > 0, start < Self.blocks, count <= Self.blocks - start,
              data.count == Int(count) * Self.size else { return invalid }
        if write, let fixedBlocks, !start.isMultiple(of: fixedBlocks) || count != fixedBlocks { return invalid }
        let offset = Int(start) * Self.size
        let range = offset..<(offset + data.count)
        for lba in start..<(start + count) {
            switch faults[lba] {
            case .disconnect: return (-1, -1, 0, 0, ok)
            case .changed: return (0, 0, 0, 2, .init(senseKey: 6, asc: 0x28, ascq: 0))
            case .short: return (0, 0, UInt64(data.count - 1), 0, ok)
            case .write where write: return (0, 0, 0, 2, .init(senseKey: 3, asc: 0x0C, ascq: 0))
            case .read where !write: return (0, 0, 0, 2, .init(senseKey: 3, asc: 0x11, ascq: 0))
            default: break
            }
        }
        if write {
            bytes.replaceSubrange(range, with: data)
            for lba in start..<(start + count) where faults[lba] == .corrupt {
                bytes[Int(lba) * Self.size] ^= 1
            }
        } else {
            data = bytes.subdata(in: range)
        }
        return (0, 0, UInt64(data.count), 0, ok)
    }
}

/// A verified transition is the only way to advance the simulated recording position.
final class VirtualDisc: UDFBlockReadable {
    enum State: Equatable { case blank, appendable(UInt32), finalized, formatted, uncertain }
    enum Erase { case quick, full }
    private(set) var state = State.blank
    let drive = MemoryDrive()
    private let session: SCSIMMCSession
    let sectorSize = MemoryDrive.size
    var totalSectorsIfRegularFile: UInt64? { UInt64(MemoryDrive.blocks) }

    init() throws {
        let fake = SCSIAuthoringDrive(registryEntryID: 0, vendor: "Lab", product: "Memory", revision: "1", ioClass: "Mock")
        session = SCSIMMCSession(drive: fake, transport: drive)
        try session.obtainExclusiveAccess()
    }

    func erase(_ mode: Erase, stopAt: UInt32? = nil) throws {
        if state == .uncertain && mode == .quick { throw LabError.wrongState }
        state = .uncertain
        if mode == .full { try drive.clear(through: stopAt ?? MemoryDrive.blocks) }
        if stopAt != nil { throw LabError.eraseFailed }
        drive.fixedBlocks = nil
        state = .blank
    }

    func readAlignedSectors(lba: UInt64, count: Int) throws -> Data {
        guard let start = UInt32(exactly: lba), let blocks = UInt16(exactly: count),
              start < MemoryDrive.blocks, UInt32(blocks) <= MemoryDrive.blocks - start else {
            throw LabError.invalid("read range")
        }
        return try session.readSectors(startLBA: start, sectorCount: blocks)
    }

    private func write(_ data: Data, at lba: UInt32) throws {
        try session.writeSectors(startLBA: lba, data: data, chunkSectors: Int(drive.fixedBlocks ?? 16))
        let readback = try readAlignedSectors(lba: UInt64(lba), count: data.count / sectorSize)
        guard readback == data else { throw LabError.verify(lba) }
    }

    func record(_ image: Data, at start: UInt32, next: UInt32? = nil) throws {
        guard (state == .blank && start == 0) || state == .appendable(start) else { throw LabError.wrongState }
        let end = UInt64(start) + UInt64(image.count / sectorSize)
        guard !image.isEmpty, image.count % sectorSize == 0, end <= UInt64(MemoryDrive.blocks),
              next.map({ UInt64($0) >= end && $0 < MemoryDrive.blocks }) ?? true else {
            throw LabError.invalid("recording geometry")
        }
        state = .uncertain
        try write(image, at: start)
        state = next.map(State.appendable) ?? .finalized
    }

    func format(_ plan: UDFOverwriteWritePlan) throws {
        guard state == .blank, plan.totalBlocks == MemoryDrive.blocks else { throw LabError.wrongState }
        state = .uncertain
        drive.fixedBlocks = plan.sparing?.packetBlocks
        try write(Data(contentsOf: plan.headImageURL), at: 0)
        for extent in plan.tailExtents { try write(extent.data, at: extent.lba) }
        state = .formatted
    }

    // Only deterministic simulator defects are eligible. A real medium error would
    // first require localization and corroboration. Never swallow bus or timing faults.
    private func copyPacket(_ data: Data, to lba: UInt32) throws -> Bool {
        do {
            try write(data, at: lba)
            return true
        } catch SCSIMMCError.commandFailed(let opcode, 0, 2, let sense)
            where sense.senseKey == 3 && sense.ascq == 0 &&
                  ((opcode == 0x2A && sense.asc == 0x0C) || (opcode == 0x28 && sense.asc == 0x11)) {
            return false
        }
    }

    func replaceFailingPacket(_ packet: Data, at lba: UInt32, map: inout UDFSparingMap) throws -> UInt32 {
        guard state == .formatted, map.partition.contains(lba), lba % map.packetBlocks == 0,
              packet.count == Int(map.packetBlocks) * sectorSize else { throw LabError.wrongState }
        state = .uncertain
        guard try !copyPacket(packet, to: lba) else { throw LabError.unexpected("fault did not fire") }
        var pending = map
        let spare = try pending.relocate(packet: lba) { try copyPacket(packet, to: $0) }
        // Publish secondary first. Preserve the rest of each aligned packet.
        for table in pending.encodedTables().reversed() {
            var block = try readAlignedSectors(lba: UInt64(table.lba), count: Int(map.packetBlocks))
            block.replaceSubrange(0..<table.data.count, with: table.data)
            try write(block, at: table.lba)
        }
        map = pending
        state = .formatted
        return spare
    }
}
