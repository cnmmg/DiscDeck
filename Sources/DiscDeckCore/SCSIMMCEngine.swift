import CSCSITaskBridge
import Darwin
import DiskArbitration
import Foundation

// MARK: - Native User-Space SCSI MMC-5/6 Models

public struct SCSIAuthoringDrive: Codable, Sendable, Equatable, Identifiable {
    public var id: UInt64 { registryEntryID }
    public var registryEntryID: UInt64
    public var opticalDriveRegistryID: UInt64
    public var vendor: String
    public var product: String
    public var revision: String
    public var ioClass: String

    public init(
        registryEntryID: UInt64,
        opticalDriveRegistryID: UInt64? = nil,
        vendor: String,
        product: String,
        revision: String,
        ioClass: String
    ) {
        self.registryEntryID = registryEntryID
        self.opticalDriveRegistryID = opticalDriveRegistryID ?? registryEntryID
        self.vendor = vendor
        self.product = product
        self.revision = revision
        self.ioClass = ioClass
    }

    public var displayName: String {
        [vendor, product].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

public struct MMCCapacityInfo: Codable, Sendable, Equatable {
    public var lastLBA: UInt32
    public var blockSize: UInt32

    public var totalBlocks: UInt64 {
        UInt64(lastLBA) + 1
    }

    public init(lastLBA: UInt32, blockSize: UInt32) {
        self.lastLBA = lastLBA
        self.blockSize = blockSize
    }
}

public struct MMCFormatCapacityDescriptor: Codable, Sendable, Equatable {
    public var numberOfBlocks: UInt32
    public var formatType: UInt8
    public var descriptorBytes: Data
}

public enum MMCProfile: UInt16, Codable, Sendable, Equatable {
    case none = 0x0000
    case cdROM = 0x0008
    case cdR = 0x0009
    case cdRW = 0x000A
    case dvdROM = 0x0010
    case dvdRSequential = 0x0011
    case dvdRAM = 0x0012
    case dvdRWRestrictedOverwrite = 0x0013
    case dvdRWSequential = 0x0014
    case dvdRDLSequential = 0x0015
    case dvdRDLJump = 0x0016
    case dvdPlusRW = 0x001A
    case dvdPlusR = 0x001B
    case dvdPlusRWDL = 0x002A
    case dvdPlusRDL = 0x002B
    case bdROM = 0x0040
    case bdRSRM = 0x0041
    case bdRRRM = 0x0042
    case bdRE = 0x0043
    case unknown = 0xFFFF

    public init(rawProfile: UInt16) {
        self = MMCProfile(rawValue: rawProfile) ?? .unknown
    }

    public var displayName: String {
        switch self {
        case .none: return "无介质"
        case .cdROM: return "CD-ROM"
        case .cdR: return "CD-R"
        case .cdRW: return "CD-RW"
        case .dvdROM: return "DVD-ROM"
        case .dvdRSequential: return "DVD-R"
        case .dvdRAM: return "DVD-RAM"
        case .dvdRWRestrictedOverwrite: return "DVD-RW (随机覆写)"
        case .dvdRWSequential: return "DVD-RW (顺序)"
        case .dvdRDLSequential: return "DVD-R DL"
        case .dvdRDLJump: return "DVD-R DL (Jump)"
        case .dvdPlusRW: return "DVD+RW"
        case .dvdPlusR: return "DVD+R"
        case .dvdPlusRWDL: return "DVD+RW DL"
        case .dvdPlusRDL: return "DVD+R DL"
        case .bdROM: return "BD-ROM"
        case .bdRSRM: return "BD-R (SRM)"
        case .bdRRRM: return "BD-R (RRM)"
        case .bdRE: return "BD-RE"
        case .unknown: return "未知光盘 Profile"
        }
    }

    public var isRandomWritable: Bool {
        switch self {
        case .dvdRAM, .dvdRWRestrictedOverwrite, .dvdPlusRW, .dvdPlusRWDL, .bdRRRM, .bdRE:
            return true
        default:
            return false
        }
    }

    public var isWriteOnceVATCandidate: Bool {
        switch self {
        case .cdR, .cdRW, .dvdRSequential, .dvdPlusR, .dvdPlusRDL, .dvdRDLSequential, .dvdRWSequential, .bdRSRM:
            return true
        default:
            return false
        }
    }

    public var eccAlignmentBlocks: UInt64 {
        switch self {
        case .bdRSRM, .bdRRRM, .bdRE:
            return UDFSpec.bdECCBlockSectors
        case .cdR, .cdRW:
            return 1
        default:
            return UDFSpec.dvdECCBlockSectors
        }
    }

    fileprivate var requiresMultiSessionModePage: Bool {
        self == .cdR || self == .dvdRSequential || self == .dvdRWSequential
    }
}

public struct MMCDiscInfo: Codable, Sendable, Equatable {
    /// 0 = Empty, 1 = Incomplete (Appendable), 2 = Complete (Finalized), 3 = Random-Access / Other
    public var discStatus: UInt8
    /// 0 = Empty, 1 = Incomplete, 2 = Reserved/Damaged, 3 = Complete
    public var lastSessionStatus: UInt8
    public var erasable: Bool
    /// 0 = None, 1 = Incomplete, 2 = Running, 3 = Complete
    public var bgFormatStatus: UInt8
    public var numberOfSessions: UInt16
    public var firstTrackInLastSession: UInt16
    public var lastTrackInLastSession: UInt16
    public var discType: UInt8
}

public struct MMCTrackInfo: Codable, Sendable, Equatable {
    public var trackNumber: UInt16
    public var sessionNumber: UInt16
    public var damage: Bool
    public var packet: Bool
    public var blank: Bool
    public var reservedTrack: Bool
    public var fixedPacket: Bool
    public var nwaValid: Bool
    public var lraValid: Bool
    public var trackStartAddress: UInt32
    public var nextWritableAddress: UInt32
    public var freeBlocks: UInt32
    public var fixedPacketSize: UInt32
    public var trackSize: UInt32
    public var lastRecordedAddress: UInt32
}

public struct MMCMediaEventStatus: Sendable, Equatable {
    public let noEventAvailable: Bool
    public let notificationClass: UInt8
    public let mediaEvent: UInt8
    public let mediaPresent: Bool
    public let doorOpen: Bool
}

package enum DiscRevivalLockBaseline: Sendable {
    case udf(UDFVolumeInfo)
    case iso9660(pvdLBA: UInt64)
}

package struct DiscRevivalLockContext: Sendable {
    let request: DiscRevivalRequest
    let target: TrackInfo
    let mediaType: String
    let baseline: DiscRevivalLockBaseline
    let recordedRanges: [ClosedRange<UInt64>]
    let observedTracks: [TrackInfo]
    let observedClosedSessionCount: Int

    package init(
        request: DiscRevivalRequest, target: TrackInfo, mediaType: String,
        baseline: DiscRevivalLockBaseline, recordedRanges: [ClosedRange<UInt64>],
        observedTracks: [TrackInfo] = [], observedClosedSessionCount: Int = 0
    ) {
        self.request = request
        self.target = target
        self.mediaType = mediaType
        self.baseline = baseline
        self.recordedRanges = recordedRanges
        self.observedTracks = observedTracks
        self.observedClosedSessionCount = observedClosedSessionCount
    }
}

public struct SCSISenseInfo: Codable, Sendable, Equatable, CustomStringConvertible {
    public var senseKey: UInt8
    public var asc: UInt8
    public var ascq: UInt8

    public init(senseKey: UInt8, asc: UInt8, ascq: UInt8) {
        self.senseKey = senseKey
        self.asc = asc
        self.ascq = ascq
    }

    public var isLongWriteInProgress: Bool {
        senseKey == 0x02 && asc == 0x04 && (ascq == 0x07 || ascq == 0x08 || ascq == 0x04)
    }

    public var isBecomingReady: Bool {
        senseKey == 0x02 && asc == 0x04 && ascq == 0x01
    }

    public var isUnitAttention: Bool {
        senseKey == 0x06
    }

    public var isMediumNotPresent: Bool {
        senseKey == 0x02 && asc == 0x3A
    }

    public var description: String {
        String(format: "SK=0x%02X ASC=0x%02X ASCQ=0x%02X", senseKey, asc, ascq)
    }
}

public struct MMCDriveReport: Codable, Sendable, Equatable {
    public var drive: SCSIAuthoringDrive
    public var exclusiveAvailable: Bool
    public var currentProfileRaw: UInt16
    public var currentProfileName: String
    public var discInfo: MMCDiscInfo?
    public var tracks: [MMCTrackInfo]
    public var note: String?
}

public enum MMCCloseFunction: UInt8, Sendable {
    /// Stop background format (DVD+RW / BD-RE)
    case stopBackgroundFormat = 0x00
    /// Close Logical Track (CD-R / DVD-R / DVD+R)
    case closeTrack = 0x01
    /// Close Session / Border (keeps disc appendable for next session — matches Windows Live File System eject!)
    case closeSessionBorder = 0x02
    /// Finalize disc with minimal radius (DVD+R)
    case finalizeDiscMinimal = 0x05
    /// Finalize disc completely (DVD+R / DVD-R / CD-R)
    case finalizeDiscFull = 0x06
}

public enum SCSIMMCError: LocalizedError, Sendable {
    case noAuthoringDrive
    case openFailed(Int32)
    case exclusiveAccessBusy(Int32)
    case exclusiveAccessFailed(Int32)
    case commandFailed(opcode: UInt8, ioReturn: Int32, status: UInt32, sense: SCSISenseInfo)
    case shortTransfer(opcode: UInt8, expected: Int, actual: UInt64)
    case timeout(String)
    case unsupportedMedia(String)

    public var errorDescription: String? {
        switch self {
        case .noAuthoringDrive:
            return "未检测到支持 SCSI MMC 刻录接口的光驱。"
        case .openFailed(let ior):
            return String(format: "无法打开光驱 SCSITaskUserClient 接口 (IOReturn=0x%08X)。", UInt32(bitPattern: ior))
        case .exclusiveAccessBusy:
            return "光驱当前被系统卷占用（kIOReturnBusy），请先卸载光盘卷后再重试。"
        case .exclusiveAccessFailed(let ior):
            return String(format: "无法获取光驱独占控制权 (IOReturn=0x%08X)。", UInt32(bitPattern: ior))
        case .commandFailed(let op, let ior, let st, let sense):
            return String(format: "SCSI MMC 指令 0x%02X 失败 (IOR=0x%08X, status=%u, %@)。", op, UInt32(bitPattern: ior), st, sense.description)
        case .shortTransfer(let op, let expected, let actual):
            return String(format: "SCSI MMC 指令 0x%02X 数据传输不完整（预期 %d 字节，实传 %llu 字节）。", op, expected, actual)
        case .timeout(let msg):
            return "光驱 SCSI MMC 指令超时：\(msg)"
        case .unsupportedMedia(let msg):
            return msg
        }
    }
}

// MARK: - Internal Transport Abstraction (Enables Deterministic Offline Fault-Injection Tests)

package enum SCSIDataDirection: Sendable, Equatable {
    case none
    case read
    case write

    fileprivate init(_ raw: dd_scsi_direction_t) {
        switch raw {
        case DD_SCSI_DIR_READ: self = .read
        case DD_SCSI_DIR_WRITE: self = .write
        default: self = .none
        }
    }

    fileprivate var rawBridgeValue: dd_scsi_direction_t {
        switch self {
        case .none: return DD_SCSI_DIR_NONE
        case .read: return DD_SCSI_DIR_READ
        case .write: return DD_SCSI_DIR_WRITE
        }
    }
}

package protocol SCSIMMCTransport: AnyObject {
    var hasExclusiveAccess: Bool { get }
    func isExclusiveAccessAvailable() -> Bool
    func obtainExclusiveOnce() -> Int32
    func releaseExclusive()
    func execCDB(
        _ cdb: [UInt8],
        direction: SCSIDataDirection,
        data: inout Data,
        timeoutMs: UInt32
    ) -> (rc: Int32, ioReturn: Int32, transferred: UInt64, status: UInt32, sense: SCSISenseInfo)
    func close()
}

private final class LiveIOKitSCSITransport: SCSIMMCTransport {
    private var handle: OpaquePointer?
    private(set) var hasExclusiveAccess: Bool = false

    init(registryEntryID: UInt64) throws {
        var h: OpaquePointer?
        var ior: Int32 = 0
        let rc = dd_scsi_open(registryEntryID, &h, &ior)
        guard rc == 0, let opened = h else {
            throw SCSIMMCError.openFailed(ior)
        }
        self.handle = opened
    }

    deinit {
        close()
    }

    func isExclusiveAccessAvailable() -> Bool {
        guard let h = handle else { return false }
        return dd_scsi_is_exclusive_available(h)
    }

    func obtainExclusiveOnce() -> Int32 {
        guard let h = handle else { return -1 }
        var ior: Int32 = 0
        let rc = dd_scsi_obtain_exclusive(h, &ior)
        if rc == 0 {
            hasExclusiveAccess = true
            return 0
        }
        return ior == 0 ? -1 : ior
    }

    func releaseExclusive() {
        guard let h = handle, hasExclusiveAccess else { return }
        var ior: Int32 = 0
        _ = dd_scsi_release_exclusive(h, &ior)
        hasExclusiveAccess = false
    }

    func execCDB(
        _ cdb: [UInt8],
        direction: SCSIDataDirection,
        data: inout Data,
        timeoutMs: UInt32
    ) -> (rc: Int32, ioReturn: Int32, transferred: UInt64, status: UInt32, sense: SCSISenseInfo) {
        guard let h = handle, hasExclusiveAccess else {
            return (-1, -1, 0, 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
        }
        var res = dd_scsi_exec_result_t()
        guard (1...16).contains(cdb.count), let bufLen = UInt32(exactly: data.count) else {
            return (-1, -1, 0, 0, SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0))
        }
        let rawDir = direction.rawBridgeValue
        let rc: Int32 = cdb.withUnsafeBufferPointer { cdbPtr in
            if bufLen == 0 {
                return dd_scsi_exec_cdb(h, cdbPtr.baseAddress, UInt8(cdb.count), rawDir, nil, 0, timeoutMs, &res)
            }
            return data.withUnsafeMutableBytes { bufPtr in
                dd_scsi_exec_cdb(h, cdbPtr.baseAddress, UInt8(cdb.count), rawDir, bufPtr.baseAddress, bufLen, timeoutMs, &res)
            }
        }
        let sense = SCSISenseInfo(senseKey: res.sense_key, asc: res.asc, ascq: res.ascq)
        return (rc, res.io_return, res.transferred, res.task_status, sense)
    }

    func close() {
        if let h = handle {
            dd_scsi_close(h)
            handle = nil
            hasExclusiveAccess = false
        }
    }
}

// MARK: - Native User-Space SCSI MMC Session (`IOKit / SCSITaskLib`)

/// Clean-room user-space SCSI MMC-5/6 session over macOS `IOKit / SCSITaskUserClient`.
/// Works on Apple Silicon macOS 14+ with SIP enabled and standard non-root user privileges
/// (provided the app is non-sandboxed / Developer ID signed and any mounted disc volume is unmounted first).
public final class SCSIMMCSession {
    private var transport: (any SCSIMMCTransport)?
    private var exclusiveAcquisitionSeconds: Double?
    package var verifyFirstMutation: (() throws -> Void)?
    package var checkMediaContinuity: (() throws -> Void)?
    package private(set) var nonReadOnlyCDBCount = 0
    package static let readOnlyOpcodes: Set<UInt8> = [
        0x00, 0x03, 0x12, 0x23, 0x25, 0x28, 0x43, 0x46, 0x4A, 0x51, 0x52, 0x5A
    ]
    public let drive: SCSIAuthoringDrive
    public var hasExclusiveAccess: Bool {
        transport?.hasExclusiveAccess ?? false
    }

    public init(drive: SCSIAuthoringDrive) throws {
        self.drive = drive
        self.transport = try LiveIOKitSCSITransport(registryEntryID: drive.registryEntryID)
    }

    package init(drive: SCSIAuthoringDrive, transport: any SCSIMMCTransport) {
        self.drive = drive
        self.transport = transport
    }

    deinit {
        close()
    }

    public func close() {
        verifyFirstMutation = nil
        checkMediaContinuity = nil
        transport?.close()
        transport = nil
    }

    public static func listAuthoringDrives() -> [SCSIAuthoringDrive] {
        var raw = Array(repeating: dd_scsi_drive_info_t(), count: 16)
        let count = Int(dd_scsi_list_drives(&raw, 16))
        guard count > 0 else { return [] }
        return raw.prefix(count).map { item in
            let vendor = withUnsafePointer(to: item.vendor) {
                $0.withMemoryRebound(to: CChar.self, capacity: 16) { String(cString: $0) }
            }
            let product = withUnsafePointer(to: item.product) {
                $0.withMemoryRebound(to: CChar.self, capacity: 32) { String(cString: $0) }
            }
            let revision = withUnsafePointer(to: item.revision) {
                $0.withMemoryRebound(to: CChar.self, capacity: 16) { String(cString: $0) }
            }
            let ioClass = withUnsafePointer(to: item.io_class) {
                $0.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) }
            }
            return SCSIAuthoringDrive(
                registryEntryID: item.registry_entry_id,
                opticalDriveRegistryID: item.optical_drive_registry_id,
                vendor: vendor,
                product: product,
                revision: revision,
                ioClass: ioClass
            )
        }
    }

