import Foundation

// Single-session, single-track CD-RW, starting at LBA zero. Never switch a recorded
// or mixed-mode disc into packet mode as a side effect of an ordinary append.
extension BurnEngine {
    static func initializeCDRW(
        _ session: SCSIMMCSession, label: String, mutations: [UDFLiveMutation], headURL: URL,
        verifyIdentity: () throws -> Void, cancel: OperationCancelHandle?,
        progress: @Sendable (OperationUpdate) -> Void
    ) throws {
        let packet = UDFSpec.cdPacketBlocks
        try session.prepareIncrementalWriteMode(fixedPacket: true, packetSizeBlocks: packet, multiSession: false)
        // MMC-4 §5.5.2.3.5. Only use the capacity and packet size advertised by this drive.
        guard let descriptor = try session.readFormatCapacities().first(where: {
            $0.formatType == 0x10 && $0.numberOfBlocks >= 2048 && $0.numberOfBlocks <= 450_000 &&
            $0.numberOfBlocks.isMultiple(of: packet) && $0.descriptorBytes.suffix(3).elementsEqual([0, 0, UInt8(packet)])
        }) else {
            throw BurnEngineError.burnFailed("光驱没有提供 CD-RW 固定包格式。可以改用分次刻录。")
        }
        let blocks = descriptor.numberOfBlocks
        let plan = try UDFLiveSessionBuilder.buildOverwriteUDFPlan(
            volumeName: label, totalBlocks: blocks, mutations: mutations, includeSparablePartition: true,
            eccAlignmentBlocks: UInt64(packet), cdFixedPacket: true, headOutputURL: headURL, cancelHandle: cancel)
        guard plan.headBlocks.isMultiple(of: packet), plan.headBlocks < blocks,
              plan.sparing?.packetBlocks == packet else { throw BurnEngineError.cannotIdentifyMedia }
        try session.testUnitReadyStrictNoUnitAttention()
        let disc = try session.readDiscInformation()
        guard disc.erasable, disc.discStatus == 0, try session.getCurrentProfile() == .cdRW else {
            throw BurnEngineError.mediaChanged
        }
        try verifyIdentity()
        progress(.init(phase: L10n.fmt("engine.progress.init_media_format", "CD-RW"), fractionCompleted: 0.16,
                       message: L10n.tr("engine.progress.init_cdrw_msg"), canCancel: false))
        try session.executeFormatUnit(descriptorBytes: descriptor.descriptorBytes, timeoutSeconds: 3600,
                                      cancelHandle: cancel, strict: true)
        try verifyIdentity()
        let formatted = try session.readDiscInformation()
        let track = try session.readTrackInformation(trackNumber: 1)
        let capacity = try session.readCapacity()
        guard try session.getCurrentProfile() == .cdRW, formatted.erasable, formatted.discStatus != 0,
              formatted.numberOfSessions == 1, formatted.lastTrackInLastSession == 1,
              track.trackNumber == 1, track.sessionNumber == 1, track.trackStartAddress == 0,
              !track.damage, track.packet, track.fixedPacket, track.fixedPacketSize == packet,
              track.trackSize == blocks, capacity.blockSize == UDFSpec.sectorSize, capacity.totalBlocks == blocks
        else { throw BurnEngineError.burnFailed("初始化后的 CD-RW 容量或写入方式不符，已停止写入。") }
        try verifyIdentity()
        try writeCDPackets(plan, session: session, verifyIdentity: verifyIdentity, progress: progress)
    }

