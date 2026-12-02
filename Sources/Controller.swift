import AppKit
import ApplicationServices
import OSLog

struct Binding {
    let window: FinderAXTarget
    let location: FinderReading

    func sameCopyTarget(_ other: Binding) -> Bool {
        sameTarget(other) && location.selection == other.location.selection
    }

    func sameTarget(_ other: Binding) -> Bool {
        window.hasSameContext(as: other.window) && location.sameContext(as: other.location)
    }

    static func read(pid: pid_t) throws -> Binding {
        let before = try TargetObserver.inspect(pid: pid)
        let location = try FinderBridge.read()
        let after = try TargetObserver.inspect(pid: pid)
        guard before.hasSameContext(as: after), before.quartzBounds == after.quartzBounds,
              pid == location.pid,
              !after.requiresScriptIDMatch || after.cgWindowID == UInt32(bitPattern: location.windowID) else { throw TargetIssue.unconfirmed }
        let a = location.bounds, b = after.quartzBounds
        guard abs(a.minX-b.minX) < 2, abs(a.minY-b.minY) < 2,
              abs(a.width-b.width) < 2, abs(a.height-b.height) < 2 else { throw TargetIssue.unconfirmed }
        if let document = after.documentURL {
            guard document.standardizedFileURL.path == URL(fileURLWithPath: location.path).standardizedFileURL.path else {
                throw TargetIssue.unconfirmed
            }
        }
        return Binding(window: after, location: location)
    }
}

