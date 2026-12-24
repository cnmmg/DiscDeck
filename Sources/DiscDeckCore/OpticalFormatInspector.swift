import Foundation

/// Pure-Swift binary optical disc / ISO image inspector.
/// Reads 2048-byte sectors (via `RawSectorReader`, supporting DVD/BD `pread` and CD `DKIOCCDREAD`) to detect
/// ISO 9660, Joliet, Rock Ridge, HFS+, UDF revision, and UDF Virtual Partition (VAT — Windows Live File System).
public enum OpticalFormatInspector {
    private static let sectorSize: UInt64 = 2048

    public static func inspect(
        url: URL, sessionStartLBA: UInt64 = 0, maxReadableLBA: UInt64? = nil
    ) -> OpticalFormatAnalysis {
        do {
            let reader = try RawSectorReader(url: url)
            defer { reader.close() }
            return inspect(
                totalSize: reader.totalBytes,
                sessionStartLBA: sessionStartLBA,
                maxReadableLBA: maxReadableLBA,
                readSector: { lba, count in
                    reader.readSectors(startLBA: lba, count: count)
                }
            )
        } catch {
            return OpticalFormatAnalysis(inspectionError: "无法读取镜像或设备扇区：\(error.localizedDescription)")
        }
    }

    public static func inspect(
        data: Data, sessionStartLBA: UInt64 = 0, maxReadableLBA: UInt64? = nil
    ) -> OpticalFormatAnalysis {
        let reader: (UInt64, Int) -> Data? = { lba, count in
            guard count > 0 else { return nil }
            let (byteOffset, ov1) = lba.multipliedReportingOverflow(by: Self.sectorSize)
            let (byteLen, ov2) = UInt64(count).multipliedReportingOverflow(by: Self.sectorSize)
            guard !ov1, !ov2, byteOffset < UInt64(data.count) else { return nil }
            let start = Int(byteOffset)
            let end = min(start + Int(min(byteLen, UInt64(Int.max - start))), data.count)
            guard end > start else { return nil }
            return data.subdata(in: (data.startIndex + start)..<(data.startIndex + end))
        }
        return inspect(totalSize: UInt64(data.count), sessionStartLBA: sessionStartLBA,
                       maxReadableLBA: maxReadableLBA, readSector: reader)
    }

    static func inspect(
        totalSize: UInt64, sessionStartLBA: UInt64, maxReadableLBA: UInt64?,
        allowSession1Anchor: Bool = true, readSector: (UInt64, Int) -> Data?
    ) -> OpticalFormatAnalysis {
        inspectWithDescriptorStatus(
            totalSize: totalSize, sessionStartLBA: sessionStartLBA, maxReadableLBA: maxReadableLBA,
            allowSession1Anchor: allowSession1Anchor, readSector: readSector
        ).analysis
    }

    package static func inspectWithDescriptorStatus(
        totalSize: UInt64, sessionStartLBA: UInt64, maxReadableLBA: UInt64?,
        allowSession1Anchor: Bool = true, readSector: (UInt64, Int) -> Data?
    ) -> (analysis: OpticalFormatAnalysis, descriptorScanIncomplete: Bool) {
        var result = OpticalFormatAnalysis(inspectedBytes: totalSize)
        var incomplete = false
        analyze(totalSize: totalSize, sessionStartLBA: sessionStartLBA, maxReadableLBA: maxReadableLBA,
                allowSession1Anchor: allowSession1Anchor, readSector: { lba, count in
                    guard count > 0 else { return nil }
                    if let maxReadableLBA, lba > maxReadableLBA || UInt64(count - 1) > maxReadableLBA - lba {
                        return nil
                    }
                    guard let bytes = readSector(lba, count) else { return nil }
                    return bytes.startIndex == 0 ? bytes : Data(bytes)
                }, into: &result, descriptorScanIncomplete: &incomplete)
        return (result, incomplete)
    }

