import DiscRecording
import Foundation

/// The media fields DiscRecording must preserve while taking exclusive access.
struct DRRevivalMediaSnapshot {
    private static let mediaKeys = [
        DRDeviceMediaSessionCountKey, DRDeviceMediaTrackCountKey, DRDeviceMediaBlocksUsedKey,
        DRDeviceMediaIsAppendableKey, DRDeviceMediaBlocksFreeKey
    ]
    private static let optionalMediaKeys = [DRDeviceMediaIsBlankKey, DRDeviceMediaIsOverwritableKey]
    private static let trackKeys = [DRTrackNumberKey, DRSessionNumberKey, DRTrackStartAddressKey, DRTrackIsEmptyKey]
    private static let optionalTrackKeys = [
        DRNextWritableAddressKey, DRFreeBlocksKey, DRTrackLengthKey, DRTrackPacketSizeKey
    ]

    private struct Track: Equatable {
        let numbers: [String: UInt64]
        let descriptors: [String: String]
    }

    private let rawType: String
    private let numbers: [String: UInt64]
    private let tracks: [UInt64: Track]
    // Retain the track objects (both dictionary keys and optional DRDeviceTrackRefsKey)
    // so that a replacement disc cannot reuse any of their memory addresses.
    private let trackKeys: [NSObject]
    private let trackRefs: [NSObject]?
    fileprivate let isExclusivelyDetached: Bool

    init(deviceMedia: [String: Any], target: ISORevivalTarget, trackBlocks: UInt64, deviceIsBusy: Bool = false) throws {
        guard let rawType = deviceMedia[DRDeviceMediaTypeKey] as? String,
              HardwareScanner.discLabel(deviceMedia) == target.mediaType else {
            throw Self.rejection("设备介质类型与确认时不一致。")
        }
        let numbers = try Self.numbers(in: deviceMedia, required: Self.mediaKeys, optional: Self.optionalMediaKeys)
        guard numbers[DRDeviceMediaSessionCountKey] == UInt64(exactly: target.sessionCount),
              numbers[DRDeviceMediaTrackCountKey] == UInt64(exactly: target.trackCount),
              numbers[DRDeviceMediaBlocksUsedKey] == target.blocksUsed, target.blocksUsed > 0 else {
            throw Self.rejection("设备报告的会话数、已录轨道数或已用块数与确认时不一致。")
        }
        guard let mediaFree = numbers[DRDeviceMediaBlocksFreeKey],
              numbers[DRDeviceMediaIsAppendableKey] == 1,
              (numbers[DRDeviceMediaIsBlankKey] ?? 0) == 0,
              target.mediaType != "DVD-RW" || numbers[DRDeviceMediaIsOverwritableKey] == 0 else {
            throw Self.rejection("设备未确认当前是可续写的非空白盘片。")
        }

        let (tracks, keys) = try Self.parseTracks(deviceMedia[DRDeviceTrackInfoKey])
        let trackRefs: [NSObject]?
        if let value = deviceMedia[DRDeviceTrackRefsKey] {
            guard let refs = value as? [NSObject], refs.count == keys.count,
                  Self.identities(refs) == Self.identities(keys) else {
                throw Self.rejection("DRDeviceTrackRefsKey 与轨道信息字典的对象键不一致。")
            }
            trackRefs = refs
        } else {
            trackRefs = nil
        }
        guard let trackNumber = UInt64(exactly: target.targetTrackNumber), let track = tracks[trackNumber]?.numbers,
              track[DRSessionNumberKey] == UInt64(exactly: target.targetSessionNumber),
              track[DRTrackStartAddressKey] == target.nextWritableLBA,
              track[DRNextWritableAddressKey] == target.nextWritableLBA,
              track[DRTrackIsEmptyKey] == 1, let trackFree = track[DRFreeBlocksKey] else {
            throw Self.rejection("目标轨道的会话号、起点、NWA、空白状态或剩余块不符合续写计划。")
        }
        guard trackBlocks > 0 else { throw Self.rejection("待写入的轨道长度为零。") }
        guard trackBlocks <= min(mediaFree, trackFree) else { throw Self.rejection("目标轨道剩余容量不足。") }
        if target.requiresRevivalReserve, let reason = StagingPlanner.validateAppendableAfterClose(
            mediaType: target.mediaType, currentClosedSessionCount: target.sessionCount,
            targetSessionNumber: target.targetSessionNumber, targetTrackNumber: target.targetTrackNumber,
            requiredPayloadBlocks: trackBlocks, freeBlocks: min(mediaFree, trackFree),
            allowSCSIProbedBDR: false
        ) {
            throw Self.rejection(reason)
        }

        self.rawType = rawType
        self.numbers = numbers
        self.tracks = tracks
        self.trackKeys = keys
        self.trackRefs = trackRefs
        let isReserved = Self.unsigned(deviceMedia[DRDeviceMediaIsReservedKey]) == 1
        let isBusy = deviceIsBusy || Self.unsigned(deviceMedia[DRDeviceIsBusyKey]) == 1
        isExclusivelyDetached = (isReserved || isBusy) && deviceMedia[DRDeviceMediaBSDNameKey] == nil
    }

