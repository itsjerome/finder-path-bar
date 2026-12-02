import AppKit
import ApplicationServices

enum CopyText {
    static let app = NSLocalizedString("Finder Path Bar", comment: "")
    static let checking = NSLocalizedString("Checking Finder permissions…", comment: "")
    static let recheck = NSLocalizedString("Check Again", comment: "")
    static let help = NSLocalizedString("Permission Help…", comment: "")
    static let quit = NSLocalizedString("Quit Finder Path Bar", comment: "")
    static let pause = NSLocalizedString("Pause", comment: "")
    static let resume = NSLocalizedString("Resume", comment: "")
    static let paused = NSLocalizedString("Paused", comment: "")
    static let inactive = NSLocalizedString("Open a Finder window and make it active.", comment: "")
    static let permissionHelp = NSLocalizedString("In System Settings, open Privacy & Security. Under Accessibility, turn on Finder Path Bar. Under Automation, allow it to control Finder. Then choose Check Again from the menu. If permissions are still missing, quit and reopen the app from the same location.", comment: "")
    static let grant = NSLocalizedString("Request Access", comment: "")
    static let settings = NSLocalizedString("Open Accessibility Settings", comment: "")
    static let done = NSLocalizedString("Close", comment: "")
    static let permissionIntro = NSLocalizedString("Finder Path Bar uses Accessibility to follow the active Finder window. It uses Automation to read the current folder and selected item paths and to open folders in that window.", comment: "")
    static let needAX = NSLocalizedString("Accessibility access required", comment: "")
    static let needAE = NSLocalizedString("Permission to control Finder required", comment: "")
    static let needBoth = NSLocalizedString("Accessibility and Finder automation access required", comment: "")
}

final class StatusMenu: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let status = NSMenuItem()
    private let pauseItem = NSMenuItem()
    var onPause: (() -> Void)?
    var onRecheck: (() -> Void)?
    var onHelp: (() -> Void)?

    override init() {
        super.init()
        let menu = NSMenu()
        let icon = Bundle.main.image(forResource: "MenuBarTemplate")
            ?? NSImage(systemSymbolName: "point.topleft.down.to.point.bottomright.curvepath", accessibilityDescription: CopyText.app)
        icon?.isTemplate = true
        item.button?.image = icon
        item.button?.setAccessibilityLabel(CopyText.app)
        menu.autoenablesItems = false
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        pauseItem.target = self
        pauseItem.action = #selector(pause)
        menu.addItem(pauseItem)
        for (label, action) in [(CopyText.recheck, #selector(recheck)), (CopyText.help, #selector(help)), (CopyText.quit, #selector(quit))] {
            let entry = menu.addItem(withTitle: label, action: action, keyEquivalent: "")
            entry.target = self
        }
        item.menu = menu
        update(CopyText.checking, paused: false)
    }

    func update(_ message: String, paused: Bool) {
        let pauseTitle = paused ? CopyText.resume : CopyText.pause
        guard status.title != message || pauseItem.title != pauseTitle else { return }
        status.title = message
        pauseItem.title = pauseTitle
        item.button?.toolTip = CopyText.app + " · " + message
    }

    @objc private func pause() { onPause?() }
    @objc private func recheck() { onRecheck?() }
    @objc private func help() { onHelp?() }
    @objc private func quit() { NSApp.terminate(nil) }
}
