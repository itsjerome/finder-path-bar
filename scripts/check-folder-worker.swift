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
        func check(_ expected: InputIssue, _ input: String) throws {
            do { _ = try FolderCheck.validate(input) }
            catch let issue as InputIssue where issue == expected { return }
            throw NSError(domain: "FolderCheckTest", code: 1)
        }

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("FolderCheck-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: base) }
        let literal = base.appendingPathComponent(" 中文 🎵 % # ' ")
        try FileManager.default.createDirectory(at: literal, withIntermediateDirectories: false)
        let validated = try FolderCheck.validate(literal.path)
        precondition(validated == literal.path)
        try check(.missing, base.appendingPathComponent("missing").path)
        try check(.relative, "folder")
        try check(.inaccessible, "/" + String(repeating: "a", count: Int(PATH_MAX)))

        setenv("FINDER_TEST_SLEEP_IN_HELPER", "1", 1)
        let start = ProcessInfo.processInfo.systemUptime
        try check(.timeout, base.path)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        unsetenv("FINDER_TEST_SLEEP_IN_HELPER")
        precondition(elapsed >= 1.8 && elapsed < 4)
        let recovered = try FolderCheck.validate(base.path)
        precondition(recovered == base.path)
        print("worker=6/6 (literal path, missing, relative, length, simulated hang, immediate recovery)")
        print(String(format: "worker_timeout_seconds=%.2f", elapsed))
    }
}
