import AppKit
import ApplicationServices
import CoreGraphics

enum TargetIssue: Error, LocalizedError {
    case missingPermission, noWindow, modal, fullscreen, unconfirmed, virtualLocation, timeout

    var errorDescription: String? {
        switch self {
        case .missingPermission: return NSLocalizedString("Allow Accessibility access to follow Finder.", comment: "")
        case .noWindow: return NSLocalizedString("Open a Finder window and make it active.", comment: "")
        case .modal: return NSLocalizedString("Dismiss the Finder dialog to use the path bar.", comment: "")
        case .fullscreen: return NSLocalizedString("The path bar is paused while Finder is in full screen.", comment: "")
        case .unconfirmed: return NSLocalizedString("Unable to identify the active Finder window or tab.", comment: "")
        case .virtualLocation: return NSLocalizedString("This location has no single folder path.", comment: "")
        case .timeout: return NSLocalizedString("Finder is taking longer than expected. Try again shortly.", comment: "")
        }
    }
}

struct FinderAXTarget {
    let pid: pid_t
    let window: AXUIElement
    /// nil means no tab group was exposed. It is not proof of a single tab.
    let selectedTab: AXUIElement?
    let documentURL: URL?
    let cgWindowID: CGWindowID
    let requiresScriptIDMatch: Bool
    let quartzBounds: CGRect

    func hasSameContext(as other: Self) -> Bool {
        guard pid == other.pid, cgWindowID == other.cgWindowID,
              CFEqual(window, other.window), documentURL == other.documentURL else { return false }
        switch (selectedTab, other.selectedTab) {
        case let (.some(a), .some(b)): return CFEqual(a, b)
        case (nil, nil): return true
        default: return false
        }
    }
}

/// One bounded AX read. A missing optional attribute is distinct from a failed IPC.
private struct AXRead {
    let deadline = ProcessInfo.processInfo.systemUptime + 0.95

    func values(_ el: AXUIElement, _ names: [String]) throws -> [String: AnyObject] {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { throw TargetIssue.timeout }
        AXUIElementSetMessagingTimeout(el, Float(min(remaining, 0.20)))
        var raw: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(el, names as CFArray, [], &raw)
        switch status {
        case .apiDisabled: throw TargetIssue.missingPermission
        case .invalidUIElement: throw TargetIssue.noWindow
        case .cannotComplete: throw TargetIssue.timeout
        case .success: break
        default: throw TargetIssue.unconfirmed
        }
        guard let array = raw as? [AnyObject], array.count == names.count else { throw TargetIssue.unconfirmed }
        var result: [String: AnyObject] = [:]
        for (name, value) in zip(names, array) {
            if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetType(value as! AXValue) == .axError {
                var error = AXError.success
                guard AXValueGetValue(value as! AXValue, .axError, &error) else { throw TargetIssue.unconfirmed }
                switch error {
                case .attributeUnsupported, .noValue, .notImplemented: continue
                case .cannotComplete: throw TargetIssue.timeout
                case .apiDisabled: throw TargetIssue.missingPermission
                default: throw TargetIssue.unconfirmed
                }
            }
            if CFGetTypeID(value) != CFNullGetTypeID() { result[name] = value }
        }
        return result
    }
}

