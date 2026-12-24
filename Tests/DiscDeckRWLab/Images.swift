import DiscDeckCore
import Foundation

enum Profile: String { case minus = "dvd-rw", plus = "dvd+rw", cd = "cd-rw" }

/// Reuse the application's actual image builders. Every external tool gets file paths only.
struct Images {
    static let first = Data("首批内容".utf8)
    static let second = Data("第二批内容".utf8)
    struct Append {
        let firstImage: Data
        let next: UInt32
        let secondImage: Data
    }

    let archive: Data
    let append: Append?
    let overwrite: Overwrite

    init(root: URL, profile: Profile) async throws {
        let firstDir = root.appending(path: "first")
        try FileManager.default.createDirectory(at: firstDir, withIntermediateDirectories: true)
        try Self.first.write(to: firstDir.appending(path: "first.txt"))
        func image(_ preset: BurnPreset, _ name: String) async throws -> URL {
            let url = root.appending(path: name)
            _ = try await BurnEngine.createISO(from: firstDir, config: .init(volumeName: "RWLAB", preset: preset),
                                               destinationURL: url, cancelHandle: nil) { _ in }
            return url
        }
        archive = try Data(contentsOf: await image(.crossPlatformArchive, "archive.iso"))
        if profile != .plus {
            guard let tool = ToolchainDetector.detect().xorrisoPath else { throw LabError.invalid("需要 xorriso") }
            let dir = root.appending(path: "second")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Self.second.write(to: dir.appending(path: "second.txt"))
            let old = try await image(.crossPlatformAppendable, "old.iso")
            let data = try Data(contentsOf: old)
            let next = UInt32(data.count / MemoryDrive.size + 32)
            let merged = root.appending(path: "new.iso")
            try await BurnEngine.createMergedSessionImage(previousDeviceOrImage: old,
                offsets: .init(previousSessionStartLBA: 0, nextWritableLBA: UInt64(next)),
                volumeName: "MERGED", stagedDirectory: dir, outputISO: merged, xorrisoPath: tool)
            append = Append(firstImage: data, next: next, secondImage: try Data(contentsOf: merged))
        } else { append = nil }
        overwrite = try Overwrite(root: root, cd: profile == .cd)
    }

    func checkSequential(_ disc: VirtualDisc, in dir: URL) throws {
        func failedWrite(_ data: Data, at start: UInt32) throws {
            disc.drive.faults = [start + 16: .write]
            try expectFailure("sequential write over defect") { try disc.record(data, at: start) }
            try require(disc.state == .uncertain, "advanced after write failure")
            disc.drive.faults = [:]
            try disc.erase(.full)
        }
        try failedWrite(archive, at: 0)
        try disc.record(archive, at: 0)
        try require(disc.state == .finalized, "archive not closed")
        do { try disc.record(archive, at: 0); throw LabError.unexpected("closed disc accepted writes") }
        catch LabError.wrongState {}
        let file = dir.appending(path: "recorded.iso")
        try disc.drive.bytes.prefix(archive.count).write(to: file)
        let dest = dir.appending(path: "archive")
        try ISOSessionReader.extractAllEntries(from: file, sessionStartLBA: 0, to: dest)
        try require(Data(contentsOf: dest.appending(path: "first.txt")) == Self.first, "archive data")
        try disc.erase(.quick)
        try require(disc.state == .blank && disc.drive.bytes.starts(with: archive), "quick erase model")
        guard let append else { return }
        try disc.record(append.firstImage, at: 0, next: append.next)
        try failedWrite(append.secondImage, at: append.next)
        try disc.record(append.firstImage, at: 0, next: append.next)
        try disc.record(append.secondImage, at: append.next)
        let length = Int(append.next) * MemoryDrive.size + append.secondImage.count
        try disc.drive.bytes.prefix(length).write(to: file)
        let latest = dir.appending(path: "merged")
        try ISOSessionReader.extractAllEntries(from: file, sessionStartLBA: UInt64(append.next), to: latest)
        try require(Data(contentsOf: latest.appending(path: "first.txt")) == Self.first, "lost old session")
        try require(Data(contentsOf: latest.appending(path: "second.txt")) == Self.second, "lost new session")
    }
}

struct Overwrite {
    let plan: UDFOverwriteWritePlan
    let payload: Data
    let map: UDFSparingMap
    let packets: [UInt32]
    let payloadStart: Int

    init(root: URL, cd: Bool) throws {
        // Distinct bytes per sector make an off-by-one redirection detectable.
        var data = Data()
        for i in 0..<256 { data.append(Data(repeating: UInt8(i), count: MemoryDrive.size)) }
        payload = data
        let image = root.appending(path: "head.udf")
        plan = try UDFLiveSessionBuilder.buildOverwriteUDFPlan(volumeName: "RWLAB", totalBlocks: MemoryDrive.blocks,
            mutations: [.addOrReplaceData(relativePath: "payload.bin", data: data)],
            includeSparablePartition: true, eccAlignmentBlocks: cd ? 32 : 16, cdFixedPacket: cd, headOutputURL: image)
        guard let map = plan.sparing, map.tables.count == 2, map.spares.count >= 3,
              let range = try Data(contentsOf: image).range(of: data) else { throw LabError.invalid("UDF layout") }
        self.map = map
        payloadStart = range.lowerBound
        let bytes = MemoryDrive.size * Int(map.packetBlocks)
        let start = (range.lowerBound + bytes - 1) / bytes
        let end = range.upperBound / bytes
        guard end - start >= 2 else { throw LabError.invalid("no complete data packet") }
        packets = (start..<end).map { UInt32($0) * map.packetBlocks }
    }
}
