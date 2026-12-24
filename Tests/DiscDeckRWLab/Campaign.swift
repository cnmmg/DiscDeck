import CryptoKit
import DiscDeckCore
import Foundation

func expectFailure(_ name: String, _ body: () throws -> Void) throws {
    do { try body() } catch { return }
    throw LabError.unexpected("accepted \(name)")
}

extension Overwrite {
    func exercise(_ disc: VirtualDisc, addresses: [UInt32], dir: URL) throws -> (spares: [UInt32], hash: String, fsck: String) {
        let drive = disc.drive
        try disc.format(plan)
        func extract(_ name: String) throws -> Data {
            let dest = dir.appending(path: name)
            try UDFSessionReader.extractAllEntries(backend: disc, to: dest)
            return try Data(contentsOf: dest.appending(path: "payload.bin"))
        }
        try require(extract("before") == payload, "baseline")
        let before = try systemCheck(drive, dir: dir, stage: "before")
        var updated = payload
        var active = map
        var spares: [UInt32] = []
        drive.faults = [map.spares[0]: .write]
        for (index, address) in addresses.enumerated() {
            // Take a complete replacement packet from the staged file, never from failed media.
            let start = Int(address) * MemoryDrive.size - payloadStart
            updated[start] ^= 0xFF
            let packet = updated.subdata(in: start..<(start + Int(map.packetBlocks) * MemoryDrive.size))
            drive.faults[address + 1] = .read
            if index == 0 { drive.faults[address + 2] = .write }
            try expectFailure("unmapped defect") { _ = try extract("damaged-\(index)") }
            let spare = try disc.replaceFailingPacket(packet, at: address, map: &active)
            try require(spare == map.spares[index + 1], "bad spare reused")
            spares.append(spare)
        }
        for table in active.encodedTables() {
            let block = try disc.readAlignedSectors(lba: UInt64(table.lba), count: 1)
            try require(block == table.data, "table mismatch")
        }
        let lba = addresses[0]
        try expectFailure("raw source readable") { _ = try disc.readAlignedSectors(lba: UInt64(lba + 1), count: 1) }
        let recovered = try extract("recovered")
        try require(recovered == updated, "remapped data")
        let after = try systemCheck(drive, dir: dir, stage: "after")
        if after != "passed" {
            try require(Data(contentsOf: dir.appending(path: "fsck-before.log")) ==
                        Data(contentsOf: dir.appending(path: "fsck-after.log")), "new fsck_udf diagnostic")
        }
        try require(before == after, "fsck_udf result changed after relocation")
        drive.faults[map.tables[0]] = .read
        try require(extract("secondary") == updated, "secondary table")
        drive.faults[map.tables[1]] = .read
        try expectFailure("two unreadable tables") { _ = try extract("lost") }

        try checkFailurePaths(disc, lba: lba)
        return (spares, SHA256.hash(data: recovered).map { String(format: "%02x", $0) }.joined(), after)
    }

    private func systemCheck(_ drive: MemoryDrive, dir: URL, stage: String) throws -> String {
        let image = dir.deletingLastPathComponent().appending(path: "remapped.udf")
        try drive.bytes.write(to: image)
        let check = try SubprocessTracker.shared.runSync(executablePath: "/sbin/fsck_udf",
            arguments: ["-n", "-b", "2048", image.path], timeoutSeconds: 30)
        let output = check.stdout + check.stderr
        try output.write(to: dir.appending(path: "fsck-\(stage).log"))
        if check.terminationStatus == 0 { return "passed" }
        let diagnostic = String(decoding: output, as: UTF8.self)
        guard check.terminationStatus == 1 && diagnostic.contains("Unknown partition type for now") else {
            throw LabError.unexpected(diagnostic)
        }
        return "unverified-unknown-partition"
    }

