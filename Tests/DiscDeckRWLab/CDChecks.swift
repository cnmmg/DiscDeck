import DiscDeckCore
import Foundation

func checkCDAppend(_ disc: VirtualDisc, dir: URL) throws {
    let first = try UDFLiveSessionBuilder.buildInitialVATSession(volumeName: "CDLAB",
        mediaCapacityBlocks: MemoryDrive.blocks, mutations: [
            .addOrReplaceData(relativePath: "first.txt", data: Images.first),
            .addOrReplaceData(relativePath: "remove.txt", data: Images.second)
        ], eccAlignmentBlocks: 1, outputURL: dir.appending(path: "cd1.udf"))
    let next = first.lastRecordedLBA + 66
    try disc.record(Data(contentsOf: first.outputURL), at: 0, next: UInt32(next))
    let second = try UDFLiveSessionBuilder.buildIncrementalVATSession(previousBackend: disc,
        previousSessionStartLBA: 0, previousLastRecordedLBA: first.lastRecordedLBA, nextWritableLBA: next,
        mutations: [.rename(fromPath: "first.txt", toPath: "改名.txt"), .delete(relativePath: "remove.txt"),
                    .addOrReplaceData(relativePath: "second.txt", data: Images.second)],
        eccAlignmentBlocks: 1, outputURL: dir.appending(path: "cd2.udf"))
    try disc.record(Data(contentsOf: second.outputURL), at: UInt32(next))
    let out = dir.appending(path: "cd-vat")
    try UDFSessionReader.extractAllEntries(backend: disc, sessionStartLBA: next,
                                          lastRecordedLBA: second.lastRecordedLBA, to: out)
    try require(Set(FileManager.default.contentsOfDirectory(atPath: out.path)) == ["改名.txt", "second.txt"],
                "CD VAT stale directory")
    try require(Data(contentsOf: out.appending(path: "改名.txt")) == Images.first, "CD VAT rename")
    try require(Data(contentsOf: out.appending(path: "second.txt")) == Images.second, "CD VAT append")
    try disc.erase(.full)
}

/// Independent response fixture for a 32-sector, single-track CD-RW. No device handles.
private final class CDController: SCSIMMCTransport {
    enum Failure { case recorded, notRW, noFormat, wrongMode, rejectFormat, swapped, wrongTrack, wrongCapacity, flush }
    let memory = MemoryDrive()
    let failure: Failure?
    var selected = false
    var formatted = false
    var writes: [UInt32] = []
    var syncs = 0
    init(_ failure: Failure? = nil) { self.failure = failure }
    var hasExclusiveAccess: Bool { memory.hasExclusiveAccess }
    func isExclusiveAccessAvailable() -> Bool { true }
    func obtainExclusiveOnce() -> Int32 { memory.obtainExclusiveOnce() }
    func releaseExclusive() { memory.releaseExclusive() }
    func close() { memory.close() }

    func execCDB(_ cdb: [UInt8], direction: SCSIDataDirection, data: inout Data, timeoutMs: UInt32)
        -> (rc: Int32, ioReturn: Int32, transferred: UInt64, status: UInt32, sense: SCSISenseInfo) {
        let bad = (Int32(0), Int32(0), UInt64(0), UInt32(2), SCSISenseInfo(senseKey: 5, asc: 0x24, ascq: 0))
        let descriptor: [UInt8] = [0, 0, 32, 0, 0x40, 0, 0, 32]
        guard hasExclusiveAccess, let op = cdb.first else { return bad }
        switch op {
        case 0: break
        case 0x46: data[3] = 4; data[7] = failure == .notRW || (formatted && failure == .swapped) ? 9 : 10
        case 0x51:
            data[1] = 32
            data[2] = formatted || failure == .recorded ? 0x1E : 0x10
            data[4] = 1; data[5] = 1; data[6] = 1
        case 0x5A:
            data[1] = 20; data[8] = 5; data[9] = 12
            if selected {
                data[11] = 0x25; data[12] = 8; data[21] = failure == .wrongMode ? 16 : 32
            }
        case 0x55:
            guard direction == .write, data.count == 22, data[10] == 0, data[11] == 0x25,
                  data[12] == 8, data.suffix(4).elementsEqual([0,0,0,32]) else { return bad }
            selected = true
        case 0x23:
            guard selected else { return bad }
            data[3] = 16
            data.replaceSubrange(12..<20, with: descriptor)
            if failure == .noFormat { data[19] = 16 }
        case 0x04:
            guard selected, !formatted, direction == .write, cdb[1] == 0x11,
                  data.elementsEqual([0,2,0,8] + descriptor), failure != .rejectFormat else { return bad }
            formatted = true
            memory.fixedBlocks = 32
        case 0x52:
            guard formatted, cdb[5] == 1 else { return bad }
            data[1] = 34; data[2] = 1; data[3] = 1; data[6] = 0x31
            data[23] = failure == .wrongTrack ? 16 : 32
            data[26] = 32
        case 0x25:
            data[2] = failure == .wrongCapacity ? 30 : 31; data[3] = 255; data[6] = 8
        case 0x35:
            if failure == .flush { return bad }
            syncs += 1
        case 0x28, 0x2A:
            guard formatted else { return bad }
            if op == 0x2A { writes.append(cdb[2...5].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) }
            return memory.execCDB(cdb, direction: direction, data: &data, timeoutMs: timeoutMs)
        default: return bad
        }
        return (0,0,UInt64(data.count),0,.init(senseKey: 0, asc: 0, ascq: 0))
    }
}