final class Controller: NSObject, NSApplicationDelegate {
    private let menu = StatusMenu()
    private let shortcuts = KeyboardShortcuts()
    private let bar = PathBarPanel()
    private let worker = DispatchQueue(label: "FinderPathBar.read", qos: .userInitiated)
    private let fileWorker = DispatchQueue(label: "FinderPathBar.validate", qos: .userInitiated)
    private let log = Logger(subsystem: "local.jerome.FinderBottomPathBar", category: "state")
    private var observedPID: pid_t?
    private var observation: TargetObservation?
    private var timer: Timer?
    private var mouseMonitor: Any?
    private var paused = false
    private var authorized = false
    private var checkingPermissions = false
    private var permissionMessage = CopyText.checking
    private var lastMessage = ""
    private var generation = RequestGeneration()
    private var reading = false
    private var needsRefresh = false
    private var acting = false
    private var cancelActionOnChange = false
    private var binding: Binding?
    private var editing: Binding?
    private var copiedUntil = Date.distantPast
    private var retryAt = Date.distantPast
    private var retryDelay: TimeInterval = 1
    private var earlyRetryUntil = Date.distantPast
    private var operationNotice: (pid: pid_t, windowID: Int32, text: String, until: Date)?
    private var lastFinderClick = Date.distantPast
    private var lastActivation: NSRunningApplication?
    private var focusCheckInFlight = false
    private var checkedFocusAt = Date.distantPast
    private var systemFocusedFinder: pid_t?

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.onPause = { [weak self] in
            guard let self else { return }
            self.paused.toggle()
            self.invalidate(self.paused ? CopyText.paused : CopyText.checking)
            self.refresh()
        }
        menu.onShortcuts = { [weak self] in
            guard let self else { return }
            self.shortcuts.configure()
            self.refresh()
        }
        shortcuts.onAction = { [weak self] action in
            guard let self, self.authorized, !self.paused, self.editing == nil,
                  self.binding != nil, self.bar.window.isVisible,
                  self.currentPID() != nil else { return }
            switch action {
            case .copy: self.checkAction(.copy())
            case .edit: self.checkAction(.edit)
            }
        }
        shortcuts.onConflict = { [weak self] conflict in self?.menu.setShortcutConflict(conflict) }
        menu.onRecheck = { [weak self] in self?.checkPermissions(prompt: false) }
        menu.onHelp = { [weak self] in self?.help() }
        bar.onCopy = { [weak self] browsingFolder in self?.checkAction(.copy(browsingFolder: browsingFolder)) }
        bar.onEdit = { [weak self] in self?.checkAction(.edit) }
        bar.onCancel = { [weak self] in self?.checkAction(.cancel) }
        bar.onGo = { [weak self] in self?.submit($0) }
        bar.onLostKey = { [weak self] in
            guard let self, self.editing != nil, !self.acting else { return }
            self.invalidate(CopyText.reading)
            self.refresh()
        }
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                      NSWorkspace.didWakeNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(workspaceChanged(_:)), name: event, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Watch outside clicks while Finder owns the foreground. During a drag,
        // its window can move before AX delivers the final position notification.
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, self.authorized, !self.paused, self.currentPID() != nil else { return }
            if event.type == .leftMouseDragged || event.type == .leftMouseDown {
                self.lastFinderClick = Date()
                if self.bar.window.isVisible || self.acting { self.invalidate(CopyText.reading) }
            } else {
                self.lastFinderClick = .distantPast
                self.resetRetry()
                self.refresh()
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in self?.refresh() }
        checkPermissions(prompt: false)
    }

    private func say(_ message: String) {
        if message != lastMessage {
            log.info("Status: \(message, privacy: .public)")
            lastMessage = message
        }
        shortcuts.setAvailable(message == CopyText.ready && !acting && editing == nil && binding != nil && bar.window.isVisible)
        menu.update(message, paused: paused)
    }

    private func invalidate(_ message: String, showNoticeAt frame: CGRect? = nil) {
        generation.advance()
        acting = false
        cancelActionOnChange = false
        binding = nil
        editing = nil
        copiedUntil = .distantPast
        if let frame {
            bar.display(message, available: false)
            bar.place(frame)
        } else {
            bar.hide()
        }
        say(message)
    }

    private func checkPermissions(prompt: Bool) {
        guard !checkingPermissions else { return }
        checkingPermissions = true
        authorized = false
        invalidate(CopyText.checking)
        worker.async {
            if prompt {
                let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
                _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
            }
            let ae = FinderBridge.permission(prompt: prompt)
            let ax = AXIsProcessTrusted()
            DispatchQueue.main.async {
                self.checkingPermissions = false
                self.authorized = ax && ae == noErr
                let msg = !ax && ae != noErr ? CopyText.needBoth : (!ax ? CopyText.needAX : CopyText.needAE)
                self.permissionMessage = msg
                self.retryAt = .distantPast
                self.retryDelay = 1
                self.log.info("Permission check: accessibility=\(ax), automationStatus=\(ae)")
                if self.authorized { self.refresh() }
                else {
                    self.invalidate(msg)
                    if !UserDefaults.standard.bool(forKey: "didExplainPermissions") {
                        UserDefaults.standard.set(true, forKey: "didExplainPermissions")
                        self.help()
                    }
                }
            }
        }
    }

    private func help() {
        let alert = NSAlert()
        alert.messageText = authorized ? CopyText.help : permissionMessage
        alert.informativeText = CopyText.permissionIntro + "\n\n" + CopyText.permissionHelp
        alert.addButton(withTitle: CopyText.grant)
        alert.addButton(withTitle: CopyText.settings)
        alert.addButton(withTitle: CopyText.done)
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn: checkPermissions(prompt: true)
        case .alertSecondButtonReturn:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
        default: break
        }
    }

    private func resetRetry() {
        retryAt = .distantPast
        retryDelay = 1
    }

    private var foreground: NSRunningApplication? {
        let sampled = NSWorkspace.shared.frontmostApplication
        // Honor a third-party app as soon as either the notification or the
        // workspace sample names it. Never lend Finder ownership across it.
        if let sampled, sampled.processIdentifier != getpid(), sampled.bundleIdentifier != "com.apple.finder" {
            return sampled
        }
        return lastActivation ?? sampled
    }

    private func currentPID() -> pid_t? {
        guard NSApp.modalWindow == nil, let app = foreground, !app.isTerminated else { return nil }
        if app.bundleIdentifier == "com.apple.finder" { return app.processIdentifier }
        guard app.processIdentifier == getpid() else { return nil }
        if let editing, bar.window.isVisible, bar.window.isKeyWindow { return editing.window.pid }
        if Date().timeIntervalSince(checkedFocusAt) < 1.25 { return systemFocusedFinder }
        return nil
    }

    // A nonactivating panel can leave the workspace naming our process while
    // the system keyboard focus has already returned to Finder.
    private func reconcilePanelFocus() {
        guard foreground?.processIdentifier == getpid(), NSApp.modalWindow == nil,
              NSApp.keyWindow == nil || NSApp.keyWindow === bar.window,
              !focusCheckInFlight, Date().timeIntervalSince(checkedFocusAt) > 0.35 else { return }
        focusCheckInFlight = true
        let activation = lastActivation?.processIdentifier
        worker.async {
            let system = AXUIElementCreateSystemWide()
            // This is our process default. Folder/window reads apply their own
            // shorter per-element timeouts. No accessibility IPC runs on main.
            AXUIElementSetMessagingTimeout(system, 0.2)
            var raw: CFTypeRef?
            var pid: pid_t = 0
            let status = AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &raw)
            if status == .success, let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() {
                AXUIElementGetPid(raw as! AXUIElement, &pid)
            }
            let finder = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.finder" ? pid : nil
            DispatchQueue.main.async {
                self.focusCheckInFlight = false
                guard self.foreground?.processIdentifier == getpid(),
                      self.lastActivation?.processIdentifier == activation else { return }
                let changed = self.systemFocusedFinder != finder
                self.systemFocusedFinder = finder
                self.checkedFocusAt = Date()
                if changed { self.refresh() }
            }
        }
    }

    private func finishEditing(pid: pid_t) {
        // Ordering the nonactivating panel out releases the keyboard focus that
        // AppKit borrowed for its field editor. Re-read before showing it again.
        let ownsActivation = NSApp.isActive && NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
        invalidate(CopyText.reading)
        checkedFocusAt = .distantPast
        systemFocusedFinder = nil
        resetRetry()
        if ownsActivation, foreground?.processIdentifier == getpid(),
           NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid(),
           let finder = NSRunningApplication(processIdentifier: pid), finder.bundleIdentifier == "com.apple.finder" {
            NSApp.yieldActivation(to: finder)
            let accepted = finder.activate(from: .current, options: [])
            log.debug("Finder focus handoff requested, accepted=\(accepted)")
        }
        DispatchQueue.main.async { self.refresh() }
    }

    @objc private func workspaceChanged(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if note.name == NSWorkspace.didTerminateApplicationNotification, app?.bundleIdentifier != "com.apple.finder" { return }
        resetRetry()
        checkedFocusAt = .distantPast
        systemFocusedFinder = nil
        if note.name == NSWorkspace.didActivateApplicationNotification {
            lastActivation = app
            if app?.processIdentifier == getpid(), editing != nil, bar.window.isVisible, NSApp.modalWindow == nil { return }
            if let app, app.bundleIdentifier != "com.apple.finder", app.processIdentifier != getpid() {
                log.debug("Binding cleared: another app activated")
                invalidate(paused ? CopyText.paused : authorized ? CopyText.inactive : permissionMessage)
                return
            }
        } else { lastActivation = NSWorkspace.shared.frontmostApplication }
        invalidate(paused ? CopyText.paused : authorized ? CopyText.inactive : permissionMessage)
        refresh()
    }
    @objc private func screenChanged() {
        resetRetry()
        invalidate(CopyText.reading)
        refresh()
    }
    private func attach(pid: pid_t) {
        guard observedPID != pid || observation == nil else { return }
        observedPID = pid
        observation = TargetObserver.watch(pid: pid) { [weak self] in
            guard let self, self.authorized, !self.paused, self.currentPID() == pid else { return }
            self.resetRetry()
            self.earlyRetryUntil = Date().addingTimeInterval(0.48)
            if self.cancelActionOnChange || (self.editing == nil && !self.acting) { self.invalidate(CopyText.reading) }
            self.refresh()
        }
    }

    private func refresh() {
        guard !paused, authorized, !acting else { return }
        reconcilePanelFocus()
        guard let pid = currentPID() else {
            if bar.window.isVisible || lastMessage != CopyText.inactive {
                log.debug("Binding cleared: foreground does not own Finder interaction")
                invalidate(CopyText.inactive)
            }
            return
        }
        guard Date().timeIntervalSince(lastFinderClick) > 0.16,
              NSEvent.pressedMouseButtons & 1 == 0, Date() >= retryAt else { return }
        attach(pid: pid)
        if reading { needsRefresh = true; return }
        let version = generation.current
        reading = true
        worker.async {
            // An intermediate window read does not establish a folder. Keep polling
            // silent until the window, selection and location have been verified.
            let result = Result { try Binding.read(pid: pid) }
            DispatchQueue.main.async {
                self.reading = false
                if self.generation.accepts(version), self.currentPID() == pid, !self.acting, !self.paused {
                    switch result {
                    case .success(let new): self.render(new)
                    case .failure(let error): self.failed(error)
                    }
                } else { self.log.debug("Discarded obsolete read") }
                if self.needsRefresh {
                    self.needsRefresh = false
                    self.refresh()
                }
            }
        }
    }

    private func render(_ new: Binding) {
        retryAt = .distantPast
        retryDelay = 1
        guard let placement = TargetObserver.placement(for: new.window.quartzBounds, screens: NSScreen.screens) else {
            invalidate(CopyText.noRoom)
            return
        }
        let frame = placement.frame
        bar.setInset(placement.insideWindow)
        guard new.location.view != .other else {
            invalidate(CopyText.view, showNoticeAt: frame)
            return
        }
        if let editing, editing.sameTarget(new) { bar.place(frame); return }
        if editing != nil { invalidate(CopyText.changed) }
        if let notice = operationNotice, Date() < notice.until,
           notice.pid == new.location.pid, notice.windowID == new.location.windowID {
            binding = nil
            bar.display(notice.text, available: false)
            bar.place(frame)
            say(notice.text)
            return
        }
        operationNotice = nil
        if binding?.sameCopyTarget(new) != true { copiedUntil = .distantPast }
        binding = new
        bar.display(new.location.displayedPath, available: true, selection: new.location.selection, copied: copiedUntil > Date())
        bar.place(frame)
        say(CopyText.ready)
    }

    private func failed(_ error: Error) {
        let message: String
        if let issue = error as? TargetIssue {
            message = issue.localizedDescription
            log.debug("Window read failed: \(String(describing: issue), privacy: .public)")
        } else if let issue = error as? FinderBridgeError {
            message = issue.localizedDescription
            log.debug("Finder event failed: \(String(describing: issue), privacy: .public)")
        }
        else { message = CopyText.unavailable }
        invalidate(message)
        // A missing window, virtual location, or dialog can change immediately.
        // Apply backoff only when Finder itself is timing out, and abandon it
        // on any subsequent user input or target change.
        if (error as? TargetIssue) == .timeout || (error as? FinderBridgeError) == .timeout {
            retryAt = Date().addingTimeInterval(retryDelay)
            retryDelay = min(8, retryDelay * 2)
        } else { resetRetry() }
        if (error as? TargetIssue) == .unconfirmed, Date() < earlyRetryUntil {
            let version = generation.current
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
                if self.generation.accepts(version) { self.refresh() }
            }
        }
        if !AXIsProcessTrusted() || (error as? FinderBridgeError) == .permission { checkPermissions(prompt: false) }
    }

    private enum Action { case edit, copy(browsingFolder: Bool = false), cancel, go(PathDestination) }
    private func checkAction(_ action: Action) {
        guard !paused, !acting, let pid = currentPID(), let previous = editing ?? binding else { return }
        shortcuts.setAvailable(false)
        generation.advance()
        let version = generation.current
        acting = true
        let frame = bar.window.frame
        switch action {
        case .copy, .edit, .cancel: cancelActionOnChange = true
        case .go: cancelActionOnChange = false
        }
        if case .go = action {
            say(CopyText.navigating)
            bar.showNavigationProgress()
        }
        worker.async {
            let result: Result<Binding, Error> = Result {
                let fresh = try Binding.read(pid: pid)
                guard previous.sameTarget(fresh), previous.window.quartzBounds == fresh.window.quartzBounds else { throw TargetIssue.unconfirmed }
                if case .copy = action, !previous.sameCopyTarget(fresh) { throw FinderBridgeError.changed }
                let allowed = DispatchQueue.main.sync {
                    self.generation.accepts(version) && self.currentPID() == pid && self.bar.window.isVisible &&
                    TargetObserver.placement(for: fresh.window.quartzBounds, screens: NSScreen.screens)?.frame == frame
                }
                guard allowed else { throw TargetIssue.unconfirmed }
                if case let .go(destination) = action {
                    try FinderBridge.navigate(from: fresh.location, to: destination.path, revealFile: !destination.isDirectory)
                    // A native file reveal can reuse another Finder window and its selection
                    // updates asynchronously. Let the normal observer bind to that window.
                    if !destination.isDirectory { return fresh }
                    let actual = try Binding.read(pid: pid)
                    guard actual.location.windowID == fresh.location.windowID,
                          actual.location.pid == pid,
                          URL(fileURLWithPath: actual.location.path).standardizedFileURL.path ==
                          URL(fileURLWithPath: destination.path).standardizedFileURL.path else { throw FinderBridgeError.changed }
                    return actual
                }
                return fresh
            }
            DispatchQueue.main.async {
                guard self.generation.accepts(version), self.currentPID() == pid else {
                    self.log.debug("Discarded obsolete action")
                    if self.generation.accepts(version) { self.invalidate(CopyText.changed); self.refresh() }
                    return
                }
                self.acting = false
                self.cancelActionOnChange = false
                switch result {
                case .success(let fresh):
                    switch action {
                    case .copy(let browsingFolder):
                        let board = NSPasteboard.general
                        board.clearContents()
                        if board.setString(fresh.location.clipboardText(browsingFolder: browsingFolder), forType: .string) {
                            self.copiedUntil = Date().addingTimeInterval(1)
                        }
                        self.render(fresh)
                    case .edit:
                        self.editing = fresh
                        self.bar.edit(fresh.location.path)
                    case .cancel, .go:
                        self.finishEditing(pid: fresh.location.pid)
                    }
                case .failure(let error):
                    if case .go = action, let issue = error as? FinderBridgeError,
                       issue == .navigationTimeout || issue == .folderAccess {
                        self.operationNotice = (pid, previous.location.windowID, issue.localizedDescription,
                                                Date().addingTimeInterval(2.5))
                    }
                    self.failed(error)
                    self.retryAt = .distantPast
                    self.refresh()
                }
            }
        }
    }

    private func submit(_ input: String) {
        guard let original = editing, !acting else { return }
        acting = true
        generation.advance()
        let version = generation.current
        fileWorker.async {
            let result = Result { try FolderCheck.validate(input, relativeTo: original.location.path) }
            DispatchQueue.main.async {
                guard self.generation.accepts(version), self.editing?.sameTarget(original) == true else { return }
                self.acting = false
                guard self.bar.inputText == input else { return }
                switch result {
                case .success(let path): self.checkAction(.go(path))
                case .failure(let error): self.bar.showError((error as? InputIssue)?.localizedDescription ?? InputIssue.inaccessible.localizedDescription)
                }
            }
        }
    }
}
