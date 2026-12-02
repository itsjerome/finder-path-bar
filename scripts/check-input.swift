import Foundation

@main
struct InputChecks {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderPathBar-Input-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let literal = root.appendingPathComponent("  中文 😀 ' # % $HOME `pwd`  ")
        try FileManager.default.createDirectory(at: literal, withIntermediateDirectories: false)
        let files = ["Source.swift", "Source.swift:42", " leading ", "'quoted'", "$HOME", "file with spaces.swift"]
        for name in files { try Data().write(to: root.appendingPathComponent(name)) }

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

        func resolves(_ name: String, _ input: String, _ path: String, directory: Bool) {
            test(name) {
                try FolderInput.validate(input, relativeTo: root.path) == PathDestination(path: path, isDirectory: directory)
            }
        }
        func rejects(_ name: String, _ input: String, _ expected: InputIssue) {
            test(name) {
                do { _ = try FolderInput.validate(input, relativeTo: root.path); return false }
                catch let issue as InputIssue { return issue == expected }
            }
        }
        resolves("absolute folder", root.path, root.path, directory: true)
        resolves("literal punctuation and edge spaces", literal.path, literal.path, directory: true)
        resolves("absolute path with leading margin", "  " + literal.path, literal.path, directory: true)
        resolves("tilde", "~", NSHomeDirectory(), directory: true)
        resolves("tilde slash", "~/", NSHomeDirectory() + "/", directory: true)
        for name in files {
            resolves("literal file " + name, name, root.appendingPathComponent(name).path, directory: false)
        }
        let path = root.appendingPathComponent("Source.swift").path
        resolves("absolute file", path, path, directory: false)
        resolves("quoted absolute file", "  \"" + path + "\"  ", path, directory: false)
        resolves("relative to active folder", "./Source.swift", root.path + "/./Source.swift", directory: false)
        resolves("line suffix outside quotes", "'Source.swift':10", path, directory: false)
        resolves("line and column inside quotes", "\"Source.swift:42:3\"", path, directory: false)
        resolves("line and column outside quotes", "\"Source.swift\":42:3", path, directory: false)
        resolves("editor line ending", path + "\r\n", path, directory: false)
        resolves("single quotes around path with spaces", "'file with spaces.swift:2'", root.path + "/file with spaces.swift", directory: false)
        let denied = root.appendingPathComponent("no access")
        try FileManager.default.createDirectory(at: denied, withIntermediateDirectories: false)
        if chmod(denied.path, 0) == 0 {
            defer { _ = chmod(denied.path, 0o700) }
            if getuid() != 0 { rejects("unreadable folder", denied.path, .inaccessible) }
        }
        rejects("missing file", "missing.txt:6", .missing)
        rejects("shell command as literal", "cd " + root.path, .missing)
        rejects("file URL", root.absoluteString, .unsupported)
        rejects("SMB URL", "smb://example.invalid/share", .unsupported)
        rejects("HTTPS URL", "https://example.invalid", .unsupported)
        rejects("embedded LF", path + "\n" + path, .multiline)
        rejects("embedded CR", path + "\rnext", .multiline)
        rejects("NUL", path + "\0suffix", .multiline)
        rejects("blank path", " \t ", .unsupported)
        print("Input validation: \(checked - failures)/\(checked) passed")
        if failures != 0 { exit(1) }
    }
}
