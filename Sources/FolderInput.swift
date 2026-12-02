import Foundation
import Darwin

enum InputIssue: Int32, Error, LocalizedError {
    // Nonzero statuses are shared with the local folder-validation subprocess.
    case relative = 10, unsupported, multiline, missing, notDirectory, inaccessible, timeout
    var errorDescription: String? {
        switch self {
        case .relative: return NSLocalizedString("Start the folder path with / or ~/", comment: "")
        case .unsupported: return NSLocalizedString("Enter a local folder path", comment: "")
        case .multiline: return NSLocalizedString("Enter the folder path on one line", comment: "")
        case .missing: return NSLocalizedString("Folder not found", comment: "")
        case .notDirectory: return NSLocalizedString("Enter a folder path", comment: "")
        case .inaccessible: return NSLocalizedString("Unable to access this folder", comment: "")
        case .timeout: return NSLocalizedString("Checking the folder timed out. Try again.", comment: "")
        }
    }
}

enum FolderInput {
    static func expand(_ text: String) throws -> String {
        guard !text.contains("\0"), text.rangeOfCharacter(from: .newlines) == nil else { throw InputIssue.multiline }
        let path: String
        if text == "~" || text.hasPrefix("~/") { path = NSHomeDirectory() + String(text.dropFirst()) }
        else if text.hasPrefix("/") { path = text }
        else if text.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*://"#, options: .regularExpression) != nil { throw InputIssue.unsupported }
        else { throw InputIssue.relative }
        return path
    }

    static func validate(_ text: String) throws -> String {
        let path = try expand(text)
        var metadata = stat()
        guard stat(path, &metadata) == 0 else {
            switch errno {
            case ENOENT, ENOTDIR: throw InputIssue.missing
            default: throw InputIssue.inaccessible
            }
        }
        guard (metadata.st_mode & S_IFMT) == S_IFDIR else { throw InputIssue.notDirectory }
        guard access(path, R_OK | X_OK) == 0 else { throw InputIssue.inaccessible }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard try url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true else { throw InputIssue.unsupported }
        return path
    }
}
