import DiscDeckCore
import DiscRecording
import Foundation

extension DiscDeckSelfTest {
    static func testDescriptorBounds() throws {
        func reject(_ make: () throws -> Data) throws {
            do {
                _ = try make()
                throw AssertionFailure(description: "Expected invalid UDF descriptor to be rejected")
            } catch BurnEngineError.burnFailed {}
        }
        for count in [0, 1, 241, 512] {
            try reject {
                try UDFSpec.buildLVID(location: 1, timestamp: Date(), integrityType: 1, nextUniqueID: 2,
                                      freeSpaceTable: Array(repeating: 3, count: count),
                                      sizeTable: Array(repeating: 4, count: count < 2 ? count + 1 : count),
                                      numberOfFiles: 0, numberOfDirectories: 1)
            }
        }
        for extended in [false, true] {
            try reject {
                let length = UDFSpec.maxInlineAllocationDescriptorBytes(extended: extended) + 1
                return try UDFSpec.buildFileEntry(extended: extended, tagLocation: 0, fileType: .randomAccessByteFile,
                                                  adType: .inlineData, fileLinkCount: 1, informationLength: UInt64(length),
                                                  logicalBlocksRecorded: 0, timestamp: Date(), uniqueID: 1,
                                                  allocationDescriptors: Data(count: length))
            }
        }
        for length in [UInt64(2049), UInt64.max] {
            try reject { try UDFSpec.encodeLongADs(startingPBN: .max, byteLength: length) }
            try reject { try UDFSpec.encodeShortADs(startingPBN: .max, byteLength: length) }
        }
        try assertEqual(try UDFSpec.encodeLongADs(startingPBN: .max, byteLength: 2048).count, 16)
        try assertEqual(try UDFSpec.encodeShortADs(startingPBN: .max, byteLength: 2048).count, 8)
        for bits in Array(0...80) + [16_192, 16_193, 32_775] {
            let ranges: [Range<UInt32>] = [0..<0, 1..<4, 7..<9, 10..<14, 11..<17, 23..<32, 37..<68, 99..<16_189, 32_771..<40_000]
            let volume = UDFSpec.buildSpaceBitmap(tagLocation: 7, totalPartitionBlocks: UInt32(bits), allocatedRanges: ranges)
            var reference = Data(count: volume.count - 24)
            for bit in 0..<bits where !ranges.contains(where: { $0.contains(UInt32(bit)) }) {
                reference[bit / 8] |= 1 << (bit % 8)
            }
            try assertEqual(Data(volume.dropFirst(24)), reference, "bitmap size \(bits)")
            try assertTrue(UDFSpec.parseAndVerifyTag(volume, expectedLocation: 7) != nil)
        }
    }