    private static func writeCDPackets(
        _ plan: UDFOverwriteWritePlan, session: SCSIMMCSession, verifyIdentity: () throws -> Void,
        progress: @Sendable (OperationUpdate) -> Void
    ) throws {
        guard var map = plan.sparing else { throw BurnEngineError.cannotIdentifyMedia }
        let step = map.packetBlocks
        let size = Int(step) * UDFSpec.sectorSize
        let head = try Data(contentsOf: plan.headImageURL, options: .alwaysMapped)
        guard head.count == Int(plan.headBlocks) * UDFSpec.sectorSize else { throw BurnEngineError.cannotIdentifyMedia }
        func read(_ lba: UInt32) throws -> Data {
            try session.readSectors(startLBA: lba, sectorCount: UInt16(step))
        }
        func write(_ data: Data, at lba: UInt32) throws {
            guard data.count == size, lba.isMultiple(of: step), lba <= plan.totalBlocks - step else {
                throw BurnEngineError.cannotIdentifyMedia
            }
            try verifyIdentity()
            try session.writeSectors(startLBA: lba, data: data, chunkSectors: Int(step))
        }
        func check(_ data: Data, at lba: UInt32) throws {
            guard try read(lba) == data else {
                throw BurnEngineError.burnFailed("CD-RW 写入后读回的内容不一致，已停止。")
            }
        }
        // Only repeated, packet-local medium errors on a complete staged file packet
        // qualify. Never redirect a descriptor, a cache failure or an ambiguous transfer.
        func place(_ data: Data, at lba: UInt32) throws -> Bool {
            var firstOpcode: UInt8?
            for _ in 0..<2 {
                do {
                    try write(data, at: lba)
                    try check(data, at: lba)
                    return true
                } catch SCSIMMCError.commandFailed(let opcode, 0, 2, let sense)
                    where sense.senseKey == 3 && sense.ascq == 0 &&
                          ((opcode == 0x2A && sense.asc == 0x0C) || (opcode == 0x28 && sense.asc == 0x11)) {
                    guard firstOpcode == nil || firstOpcode == opcode else { throw BurnEngineError.cannotIdentifyMedia }
                    firstOpcode = opcode
                    try session.testUnitReadyStrictNoUnitAttention()
                    try verifyIdentity()
                }
            }
            return false
        }
        var moved: [UInt32: UInt32] = [:]
        let anchor: UInt32 = 256
        // Leave anchors unpublished until all file data and both tables verify.
        func visitHead(_ action: (UInt32, Data) throws -> Void) throws {
            for lba in stride(from: UInt32(0), to: plan.headBlocks, by: Int(step)) {
                if lba == anchor || (lba >= map.tables[0] && lba < map.partition.lowerBound) { continue }
                let start = Int(lba) * UDFSpec.sectorSize
                try action(lba, head.subdata(in: start..<(start + size)))
            }
        }
        try visitHead { lba, data in
            if lba.isMultiple(of: 1024) {
                progress(.init(phase: L10n.tr("engine.progress.writing_cdrw"), fractionCompleted: 0.35 + 0.43 * Double(lba) / Double(plan.headBlocks),
                               message: L10n.tr("engine.progress.do_not_disconnect"), canCancel: false))
            }
            if plan.filePackets.contains(lba) {
                if try !place(data, at: lba) {
                    moved[lba] = try map.relocate(packet: lba) { try place(data, at: $0) }
                }
            } else { try write(data, at: lba) }
        }
        let tables = map.encodedTables().reversed().map { ($0.lba, $0.data + Data(count: size - $0.data.count)) }
        for (lba, data) in tables { try write(data, at: lba) }
        try session.synchronizeCache(abortOnUnitAttention: true)
        progress(.init(phase: L10n.tr("engine.progress.verifying_cdrw"), fractionCompleted: 0.8, message: L10n.tr("engine.progress.reading_back_files"), canCancel: false))
        try visitHead { lba, data in try check(data, at: moved[lba] ?? lba) }
        for (lba, data) in tables { try check(data, at: lba) }
        let start = Int(anchor) * UDFSpec.sectorSize
        let anchors = plan.tailExtents.filter { !map.tables.contains($0.lba) } +
            [.init(lba: anchor, data: head.subdata(in: start..<(start + size)))]
        for extent in anchors { try write(extent.data, at: extent.lba) }
        try session.synchronizeCache(abortOnUnitAttention: true)
        for extent in anchors { try check(extent.data, at: extent.lba) }
        try verifyIdentity()
    }
}
