import DiscDeckCore
import Foundation

extension DiscDeckSelfTest {
    static func testMountedAdditions() throws {
        let fm = FileManager.default
        guard let temp = realpath(fm.temporaryDirectory.path, nil) else { throw CocoaError(.fileReadUnknown) }
        defer { free(temp) }
        let work = URL(fileURLWithPath: String(cString: temp)).appendingPathComponent(UUID().uuidString)
        let source = work.appendingPathComponent("测试")
        let root = work.appendingPathComponent("disc")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let file = source.appendingPathComponent("Test.txt")
        try Data("content".utf8).write(to: file)
        try Data().write(to: source.appendingPathComponent(".DS_Store"))
        try Data().write(to: source.appendingPathComponent("._Test.txt"))
        try fm.createDirectory(at: source.appendingPathComponent("empty"), withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: source.appendingPathComponent("link"), withDestinationURL: file)

        var volume = stat()
        try assertEqual(stat(root.path, &volume), 0)
        let device = volume.st_dev
        func add(_ urls: [URL], parent: String = "") throws -> [String] {
            try MountedUDF.add(urls, root: root.path, parent: parent, device: device, checkDisc: {})
        }
        func reject(_ operation: () throws -> Void) throws {
            do { try operation() } catch { return }
            throw AssertionFailure(description: "Invalid mounted import succeeded")
        }
        let plan = try MountedImportPreview(urls: [source, source.appendingPathComponent(".DS_Store")],
            existingNames: [], ignoreMacOSMetadata: true, cancel: OperationCancelHandle())
        try assertEqual(plan.names, ["测试"])
        try assertEqual(plan.totalBytes, 7)
        try assertEqual(plan.skipped, 1)
        try assertTrue(!plan.renamed && (try fm.contentsOfDirectory(atPath: root.path)).isEmpty)
        let renamed = try MountedImportPreview(urls: [file], existingNames: ["Test.txt"],
            ignoreMacOSMetadata: true, cancel: OperationCancelHandle())
        try assertTrue(renamed.renamed)
        try assertEqual(renamed.names, ["Test 2.txt"])
        let cancelledPlan = OperationCancelHandle()
        cancelledPlan.cancel()
        try reject {
            _ = try MountedImportPreview(urls: [source], existingNames: [], ignoreMacOSMetadata: true, cancel: cancelledPlan)
        }
        let original = try MountedImportPreview(urls: [file], existingNames: [], ignoreMacOSMetadata: true,
                                                cancel: OperationCancelHandle())
        let beforeCreate = OperationCancelHandle()
        try Data("updated".utf8).write(to: file, options: .atomic)
        try reject {
            _ = try MountedUDF.add([file], root: root.path, parent: "", device: device, expected: original,
                                   cancel: beforeCreate, checkDisc: {})
        }
        try assertTrue(!beforeCreate.hasBegunMediaOperation)
        try assertEqual(try fm.contentsOfDirectory(atPath: root.path), [])
        try Data("content".utf8).write(to: file)
        let accepted = try MountedImportPreview(urls: [source], existingNames: [], ignoreMacOSMetadata: true,
                                                cancel: OperationCancelHandle())
        try assertEqual(try MountedUDF.add([source], root: root.path, parent: "", device: device, expected: accepted,
                                          checkDisc: {}), ["测试"])
        // A name created after the user saw the preview must not silently change the destination.
        try reject {
            _ = try MountedUDF.add([source], root: root.path, parent: "", device: device, expected: accepted,
                                   cancel: beforeCreate, checkDisc: {})
        }
        try assertTrue(!beforeCreate.hasBegunMediaOperation)
        let folder = root.appendingPathComponent("测试")
        try assertEqual(Set(try fm.contentsOfDirectory(atPath: folder.path)), ["Test.txt", "empty"])
        try Data("new".utf8).write(to: file)
        try assertEqual(try add([file, file], parent: "测试"), ["Test 2.txt", "Test 3.txt"])
        try assertEqual(try Data(contentsOf: folder.appendingPathComponent("Test.txt")), Data("content".utf8))
        try assertEqual(try Data(contentsOf: folder.appendingPathComponent("Test 2.txt")), Data("new".utf8))
        try reject { _ = try add([file], parent: "../测试") }
        try fm.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: source)
        try reject { _ = try add([file], parent: "alias") }
        let bad = work.appendingPathComponent("aux.txt")
        try Data().write(to: bad)
        try reject { _ = try add([file, bad]) }
        try assertTrue(!fm.fileExists(atPath: root.appendingPathComponent("Test.txt").path))
        let cancel = OperationCancelHandle()
        try reject {
            _ = try MountedUDF.add([file], root: root.path, parent: "", device: device,
                                   cancel: cancel, checkDisc: {}, progress: { _ in cancel.cancel() })
        }
        try assertTrue(cancel.isCancelled && !cancel.hasBegunMediaOperation)
        try assertTrue(!fm.fileExists(atPath: root.appendingPathComponent("Test.txt").path))
        try reject {
            _ = try MountedUDF.add([source], root: root.path, parent: "", device: device, checkDisc: {
                if fm.fileExists(atPath: root.appendingPathComponent("测试 2/Test.txt").path) {
                    throw BurnEngineError.mediaChanged
                }
            })
        }
        try assertEqual(Set(try fm.contentsOfDirectory(atPath: root.path)), ["测试", "alias"])
    }

    static func testMountedDeletion() throws {
        let fm = FileManager.default
        // Foundation shortens /private/var to /var. Use the physical path for O_NOFOLLOW_ANY.
        guard let temp = realpath(fm.temporaryDirectory.path, nil) else { throw CocoaError(.fileReadUnknown) }
        defer { free(temp) }
        let root = URL(fileURLWithPath: String(cString: temp)).appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("照片")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let keep = root.appendingPathComponent("keep.txt")
        let first = folder.appendingPathComponent("一.txt")
        let second = folder.appendingPathComponent("二.txt")
        for url in [keep, first, second] { try Data([1]).write(to: url) }
        var volume = stat()
        try assertEqual(stat(root.path, &volume), 0)
        let device = volume.st_dev
        func listing() -> [DiscFileEntry] {
            HardwareScanner.listVolumeEntries(at: folder, relativeBase: "照片")
        }
        func reject(_ entries: [DiscFileEntry], on id: dev_t, line: Int = #line, check: () throws -> Void = {}) throws {
            do {
                try MountedUDF.remove(entries, root: root.path, device: id, checkDisc: check)
            } catch { return }
            throw AssertionFailure(description: "Unexpected success at line \(line) with \(entries.count) items")
        }
        let original = listing()
        try assertEqual(original.count, 2)
        let beforeSubmit = OperationCancelHandle()
        do {
            try MountedUDF.remove(original, root: root.path, device: device, cancel: beforeSubmit) {
                beforeSubmit.cancel()
            }
            throw AssertionFailure(description: "Deleted despite preflight cancellation")
        } catch BurnEngineError.cancelled {}
        try assertTrue(!beforeSubmit.hasBegunMediaOperation)
        try assertEqual(listing(), original)
        try reject(original, on: device + 1)
        try reject(original, on: device) { throw BurnEngineError.mediaChanged }
        try reject([DiscFileEntry(name: "keep.txt", relativePath: "../keep.txt",
                                  isDirectory: false, sizeBytes: 1)], on: device)
        let link = root.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: folder)
        let viaLink = HardwareScanner.listVolumeEntries(at: folder, relativeBase: "link")
        try assertEqual(viaLink.count, 2)
        try reject(viaLink, on: device)
        try Data([2]).write(to: second, options: .atomic)
        try reject(original, on: device)
        try assertEqual(listing().count, 2)
        let during = OperationCancelHandle()
        let entries = listing()
        do {
            try MountedUDF.remove(entries, root: root.path, device: device, cancel: during) {
                if during.hasBegunMediaOperation { during.cancel() }
            }
            throw AssertionFailure(description: "Continued batch after losing drive")
        } catch {
            try assertTrue(error.localizedDescription == L10n.fmt("error.mounted.partial_delete_format", Int64(1), BurnEngineError.cancelled.localizedDescription)
                           || error.localizedDescription.contains("1"), error.localizedDescription)
        }
        try assertTrue(during.isCancelled && during.hasBegunMediaOperation)
        try assertEqual(listing().map(\.id), [entries[1].id])
        try MountedUDF.remove(listing(), root: root.path, device: device, checkDisc: {})
        try assertTrue(listing().isEmpty)
        try fm.createSymbolicLink(at: first, withDestinationURL: keep)
        try reject(listing(), on: device)
        let selected = HardwareScanner.listVolumeEntries(at: root).filter { $0.name == "照片" }
        try MountedUDF.remove(selected, root: root.path, device: device, checkDisc: {})
        try assertTrue(!fm.fileExists(atPath: folder.path))
        try assertEqual(try Data(contentsOf: keep), Data([1]))
    }

    static func testDVDExchange() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let mounted = work.appendingPathComponent("mounted")
        let folder = mounted.appendingPathComponent("文档")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        func mustFail(_ reason: String, _ operation: () throws -> Void) throws {
            do { try operation() } catch { return }
            throw AssertionFailure(description: reason)
        }

        var names = Set<String>()
        try DVDDirectory.checkName("文档/Notes.txt", seen: &names)
        try DVDDirectory.checkName("另一份/Notes.txt", seen: &names)
        for path in ["文档/NOTES.txt", "AUX.txt", "x.", "文件 ", "a:b", "COM1.log", "A?.txt"] {
            try mustFail(path) { try DVDDirectory.checkName(path, seen: &names) }
        }
        let file = folder.appendingPathComponent("资料.txt")
        try Data("abc".utf8).write(to: file)
        try Data().write(to: mounted.appendingPathComponent(".DS_Store"))
        let expected = try DVDDirectory.mounted(at: mounted)
        let image = work.appendingPathComponent("disc.udf")
        let fileMutation = UDFLiveMutation.addOrReplaceData(relativePath: "文档/资料.txt", data: Data("abc".utf8))
        func build(_ changes: [UDFLiveMutation]) throws {
            _ = try UDFLiveSessionBuilder.buildOverwriteUDFImage(volumeName: "EXCHANGE", totalBlocks: 4096,
                mutations: changes, includeSparablePartition: true, outputURL: image)
        }
        func verify() throws {
            try UDFSessionReader.checkDVDDirectory(expected, backend: RawSectorReaderBackend(url: image))
        }
        try build([fileMutation])
        try verify()
        try build([.createDirectory(relativePath: "文档")])
        try mustFail("Missing file accepted") { try verify() }
        try build([fileMutation, .addOrReplaceData(relativePath: "old.txt", data: Data())])
        try mustFail("Deleted file reappeared") { try verify() }
        try build([.addOrReplaceData(relativePath: "文档/资料.txt", data: Data())])
        try mustFail("File length changed") { try verify() }

        try build([fileMutation])
        var bytes = try Data(contentsOf: image)
        let extent = try UDFSessionReader.inspectVolume(url: image).integrityExtent
        try assertEqual(extent.location, 64)
        try assertEqual(extent.length, 16 * 2048)
        let offset = Int(extent.location) * 2048
        var open = bytes.subdata(in: offset..<(offset + 2048))
        // Simulate a packet replacement that preserves only the new closed LVID.
        bytes.resetBytes(in: (offset + 2048)..<(offset + Int(extent.length)))
        try bytes.write(to: image)
        try verify()
        var damaged = bytes
        damaged.resetBytes(in: (16 * 2048)..<(32 * 2048))
        try damaged.write(to: image)
        try mustFail("Missing recognition sequence accepted") { try verify() }
        let recovered = try UDFSessionReader.listEntries(url: image)
        try assertEqual(recovered.entries.map(\.name), ["文档"])
        for lba in [16, 17, 18] {
            damaged = bytes
            damaged[lba * 2048 + 6] = 0
            try damaged.write(to: image)
            try mustFail("Invalid recognition descriptor at \(lba) accepted") { try verify() }
        }
        var bridge = bytes
        bridge.replaceSubrange((17 * 2048)..<(20 * 2048), with: bytes[(16 * 2048)..<(19 * 2048)])
        bridge.replaceSubrange((16 * 2048)..<(17 * 2048), with: UDFSpec.buildVRSSector(identifier: "CD001"))
        bridge.replaceSubrange((18 * 2048)..<(19 * 2048), with: UDFSpec.buildVRSSector(identifier: "NSR02"))
        try bridge.write(to: image)
        try verify()

        // A torn update following an older closed record cannot prove a clean eject.
        var torn = bytes
        torn.replaceSubrange((offset + 2048)..<(offset + 4096), with: open)
        try torn.write(to: image)
        try mustFail("Older close hid a damaged later record") { try verify() }

        UDFSpec.writeUInt32LE(&open, 28, 0)
        UDFSpec.stampDescriptorTag(into: &open, tagID: .logicalVolumeIntegrityDescriptor,
                                   location: extent.location, crcLength: Int(UDFSpec.readUInt16LE(open, 10)))
        bytes.replaceSubrange(offset..<(offset + 2048), with: open)
        try bytes.write(to: image)
        try mustFail("Incomplete volume accepted") { try verify() }

        let head = work.appendingPathComponent("head.udf")
        let plan = try UDFLiveSessionBuilder.buildOverwriteUDFPlan(volumeName: "EXCHANGE", totalBlocks: 4096,
            mutations: [fileMutation], includeSparablePartition: true, headOutputURL: head)
        let header = try Data(contentsOf: head)
        for lvd in [35, 51] {
            let record = header.subdata(in: (lvd * 2048)..<((lvd + 1) * 2048))
            try assertEqual(UDFSpec.readExtentAd(record, 432).location, extent.location)
        }
        for corrupted in [UInt32(16), extent.location, UInt32(51)] {
            try mustFail("Missed write error at \(corrupted)") {
                try plan.verifyDirectory { start, count in
                    let range = Int(start) * 2048..<Int(start + UInt32(count)) * 2048
                    var data = header.subdata(in: range)
                    if range.contains(Int(corrupted) * 2048) { data[(Int(corrupted) - Int(start)) * 2048] ^= 1 }
                    return data
                }
            }
        }

        var many = [fileMutation]
        for index in 1...305 {
            let name = "file-\(index)"
            try Data().write(to: mounted.appendingPathComponent(name))
            many.append(.addOrReplaceData(relativePath: name, data: Data()))
        }
        let full = try DVDDirectory.mounted(at: mounted)
        try build(many)
        try UDFSessionReader.checkDVDDirectory(full, backend: RawSectorReaderBackend(url: image))
    }

    static func testMetadataAtPartitionStart() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try UDFLiveSessionBuilder.buildOverwriteUDFImage(volumeName: "METADATA", totalBlocks: 4096,
            mutations: [.addOrReplaceData(relativePath: "from-other.txt", data: Data([1]))], outputURL: file)
        let info = try UDFSessionReader.inspectVolume(url: file)
        var bytes = try Data(contentsOf: file)
        func put(_ block: UInt32, _ data: Data) {
            let offset = Int(block) * 2048
            bytes.replaceSubrange(offset..<(offset + data.count), with: data)
        }
        // Isolate metadata addressing: map the FSD through the second partition, leaving the root physical.
        var lvd = UDFSpec.buildLVD(location: 35, logicalVolumeIdentifier: "METADATA",
            fsdLocation: .init(byteLength: 2048, location: .init(logicalBlockNumber: 0, partitionReferenceNumber: 1)),
            integrityExtent: info.integrityExtent, includeVirtualPartitionMap: true, udfRevision: 0x0250)
        lvd.replaceSubrange(450..<482, with: UDFSpec.makeUDFEntityID("*UDF Metadata Partition", udfRevision: 0x0250))
        UDFSpec.writeUInt32LE(&lvd, 490, UInt32.max)
        UDFSpec.stampDescriptorTag(into: &lvd, tagID: .logicalVolumeDescriptor, location: 35, crcLength: 494)
        put(35, lvd)
        try put(info.partitionStartLBA, UDFSpec.buildFileEntry(extended: true, tagLocation: 0, fileType: .metadataFile,
            adType: .shortAD, fileLinkCount: 1, informationLength: 2048, logicalBlocksRecorded: 1,
            timestamp: Date(), uniqueID: 0, allocationDescriptors:
                UDFSpec.encodeShortADs(startingPBN: info.fsdLocation.logicalBlockNumber, byteLength: 2048)))
        put(info.partitionStartLBA + info.fsdLocation.logicalBlockNumber, UDFSpec.buildFSD(tagLocation: 0,
            timestamp: Date(), logicalVolumeIdentifier: "METADATA", rootDirectoryICB: info.rootDirectoryICB,
            udfRevision: 0x0250))
        try bytes.write(to: file)
        let listing = try UDFSessionReader.listEntries(url: file)
        try assertEqual(listing.info.metadataPartitionRef, 1)
        try assertEqual(listing.entries.map(\.name), ["from-other.txt"])
    }
}
