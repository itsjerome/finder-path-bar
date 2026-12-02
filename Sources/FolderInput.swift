import Foundation
import Darwin

enum InputIssue: Int32, Error, LocalizedError {
    // Nonzero statuses are shared with the local path-validation subprocess.
    case unsupported = 11, multiline, missing, inaccessible = 15, timeout
    var errorDescription: String? {
        switch self {
        case .unsupported: return NSLocalizedString("Enter a local file or folder path", comment: "")
        case .multiline: return NSLocalizedString("Enter the path on one line", comment: "")
        case .missing: return NSLocalizedString("File or folder not found", comment: "")
        case .inaccessible: return NSLocalizedString("Unable to access this location", comment: "")
        case .timeout: return NSLocalizedString("Checking the path timed out. Try again.", comment: "")
        }
    }
}

struct PathDestination: Codable, Equatable {
    let path: String
    let isDirectory: Bool
}

enum FolderInput {
    /// An existing literal name always wins, including spaces, quotes and numeric suffixes.
    static func validate(_ text: String, relativeTo directory: String) throws -> PathDestination {
        let line = text.trimmingCharacters(in: .newlines)
        guard !line.contains("\0"), line.rangeOfCharacter(from: .newlines) == nil else { throw InputIssue.multiline }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, directory.hasPrefix("/") else { throw InputIssue.unsupported }

        var candidates = [String]()
        func add(_ value: String) {
            if !value.isEmpty && !candidates.contains(value) { candidates.append(value) }
        }
        add(line)
        // A leading margin is common when pasting from a diagnostic. Preserve
        // any spaces that belong to the final path component before trimming both ends.
        add(String(line.drop(while: { $0.isWhitespace })))
        add(trimmed)
        add(unquoted(trimmed))
        for candidate in candidates {
            if let suffix = candidate.range(of: #"(?::[0-9]+){1,2}$"#, options: .regularExpression) {
                let withoutLocation = String(candidate[..<suffix.lowerBound])
                add(withoutLocation)
                add(unquoted(withoutLocation))
            }
        }
        var lastIssue = InputIssue.unsupported
        for candidate in candidates {
            if candidate.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*://"#, options: .regularExpression) != nil {
                lastIssue = .unsupported
                continue
            }
            let path: String
            if candidate == "~" || candidate.hasPrefix("~/") {
                path = NSHomeDirectory() + String(candidate.dropFirst())
            } else if candidate.hasPrefix("/") {
                path = candidate
            } else {
                path = directory + (directory.hasSuffix("/") ? "" : "/") + candidate
            }
            do { return try inspect(path) }
            catch InputIssue.missing { lastIssue = .missing }
        }
        throw lastIssue
    }

    private static func unquoted(_ text: String) -> String {
        guard text.count >= 2, let quote = text.first, (quote == "'" || quote == "\""), text.last == quote else { return text }
        return String(text.dropFirst().dropLast())
    }

    private static func inspect(_ path: String) throws -> PathDestination {
        var metadata = stat()
        guard stat(path, &metadata) == 0 else {
            switch errno {
            case ENOENT, ENOTDIR: throw InputIssue.missing
            default: throw InputIssue.inaccessible
            }
        }
        let isDirectory = metadata.st_mode & S_IFMT == S_IFDIR
        if isDirectory && access(path, R_OK | X_OK) != 0 { throw InputIssue.inaccessible }
        var volume = statfs()
        guard statfs(path, &volume) == 0 else { throw InputIssue.inaccessible }
        guard volume.f_flags & UInt32(MNT_LOCAL) != 0 else { throw InputIssue.unsupported }
        return PathDestination(path: path, isDirectory: isDirectory)
    }
}