    /// Safe read-only diagnostic probe for all connected optical authoring drives (non-destructive, unmounts nothing).
    public static func probeAllDrives() -> [MMCDriveReport] {
        let drives = listAuthoringDrives()
        return drives.map { drv in
            do {
                let session = try SCSIMMCSession(drive: drv)
                defer { session.close() }
                let avail = session.isExclusiveAccessAvailable()
                if !avail {
                    return MMCDriveReport(
                        drive: drv,
                        exclusiveAvailable: false,
                        currentProfileRaw: 0,
                        currentProfileName: "卷已挂载或被占用",
                        discInfo: nil,
                        tracks: [],
                        note: "光盘卷当前已挂载，独占通道暂不可用（卸载卷后即可直通 SCSI MMC）。"
                    )
                }
                do {
                    try session.obtainExclusiveAccess()
                } catch SCSIMMCError.exclusiveAccessBusy {
                    return MMCDriveReport(
                        drive: drv,
                        exclusiveAvailable: false,
                        currentProfileRaw: 0,
                        currentProfileName: "卷已挂载 (kIOReturnBusy)",
                        discInfo: nil,
                        tracks: [],
                        note: "光盘卷当前已挂载，卸载卷后可获得独占控制权。"
                    )
                }
                defer { session.releaseExclusiveAccess() }

                let rawProfile = (try? session.getCurrentProfileRaw()) ?? 0
                let profile = MMCProfile(rawProfile: rawProfile)
                if rawProfile == 0 {
                    return MMCDriveReport(
                        drive: drv,
                        exclusiveAvailable: true,
                        currentProfileRaw: 0,
                        currentProfileName: "无光盘",
                        discInfo: nil,
                        tracks: [],
                        note: "SCSITaskUserClient 通道实测正常（非 root、免 kext、免关 SIP）。"
                    )
                }
                let discInfo = try? session.readDiscInformation()
                let tracks = (try? session.readAllTracks()) ?? []
                return MMCDriveReport(
                    drive: drv,
                    exclusiveAvailable: true,
                    currentProfileRaw: rawProfile,
                    currentProfileName: profile.displayName,
                    discInfo: discInfo,
                    tracks: tracks,
                    note: "已通过原始 SCSI MMC 读取实时光盘与轨道信息。"
                )
            } catch {
                return MMCDriveReport(
                    drive: drv,
                    exclusiveAvailable: false,
                    currentProfileRaw: 0,
                    currentProfileName: "打开失败",
                    discInfo: nil,
                    tracks: [],
                    note: error.localizedDescription
                )
            }
        }
    }