func checkCDController(_ image: Overwrite, addresses: [UInt32], dir: URL, negative: Bool) throws {
    let map = image.map
    try require(map.packetBlocks == 32 && map.tables == [288, 7872] &&
                Set(image.packets) == image.plan.filePackets, "CD packet layout")
    func run(_ drive: CDController, payload: Data, identity: @escaping () throws -> Void = {}) throws {
        let fake = SCSIAuthoringDrive(registryEntryID: 0, vendor: "Lab", product: "CD", revision: "1", ioClass: "Mock")
        let session = SCSIMMCSession(drive: fake, transport: drive)
        defer { session.close() }
        try BurnEngine.executeRewritableFormatInLock(session: session,
            fingerprint: .init(expectedMediaType: "CD-RW", expectedIsBlank: true, expectedSampleSectors: [:]),
            verifyIdentity: identity, sanitizedLabel: "CDLAB",
            stagedMutations: [.addOrReplaceData(relativePath: "payload.bin", data: payload)],
            headURL: dir.appending(path: "cd-head.udf"), cancelHandle: nil) { _ in }
    }
    let drive = CDController()
    drive.memory.faults = [addresses[0]: .write, addresses[1]: .read, map.spares[0]: .write]
    try run(drive, payload: image.payload)
    try require(drive.syncs == 2 && drive.writes.last == 256 && drive.writes.contains(map.spares[2]), "CD commit")
    let file = dir.deletingLastPathComponent().appending(path: "cd-controller.udf")
    try drive.memory.bytes.write(to: file)
    let out = dir.appending(path: "cd-controller")
    try UDFSessionReader.extractAllEntries(from: file, to: out)
    try require(Data(contentsOf: out.appending(path: "payload.bin")) == image.payload, "CD controller content")
    guard negative else { return }

    // Normal control, transient failure, oversized input and a full-size sparse CD layout.
    let clean = CDController()
    try run(clean, payload: image.payload)
    try require(clean.syncs == 2 && !clean.writes.contains(where: map.spares.contains), "healthy CD used spares")
    let pristine = dir.appending(path: "clean.udf")
    try clean.memory.bytes.write(to: pristine)
    let cleanOut = dir.appending(path: "clean")
    try UDFSessionReader.extractAllEntries(from: pristine, to: cleanOut)
    try require(Data(contentsOf: cleanOut.appending(path: "payload.bin")) == image.payload, "clean CD content")
    let transient = CDController()
    transient.memory.faults[addresses[0]] = .write
    try run(transient, payload: image.payload) {
        if transient.writes.last == addresses[0] { transient.memory.faults = [:] }
    }
    try require(!transient.writes.contains(where: map.spares.contains), "transient error consumed spare")
    let oversized = CDController()
    try expectFailure("oversized CD") {
        try run(oversized, payload: Data(count: Int(MemoryDrive.blocks) * MemoryDrive.size))
    }
    try require(!oversized.formatted && oversized.writes.isEmpty, "format before capacity check")
    let large = try UDFLiveSessionBuilder.buildOverwriteUDFPlan(volumeName: "CDSIZE", totalBlocks: 288_000,
        includeSparablePartition: true, eccAlignmentBlocks: 32, cdFixedPacket: true,
        headOutputURL: dir.appending(path: "cd-size.udf"))
    try require(large.sparing?.spares.count == 64 && large.headBlocks % 32 == 0
                && large.tailExtents.last?.lba == 287_968, "large CD layout")
    try expectFailure("misaligned CD") {
        _ = try UDFLiveSessionBuilder.buildOverwriteUDFPlan(volumeName: "INVALID", totalBlocks: 288_001,
            includeSparablePartition: true, eccAlignmentBlocks: 32, cdFixedPacket: true,
            headOutputURL: dir.appending(path: "invalid.udf"))
    }
    for error: CDController.Failure in [.notRW, .recorded, .wrongMode, .noFormat, .rejectFormat, .swapped, .wrongTrack, .wrongCapacity, .flush] {
        let bad = CDController(error)
        try expectFailure("CD \(error)") { try run(bad, payload: image.payload) }
        try require(error == .flush ? !bad.writes.contains(256) : bad.writes.isEmpty, "unexpected CD write")
        if [.notRW, .recorded, .wrongMode, .noFormat, .rejectFormat].contains(error) {
            try require(!bad.formatted, "unexpected physical format")
        }
    }
    let swapped = CDController()
    try expectFailure("identity change") {
        try run(swapped, payload: image.payload) {
            if swapped.selected { throw BurnEngineError.mediaChanged }
        }
    }
    try require(!swapped.formatted, "identity check too late")
    for fault: MemoryDrive.Fault in [.disconnect, .changed, .short, .corrupt, .write] {
        let bad = CDController()
        bad.memory.faults[addresses[0]] = fault
        if fault == .write { for spare in map.spares { bad.memory.faults[spare] = .write } }
        try expectFailure("CD \(fault)") { try run(bad, payload: image.payload) }
        try require(!bad.writes.contains(256), "published failed volume")
    }
}
