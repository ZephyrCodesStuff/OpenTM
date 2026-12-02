import Foundation

public enum ServerLaunchError: Error, LocalizedError, Sendable {
    case binaryNotFound([String])
    case launchFailed(String)
    case exitedEarly(Int32, String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound(let searched):
            return "Could not locate opentm_server. Build the C++ project first or set the server binary path in Settings. Searched: \(searched.joined(separator: ", "))"
        case .launchFailed(let msg):
            return "Failed to launch opentm_server: \(msg)"
        case .exitedEarly(let code, let output):
            let suffix = output.isEmpty ? "" : " (\(output))"
            return "opentm_server exited immediately with status \(code)\(suffix)"
        }
    }
}

/// Manages a child `opentm_server` process when running in auto-launch mode.
public actor ServerManager {
    private var process: Process?
    private var outputPipe: Pipe?
    private var lastLaunchedPath: String?

    public init() {}

    public var isRunning: Bool {
        process?.isRunning ?? false
    }

    public var launchedBinaryPath: String? {
        lastLaunchedPath
    }

    /// Searches common locations for the `opentm_server` executable.
    public static func locateServerBinary(customPath: String? = nil) -> (found: String?, searched: [String]) {
        let fm = FileManager.default
        var candidates: [String] = []

        if let customPath, !customPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            candidates.append((customPath as NSString).expandingTildeInPath)
        }
        if let env = ProcessInfo.processInfo.environment["OPENTM_SERVER"], !env.isEmpty {
            candidates.append((env as NSString).expandingTildeInPath)
        }
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(execDir.appendingPathComponent("opentm_server").path)
        }

        // Common CMake build directories relative to CWD or parent repo root.
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        let roots = [cwd, cwd.deletingLastPathComponent()]
        for root in roots {
            candidates.append(root.appendingPathComponent("build/bin/opentm_server").path)
            candidates.append(root.appendingPathComponent("build/Debug/bin/opentm_server").path)
            candidates.append(root.appendingPathComponent("build/Release/bin/opentm_server").path)
            candidates.append(root.appendingPathComponent("out/build/bin/opentm_server").path)
        }

        candidates.append("/usr/local/bin/opentm_server")
        candidates.append("/opt/homebrew/bin/opentm_server")

        var seen = Set<String>()
        let unique = candidates.filter { seen.insert($0).inserted }
        for path in unique {
            if fm.isExecutableFile(atPath: path) {
                return (path, unique)
            }
        }
        return (nil, unique)
    }

    /// Starts `opentm_server --port <port> --allow-mutating --exit-with-owner --quiet`.
    public func start(port: UInt16, customBinaryPath: String? = nil, allowMutating: Bool = true) throws -> String {
        stop()

        let (found, searched) = Self.locateServerBinary(customPath: customBinaryPath)
        guard let binaryPath = found else {
            throw ServerLaunchError.binaryNotFound(searched)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)

        var args = ["--port", String(port), "--exit-with-owner", "--quiet"]
        if allowMutating {
            args.append("--allow-mutating")
        }
        proc.arguments = args

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        do {
            try proc.run()
        } catch {
            throw ServerLaunchError.launchFailed(error.localizedDescription)
        }

        self.process = proc
        self.outputPipe = pipe
        self.lastLaunchedPath = binaryPath
        return binaryPath
    }

    /// Returns an error if the child process already terminated.
    public func checkAlive() throws {
        guard let proc = process else { return }
        if !proc.isRunning {
            let data = outputPipe?.fileHandleForReading.availableData ?? Data()
            let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let code = proc.terminationStatus
            self.process = nil
            self.outputPipe = nil
            throw ServerLaunchError.exitedEarly(code, output)
        }
    }

    public func stop() {
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        outputPipe = nil
    }
}
