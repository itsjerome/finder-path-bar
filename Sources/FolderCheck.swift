import Foundation
import Darwin

/// Filesystem calls can stall on a disconnected mount. Keep them out of the UI
/// process so one stalled check cannot prevent the next local lookup.
enum FolderCheck {
    private struct Request: Codable {
        let input: String
        let directory: String
    }
    // Two PATH_MAX strings plus optional editor formatting and plist overhead.
    private static let byteLimit = 4 * Int(PATH_MAX)

    static func validate(_ input: String, relativeTo directory: String) throws -> PathDestination {
        guard directory.utf8.count < Int(PATH_MAX), input.utf8.count < 2 * Int(PATH_MAX),
              let executable = Bundle.main.executableURL else { throw InputIssue.inaccessible }
        let data = try PropertyListEncoder().encode(Request(input: input, directory: directory))
        guard data.count <= byteLimit else { throw InputIssue.inaccessible }
        let child = Process()
        let pipe = Pipe()
        let output = Pipe()
        let done = DispatchSemaphore(value: 0)
        child.executableURL = executable
        child.arguments = ["--validate-folder"]
        child.standardInput = pipe
        child.standardOutput = output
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
        guard child.terminationStatus == 0 else {
            throw InputIssue(rawValue: child.terminationStatus) ?? InputIssue.inaccessible
        }
        let response = try output.fileHandleForReading.readToEnd() ?? Data()
        return try PropertyListDecoder().decode(PathDestination.self, from: response)
    }

    private static func stop(_ child: Process) {
        if child.isRunning { kill(child.processIdentifier, SIGKILL) }
    }

    static func runHelper() -> Int32 {
        do {
            var bytes = Data()
            while bytes.count <= byteLimit {
                let remaining = byteLimit + 1 - bytes.count
                guard let chunk = try FileHandle.standardInput.read(upToCount: remaining),
                      !chunk.isEmpty else { break }
                bytes.append(chunk)
            }
            guard bytes.count <= byteLimit else { throw InputIssue.inaccessible }
            let request = try PropertyListDecoder().decode(Request.self, from: bytes)
            let target = try FolderInput.validate(request.input, relativeTo: request.directory)
            guard target.path.utf8.count < Int(PATH_MAX) else { throw InputIssue.inaccessible }
            let response = try PropertyListEncoder().encode(target)
            try FileHandle.standardOutput.write(contentsOf: response)
            return 0
        } catch let issue as InputIssue {
            return issue.rawValue
        } catch {
            return InputIssue.inaccessible.rawValue
        }
    }
}
