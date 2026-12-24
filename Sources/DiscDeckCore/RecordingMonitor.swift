import DiscRecording
import Foundation

/// Keep the run-loop observers on the main thread. A single serial queue runs
/// preflight, submits to DiscRecording, then (if needed) aborts in that order.
/// A delayed preflight must never start writing after the UI reported a failure.
package final class RecordingLaunch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.cnmmg.discdeck.recording", qos: .userInitiated)
    private let lock = NSLock()
    private enum State { case checking, submitted, stopped }
    private var state = State.checking
    private var stoppedError = BurnEngineError.cancelled

    package init() {}
    package var submitted: Bool { lock.withLock { state == .submitted } }

    package func preventSubmission(_ error: BurnEngineError = .cancelled) {
        lock.withLock {
            guard state == .checking else { return }
            stoppedError = error
            state = .stopped
        }
    }

    package func stop() { lock.withLock { state = .stopped } }

    package func start(cancelHandle: OperationCancelHandle?,
                       prepare: @escaping @Sendable () throws -> Void,
                       submit: @escaping @Sendable () -> Void,
                       rejected: @escaping @MainActor @Sendable (Error) -> Void) {
        queue.async {
            do {
                try self.lock.withLock {
                    guard self.state == .checking else { throw self.stoppedError }
                }
                if cancelHandle?.isCancelled == true { throw BurnEngineError.cancelled }
                try prepare()
                try self.lock.withLock {
                    guard self.state == .checking else { throw self.stoppedError }
                    try cancelHandle?.beginMediaOperation()
                    self.state = .submitted
                }
                submit()
            } catch {
                self.preventSubmission()
                DispatchQueue.main.async { rejected(error) }
            }
        }
    }

    package func abort(_ action: @escaping @Sendable () -> Void) {
        preventSubmission()
        queue.async { if self.submitted { action() } }
    }
}

/// Status notifications and polls share this decision. A quiet or temporarily
/// empty status never proves that a write has ended or that its lease is free.
package struct RecordingLiveness {
    package enum Decision: Equatable {
        case waiting, progress, warn, uncertain, done, failed, disconnected
    }

    private let slowLimit: TimeInterval
    private var lastChange: TimeInterval
    private var missingSince: TimeInterval?
    private var state = ""
    private var maximumProgress: Double?
    private var warned = false
    private var uncertain = false
    private var finished = false

    package init(now: TimeInterval, fullErase: Bool = false) {
        lastChange = now
        slowLimit = fullErase ? 1_800 : 600
    }

    package mutating func observe(state next: String, fraction: Double?, valid: Bool,
                                  now: TimeInterval) -> Decision {
        guard !finished else { return .waiting }
        if !valid || next == DRStatusStateDone || next == DRStatusStateFailed {
            finished = true
            if !valid { return .disconnected }
            return next == DRStatusStateDone ? .done : .failed
        }
        guard !uncertain else { return .waiting }
        if next.isEmpty || next == DRStatusStateNone {
            if missingSince == nil { missingSince = now }
        } else {
            missingSince = nil
            let value = BurnEngine.sanitizeProgressFraction(fraction)
            if state != next || (value ?? -1) > (maximumProgress ?? -1) {
                state = next
                maximumProgress = value
                lastChange = now
                warned = false
                return .progress
            }
        }
        return tick(now: now)
    }

    package mutating func tick(now: TimeInterval) -> Decision {
        guard !finished, !uncertain else { return .waiting }
        let silence = now - lastChange
        let missing = missingSince.map { now - $0 } ?? 0
        if silence >= slowLimit || missing >= 60 {
            uncertain = true
            return .uncertain
        }
        if !warned && (silence >= 90 || missing >= 20) {
            warned = true
            return .warn
        }
        return .waiting
    }
}

/// Owned by the DiscRecording run loop on the main thread. Status queries run
/// on a utility thread, with at most one outstanding query per operation.
package final class RecordingMonitor: @unchecked Sendable {
    package struct Sample: @unchecked Sendable {
        let status: [String: Any]
        let valid: Bool

        package init(status: [String: Any], valid: Bool) {
            self.status = status
            self.valid = valid
        }
    }

    private let query: @Sendable () -> Sample
    private let deliver: (RecordingLiveness.Decision, [String: Any]) -> Void
    private var timer: DispatchSourceTimer?
    private var pending = false
    private var revision: UInt64 = 0
    private var lastNotification: TimeInterval = 0
    private var policy: RecordingLiveness
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    package init(fullErase: Bool = false, query: @escaping @Sendable () -> Sample,
         deliver: @escaping (RecordingLiveness.Decision, [String: Any]) -> Void) {
        policy = RecordingLiveness(now: Self.now, fullErase: fullErase)
        self.query = query
        self.deliver = deliver
    }

    package func start() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        self.timer = timer
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.resume()
    }

    package func stop() {
        timer?.cancel()
        timer = nil
    }

    package func receive(_ status: [String: Any], valid: Bool) {
        guard timer != nil else { return }
        observe(Sample(status: status, valid: valid))
    }

    package func poll(force: Bool = false) {
        guard timer != nil else { return }
        let now = Self.now
        if pending || (!force && now - lastNotification < 4) {
            let decision = policy.tick(now: now)
            if decision != .waiting { deliver(decision, [:]) }
            return
        }
        pending = true
        let stamp = revision
        DispatchQueue.global(qos: .utility).async { [weak self, query] in
            let sample = query()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.timer != nil else { return }
                self.pending = false
                // A callback delivered since the poll began is newer than its sample.
                let state = sample.status[DRStatusStateKey] as? String
                guard self.revision == stamp || !sample.valid ||
                      state == DRStatusStateDone || state == DRStatusStateFailed else { return }
                self.observe(sample)
            }
        }
    }

    private func observe(_ sample: Sample) {
        let state = sample.status[DRStatusStateKey] as? String ?? ""
        let fraction = (sample.status[DRStatusPercentCompleteKey] as? NSNumber)?.doubleValue
        let decision = policy.observe(state: state, fraction: fraction, valid: sample.valid, now: Self.now)
        if decision == .progress {
            revision &+= 1
            lastNotification = Self.now
        }
        if decision != .waiting { deliver(decision, sample.status) }
    }
}