    static func unmountBSDDiskIfNeeded(_ binding: OpticalDiskBinding, monitor: OpticalMediaInstanceMonitor,
                                       timeoutSeconds: Double = 90) -> Bool {
        guard let session = DASessionCreate(nil),
              let disk = DADiskCreateFromBSDName(nil, session, binding.name),
              binding.verify(disk, monitor: monitor) else { return false }
        return unmount(disk, session: session, timeoutSeconds: timeoutSeconds) && binding.isCurrent(monitor)
    }

    static func unmount(_ disk: DADisk, session: DASession, timeoutSeconds: Double) -> Bool {
        let box = DiskRequest()
        let queue = DispatchQueue(label: "io.github.cnmmg.discdeck.da-unmount")
        DASessionSetDispatchQueue(session, queue)
        defer { DASessionSetDispatchQueue(session, nil) }
        DADiskUnmount(disk, DADiskUnmountOptions(kDADiskUnmountOptionWhole), { _, dissenter, context in
            let success = dissenter.map { DADissenterGetStatus($0) == DAReturn(truncatingIfNeeded: kDAReturnNotMounted) } ?? true
            DiskRequest.reply(token: UInt(bitPattern: context), success: success)
        }, UnsafeMutableRawPointer(bitPattern: box.token))
        return box.wait(seconds: timeoutSeconds)
    }

    /// Give macOS time to remount normally. Never request another mount if the
    /// original media object disappeared or a different one has been observed.
    @discardableResult
    static func mountBSDDisk(_ binding: OpticalDiskBinding, monitor: OpticalMediaInstanceMonitor,
                             timeoutSeconds: Double = 8) -> Bool {
        for attempt in 0...5 {
            guard let session = DASessionCreate(nil),
                  let disk = DADiskCreateFromBSDName(nil, session, binding.name),
                  binding.verify(disk, monitor: monitor),
                  let info = DADiskCopyDescription(disk) as? [String: Any] else { return false }
            if info[kDADiskDescriptionVolumePathKey as String] is URL { return binding.isCurrent(monitor) }
            if attempt < 5 {
                Thread.sleep(forTimeInterval: 0.2)
                continue
            }
            guard binding.verify(disk, monitor: monitor) else { return false }
            let box = DiskRequest()
            let queue = DispatchQueue(label: "io.github.cnmmg.discdeck.da-mount")
            DASessionSetDispatchQueue(session, queue)
            defer { DASessionSetDispatchQueue(session, nil) }
            DADiskMount(disk, nil, DADiskMountOptions(kDADiskMountOptionWhole), { _, dissenter, context in
                DiskRequest.reply(token: UInt(bitPattern: context), success: dissenter == nil)
            }, UnsafeMutableRawPointer(bitPattern: box.token))
            return box.wait(seconds: timeoutSeconds) && binding.isCurrent(monitor)
        }
        return false
    }

    public func isExclusiveAccessAvailable() -> Bool {
        transport?.isExclusiveAccessAvailable() ?? false
    }

    /// Obtains exclusive SCSI access, retrying briefly on `kIOReturnBusy` to absorb post-unmount kernel quiesce latency.
    public func obtainExclusiveAccess(
        maxBusyRetries: Int = 12, retryDelaySeconds: Double = 0.15,
        beforeEachAttempt: (() throws -> Void)? = nil, maximumSuccessfulAttemptSeconds: Double? = nil
    ) throws {
        guard let transport else { throw SCSIMMCError.noAuthoringDrive }
        exclusiveAcquisitionSeconds = nil
        let retries = max(0, maxBusyRetries)
        for attempt in 0...retries {
            try beforeEachAttempt?()
            let start = ProcessInfo.processInfo.systemUptime
            let ior = transport.obtainExclusiveOnce()
            if ior == 0 {
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                if let maximumSuccessfulAttemptSeconds, elapsed > maximumSuccessfulAttemptSeconds {
                    releaseExclusiveAccess()
                    throw BurnEngineError.mediaChanged
                }
                exclusiveAcquisitionSeconds = elapsed
                return
            }
            // kIOReturnBusy = 0xE00002D5
            if UInt32(bitPattern: ior) == 0xE000_02D5 {
                if attempt < retries {
                    Thread.sleep(forTimeInterval: retryDelaySeconds)
                    continue
                }
                throw SCSIMMCError.exclusiveAccessBusy(ior)
            }
            throw SCSIMMCError.exclusiveAccessFailed(ior)
        }
        throw SCSIMMCError.exclusiveAccessFailed(-1)
    }

    public func releaseExclusiveAccess() {
        transport?.releaseExclusive()
        exclusiveAcquisitionSeconds = nil
    }

    // MARK: - Raw CDB Execution

    @discardableResult
    public func executeCDB(
        _ cdb: [UInt8],
        direction: dd_scsi_direction_t,
        data: inout Data,
        timeoutMs: UInt32 = 15_000,
        allowCheckCondition: Bool = false
    ) throws -> (transferred: UInt64, status: UInt32, sense: SCSISenseInfo) {
        guard let transport, transport.hasExclusiveAccess else {
            throw SCSIMMCError.exclusiveAccessFailed(-1)
        }
        guard let opcode = cdb.first, cdb.count <= 16, data.count <= UInt32.max else {
            throw SCSIMMCError.unsupportedMedia("光驱命令或数据长度不正确。")
        }
        if !Self.readOnlyOpcodes.contains(opcode) {
            try checkMediaContinuity?()
            try verifyFirstMutation?()
            verifyFirstMutation = nil
            nonReadOnlyCDBCount += 1
        }
        let res = transport.execCDB(cdb, direction: SCSIDataDirection(direction), data: &data, timeoutMs: timeoutMs)
        // kSCSITaskStatus_GOOD == 0x00, kSCSITaskStatus_CHECK_CONDITION == 0x02
        if res.rc != 0 {
            throw SCSIMMCError.commandFailed(opcode: opcode, ioReturn: res.ioReturn, status: res.status, sense: res.sense)
        }
        if res.status != 0 && !allowCheckCondition {
            throw SCSIMMCError.commandFailed(opcode: opcode, ioReturn: res.ioReturn, status: res.status, sense: res.sense)
        }
        guard res.transferred <= UInt64(data.count) else {
            throw SCSIMMCError.shortTransfer(opcode: opcode, expected: data.count, actual: res.transferred)
        }
        // On GOOD write transfers, require that every requested byte was actually transmitted to the drive.
        if res.status == 0 && direction == DD_SCSI_DIR_WRITE && !data.isEmpty && res.transferred != UInt64(data.count) {
            throw SCSIMMCError.shortTransfer(opcode: opcode, expected: data.count, actual: res.transferred)
        }
        return (res.transferred, res.status, res.sense)
    }

    // MARK: - Standard MMC-5/6 Operations

    /// `TEST UNIT READY (0x00)` — returns `nil` if ready, or `SCSISenseInfo` if busy/not ready.
    public func testUnitReady() throws -> SCSISenseInfo? {
        var empty = Data()
        let (_, status, sense) = try executeCDB([0x00, 0, 0, 0, 0, 0], direction: DD_SCSI_DIR_NONE, data: &empty, timeoutMs: 10_000, allowCheckCondition: true)
        return status == 0 ? nil : sense
    }

    public func testUnitReadyStrictNoUnitAttention() throws {
        do {
            if try testUnitReady() != nil { throw BurnEngineError.mediaChanged }
        } catch {
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI TEST UNIT READY 未确认介质就绪且无 Unit Attention。")
        }
    }

    private func requireInstanceBeforeRevivalMutation(
        expectedID: UInt64, liveID: @escaping () -> UInt64?, observedDifferentMedia: @escaping () -> Bool,
        cancelHandle: OperationCancelHandle?
    ) {
        verifyFirstMutation = {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            guard liveID() == expectedID, !observedDifferentMedia() else {
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 首条非只读 CDB 前无法确认原 IOMedia 仍在。")
            }
        }
    }

    public func getMediaEventStatus() throws -> MMCMediaEventStatus {
        var buffer = Data(count: 8)
        let command: [UInt8] = [0x4A, 0x01, 0, 0, 0x10, 0, 0, 0, 8, 0]
        do {
            let (transferred, _, _) = try executeCDB(command, direction: DD_SCSI_DIR_READ, data: &buffer)
            guard transferred >= 8, (UInt16(buffer[0]) << 8 | UInt16(buffer[1])) >= 6,
                  buffer[2] & 0x87 == 0x04, buffer[4] == 0, buffer[5] == 0x02 else {
                throw BurnEngineError.mediaChanged
            }
            return MMCMediaEventStatus(noEventAvailable: false, notificationClass: 4, mediaEvent: 0,
                                       mediaPresent: true, doorOpen: false)
        } catch {
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI GET EVENT STATUS 未确认介质在位、托盘关闭及无介质事件。")
        }
    }

