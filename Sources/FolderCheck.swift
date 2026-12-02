import Foundation
import Darwin

/// Filesystem calls can stall on a disconnected mount. Keep them out of the UI
/// process so one stalled check cannot prevent the next local lookup.
enum FolderCheck {
    private static let byteLimit = Int(PATH_MAX) - 1

    static func validate(_ input: String) throws -> String {
        guard input.utf8.prefix(byteLimit + 1).count <= byteLimit else { throw InputIssue.inaccessible }
        let path = try FolderInput.expand(input)
        guard path.utf8.count <= byteLimit else { throw InputIssue.inaccessible }
        let data = Data(path.utf8)
        guard let executable = Bundle.main.executableURL else { throw InputIssue.inaccessible }

        let child = Process()
        let pipe = Pipe()
        let done = DispatchSemaphore(value: 0)
        child.executableURL = executable
        child.arguments = ["--validate-folder"]
        child.standardInput = pipe
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        child.terminationHandler = { _ in done.signal() }
        let deadline = DispatchTime.now() + .seconds(2)
        do { try child.run() } catch { throw InputIssue.inaccessible }

        // F_SETNOSIGPIPE prevents a crashed helper from delivering SIGPIPE
        // to the menu-bar app. Never block on a helper that is no longer reading.
        let writer = pipe.fileHandleForWriting
        let fd = writer.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0,
              fcntl(fd, F_SETNOSIGPIPE, 1) == 0 else {
            try? writer.close()
            stop(child)
            throw InputIssue.inaccessible
        }
        do {
            try writer.write(contentsOf: data)
            try writer.close()
        } catch {
            try? writer.close()
            stop(child)
            throw InputIssue.inaccessible
        }
        guard done.wait(timeout: deadline) == .success else {
            stop(child)
            throw InputIssue.timeout
        }
        guard child.terminationReason == .exit else { throw InputIssue.inaccessible }
        if child.terminationStatus == 0 { return path }
        throw InputIssue(rawValue: child.terminationStatus) ?? InputIssue.inaccessible
    }

    private static func stop(_ child: Process) {
        if child.isRunning { kill(child.processIdentifier, SIGKILL) }
    }

    /// Called exclusively by --validate-folder before NSApplication starts.
    static func runHelper() -> Int32 {
        do {
            var bytes = Data()
            while bytes.count <= byteLimit {
                let remaining = byteLimit + 1 - bytes.count
                guard let chunk = try FileHandle.standardInput.read(upToCount: remaining),
                      !chunk.isEmpty else { break }
                bytes.append(chunk)
            }
            guard bytes.count <= byteLimit, let input = String(data: bytes, encoding: .utf8) else {
                throw InputIssue.inaccessible
            }
            _ = try FolderInput.validate(input)
            return 0
        } catch let issue as InputIssue {
            return issue.rawValue
        } catch {
            return InputIssue.inaccessible.rawValue
        }
    }
}
