import Darwin
import Foundation

public enum HardwareLifecycleNotifications {
    static let driveReleased = Notification.Name("io.github.cnmmg.discdeck.driveReleased")
    public static let systemWillSleep = Notification.Name("io.github.cnmmg.discdeck.systemWillSleep")
    public static let systemDidWake = Notification.Name("io.github.cnmmg.discdeck.systemDidWake")
}

/// Thread-safe cooperative cancellation handle supporting multiple stacked/sequential cleanup handlers.
public final class OperationCancelHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var enteredMediaOperation = false
    private var handlers: [UUID: @Sendable () -> Void] = [:]

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    @discardableResult
    public func addCancelHandler(_ handler: @escaping @Sendable () -> Void) -> UUID {
        let token = UUID()
        lock.lock()
        let alreadyCancelled = cancelled
        if !alreadyCancelled {
            handlers[token] = handler
        }
        lock.unlock()
        if alreadyCancelled {
            handler()
        }
        return token
    }

    public func removeCancelHandler(_ token: UUID) {
        lock.lock()
        handlers.removeValue(forKey: token)
        lock.unlock()
    }

    public func setCancelHandler(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        let alreadyCancelled = cancelled
        if !alreadyCancelled {
            handlers.removeAll()
            handlers[UUID()] = handler
        }
        lock.unlock()
        if alreadyCancelled {
            handler()
        }
    }

    /// Atomically cross the point at which a delayed operation could change
    /// the drive. Before this point a cancelled preparation cannot submit.
    package func beginMediaOperation() throws {
        try lock.withLock {
            if cancelled { throw BurnEngineError.cancelled }
            enteredMediaOperation = true
        }
    }

    public var hasBegunMediaOperation: Bool { lock.withLock { enteredMediaOperation } }

    public func cancel() { _ = requestCancellation(onlyWhilePreparing: false) }

    @discardableResult
    public func cancelPreparation() -> Bool { requestCancellation(onlyWhilePreparing: true) }

    private func requestCancellation(onlyWhilePreparing: Bool) -> Bool {
        lock.lock()
        if onlyWhilePreparing && enteredMediaOperation {
            lock.unlock()
            return false
        }
        if cancelled {
            lock.unlock()
            return true
        }
        cancelled = true
        let toInvoke = Array(handlers.values)
        handlers.removeAll()
        lock.unlock()
        for handler in toInvoke {
            handler()
        }
        return true
    }
}

public struct SubprocessResult: Sendable, Equatable {
    public let terminationStatus: Int32
    public let stdout: Data
    public let stderr: Data
    public let timedOut: Bool
    public let cancelled: Bool

    public init(
        terminationStatus: Int32,
        stdout: Data = Data(),
        stderr: Data = Data(),
        timedOut: Bool = false,
        cancelled: Bool = false
    ) {
        self.terminationStatus = terminationStatus
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.cancelled = cancelled
    }
}

/// Central subprocess runner & tracker that:
/// 1. Drains stdout/stderr concurrently BEFORE waiting for exit, appending chunks incrementally so output before timeout is preserved.
/// 2. Transfers pipe-read FD ownership exclusively to the drain worker (never cross-thread `close()` on an active `FileHandle`).
/// 3. Enforces hard timeouts with SIGTERM -> SIGKILL escalation and keeps unexited processes tracked until `terminationHandler` fires.
/// 4. Blocks new spawns once app shutdown begins (`enteringShutdown: true`).
public final class SubprocessTracker: @unchecked Sendable {
    public static let shared = SubprocessTracker()

    private let lock = NSLock()
    private var activeProcesses: [UUID: Process] = [:]
    private var isShuttingDown = false

    private init() {}

