import Foundation
import DiscDeckCore
import CryptoKit

private struct TailFault: UDFBlockReadable {
    let base: RawSectorReaderBackend
    let sector: UInt64
    enum Fault { case short, nonzero, unreadable }
    let fault: Fault
    var sectorSize: Int { 2048 }
    var totalSectorsIfRegularFile: UInt64? { base.totalSectorsIfRegularFile }
    func readAlignedSectors(lba: UInt64, count: Int) throws -> Data {
        var data = try base.readAlignedSectors(lba: lba, count: count)
        if lba <= sector && sector < lba + UInt64(count) {
            switch fault {
            case .short: data.removeLast()
            case .nonzero: data[Int(sector - lba) * 2048] ^= 1
            case .unreadable: throw BurnEngineError.missingMediaDevice
            }
        }
        return data
    }
}

extension DiscDeckSelfTest {
    static func testClosedPadding() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("padding-\(UUID())")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let externalURL = work.appendingPathComponent("external.img")
        let external = try UDFLiveSessionBuilder.buildInitialVATSession(volumeName: "External", mediaCapacityBlocks: 150000,
            mutations: (0..<450).map { .addOrReplaceData(relativePath: "file\($0)", data: Data()) },
            outputURL: externalURL)
        let info = try UDFSessionReader.inspectVolume(url: externalURL, lastRecordedLBA: external.lastRecordedLBA)
        try assertTrue(!info.vatExtentPhysicalRuns.isEmpty)
        try assertEqual(external.emittedPayloadSHA256, info.vatPayloadSHA256)
        let image = work.appendingPathComponent("copy.img")
        func closed(_ number: Int, _ start: UInt64, _ count: UInt64) -> TrackInfo {
            TrackInfo(sessionNumber: number, trackNumber: number, startLBA: start, trackSizeBlocks: count,
                      isOpen: false, damageKnown: true, blankKnown: true)
        }
        func blank(_ number: Int, _ start: UInt64) -> TrackInfo {
            TrackInfo(sessionNumber: number, trackNumber: number, startLBA: start, trackSizeBlocks: 100000,
                      nextWritableAddress: start, isOpen: true, isBlankTrack: true, damageKnown: true, blankKnown: true)
        }
        var media = MediaInfo(state: .present, mediaType: "DVD+R", mediaClass: .dvd, isAppendable: true,
            blocksUsed: 464, blocksFree: 100000, sessionCount: 1, trackCount: 1, bsdName: "diskTest",
            registryEntryID: 1, tracks: [closed(1, 0, 464), blank(2, 2512)])
        if let fixture = ProcessInfo.processInfo.environment["DISCDECK_REPLAY"] {
            let directory = URL(fileURLWithPath: fixture)
            let disk = directory.appendingPathComponent("recorded.img")
            guard try disk.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw AssertionFailure(description: "Expected regular file")
            }
            media = try JSONDecoder().decode(OpticalSnapshot.self, from: Data(contentsOf:
                directory.appendingPathComponent("scan.json"))).drives[0].media
            try fm.copyItem(at: disk, to: image)
        } else {
            let initial = try UDFLiveSessionBuilder.buildInitialVATSession(volumeName: "Sample", mediaCapacityBlocks: 150000,
                mutations: [.addOrReplaceData(relativePath: "original", data: Data("original".utf8))], outputURL: image)
            try assertEqual(initial.totalBlocks, 320)
            let handle = try FileHandle(forWritingTo: image)
            try handle.truncate(atOffset: 464 * 2048)
            try handle.close()
        }
        func scan(_ source: MediaInfo, _ backend: any UDFBlockReadable) -> MediaInfo {
            HardwareScanner.probeRecordedMedia(source, backend: backend, canWriteDrive: true, hasXorriso: false)
        }
        let reader = try RawSectorReaderBackend(url: image)
        let live = scan(media, reader)
        try assertTrue(live.supportsLiveUDFAppend && live.recoveryInfo == nil, "Unexpected recovery \(String(describing: live.recoveryInfo))")
        let start = live.latestSessionStartLBA
        let pin = try BurnEngine.validatedAppendSource(live, liveTracks: media.tracks, backend: reader)
        try assertEqual(pin, start + 319)
        for fault in [TailFault.Fault.short, .nonzero, .unreadable] {
            let bad = TailFault(base: reader, sector: pin + 71, fault: fault)
            try assertTrue(!scan(media, bad).supportsLiveUDFAppend)
            try assertTrue((try? BurnEngine.validatedAppendSource(live, liveTracks: media.tracks, backend: bad)) == nil)
        }
        var sealed = media
        sealed.isAppendable = false
        try assertTrue(!scan(sealed, reader).supportsLiveUDFAppend)
        var missing = media
        missing.tracks.removeLast()
        try assertTrue(!scan(missing, reader).supportsLiveUDFAppend)
        var noPadding = missing
        noPadding.tracks[media.trackCount - 1] = closed(media.trackCount, start, 320)
        let noTarget = scan(noPadding, reader)
        try assertTrue(!noTarget.latestSessionReadFailed && !noTarget.supportsLiveUDFAppend)
        var changed = live
        changed.appendBaseline = .iso9660(pvdSectorSHA256: "changed", hasJoliet: false, isElToritoFree: false)
        try assertTrue((try? BurnEngine.validatedAppendSource(changed, liveTracks: media.tracks, backend: reader)) == nil)
        let original = live.existingFiles[0].relativePath
        let listing = try BurnEngine.listReadSource(live, relativePath: "", limit: 300, rawURL: image)
        try assertEqual(listing.entries.first?.relativePath, original)
        func digest(_ media: MediaInfo, path: String) throws -> SHA256.Digest {
            let output = work.appendingPathComponent(UUID().uuidString)
            try UDFSessionReader.extractEntry(from: image, sessionStartLBA: media.latestSessionStartLBA,
                lastRecordedLBA: media.latestSessionLastRecordedLBA, relativePath: path, to: output)
            return SHA256.hash(data: try Data(contentsOf: output))
        }
        let hash = try digest(live, path: original)
        let changes: [[UDFLiveMutation]] = [
            [.addOrReplaceData(relativePath: "probe.txt", data: Data("one".utf8))],
            [.addOrReplaceData(relativePath: "probe.txt", data: Data("two".utf8)), .createDirectory(relativePath: "dir")],
            [.moveWithoutReplacing(fromPath: "probe.txt", toPath: "dir/moved.txt")],
            [.delete(relativePath: "dir/moved.txt")]
        ]
        for (index, mutations) in changes.enumerated() {
            let backend = try RawSectorReaderBackend(url: image)
            let source = scan(media, backend)
            let vat = try BurnEngine.validatedAppendSource(source, liveTracks: media.tracks, backend: backend)
            let next = media.tracks.last!.nextWritableAddress!
            let delta = work.appendingPathComponent("delta\(index)")
            let result = try UDFLiveSessionBuilder.buildIncrementalVATSession(previousBackend: backend,
                minimumClosedBlocks: index.isMultiple(of: 2) ? 464 : 320,
                previousSessionStartLBA: source.latestSessionStartLBA, previousLastRecordedLBA: vat,
                nextWritableLBA: next, mutations: mutations, allowSession1Anchor: false, outputURL: delta)
            try assertEqual(result.totalBlocks, index.isMultiple(of: 2) ? 464 : 320)
            let out = try FileHandle(forWritingTo: image)
            try out.seek(toOffset: next * 2048)
            try out.write(contentsOf: Data(contentsOf: delta))
            try out.truncate(atOffset: (next + 464) * 2048)
            try out.close()
            media.tracks.removeLast()
            media.sessionCount += 1
            media.trackCount += 1
            media.tracks += [closed(media.trackCount, next, 464), blank(media.trackCount + 1, next + 2512)]
            let fresh = scan(media, try RawSectorReaderBackend(url: image))
            try assertTrue(fresh.supportsLiveUDFAppend && !fresh.latestSessionReadFailed)
            try assertEqual(fresh.latestSessionLastRecordedLBA, result.vatICBLBA)
            guard case let .udfVAT(_, _, _, payload, _, _, _, _) = fresh.appendBaseline else {
                throw AssertionFailure(description: "Missing fresh VAT")
            }
            try assertEqual(payload, result.emittedPayloadSHA256)
            try assertEqual(try digest(fresh, path: original), hash)
            if index < 3 {
                try assertEqual(try digest(fresh, path: index == 2 ? "dir/moved.txt" : "probe.txt"),
                                SHA256.hash(data: Data((index == 0 ? "one" : "two").utf8)))
            } else {
                let dir = try UDFSessionReader.listEntries(url: image, sessionStartLBA: next,
                    lastRecordedLBA: result.lastRecordedLBA, directoryPath: "dir")
                try assertTrue(dir.entries.isEmpty)
            }
            print("Replayed session \(media.sessionCount) at \(next), VAT \(result.lastRecordedLBA), original SHA-256 unchanged")
        }
    }
}