    private static func analyze(
        totalSize: UInt64,
        sessionStartLBA: UInt64,
        maxReadableLBA: UInt64?,
        allowSession1Anchor: Bool,
        readSector: (UInt64, Int) -> Data?,
        into result: inout OpticalFormatAnalysis,
        descriptorScanIncomplete: inout Bool
    ) {
        // 1. Check HFS+ signature at offset 1024 or Apple Partition Map ONLY for Session 1 (LBA 0).
        if sessionStartLBA == 0, let header = readSector(0, 4), header.count >= 1026 {
            let sig0 = header[1024]
            let sig1 = header[1025]
            if (sig0 == 0x48 && sig1 == 0x2B) || (sig0 == 0x48 && sig1 == 0x58) {
                result.hasHFSPlus = true
            }
            if header.count >= 514, header[512] == 0x50, header[513] == 0x4D {
                let apmSlice = header.subdata(in: 512..<header.count)
                if let apmString = String(data: apmSlice, encoding: .ascii),
                   apmString.contains("Apple_HFS") {
                    result.hasHFSPlus = true
                }
            }
        }

        // 2. Walk ISO 9660 Volume Descriptor Set & UDF Volume Recognition Sequence starting at sessionStartLBA + 16
        var rootDirExtentLBA: UInt32?
        let maxVDSSectors: UInt64 = 64
        let (vdsStart, ovStart) = sessionStartLBA.addingReportingOverflow(16)
        let (descriptorEnd, ovEnd) = vdsStart.addingReportingOverflow(maxVDSSectors)
        guard !ovStart, !ovEnd else {
            result.inspectionError = "无效的光盘区段地址。"
            descriptorScanIncomplete = true
            return
        }

        var sectorIndex = vdsStart
        var sawTerminator = false
        var sawBEA01 = false
        var vrsNSRVersion: String?
        var reachedNaturalEnd = false

        while sectorIndex < descriptorEnd {
            guard let sector = readSector(sectorIndex, 1),
                  sector.count >= 128 else {
                if !sawTerminator {
                    descriptorScanIncomplete = true
                }
                break
            }

            let ident = asciiString(sector, offset: 1, length: 5)
            if ident == "CD001" {
                let type = sector[0]
                if type == 1 {
                    result.hasISO9660 = true
                    result.volumeLabel = asciiString(sector, offset: 40, length: 32)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    result.isoVolumeBlocks = UInt64(readUInt32LE(sector, offset: 80))
                    if sector.count >= 170 {
                        rootDirExtentLBA = readUInt32LE(sector, offset: 158)
                    }
                } else if type == 2 {
                    if sector[88] == 0x25, sector[89] == 0x2F,
                       (sector[90] == 0x40 || sector[90] == 0x43 || sector[90] == 0x45) {
                        result.hasJoliet = true
                        let labelData = sector.subdata(in: 40..<72)
                        if let label = decodeUTF16BE(labelData) {
                            result.jolietLabel = label
                        }
                    }
                } else if type == 255 {
                    sawTerminator = true
                }
            } else if ident == "BEA01" {
                sawBEA01 = true
            } else if ident == "NSR02" || ident == "NSR03" {
                if sawBEA01 {
                    vrsNSRVersion = (ident == "NSR03") ? "2.00+" : "1.02/1.50"
                }
            } else if ident == "BOOT2" {
                // Valid VRS descriptor; continue until TEA01
            } else if ident == "TEA01" {
                reachedNaturalEnd = true
                break
            } else if sawTerminator {
                reachedNaturalEnd = true
                break
            } else {
                reachedNaturalEnd = true
                break
            }

            sectorIndex += 1
        }
        if !reachedNaturalEnd && !sawTerminator {
            descriptorScanIncomplete = true
        }

        let currentSessionHasVRS = (vrsNSRVersion != nil)
        if let vrsNSRVersion {
            result.hasUDF = true
            if result.udfVersion == nil {
                result.udfVersion = vrsNSRVersion
            }
        }

        // 3. Check Rock Ridge signature in Root Directory System Use Area (if ISO 9660 present)
        if let rootLBA = rootDirExtentLBA, rootLBA > 0,
           let rootSector = readSector(UInt64(rootLBA), 1),
           rootSector.count >= 64 {
            let firstRecordLen = Int(rootSector[0])
            if firstRecordLen > 34, firstRecordLen <= rootSector.count {
                let firstRecord = rootSector.subdata(in: 0..<firstRecordLen)
                if containsRockRidgeSignature(firstRecord) {
                    result.hasRockRidge = true
                }
            }
        }

        // 4. Inspect UDF AVDP & Main Volume Descriptor Sequence.
        // For sessionStartLBA > 0:
        //   - Prefer AVDP belonging to the current session (sessionStartLBA + 256, or end-1 / end-256 with mvdsLoc >= sessionStartLBA).
        //   - Still inspect disc-level LBA 256 / end-1 / end-256 to detect Windows UDF VAT (`hasUDFVAT`),
        //     without letting a Session-1 non-VAT UDF Bridge mark a newer pure-ISO+Joliet session as UDF.
        var candidateLBAs: [UInt64] = []
        let (session256, ov) = sessionStartLBA.addingReportingOverflow(256)
        if !ov { candidateLBAs.append(session256) }
        let totalSectors = totalSize / Self.sectorSize
        if let end = maxReadableLBA ?? (totalSectors > 0 ? totalSectors - 1 : nil), end >= sessionStartLBA {
            if end >= 256, end - 256 >= sessionStartLBA { candidateLBAs.append(end - 256) }
            candidateLBAs.append(end)
        }
        if allowSession1Anchor, !candidateLBAs.contains(256) {
            candidateLBAs.append(256)
        }

        var seen = Set<UInt64>()
        for avdpLBA in candidateLBAs where seen.insert(avdpLBA).inserted {
            guard let avdp = readSector(avdpLBA, 1),
                  avdp.count >= 32,
                  readUInt16LE(avdp, offset: 0) == 2 else {
                continue
            }

            let strictTagOK = isValidECMA167DescriptorTag(avdp, expectedTagID: 2, expectedLBA: avdpLBA)
            // When VRS was NOT seen in this session, require strict ECMA-167 Descriptor Tag + CRC validation.
            if !currentSessionHasVRS && !strictTagOK {
                continue
            }

            let mvdsLen = readUInt32LE(avdp, offset: 16)
            let mvdsLoc = readUInt32LE(avdp, offset: 20)
            guard mvdsLen >= UInt32(Self.sectorSize), mvdsLoc > 0 else { continue }
            let mvdsSectorCount = min(max(UInt64(mvdsLen) / Self.sectorSize, 1), 64)

            var probeUDF = OpticalFormatAnalysis()
            let foundValidLVD = inspectUDFMVDS(
                startLBA: UInt64(mvdsLoc),
                sectorCount: mvdsSectorCount,
                requireStrictLVDTag: !currentSessionHasVRS,
                readSector: readSector,
                into: &probeUDF
            )
            guard foundValidLVD || currentSessionHasVRS else { continue }

            // If we are inspecting a newer session (sessionStartLBA > 0) that has NO UDF VRS of its own,
            // and this AVDP belongs to an older Session-1 non-VAT UDF Bridge (mvdsLoc < sessionStartLBA),
            // ignore it so Session N's pure ISO+Joliet tree is not falsely blocked as UDF!
            let isOlderSessionBridgeOnly = sessionStartLBA > 0
                && !currentSessionHasVRS
                && UInt64(mvdsLoc) < sessionStartLBA
                && !probeUDF.hasUDFVAT

            if isOlderSessionBridgeOnly {
                continue
            }

            result.hasUDF = true
            if let v = probeUDF.udfVersion { result.udfVersion = v }
            if let l = probeUDF.udfLabel { result.udfLabel = l }
            result.hasUDFVAT = result.hasUDFVAT || probeUDF.hasUDFVAT
            result.hasUDFSparable = result.hasUDFSparable || probeUDF.hasUDFSparable
            result.hasUDFMetadataPartition = result.hasUDFMetadataPartition || probeUDF.hasUDFMetadataPartition
            break
        }
    }