    static func testSectorBounds() throws {
        func slice(_ data: Data) -> Data { (Data([0x12, 0x23]) + data).dropFirst(2) }
        let main = UDFSpec.ExtentAd(length: 16_384, location: 32)
        let anchor = UDFSpec.buildAVDP(location: 256, mainVDS: main, reserveVDS: .init(length: 16_384, location: 64))
        let tagged = slice(anchor)
        try assertEqual(tagged.startIndex, 2)
        try assertTrue(UDFSpec.parseAndVerifyTag(tagged, expectedLocation: 256) != nil)
        try assertTrue(OpticalFormatInspector.isValidECMA167DescriptorTag(tagged, expectedTagID: 2, expectedLBA: 256))
        try assertEqual(UDFSpec.readExtentAd(tagged, 16), main)
        for length in [0, 1, 15, 16, 23, 24, 511] {
            let partial = tagged.prefix(length)
            try assertTrue(UDFSpec.parseAndVerifyTag(partial) == nil)
            try assertTrue(!OpticalFormatInspector.isValidECMA167DescriptorTag(partial, expectedTagID: 2, expectedLBA: 256))
        }
        for name in ["Café", "资料😀"] {
            let label = slice(UDFSpec.encodeDString(name, length: 32))
            try assertEqual(UDFSpec.decodeDString(label, offset: 0, length: 32), name)
        }
        var bytes = slice(Data(count: 16))
        UDFSpec.writeUInt64LE(&bytes, 8, 0x9876543210ABCDEF)
        try assertEqual(UDFSpec.readUInt64LE(bytes, 8), 0x9876543210ABCDEF)
        let before = bytes
        for offset in [Int.min, -1, 9, Int.max] {
            UDFSpec.writeUInt64LE(&bytes, offset, 0)
            UDFSpec.writeExtentAd(&bytes, offset, main)
            UDFSpec.writeShortAd(&bytes, offset, .init(rawLength: 2, position: 5))
            UDFSpec.writeLongAd(&bytes, offset, .init(rawLength: 3, location: .init(logicalBlockNumber: 4, partitionReferenceNumber: 5)))
            try assertEqual(UDFSpec.readUInt64LE(bytes, offset), 0)
            try assertEqual(UDFSpec.readExtentAd(bytes, offset).length, 0)
            try assertEqual(UDFSpec.readShortAd(bytes, offset).rawLength, 0)
            try assertEqual(UDFSpec.readLongAd(bytes, offset).rawLength, 0)
            try assertEqual(UDFSpec.decodeDString(bytes, offset: offset, length: 8), "")
            try assertTrue(UDFSpec.parseAndVerifyTag(bytes, at: offset) == nil)
        }
        try assertEqual(bytes, before)
        var iso = Data(count: 20 * 2048)
        for (index, type) in [(16, UInt8(1)), (17, UInt8(255))] {
            let start = index * 2048
            iso[start] = type
            iso.replaceSubrange((start + 1)..<(start + 6), with: "CD001".utf8)
        }
        try assertTrue(OpticalFormatInspector.inspect(data: slice(iso)).hasISO9660)
        for length in [0, 1, 1025, 2048, 16 * 2048 + 127, 16 * 2048 + 128, iso.count - 1, iso.count] {
            let partial = iso.prefix(length)
            try assertEqual(OpticalFormatInspector.inspect(data: slice(partial)), OpticalFormatInspector.inspect(data: partial))
        }
        try assertTrue(OpticalFormatInspector.inspect(data: iso, sessionStartLBA: .max).inspectionError != nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try iso.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = try RawSectorReaderBackend(url: url)
        for (start, count) in [(UInt64.max, 2), (0, Int.max), (19, 2)] {
            do {
                _ = try backend.readAlignedSectors(lba: start, count: count)
                throw AssertionFailure(description: "Accepted impossible or truncated sectors")
            } catch BurnEngineError.commandFailed {}
        }
    }

    static func testMountedReadGuards() async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let src = work.appendingPathComponent("old-volume", isDirectory: true)
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let original = Data("original".utf8)
        let previous = work.appendingPathComponent("unchanged.iso")
        try original.write(to: previous)
        try Data("new".utf8).write(to: src.appendingPathComponent("sample.txt"))
        try assertTrue(HardwareScanner.mountedReadOnly(path: src.path, disk: nil) == nil)
        var capacity = statfs()
        try assertTrue(HardwareScanner.availableVolumeBytes(capacity) == nil)
        capacity.f_bsize = 2048
        capacity.f_blocks = 1024
        capacity.f_bavail = 100
        try assertEqual(HardwareScanner.availableVolumeBytes(capacity), 204_800)
        capacity.f_bavail = 0
        try assertEqual(HardwareScanner.availableVolumeBytes(capacity), 0)
        capacity.f_bavail = 1200
        try assertTrue(HardwareScanner.availableVolumeBytes(capacity) == nil)
        capacity.f_blocks = .max
        capacity.f_bavail = .max
        try assertTrue(HardwareScanner.availableVolumeBytes(capacity) == nil)
        var snapshot = MediaInfo(state: .present)
        snapshot.mountedAvailableBytes = 204_800
        try assertEqual(try JSONDecoder().decode(MediaInfo.self, from: JSONEncoder().encode(snapshot)).mountedAvailableBytes, 204_800)
        try assertTrue(HardwareScanner.matchesMount(source: "/dev/disk2", disk: "disk2"))
        try assertTrue(HardwareScanner.matchesMount(source: "/dev/disk2s1", disk: "disk2"))
        for path in ["/dev/disk21", "/dev/disk21s1", "/dev/disk2s", "/dev/disk2abc", "/dev/rdisk2"] {
            try assertTrue(!HardwareScanner.matchesMount(source: path, disk: "disk2"))
        }
        let stale = DriveInfo(id: "fixture", name: "Fixture", source: "IOKit",
                              media: MediaInfo(state: .present, bsdName: "fixture", registryEntryID: 1, volumePath: src.path))
        try assertTrue(!HardwareScanner.hasCurrentMount(stale))
        do {
            _ = try await BurnEngine.backupDiscToISO(drive: stale, destinationURL: previous) { _ in }
            throw AssertionFailure(description: "Accepted an unmounted directory")
        } catch BurnEngineError.mediaChanged {}
        do {
            _ = try await BurnEngine.backupDiscToISO(media: MediaInfo(state: .present, volumePath: src.path),
                rawURL: nil, afterRead: { throw BurnEngineError.driveDisconnected }, destinationURL: previous) { _ in }
            throw AssertionFailure(description: "Backup succeeded despite loss of drive")
        } catch BurnEngineError.driveDisconnected {}
        try assertEqual(try Data(contentsOf: previous), original)
        try assertTrue(DriveIOGate.shared.activeKind(for: stale.id) == nil)
    }

