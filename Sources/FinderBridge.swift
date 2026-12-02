import AppKit
import Carbon

enum FinderView: String, Codable {
    case list, icon, column, gallery, other
}

enum FinderSelectionKind: String, Codable {
    case file, folder
}

struct FinderSelection: Equatable, Codable {
    let kind: FinderSelectionKind
    let path: String
}

struct FinderReading: Equatable, Codable {
    let pid: pid_t
    let windowID: Int32
    let bounds: CGRect     // Quartz points, origin at the main display's upper left.
    let path: String
    let view: FinderView
    var selection: [FinderSelection] = []

    var displayedPath: String {
        if selection.count > 1 {
            return String.localizedStringWithFormat(NSLocalizedString("%ld items selected in %@", comment: ""),
                                                     selection.count, path)
        }
        return selection.first?.path ?? path
    }

    func clipboardText(browsingFolder: Bool) -> String {
        if browsingFolder {
            // In column view, selecting a folder also changes the window target.
            if view == .column, selection.count == 1, let item = selection.first,
               item.kind == .folder, item.path == path {
                return URL(fileURLWithPath: path).deletingLastPathComponent().path
            }
            return path
        }
        return selection.isEmpty ? path : selection.map(\.path).joined(separator: "\n")
    }

    func sameContext(as other: Self) -> Bool {
        pid == other.pid && windowID == other.windowID && path == other.path && view == other.view
    }
}

enum FinderBridgeError: Error, Equatable, LocalizedError {
    case changed, unavailable, noDirectory, permission, folderAccess, timeout, navigationTimeout, system(Int32)

    var errorDescription: String? {
        switch self {
        case .changed: return NSLocalizedString("The Finder location changed. The action was canceled.", comment: "")
        case .unavailable: return NSLocalizedString("Open a Finder window and make it active.", comment: "")
        case .noDirectory: return NSLocalizedString("This location has no single folder path.", comment: "")
        case .permission: return NSLocalizedString("Allow access to Finder under Automation in System Settings.", comment: "")
        case .folderAccess: return NSLocalizedString("Unable to access this location. Check its permissions.", comment: "")
        case .navigationTimeout: return NSLocalizedString("Navigation timed out. Check the current location in Finder.", comment: "")
        case .timeout: return NSLocalizedString("Finder is taking longer than expected. Try again shortly.", comment: "")
        case .system: return NSLocalizedString("Unable to confirm the Finder location. Try again.", comment: "")
        }
    }
}

// Synchronous by design. The caller serializes these operations on its Finder worker.
// Each send is addressed to the exact Finder PID and has a shared per-operation deadline.
enum FinderBridge {
    private typealias Desc = NSAppleEventDescriptor

    static func permission(prompt: Bool) -> OSStatus {
        let finder = Desc(bundleIdentifier: "com.apple.finder")
        return AEDeterminePermissionToAutomateTarget(finder.aeDesc, typeWildCard, typeWildCard, prompt)
    }

    private static func code(_ s: StaticString) -> OSType {
        precondition(s.utf8CodeUnitCount == 4)
        return s.withUTF8Buffer { $0.reduce(UInt32.zero) { ($0 << 8) | UInt32($1) } }
    }

