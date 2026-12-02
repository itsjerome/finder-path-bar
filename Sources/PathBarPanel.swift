import AppKit

extension CopyText {
    static let copy = NSLocalizedString("Copy Folder Path", comment: "")
    static let copyFile = NSLocalizedString("Copy File Path", comment: "")
    static let copySelectedFolder = NSLocalizedString("Copy Selected Folder Path", comment: "")
    static let copyPaths = NSLocalizedString("Copy Paths", comment: "")
    static let optionCopy = NSLocalizedString("Option-click to copy the containing folder path.", comment: "")
    static let copied = NSLocalizedString("Copied", comment: "")
    static let go = NSLocalizedString("Go", comment: "")
    static let reading = NSLocalizedString("Reading location…", comment: "")
    static let navigating = NSLocalizedString("Opening…", comment: "")
    static let editor = NSLocalizedString("File or folder path", comment: "")
    static let noRoom = NSLocalizedString("Make more of the Finder window visible to show the path bar.", comment: "")
    static let unavailable = NSLocalizedString("This location has no single folder path.", comment: "")
    static let view = NSLocalizedString("This Finder view does not support a path bar.", comment: "")
    static let ready = NSLocalizedString("Following the current Finder folder", comment: "")
    static let changed = NSLocalizedString("The Finder location changed. Try again.", comment: "")
}

