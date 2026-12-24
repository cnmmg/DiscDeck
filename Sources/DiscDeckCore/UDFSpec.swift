import Foundation

// MARK: - ECMA-167 / OSTA UDF 2.01 Binary Specification & Codecs

/// Pure-Swift ECMA-167 / OSTA UDF 2.01 binary primitives, descriptor builders,
/// and strict validators compatible with macOS (`fsck_udf` / `udf.kext`) and Windows UDF readers.
public enum UDFSpec {
    public static let sectorSize: Int = 2048
    package static let cdPacketBlocks: UInt32 = 32
    public static let dvdECCBlockSectors: UInt64 = 16       // 32 KiB ECC block (DVD+R / DVD-R / DVD+RW)
    public static let bdECCBlockSectors: UInt64 = 32        // 64 KiB ECC cluster (BD-R / BD-RE)
    public static let revision201: UInt16 = 0x0201
    public static let revision150: UInt16 = 0x0150
    public static let revision250: UInt16 = 0x0250
    public static let tagVersion3: UInt16 = 3
    public static let tagVersion2: UInt16 = 2
    public static let unallocatedVATEntry: UInt32 = 0xFFFF_FFFF
    public static let maxVATFileSize: UInt64 = 16 * 1024 * 1024 // Practical cross-OS VAT size cap (16 MiB)

    /// Standard ECMA-167 Descriptor Tag Identifiers.
    public enum TagID: UInt16, Sendable {
        case primaryVolumeDescriptor = 1
        case anchorVolumeDescriptorPointer = 2
        case volumeDescriptorPointer = 3
        case implementationUseVolumeDescriptor = 4
        case partitionDescriptor = 5
        case logicalVolumeDescriptor = 6
        case unallocatedSpaceDescriptor = 7
        case terminatingDescriptor = 8
        case logicalVolumeIntegrityDescriptor = 9
        case fileSetDescriptor = 256
        case fileIdentifierDescriptor = 257
        case allocationExtentDescriptor = 258
        case indirectEntry = 259
        case terminalEntry = 260
        case fileEntry = 261
        case extendedAttributeHeaderDescriptor = 262
        case unallocatedSpaceEntry = 263
        case spaceBitmapDescriptor = 264
        case partitionIntegrityEntry = 265
        case extendedFileEntry = 266
    }

    public enum ICBFileType: UInt8, Sendable {
        case unspecified = 0
        case unallocatedSpaceEntry = 1
        case partitionIntegrityEntry = 2
        case indirectEntry = 3
        case directory = 4
        case randomAccessByteFile = 5
        case blockSpecialDevice = 6
        case charSpecialDevice = 7
        case extendedAttributes = 8
        case fifo = 9
        case socket = 10
        case terminalEntry = 11
        case symbolicLink = 12
        case streamDirectory = 13
        case virtualAllocationTable = 248       // 0xF8 (UDF 2.00+)
        case realTimeFile = 249
        case metadataFile = 250
        case metadataMirrorFile = 251
        case metadataBitmapFile = 252
    }

    public enum AllocationDescriptorType: UInt16, Sendable {
        case shortAD = 0
        case longAD = 1
        case extendedAD = 2
        case inlineData = 3
    }

    public enum PartitionAccessType: UInt32, Sendable {
        case unspecified = 0
        case readOnly = 1
        case writeOnce = 2
        case rewritable = 3
        case overwritable = 4
    }

    public struct ExtentAd: Sendable, Equatable, Codable {
        public var length: UInt32
        public var location: UInt32

        public init(length: UInt32, location: UInt32) {
            self.length = length
            self.location = location
        }
    }

    public struct LBAddr: Sendable, Equatable, Hashable, Codable {
        public var logicalBlockNumber: UInt32
        public var partitionReferenceNumber: UInt16

        public init(logicalBlockNumber: UInt32, partitionReferenceNumber: UInt16) {
            self.logicalBlockNumber = logicalBlockNumber
            self.partitionReferenceNumber = partitionReferenceNumber
        }
    }

    public struct ShortAd: Sendable, Equatable, Codable {
        /// Top 2 bits = extent type (0 = recorded & allocated, 1 = not recorded & allocated, 2 = not recorded & not allocated, 3 = next AED).
        /// Low 30 bits = byte length.
        public var rawLength: UInt32
        public var position: UInt32

        public var extentType: UInt8 { UInt8((rawLength >> 30) & 0x03) }
        public var byteLength: UInt32 { rawLength & 0x3FFF_FFFF }

        public init(byteLength: UInt32, position: UInt32, extentType: UInt8 = 0) {
            self.rawLength = (UInt32(extentType & 0x03) << 30) | (byteLength & 0x3FFF_FFFF)
            self.position = position
        }

        public init(rawLength: UInt32, position: UInt32) {
            self.rawLength = rawLength
            self.position = position
        }
    }

    public struct LongAd: Sendable, Equatable, Codable {
        public var rawLength: UInt32
        public var location: LBAddr
        public var uniqueID: UInt32

        public var extentType: UInt8 { UInt8((rawLength >> 30) & 0x03) }
        public var byteLength: UInt32 { rawLength & 0x3FFF_FFFF }

        public init(byteLength: UInt32, location: LBAddr, uniqueID: UInt32 = 0, extentType: UInt8 = 0) {
            self.rawLength = (UInt32(extentType & 0x03) << 30) | (byteLength & 0x3FFF_FFFF)
            self.location = location
            self.uniqueID = uniqueID
        }

        public init(rawLength: UInt32, location: LBAddr, uniqueID: UInt32 = 0) {
            self.rawLength = rawLength
            self.location = location
            self.uniqueID = uniqueID
        }
    }

    public struct DescriptorTag: Sendable, Equatable {
        public var tagID: UInt16
        public var descriptorVersion: UInt16
        public var tagChecksum: UInt8
        public var tagSerialNumber: UInt16
        public var descriptorCRC: UInt16
        public var descriptorCRCLength: UInt16
        public var tagLocation: UInt32
    }

    // MARK: - CRC-ITU-T (ECMA-167 Annex C.1, Polynomial 0x1021)

