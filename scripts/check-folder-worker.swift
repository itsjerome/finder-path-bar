import Darwin
import Foundation

@main
struct FolderWorkerChecks {
    static func main() throws {
        if CommandLine.arguments.dropFirst().elementsEqual(["--validate-folder"]) {
            // Test harness only. A sleeping validation process simulates a hung
            // mount; production helpers have no sleep switch.
            if ProcessInfo.processInfo.environment["FINDER_TEST_SLEEP_IN_HELPER"] == "1" {
                sleep(15)
            }
            exit(FolderCheck.runHelper())
        }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("FolderCheck-" + UUID().uuidString)
        func check(_ expected: InputIssue, _ input: String) throws {
            do { _ = try FolderCheck.validate(input, relativeTo: base.path) }
            catch let issue as InputIssue where issue == expected { return }
            throw NSError(domain: "FolderCheckTest", code: 1)
        }

        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: base) }
        let literal = base.appendingPathComponent(" 中文 🎵 % # ' ")
        try FileManager.default.createDirectory(at: literal, withIntermediateDirectories: false)
        let validated = try FolderCheck.validate(literal.path, relativeTo: base.path)
        precondition(validated == PathDestination(path: literal.path, isDirectory: true))
        try check(.missing, base.appendingPathComponent("missing").path)
        let file = base.appendingPathComponent("Source.swift")
        try Data().write(to: file)
        let target = try FolderCheck.validate(" 'Source.swift':42:9 ", relativeTo: base.path)
        precondition(target == PathDestination(path: file.path, isDirectory: false))
        try check(.inaccessible, "/" + String(repeating: "a", count: Int(PATH_MAX)))

        setenv("FINDER_TEST_SLEEP_IN_HELPER", "1", 1)
        let start = ProcessInfo.processInfo.systemUptime
        try check(.timeout, base.path)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        unsetenv("FINDER_TEST_SLEEP_IN_HELPER")
        precondition(elapsed >= 1.8 && elapsed < 4)
        let recovered = try FolderCheck.validate(base.path, relativeTo: base.path)
        precondition(recovered.path == base.path && recovered.isDirectory)
        print("worker=6/6 (literal folder, missing, relative file and source location, length, simulated hang, immediate recovery)")
        print(String(format: "worker_timeout_seconds=%.2f", elapsed))
    }
}