    @discardableResult
    private static func inspectUDFMVDS(
        startLBA: UInt64,
        sectorCount: UInt64,
        requireStrictLVDTag: Bool,
        readSector: (UInt64, Int) -> Data?,
        into result: inout OpticalFormatAnalysis
    ) -> Bool {
        var foundLVD = false
        for index in 0..<sectorCount {
            let (lba, overflow) = startLBA.addingReportingOverflow(index)
            guard !overflow,
                  let sector = readSector(lba, 1),
                  sector.count >= 440 else {
                break
            }
            let tagID = readUInt16LE(sector, offset: 0)
            if tagID == 8 { // Terminating Descriptor
                break
            }
            if tagID == 6 { // Logical Volume Descriptor (LVD)
                if requireStrictLVDTag && !isValidECMA167DescriptorTag(sector, expectedTagID: 6, expectedLBA: lba) {
                    continue
                }
                let domainIdent = asciiString(sector, offset: 217, length: 23)
                let isOSTACompliant = domainIdent.contains("OSTA UDF Compliant")
                if requireStrictLVDTag && !isOSTACompliant {
                    continue
                }
                foundLVD = true
                if let label = decodeCS0DString(sector, offset: 84, length: 128) {
                    result.udfLabel = label
                }
                if isOSTACompliant {
                    let rev = readUInt16LE(sector, offset: 240)
                    let major = (rev >> 8) & 0xFF
                    let minor = rev & 0xFF
                    if major > 0 {
                        result.udfVersion = String(format: "%x.%02x", major, minor)
                    }
                }
                let mapTableLength = Int(readUInt32LE(sector, offset: 264))
                let numPartitionMaps = Int(readUInt32LE(sector, offset: 268))
                var cursor = 440
                let mapEnd = min(440 + mapTableLength, sector.count)
                for _ in 0..<min(numPartitionMaps, 16) {
                    guard cursor + 2 <= mapEnd else { break }
                    let mapType = sector[cursor]
                    let mapLength = Int(sector[cursor + 1])
                    guard mapLength >= 2, cursor + mapLength <= mapEnd else { break }
                    if mapType == 2, mapLength >= 36 {
                        let typeID = asciiString(sector, offset: cursor + 5, length: 23)
                        if typeID.contains("UDF Virtual Partition") {
                            result.hasUDFVAT = true
                        } else if typeID.contains("UDF Sparable Partition") {
                            result.hasUDFSparable = true
                        } else if typeID.contains("UDF Metadata Partition") {
                            result.hasUDFMetadataPartition = true
                        }
                    }
                    cursor += mapLength
                }
            }
        }
        return foundLVD
    }