    public var activeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return activeProcesses.count
    }

    // Avoid a Foundation exception if the child exits while a cancellation
    // request is in flight. A vanished child is a normal outcome here.
    private static func signalChild(_ process: Process, _ signal: Int32) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        if pid > 0, process.isRunning { _ = Darwin.kill(pid, signal) }
    }

    /// Terminates all tracked child processes (used during app shutdown / cleanup).
    public func terminateAll(waitUpTo seconds: TimeInterval = 0.35, enteringShutdown: Bool = false) {
        lock.lock()
        if enteringShutdown {
            isShuttingDown = true
        }
        let running = Array(activeProcesses.values)
        lock.unlock()

        for process in running { Self.signalChild(process, SIGTERM) }
        guard seconds > 0, !running.isEmpty else { return }
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            if running.allSatisfy({ !$0.isRunning }) { return }
            Thread.sleep(forTimeInterval: 0.02)
        }
        for process in running { Self.signalChild(process, SIGKILL) }
    }

    public func runSync(
        executablePath: String,
        arguments: [String],
        timeoutSeconds: TimeInterval? = nil,
        captureStdout: Bool = true,
        captureStderr: Bool = true,
        maxOutputBytes: Int = 4 * 1024 * 1024,
        cancelHandle: OperationCancelHandle? = nil,
        onExit: (@Sendable () -> Void)? = nil
    ) throws -> SubprocessResult {
        if cancelHandle?.isCancelled == true {
            onExit?()
            return SubprocessResult(terminationStatus: -1, cancelled: true)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice

        let stdoutPipe = captureStdout ? Pipe() : nil
        let stderrPipe = captureStderr ? Pipe() : nil
        process.standardOutput = stdoutPipe ?? FileHandle.nullDevice
        process.standardError = stderrPipe ?? FileHandle.nullDevice

        final class RunState: @unchecked Sendable {
            let lock = NSLock()
            var timedOut = false
            var cancelled = false
            var exited = false
            var stdoutData = Data()
            var stderrData = Data()

            func appendStdout(_ chunk: Data, maxBytes: Int) {
                lock.lock()
                if stdoutData.count < maxBytes {
                    let remaining = maxBytes - stdoutData.count
                    stdoutData.append(chunk.count <= remaining ? chunk : chunk.prefix(remaining))
                }
                lock.unlock()
            }

            func appendStderr(_ chunk: Data, maxBytes: Int) {
                lock.lock()
                if stderrData.count < maxBytes {
                    let remaining = maxBytes - stderrData.count
                    stderrData.append(chunk.count <= remaining ? chunk : chunk.prefix(remaining))
                }
                lock.unlock()
            }
        }

        let state = RunState()
        let processID = UUID()
        let exitSemaphore = DispatchSemaphore(value: 0)
        let drainGroup = DispatchGroup()

        let escalateKill: @Sendable () -> Void = {
            guard !state.lock.withLock({ state.exited }) else { return }
            Self.signalChild(process, SIGTERM)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
                if !state.lock.withLock({ state.exited }) {
                    Self.signalChild(process, SIGKILL)
                }
            }
        }

        process.terminationHandler = { [weak self] _ in
            state.lock.lock()
            state.exited = true
            state.lock.unlock()
            if let self {
                self.lock.lock()
                self.activeProcesses.removeValue(forKey: processID)
                self.lock.unlock()
            }
            onExit?()
            exitSemaphore.signal()
        }

        lock.lock()
        if isShuttingDown {
            lock.unlock()
            onExit?()
            try? stdoutPipe?.fileHandleForReading.close()
            try? stdoutPipe?.fileHandleForWriting.close()
            try? stderrPipe?.fileHandleForReading.close()
            try? stderrPipe?.fileHandleForWriting.close()
            return SubprocessResult(terminationStatus: -1, cancelled: true)
        }
        activeProcesses[processID] = process
        lock.unlock()

        var timeoutTimer: DispatchSourceTimer?
        var cancelToken: UUID?
        var launched = false

        defer {
            timeoutTimer?.cancel()
            if let cancelToken {
                cancelHandle?.removeCancelHandler(cancelToken)
            }
            if !launched {
                lock.lock()
                activeProcesses.removeValue(forKey: processID)
                lock.unlock()
                onExit?()
                try? stdoutPipe?.fileHandleForReading.close()
                try? stdoutPipe?.fileHandleForWriting.close()
                try? stderrPipe?.fileHandleForReading.close()
                try? stderrPipe?.fileHandleForWriting.close()
            }
        }

        cancelToken = cancelHandle?.addCancelHandler {
            state.lock.lock()
            state.cancelled = true
            state.lock.unlock()
            escalateKill()
        }

        if let timeoutSeconds, timeoutSeconds > 0 {
            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                state.lock.lock()
                let alreadyExited = state.exited
                if !alreadyExited {
                    state.timedOut = true
                }
                state.lock.unlock()
                if !alreadyExited {
                    escalateKill()
                }
            }
            timeoutTimer = timer
            timer.resume()
        }

        try process.run()
        launched = true

        // Close parent-side write descriptors so readers see EOF as soon as child exits.
        try? stdoutPipe?.fileHandleForWriting.close()
        try? stderrPipe?.fileHandleForWriting.close()

        // Transfer exclusive ownership of read handles to the drain workers (each closes in its own defer).
        if let stdoutHandle = stdoutPipe?.fileHandleForReading {
            drainGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                defer {
                    try? stdoutHandle.close()
                    drainGroup.leave()
                }
                Self.drainIncremental(handle: stdoutHandle) { chunk in
                    state.appendStdout(chunk, maxBytes: maxOutputBytes)
                }
            }
        }

        if let stderrHandle = stderrPipe?.fileHandleForReading {
            drainGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                defer {
                    try? stderrHandle.close()
                    drainGroup.leave()
                }
                Self.drainIncremental(handle: stderrHandle) { chunk in
                    state.appendStderr(chunk, maxBytes: maxOutputBytes)
                }
            }
        }

        // Re-check cancellation or shutdown immediately after launch to close the pre-run race window.
        lock.lock()
        let shuttingDownNow = isShuttingDown
        lock.unlock()
        let timeoutDuringLaunch = state.lock.withLock { state.timedOut }
        if cancelHandle?.isCancelled == true || shuttingDownNow {
            state.lock.lock()
            state.cancelled = true
            state.lock.unlock()
            escalateKill()
        } else if timeoutDuringLaunch {
            escalateKill()
        }

        if let timeoutSeconds, timeoutSeconds > 0 {
            let hardWait = timeoutSeconds + 4.0
            if exitSemaphore.wait(timeout: .now() + hardWait) == .timedOut {
                state.lock.lock()
                if !state.exited { state.timedOut = true }
                state.lock.unlock()
                Self.signalChild(process, SIGKILL)
            }
        } else {
            exitSemaphore.wait()
        }

        // Give drain workers a bounded window to finish EOF; they own closing their own handles safely.
        _ = drainGroup.wait(timeout: .now() + 2.0)

        state.lock.lock()
        let wasTimedOut = state.timedOut
        let wasCancelled = state.cancelled || (cancelHandle?.isCancelled == true)
        let exited = state.exited
        let stdout = state.stdoutData
        let stderr = state.stderrData
        state.lock.unlock()

        let status: Int32 = exited ? process.terminationStatus : -1
        return SubprocessResult(
            terminationStatus: status,
            stdout: stdout,
            stderr: stderr,
            timedOut: wasTimedOut,
            cancelled: wasCancelled
        )
    }

    public func runAsync(
        executablePath: String,
        arguments: [String],
        timeoutSeconds: TimeInterval? = nil,
        captureStdout: Bool = true,
        captureStderr: Bool = true,
        maxOutputBytes: Int = 4 * 1024 * 1024,
        cancelHandle: OperationCancelHandle? = nil,
        onExit: (@Sendable () -> Void)? = nil
    ) async throws -> SubprocessResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try self.runSync(
                        executablePath: executablePath,
                        arguments: arguments,
                        timeoutSeconds: timeoutSeconds,
                        captureStdout: captureStdout,
                        captureStderr: captureStderr,
                        maxOutputBytes: maxOutputBytes,
                        cancelHandle: cancelHandle,
                        onExit: onExit
                    )
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func drainIncremental(handle: FileHandle, onChunk: (Data) -> Void) {
        let chunkSize = 65_536
        while true {
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: chunkSize)
            } catch {
                break
            }
            guard let data = chunk, !data.isEmpty else { break }
            onChunk(data)
        }
    }
}

