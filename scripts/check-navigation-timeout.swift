import AppKit
import Darwin

// Isolated regression. This test executable is both parent and child. Its
// simulated Finder sender never reads, opens, or changes a real Finder window.
@main struct NavigationTimeoutTest {
    static func main() throws {
        let modeKey = "FinderPathBarNavigationTest"
        if Array(CommandLine.arguments.dropFirst()) == ["--navigate-finder"] {
            if let flag = ProcessInfo.processInfo.environment[modeKey] {
                guard !flag.isEmpty else { exit(1) }
                if flag != "recover" {
                    try String(getpid()).write(toFile: flag, atomically: true, encoding: .utf8)
                    sleep(20)
                    exit(1)
                }
                exit(0)
            }
            exit(FinderBridge.runNavigationHelper())
        }
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: marker); unsetenv(modeKey) }
        setenv(modeKey, marker.path, 1)
        let fixture = FinderReading(pid: 1, windowID: 1, bounds: .zero, path: "/a", view: .list)
        let start = ProcessInfo.processInfo.systemUptime
        do {
            try FinderBridge.navigate(from: fixture, to: "/b")
            fatalError("A hung sender must never report navigation success")
        } catch FinderBridgeError.navigationTimeout { }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        guard elapsed < 4, let pid = Int32(try String(contentsOf: marker, encoding: .utf8)) else { exit(2) }
        for _ in 0..<30 {
            if kill(pid, 0) == -1 && errno == ESRCH { break }
            usleep(10_000)
        }
        guard kill(pid, 0) == -1, errno == ESRCH else { fatalError("Timed-out child survived") }
        setenv(modeKey, "recover", 1)
        try FinderBridge.navigate(from: fixture, to: "/b")
        unsetenv(modeKey)

        // Real helper, same executable and deliberately expired payload. It must
        // reject the request before any Finder or filesystem access.
        struct Request: Codable { let expected: FinderReading; let destination: String; let revealFile: Bool; let deadline: Double }
        let bytes = try PropertyListEncoder().encode(Request(expected: fixture, destination: "/b", revealFile: true, deadline: start - 1))
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--navigate-finder"]
        let input = Pipe()
        child.standardInput = input
        let done = DispatchSemaphore(value: 0)
        child.terminationHandler = { _ in done.signal() }
        try child.run()
        try input.fileHandleForWriting.write(contentsOf: bytes)
        try input.fileHandleForWriting.close()
        guard done.wait(timeout: .now() + 3) == .success, child.terminationStatus == 44 else {
            fatalError("Expired request reached the sender or lost the parent identity")
        }
        print("PASS hung send bounded at \(String(format: "%.2f", elapsed))s; child reaped; next request completed; expired request refused")
    }
}