    private static func object(_ kind: StaticString, form: StaticString, key: Desc, of parent: Desc = .null()) throws -> Desc {
        let record = Desc.record()
        record.setDescriptor(Desc(typeCode: code(kind)), forKeyword: code("want"))
        record.setDescriptor(Desc(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(key, forKeyword: code("seld"))
        record.setDescriptor(parent, forKeyword: code("from"))
        guard let object = record.coerce(toDescriptorType: typeObjectSpecifier) else { throw FinderBridgeError.unavailable }
        return object
    }

    private static func property(_ name: StaticString, of parent: Desc) throws -> Desc {
        try object("prop", form: "prop", key: Desc(typeCode: code(name)), of: parent)
    }

    private struct Connection {
        let pid: pid_t
        let address: Desc
        let deadline: TimeInterval

        init() throws {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first,
                  !app.isTerminated else { throw FinderBridgeError.unavailable }
            pid = app.processIdentifier
            address = Desc(processIdentifier: pid)
            deadline = ProcessInfo.processInfo.systemUptime + 2.0
        }

        func send(_ command: StaticString, _ specifier: Desc, value: Desc? = nil, requestedType: Desc? = nil) throws -> Desc {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw FinderBridgeError.timeout }
            let event = Desc(eventClass: code("core"), eventID: code(command), targetDescriptor: address,
                             returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            event.setParam(specifier, forKeyword: keyDirectObject)
            if let value { event.setParam(value, forKeyword: keyAEData) }
            if let requestedType { event.setParam(requestedType, forKeyword: keyAERequestedType) }
            do {
                let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: remaining)
                if let error = reply.paramDescriptor(forKeyword: keyErrorNumber), error.int32Value != 0 {
                    throw classify(error.int32Value)
                }
                return reply.paramDescriptor(forKeyword: keyDirectObject) ?? .null()
            } catch let error as FinderBridgeError {
                throw error
            } catch {
                throw classify(Int32(truncatingIfNeeded: (error as NSError).code))
            }
        }

        private func classify(_ status: Int32) -> FinderBridgeError {
            switch status {
            case -1743, -1744: return .permission
            case -54, -5000: return .folderAccess
            case -1712: return .timeout
            case -1728, -600: return .unavailable
            default: return .system(status)
            }
        }

        func frontID() throws -> Int32 {
            let front = try object("cwin", form: "indx", key: Desc(int32: 1))
            let id = try send("getd", property("ID  ", of: front)).int32Value
            guard id > 0 else { throw FinderBridgeError.unavailable }
            return id
        }

        func window(id: Int32) throws -> Desc {
            try object("brow", form: "ID  ", key: Desc(int32: id))
        }

        /// Finder exposes the selection on the frontmost Finder window through
        /// an application property. The caller brackets this read with front
        /// window IDs. Only resolve a URL from the captured item specifier.
        private func selectedItems(in directory: URL, view: FinderView) throws -> [FinderSelection] {
            guard view != .other else { return [] }
            let specifier = try property("sele", of: .null())
            let selection = try send("getd", specifier)
            guard selection.descriptorType == typeAEList else { throw FinderBridgeError.changed }
            let count = selection.numberOfItems
            guard count > 0 else { return [] }

            // Ask Finder for all URLs in one send. Coercing to aliases instead
            // would return a symlink's destination rather than the selected link.
            let urls = try send("getd", specifier, requestedType: Desc(typeCode: typeFileURL))
            guard urls.descriptorType == typeAEList, urls.numberOfItems == count else {
                throw FinderBridgeError.changed
            }
            var captured: [FinderSelection] = []
            captured.reserveCapacity(count)
            for index in 1...count {
                guard let item = selection.atIndex(index), item.descriptorType == typeObjectSpecifier,
                      let descriptor = urls.atIndex(index), descriptor.descriptorType == typeFileURL,
                      let url = descriptor.fileURLValue, url.isFileURL,
                      url.host == nil || url.host == "" || url.host == "localhost" else {
                    throw FinderBridgeError.changed
                }
                var kind = item.forKeyword(code("want"))?.typeCodeValue
                if kind == nil || kind == code("cobj") {
                    kind = try send("getd", property("pcls", of: item)).typeCodeValue
                }
                let selectionKind: FinderSelectionKind
                switch kind {
                case code("cfol"), code("cdis"): selectionKind = .folder
                case code("docf"), code("file"), code("alia"), code("appf"),
                     code("inlf"), code("clpf"), code("pack"): selectionKind = .file
                default: throw FinderBridgeError.changed
                }
                guard try belongsToWindow(url, kind: kind, item: item, directory: directory,
                                          view: view, singleFolder: count == 1 && selectionKind == .folder) else {
                    throw FinderBridgeError.changed
                }
                captured.append(FinderSelection(kind: selectionKind, path: url.path))
            }
            // Compare each captured object, not just the count: users may
            // replace one file with a different file between Apple events.
            let checked = try send("getd", specifier)
            guard checked.descriptorType == typeAEList, checked.numberOfItems == count,
                  (1...count).allSatisfy({ checked.atIndex($0)?.data == selection.atIndex($0)?.data }) else {
                throw FinderBridgeError.changed
            }
            return captured
        }

        private func belongsToWindow(_ url: URL, kind: OSType?, item: Desc, directory: URL,
                                     view: FinderView, singleFolder: Bool) throws -> Bool {
            let base = directory.pathComponents
            let parts = url.pathComponents
            // Finder sets the window target to the selected folder in column
            // view. Expanded rows and visible columns can also show descendants.
            if view == .column && singleFolder && parts == base { return true }
            if parts.count > base.count && parts.starts(with: base) &&
                (view == .list || view == .column || parts.count == base.count + 1) { return true }
            // Finder merges system and user-installed apps into /Applications.
            guard kind == code("appf"), directory.path == "/Applications",
                  url.deletingLastPathComponent().path == "/System/Applications" else { return false }
            let container = try property("ctnr", of: item)
            guard let text = try send("getd", property("pURL", of: container)).stringValue,
                  let parent = URL(string: text), parent.isFileURL,
                  parent.host == nil || parent.host == "" || parent.host == "localhost" else { return false }
            return parent.pathComponents == base
        }

        func read(includingSelection: Bool = true) throws -> FinderReading {
            let id = try frontID()
            let window = try window(id: id)
            let props: Desc
            do {
                props = try send("getd", property("pALL", of: window))
            } catch FinderBridgeError.unavailable {
                // A virtual front window may have a window ID but no readable
                // file-viewer properties. A changed front window invalidates the read.
                guard try frontID() == id else { throw FinderBridgeError.changed }
                throw FinderBridgeError.noDirectory
            }
            guard let boundsValue = props.forKeyword(code("pbnd")),
                  let bounds = FinderBridge.bounds(of: boundsValue),
                  let viewValue = props.forKeyword(code("pvew")),
                  let target = props.forKeyword(code("fvtg")),
                  target.descriptorType == typeObjectSpecifier else { throw FinderBridgeError.noDirectory }
            let view: FinderView
            switch viewValue.enumCodeValue {
            case code("lsvw"): view = .list
            case code("icnv"): view = .icon
            case code("clvw"): view = .column
            case code("flvw"), code("glyv"): view = .gallery
            default: view = .other
            }
            let urlText: String?
            do {
                urlText = try send("getd", property("pURL", of: target)).stringValue
            } catch FinderBridgeError.unavailable {
                // Search and Recents may have a container specifier but no item URL.
                throw FinderBridgeError.noDirectory
            }
            guard let urlText, let url = URL(string: urlText), url.isFileURL,
                  url.host == nil || url.host == "" || url.host == "localhost",
                  url.path.hasPrefix("/"), url.pathExtension.lowercased() != "savedsearch"
            else { throw FinderBridgeError.noDirectory }
            let selected = includingSelection ? try selectedItems(in: url, view: view) : []
            guard try frontID() == id else { throw FinderBridgeError.changed }
            return FinderReading(pid: pid, windowID: id, bounds: bounds, path: url.path, view: view, selection: selected)
        }
    }

    private static func bounds(of desc: Desc) -> CGRect? {
        // Finder encodes bounds as a classic QuickDraw rectangle in host byte order.
        guard desc.descriptorType == code("qdrt"), desc.data.count == 8 else { return nil }
        let data = desc.data
        let parts = data.withUnsafeBytes { bytes in
            (0..<4).map { Int(bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) }
        }
        let (top, left, bottom, right) = (parts[0], parts[1], parts[2], parts[3])
        guard right > left, bottom > top else { return nil }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    static func read() throws -> FinderReading {
        try Connection().read()
    }

    static func navigate(from expected: FinderReading, to path: String, revealFile: Bool = false) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + navigationLimit
        // Only context participates in navigation checks. A large selection must not
        // inflate the bounded request sent to the local helper.
        let context = FinderReading(pid: expected.pid, windowID: expected.windowID, bounds: expected.bounds,
                                    path: expected.path, view: expected.view)
        let request = NavigationRequest(expected: context, destination: path, revealFile: revealFile, deadline: deadline)
        let data = try PropertyListEncoder().encode(request)
        guard data.count <= payloadLimit, let executable = Bundle.main.executableURL else {
            throw FinderBridgeError.unavailable
        }
        let job = NavigationProcess()
        DispatchQueue.global(qos: .userInitiated).async {
            job.start(executable: executable, data: data)
        }
        try job.result(deadline: deadline)
    }

    private static let navigationLimit: TimeInterval = 3
    private static let payloadLimit = 16 * 1024

    private struct NavigationRequest: Codable {
        let expected: FinderReading
        let destination: String
        let revealFile: Bool
        let deadline: TimeInterval
    }

    private enum NavigationExit: Int32 {
        case success = 0, changed = 41, permission, folderAccess, timeout, unavailable, failure

        var error: FinderBridgeError? {
            switch self {
            case .success: return nil
            case .changed: return .changed
            case .permission: return .permission
            case .folderAccess: return .folderAccess
            case .timeout: return .navigationTimeout
            case .unavailable: return .unavailable
            case .failure: return .system(-1)
            }
        }
    }

    // The OS can block adding file-access annotations BEFORE sendEvent's own
    // timeout begins. Isolate both launch and send, keeping normal TCC checks.
    private final class NavigationProcess: @unchecked Sendable {
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var child: Process?
        private var finished = false
        private var failure: FinderBridgeError?

        func start(executable: URL, data: Data) {
            let task = Process()
            let pipe = Pipe()
            task.executableURL = executable
            task.arguments = ["--navigate-finder"]
            task.standardInput = pipe
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            task.terminationHandler = { [weak self] ended in
                let status = ended.terminationReason == .exit ? NavigationExit(rawValue: ended.terminationStatus) : nil
                self?.finish((status ?? .failure).error)
            }
            do { try task.run() } catch { finish(.unavailable); return }
            lock.lock()
            let cancelled = finished
            if !cancelled { child = task }
            lock.unlock()
            let writer = pipe.fileHandleForWriting
            defer { try? writer.close() }
            guard !cancelled else { stop(task); return }
            // Only feed the request after launch, so a late spawn cannot send.
            let fd = writer.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0,
                  fcntl(fd, F_SETNOSIGPIPE, 1) == 0 else {
                stop(task); finish(.unavailable); return
            }
            do { try writer.write(contentsOf: data) }
            catch { stop(task); finish(.unavailable) }
        }

        func result(deadline: TimeInterval) throws {
            let remaining = max(0, deadline - ProcessInfo.processInfo.systemUptime)
            if done.wait(timeout: .now() + remaining) == .timedOut {
                lock.lock()
                finished = true
                let task = child
                child = nil
                lock.unlock()
                if let task { stop(task) }
                throw FinderBridgeError.navigationTimeout
            }
            lock.lock()
            let error = failure
            lock.unlock()
            if let error { throw error }
        }

        private func finish(_ error: FinderBridgeError?) {
            lock.lock()
            guard !finished else { lock.unlock(); return }
            finished = true
            failure = error
            child = nil
            lock.unlock()
            done.signal()
        }

        private func stop(_ task: Process) {
            if task.isRunning { _ = kill(task.processIdentifier, SIGKILL) }
        }
    }

    static func runNavigationHelper() -> Int32 {
        // Also terminate if the menu-bar process exits while macOS is annotating
        // the event. An event already delivered to Finder cannot be recalled.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + navigationLimit) {
            _exit(NavigationExit.timeout.rawValue)
        }
        let parent = getppid()
        guard parent > 1, let caller = executablePath(pid: parent), caller == executablePath(pid: getpid()) else {
            return NavigationExit.unavailable.rawValue
        }
        do {
            var data = Data()
            while data.count <= payloadLimit {
                guard let chunk = try FileHandle.standardInput.read(upToCount: payloadLimit + 1 - data.count),
                      !chunk.isEmpty else { break }
                data.append(chunk)
            }
            guard data.count <= payloadLimit else { return NavigationExit.unavailable.rawValue }
            let request = try PropertyListDecoder().decode(NavigationRequest.self, from: data)
            guard request.expected.pid > 0, request.expected.windowID > 0,
                  request.destination.hasPrefix("/"), !request.destination.contains("\0"),
                  request.destination.rangeOfCharacter(from: .newlines) == nil else {
                return NavigationExit.unavailable.rawValue
            }
            let remaining = request.deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0, remaining <= navigationLimit else { return NavigationExit.timeout.rawValue }
            guard permission(prompt: false) == noErr else { return NavigationExit.permission.rawValue }
            // Use the helper's own ordinary filesystem authorization for the
            // destination as well. Retain this descriptor throughout the send.
            let url = URL(fileURLWithPath: request.destination, isDirectory: !request.revealFile)
            let container = request.revealFile ? url.deletingLastPathComponent().path : request.destination
            let fd = open(container, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard fd >= 0 else { return NavigationExit.folderAccess.rawValue }
            defer { close(fd) }
            guard faccessat(fd, ".", R_OK | X_OK, 0) == 0 else { return NavigationExit.folderAccess.rawValue }
            var volume = statfs()
            guard fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else {
                return NavigationExit.folderAccess.rawValue
            }
            if request.revealFile {
                var item = stat()
                var itemVolume = statfs()
                guard fstatat(fd, url.lastPathComponent, &item, 0) == 0,
                      item.st_mode & S_IFMT != S_IFDIR,
                      statfs(request.destination, &itemVolume) == 0,
                      itemVolume.f_flags & UInt32(MNT_LOCAL) != 0 else { return NavigationExit.folderAccess.rawValue }
            }
            let expected = request.expected
            let finder = try Connection()
            guard finder.pid == expected.pid, try finder.read(includingSelection: false).sameContext(as: expected), getppid() == parent else {
                return NavigationExit.changed.rawValue
            }
            let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard foreground == expected.pid || foreground == parent else { return NavigationExit.changed.rawValue }
            guard ProcessInfo.processInfo.systemUptime < request.deadline else { return NavigationExit.timeout.rawValue }
            if request.revealFile {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                let target = try property("fvtg", of: finder.window(id: expected.windowID))
                _ = try finder.send("setd", target, value: Desc(fileURL: url))
            }
            return NavigationExit.success.rawValue
        } catch let error as FinderBridgeError {
            switch error {
            case .changed: return NavigationExit.changed.rawValue
            case .noDirectory, .unavailable: return NavigationExit.unavailable.rawValue
            case .permission: return NavigationExit.permission.rawValue
            case .folderAccess: return NavigationExit.folderAccess.rawValue
            case .timeout, .navigationTimeout: return NavigationExit.timeout.rawValue
            case .system: return NavigationExit.failure.rawValue
            }
        } catch {
            return NavigationExit.failure.rawValue
        }
    }

    private static func executablePath(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }
}
