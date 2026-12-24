import Foundation

private final class XorrisoVersionCache: @unchecked Sendable {
    static let shared = XorrisoVersionCache()

    private struct Key: Equatable {
        let path: String
        let mtime: Date?
        let size: UInt64?
    }

    private struct Entry {
        let key: Key
        let version: String?
        let retryAfter: TimeInterval
    }
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func version(for path: String, loader: () -> String?) -> String? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let key = Key(
            path: path,
            mtime: attrs?[.modificationDate] as? Date,
            size: (attrs?[.size] as? NSNumber)?.uint64Value
        )
        lock.lock()
        if let cached = entries[path], cached.key == key,
           cached.version != nil || ProcessInfo.processInfo.systemUptime < cached.retryAfter {
            lock.unlock()
            return cached.version
        }
        lock.unlock()

        let loaded = loader()
        lock.lock()
        entries[path] = Entry(key: key, version: loaded, retryAfter: ProcessInfo.processInfo.systemUptime + 10)
        lock.unlock()
        return loaded
    }
}

public enum ToolchainDetector {
    public static func detect(includeVersion: Bool = true) -> ToolchainStatus {
        let hdiutil = existingExecutable(["/usr/bin/hdiutil"])
        let drutil = existingExecutable(["/usr/bin/drutil"])
        let newfsUDF = existingExecutable(["/sbin/newfs_udf"])

        var xorrisoCandidates: [String] = []
        let bundleHelper = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/xorriso").path
        xorrisoCandidates.append(bundleHelper)
        if let executableURL = Bundle.main.executableURL {
            let siblingHelper = executableURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Helpers/xorriso").path
            if !xorrisoCandidates.contains(siblingHelper) {
                xorrisoCandidates.append(siblingHelper)
            }
        }
        xorrisoCandidates.append(contentsOf: [
            "/opt/homebrew/bin/xorriso",
            "/usr/local/bin/xorriso",
            "/usr/bin/xorriso"
        ])

        // An executable bit is insufficient when a helper was built for a
        // newer macOS version, or cannot launch after a failed update.
        let (xorriso, version) = chooseXorriso(
            xorrisoCandidates.filter { FileManager.default.isExecutableFile(atPath: $0) },
            includeVersion: includeVersion
        ) { path in
            XorrisoVersionCache.shared.version(for: path) {
                readXorrisoVersion(path: path)
            }
        }

        return ToolchainStatus(
            hdiutilPath: hdiutil,
            drutilPath: drutil,
            newfsUDFPath: newfsUDF,
            xorrisoPath: xorriso,
            xorrisoVersion: version
        )
    }

    private static func existingExecutable(_ candidates: [String]) -> String? {
        let fm = FileManager.default
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    package static func chooseXorriso(_ candidates: [String], includeVersion: Bool,
                                       check: (String) -> String?) -> (String?, String?) {
        // The read-only worker uses metadata only and never starts an ISO tool.
        guard includeVersion else { return (candidates.first, nil) }
        for path in candidates {
            if let version = check(path) { return (path, version) }
        }
        return (nil, nil)
    }

    private static func readXorrisoVersion(path: String) -> String? {
        guard let result = try? SubprocessTracker.shared.runSync(
            executablePath: path,
            arguments: ["-no_rc", "-version"],
            timeoutSeconds: 3.0,
            captureStdout: true,
            captureStderr: true,
            maxOutputBytes: 64 * 1024
        ) else {
            return nil
        }
        return validatedXorrisoVersion(result)
    }

    package static func validatedXorrisoVersion(_ result: SubprocessResult) -> String? {
        guard result.terminationStatus == 0, !result.timedOut, !result.cancelled else { return nil }
        for data in [result.stdout, result.stderr] {
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                let fields = line.split(separator: ":", maxSplits: 1)
                guard fields.count == 2,
                      fields[0].trimmingCharacters(in: .whitespaces).lowercased() == "xorriso version",
                      fields[1].trimmingCharacters(in: .whitespacesAndNewlines).first?.isNumber == true else { continue }
                return line.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }
}