/// Coordinates per-drive mutual exclusion between background probes, eject/tray actions,
/// burns, erases, backups, and raw session extraction so no two operations contend on the same drive.
public final class DriveIOGate: @unchecked Sendable {
    public static let shared = DriveIOGate()

    public enum AccessKind: String, Sendable, Equatable {
        case probe = "正在检测光盘"
        case eject = "正在弹出光盘"
        case burn = "正在刻录光盘"
        case stalledBurn = "仍在收尾刻录，设备尚未释放"
        case erase = "正在擦除光盘"
        case addFiles = "正在添加光盘文件"
        case deleteFiles = "正在删除光盘文件"
        case extract = "正在读取光盘文件"
        case backup = "正在备份光盘"

        public var localizedLabel: String {
            switch self {
            case .probe: return L10n.tr("gate.probe")
            case .eject: return L10n.tr("gate.eject")
            case .burn: return L10n.tr("gate.burn")
            case .stalledBurn: return L10n.tr("gate.stalled_burn")
            case .erase: return L10n.tr("gate.erase")
            case .addFiles: return L10n.tr("gate.add_files")
            case .deleteFiles: return L10n.tr("gate.delete_files")
            case .extract: return L10n.tr("gate.extract")
            case .backup: return L10n.tr("gate.backup")
            }
        }
    }