    /// Strict ECMA-167 §3/7.2 Descriptor Tag validation: checks TagIdentifier, DescriptorVersion (2 or 3),
    /// Reserved byte == 0, TagChecksum, TagLocation == expectedLBA, and DescriptorCRC (ITU-T CRC-16 0x1021).
    package static func isValidECMA167DescriptorTag(_ sector: Data, expectedTagID: UInt16, expectedLBA: UInt64) -> Bool {
        guard sector.count >= 24 else { return false }
        let sector = sector.startIndex == 0 ? sector : Data(sector)
        let tagID = readUInt16LE(sector, offset: 0)
        let descVersion = readUInt16LE(sector, offset: 2)
        let checksum = sector[4]
        let reserved = sector[5]
        let expectedCRC = readUInt16LE(sector, offset: 8)
        let crcLength = Int(readUInt16LE(sector, offset: 10))
        let tagLocation = UInt64(readUInt32LE(sector, offset: 12))
        guard tagID == expectedTagID, (descVersion == 2 || descVersion == 3), reserved == 0, tagLocation == expectedLBA else {
            return false
        }
        var sum: UInt16 = 0
        for i in 0..<16 where i != 4 {
            sum &+= UInt16(sector[i])
        }
        guard UInt8(sum & 0xFF) == checksum else { return false }

        if crcLength > 0 {
            guard 16 + crcLength <= sector.count else { return false }
            let computed = ecma167CRC16(sector, start: 16, length: crcLength)
            if computed != expectedCRC { return false }
        }
        return true
    }

    package static func ecma167CRC16(_ data: Data, start: Int, length: Int) -> UInt16 {
        UDFSpec.crc16(data, start: start, length: length)
    }

    private static func containsRockRidgeSignature(_ record: Data) -> Bool {
        let needles: [[UInt8]] = [
            [0x53, 0x50, 0x07, 0x01], // SP (SUSP)
            [0x52, 0x52, 0x05, 0x01], // RR
            [0x50, 0x58],             // PX
            [0x45, 0x52]              // ER
        ]
        for needle in needles {
            if record.range(of: Data(needle)) != nil {
                return true
            }
        }
        return false
    }

    private static func asciiString(_ data: Data, offset: Int, length: Int) -> String {
        guard offset >= 0, offset + length <= data.count else { return "" }
        let slice = data.subdata(in: offset..<(offset + length))
        let trimmed = slice.prefix(while: { $0 != 0 })
        return String(decoding: trimmed, as: UTF8.self)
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

    private static func decodeCS0DString(_ data: Data, offset: Int, length: Int) -> String? {
        let value = UDFSpec.decodeDString(data, offset: offset, length: length)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func readUInt16LE(_ data: Data, offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
