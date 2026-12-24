import Darwin
import Foundation

/// Only read-only discovery runs in a disposable copy of this executable.
/// No device paths, output paths or write requests are accepted by the worker.
/// A wedged device ioctl cannot be interrupted by cancelling a Swift Task.
public enum OpticalReadWorker {
    public static let flag = "--discdeck-read"
    public static let discoveryLeaseID = "DiscDeck.metadata"

    public enum Failure: Error, LocalizedError, Equatable {
        case timeout, unavailable, invalidResult, mediaChanged

        public var errorDescription: String? {
            switch self {
            case .timeout: "光驱长时间没有响应，已暂停读取。请检查连接线和供电，再点“重新检测”。"
            case .unavailable: "读取进程意外结束。请检查光驱连接，再点“重新检测”。"
            case .invalidResult: "未能完整读取光驱信息。请重新检测。"
            case .mediaChanged: "读取时光盘状态发生变化。请等待光驱稳定，再重新检测。"
            }
        }
    }

    private enum Reply: Codable, Sendable {
        case devices(OpticalSnapshot)
        case disc(DriveInfo)
        case changed
    }

    public static func respond(to arguments: [String]) throws -> Data {
        // This entry point runs only in the disposable helper. Stop any outstanding
        // drutil reader before exiting when the parent cancels or closes.
        let signalSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global(qos: .userInitiated))
        signal(SIGTERM, SIG_IGN)
        signalSource.setEventHandler {
            SubprocessTracker.shared.terminateAll(waitUpTo: 0.15, enteringShutdown: true)
            _exit(128 + SIGTERM)
        }
        signalSource.resume()
        defer {
            signal(SIGTERM, SIG_DFL)
            signalSource.cancel()
        }
        return try respond(to: arguments, discover: {
            HardwareScanner.scan(allowDeepProbe: false, includeToolVersion: false)
        }, read: { drive, snapshot in
            HardwareScanner.probeDrive(drive, totalDriveCount: snapshot.drives.count,
                                        toolchain: snapshot.toolchain, bypassCache: true).media
        }, identity: { HardwareScanner.registryEntryID(forBSDName: $0) })
    }

    package static func respond(to arguments: [String], discover: () -> OpticalSnapshot,
                                read: (DriveInfo, OpticalSnapshot) -> MediaInfo,
                                identity: (String) -> UInt64?) throws -> Data {
        guard arguments == ["devices"] || (arguments.count == 3 && arguments.first == "disc") else {
            throw Failure.invalidResult
        }
        let snapshot = discover()
        let encoder = JSONEncoder()
        if arguments.count == 1 { return try encoder.encode(Reply.devices(snapshot)) }
        // Re-discover the drive locally. Never trust a cached BSD name after reconnect.
        guard var drive = snapshot.drives.first(where: { $0.id == arguments[1] }),
              drive.media.state == .present, !drive.media.isBlank,
              String(drive.media.registryEntryID ?? 0) == arguments[2] else {
            return try encoder.encode(Reply.changed)
        }
        let result = read(drive, snapshot)
        if let bsd = drive.media.bsdName, identity(bsd) != drive.media.registryEntryID {
            return try encoder.encode(Reply.changed)
        }
        drive.media = result
        return try encoder.encode(Reply.disc(drive))
    }

    public static func scan(cancel: OperationCancelHandle) async throws -> OpticalSnapshot {
        let payload = try await launch(arguments: [flag, "devices"], timeout: 12, cancel: cancel,
                                       driveID: discoveryLeaseID)
        var snapshot = try decodeSnapshot(payload)
        try Task.checkCancellation()
        snapshot.toolchain = ToolchainDetector.detect()
        return snapshot
    }

    package static func decodeSnapshot(_ payload: Data) throws -> OpticalSnapshot {
        guard case .devices(let snapshot) = try? JSONDecoder().decode(Reply.self, from: payload),
              Set(snapshot.drives.map(\.id)).count == snapshot.drives.count else {
            throw Failure.invalidResult
        }
        return snapshot
    }

    public static func probe(_ drive: DriveInfo, hasXorriso: Bool) async throws -> MediaInfo {
        let arguments = [flag, "disc", drive.id, String(drive.media.registryEntryID ?? 0)]
        let payload = try await launch(arguments: arguments, timeout: 60, cancel: OperationCancelHandle(),
                                       driveID: drive.id)
        return try decodeMedia(payload, drive: drive, hasXorriso: hasXorriso)
    }

    package static func decodeMedia(_ payload: Data, drive: DriveInfo, hasXorriso: Bool) throws -> MediaInfo {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: payload) else { throw Failure.invalidResult }
        guard case .disc(let actual) = reply,
              DiscProbeFingerprint(drive: actual, hasXorriso: hasXorriso)
                == DiscProbeFingerprint(drive: drive, hasXorriso: hasXorriso) else { throw Failure.mediaChanged }
        return actual.media
    }

    package static func launch(executable: URL? = Bundle.main.executableURL, arguments: [String],
                               timeout: TimeInterval, cancel: OperationCancelHandle, driveID: String? = nil) async throws -> Data {
        guard let executable else { throw Failure.unavailable }
        try Task.checkCancellation()
        let release: (@Sendable () -> Void)?
        if let driveID {
            let gate = DriveIOGate.shared
            guard let lease = gate.tryAcquire(driveID: driveID, kind: .probe) else {
                throw BurnEngineError.driveBusy(gate.activeKind(for: driveID)?.rawValue ?? "正在使用")
            }
            // Even after a hard timeout the kernel may still hold this reader.
            // Only the process exit callback may release the physical drive.
            release = { gate.release(driveID: driveID, token: lease) }
        } else {
            release = nil
        }
        let response = try await withTaskCancellationHandler {
            try await SubprocessTracker.shared.runAsync(executablePath: executable.path, arguments: arguments,
                timeoutSeconds: timeout, maxOutputBytes: 8 * 1024 * 1024, cancelHandle: cancel, onExit: release)
        } onCancel: { cancel.cancel() }
        if response.cancelled || Task.isCancelled { throw CancellationError() }
        if response.timedOut { throw Failure.timeout }
        guard response.terminationStatus == 0 else { throw Failure.unavailable }
        guard !response.stdout.isEmpty else { throw Failure.invalidResult }
        return response.stdout
    }
}