    private struct Lease {
        let token: UUID
        var kind: AccessKind
        let startedAt: TimeInterval
        var notifyAfterRelease = false
        var pendingMediaChange = false
    }

    private let condition = NSCondition()
    private var leases: [String: Lease] = [:]

    private init() {}

    public var hasPendingFirmware: Bool {
        condition.lock()
        defer { condition.unlock() }
        return leases.values.contains { $0.kind == .stalledBurn || $0.pendingMediaChange }
    }

    /// Immediately attempts to acquire exclusive access without blocking (used by background scanner probes).
    public func tryAcquire(driveID: String, kind: AccessKind) -> UUID? {
        condition.lock()
        defer { condition.unlock() }
        guard leases[driveID] == nil else { return nil }
        let token = UUID()
        leases[driveID] = Lease(token: token, kind: kind, startedAt: ProcessInfo.processInfo.systemUptime)
        return token
    }

    /// Acquires exclusive access for user-initiated operations, waiting briefly if only a quick probe holds the drive.
    public func acquire(driveID: String, kind: AccessKind, waitForProbeSeconds: TimeInterval = 2.5) throws -> UUID {
        condition.lock()
        defer { condition.unlock() }

        let deadline = Date().addingTimeInterval(waitForProbeSeconds)
        while let current = leases[driveID] {
            if current.kind != .probe || Date() >= deadline {
                throw BurnEngineError.driveBusy(current.kind.localizedLabel)
            }
            _ = condition.wait(until: deadline)
        }
        let token = UUID()
        leases[driveID] = Lease(token: token, kind: kind, startedAt: ProcessInfo.processInfo.systemUptime)
        return token
    }

    /// Marks an active burn lease as stalled when abort times out on still-valid firmware,
    /// keeping the drive locked from concurrent probes/ejects until `DRBurn` actually finishes or disconnects.
    public func markStalled(driveID: String, token: UUID) {
        condition.lock()
        if var lease = leases[driveID], lease.token == token {
            lease.kind = .stalledBurn
            leases[driveID] = lease
        }
        condition.unlock()
    }

    /// A cancelled kernel read can outlive its UI. Ask for exactly one refresh
    /// when the owning operation really returns. No repeated polling or forced unlock.
    @discardableResult
    public func notifyWhenReleased(driveID: String, pendingMediaChange: Bool = false) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard leases[driveID] != nil else { return false }
        leases[driveID]?.notifyAfterRelease = true
        if pendingMediaChange { leases[driveID]?.pendingMediaChange = true }
        return true
    }

    public func waitingForRelease(driveID: String) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        return leases[driveID]?.notifyAfterRelease == true
    }

    public func release(driveID: String, token: UUID) {
        condition.lock()
        var notify = false
        if let lease = leases[driveID], lease.token == token {
            notify = lease.notifyAfterRelease
            leases.removeValue(forKey: driveID)
            condition.broadcast()
        }
        condition.unlock()
        if notify {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: HardwareLifecycleNotifications.driveReleased, object: driveID)
            }
        }
    }

    public func activeKind(for driveID: String) -> AccessKind? {
        condition.lock()
        defer { condition.unlock() }
        return leases[driveID]?.kind
    }

    public func isProbeStalled(for driveID: String, thresholdSeconds: TimeInterval = 10.0) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard let lease = leases[driveID], lease.kind == .probe else { return false }
        return ProcessInfo.processInfo.systemUptime - lease.startedAt >= thresholdSeconds
    }

    public func withExclusiveAccess<T>(
        driveID: String,
        kind: AccessKind,
        waitForProbeSeconds: TimeInterval = 2.5,
        body: () throws -> T
    ) throws -> T {
        let token = try acquire(driveID: driveID, kind: kind, waitForProbeSeconds: waitForProbeSeconds)
        defer { release(driveID: driveID, token: token) }
        return try body()
    }

    public func withExclusiveAccess<T>(
        driveID: String,
        kind: AccessKind,
        waitForProbeSeconds: TimeInterval = 2.5,
        body: () async throws -> T
    ) async throws -> T {
        let token = try acquire(driveID: driveID, kind: kind, waitForProbeSeconds: waitForProbeSeconds)
        defer { release(driveID: driveID, token: token) }
        return try await body()
    }
}
