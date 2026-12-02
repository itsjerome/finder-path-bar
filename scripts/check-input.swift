import Foundation

@main
struct InputChecks {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderPathBar-Input-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let literal = root.appendingPathComponent("  中文 😀 ' # % $HOME `pwd`  ")
        try FileManager.default.createDirectory(at: literal, withIntermediateDirectories: false)
        let file = root.appendingPathComponent("file.txt")
        try Data("sample".utf8).write(to: file)
        let denied = root.appendingPathComponent("no access")
        try FileManager.default.createDirectory(at: denied, withIntermediateDirectories: false)
        let deniedModeChanged = chmod(denied.path, 0) == 0
        defer { if deniedModeChanged { _ = chmod(denied.path, 0o700) } }

        var checked = 0
        var failures = 0
        func test(_ name: String, _ block: () throws -> Bool) {
            checked += 1
            do {
                if try block() { print("OK   " + name); return }
            } catch { }
            failures += 1
            print("FAIL " + name)
        }

        test("absolute folder") { try FolderInput.validate(root.path) == root.path }
        test("Chinese, emoji, quotes, whitespace, dollar, percent, hash, and shell syntax used literally") {
            try FolderInput.validate(literal.path) == literal.path
        }
        test("tilde") { try FolderInput.validate("~") == NSHomeDirectory() }
        test("tilde slash") { try FolderInput.validate("~/") == NSHomeDirectory() + "/" }
        var invalid: [(String, String, InputIssue)] = [
            ("missing folder", root.appendingPathComponent("missing").path, .missing),
            ("regular file", file.path, .notDirectory),
            ("relative", "some/folder", .relative),
            ("leading spaces", "  " + literal.path, .relative),
            ("named user's home", "~someone", .relative),
            ("environment variable", "$HOME", .relative),
            ("file URL", root.absoluteString, .unsupported),
            ("SMB URL", "smb://example.invalid/share", .unsupported),
            ("HTTPS URL", "https://example.invalid", .unsupported),
            ("quoted path", "\"" + root.path + "\"", .relative),
            ("shell command", "cd " + root.path, .relative),
            ("LF", root.path + "\nnext", .multiline),
            ("CR", root.path + "\rnext", .multiline),
            ("NUL", root.path + "\0suffix", .multiline)
        ]
        if deniedModeChanged && getuid() != 0 {
            invalid.append(("unreadable folder", denied.path, .inaccessible))
        } else {
            print("SKIP unreadable folder: this process can bypass fixture permissions")
        }
        for (label, input, expected) in invalid {
            test(label) {
                do { _ = try FolderInput.validate(input); return false }
                catch let issue as InputIssue { return issue == expected }
            }
        }
        print("Input validation: \(checked - failures)/\(checked) passed")
        if failures != 0 { exit(1) }
    }
}