    func validateCallback(_ status: [String: Any]) throws {
        if let value = status[DRDeviceMediaStateKey], value as? String != DRDeviceMediaStateMediaPresent {
            throw Self.rejection("DRBurn 回调报告介质未就绪。")
        }
        if let value = status[DRDeviceIsTrayOpenKey], Self.unsigned(value) != 0 {
            throw Self.rejection("DRBurn 回调未确认托盘关闭。")
        }
        var sources = [status]
        if let value = status[DRDeviceMediaInfoKey] {
            guard let media = value as? [String: Any] else {
                throw Self.rejection("DRBurn 回调中的 DRDeviceMediaInfoKey 格式无效。")
            }
            sources.append(media)
        }
        var compared = numbers
        // The reservation and BSD name can change when DRBurn takes control of the drive.
        for source in sources {
            for key in Self.mediaKeys + Self.optionalMediaKeys where source[key] != nil {
                guard let value = Self.unsigned(source[key]),
                      compared[key] == nil || compared[key] == value,
                      key != DRDeviceMediaIsBlankKey || value == 0 else {
                    throw Self.rejection("DRBurn 回调与设备介质字段冲突（\(key)）。")
                }
                compared[key] = value
            }
            if let type = source[DRDeviceMediaTypeKey], type as? String != rawType {
                throw Self.rejection("DRBurn 回调与设备介质类型冲突。")
            }
            if let value = source[DRDeviceTrackInfoKey] {
                let (callbackTracks, _) = try Self.parseTracks(value)
                guard callbackTracks == tracks else {
                    throw Self.rejection("DRBurn 回调与设备轨道信息冲突。")
                }
            }
        }
    }

    func validateContinuity(from submitted: Self, requireTrackIdentity: Bool) throws {
        guard rawType == submitted.rawType, numbers == submitted.numbers, tracks == submitted.tracks else {
            throw Self.rejection("实时介质或轨道几何与 DRBurn 提交前的快照不一致。")
        }
        if requireTrackIdentity {
            guard Self.identities(trackKeys) == Self.identities(submitted.trackKeys) else {
                throw Self.rejection("独占访问期间 DRDeviceTrackInfoKey 轨道对象身份发生变化。")
            }
            if let submittedRefs = submitted.trackRefs {
                guard let trackRefs, Self.identities(trackRefs) == Self.identities(submittedRefs) else {
                    throw Self.rejection("独占访问期间 DRDeviceTrackRefsKey 对象身份发生变化。")
                }
            }
        }
    }

