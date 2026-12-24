import DiskArbitration
import Foundation
import IOKit

/// BSD disk numbers can be reused after unplug or sleep. A post-write mount
/// is optional; it must never target whatever now happens to have that number.
package struct OpticalDiskBinding: Sendable {
    let name: String
    let driveID: UInt64
    let mediaID: UInt64

    package init(name: String, driveID: UInt64, mediaID: UInt64) throws {
        guard driveID != 0, mediaID != 0, name.hasPrefix("disk"),
              UInt32(name.dropFirst(4)) != nil, name.dropFirst(4).utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw BurnEngineError.cannotIdentifyMedia
        }
        self.name = name
        self.driveID = driveID
        self.mediaID = mediaID
    }

    package func accepts(registered: UInt64?, whole: UInt64?, disk: UInt64?, differentMedia: Bool) -> Bool {
        !differentMedia && registered == mediaID && whole == mediaID && disk == mediaID
    }

    func verify(_ disk: DADisk, monitor: OpticalMediaInstanceMonitor) -> Bool {
        guard let bsd = DADiskGetBSDName(disk), String(cString: bsd) == name else { return false }
        let service = DADiskCopyIOMedia(disk)
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS else { return false }
        return accepts(registered: HardwareScanner.registryEntryID(forBSDName: name, inDrive: String(driveID)),
                       whole: HardwareScanner.liveMediaRegistryID(forOpticalDriveRegistryID: driveID),
                       disk: id, differentMedia: monitor.observedDifferentMedia)
    }

    func isCurrent(_ monitor: OpticalMediaInstanceMonitor) -> Bool {
        accepts(registered: HardwareScanner.registryEntryID(forBSDName: name, inDrive: String(driveID)),
                whole: HardwareScanner.liveMediaRegistryID(forOpticalDriveRegistryID: driveID),
                disk: mediaID, differentMedia: monitor.observedDifferentMedia)
    }
}

/// Disk Arbitration's one-shot completion may be missing or arrive after a
/// deadline. A non-reused, opaque token keeps late callbacks from dereferencing
/// a released Swift object, without leaking a retained object on each timeout.
package final class DiskRequest: @unchecked Sendable {
    private final class Registry: @unchecked Sendable {
        let lock = NSLock()
        var next: UInt = 0
        var waiting: [UInt: DiskRequest] = [:]

        func register(_ request: DiskRequest) -> UInt {
            lock.withLock {
                repeat { next &+= 1 } while next == 0 || waiting[next] != nil
                waiting[next] = request
                return next
            }
        }

        func take(_ token: UInt) -> DiskRequest? {
            lock.withLock { waiting.removeValue(forKey: token) }
        }
    }

    private static let registry = Registry()
    private let semaphore = DispatchSemaphore(value: 0)
    private var success = false
    package private(set) var token: UInt = 0

    package init() {
        token = Self.registry.register(self)
    }

    package static func reply(token: UInt, success: Bool) {
        guard let request = registry.take(token) else { return }
        request.success = success
        request.semaphore.signal()
    }

    package func wait(seconds: TimeInterval) -> Bool {
        defer { _ = Self.registry.take(token) }
        guard seconds.isFinite, seconds >= 0, seconds <= 3600,
              semaphore.wait(timeout: .now() + seconds) == .success else { return false }
        return success
    }
}