    private func checkFailurePaths(_ disc: VirtualDisc, lba: UInt32) throws {
        let drive = disc.drive
        let packet = Data(repeating: 0xAE, count: Int(map.packetBlocks) * MemoryDrive.size)
        // Start independent failures from a fresh image on the same virtual medium.
        func abort(_ faults: [UInt32: MemoryDrive.Fault], _ check: (Error) -> Bool) throws {
            drive.faults = [:]
            try disc.erase(.full)
            try disc.format(plan)
            drive.faults = faults
            var candidate = map
            do {
                _ = try disc.replaceFailingPacket(packet, at: lba, map: &candidate)
                throw LabError.unexpected("fault ignored")
            } catch {
                try require(check(error) && disc.state == .uncertain, "wrong recovery: \(error)")
            }
            try require(candidate.encodedTables()[0].data == map.encodedTables()[0].data, "map published")
        }
        try abort([lba: .write, map.spares[0]: .disconnect]) { $0 is SCSIMMCError }
        try abort([lba: .changed]) { $0 is SCSIMMCError }
        try abort([lba: .short]) { if case SCSIMMCError.shortTransfer = $0 { true } else { false } }
        try abort([lba: .corrupt]) { if case LabError.verify = $0 { true } else { false } }
        try abort([lba: .write, map.tables[0]: .write]) { $0 is SCSIMMCError }
        let allBad = Dictionary(uniqueKeysWithValues: (map.spares + [lba]).map { ($0, MemoryDrive.Fault.write) })
        try abort(allBad) { if case UDFSparingMap.Failure.exhausted = $0 { true } else { false } }
        for bad in [256, lba] {
            try disc.erase(.full)
            drive.faults = [bad: .write]
            try expectFailure("format-time defect") { try disc.format(plan) }
            try require(disc.state == .uncertain, "format failure")
        }
        drive.faults = [:]
    }
}

@main
struct Campaign {
    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("RWLab failed: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() async throws {
        var profile = Profile.minus
        var cycles = 1
        var seed = 0
        var args = CommandLine.arguments.dropFirst().makeIterator()
        while let key = args.next() {
            let value = args.next() ?? ""
            if key == "--profile", let choice = Profile(rawValue: value) { profile = choice }
            else if key == "--cycles", let count = Int(value), (1...100).contains(count) { cycles = count }
            else if key == "--seed", let number = UInt32(value) { seed = Int(number) }
            else { throw LabError.invalid("--profile dvd-rw|dvd+rw|cd-rw --cycles 1...100 --seed UInt32") }
        }
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "artifacts/checks/rw-foundation/\(UUID())")
        print("offline \(profile.rawValue) seed=\(seed) cycles=\(cycles) \(root.path)")
        let images = try await Images(root: root, profile: profile)
        let disc = try VirtualDisc()
        let report = root.appending(path: "results.jsonl")
        try Data().write(to: report)
        let file = try FileHandle(forWritingTo: report)
        defer { try? file.close() }
        for i in 0..<cycles {
            let dir = root.appending(path: "cycle-\(i + 1)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            var row: [String: Any] = ["cycle": i + 1, "seed": seed, "profile": profile.rawValue, "offline": true]
            do {
                try images.checkSequential(disc, in: dir)
                row["archive"] = "passed"
                row["append"] = images.append == nil ? "skipped" : "passed"
                try expectFailure("interrupted erase") { try disc.erase(.full, stopAt: 20) }
                try require(disc.state == .uncertain && disc.drive.bytes.prefix(20 * MemoryDrive.size).allSatisfy { $0 == 0 }
                            && disc.drive.bytes.contains { $0 != 0 }, "interrupted erase")
                try expectFailure("quick after failure") { try disc.erase(.quick) }
                try expectFailure("write after failure") { try disc.record(images.archive, at: 0) }
                try disc.erase(.full)
                try require(disc.state == .blank && disc.drive.bytes == Data(count: disc.drive.bytes.count), "full erase")
                row["erase"] = "passed"
                let udf = images.overwrite
                if profile == .cd {
                    try checkCDAppend(disc, dir: dir)
                    row["vat"] = "passed"
                }
                row["packetBlocks"] = udf.map.packetBlocks
                let addresses = [0, 1].map { udf.packets[(seed + i + $0) % udf.packets.count] }
                row["packetLBAs"] = addresses
                let result = try udf.exercise(disc, addresses: addresses, dir: dir)
                row["spareLBAs"] = result.spares
                row["sha256"] = result.hash
                row["fsck_udf"] = result.fsck
                row["udf"] = "passed"
                try disc.erase(.full)
                if profile == .cd {
                    try checkCDController(udf, addresses: addresses, dir: dir, negative: i == 0)
                    row["cdController"] = "passed"
                }
                row["status"] = "simulation-passed"
            } catch {
                row["status"] = "failed"
                row["error"] = String(describing: error)
                try log(row, to: file)
                throw error
            }
            try log(row, to: file)
        }
    }

    static func log(_ row: [String: Any], to file: FileHandle) throws {
        var data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
        data.append(10)
        try file.write(contentsOf: data)
        print(String(decoding: data, as: UTF8.self), terminator: "")
    }
}