    private static func parseTracks(_ value: Any?) throws -> ([UInt64: Track], [NSObject]) {
        guard let entries = value as? [AnyHashable: Any], !entries.isEmpty else {
            throw rejection("DRDeviceTrackInfoKey 缺失或格式无效，预期为以轨道对象为键的字典。")
        }
        var tracks: [UInt64: Track] = [:]
        var refs: [NSObject] = []
        for (key, value) in entries {
            guard type(of: key.base) is AnyClass, let ref = key.base as? NSObject,
                  let info = value as? [String: Any] else {
                throw rejection("DRDeviceTrackInfoKey 中的轨道对象或轨道属性字典格式无效。")
            }
            let numbers = try numbers(in: info, required: trackKeys, optional: optionalTrackKeys)
            guard let number = numbers[DRTrackNumberKey], number > 0, tracks[number] == nil,
                  let session = numbers[DRSessionNumberKey], session > 0,
                  let empty = numbers[DRTrackIsEmptyKey], empty <= 1 else {
                throw rejection("DRDeviceTrackInfoKey 中存在重复轨号或无效的轨号、会话号、空白状态。")
            }
            var descriptors: [String: String] = [:]
            for key in [DRTrackTypeKey, DRTrackPacketTypeKey] where info[key] != nil {
                guard let value = info[key] as? String else { throw rejection("轨道字段 \(key) 格式无效。") }
                descriptors[key] = value
            }
            tracks[number] = Track(numbers: numbers, descriptors: descriptors)
            refs.append(ref)
        }
        return (tracks, refs)
    }

    private static func numbers(
        in dictionary: [String: Any], required: [String], optional: [String]
    ) throws -> [String: UInt64] {
        var result: [String: UInt64] = [:]
        for key in required + optional.filter({ dictionary[$0] != nil }) {
            guard let value = unsigned(dictionary[key]) else { throw rejection("字段 \(key) 缺失或格式无效。") }
            result[key] = value
        }
        return result
    }

    static func unsigned(_ value: Any?) -> UInt64? {
        (value as? NSNumber).flatMap { UInt64($0.stringValue) }
    }

    private static func identities(_ refs: [NSObject]) -> Set<ObjectIdentifier> {
        Set(refs.map(ObjectIdentifier.init))
    }

    static func rejection(_ detail: String) -> BurnEngineError {
        .mediaChanged(technicalDetail: "DiscRecording 救活：\(detail)")
    }
}