    private static let crcTable: [UInt16] = {
        var table = [UInt16](repeating: 0, count: 256)
        for n in 0..<256 {
            var crc = UInt16(n) << 8
            for _ in 0..<8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x1021
                } else {
                    crc <<= 1
                }
            }
            table[n] = crc
        }
        return table
    }()

    public static func crc16(_ data: Data, start: Int = 0, length: Int? = nil) -> UInt16 {
        guard start >= 0, start < data.count else { return 0 }
        let count = length ?? (data.count - start)
        guard count > 0, count <= data.count - start else { return 0 }
        return data.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: UInt8.self).baseAddress!
            var crc: UInt16 = 0
            for i in start..<(start + count) {
                let idx = Int(((crc >> 8) ^ UInt16(ptr[i])) & 0xFF)
                crc = (crc << 8) ^ crcTable[idx]
            }
            return crc
        }
    }

    public static func tagChecksum(_ data: Data, at offset: Int = 0) -> UInt8 {
        guard offset >= 0, offset <= data.count - 16 else { return 0 }
        var sum: UInt16 = 0
        for i in 0..<16 where i != 4 {
            sum &+= UInt16(data[data.startIndex + offset + i])
        }
        return UInt8(sum & 0xFF)
    }

    /// Parses and strictly validates an ECMA-167 descriptor tag (checksum, CRC, version, and location).
    public static func parseAndVerifyTag(
        _ data: Data,
        at offset: Int = 0,
        expectedTagID: TagID? = nil,
        expectedLocation: UInt32? = nil,
        expectedSerial: UInt16? = nil,
        maxLength: Int = sectorSize,
        minimumCRCLength: Int = 0
    ) -> DescriptorTag? {
        guard offset >= 0, offset <= data.count - 16 else { return nil }
        let tagID = readUInt16LE(data, offset)
        let version = readUInt16LE(data, offset + 2)
        let checksum = data[data.startIndex + offset + 4]
        let serial = readUInt16LE(data, offset + 6)
        let crc = readUInt16LE(data, offset + 8)
        let crcLen = readUInt16LE(data, offset + 10)
        let location = readUInt32LE(data, offset + 12)

        guard version == 2 || version == 3 else { return nil }
        if let expectedTagID, tagID != expectedTagID.rawValue { return nil }
        if let expectedLocation, location != expectedLocation { return nil }
        if let expectedSerial, serial != 0, serial != expectedSerial { return nil }
        guard checksum == tagChecksum(data, at: offset) else { return nil }

        let available = min(data.count - offset, maxLength)
        guard Int(crcLen) >= minimumCRCLength, 16 + Int(crcLen) <= available else { return nil }
        if crcLen == 0 {
            // Only Space Bitmap Descriptor (264) may have CRCLength == 0 with CRC == 0.
            guard tagID == TagID.spaceBitmapDescriptor.rawValue && crc == 0 else { return nil }
        } else {
            let computed = crc16(data, start: offset + 16, length: Int(crcLen))
            guard computed == crc else { return nil }
        }

        return DescriptorTag(
            tagID: tagID,
            descriptorVersion: version,
            tagChecksum: checksum,
            tagSerialNumber: serial,
            descriptorCRC: crc,
            descriptorCRCLength: crcLen,
            tagLocation: location
        )
    }

    /// Writes the 16-byte ECMA-167 descriptor tag with CRC-ITU-T and Tag Checksum into `buffer[offset..<offset+16]`.
    public static func stampDescriptorTag(
        into buffer: inout Data,
        offset: Int = 0,
        tagID: TagID,
        location: UInt32,
        crcLength: Int,
        version: UInt16 = tagVersion3,
        serialNumber: UInt16 = 1
    ) {
        guard offset >= 0, offset <= buffer.count - 16 else { return }
        let clampedCRCLen = max(0, min(crcLength, buffer.count - offset - 16, Int(UInt16.max)))
        let crc: UInt16 = clampedCRCLen > 0 ? crc16(buffer, start: offset + 16, length: clampedCRCLen) : 0
        writeUInt16LE(&buffer, offset + 0, tagID.rawValue)
        writeUInt16LE(&buffer, offset + 2, version)
        buffer[buffer.startIndex + offset + 4] = 0
        buffer[buffer.startIndex + offset + 5] = 0
        writeUInt16LE(&buffer, offset + 6, serialNumber)
        writeUInt16LE(&buffer, offset + 8, crc)
        writeUInt16LE(&buffer, offset + 10, UInt16(clampedCRCLen))
        writeUInt32LE(&buffer, offset + 12, location)
        buffer[buffer.startIndex + offset + 4] = tagChecksum(buffer, at: offset)
    }

    // MARK: - Little-Endian Helpers

    public static func readUInt16LE(_ data: Data, _ offset: Int) -> UInt16 {
        guard offset >= 0, offset <= data.count - 2 else { return 0 }
        let offset = data.startIndex + offset
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    public static func readUInt32LE(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset >= 0, offset <= data.count - 4 else { return 0 }
        let offset = data.startIndex + offset
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    public static func readUInt64LE(_ data: Data, _ offset: Int) -> UInt64 {
        guard offset >= 0, offset <= data.count - 8 else { return 0 }
        let lo = UInt64(readUInt32LE(data, offset))
        let hi = UInt64(readUInt32LE(data, offset + 4))
        return lo | (hi << 32)
    }

    public static func writeUInt16LE(_ data: inout Data, _ offset: Int, _ value: UInt16) {
        guard offset >= 0, offset <= data.count - 2 else { return }
        let offset = data.startIndex + offset
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
    }

    public static func writeUInt32LE(_ data: inout Data, _ offset: Int, _ value: UInt32) {
        guard offset >= 0, offset <= data.count - 4 else { return }
        let offset = data.startIndex + offset
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
        data[offset + 2] = UInt8((value >> 16) & 0xFF)
        data[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    public static func writeUInt64LE(_ data: inout Data, _ offset: Int, _ value: UInt64) {
        guard offset >= 0, offset <= data.count - 8 else { return }
        writeUInt32LE(&data, offset, UInt32(value & 0xFFFF_FFFF))
        writeUInt32LE(&data, offset + 4, UInt32((value >> 32) & 0xFFFF_FFFF))
    }

    // MARK: - OSTA CS0 Compressed Unicode Codecs

    /// Use the same normalization and case folding in the editor and on disk.
    public static func comparisonKey(_ raw: String) -> String {
        normalizeUDFName(raw).folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    public static func normalizeUDFName(_ raw: String) -> String {
        raw.precomposedStringWithCanonicalMapping
    }

    /// Encodes a Swift String into OSTA CS0 Compressed Unicode bytes (`0x08` 8-bit Latin-1 or `0x10` 16-bit UTF-16BE).
    public static func encodeCS0(_ string: String, maxBytes: Int? = nil) -> Data {
        if let maxBytes, maxBytes < 1 { return Data() }
        let normalized = normalizeUDFName(string)
        guard !normalized.isEmpty else { return Data() }
        let units = Array(normalized.utf16)
        let fits8Bit = units.allSatisfy { $0 <= 0x00FF }
        if fits8Bit {
            let cap = maxBytes.map { max(0, $0 - 1) } ?? units.count
            let count = min(units.count, cap)
            var out = Data(capacity: 1 + count)
            out.append(0x08)
            for i in 0..<count {
                out.append(UInt8(units[i] & 0xFF))
            }
            return out
        } else {
            let maxUnits = maxBytes.map { max(0, ($0 - 1) / 2) } ?? units.count
            var count = min(units.count, maxUnits)
            // Never split a UTF-16 surrogate pair
            if count > 0 && count < units.count && (units[count - 1] & 0xFC00) == 0xD800 {
                count -= 1
            }
            var out = Data(capacity: 1 + count * 2)
            out.append(0x10)
            for i in 0..<count {
                out.append(UInt8((units[i] >> 8) & 0xFF))
                out.append(UInt8(units[i] & 0xFF))
            }
            return out
        }
    }

    /// Strictly encodes a UDF filename into OSTA CS0 bytes, throwing instead of silently truncating
    /// if the NFC-normalized name is empty or exceeds `maxBytes` (255 bytes = full ECMA-167 FID L_FI UInt8 range).
    public static func encodeCS0Strict(_ string: String, maxBytes: Int = 255) throws -> Data {
        let normalized = normalizeUDFName(string)
        guard !normalized.isEmpty else {
            throw BurnEngineError.burnFailed("UDF 文件名不能为空。")
        }
        let encoded = encodeCS0(normalized, maxBytes: nil)
        guard encoded.count <= maxBytes else {
            throw BurnEngineError.burnFailed("UDF 文件名「\(normalized)」编码后超过 \(maxBytes) 字节上限（实际 \(encoded.count) 字节），已拒绝截断。")
        }
        return encoded
    }

    /// Encodes a fixed-width ECMA-167 `dstring` (size `length`, last byte = byte count including compression ID).
    public static func encodeDString(_ string: String, length: Int) -> Data {
        guard (1...sectorSize).contains(length) else { return Data() }
        var out = Data(count: length)
        guard length >= 2, !string.isEmpty else { return out }
        let encoded = encodeCS0(string, maxBytes: min(Int(UInt8.max), length - 1))
        out.replaceSubrange(0..<encoded.count, with: encoded)
        out[length - 1] = UInt8(encoded.count)
        return out
    }

    /// Decodes OSTA CS0 Compressed Unicode bytes (without trailing dstring length byte).
    public static func decodeCS0(_ bytes: Data) -> String {
        guard !bytes.isEmpty else { return "" }
        let compID = bytes[bytes.startIndex]
        let payload = bytes.dropFirst()
        switch compID {
        case 0x08, 0xFE:
            return String(bytes: payload, encoding: .isoLatin1) ?? ""
        case 0x10, 0xFF:
            let evenCount = payload.count & ~1
            guard evenCount > 0 else { return "" }
            let slice = payload.prefix(evenCount)
            return String(data: Data(slice), encoding: .utf16BigEndian) ?? ""
        default:
            return String(data: bytes, encoding: .utf8) ?? ""
        }
    }

    /// Decodes a fixed-width ECMA-167 `dstring`.
    public static func decodeDString(_ data: Data, offset: Int, length: Int) -> String {
        guard offset >= 0, length >= 2, offset <= data.count - length else { return "" }
        let offset = data.startIndex + offset
        let usedLen = Int(data[offset + length - 1])
        guard usedLen > 0, usedLen < length else { return "" }
        return decodeCS0(data.subdata(in: offset..<(offset + usedLen)))
    }

    // MARK: - CHARSPEC, EntityID, Timestamp, Extent/AD Builders

    public static func makeCS0Charspec() -> Data {
        var out = Data(count: 64)
        out[0] = 0 // CS0
        let label = Array("OSTA Compressed Unicode".utf8)
        out.replaceSubrange(1..<(1 + label.count), with: label)
        return out
    }

    public static func makeDomainEntityID(udfRevision: UInt16 = revision201, domainFlags: UInt8 = 0) -> Data {
        var out = Data(count: 32)
        let id = Array("*OSTA UDF Compliant".utf8)
        out.replaceSubrange(1..<(1 + id.count), with: id)
        writeUInt16LE(&out, 24, udfRevision)
        out[26] = domainFlags
        return out
    }

    public static func makeUDFEntityID(_ name: String, udfRevision: UInt16 = revision201, osClass: UInt8 = 0x03, osID: UInt8 = 0x01) -> Data {
        var out = Data(count: 32)
        let id = Array(name.utf8.prefix(23))
        out.replaceSubrange(1..<(1 + id.count), with: id)
        writeUInt16LE(&out, 24, udfRevision)
        out[26] = osClass
        out[27] = osID
        return out
    }

    public static func makeImplEntityID(_ name: String = "*DiscDeck Mac UDF", osClass: UInt8 = 0x03, osID: UInt8 = 0x01) -> Data {
        var out = Data(count: 32)
        let id = Array(name.utf8.prefix(23))
        out.replaceSubrange(1..<(1 + id.count), with: id)
        out[24] = osClass
        out[25] = osID
        return out
    }

    public static func makeRawEntityID(_ name: String) -> Data {
        var out = Data(count: 32)
        let id = Array(name.utf8.prefix(23))
        out.replaceSubrange(1..<(1 + id.count), with: id)
        return out
    }

    public static func encodeTimestamp(_ date: Date = Date(), timeZone: TimeZone = .current) -> Data {
        var out = Data(count: 12)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: date)
        let tzMinutes = max(-1440, min(1440, timeZone.secondsFromGMT(for: date) / 60))
        let typeAndTZ: UInt16 = (1 << 12) | UInt16(bitPattern: Int16(tzMinutes) & 0x0FFF)
        writeUInt16LE(&out, 0, typeAndTZ)
        writeUInt16LE(&out, 2, UInt16(bitPattern: Int16(clamping: comps.year ?? 2026)))
        out[4] = UInt8(comps.month ?? 1)
        out[5] = UInt8(comps.day ?? 1)
        out[6] = UInt8(comps.hour ?? 0)
        out[7] = UInt8(comps.minute ?? 0)
        out[8] = UInt8(comps.second ?? 0)
        let usec = (comps.nanosecond ?? 0) / 1000
        out[9] = UInt8((usec / 10_000) % 100)
        out[10] = UInt8((usec / 100) % 100)
        out[11] = UInt8(usec % 100)
        return out
    }

    public static func decodeTimestamp(_ data: Data, offset: Int) -> Date? {
        guard offset >= 0, offset <= data.count - 12 else { return nil }
        let typeAndTZ = readUInt16LE(data, offset)
        var tz = Int(typeAndTZ & 0x0FFF)
        if tz >= 0x800 { tz -= 0x1000 }
        if tz < -1440 || tz > 1440 { tz = 0 }
        let year = Int(Int16(bitPattern: readUInt16LE(data, offset + 2)))
        let offset = data.startIndex + offset
        let month = Int(data[offset + 4])
        let day = Int(data[offset + 5])
        let hour = Int(data[offset + 6])
        let minute = Int(data[offset + 7])
        let second = Int(data[offset + 8])
        guard year >= 1970, year <= 2200, (1...12).contains(month), (1...31).contains(day),
              hour < 24, minute < 60, second <= 60 else { return nil }
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone(secondsFromGMT: tz * 60)
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return comps.date
    }

    public static func writeExtentAd(_ data: inout Data, _ offset: Int, _ ext: ExtentAd) {
        guard offset >= 0, offset <= data.count - 8 else { return }
        writeUInt32LE(&data, offset, ext.length)
        writeUInt32LE(&data, offset + 4, ext.location)
    }

    public static func readExtentAd(_ data: Data, _ offset: Int) -> ExtentAd {
        guard offset >= 0, offset <= data.count - 8 else { return .init(length: 0, location: 0) }
        return ExtentAd(length: readUInt32LE(data, offset), location: readUInt32LE(data, offset + 4))
    }

    public static func writeShortAd(_ data: inout Data, _ offset: Int, _ ad: ShortAd) {
        guard offset >= 0, offset <= data.count - 8 else { return }
        writeUInt32LE(&data, offset, ad.rawLength)
        writeUInt32LE(&data, offset + 4, ad.position)
    }

    public static func readShortAd(_ data: Data, _ offset: Int) -> ShortAd {
        guard offset >= 0, offset <= data.count - 8 else { return .init(rawLength: 0, position: 0) }
        return ShortAd(rawLength: readUInt32LE(data, offset), position: readUInt32LE(data, offset + 4))
    }

    public static func writeLongAd(_ data: inout Data, _ offset: Int, _ ad: LongAd) {
        guard offset >= 0, offset <= data.count - 16 else { return }
        writeUInt32LE(&data, offset, ad.rawLength)
        writeUInt32LE(&data, offset + 4, ad.location.logicalBlockNumber)
        writeUInt16LE(&data, offset + 8, ad.location.partitionReferenceNumber)
        // ImplementationUse (6 bytes): [0..1] flags = 0, [2..5] ADImpUse.uniqueID (for FID ICB)
        writeUInt16LE(&data, offset + 10, 0)
        writeUInt32LE(&data, offset + 12, ad.uniqueID)
    }

    public static func readLongAd(_ data: Data, _ offset: Int) -> LongAd {
        guard offset >= 0, offset <= data.count - 16 else { return .init(rawLength: 0, location: .init(logicalBlockNumber: 0, partitionReferenceNumber: 0)) }
        return LongAd(
            rawLength: readUInt32LE(data, offset),
            location: LBAddr(
                logicalBlockNumber: readUInt32LE(data, offset + 4),
                partitionReferenceNumber: readUInt16LE(data, offset + 8)
            ),
            uniqueID: readUInt32LE(data, offset + 12)
        )
    }

    // MARK: - Volume Recognition Sequence (VRS: BEA01 / NSR03 / TEA01)

    public static func buildVRSSector(identifier: String) -> Data {
        var sector = Data(count: sectorSize)
        sector[0] = 0x00 // Structure Type
        let idBytes = Array(identifier.utf8.prefix(5))
        sector.replaceSubrange(1..<(1 + idBytes.count), with: idBytes)
        sector[6] = 0x01 // Structure Version
        return sector
    }

    // MARK: - Volume & Anchor Descriptors (Volume Space: TagLocation = Absolute LBA)

    public static func buildAVDP(
        location: UInt32,
        mainVDS: ExtentAd,
        reserveVDS: ExtentAd,
        serialNumber: UInt16 = 1
    ) -> Data {
        var sector = Data(count: sectorSize)
        writeExtentAd(&sector, 16, mainVDS)
        writeExtentAd(&sector, 24, reserveVDS)
        stampDescriptorTag(into: &sector, tagID: .anchorVolumeDescriptorPointer, location: location, crcLength: 512 - 16, serialNumber: serialNumber)
        return sector
    }

    public static func buildPVD(
        location: UInt32,
        vdsNumber: UInt32 = 1,
        volumeIdentifier: String,
        volumeSetIdentifier: String,
        timestamp: Date,
        serialNumber: UInt16 = 1
    ) -> Data {
        var sector = Data(count: sectorSize)
        writeUInt32LE(&sector, 16, vdsNumber)
        writeUInt32LE(&sector, 20, 0) // PrimaryVolumeDescriptorNumber
        sector.replaceSubrange(24..<56, with: encodeDString(volumeIdentifier, length: 32))
        writeUInt16LE(&sector, 56, 1) // VolumeSequenceNumber
        writeUInt16LE(&sector, 58, 1) // MaximumVolumeSequenceNumber
        writeUInt16LE(&sector, 60, 2) // InterchangeLevel
        writeUInt16LE(&sector, 62, 3) // MaximumInterchangeLevel
        writeUInt32LE(&sector, 64, 1) // CharacterSetList (CS0)
        writeUInt32LE(&sector, 68, 1) // MaximumCharacterSetList
        sector.replaceSubrange(72..<200, with: encodeDString(volumeSetIdentifier, length: 128))
        let cs0 = makeCS0Charspec()
        sector.replaceSubrange(200..<264, with: cs0) // DescriptorCharacterSet
        sector.replaceSubrange(264..<328, with: cs0) // ExplanatoryCharacterSet
        // VolumeAbstract (328..335), VolumeCopyrightNotice (336..343) = 0
        sector.replaceSubrange(344..<376, with: makeImplEntityID("*DiscDeck Mac UDF")) // ApplicationIdentifier
        sector.replaceSubrange(376..<388, with: encodeTimestamp(timestamp))
        sector.replaceSubrange(388..<420, with: makeImplEntityID("*DiscDeck Mac UDF")) // ImplementationIdentifier
        // PredecessorVDSLocation = 0, Flags = 0 (bit 0 = 0: volume set ID not common across volumes)
        stampDescriptorTag(into: &sector, tagID: .primaryVolumeDescriptor, location: location, crcLength: 512 - 16, serialNumber: serialNumber)
        return sector
    }

    public static func buildIUVD(
        location: UInt32,
        vdsNumber: UInt32 = 2,
        logicalVolumeIdentifier: String,
        info1: String = "DiscDeck",
        info2: String = "",
        info3: String = "",
        udfRevision: UInt16 = revision201,
        serialNumber: UInt16 = 1
    ) -> Data {
        var sector = Data(count: sectorSize)
        writeUInt32LE(&sector, 16, vdsNumber)
        sector.replaceSubrange(20..<52, with: makeUDFEntityID("*UDF LV Info", udfRevision: udfRevision))
        // LVInformation (starts at offset 52, total 460 bytes):
        sector.replaceSubrange(52..<116, with: makeCS0Charspec()) // LVICharset
        sector.replaceSubrange(116..<244, with: encodeDString(logicalVolumeIdentifier, length: 128))
        sector.replaceSubrange(244..<280, with: encodeDString(info1, length: 36))
        sector.replaceSubrange(280..<316, with: encodeDString(info2, length: 36))
        sector.replaceSubrange(316..<352, with: encodeDString(info3, length: 36))
        sector.replaceSubrange(352..<384, with: makeImplEntityID("*DiscDeck Mac UDF"))
        stampDescriptorTag(into: &sector, tagID: .implementationUseVolumeDescriptor, location: location, crcLength: 512 - 16, serialNumber: serialNumber)
        return sector
    }

    public static func buildPD(
        location: UInt32,
        vdsNumber: UInt32 = 3,
        partitionNumber: UInt16 = 0,
        accessType: PartitionAccessType,
        partitionStart: UInt32,
        partitionLength: UInt32,
        unallocatedSpaceBitmap: ShortAd? = nil,
        serialNumber: UInt16 = 1
    ) -> Data {
        var sector = Data(count: sectorSize)
        writeUInt32LE(&sector, 16, vdsNumber)
        writeUInt16LE(&sector, 20, 0x0001) // PartitionFlags: bit 0 = Volume Space Allocated
        writeUInt16LE(&sector, 22, partitionNumber)
        sector.replaceSubrange(24..<56, with: makeRawEntityID("+NSR03")) // PartitionContents (UDF 2.00+)
        // PartitionContentsUse (128 bytes at offset 56..183): Partition Header Descriptor (ECMA-167 §4/14.3)
        // [56..63] UnallocatedSpaceTable, [64..71] UnallocatedSpaceBitmap, [72..79] PartitionIntegrityTable,
        // [80..87] FreedSpaceTable, [88..95] FreedSpaceBitmap
        if let bitmap = unallocatedSpaceBitmap {
            writeShortAd(&sector, 64, bitmap)
        }
        writeUInt32LE(&sector, 184, accessType.rawValue)
        writeUInt32LE(&sector, 188, partitionStart)
        writeUInt32LE(&sector, 192, partitionLength)
        sector.replaceSubrange(196..<228, with: makeImplEntityID("*DiscDeck Mac UDF"))
        stampDescriptorTag(into: &sector, tagID: .partitionDescriptor, location: location, crcLength: 512 - 16, serialNumber: serialNumber)
        return sector
    }

    public static func buildLVD(
        location: UInt32,
        vdsNumber: UInt32 = 4,
        logicalVolumeIdentifier: String,
        fsdLocation: LongAd,
        integrityExtent: ExtentAd,
        includeVirtualPartitionMap: Bool,
        sparableConfig: (packetLength: UInt16, tableSizeBytes: UInt32, tableLocations: [UInt32])? = nil,
        udfRevision: UInt16 = revision201,
        serialNumber: UInt16 = 1
    ) -> Data {
        var sector = Data(count: sectorSize)
        writeUInt32LE(&sector, 16, vdsNumber)
        sector.replaceSubrange(20..<84, with: makeCS0Charspec())
        sector.replaceSubrange(84..<212, with: encodeDString(logicalVolumeIdentifier, length: 128))
        writeUInt32LE(&sector, 212, UInt32(sectorSize)) // LogicalBlockSize = 2048
        sector.replaceSubrange(216..<248, with: makeDomainEntityID(udfRevision: udfRevision))
        writeLongAd(&sector, 248, fsdLocation) // LogicalVolumeContentsUse -> FSD LongAd

        let mapTableLen: UInt32
        let numMaps: UInt32
        if let sparable = sparableConfig {
            mapTableLen = 64
            numMaps = 1
            // Partition Map 0: Type 2 Sparable Partition Map (64 bytes at offset 440..503)
            sector[440] = 2     // PartitionMapType = 2
            sector[441] = 64    // PartitionMapLength = 64
            sector.replaceSubrange(444..<476, with: makeUDFEntityID("*UDF Sparable Partition", udfRevision: udfRevision))
            writeUInt16LE(&sector, 476, 1) // VolumeSequenceNumber = 1
            writeUInt16LE(&sector, 478, 0) // PartitionNumber = 0
            writeUInt16LE(&sector, 480, sparable.packetLength)
            let tblCount = min(4, sparable.tableLocations.count)
            sector[482] = UInt8(tblCount)
            sector[483] = 0
            writeUInt32LE(&sector, 484, sparable.tableSizeBytes)
            for i in 0..<tblCount {
                writeUInt32LE(&sector, 488 + i * 4, sparable.tableLocations[i])
            }
        } else {
            mapTableLen = includeVirtualPartitionMap ? 70 : 6
            numMaps = includeVirtualPartitionMap ? 2 : 1
            // Partition Map 0: Type 1 Physical Partition Map (6 bytes at offset 440)
            sector[440] = 1     // PartitionMapType = 1
            sector[441] = 6     // PartitionMapLength = 6
            writeUInt16LE(&sector, 442, 1) // VolumeSequenceNumber = 1
            writeUInt16LE(&sector, 444, 0) // PartitionNumber = 0

            if includeVirtualPartitionMap {
                // Partition Map 1: Type 2 Virtual Partition Map (64 bytes at offset 446..509)
                sector[446] = 2     // PartitionMapType = 2
                sector[447] = 64    // PartitionMapLength = 64
                sector.replaceSubrange(450..<482, with: makeUDFEntityID("*UDF Virtual Partition", udfRevision: udfRevision))
                writeUInt16LE(&sector, 482, 1) // VolumeSequenceNumber = 1
                writeUInt16LE(&sector, 484, 0) // PartitionNumber = 0
            }
        }
        writeUInt32LE(&sector, 264, mapTableLen)
        writeUInt32LE(&sector, 268, numMaps)
        sector.replaceSubrange(272..<304, with: makeImplEntityID("*DiscDeck Mac UDF"))
        // ImplementationUse: 128 bytes at 304..431 (zeros)
        writeExtentAd(&sector, 432, integrityExtent)

        let descLen = 440 + Int(mapTableLen)
        stampDescriptorTag(into: &sector, tagID: .logicalVolumeDescriptor, location: location, crcLength: descLen - 16, serialNumber: serialNumber)
        return sector
    }

    /// Builds a UDF 2.01 Sparing Table (`Tag = 0`, `*UDF Sparing Table`, OSTA UDF §2.2.11) for DVD+RW / DVD-RW defect management.
    static func sparingTableEntryCount(_ data: Data, at lba: UInt32) -> Int? {
        guard data.count >= 56 else { return nil }
        let count = Int(readUInt16LE(data, 48))
        let length = 40 + count * 8  // header excluding descriptor tag, plus entries
        guard let tag = parseAndVerifyTag(data, expectedLocation: lba, maxLength: data.count,
                                          minimumCRCLength: length),
              tag.tagID == 0,
              data.dropFirst(17).prefix(23).prefix(while: { $0 != 0 }).elementsEqual("*UDF Sparing Table".utf8)
        else { return nil }
        return count
    }

    public static func buildSparingTable(
        location: UInt32,
        sparingPacketLocations: [UInt32],
        udfRevision: UInt16 = revision201,
        serialNumber: UInt16 = 1
    ) -> Data {
        buildSparingTable(location: location, entries: sparingPacketLocations.map { (0xFFFF_FFFF, $0) },
                          sequence: 0, udfRevision: udfRevision, serialNumber: serialNumber)
    }

    static func buildSparingTable(location: UInt32, entries: [(original: UInt32, mapped: UInt32)],
                                  sequence: UInt32, udfRevision: UInt16, serialNumber: UInt16) -> Data {
        let entryCount = entries.count
        // OSTA UDF 2.01 §2.2.11: Tag(16) + EntityID(32) + RT_L(2) + Reserved(2) + SeqNum(4) = 56 bytes header
        let usedBytes = 56 + entryCount * 8
        let sectors = (usedBytes + sectorSize - 1) / sectorSize
        var data = Data(count: sectors * sectorSize)
        data.replaceSubrange(16..<48, with: makeUDFEntityID("*UDF Sparing Table", udfRevision: udfRevision))
        writeUInt16LE(&data, 48, UInt16(entryCount)) // RelocationTableLength
        writeUInt16LE(&data, 50, 0)                  // Reserved
        writeUInt32LE(&data, 52, sequence)
        for (i, entry) in entries.enumerated() {
            let off = 56 + i * 8
            writeUInt32LE(&data, off, entry.original)
            writeUInt32LE(&data, off + 4, entry.mapped)
        }
        // Tag Identifier = 0 for Sparing Table per OSTA UDF §2.2.11
        let crcLen = usedBytes - 16
        let crc = crc16(data, start: 16, length: crcLen)
        writeUInt16LE(&data, 0, 0) // TagID = 0
        writeUInt16LE(&data, 2, tagVersion3)
        data[4] = 0
        data[5] = 0
        writeUInt16LE(&data, 6, serialNumber)
        writeUInt16LE(&data, 8, crc)
        writeUInt16LE(&data, 10, UInt16(crcLen))
        writeUInt32LE(&data, 12, location)
        data[4] = tagChecksum(data, at: 0)
        return data
    }

    public static func buildUSD(location: UInt32, vdsNumber: UInt32 = 5, serialNumber: UInt16 = 1) -> Data {
        var sector = Data(count: sectorSize)
        writeUInt32LE(&sector, 16, vdsNumber)
        writeUInt32LE(&sector, 20, 0) // NumberOfAllocationDescriptors = 0
        stampDescriptorTag(into: &sector, tagID: .unallocatedSpaceDescriptor, location: location, crcLength: 24 - 16, serialNumber: serialNumber)
        return sector
    }

    public static func buildTD(location: UInt32, serialNumber: UInt16 = 1) -> Data {
        var sector = Data(count: sectorSize)
        stampDescriptorTag(into: &sector, tagID: .terminatingDescriptor, location: location, crcLength: 512 - 16, serialNumber: serialNumber)
        return sector
    }

    public static func buildLVID(
        location: UInt32,
        timestamp: Date,
        integrityType: UInt32, // 0 = Open, 1 = Close
        nextUniqueID: UInt64,
        freeSpaceTable: [UInt32],
        sizeTable: [UInt32],
        numberOfFiles: UInt32,
        numberOfDirectories: UInt32,
        udfRevision: UInt16 = revision201,
        serialNumber: UInt16 = 1
    ) throws -> Data {
        guard freeSpaceTable.count == sizeTable.count, freeSpaceTable.count <= (sectorSize - 80 - 46) / 8 else {
            throw BurnEngineError.burnFailed("UDF 分区数量不匹配或完整性描述符超出扇区容量。")
        }
        let nPart = freeSpaceTable.count
        var sector = Data(count: sectorSize)
        sector.replaceSubrange(16..<28, with: encodeTimestamp(timestamp))
        writeUInt32LE(&sector, 28, integrityType)
        writeExtentAd(&sector, 32, ExtentAd(length: 0, location: 0)) // NextIntegrityExtent
        // LogicalVolumeContentsUse (32 bytes at 40..71): [40..47] = UniqueID
        writeUInt64LE(&sector, 40, nextUniqueID)
        writeUInt32LE(&sector, 72, UInt32(nPart)) // NumberOfPartitions
        let implUseLen: UInt32 = 46               // OSTA UDF LVIDImplementationUse minimum size
        writeUInt32LE(&sector, 76, implUseLen)

        var cursor = 80
        for f in freeSpaceTable {
            writeUInt32LE(&sector, cursor, f)
            cursor += 4
        }
        for s in sizeTable {
            writeUInt32LE(&sector, cursor, s)
            cursor += 4
        }

        // LVIDImplementationUse (46 bytes):
        sector.replaceSubrange(cursor..<(cursor + 32), with: makeImplEntityID("*DiscDeck Mac UDF"))
        writeUInt32LE(&sector, cursor + 32, numberOfFiles)
        writeUInt32LE(&sector, cursor + 36, numberOfDirectories)
        writeUInt16LE(&sector, cursor + 40, udfRevision) // MinimumUDFReadRevision
        writeUInt16LE(&sector, cursor + 42, udfRevision) // MinimumUDFWriteRevision
        writeUInt16LE(&sector, cursor + 44, udfRevision) // MaximumUDFWriteRevision

        let totalLen = cursor + Int(implUseLen)
        stampDescriptorTag(into: &sector, tagID: .logicalVolumeIntegrityDescriptor, location: location, crcLength: totalLen - 16, serialNumber: serialNumber)
        return sector
    }

    // MARK: - Partition-Space Descriptors (FSD, FE, EFE, FID, Space Bitmap, VAT)

    public static func buildFSD(
        tagLocation: UInt32,
        timestamp: Date,
        logicalVolumeIdentifier: String,
        fileSetIdentifier: String = "DiscDeckFileSet",
        rootDirectoryICB: LongAd,
        systemStreamDirectory: LongAd? = nil,
        udfRevision: UInt16 = revision201,
        serialNumber: UInt16 = 1
    ) -> Data {
        var sector = Data(count: sectorSize)
        sector.replaceSubrange(16..<28, with: encodeTimestamp(timestamp))
        writeUInt16LE(&sector, 28, 3) // InterchangeLevel
        writeUInt16LE(&sector, 30, 3) // MaximumInterchangeLevel
        writeUInt32LE(&sector, 32, 1) // CharacterSetList
        writeUInt32LE(&sector, 36, 1) // MaximumCharacterSetList
        writeUInt32LE(&sector, 40, 0) // FileSetNumber
        writeUInt32LE(&sector, 44, 0) // FileSetDescriptorNumber
        let cs0 = makeCS0Charspec()
        sector.replaceSubrange(48..<112, with: cs0)
        sector.replaceSubrange(112..<240, with: encodeDString(logicalVolumeIdentifier, length: 128))
        sector.replaceSubrange(240..<304, with: cs0)
        sector.replaceSubrange(304..<336, with: encodeDString(fileSetIdentifier, length: 32))
        // CopyrightFileIdentifier (336..367), AbstractFileIdentifier (368..399) = 0
        writeLongAd(&sector, 400, rootDirectoryICB)
        sector.replaceSubrange(416..<448, with: makeDomainEntityID(udfRevision: udfRevision))
        if let systemStreamDirectory { writeLongAd(&sector, 464, systemStreamDirectory) }
        stampDescriptorTag(into: &sector, tagID: .fileSetDescriptor, location: tagLocation, crcLength: 512 - 16, serialNumber: serialNumber)
        return sector
    }

    /// Builds a 4-byte-aligned File Identifier Descriptor (Tag 257).
    public static func buildFID(
        tagLocation: UInt32,
        fileCharacteristics: UInt8, // 0x02 = Dir, 0x04 = Deleted, 0x08 = Parent
        icb: LongAd,
        name: String?,              // nil for Parent FID (L_FI = 0)
        serialNumber: UInt16 = 1
    ) -> Data {
        let nameData: Data = name.map { encodeCS0($0, maxBytes: 255) } ?? Data()
        let unpadded = 38 + nameData.count
        let paddedLen = (unpadded + 3) & ~3
        var fid = Data(count: paddedLen)
        writeUInt16LE(&fid, 16, 1) // FileVersionNumber = 1
        fid[18] = fileCharacteristics
        fid[19] = UInt8(nameData.count)
        writeLongAd(&fid, 20, icb)
        writeUInt16LE(&fid, 36, 0) // LengthOfImplementationUse = 0
        if !nameData.isEmpty {
            fid.replaceSubrange(38..<(38 + nameData.count), with: nameData)
        }
        stampDescriptorTag(into: &fid, tagID: .fileIdentifierDescriptor, location: tagLocation, crcLength: paddedLen - 16, serialNumber: serialNumber)
        return fid
    }

    /// Maximum bytes of allocation descriptors (or inline data) that fit inside a single-sector FE/EFE.
    public static func maxInlineAllocationDescriptorBytes(extended: Bool) -> Int {
        sectorSize - (extended ? 216 : 176)
    }

    /// Builds an Extended File Entry (Tag 266, header = 216 bytes) or standard File Entry (Tag 261, header = 176 bytes).
    /// - Note: Standard cross-OS UDF 2.01 tools (including macOS `newfs_udf` and Windows UDF) use Tag 261 for VAT ICB (`fileType = 248`) and Tag 266 (or 261) for files/directories.
    public static func buildFileEntry(
        extended: Bool,
        tagLocation: UInt32,
        fileType: ICBFileType,
        adType: AllocationDescriptorType,
        fileLinkCount: UInt16,
        informationLength: UInt64,
        logicalBlocksRecorded: UInt64,
        timestamp: Date,
        uniqueID: UInt64,
        permissions: UInt32 = 0x14A5, // rwx r-x r-x (owner/group/other)
        allocationDescriptors: Data,
        system: Bool = false,
        serialNumber: UInt16 = 1
    ) throws -> Data {
        let headerSize = extended ? 216 : 176
        let maxADBytes = sectorSize - headerSize
        guard allocationDescriptors.count <= maxADBytes else {
            throw BurnEngineError.burnFailed("文件的 UDF 分配描述符超出单扇区容量，已停止制作。")
        }
        var sector = Data(count: sectorSize)

        // ICBTag (20 bytes at offset 16..35)
        writeUInt32LE(&sector, 16, 0) // PriorRecordedNumberOfDirectEntries
        writeUInt16LE(&sector, 20, 4) // StrategyType = 4 (direct)
        writeUInt16LE(&sector, 22, 0) // StrategyParameter
        writeUInt16LE(&sector, 24, 1) // MaximumNumberOfEntries = 1
        sector[26] = 0                // Reserved
        sector[27] = fileType.rawValue
        // ParentICBLocation (28..33) = 0
        // ICB Flags: bits 0..2 = adType; bit 5 = Non-relocatable (0), bit 6 = Archive (0), bit 7 = SetUID, etc.
        let icbFlags: UInt16 = (adType.rawValue & 0x07) | (system ? 0x400 : 0)
        writeUInt16LE(&sector, 34, icbFlags)

        writeUInt32LE(&sector, 36, 0xFFFF_FFFF) // UID = -1 (undefined, cross-platform standard)
        writeUInt32LE(&sector, 40, 0xFFFF_FFFF) // GID = -1 (undefined)
        writeUInt32LE(&sector, 44, permissions)
        writeUInt16LE(&sector, 48, fileLinkCount)
        sector[50] = 0 // RecordFormat
        sector[51] = 0 // RecordDisplayAttributes
        writeUInt32LE(&sector, 52, 0) // RecordLength
        writeUInt64LE(&sector, 56, informationLength)

        let ts = encodeTimestamp(timestamp)
        if extended {
            // Extended File Entry (Tag 266):
            writeUInt64LE(&sector, 64, informationLength) // ObjectSize
            writeUInt64LE(&sector, 72, logicalBlocksRecorded)
            sector.replaceSubrange(80..<92, with: ts)     // AccessTime
            sector.replaceSubrange(92..<104, with: ts)    // ModificationTime
            sector.replaceSubrange(104..<116, with: ts)   // CreationTime
            sector.replaceSubrange(116..<128, with: ts)   // AttributeTime
            writeUInt32LE(&sector, 128, 1)                // Checkpoint = 1
            // Reserved (132..135) = 0
            // ExtendedAttributeICB (136..151) = 0, StreamDirectoryICB (152..167) = 0
            sector.replaceSubrange(168..<200, with: makeImplEntityID("*DiscDeck Mac UDF"))
            writeUInt64LE(&sector, 200, uniqueID)
            writeUInt32LE(&sector, 208, 0) // LengthOfExtendedAttributes
            writeUInt32LE(&sector, 212, UInt32(allocationDescriptors.count))
        } else {
            // Standard File Entry (Tag 261):
            writeUInt64LE(&sector, 64, logicalBlocksRecorded)
            sector.replaceSubrange(72..<84, with: ts)     // AccessTime
            sector.replaceSubrange(84..<96, with: ts)     // ModificationTime
            sector.replaceSubrange(96..<108, with: ts)    // AttributeTime
            writeUInt32LE(&sector, 108, 1)                // Checkpoint = 1
            // ExtendedAttributeICB (112..127) = 0
            sector.replaceSubrange(128..<160, with: makeImplEntityID("*DiscDeck Mac UDF"))
            writeUInt64LE(&sector, 160, uniqueID)
            writeUInt32LE(&sector, 168, 0) // LengthOfExtendedAttributes
            writeUInt32LE(&sector, 172, UInt32(allocationDescriptors.count))
        }

        let copyLen = min(allocationDescriptors.count, sectorSize - headerSize)
        if copyLen > 0 {
            sector.replaceSubrange(headerSize..<(headerSize + copyLen), with: allocationDescriptors.prefix(copyLen))
        }

        let totalLen = headerSize + copyLen
        stampDescriptorTag(
            into: &sector,
            tagID: extended ? .extendedFileEntry : .fileEntry,
            location: tagLocation,
            crcLength: totalLen - 16,
            serialNumber: serialNumber
        )
        return sector
    }

    /// Builds a UDF 2.00+ Virtual Allocation Table payload (152-byte header + optional 32-byte implUse + `[UInt32]` entries)
    /// per OSTA UDF 2.01 §2.2.11.
    public static func buildVAT200Data(
        logicalVolumeIdentifier: String,
        previousVATICBLocation: UInt32,
        numberOfFiles: UInt32,
        numberOfDirectories: UInt32,
        entries: [UInt32],
        udfRevision: UInt16 = revision201,
        includeImplementationUse: Bool = true
    ) -> Data {
        let implUse = includeImplementationUse ? makeImplEntityID("*DiscDeck Mac UDF") : Data()
        let headerLen = 152 + implUse.count
        var data = Data(count: headerLen + entries.count * 4)
        writeUInt16LE(&data, 0, UInt16(headerLen))
        writeUInt16LE(&data, 2, UInt16(implUse.count))
        data.replaceSubrange(4..<132, with: encodeDString(logicalVolumeIdentifier, length: 128))
        writeUInt32LE(&data, 132, previousVATICBLocation)
        writeUInt32LE(&data, 136, numberOfFiles)
        writeUInt32LE(&data, 140, numberOfDirectories)
        writeUInt16LE(&data, 144, udfRevision) // minUDFReadRevision
        writeUInt16LE(&data, 146, udfRevision) // minUDFWriteRevision
        writeUInt16LE(&data, 148, udfRevision) // maxUDFWriteRevision
        writeUInt16LE(&data, 150, 0)           // reserved
        if !implUse.isEmpty {
            data.replaceSubrange(152..<(152 + implUse.count), with: implUse)
        }
        var cursor = headerLen
        for pbn in entries {
            writeUInt32LE(&data, cursor, pbn)
            cursor += 4
        }
        return data
    }

    /// Builds a Space Bitmap Descriptor (Tag 264) for Overwritable UDF 2.01 media (DVD+RW / DVD-RAM / BD-RE).
    /// Bit = `1` means FREE / unallocated; Bit = `0` means ALLOCATED.
    public static func buildSpaceBitmap(
        tagLocation: UInt32,
        totalPartitionBlocks: UInt32,
        allocatedRanges: [Range<UInt32>],
        serialNumber: UInt16 = 1
    ) -> Data {
        let bitmapBytes = Int((UInt64(totalPartitionBlocks) + 7) / 8)
        let totalRawBytes = 24 + bitmapBytes
        let totalSectors = (totalRawBytes + sectorSize - 1) / sectorSize
        var data = Data(repeating: 0xFF, count: totalSectors * sectorSize)
        data.resetBytes(in: 0..<24)
        data.resetBytes(in: totalRawBytes..<data.count)
        let tailBits = Int(totalPartitionBlocks) % 8
        if tailBits != 0 { data[totalRawBytes - 1] = UInt8((1 << tailBits) - 1) }
        writeUInt32LE(&data, 16, totalPartitionBlocks)
        writeUInt32LE(&data, 20, UInt32(bitmapBytes))

        // Clear complete bytes in bulk. Only the two boundary bytes require
        // individual bit operations, even for large Blu-ray partitions.
        for range in allocatedRanges {
            var bit = Int(range.lowerBound)
            let end = min(Int(range.upperBound), Int(totalPartitionBlocks))
            guard bit < end else { continue }
            while bit < end && bit % 8 != 0 {
                data[24 + bit / 8] &= ~UInt8(1 << (bit % 8))
                bit += 1
            }
            if end - bit >= 8 {
                data.resetBytes(in: (24 + bit / 8)..<(24 + end / 8))
                bit = end / 8 * 8
            }
            while bit < end {
                data[24 + bit / 8] &= ~UInt8(1 << (bit % 8))
                bit += 1
            }
        }

        // Per ECMA-167 §4/14.12 and OSTA UDF 2.01 §2.3.12, Space Bitmap may have CRCLength = 0, CRC = 0
        // because it spans multiple sectors.
        stampDescriptorTag(
            into: &data,
            tagID: .spaceBitmapDescriptor,
            location: tagLocation,
            crcLength: 0,
            serialNumber: serialNumber
        )
        return data
    }

    /// Splits a contiguous byte length into ECMA-167 allocation descriptors (each AD maxes out at `<= 0x3FFF_F800` bytes, sector-aligned!).
    public static let maxSingleExtentBytes: UInt64 = 0x3FFF_F800 // 1,073,739,776 bytes (block-aligned < 1 GiB)

    private static func checkExtent(startingPBN: UInt32, byteLength: UInt64) throws {
        if byteLength > 0, (byteLength - 1) / UInt64(sectorSize) > UInt64(UInt32.max - startingPBN) {
            throw BurnEngineError.burnFailed("UDF 文件范围超出了分区可寻址的扇区。")
        }
    }

    public static func encodeLongADs(startingPBN: UInt32, byteLength: UInt64, partitionRef: UInt16 = 0) throws -> Data {
        try checkExtent(startingPBN: startingPBN, byteLength: byteLength)
        guard byteLength > 0 else { return Data() }
        var out = Data()
        var remaining = byteLength
        var pbn = startingPBN
        while remaining > 0 {
            let chunk = min(remaining, maxSingleExtentBytes)
            var adBuf = Data(count: 16)
            writeLongAd(&adBuf, 0, LongAd(byteLength: UInt32(chunk), location: LBAddr(logicalBlockNumber: pbn, partitionReferenceNumber: partitionRef)))
            out.append(adBuf)
            let blocks = (chunk + UInt64(sectorSize) - 1) / UInt64(sectorSize)
            remaining -= chunk
            if remaining > 0 { pbn += UInt32(blocks) }
        }
        return out
    }

    public static func encodeShortADs(startingPBN: UInt32, byteLength: UInt64) throws -> Data {
        try checkExtent(startingPBN: startingPBN, byteLength: byteLength)
        guard byteLength > 0 else { return Data() }
        var out = Data()
        var remaining = byteLength
        var pbn = startingPBN
        while remaining > 0 {
            let chunk = min(remaining, maxSingleExtentBytes)
            var adBuf = Data(count: 8)
            writeShortAd(&adBuf, 0, ShortAd(byteLength: UInt32(chunk), position: pbn))
            out.append(adBuf)
            let blocks = (chunk + UInt64(sectorSize) - 1) / UInt64(sectorSize)
            remaining -= chunk
            if remaining > 0 { pbn += UInt32(blocks) }
        }
        return out
    }
}