    static func testNativeSnapshot() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let src = work.appendingPathComponent("src", isDirectory: true)
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        func output() throws -> URL {
            let dir = work.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            return dir
        }
        let original = Data("需要写入的原始内容".utf8)
        let txt = src.appendingPathComponent("原件.txt")
        try original.write(to: txt)
        try Data([0]).write(to: src.appendingPathComponent(".DS_Store"))
        try fm.createSymbolicLink(atPath: src.appendingPathComponent("别名").path, withDestinationPath: "原件.txt")
        let folder = StagedItem(name: "数据", sourceURL: src, isDirectory: true, sizeBytes: UInt64(original.count))
        let virtual = StagedItem(name: "我的文件", isDirectory: true, sizeBytes: 0, children: [folder])
        let staged = try BurnSnapshot.stage([virtual], in: output(), suppressMacJunk: true, cancel: nil)
        guard let local = staged.first?.sourceURL?.appendingPathComponent("数据") else {
            throw AssertionFailure(description: "Missing snapshot")
        }
        try Data([0, 1]).write(to: txt)
        try assertEqual(try Data(contentsOf: local.appendingPathComponent("原件.txt")), original)
        try assertEqual(try fm.destinationOfSymbolicLink(atPath: local.appendingPathComponent("别名").path), "原件.txt")
        try assertTrue(!fm.fileExists(atPath: local.appendingPathComponent(".DS_Store").path))
        let tree = try BurnEngine.buildDRFolderTree(items: staged, volumeName: "TEST", preset: .crossPlatformArchive,
                                                    ignoreMacOSMetadata: true)
        try assertEqual(tree.children()?.count, 1)
        let cancel = OperationCancelHandle()
        cancel.cancel()
        let root = StagedItem(name: "self", sourceURL: work, isDirectory: true, sizeBytes: 0)
        let cases: [() throws -> Void] = [
            { try BurnSnapshot.stage([virtual], in: output(), suppressMacJunk: true, cancel: cancel) },
            { try BurnSnapshot.stage([folder], in: output(), suppressMacJunk: true, cancel: nil, maximumBytes: 1) },
            { try BurnSnapshot.stage([folder], in: output(), suppressMacJunk: true, cancel: nil, singleFileLimit: 1) },
            { try BurnSnapshot.stage([folder, folder], in: output(), suppressMacJunk: true, cancel: nil) },
            { try BurnSnapshot.stage([root], in: output(), suppressMacJunk: true, cancel: nil) }
        ]
        for (index, item) in cases.enumerated() {
            do { try item() }
            catch { continue }
            throw AssertionFailure(description: "Snapshot accepted invalid case \(index)")
        }
    }

    static func testImageSnapshot() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let source = work.appendingPathComponent("archive.iso")
        let bytes = Data(repeating: 0x5A, count: 512 * 1024 + 23)
        try bytes.write(to: source)
        let key = "io.github.cnmmg.discdeck.check"
        let tag: [UInt8] = [0x42, 0x47]
        try assertEqual(setxattr(source.path, key, tag, tag.count, 0, 0), 0)
        let original = try SourceFileVersion(source: source)
        for clone in [false, true] {
            let local = work.appendingPathComponent("\(clone).iso")
            let count = try BurnSnapshot.copyRegular(source, to: local, expected: original,
                                                     preserveAttributes: true, allowClone: clone, cancel: nil)
            try assertEqual(count, UInt64(bytes.count))
            try assertEqual(try Data(contentsOf: local), bytes)
            var read = [UInt8](repeating: 0, count: tag.count)
            try assertEqual(getxattr(local.path, key, &read, tag.count, 0, 0), tag.count)
            try assertEqual(read, tag)
            try Data([3]).write(to: local)
            try assertEqual(try Data(contentsOf: source), bytes)
        }
        try bytes.write(to: source, options: .atomic)
        do {
            try BurnSnapshot.copyRegular(source, to: work.appendingPathComponent("no.iso"), expected: original, cancel: nil)
            throw AssertionFailure(description: "Replaced source accepted")
        } catch BurnEngineError.sourceChanged {}
    }

    static func testLargeUDFDirectory() throws {
        let image = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: image) }
        let names = (0..<3_000).map { "文件-\($0).txt" }
        var mutations: [UDFLiveMutation] = names.map {
            .addOrReplaceData(relativePath: "影像/\($0)", data: Data([1, 2, 3]))
        }
        mutations += [
            .delete(relativePath: "影像/文件-1.txt"),
            .rename(fromPath: "影像/文件-2.txt", toPath: "影像/文件-2.TXT"),
            .moveWithoutReplacing(fromPath: "影像/文件-1500.txt", toPath: "转存/新.txt"),
            .rename(fromPath: "影像/文件-2900.txt", toPath: "影像/文件-2000.txt"),
            .addOrReplaceData(relativePath: "影像/文件-2999.TXT", data: Data([8])),
            .addOrReplaceData(relativePath: "影像/文件-1.txt", data: Data([9, 10]))
        ]
        let result = try UDFLiveSessionBuilder.buildInitialVATSession(volumeName: "OFFLINE",
            mediaCapacityBlocks: 100_000, mutations: mutations, outputURL: image)
        let files = try UDFSessionReader.listEntries(url: image, lastRecordedLBA: result.lastRecordedLBA,
                                                      directoryPath: "影像").entries
        var expected = Set(names)
        for n in [2, 1500, 2900, 2999] { expected.remove(names[n]) }
        expected.formUnion(["文件-2.TXT", "文件-2999.TXT"])
        try assertEqual(files.count, expected.count)
        for file in files {
            try assertTrue(expected.remove(file.name) != nil, "Unexpected name \(file.name)")
            try assertEqual(file.sizeBytes, file.name == names[1] ? 2 : file.name == "文件-2999.TXT" ? 1 : 3)
        }
        try assertTrue(expected.isEmpty)
        let moved = try UDFSessionReader.listEntries(url: image, lastRecordedLBA: result.lastRecordedLBA,
                                                      directoryPath: "转存").entries
        try assertEqual(moved.map(\.name), ["新.txt"])
    }

    static func testUDFOutputGuards() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: work) }
        let image = work.appendingPathComponent("keep.img")
        let saved = Data("original".utf8)
        try saved.write(to: image)
        let handle = OperationCancelHandle()
        handle.cancel()
        let tooDeep = Array(repeating: "folder", count: 64).joined(separator: "/")
        let oversized: [UDFLiveMutation] = [.addOrReplaceData(relativePath: "huge", data: Data(count: 4_194_304))]
        let cases: [() throws -> Void] = [
            { _ = try UDFLiveSessionBuilder.buildInitialVATSession(volumeName: "A", mediaCapacityBlocks: 4096,
                      outputURL: image, cancelHandle: handle) },
            { _ = try UDFLiveSessionBuilder.buildOverwriteUDFPlan(volumeName: "B", totalBlocks: 4096,
                      headOutputURL: image, cancelHandle: handle) },
            { _ = try UDFLiveSessionBuilder.buildInitialVATSession(volumeName: "C", mediaCapacityBlocks: 4096,
                      eccAlignmentBlocks: UInt64.max, outputURL: image) },
            { _ = try UDFLiveSessionBuilder.buildInitialVATSession(volumeName: "D", mediaCapacityBlocks: 4096,
                      mutations: [.createDirectory(relativePath: tooDeep)], outputURL: image) },
            { _ = try UDFLiveSessionBuilder.buildOverwriteUDFPlan(volumeName: "E", totalBlocks: 2048,
                      mutations: oversized, headOutputURL: image) },
            { _ = try UDFLiveSessionBuilder.buildInitialVATSession(volumeName: "F", mediaCapacityBlocks: 2048,
                      mutations: oversized, outputURL: image) }
        ]
        for (i, workItem) in cases.enumerated() {
            do { try workItem(); throw AssertionFailure(description: "Unprotected output \(i)") }
            catch BurnEngineError.cancelled where i < 2 {}
            catch BurnEngineError.burnFailed where i >= 2 {}
            try assertEqual(try Data(contentsOf: image), saved)
            try assertEqual(try fm.contentsOfDirectory(atPath: work.path), ["keep.img"])
        }
    }

    static func testRecordingLayouts() throws {
        guard let root = DRFolder.virtualFolder(withName: "OFFLINE"), let track = DRTrack(forRootFolder: root) else {
            throw AssertionFailure(description: "Could not create a local DRTrack")
        }
        try assertEqual(BurnEngine.layoutTracks(track)?.count, 1)
        try assertEqual(BurnEngine.layoutTracks([track, track])?.count, 2)
        try assertEqual(BurnEngine.layoutTracks([[track], [track, track]])?.count, 3)
        let invalid: [Any] = [[], [[]], [track, "bad"] as [Any], [track, [track]] as [Any], [[track], []],
                              [[[track]]], NSNull(), ["track": track]]
        for layout in invalid { try assertTrue(BurnEngine.layoutTracks(layout) == nil) }
    }

    @MainActor static func testRecordingLaunch() async throws {
        final class Steps: @unchecked Sendable {
            private let lock = NSLock()
            private var steps: [String] = []
            var values: [String] { lock.withLock { steps } }
            func add(_ step: String) { lock.withLock { steps.append(step) } }
        }
        for mode in ["early", "cancel", "disconnect", "error", "abort"] {
            let handle = OperationCancelHandle()
            let launch = RecordingLaunch()
            let steps = Steps()
            let proceed = DispatchSemaphore(value: 0)
            defer { proceed.signal() }
            if mode == "early" { handle.cancel() }
            launch.start(cancelHandle: handle, prepare: {
                steps.add(Thread.isMainThread ? "blocked-main" : "prepare")
                guard proceed.wait(timeout: .now() + 2) == .success else { throw BurnEngineError.operationTimedOut("test") }
                if mode == "error" { throw BurnEngineError.cannotIdentifyMedia }
            }, submit: {
                steps.add(Thread.isMainThread ? "blocked-main" : "submit")
            }, rejected: { error in
                switch error {
                case BurnEngineError.cancelled: steps.add("cancelled")
                case BurnEngineError.cannotIdentifyMedia: steps.add("unidentified")
                case BurnEngineError.driveDisconnected: steps.add("offline")
                default: steps.add("unexpected")
                }
            })
            for _ in 0..<200 where steps.values.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
            if mode == "early" { try assertEqual(steps.values, ["cancelled"]); continue }
            try assertEqual(steps.values, ["prepare"])
            if mode == "cancel" { handle.cancel() }
            if mode == "disconnect" { launch.preventSubmission(.driveDisconnected) }
            proceed.signal()
            for _ in 0..<200 where steps.values.count < 2 { try await Task.sleep(for: .milliseconds(2)) }
            switch mode {
            case "cancel": try assertEqual(steps.values, ["prepare", "cancelled"])
            case "disconnect": try assertEqual(steps.values, ["prepare", "offline"])
            case "error": try assertEqual(steps.values, ["prepare", "unidentified"])
            default:
                try assertTrue(launch.submitted && handle.hasBegunMediaOperation)
                try assertTrue(!handle.cancelPreparation() && !handle.isCancelled)
                launch.abort { steps.add(Thread.isMainThread ? "blocked-main" : "abort") }
                for _ in 0..<200 where steps.values.count < 3 { try await Task.sleep(for: .milliseconds(2)) }
                try assertEqual(steps.values, ["prepare", "submit", "abort"])
            }
            launch.stop()
            try assertTrue(!launch.submitted)
            if mode != "abort" { try assertTrue(!handle.hasBegunMediaOperation) }
        }
    }

    static func testConcurrentProducerReads() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: false)
        defer { try? FileManager.default.removeItem(at: file) }
        var bytes = Data()
        for sector in 0..<64 { bytes.append(Data(repeating: UInt8(sector), count: 2_048)) }
        try bytes.write(to: file)
        let producer = try ISOFileTrackProducer(fileURL: file, isDVDOrNewer: true)
        try assertTrue(producer.prepare(nil, for: nil, toMedia: nil))
        defer { producer.cleanupTrack(afterBurn: nil) }
        final class Errors: @unchecked Sendable {
            let lock = NSLock()
            var count = 0
            func note() { lock.withLock { count += 1 } }
        }
        let errors = Errors()
        DispatchQueue.concurrentPerform(iterations: 2_048) { i in
            let sector = (i * 17) % 64
            var buffer = [CChar](repeating: 0, count: 2_048)
            var flags: UInt32 = 0
            let n = producer.produceData(for: nil, intoBuffer: &buffer, length: 2048, atAddress: UInt64(sector * 2_048),
                                         blockSize: 2048, ioFlags: &flags)
            if n != 2_048 || !buffer.allSatisfy({ $0 == CChar(sector) }) { errors.note() }
        }
        try assertEqual(errors.count, 0, "Track callbacks must not share a mutable file position")
        try assertEqual(producer.totalBytesProduced, 2_048 * 2_048)
        producer.cleanupTrack(afterBurn: nil)
        try bytes.write(to: file, options: .atomic)
        try assertTrue(!producer.prepareTrack(forVerification: nil), "Verification accepted a replacement image")
    }

    static func testDiskBindingsAndLateCallbacks() throws {
        let binding = try OpticalDiskBinding(name: "disk21", driveID: 11, mediaID: 88)
        try assertTrue(binding.accepts(registered: 88, whole: 88, disk: 88, differentMedia: false))
        for changed: UInt64? in [nil, 0, 89] {
            try assertTrue(!binding.accepts(registered: changed, whole: 88, disk: 88, differentMedia: false))
            try assertTrue(!binding.accepts(registered: 88, whole: changed, disk: 88, differentMedia: false))
            try assertTrue(!binding.accepts(registered: 88, whole: 88, disk: changed, differentMedia: false))
        }
        try assertTrue(!binding.accepts(registered: 88, whole: 88, disk: 88, differentMedia: true))
        for name in ["", "disk", "disk-1", "disk1s2", "/dev/disk2"] {
            try assertTrue((try? OpticalDiskBinding(name: name, driveID: 11, mediaID: 88)) == nil)
        }
        weak var released: DiskRequest?
        var oldToken: UInt = 0
        do {
            let old = DiskRequest()
            oldToken = old.token
            released = old
            try assertTrue(!old.wait(seconds: 0))
        }
        try assertTrue(released == nil)
        let next = DiskRequest()
        DiskRequest.reply(token: oldToken, success: true)
        DiskRequest.reply(token: next.token, success: false)
        DiskRequest.reply(token: next.token, success: true)
        try assertTrue(!next.wait(seconds: 0.01))
        let ready = DiskRequest()
        DiskRequest.reply(token: ready.token, success: true)
        try assertTrue(ready.wait(seconds: 0.01))
    }

    static func testStagingTraversal() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([1, 2]).write(to: url)
        let leaf = StagedItem(name: "leaf", sourceURL: url, isDirectory: false, sizeBytes: 2)
        var tree = StagedItem(name: "parent", isDirectory: true, sizeBytes: 0, children: [leaf])
        let valid = try UDFLiveSessionBuilder.mutations(fromStagedItems: [tree])
        try assertEqual(valid.count, 2)
        let cancel = OperationCancelHandle()
        cancel.cancel()
        do {
            _ = try UDFLiveSessionBuilder.mutations(fromStagedItems: [tree], cancelHandle: cancel)
            throw AssertionFailure(description: "Ignored cancelled directory traversal")
        } catch BurnEngineError.cancelled {}
        for _ in 0..<65 { tree = StagedItem(name: "dir", isDirectory: true, sizeBytes: 0, children: [tree]) }
        for bad in [tree, StagedItem(name: "missing", isDirectory: false, sizeBytes: 1),
                    StagedItem(name: "changed", sourceURL: url, isDirectory: true, sizeBytes: 1)] {
            try assertTrue((try? UDFLiveSessionBuilder.mutations(fromStagedItems: [bad])) == nil)
        }
    }

    static func testUnreliableDriveValues() throws {
        func read(_ field: String, _ value: NSNumber) -> MediaInfo {
            HardwareScanner.readMedia(from: [
                DRDeviceMediaStateKey: DRDeviceMediaStateMediaPresent,
                DRDeviceMediaInfoKey: [DRDeviceMediaIsBlankKey: true, field: value]
            ])
        }
        for key in [DRDeviceMediaBlocksUsedKey, DRDeviceMediaBlocksFreeKey, DRDeviceMediaBlocksOverwritableKey,
                    DRDeviceMediaSessionCountKey, DRDeviceMediaTrackCountKey] {
            for value in [NSNumber(value: -1), NSNumber(value: UInt64.max), NSNumber(value: Double.nan),
                          NSNumber(value: 0.5), NSNumber(value: Double.infinity)] {
                let invalid = read(key, value)
                try assertTrue(invalid.state == .unknown && !invalid.isBlank && invalid.totalCapacityBytes == 0)
            }
        }
        try assertEqual(read(DRDeviceMediaBlocksFreeKey, 2_295_104).freeBytes, 2_295_104 * 2_048)
        try assertEqual(read(DRDeviceMediaTrackCountKey, 65_536).state, .unknown)
        let malformed = MediaInfo(state: .present, blocksUsed: .max, blocksFree: .max, blocksOverwritable: .max)
        try assertEqual(malformed.totalCapacityBytes, 0)
        let rates = [Double.nan, .infinity, .greatestFiniteMagnitude, -3, 0, 11_080]
        let caps = DriveCapabilities(supportedBurnSpeeds: rates)
        let drive = DriveInfo(id: "offline", name: "offline", capabilities: caps,
                              media: MediaInfo(state: .present, mediaClass: .dvd))
        try assertEqual(drive.burnSpeedOptions.map(\.speedKBps), [11_080])
        try assertEqual(HardwareScanner.burnSpeeds(from: [DRDeviceBurnSpeedsKey: rates.map(NSNumber.init(value:))]), [11_080])
        try assertEqual(BurnSpeedOption(speedKBps: Double.greatestFiniteMagnitude, mediaClass: .dvd).label, L10n.tr("common.unknown_speed"))
        try L10n.withLanguage("en") {
            try assertEqual(BurnSpeedOption(speedKBps: Double.greatestFiniteMagnitude, mediaClass: .dvd).label, "Unknown Speed")
        }
        try L10n.withLanguage("zh-Hans") {
            try assertEqual(BurnSpeedOption(speedKBps: Double.greatestFiniteMagnitude, mediaClass: .dvd).label, "未知速度")
        }
        let header = "Track 1 info:\ntrackStartAddress: 100\ntrackSize: 200\n"
        try assertEqual(HardwareScanner.parseDrutilTrackInfo(header).count, 1)
        for bad in ["trackStartAddress: 4294967296", "trackSize: 4294967296", "sessionNumber: 99999",
                    "trackNumber: 0", "trackSize: 18446744073709551616", "lastRecordedAddress: 4294967296 (valid)", header] {
            try assertTrue(HardwareScanner.parseDrutilTrackInfo(header + bad).isEmpty, bad)
        }
        let items = [StagedItem(name: "huge", isDirectory: false, sizeBytes: UInt64.max),
                     StagedItem(name: "extra", isDirectory: false, sizeBytes: 1)]
        let summary = StagingPlanner.summarize(items: items, targetCapacityBytes: 100, mediaClass: .dvd, isMultiSession: true)
        try assertTrue(summary.exceedsCapacity && summary.totalEstimatedBytes == .max && summary.payloadBytes == .max)
    }

    static func testMediaSelectionChanges() throws {
        var blank = MediaInfo(state: .present, mediaType: "DVD+RW", mediaClass: .dvd,
                              isBlank: true, isErasable: true, blocksFree: 2_295_104)
        func rejects(_ expected: MediaInfo, _ current: MediaInfo, required: Bool = true) throws {
            do { try BurnEngine.validateMediaSelection(expected: expected, current: current, requiresIdentity: required) }
            catch is BurnEngineError { return }
            throw AssertionFailure(description: "Unsafe media selection accepted")
        }
        try rejects(blank, blank)
        var bound = blank
        bound.registryEntryID = 123
        try rejects(blank, bound, required: false)
        try rejects(bound, blank, required: false)
        try BurnEngine.validateMediaSelection(expected: bound, current: bound, requiresIdentity: true)
        blank.registryEntryID = 0
        try rejects(blank, blank, required: false)
        blank.registryEntryID = 123
        blank.blocksFree -= 1
        try rejects(bound, blank)
        blank.blocksFree += 1
        blank.isErasable = false
        try rejects(bound, blank)
        let virgin = MediaInfo(state: .present, mediaType: "DVD-R", mediaClass: .dvd, isBlank: true)
        try BurnEngine.validateMediaSelection(expected: virgin, current: virgin, requiresIdentity: false)
    }

    static func testBatchNameAllocation() throws {
        var names = StagingPlanner.NameAllocator(existingNames: ["Report.PDF", "report 2.pdf", "REPORT 6.pdf", "Café"])
        try assertEqual(names.reserve("report.pdf"), "report 3.pdf")
        try assertEqual(names.reserve("CAFE\u{301}"), "CAFE\u{301} 2")
        try assertEqual(names.reserve("Report.PDF"), "Report 4.PDF")
        try assertEqual(names.reserve("report.pdf"), "report 5.pdf")
        try assertEqual(names.reserve("report.pdf"), "report 7.pdf")
        var seen = Set<String>()
        for _ in 0..<10_000 { try assertTrue(seen.insert(names.reserve("照片.jpg")).inserted) }
        try assertTrue(seen.contains("照片 10000.jpg"))
    }

    static func testRecordingLiveness() throws {
        var writer = RecordingLiveness(now: 1)
        try assertEqual(writer.observe(state: DRStatusStateTrackWrite, fraction: 0.2, valid: true, now: 2), .progress)
        try assertEqual(writer.observe(state: DRStatusStateTrackWrite, fraction: .infinity, valid: true, now: 10), .waiting)
        try assertEqual(writer.observe(state: DRStatusStateTrackWrite, fraction: 0, valid: true, now: 92), .warn)
        try assertEqual(writer.observe(state: DRStatusStateTrackWrite, fraction: 0.25, valid: true, now: 95), .progress)
        try assertEqual(writer.observe(state: DRStatusStateVerifying, fraction: 0, valid: true, now: 120), .progress)
        try assertEqual(writer.observe(state: DRStatusStateNone, fraction: nil, valid: true, now: 124), .waiting)
        try assertEqual(writer.observe(state: "", fraction: .nan, valid: true, now: 145), .warn)
        try assertEqual(writer.observe(state: "", fraction: nil, valid: true, now: 185), .uncertain)
        try assertEqual(writer.tick(now: 12_345), .waiting)
        try assertEqual(writer.observe(state: DRStatusStateDone, fraction: 1, valid: true, now: 12_350), .done)
        try assertEqual(writer.observe(state: DRStatusStateFailed, fraction: nil, valid: false, now: 12_355), .waiting)
        var erased = RecordingLiveness(now: 1, fullErase: true)
        try assertEqual(erased.observe(state: DRStatusStateErasing, fraction: nil, valid: true, now: 2), .progress)
        try assertEqual(erased.tick(now: 605), .warn)
        try assertEqual(erased.tick(now: 1_200), .waiting)
        try assertEqual(erased.tick(now: 1_802), .uncertain)
        try assertEqual(erased.observe(state: DRStatusStateFailed, fraction: nil, valid: true, now: 2_000), .failed)
        var connection = RecordingLiveness(now: 1)
        try assertEqual(connection.observe(state: DRStatusStateNone, fraction: nil, valid: true, now: 3), .waiting)
        try assertEqual(connection.observe(state: DRStatusStateTrackClose, fraction: 0.1, valid: true, now: 5), .progress)
        try assertEqual(connection.observe(state: "", fraction: nil, valid: false, now: 8), .disconnected)
        try assertEqual(connection.observe(state: DRStatusStateDone, fraction: 1, valid: true, now: 10), .waiting)
    }

    @MainActor static func testMissedRecordingNotification() async throws {
        let gate = DriveIOGate.shared
        for kind in [DriveIOGate.AccessKind.burn, .erase] {
            let drive = "fake-" + UUID().uuidString
            let lease = try gate.acquire(driveID: drive, kind: kind)
            gate.markStalled(driveID: drive, token: lease)
            try assertTrue(gate.hasPendingFirmware && gate.tryAcquire(driveID: drive, kind: .eject) == nil)
            var replies: [RecordingLiveness.Decision] = []
            let monitor = RecordingMonitor(query: {
                .init(status: [DRStatusStateKey: DRStatusStateDone], valid: true)
            }, deliver: { decision, _ in
                replies.append(decision)
                if decision == .done { gate.release(driveID: drive, token: lease) }
            })
            monitor.start()
            monitor.receive([DRStatusStateKey: DRStatusStatePreparing], valid: true)
            monitor.poll(force: true)
            for _ in 0..<100 where replies.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
            monitor.receive([DRStatusStateKey: DRStatusStateFailed], valid: true)
            monitor.stop()
            try assertEqual(replies, [.progress, .done])
            try assertTrue(!gate.hasPendingFirmware && gate.activeKind(for: drive) == nil)
        }
    }

    static func testReadWorkerProtocol() throws {
        typealias Worker = OpticalReadWorker
        let drive = DriveInfo(id: "A", name: "读盘", media: MediaInfo(state: .present,
            mediaType: "DVD+R", mediaClass: .dvd, blocksUsed: 800, sessionCount: 1, trackCount: 1,
            bsdName: "fixture", registryEntryID: 191, volumeName: "Archive"))
        var snap = OpticalSnapshot(drives: [drive])
        var discoveries = 0, reads = 0
        func reply(_ args: [String], currentID: UInt64? = 191) throws -> Data {
            try Worker.respond(to: args, discover: {
                discoveries += 1
                return snap
            }, read: { current, _ in
                reads += 1
                var media = current.media
                media.deepProbeCompleted = true
                media.existingFiles = [DiscFileEntry(name: "合同", relativePath: "合同", isDirectory: false, sizeBytes: 32)]
                return media
            }, identity: { _ in currentID })
        }
        func expect(_ failure: Worker.Failure, _ f: () throws -> Void) throws {
            do { try f() }
            catch let error as Worker.Failure { try assertEqual(error, failure); return }
            throw AssertionFailure(description: "Worker accepted invalid request or response")
        }
        try expect(.invalidResult) { _ = try reply(["erase"]) }
        try expect(.invalidResult) { _ = try reply(["devices", "extra"]) }
        try assertEqual(discoveries, 0)
        let data = try reply(["devices"])
        try assertEqual(try Worker.decodeSnapshot(data), snap)
        try assertEqual(reads, 0)
        try expect(.invalidResult) { _ = try Worker.decodeSnapshot(data.dropLast()) }
        try expect(.mediaChanged) {
            _ = try Worker.decodeMedia(reply(["disc", "A", "190"]), drive: drive, hasXorriso: true)
        }
        try assertEqual(reads, 0)
        try expect(.mediaChanged) {
            _ = try Worker.decodeMedia(reply(["disc", "A", "191"], currentID: nil), drive: drive, hasXorriso: false)
        }
        try expect(.mediaChanged) {
            _ = try Worker.decodeMedia(reply(["disc", "A", "191"], currentID: 192), drive: drive, hasXorriso: false)
        }
        let valid = try reply(["disc", "A", "191"])
        let media = try Worker.decodeMedia(valid, drive: drive, hasXorriso: false)
        try assertTrue(media.deepProbeCompleted && media.existingFiles.first?.name == "合同")
        var moved = drive
        moved.media.volumePath = "/fixture"
        try expect(.mediaChanged) { _ = try Worker.decodeMedia(valid, drive: moved, hasXorriso: false) }
        snap.drives[0].media.registryEntryID = nil
        try expect(.mediaChanged) {
            _ = try Worker.decodeMedia(reply(["disc", "A", "0"], currentID: 194), drive: snap.drives[0], hasXorriso: false)
        }
        snap.drives.append(drive)
        try expect(.invalidResult) { _ = try Worker.decodeSnapshot(reply(["devices"])) }
    }

    static func testReadWorkerProcess() async throws {
        typealias Worker = OpticalReadWorker
        let gate = DriveIOGate.shared
        let drive = "fixture-" + UUID().uuidString
        @Sendable func launch(_ path: String, _ args: [String], _ timeout: Double = 3,
                               cancel: OperationCancelHandle = OperationCancelHandle()) async throws -> Data {
            try await Worker.launch(executable: URL(fileURLWithPath: path), arguments: args, timeout: timeout,
                                    cancel: cancel, driveID: drive)
        }
        let value = try await launch("/bin/echo", ["ok"])
        try assertEqual(String(decoding: value, as: UTF8.self), "ok\n")
        try assertTrue(gate.activeKind(for: drive) == nil)
        for (executable, expected) in [("/usr/bin/false", Worker.Failure.unavailable),
                                       ("/usr/bin/true", .invalidResult), ("/bin/sleep", .timeout)] {
            do {
                _ = try await launch(executable, ["10"], executable == "/bin/sleep" ? 0.08 : 3)
                throw AssertionFailure(description: "Worker returned unexpectedly")
            } catch let error as Worker.Failure { try assertEqual(error, expected) }
            try assertTrue(gate.activeKind(for: drive) == nil)
        }
        do {
            _ = try await launch("/missing-discdeck-helper-\(UUID().uuidString)", [])
            throw AssertionFailure(description: "Missing helper launched")
        } catch is AssertionFailure { throw AssertionFailure(description: "Unexpected success") }
        catch { try assertTrue(gate.activeKind(for: drive) == nil) }
        let token = OperationCancelHandle()
        token.cancel()
        do {
            _ = try await launch("/bin/sleep", ["10"], cancel: token)
            throw AssertionFailure(description: "Ignored cancellation before launch")
        } catch is CancellationError {}
        try assertTrue(gate.activeKind(for: drive) == nil)
        let reader = Task { try await launch("/bin/sleep", ["10"], 5) }
        for _ in 0..<200 where gate.activeKind(for: drive) == nil || SubprocessTracker.shared.activeCount == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        try assertTrue(gate.activeKind(for: drive) == .probe)
        try assertTrue(gate.tryAcquire(driveID: drive, kind: .burn) == nil)
        reader.cancel()
        do {
            _ = try await reader.value
            throw AssertionFailure(description: "Ignored task cancellation")
        } catch is CancellationError {}
        try assertTrue(gate.activeKind(for: drive) == nil && SubprocessTracker.shared.activeCount == 0)
    }

    static func testProbeGenerations() throws {
        var tracker = PerDriveProbeTracker()
        let old = tracker.requestProbe(driveID: "A", bypassCache: false)!
        tracker.reset()
        try assertTrue(!tracker.completeProbe(old).shouldApplyResult, "A disconnected reader published after reset")
        let current = tracker.requestProbe(driveID: "A", bypassCache: false)!
        try assertTrue(tracker.requestProbe(driveID: "A", bypassCache: true) == nil)
        let stale = tracker.completeProbe(old)
        try assertTrue(!stale.shouldApplyResult && !stale.needsFollowUpBypassRescan && tracker.isInFlight(driveID: "A"))
        try assertTrue(tracker.completeProbe(current).needsFollowUpBypassRescan, "Old reader stole pending refresh")
        let last = tracker.requestProbe(driveID: "A", bypassCache: true)!
        try assertTrue(tracker.completeProbe(last).shouldApplyResult)
        try assertTrue(!tracker.completeProbe(last).shouldApplyResult, "Duplicate completion accepted")
    }

    static func testChangingSource() throws {
        let fm = FileManager.default
        guard let temp = realpath(fm.temporaryDirectory.path, nil) else { throw CocoaError(.fileReadUnknown) }
        defer { free(temp) }
        let base = URL(fileURLWithPath: String(cString: temp)).appendingPathComponent(UUID().uuidString)
        let root = base.appending(path: "target")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let keep = root.appending(path: "keep")
        let first = base.appending(path: "first")
        let file = base.appending(path: "moving.bin")
        try Data([42]).write(to: keep)
        try Data([1]).write(to: first)
        let data = Data(repeating: 65, count: 1024 * 1024)
        try data.write(to: file)
        var volume = stat()
        try assertEqual(stat(root.path, &volume), 0)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        var changed = false
        var failure: Error?
        do {
            _ = try MountedUDF.add([first, file], root: root.path, parent: "", device: volume.st_dev, checkDisc: {}, progress: { update in
                // Let the next throttled progress report arrive in the middle of the second file.
                if update.message == "first" || update.fractionCompleted ?? 0 < 0.01 {
                    Thread.sleep(forTimeInterval: 0.17)
                } else if !changed, let fraction = update.fractionCompleted, fraction < 1 {
                    do {
                        try handle.write(contentsOf: Data(repeating: 66, count: data.count))
                        try handle.synchronize()
                        changed = true
                    } catch { failure = error }
                }
            })
            throw AssertionFailure(description: "Import accepted a mixture of old and new bytes")
        } catch let error as AssertionFailure { throw error }
        catch {
            if let failure { throw failure }
            try assertTrue(changed, "Did not exercise a concurrent rewrite: \(error)")
        }
        try assertEqual(try fm.contentsOfDirectory(atPath: root.path), ["keep"])
        try assertEqual(try Data(contentsOf: keep), Data([42]))
        _ = try MountedUDF.add([file], root: root.path, parent: "", device: volume.st_dev, checkDisc: {})
        try assertEqual(try Data(contentsOf: root.appending(path: "moving.bin")), Data(repeating: 66, count: data.count))
    }
}