/// Binds one submitted DRBurn to the media verified immediately before writeLayout.
package final class DRRevivalContinuity: @unchecked Sendable {
    let driveID: UInt64?
    private let lock = NSLock()
    private var observedDifferentMedia: (@Sendable () -> Bool)?
    private var brokenReason: String?
    private var submission: (burnID: ObjectIdentifier, media: DRRevivalMediaSnapshot)?

    package init(driveID: UInt64? = nil, observedDifferentMedia: @escaping @Sendable () -> Bool = { false }) {
        self.driveID = driveID
        self.observedDifferentMedia = observedDifferentMedia
    }

    // PreBurn temporarily clears public media information while it owns the drive.
    // This is only meaningful for the bound submission, never during preflight.
    static func isQuiesced(_ status: [String: Any]) -> Bool {
        status[DRDeviceMediaStateKey] as? String == DRDeviceMediaStateNone
            && DRRevivalMediaSnapshot.unsigned(status[DRDeviceIsBusyKey]) == 1
            && status[DRDeviceMediaInfoKey] == nil
            && (status[DRDeviceIsTrayOpenKey] == nil || DRRevivalMediaSnapshot.unsigned(status[DRDeviceIsTrayOpenKey]) == 0)
    }

    package func observe(status: [String: Any]) {
        if let tray = status[DRDeviceIsTrayOpenKey], DRRevivalMediaSnapshot.unsigned(tray) != 0 {
            breakContinuity("连续性监控未确认托盘保持关闭。")
        } else if status[DRDeviceMediaStateKey] as? String != DRDeviceMediaStateMediaPresent {
            if Self.isQuiesced(status), lock.withLock({ submission != nil }) { return }
            breakContinuity("连续性监控检测到盘片离开或切换。")
        }
    }

    func breakContinuity(_ reason: String) {
        lock.withLock { if brokenReason == nil { brokenReason = reason } }
    }

    package func stop() {
        lock.withLock {
            observedDifferentMedia = nil
            submission = nil
        }
    }

    func arm(burnID: ObjectIdentifier, media: DRRevivalMediaSnapshot) throws {
        sampleRegistryMonitor()
        try lock.withLock {
            try requireActive()
            guard submission == nil else { throw DRRevivalMediaSnapshot.rejection("该监控已绑定一次刻录提交。") }
            submission = (burnID, media)
        }
    }

    func validateCallback(
        burnID: ObjectIdentifier?, callback: DRRevivalMediaSnapshot, live: DRRevivalMediaSnapshot?, liveID: UInt64?
    ) throws {
        sampleRegistryMonitor()
        try lock.withLock {
            try requireActive()
            guard let submission, burnID == submission.burnID else {
                throw DRRevivalMediaSnapshot.rejection("回调未绑定到已通过预提交复核的 DRBurn。")
            }
            // toMedia is the pre-quiesce dictionary. Do not ask the cleared
            // public status for its track pointers or its BSD device name.
            try callback.validateContinuity(from: submission.media, requireTrackIdentity: false)
            if let live {
                if liveID == nil, !live.isExclusivelyDetached {
                    throw DRRevivalMediaSnapshot.rejection("实时 IOMedia ID 缺失，未确认独占状态。")
                }
                try live.validateContinuity(from: submission.media, requireTrackIdentity: liveID == nil)
            }
        }
    }

    func checkBeforeFirstData() throws {
        sampleRegistryMonitor()
        try lock.withLock { try requireActive() }
    }

    private func sampleRegistryMonitor() {
        if lock.withLock({ observedDifferentMedia })?() == true {
            breakContinuity("连续性监控发现光驱出现不同的 IOMedia。")
        }
    }

    private func requireActive() throws {
        if let brokenReason { throw DRRevivalMediaSnapshot.rejection(brokenReason) }
        guard observedDifferentMedia != nil else { throw DRRevivalMediaSnapshot.rejection("介质连续性监控已停止。") }
    }
}

/// Registered and removed on the main run loop, alongside the burn status observer.
final class DRRevivalDeviceMonitor: NSObject {
    let continuity: DRRevivalContinuity
    private let device: DRDevice
    private let center: DRNotificationCenter
    private var isStopped = false

    init(device: DRDevice, continuity: DRRevivalContinuity) throws {
        guard let center = DRNotificationCenter.currentRunLoop() else {
            throw DRRevivalMediaSnapshot.rejection("无法启动 DiscRecording 状态通知监控。")
        }
        self.continuity = continuity
        self.device = device
        self.center = center
        super.init()
        center.addObserver(self, selector: #selector(statusChanged(_:)),
                           name: NSNotification.Name.DRDeviceStatusChanged.rawValue, object: device)
        center.addObserver(self, selector: #selector(deviceDisappeared(_:)),
                           name: NSNotification.Name.DRDeviceDisappeared.rawValue, object: nil)
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        continuity.stop()
        center.removeObserver(self, name: NSNotification.Name.DRDeviceStatusChanged.rawValue, object: device)
        center.removeObserver(self, name: NSNotification.Name.DRDeviceDisappeared.rawValue, object: nil)
    }

    @objc private func statusChanged(_ notification: Notification) {
        continuity.observe(status: notification.userInfo as? [String: Any] ?? [:])
        if !device.isValid() || device.trayIsOpen() {
            continuity.breakContinuity("连续性监控检测到开仓或设备失效。")
        }
    }

    @objc private func deviceDisappeared(_ notification: Notification) {
        let disappeared = notification.object as? DRDevice
        if disappeared === device || !device.isValid() || disappeared?.isEqual(to: device) == true {
            continuity.breakContinuity("连续性监控收到光驱消失的通知。")
        }
    }
}