enum TargetObserver {
    /// Invoke off the main thread. Only public window-list metadata is used.
    static func inspect(pid: pid_t) throws -> FinderAXTarget {
        guard AXIsProcessTrusted() else { throw TargetIssue.missingPermission }
        let reader = AXRead()
        let app = AXUIElementCreateApplication(pid)
        func focused() throws -> AXUIElement {
            guard let value = try reader.values(app, [kAXFocusedWindowAttribute])[kAXFocusedWindowAttribute],
                  CFGetTypeID(value) == AXUIElementGetTypeID() else { throw TargetIssue.noWindow }
            return value as! AXUIElement
        }
        let window = try focused()
        let a = try reader.values(window, [
            kAXRoleAttribute, kAXSubroleAttribute, kAXDocumentAttribute, kAXPositionAttribute,
            kAXSizeAttribute, kAXMinimizedAttribute, kAXModalAttribute, "AXFullScreen",
            kAXChildrenAttribute, kAXTabsAttribute
        ])
        if (a["AXFullScreen"] as? NSNumber)?.boolValue == true { throw TargetIssue.fullscreen }
        if a[kAXMinimizedAttribute] as? Bool == true { throw TargetIssue.noWindow }
        guard a[kAXRoleAttribute] as? String == kAXWindowRole,
              a[kAXSubroleAttribute] as? String == kAXStandardWindowSubrole,
              a[kAXModalAttribute] as? Bool != true else { throw TargetIssue.modal }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let p = a[kAXPositionAttribute], let s = a[kAXSizeAttribute],
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(p as! AXValue, .cgPoint, &origin),
              AXValueGetValue(s as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { throw TargetIssue.unconfirmed }
        let bounds = CGRect(origin: origin, size: size)
        let visible = try visibleWindow(pid: pid, bounds: bounds)
        guard let children = a[kAXChildrenAttribute] as? [AXUIElement], children.count <= 48 else {
            throw TargetIssue.unconfirmed
        }
        var tabGroups = [AXUIElement]()
        for child in children {
            let info = try reader.values(child, [kAXRoleAttribute, kAXSubroleAttribute, kAXModalAttribute])
            let role = info[kAXRoleAttribute] as? String
            if role == kAXSheetRole || info[kAXSubroleAttribute] as? String == kAXDialogSubrole ||
                info[kAXModalAttribute] as? Bool == true { throw TargetIssue.modal }
            if role == kAXTabGroupRole { tabGroups.append(child) }
        }
        guard tabGroups.count <= 1 else { throw TargetIssue.unconfirmed }
        let tab = try selectedTab(windowTabs: a[kAXTabsAttribute] as? [AXUIElement],
                                  group: tabGroups.first, reader: reader)
        let document = try fileDocument(a[kAXDocumentAttribute])
        guard CFEqual(try focused(), window) else { throw TargetIssue.unconfirmed }
        return FinderAXTarget(pid: pid, window: window, selectedTab: tab, documentURL: document,
                              cgWindowID: visible.id, requiresScriptIDMatch: visible.ambiguous, quartzBounds: bounds)
    }

    private static func fileDocument(_ value: AnyObject?) throws -> URL? {
        guard let value else { return nil }
        let url: URL?
        if let text = value as? String {
            url = URL(string: text)
        } else {
            url = value as? URL
        }
        guard let url, url.isFileURL, url.path.hasPrefix("/"),
              url.host == nil || url.host == "" || url.host == "localhost" else { throw TargetIssue.virtualLocation }
        return url
    }

    private static func selectedTab(windowTabs: [AXUIElement]?, group: AXUIElement?,
                                    reader: AXRead) throws -> AXUIElement? {
        var tabs = windowTabs ?? []
        if let group {
            let v = try reader.values(group, [kAXValueAttribute, kAXTabsAttribute, kAXSelectedChildrenAttribute])
            if let value = v[kAXValueAttribute], CFGetTypeID(value) == AXUIElementGetTypeID() {
                return (value as! AXUIElement)
            }
            if let selected = v[kAXSelectedChildrenAttribute] as? [AXUIElement], selected.count == 1 {
                return selected[0]
            }
            if let groupTabs = v[kAXTabsAttribute] as? [AXUIElement] { tabs = groupTabs }
            guard !tabs.isEmpty else { throw TargetIssue.unconfirmed }
        }
        guard !tabs.isEmpty else { return nil }
        guard tabs.count <= 32 else { throw TargetIssue.unconfirmed }
        let selected = try tabs.filter { tab in
            let v = try reader.values(tab, [kAXValueAttribute, kAXSelectedAttribute])
            return (v[kAXValueAttribute] as? NSNumber)?.boolValue == true || v[kAXSelectedAttribute] as? Bool == true
        }
        guard selected.count == 1 else { throw TargetIssue.unconfirmed }
        return selected[0]
    }

    private static func visibleWindow(pid: pid_t, bounds: CGRect) throws -> (id: CGWindowID, ambiguous: Bool) {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]] else {
            throw TargetIssue.unconfirmed
        }
        let windows = list.filter {
            ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid &&
            ($0[kCGWindowLayer as String] as? Int) == 0 &&
            ($0[kCGWindowAlpha as String] as? Double ?? 0) > 0
        }
        func sameBounds(_ value: [String: Any]) -> Bool {
            guard let raw = value[kCGWindowBounds as String] as? [String: Any],
                  let b = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return false }
            return abs(b.minX - bounds.minX) < 1 && abs(b.minY - bounds.minY) < 1 &&
                   abs(b.width - bounds.width) < 1 && abs(b.height - bounds.height) < 1
        }
        guard let front = windows.first, sameBounds(front),
              let id = (front[kCGWindowNumber as String] as? NSNumber)?.uint32Value else {
            throw TargetIssue.unconfirmed
        }
        return (id, windows.dropFirst().contains(where: sameBounds))
    }

    struct PanelPlacement: Equatable {
        let frame: CGRect
        let insideWindow: Bool
    }

    /// AX/Quartz uses the upper left of the menu-bar display. AppKit uses its lower left.
    static func placement(for bounds: CGRect, screens: [NSScreen]) -> PanelPlacement? {
        guard let primary = screens.first else { return nil }
        return placement(for: bounds, primaryTop: primary.frame.maxY, visibleFrames: screens.map(\.visibleFrame))
    }

    static func placement(for bounds: CGRect, primaryTop: CGFloat, visibleFrames: [CGRect]) -> PanelPlacement? {
        let window = CGRect(x: bounds.minX, y: primaryTop - bounds.maxY,
                            width: bounds.width, height: bounds.height)
        // A straddling window belongs to the display showing the largest part of it.
        let candidates = visibleFrames.map { (screen: $0, overlap: $0.intersection(window)) }
            .filter { !$0.overlap.isEmpty }
        guard let best = candidates.max(by: {
            $0.overlap.width * $0.overlap.height < $1.overlap.width * $1.overlap.height
        }), best.overlap.width >= 176 else { return nil }

        let inset = window.minY - best.screen.minY < 40
        let y = inset ? best.overlap.minY + 4 : window.minY - 40
        let frame = CGRect(x: best.overlap.minX + 8, y: y, width: best.overlap.width - 16, height: 36)
        guard best.screen.contains(frame), !inset || best.overlap.contains(frame) else { return nil }
        return PanelPlacement(frame: frame, insideWindow: inset)
    }

    /// Called on main. Registration runs separately so a busy Finder does not block input.
    static func watch(pid: pid_t, onChange: @escaping () -> Void) -> TargetObservation? {
        guard AXIsProcessTrusted() else { return nil }
        let subscription = TargetObservation(onChange: onChange)
        subscription.start(pid: pid)
        return subscription
    }
}

final class TargetObservation {
    private let onChange: () -> Void
    private var observer: AXObserver?
    init(onChange: @escaping () -> Void) { self.onChange = onChange }

    fileprivate func start(pid: pid_t) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            var created: AXObserver?
            let err = AXObserverCreate(pid, { _, _, _, raw in
                guard let raw else { return }
                Unmanaged<TargetObservation>.fromOpaque(raw).takeUnretainedValue().onChange()
            }, &created)
            guard err == .success, let created else { return }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            let names = [kAXFocusedWindowChangedNotification, kAXWindowCreatedNotification,
                         kAXWindowMovedNotification, kAXWindowResizedNotification,
                         kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
                         kAXSheetCreatedNotification, kAXUIElementDestroyedNotification,
                         kAXSelectedRowsChangedNotification, kAXSelectedChildrenChangedNotification,
                         kAXLayoutChangedNotification, kAXTitleChangedNotification]
            let context = Unmanaged.passUnretained(self).toOpaque()
            for name in names {
                AXObserverAddNotification(created, app, name as CFString, context)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.observer = created
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
            }
        }
    }

    deinit {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
    }
}