private final class AttachedPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let text = firstResponder as? NSTextView, let key = event.charactersIgnoringModifiers {
            switch key.lowercased() {
            case "a": text.selectAll(nil)
            case "c": text.copy(nil)
            case "x": text.cut(nil)
            case "v": text.pasteAsPlainText(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class PathButton: NSButton {
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class PathFieldEditor: NSTextView {
    var onInvalidPaste: (() -> Void)?
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
    override func pasteAsPlainText(_ sender: Any?) {
        if let text = NSPasteboard.general.string(forType: .string) {
            let line = text.trimmingCharacters(in: .newlines)
            if line.rangeOfCharacter(from: .newlines) != nil || line.utf8.contains(0) {
                onInvalidPaste?()
                return
            }
            if line != text {
                insertText(line, replacementRange: selectedRange())
                return
            }
        }
        super.pasteAsPlainText(sender)
    }
}

final class PathBarPanel: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private let textEditor = PathFieldEditor()
    let window: NSPanel
    private let path = PathButton()
    private let field = NSTextField()
    private let action = PathButton()
    private let errorLabel = NSTextField(labelWithString: "")
    private var editing = false
    var onEdit: (() -> Void)?
    var onCopy: ((Bool) -> Void)?
    var onGo: ((String) -> Void)?
    var onCancel: (() -> Void)?
    var onLostKey: (() -> Void)?

    override init() {
        let panel = AttachedPanel(contentRect: .init(x: 0, y: 0, width: 400, height: 36),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.window = panel
        super.init()
        textEditor.isFieldEditor = true
        textEditor.isRichText = false
        textEditor.isAutomaticQuoteSubstitutionEnabled = false
        textEditor.isAutomaticDashSubstitutionEnabled = false
        textEditor.isAutomaticTextReplacementEnabled = false
        textEditor.isAutomaticSpellingCorrectionEnabled = false
        textEditor.onInvalidPaste = { [weak self] in self?.showError(InputIssue.multiline.localizedDescription) }
        panel.delegate = self
        panel.title = CopyText.app
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        let background = NSBox()
        background.boxType = .custom
        background.cornerRadius = 7
        background.borderWidth = 1
        background.borderColor = .separatorColor
        background.fillColor = .windowBackgroundColor
        background.contentViewMargins = .zero
        panel.contentView = background

        path.isBordered = false
        path.alignment = .left
        path.font = .systemFont(ofSize: NSFont.systemFontSize)
        path.cell?.lineBreakMode = .byTruncatingMiddle
        path.setAccessibilityIdentifier("pathbar.path")
        path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        path.target = self
        path.action = #selector(clickedPath)
        action.bezelStyle = .rounded
        action.controlSize = .small
        action.cell?.lineBreakMode = .byTruncatingTail
        action.allowsExpansionToolTips = true
        let actionTitles = [CopyText.copy, CopyText.copyFile, CopyText.copySelectedFolder, CopyText.copyPaths,
                            CopyText.copied, CopyText.go, CopyText.navigating]
        let buttonWidth = actionTitles.reduce(CGFloat(72)) { width, title in
            action.title = title
            return max(width, ceil(action.intrinsicContentSize.width))
        }
        action.title = CopyText.copy
        action.setAccessibilityIdentifier("pathbar.action")
        action.target = self
        action.action = #selector(clickedAction)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.lineBreakMode = .byClipping
        field.delegate = self
        field.setAccessibilityLabel(CopyText.editor)
        field.setAccessibilityIdentifier("pathbar.editor")
        errorLabel.font = .systemFont(ofSize: 11)
        errorLabel.textColor = .systemRed
        errorLabel.lineBreakMode = .byTruncatingTail
        errorLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let host = background.contentView!
        for v in [path, field, errorLabel, action] as [NSView] {
            host.addSubview(v)
            v.translatesAutoresizingMaskIntoConstraints = false
            v.centerYAnchor.constraint(equalTo: host.centerYAnchor).isActive = true
        }
        let trailingError = errorLabel.widthAnchor.constraint(equalToConstant: 0)
        trailingError.isActive = true
        self.collapsedError = trailingError
        let preferredActionWidth = action.widthAnchor.constraint(equalToConstant: buttonWidth)
        preferredActionWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            path.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 10),
            path.trailingAnchor.constraint(equalTo: action.leadingAnchor, constant: -8),
            field.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 6),
            field.trailingAnchor.constraint(equalTo: errorLabel.leadingAnchor, constant: -4),
            errorLabel.trailingAnchor.constraint(equalTo: action.leadingAnchor, constant: -4),
            errorLabel.widthAnchor.constraint(lessThanOrEqualTo: host.widthAnchor, multiplier: 0.46),
            action.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -7),
            action.widthAnchor.constraint(lessThanOrEqualTo: host.widthAnchor, constant: -64),
            preferredActionWidth
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(lostKey),
                                              name: NSWindow.didResignKeyNotification, object: panel)
    }
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        (client as? NSTextField) === field ? textEditor : nil
    }
    private var collapsedError: NSLayoutConstraint?

    func setInset(_ inset: Bool) {
        if window.hasShadow != inset { window.hasShadow = inset }
    }

    func place(_ frame: CGRect) {
        if window.frame != frame { window.setFrame(frame, display: true) }
        if !window.isVisible { window.orderFrontRegardless() }
    }
    func hide() {
        guard window.isVisible || editing else { return }
        editing = false
        field.abortEditing()
        window.orderOut(nil)
        field.stringValue = ""
        path.title = ""
        path.toolTip = nil
    }
    func display(_ value: String, available: Bool, selection: [FinderSelection] = [], copied: Bool = false) {
        let copyTitle: String
        if selection.count > 1 { copyTitle = CopyText.copyPaths }
        else {
            switch selection.first?.kind {
            case .file: copyTitle = CopyText.copyFile
            case .folder: copyTitle = CopyText.copySelectedFolder
            case nil: copyTitle = CopyText.copy
            }
        }
        let title = copied ? CopyText.copied : copyTitle
        if !editing, field.isHidden, path.title == value, action.title == title,
           path.isEnabled == available, action.isEnabled == available { return }
        let wasEditing = editing
        editing = false
        if wasEditing { field.abortEditing(); window.orderOut(nil) }
        field.isHidden = true
        field.stringValue = ""
        clearError()
        path.isHidden = false
        path.title = value
        path.toolTip = available ? value : nil
        path.isEnabled = available
        action.title = title
        action.isEnabled = available
        action.toolTip = available && !selection.isEmpty ? CopyText.optionCopy : nil
    }
    func edit(_ value: String) {
        editing = true
        clearError()
        path.isHidden = true
        field.isEditable = true
        field.isHidden = false
        field.stringValue = value
        action.title = CopyText.go
        action.toolTip = nil
        action.isEnabled = true
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
        field.currentEditor()?.isEditable = true
        field.currentEditor()?.selectAll(nil)
    }
    var inputText: String { field.stringValue }

    func showNavigationProgress() {
        action.title = CopyText.navigating
        action.isEnabled = false
        field.currentEditor()?.isEditable = false
    }
    func showError(_ value: String) {
        collapsedError?.isActive = false
        errorLabel.isHidden = false
        errorLabel.stringValue = value
        errorLabel.toolTip = value
        field.toolTip = value
        NSAccessibility.post(element: field, notification: .announcementRequested,
                             userInfo: [.announcement: value, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
    private func clearError() {
        errorLabel.stringValue = ""
        errorLabel.isHidden = true
        field.toolTip = nil
        collapsedError?.isActive = true
    }
    func controlTextDidChange(_ obj: Notification) { clearError() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.insertNewline(_:)) {
            onGo?(field.stringValue)
            return true
        }
        if command == #selector(NSResponder.cancelOperation(_:)) {
            onCancel?()
            return true
        }
        return false
    }
    @objc private func clickedPath() { onEdit?() }
    @objc private func clickedAction() {
        if editing { onGo?(field.stringValue) }
        else { onCopy?(NSApp.currentEvent?.modifierFlags.contains(.option) == true) }
    }
    @objc private func lostKey() { if editing { onLostKey?() } }
}