    /// Polls `TEST UNIT READY (0x00)` until the drive finishes a long write / close / format operation.
    public func waitUntilReady(
        timeoutSeconds: Int = 240, cancelHandle: OperationCancelHandle? = nil, abortOnUnitAttention: Bool = false
    ) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + TimeInterval(timeoutSeconds)
        while ProcessInfo.processInfo.systemUptime < deadline {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            if let sense = try testUnitReady() {
                if abortOnUnitAttention && (sense.isUnitAttention || sense.isMediumNotPresent) {
                    throw BurnEngineError.mediaChanged
                }
                if sense.isLongWriteInProgress || sense.isBecomingReady || sense.isUnitAttention {
                    Thread.sleep(forTimeInterval: 0.35)
                    continue
                }
                if sense.isMediumNotPresent {
                    throw BurnEngineError.driveDisconnected
                }
                throw SCSIMMCError.commandFailed(opcode: 0x00, ioReturn: 0, status: 2, sense: sense)
            }
            return
        }
        throw SCSIMMCError.timeout("等待光驱就绪超时（\(timeoutSeconds)s）。")
    }

    /// `GET CONFIGURATION (0x46)` — reads active MMC Profile code (e.g. `0x001B` = DVD+R, `0x001A` = DVD+RW).
    public func getCurrentProfileRaw() throws -> UInt16 {
        var buf = Data(count: 8)
        let cdb: [UInt8] = [0x46, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x08, 0x00]
        let (transferred, _, _) = try executeCDB(cdb, direction: DD_SCSI_DIR_READ, data: &buf)
        guard transferred >= 8 else {
            throw SCSIMMCError.shortTransfer(opcode: 0x46, expected: 8, actual: transferred)
        }
        return (UInt16(buf[6]) << 8) | UInt16(buf[7])
    }

    public func getCurrentProfile() throws -> MMCProfile {
        MMCProfile(rawProfile: try getCurrentProfileRaw())
    }

    /// GET CONFIGURATION with Request Type 2 requests only the specified feature descriptor.
    public func queryFeatureActive(featureCode: UInt16) throws -> Bool {
        var buffer = Data(count: 512)
        let command: [UInt8] = [0x46, 0x02, UInt8(featureCode >> 8), UInt8(truncatingIfNeeded: featureCode),
                                0, 0, 0, 2, 0, 0]
        let (transferred, _, _) = try executeCDB(command, direction: DD_SCSI_DIR_READ, data: &buffer)
        guard transferred >= 8 else {
            throw SCSIMMCError.shortTransfer(opcode: 0x46, expected: 8, actual: transferred)
        }
        let declaredLength = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) } + 4
        guard declaredLength >= 8, UInt64(declaredLength) <= min(UInt64(buffer.count), transferred) else {
            throw SCSIMMCError.unsupportedMedia("GET CONFIGURATION 特征描述符长度无效。")
        }
        if declaredLength == 8 { return false }
        guard declaredLength >= 12, declaredLength == 12 + Int(buffer[11]),
              UInt16(buffer[8]) << 8 | UInt16(buffer[9]) == featureCode else {
            throw SCSIMMCError.unsupportedMedia("GET CONFIGURATION 未返回所请求的特征。")
        }
        return buffer[10] & 1 != 0
    }

    /// `READ CAPACITY (10) (0x25)` — returns exact post-format last LBA and logical block size.
    public func readCapacity() throws -> MMCCapacityInfo {
        var buf = Data(count: 8)
        let cdb: [UInt8] = [0x25, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        let (xfer, _, _) = try executeCDB(cdb, direction: DD_SCSI_DIR_READ, data: &buf)
        guard xfer >= 8 else {
            throw SCSIMMCError.shortTransfer(opcode: 0x25, expected: 8, actual: xfer)
        }
        let lastLBA = (UInt32(buf[0]) << 24) | (UInt32(buf[1]) << 16) | (UInt32(buf[2]) << 8) | UInt32(buf[3])
        let blockSize = (UInt32(buf[4]) << 24) | (UInt32(buf[5]) << 16) | (UInt32(buf[6]) << 8) | UInt32(buf[7])
        return MMCCapacityInfo(lastLBA: lastLBA, blockSize: blockSize)
    }

    /// `READ FORMAT CAPACITIES (0x23)` — lists formattable capacity descriptors reported by the drive for the inserted RW medium.
    public func readFormatCapacities() throws -> [MMCFormatCapacityDescriptor] {
        var buf = Data(count: 256)
        let cdb: [UInt8] = [0x23, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00]
        let (xfer, _, _) = try executeCDB(cdb, direction: DD_SCSI_DIR_READ, data: &buf)
        let listLen = Int(buf[3])
        let end = 4 + listLen
        guard listLen >= 8, listLen.isMultiple(of: 8), end <= buf.count, xfer >= UInt64(end) else {
            throw SCSIMMCError.unsupportedMedia("光驱返回的格式化容量列表不完整，已停止初始化。")
        }
        var out: [MMCFormatCapacityDescriptor] = []
        // Skip first 8-byte Current/Maximum Capacity Descriptor at bytes 4..11; formattable descriptors start at byte 12.
        var off = 12
        while off + 8 <= end {
            let blocks = (UInt32(buf[off]) << 24) | (UInt32(buf[off + 1]) << 16) | (UInt32(buf[off + 2]) << 8) | UInt32(buf[off + 3])
            let fmtType = (buf[off + 4] >> 2) & 0x3F
            out.append(MMCFormatCapacityDescriptor(
                numberOfBlocks: blocks,
                formatType: fmtType,
                descriptorBytes: buf.subdata(in: off..<(off + 8))
            ))
            off += 8
        }
        return out
    }

    /// `READ DISC INFORMATION (0x51)` — reads exact disc status, session count, and track range.
    public func readDiscInformation() throws -> MMCDiscInfo {
        var buf = Data(count: 34)
        let cdb: [UInt8] = [0x51, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x22, 0x00]
        let (xfer, _, _) = try executeCDB(cdb, direction: DD_SCSI_DIR_READ, data: &buf)
        guard xfer >= 16 else {
            throw SCSIMMCError.unsupportedMedia("READ DISC INFORMATION 返回长度不足（\(xfer) 字节）。")
        }
        let discStatus = buf[2] & 0x03
        let lastSessionStatus = (buf[2] >> 2) & 0x03
        let erasable = (buf[2] & 0x10) != 0
        let bgFormatStatus = buf[7] & 0x03
        let numSessions = UInt16(buf[4]) | (UInt16(buf[9]) << 8)
        let firstTrackLastSess = UInt16(buf[5]) | (UInt16(buf[10]) << 8)
        let lastTrackLastSess = UInt16(buf[6]) | (UInt16(buf[11]) << 8)
        return MMCDiscInfo(
            discStatus: discStatus,
            lastSessionStatus: lastSessionStatus,
            erasable: erasable,
            bgFormatStatus: bgFormatStatus,
            numberOfSessions: numSessions,
            firstTrackInLastSession: firstTrackLastSess,
            lastTrackInLastSession: lastTrackLastSess,
            discType: buf[8]
        )
    }

    /// `READ TRACK INFORMATION (0x52)` — reads exact binary NWA, LRA, Track Start, Free Blocks, and Packet Flags!
    public func readTrackInformation(trackNumber: UInt16) throws -> MMCTrackInfo {
        var buf = Data(count: 36)
        let cdb: [UInt8] = [
            0x52,
            0x01, // Address/Number Type = 01b (Logical Track Number)
            0x00, 0x00,
            UInt8((trackNumber >> 8) & 0xFF),
            UInt8(trackNumber & 0xFF),
            0x00,
            0x00, 0x24, // Allocation Length = 36 bytes
            0x00
        ]
        let (xfer, _, _) = try executeCDB(cdb, direction: DD_SCSI_DIR_READ, data: &buf)
        guard xfer >= 28 else {
            throw SCSIMMCError.unsupportedMedia("READ TRACK INFORMATION(\(trackNumber)) 返回长度不足。")
        }

        func readBE32(_ off: Int) -> UInt32 {
            (UInt32(buf[off]) << 24) | (UInt32(buf[off + 1]) << 16) | (UInt32(buf[off + 2]) << 8) | UInt32(buf[off + 3])
        }

        let trkNo = UInt16(buf[2]) | (xfer >= 34 ? (UInt16(buf[32]) << 8) : 0)
        let sessNo = UInt16(buf[3]) | (xfer >= 34 ? (UInt16(buf[33]) << 8) : 0)
        let damage = (buf[5] & 0x20) != 0
        let packet = (buf[6] & 0x20) != 0
        let blank = (buf[6] & 0x40) != 0
        let reservedTrack = (buf[6] & 0x80) != 0
        let fixedPacket = (buf[6] & 0x10) != 0
        let nwaValid = (buf[7] & 0x01) != 0
        let lraValid = xfer >= 32 && (buf[7] & 0x02) != 0

        return MMCTrackInfo(
            trackNumber: trkNo,
            sessionNumber: sessNo,
            damage: damage,
            packet: packet,
            blank: blank,
            reservedTrack: reservedTrack,
            fixedPacket: fixedPacket,
            nwaValid: nwaValid,
            lraValid: lraValid,
            trackStartAddress: readBE32(8),
            nextWritableAddress: readBE32(12),
            freeBlocks: readBE32(16),
            fixedPacketSize: readBE32(20),
            trackSize: readBE32(24),
            lastRecordedAddress: xfer >= 32 ? readBE32(28) : 0
        )
    }

    public func readAllTracks() throws -> [MMCTrackInfo] {
        let disc = try readDiscInformation()
        let maxTrack = max(Int(disc.lastTrackInLastSession), 1)
        var out: [MMCTrackInfo] = []
        for t in 1...min(maxTrack, 99) {
            if let ti = try? readTrackInformation(trackNumber: UInt16(t)) {
                out.append(ti)
            }
        }
        return out
    }

    /// Configures MMC Write Parameters Mode Page (`0x05`) for Incremental/Packet streaming writes
    /// per MMC-5 §7.5.4 (compatible with Windows and macOS optical write workflows).
    public func prepareIncrementalWriteMode(fixedPacket: Bool = false, packetSizeBlocks: UInt32 = 16, multiSession: Bool = true) throws {
        var (selectBuf, pageOff) = try senseWriteParametersPage()
        // Page+2: BUFE (0x40) | Write Type = 0x00 (Packet / Incremental)
        selectBuf[pageOff + 2] = (selectBuf[pageOff + 2] & 0x40) | 0x00
        // Page+3: Multi-Session (bits 7..6 = 11b = 0xC0 if multiSession) | FP (bit 5 = 0x20 if fixedPacket) | Track Mode (0x05 = incremental data)
        let msBits: UInt8 = multiSession ? 0xC0 : 0x00
        let fpBit: UInt8 = fixedPacket ? 0x20 : 0x00
        selectBuf[pageOff + 3] = msBits | fpBit | 0x05
        // Page+4: Data Block Type = 0x08 (Mode 1, 2048 bytes)
        selectBuf[pageOff + 4] = 0x08
        // Page+5: Link Size = 0 (DVD+R lossless linking / drive default)
        selectBuf[pageOff + 5] = 0x00
        // Page+8: Session Format = 0x00 (CD-ROM / DVD Data)
        selectBuf[pageOff + 8] = 0x00
        // Page+10..13: Packet Size (BE32)
        let pkt = fixedPacket ? packetSizeBlocks : 0
        selectBuf[pageOff + 10] = UInt8((pkt >> 24) & 0xFF)
        selectBuf[pageOff + 11] = UInt8((pkt >> 16) & 0xFF)
        selectBuf[pageOff + 12] = UInt8((pkt >> 8) & 0xFF)
        selectBuf[pageOff + 13] = UInt8(pkt & 0xFF)

        try selectWriteParametersPage(&selectBuf, offset: pageOff, expectedMultiSessionBits: msBits,
                                      verifyPacket: fixedPacket)
    }

    public func ensureMultiSessionModePage05() throws {
        var (buffer, offset) = try senseWriteParametersPage()
        buffer[offset + 3] |= 0xC0
        try selectWriteParametersPage(&buffer, offset: offset, expectedMultiSessionBits: 0xC0)
    }

    private func senseWriteParametersPage() throws -> (Data, Int) {
        var buffer = Data(count: 64)
        let command: [UInt8] = [0x5A, 0x08, 0x05, 0, 0, 0, 0, 0, 64, 0]
        let (transferred, _, _) = try executeCDB(command, direction: DD_SCSI_DIR_READ, data: &buffer)
        guard transferred >= 22 else {
            throw SCSIMMCError.unsupportedMedia("光驱不支持 Write Parameters Mode Page (0x05)。")
        }
        let total = Int(UInt16(buffer[0]) << 8 | UInt16(buffer[1])) + 2
        let offset = 8 + Int(UInt16(buffer[6]) << 8 | UInt16(buffer[7]))
        guard total <= buffer.count, UInt64(total) <= transferred, offset + 14 <= total,
              buffer[offset] & 0x7F == 0x05, Int(buffer[offset + 1]) >= 12,
              offset + 2 + Int(buffer[offset + 1]) <= total else {
            throw SCSIMMCError.unsupportedMedia("MODE SENSE (10) 未返回有效的 Page 0x05。")
        }
        return (Data(buffer.prefix(total)), offset)
    }

    private func selectWriteParametersPage(
        _ buffer: inout Data, offset: Int, expectedMultiSessionBits: UInt8, verifyPacket: Bool = false
    ) throws {
        buffer[0] = 0
        buffer[1] = 0
        buffer[2] = 0
        buffer[offset] &= 0x3F
        let command: [UInt8] = [0x55, 0x10, 0, 0, 0, 0, 0, 0, UInt8(buffer.count), 0]
        _ = try executeCDB(command, direction: DD_SCSI_DIR_WRITE, data: &buffer)
        let (readback, readbackOffset) = try senseWriteParametersPage()
        if verifyPacket {
            guard readback[readbackOffset + 2] & 0x1F == 0,
                  readback[readbackOffset + 3] == buffer[offset + 3],
                  readback[readbackOffset + 4] & 0x0F == 8,
                  readback[(readbackOffset + 10)..<(readbackOffset + 14)] == buffer[(offset + 10)..<(offset + 14)]
            else { throw SCSIMMCError.unsupportedMedia("光驱未接受所选的固定包写入方式。") }
        }
        guard readback[readbackOffset + 3] & 0xC0 == expectedMultiSessionBits else {
            throw SCSIMMCError.unsupportedMedia("光驱未保留要求的 Multi-Session 模式。")
        }
    }

    /// `READ (10) (0x28)` — reads `sectorCount` 2048-byte sectors starting at `startLBA`.
    public func readSectors(startLBA: UInt32, sectorCount: UInt16) throws -> Data {
        guard sectorCount > 0 else { return Data() }
        guard UInt64(startLBA) + UInt64(sectorCount) <= UInt64(UInt32.max) + 1 else {
            throw SCSIMMCError.unsupportedMedia("读取扇区范围超出 32 位 LBA 上限。")
        }
        var buf = Data(count: Int(sectorCount) * UDFSpec.sectorSize)
        let cdb: [UInt8] = [
            0x28, 0x00,
            UInt8((startLBA >> 24) & 0xFF), UInt8((startLBA >> 16) & 0xFF),
            UInt8((startLBA >> 8) & 0xFF), UInt8(startLBA & 0xFF),
            0x00,
            UInt8((sectorCount >> 8) & 0xFF), UInt8(sectorCount & 0xFF),
            0x00
        ]
        let (xfer, _, _) = try executeCDB(cdb, direction: DD_SCSI_DIR_READ, data: &buf, timeoutMs: 30_000)
        guard xfer == UInt64(buf.count) else {
            throw SCSIMMCError.shortTransfer(opcode: 0x28, expected: buf.count, actual: xfer)
        }
        return buf
    }

    /// `WRITE (10) (0x2A)` — streams 2048-byte-aligned sectors in ECC-friendly chunks (default 16 sectors = 32 KiB)
    /// with automatic `Long Write In Progress` (`0x02/0x04/0x07` & `0x02/0x04/0x08`) retry backoff.
    public func writeSectors(
        startLBA: UInt32,
        data: Data,
        chunkSectors: Int = 16,
        cancelHandle: OperationCancelHandle? = nil,
        progress: ((UInt64, UInt64) -> Void)? = nil
    ) throws {
        guard data.count % UDFSpec.sectorSize == 0 else {
            throw SCSIMMCError.unsupportedMedia("写入缓冲区必须按 2048 字节扇区对齐。")
        }
        let totalSectors = UInt64(data.count / UDFSpec.sectorSize)
        guard UInt64(startLBA) + totalSectors <= UInt64(UInt32.max) + 1 else {
            throw SCSIMMCError.unsupportedMedia("写入扇区范围超出 32 位 LBA 上限（startLBA=\(startLBA), count=\(totalSectors)）。")
        }
        let step = max(1, min(chunkSectors, 32))
        var writtenSectors: UInt64 = 0

        while writtenSectors < totalSectors {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            let count = Int(min(UInt64(step), totalSectors - writtenSectors))
            let lba = UInt32(UInt64(startLBA) + writtenSectors)
            let byteStart = data.startIndex + Int(writtenSectors) * UDFSpec.sectorSize
            var chunk = data.subdata(in: byteStart..<(byteStart + count * UDFSpec.sectorSize))

            let cdb: [UInt8] = [
                0x2A, 0x00,
                UInt8((lba >> 24) & 0xFF), UInt8((lba >> 16) & 0xFF),
                UInt8((lba >> 8) & 0xFF), UInt8(lba & 0xFF),
                0x00,
                UInt8((count >> 8) & 0xFF), UInt8(count & 0xFF),
                0x00
            ]

            var retries = 0
            let retryDeadline = ProcessInfo.processInfo.systemUptime + 30
            while true {
                if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                let (xfer, status, sense) = try executeCDB(cdb, direction: DD_SCSI_DIR_WRITE, data: &chunk, timeoutMs: 60_000, allowCheckCondition: true)
                if status == 0 {
                    guard xfer == UInt64(chunk.count) else {
                        throw SCSIMMCError.shortTransfer(opcode: 0x2A, expected: chunk.count, actual: xfer)
                    }
                    break
                }
                if (sense.isLongWriteInProgress || sense.isBecomingReady) && retries < 200
                    && ProcessInfo.processInfo.systemUptime < retryDeadline {
                    retries += 1
                    Thread.sleep(forTimeInterval: 0.15)
                    continue
                }
                throw SCSIMMCError.commandFailed(opcode: 0x2A, ioReturn: 0, status: status, sense: sense)
            }

            writtenSectors += UInt64(count)
            progress?(writtenSectors, totalSectors)
        }
    }

    /// Streams a sector-aligned file directly to the optical drive starting at `startLBA`.
    public func writeFileStream(
        from fileURL: URL,
        startLBA: UInt32,
        chunkSectors: Int = 16,
        cancelHandle: OperationCancelHandle? = nil,
        progress: ((UInt64, UInt64) -> Void)? = nil
    ) throws {
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        let version = try SourceFileVersion(source: fileURL)
        let fileSize = UInt64(version.size)
        guard fileSize > 0, fileSize % UInt64(UDFSpec.sectorSize) == 0 else {
            throw SCSIMMCError.unsupportedMedia("镜像文件长度非 2048 字节整数倍。")
        }
        let totalSectors = fileSize / UInt64(UDFSpec.sectorSize)
        guard UInt64(startLBA) + totalSectors <= UInt64(UInt32.max) + 1 else {
            throw SCSIMMCError.unsupportedMedia("写入镜像超出 32 位 LBA 上限（startLBA=\(startLBA), sectors=\(totalSectors)）。")
        }
        let descriptor = open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { throw BurnEngineError.sourceUnavailable(fileURL.path) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }

        guard (1...Int(UInt16.max)).contains(chunkSectors) else {
            throw SCSIMMCError.unsupportedMedia("写入分块大小超出光驱支持范围。")
        }
        let readBatchBytes = min(1_024, chunkSectors) * UDFSpec.sectorSize * 4 // 128 KiB host reads -> 32 KiB SCSI writes
        var written: UInt64 = 0
        while written < totalSectors {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            guard let buf = try handle.read(upToCount: readBatchBytes), !buf.isEmpty else {
                throw SCSIMMCError.unsupportedMedia("镜像文件读取提前结束（已写 \(written)/\(totalSectors) 扇区），写入已中止。")
            }
            guard buf.count % UDFSpec.sectorSize == 0 else {
                throw SCSIMMCError.unsupportedMedia("镜像文件块大小未按 2048 字节对齐（实得 \(buf.count) 字节）。")
            }
            let bufSectors = UInt64(buf.count / UDFSpec.sectorSize)
            guard written + bufSectors <= totalSectors else {
                throw SCSIMMCError.unsupportedMedia("镜像文件在写入期间意外增大，已中止写入。")
            }
            try version.requireUnchanged(source: fileURL, descriptor: descriptor)
            try writeSectors(
                startLBA: UInt32(UInt64(startLBA) + written),
                data: buf,
                chunkSectors: chunkSectors,
                cancelHandle: cancelHandle
            ) { subDone, _ in
                progress?(written + subDone, totalSectors)
            }
            written += bufSectors
        }
        guard written == totalSectors else {
            throw SCSIMMCError.unsupportedMedia("镜像写入扇区数不完整（预期 \(totalSectors)，实写 \(written)）。")
        }
        try version.check(source: fileURL, descriptor: descriptor, bytesRead: written * UInt64(UDFSpec.sectorSize))
    }

    /// Executes an `IMMED=1` MMC command (`SYNCHRONIZE CACHE`, `CLOSE TRACK/SESSION`, `FORMAT UNIT`).
    /// Per MMC-5/6, a `CHECK CONDITION` with `NOT READY / becoming ready / operation in progress` means the drive
    /// REJECTED this command because an earlier operation was still active — we must wait until ready and RE-ISSUE
    /// the command, never reporting success until the command itself returns `GOOD (0x00)` followed by completion.
    private func executeDeferredMMCOperation(
        cdb: [UInt8],
        direction: dd_scsi_direction_t,
        payload: Data = Data(),
        commandTimeoutMs: UInt32,
        waitTimeoutSeconds: Int,
        cancelHandle: OperationCancelHandle?,
        maxCommandRetries: Int = 8,
        abortOnUnitAttention: Bool = false
    ) throws {
        let opcode = cdb.first ?? 0
        var lastStatus: UInt32 = 2
        var lastSense = SCSISenseInfo(senseKey: 0, asc: 0, ascq: 0)
        let deadline = ProcessInfo.processInfo.systemUptime + TimeInterval(max(5, min(86_400, waitTimeoutSeconds)))

        for attempt in 0..<max(1, maxCommandRetries) {
            if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
            var buf = payload
            let (_, status, sense) = try executeCDB(
                cdb,
                direction: direction,
                data: &buf,
                timeoutMs: commandTimeoutMs,
                allowCheckCondition: true
            )
            if status == 0 {
                // Command accepted with GOOD — now wait for the deferred hardware operation to finish.
                let remaining = max(1, Int(ceil(deadline - ProcessInfo.processInfo.systemUptime)))
                try waitUntilReady(timeoutSeconds: remaining, cancelHandle: cancelHandle, abortOnUnitAttention: abortOnUnitAttention)
                return
            }
            lastStatus = status
            lastSense = sense
            if (sense.isLongWriteInProgress || sense.isBecomingReady) && attempt + 1 < maxCommandRetries {
                let remaining = Int(ceil(deadline - ProcessInfo.processInfo.systemUptime))
                guard remaining > 0 else {
                    throw SCSIMMCError.timeout("等待光驱接受命令 0x\(String(format: "%02X", opcode)) 超时。")
                }
                // Wait for the prior drive activity to finish, then re-issue this command!
                try waitUntilReady(timeoutSeconds: remaining, cancelHandle: cancelHandle, abortOnUnitAttention: abortOnUnitAttention)
                continue
            }
            throw SCSIMMCError.commandFailed(opcode: opcode, ioReturn: 0, status: status, sense: sense)
        }
        throw SCSIMMCError.commandFailed(opcode: opcode, ioReturn: 0, status: lastStatus, sense: lastSense)
    }

    /// `SYNCHRONIZE CACHE (0x35)` + `TEST UNIT READY` wait.
    public func synchronizeCache(
        timeoutSeconds: Int = 120, cancelHandle: OperationCancelHandle? = nil, abortOnUnitAttention: Bool = false
    ) throws {
        let cdb: [UInt8] = [0x35, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00] // IMMED=1
        try executeDeferredMMCOperation(
            cdb: cdb,
            direction: DD_SCSI_DIR_NONE,
            commandTimeoutMs: 30_000,
            waitTimeoutSeconds: timeoutSeconds,
            cancelHandle: cancelHandle,
            abortOnUnitAttention: abortOnUnitAttention
        )
    }

    /// Issues MMC `CLOSE TRACK/SESSION (0x5B)` per MMC-5 §6.3.
    public func closeTrackOrSession(
        function: MMCCloseFunction,
        trackNumber: UInt16 = 0,
        timeoutSeconds: Int = 240,
        cancelHandle: OperationCancelHandle? = nil,
        abortOnUnitAttention: Bool = false
    ) throws {
        let cdb: [UInt8] = [
            0x5B,
            0x01, // IMMED = 1
            function.rawValue & 0x07,
            0x00,
            UInt8((trackNumber >> 8) & 0xFF),
            UInt8(trackNumber & 0xFF),
            0x00, 0x00, 0x00, 0x00
        ]
        try executeDeferredMMCOperation(
            cdb: cdb,
            direction: DD_SCSI_DIR_NONE,
            commandTimeoutMs: 60_000,
            waitTimeoutSeconds: timeoutSeconds,
            cancelHandle: cancelHandle,
            abortOnUnitAttention: abortOnUnitAttention
        )
    }

    public func repairTrack(trackNumber: UInt16, cancelHandle: OperationCancelHandle? = nil) throws {
        let command: [UInt8] = [0x58, 1, 0, 0, UInt8(trackNumber >> 8), UInt8(truncatingIfNeeded: trackNumber),
                                0, 0, 0, 0]
        try executeDeferredMMCOperation(cdb: command, direction: DD_SCSI_DIR_NONE,
                                        commandTimeoutMs: 60_000, waitTimeoutSeconds: 240,
                                        cancelHandle: cancelHandle, abortOnUnitAttention: true)
    }

    package static func verifyMediaInstanceAndAppendablePreconditionsInLock(
        session: SCSIMMCSession, context: DiscRevivalLockContext, requiredPayloadBlocks: UInt64,
        liveMediaRegistryID: () -> UInt64?, observedDifferentMedia: () -> Bool
    ) throws -> (profile: MMCProfile, disc: MMCDiscInfo, track: MMCTrackInfo) {
        let request = context.request
        let target = context.target
        func verifyInstance() throws {
            guard session.hasExclusiveAccess, let seconds = session.exclusiveAcquisitionSeconds, seconds <= 1.0 else {
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 独占访问未取得或单次取锁超过 1 秒。")
            }
            // SCSITask quiesces the kernel LUN driver. If IOMedia vanishes under this lock, v6 requires refusal.
            let id = liveMediaRegistryID()
            guard id == request.expectedMediaRegistryID else {
                throw BurnEngineError.mediaChanged(technicalDetail:
                    "SCSI 独占锁内 IOMedia ID 为 \(id.map(String.init) ?? "缺失")，预期 \(request.expectedMediaRegistryID)。")
            }
            guard !observedDifferentMedia() else {
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 取锁期间监控到其他 IOMedia。")
            }
        }
        guard !request.config.testBurnOnly, request.recoveryInfo.allSkippedHaveStrongEvidence else {
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 锁内复核：模拟刻录标记或失败区段证据不足。")
        }
        try verifyInstance()
        try session.testUnitReadyStrictNoUnitAttention()
        _ = try session.getMediaEventStatus()

        let profile = try session.getCurrentProfile()
        guard let trackNumber = UInt16(exactly: target.trackNumber) else {
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 锁内复核：目标轨号超出 MMC 字段范围。")
        }
        let disc = try session.readDiscInformation()
        let track = try session.readTrackInformation(trackNumber: trackNumber)
        try verifyMMCAppendableClosePreconditions(session: session, profile: profile, discInfo: disc,
            trackInfo: track, requiredPayloadBlocks: requiredPayloadBlocks, expectedMediaType: context.mediaType)
        guard disc.lastTrackInLastSession == trackNumber,
              track.trackNumber == trackNumber, track.sessionNumber == disc.numberOfSessions,
              Int(track.sessionNumber) == target.sessionNumber, UInt64(track.trackStartAddress) == target.startLBA,
              (track.nwaValid ? UInt64(track.nextWritableAddress) : nil) == target.nextWritableAddress,
              target.verifiedLastRecordedLBA == nil
                || (track.lraValid && UInt64(track.lastRecordedAddress) == target.verifiedLastRecordedLBA) else {
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 锁内复核：目标末轨的会话号、起点、NWA 或 LRA 不一致。")
        }

        switch request.recoveryInfo.strategy {
        case let .appendOpenPacketUDFVAT(number, nwa):
            guard number == target.trackNumber, target.lifecycleState == .openRecorded,
                  track.packet, !track.damage, !track.blank, track.nwaValid, track.lraValid,
                  UInt64(track.nextWritableAddress) == nwa else {
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 锁内复核：开放封包轨道的写入状态或 NWA 已变化。")
            }
            if track.fixedPacket {
                let packetSize = UInt64(track.fixedPacketSize)
                guard packetSize > 0, packetSize <= 32, (nwa - target.startLBA) % packetSize == 0,
                      requiredPayloadBlocks % packetSize == 0 else {
                    throw SCSIMMCError.unsupportedMedia("恢复包未对齐到开放轨道的固定封包边界。")
                }
            }
        case let .sealDamagedTrackOnly(number):
            guard number == target.trackNumber, target.lifecycleState == .damagedUnclosed, track.damage else {
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 锁内复核：末轨不再符合受损轨道闭合条件。")
            }
        default:
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 锁内复核：策略与轨道校验路径不匹配。")
        }

        let backend = RecordedSectorBackend(base: MMCReadBackend(session: session), ranges: context.recordedRanges)
        switch (request.recoveryInfo.baseline.content, context.baseline) {
        case let (.udfVAT(pin, pbn, icbHash, payloadHash, revision, serial, vat200, serialMatches), .udf(info)):
            guard info.vatICBLBA == pin, info.vatICBPBN == pbn,
                  info.vatICBSectorSHA256 == icbHash, info.vatPayloadSHA256 == payloadHash,
                  info.udfRevision == revision, revision == 0x0201, info.tagSerialNumber == serial,
                  info.vatIsUDF200 && vat200, info.vdsTagSerialConsistent && serialMatches,
                  info.metadataPartitionRef == nil else {
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 锁内复核：UDF VAT 或卷描述符指纹与确认时不一致。")
            }
            do {
                try UDFSessionReader.verifyPinnedVAT(backend: backend, expected: info)
            } catch BurnEngineError.mediaChanged {
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 锁内复读：历史 VAT ICB 或 VAT 数据指纹变化。")
            }
        case let (.iso9660(pvdHash, _, true), .iso9660(pvdLBA)):
            guard let pvd = try? backend.readAlignedSectors(lba: pvdLBA, count: 1),
                  opticalSectorSHA256(pvd) == pvdHash else {
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 锁内复读：历史 ISO 主卷描述符读取失败或指纹变化。")
            }
        default:
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 锁内复核：历史区段基线类型不匹配。")
        }

        if case .appendOpenPacketUDFVAT = request.recoveryInfo.strategy {
            guard let pin = request.recoveryInfo.baseline.content.pinnedVATLBA, pin < UInt64(track.lastRecordedAddress),
                  request.recoveryInfo.skippedSessions.contains(where: {
                      $0.sessionNumber == target.sessionNumber && $0.trackNumbers == [target.trackNumber]
                          && $0.startLBA == pin + 1 && $0.endLBA == UInt64(track.lastRecordedAddress)
                          && $0.evidence == .emptyOrCorruptVerified
                  }),
                  UDFSessionReader.assessFailedUDFSession(backend: backend, startLBA: pin + 1,
                      endLBA: UInt64(track.lastRecordedAddress), allowVolumeRecognitionSequence: false)
                      == .emptyOrCorruptVerified else {
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 锁内复读：未能重现开放轨道尾部的强失败证据。")
            }
        }
        try verifyInstance()
        return (profile, disc, track)
    }

    private static func verifyMMCAppendableClosePreconditions(
        session: SCSIMMCSession, profile: MMCProfile, discInfo: MMCDiscInfo,
        trackInfo: MMCTrackInfo, requiredPayloadBlocks: UInt64, expectedMediaType: String
    ) throws {
        guard discInfo.discStatus == 1, discInfo.lastSessionStatus == 1,
              discInfo.numberOfSessions > 0, discInfo.firstTrackInLastSession > 0,
              discInfo.firstTrackInLastSession <= discInfo.lastTrackInLastSession else {
            throw SCSIMMCError.unsupportedMedia("光驱未报告可安全闭合的开放区段。")
        }
        let mediaType: String
        switch profile {
        case .cdR: mediaType = "CD-R"
        case .dvdRSequential: mediaType = "DVD-R"
        case .dvdRWSequential: mediaType = "DVD-RW"
        case .dvdPlusR: mediaType = "DVD+R"
        case .bdRSRM:
            guard try !session.queryFeatureActive(featureCode: 0x0038) else {
                throw SCSIMMCError.unsupportedMedia("BD-R SRM+POW 不支持安全闭合区段后续写。")
            }
            mediaType = "BD-R"
        default:
            throw SCSIMMCError.unsupportedMedia("不支持此 MMC Profile 的原地救活。")
        }
        guard mediaType == expectedMediaType.uppercased() else {
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 锁内复核：MMC Profile 与确认的介质类型不一致。")
        }
        let sessions = Int(discInfo.numberOfSessions)
        if let reason = StagingPlanner.validateAppendableAfterClose(
            mediaType: mediaType, currentClosedSessionCount: sessions - 1, targetSessionNumber: sessions,
            targetTrackNumber: Int(discInfo.lastTrackInLastSession), requiredPayloadBlocks: requiredPayloadBlocks,
            freeBlocks: UInt64(trackInfo.freeBlocks), allowSCSIProbedBDR: profile == .bdRSRM
        ) {
            throw SCSIMMCError.unsupportedMedia(reason)
        }
    }

    package static func executeSealDamagedTrackInLock(
        session: SCSIMMCSession, context: DiscRevivalLockContext,
        liveMediaRegistryID: @escaping () -> UInt64?, observedDifferentMedia: @escaping () -> Bool,
        cancelHandle: OperationCancelHandle? = nil
    ) throws -> DiscRevivalCompletedStep {
        guard case .sealDamagedTrackOnly = context.request.recoveryInfo.strategy else {
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 闭轨：确认请求不是独立的受损轨道闭合操作。")
        }
        let verified = try verifyMediaInstanceAndAppendablePreconditionsInLock(session: session, context: context,
            requiredPayloadBlocks: 0, liveMediaRegistryID: liveMediaRegistryID, observedDifferentMedia: observedDifferentMedia)
        session.requireInstanceBeforeRevivalMutation(expectedID: context.request.expectedMediaRegistryID,
            liveID: liveMediaRegistryID, observedDifferentMedia: observedDifferentMedia, cancelHandle: cancelHandle)
        defer { session.verifyFirstMutation = nil }
        var track = verified.track
        var disc = verified.disc
        func reread() throws {
            (disc, track) = try session.rereadRevivalTrack(original: verified.track)
        }
        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        if verified.profile.requiresMultiSessionModePage {
            try session.ensureMultiSessionModePage05()
            try reread()
            guard track.damage else {
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 闭轨：设置写入模式后，末轨不再报告受损。")
            }
        }
        let repairable = verified.profile == .dvdRSequential || verified.profile == .dvdRWSequential
        if repairable, track.damage, !track.nwaValid {
            var repairFailure: Error?
            do {
                try session.repairTrack(trackNumber: track.trackNumber, cancelHandle: cancelHandle)
            } catch {
                repairFailure = error
            }
            try reread()
            if let repairFailure {
                guard case let SCSIMMCError.commandFailed(opcode, ioReturn, status, sense) = repairFailure,
                      opcode == 0x58, ioReturn == 0, status == 2, sense.senseKey == 5, sense.ascq == 0,
                      sense.asc == 0x20 || sense.asc == 0x2C else { throw repairFailure }
            }
        }
        if track.damage || track.nwaValid || track.reservedTrack {
            guard disc.lastSessionStatus == 1, disc.numberOfSessions == verified.disc.numberOfSessions else {
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 闭轨：闭合前末区段状态或会话数已变化。")
            }
            try session.closeTrackOrSession(function: .closeTrack, trackNumber: track.trackNumber,
                                            cancelHandle: cancelHandle, abortOnUnitAttention: true)
            try reread()
            guard !track.damage, !track.nwaValid else {
                throw SCSIMMCError.unsupportedMedia("关闭轨道后光驱仍报告该轨道受损或开放。")
            }
        }
        try session.closeRevivalSessionIfOpen(disc: disc, original: verified.track, profile: verified.profile,
                                              cancelHandle: cancelHandle)
        return .damagedTrackSealed
    }

    package static func executeOpenPacketRevivalInLock(
        session: SCSIMMCSession, context: DiscRevivalLockContext, built: UDFBuildResult,
        liveMediaRegistryID: @escaping () -> UInt64?, observedDifferentMedia: @escaping () -> Bool,
        cancelHandle: OperationCancelHandle?, progress: ((UInt64, UInt64) -> Void)?
    ) throws -> UInt64 {
        guard case let .appendOpenPacketUDFVAT(_, nwa) = context.request.recoveryInfo.strategy,
              case let .udf(oldVAT) = context.baseline,
              !built.includedSessionHeader, built.startLBA == nwa, built.totalBlocks > 0,
              let writeStart = UInt32(exactly: nwa), let lba = built.vatICBLBA,
              let vatLBA = UInt32(exactly: lba), lba >= nwa, lba - nwa == built.totalBlocks - 1,
              vatLBA >= oldVAT.partitionStartLBA,
              built.previousVATICBLBA == oldVAT.vatICBLBA, built.previousVATICBSectorSHA256 == oldVAT.vatICBSectorSHA256,
              built.previousVATPayloadSHA256 == oldVAT.vatPayloadSHA256,
              built.previousVATPhysicalExtents == oldVAT.vatExtentPhysicalRuns else {
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 开放轨道续写：生成的封包与 NWA 或历史 VAT 指纹不匹配。")
        }
        let file = try RawSectorReaderBackend(url: built.outputURL)
        let expectedVAT = try file.readAlignedSectors(lba: lba - nwa, count: 1)
        guard let tag = UDFSpec.parseAndVerifyTag(expectedVAT, expectedTagID: .fileEntry,
                                                 expectedLocation: vatLBA - oldVAT.partitionStartLBA),
              tag.tagSerialNumber == oldVAT.tagSerialNumber,
              expectedVAT[27] == UDFSpec.ICBFileType.virtualAllocationTable.rawValue else {
            throw BurnEngineError.burnFailed("生成的救活封包含有无效的 VAT ICB。")
        }
        let verified = try verifyMediaInstanceAndAppendablePreconditionsInLock(session: session, context: context,
            requiredPayloadBlocks: built.totalBlocks, liveMediaRegistryID: liveMediaRegistryID,
            observedDifferentMedia: observedDifferentMedia)
        session.requireInstanceBeforeRevivalMutation(expectedID: context.request.expectedMediaRegistryID,
            liveID: liveMediaRegistryID, observedDifferentMedia: observedDifferentMedia, cancelHandle: cancelHandle)
        defer { session.verifyFirstMutation = nil }

        if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
        if verified.profile.requiresMultiSessionModePage {
            try session.prepareIncrementalWriteMode(fixedPacket: verified.track.fixedPacket,
                                                    packetSizeBlocks: verified.track.fixedPacketSize)
            let (disc, track) = try session.rereadRevivalTrack(original: verified.track)
            guard disc == verified.disc, track == verified.track else {
                throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 开放轨道续写：设置写入模式后盘片或轨道状态变化。")
            }
        }
        let chunkSize = verified.track.fixedPacket ? Int(verified.track.fixedPacketSize) : Int(verified.profile.eccAlignmentBlocks)
        try session.writeFileStream(from: built.outputURL, startLBA: writeStart, chunkSectors: chunkSize,
                                    cancelHandle: cancelHandle, progress: progress)
        _ = try session.rereadRevivalTrack(original: verified.track)
        try session.synchronizeCache(cancelHandle: cancelHandle, abortOnUnitAttention: true)
        let (syncedDisc, syncedTrack) = try session.rereadRevivalTrack(original: verified.track)
        guard syncedDisc.lastSessionStatus == 1, syncedDisc.numberOfSessions == verified.disc.numberOfSessions,
              syncedTrack.nwaValid, !syncedTrack.damage, UInt64(syncedTrack.nextWritableAddress) > lba else {
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 开放轨道续写：刷盘后会话状态、NWA 或轨道损坏状态异常。")
        }
        try session.closeTrackOrSession(function: .closeTrack, trackNumber: verified.track.trackNumber,
                                        cancelHandle: cancelHandle, abortOnUnitAttention: true)
        let (closedDisc, closedTrack) = try session.rereadRevivalTrack(original: verified.track)
        guard !closedTrack.damage, !closedTrack.nwaValid else {
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 开放轨道续写：闭合后仍报告轨道受损或开放。")
        }
        try session.closeRevivalSessionIfOpen(disc: closedDisc, original: verified.track, profile: verified.profile,
                                              cancelHandle: cancelHandle)
        guard try session.readSectors(startLBA: vatLBA, sectorCount: 1) == expectedVAT else {
            throw BurnEngineError.burnFailed("写后回读的 VAT ICB 与恢复包不一致。")
        }
        return lba
    }

    private func rereadRevivalTrack(original: MMCTrackInfo) throws -> (MMCDiscInfo, MMCTrackInfo) {
        let disc = try readDiscInformation()
        let track = try readTrackInformation(trackNumber: original.trackNumber)
        guard disc.discStatus == 1, track.trackNumber == original.trackNumber,
              track.sessionNumber == original.sessionNumber, track.trackStartAddress == original.trackStartAddress else {
            throw BurnEngineError.mediaChanged(technicalDetail: "SCSI 回读：盘片状态或目标轨道几何与锁内复核时不一致。")
        }
        return (disc, track)
    }

    private func closeRevivalSessionIfOpen(
        disc: MMCDiscInfo, original: MMCTrackInfo, profile: MMCProfile, cancelHandle: OperationCancelHandle?
    ) throws {
        if disc.lastSessionStatus == 1, disc.numberOfSessions == original.sessionNumber {
            try closeTrackOrSession(function: .closeSessionBorder, cancelHandle: cancelHandle, abortOnUnitAttention: true)
        }
        let (closedDisc, closedTrack) = try rereadRevivalTrack(original: original)
        guard closedDisc.lastSessionStatus == 3 || closedDisc.lastSessionStatus == 0,
              !closedTrack.damage, !closedTrack.nwaValid, original.trackNumber < UInt16.max else {
            throw SCSIMMCError.unsupportedMedia("光驱未确认原区段已闭合并保持可续写。")
        }
        let nextNumber = original.trackNumber + 1
        let blank = try (try? readTrackInformation(trackNumber: nextNumber)) ?? readTrackInformation(trackNumber: 0xFFFF)
        guard blank.trackNumber == nextNumber, blank.sessionNumber > original.sessionNumber, blank.blank,
              !blank.damage, blank.nwaValid, blank.nextWritableAddress == blank.trackStartAddress,
              blank.trackStartAddress > original.trackStartAddress,
              !closedTrack.lraValid || blank.trackStartAddress > closedTrack.lastRecordedAddress,
              blank.freeBlocks > 0, profile != .dvdPlusR || blank.freeBlocks >= 4096 else {
            throw SCSIMMCError.unsupportedMedia("闭合区段后光驱未确认有空间可用的下一条空白轨道。")
        }
    }

    /// Sends `FORMAT UNIT (0x04)` with a 12-byte MMC Format Parameter List (`IMMED=1`) and verifies CHECK CONDITION strictly.
    func executeFormatUnit(descriptorBytes: Data, timeoutSeconds: Int, cancelHandle: OperationCancelHandle?, strict: Bool = false) throws {
        guard descriptorBytes.count == 8 else {
            throw SCSIMMCError.unsupportedMedia("光驱返回的格式描述符不完整。")
        }
        var paramList = Data(count: 12)
        paramList[1] = 0x02 // FOV=0, IMMED=1
        paramList[3] = 0x08 // Format Descriptor Length = 8
        paramList.replaceSubrange(4..<12, with: descriptorBytes)
        let cdb: [UInt8] = [0x04, 0x11, 0x00, 0x00, 0x00, 0x00] // FmtData=1, CmpList=0, FormatCode=1
        try executeDeferredMMCOperation(
            cdb: cdb,
            direction: DD_SCSI_DIR_WRITE,
            payload: paramList,
            commandTimeoutMs: 30_000,
            waitTimeoutSeconds: timeoutSeconds,
            cancelHandle: cancelHandle, maxCommandRetries: strict ? 1 : 8, abortOnUnitAttention: strict
        )
    }

    /// `FORMAT UNIT (0x04)` for DVD+RW Background Format (`Format Type = 0x26`), enabling random-access writes on a blank DVD+RW.
    public func formatDVDPlusRW(timeoutSeconds: Int = 180, cancelHandle: OperationCancelHandle? = nil) throws {
        var desc = Data(count: 8)
        desc[0] = 0xFF; desc[1] = 0xFF; desc[2] = 0xFF; desc[3] = 0xFF
        desc[4] = 0x26 << 2 // Format Type 0x26 = DVD+RW Basic Format
        try executeFormatUnit(descriptorBytes: desc, timeoutSeconds: timeoutSeconds, cancelHandle: cancelHandle)
    }

    /// `FORMAT UNIT (0x04)` for unformatted BD-RE (`Format Type = 0x30` with Spare Area or `0x31` No Spare Area,
    /// or `0x00` when explicitly advertised by `READ FORMAT CAPACITIES (0x23)`).
    public func formatBDRE(timeoutSeconds: Int = 300, cancelHandle: OperationCancelHandle? = nil) throws {
        let caps = try readFormatCapacities().filter { $0.numberOfBlocks > 0 }
        let chosen: Data
        if let desc30 = caps.first(where: { $0.formatType == 0x30 }) {
            chosen = desc30.descriptorBytes
        } else if let desc31 = caps.first(where: { $0.formatType == 0x31 }) {
            chosen = desc31.descriptorBytes
        } else if let desc00 = caps.first(where: { $0.formatType == 0x00 }) {
            chosen = desc00.descriptorBytes
        } else {
            throw SCSIMMCError.unsupportedMedia("光驱未提供可用的 BD-RE 格式化参数，已停止初始化。")
        }
        try executeFormatUnit(descriptorBytes: chosen, timeoutSeconds: timeoutSeconds, cancelHandle: cancelHandle)
    }

    /// `FORMAT UNIT (0x04)` to convert Sequential DVD-RW (`0x0014`) to Restricted Overwrite (`0x0013`)
    /// using drive-reported Format Type `0x15` (Quick Format) or `0x00` (Full Format).
    public func formatDVDRWRestrictedOverwrite(timeoutSeconds: Int = 300, cancelHandle: OperationCancelHandle? = nil) throws {
        let caps = try readFormatCapacities().filter { $0.numberOfBlocks > 0 }
        let chosen: Data
        if let quick = caps.first(where: { $0.formatType == 0x15 }) {
            chosen = quick.descriptorBytes
        } else if let full = caps.first(where: { $0.formatType == 0x00 }) {
            chosen = full.descriptorBytes
        } else {
            throw SCSIMMCError.unsupportedMedia("光驱未提供将顺序 DVD-RW 转换为随机覆写模式（0x0013）的格式化描述符。")
        }
        try executeFormatUnit(descriptorBytes: chosen, timeoutSeconds: timeoutSeconds, cancelHandle: cancelHandle)
    }
}

private struct MMCReadBackend: UDFBlockReadable {
    let session: SCSIMMCSession
    let sectorSize = UDFSpec.sectorSize
    let totalSectorsIfRegularFile: UInt64? = nil

    func readAlignedSectors(lba: UInt64, count: Int) throws -> Data {
        guard let lba = UInt32(exactly: lba), let count = UInt16(exactly: count) else {
            throw BurnEngineError.multiSessionOffsetsUnavailable
        }
        return try session.readSectors(startLBA: lba, sectorCount: count)
    }
}
