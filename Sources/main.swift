import AppKit

if CommandLine.arguments.dropFirst().elementsEqual(["--validate-folder"]) {
    exit(FolderCheck.runHelper())
}

if CommandLine.arguments.dropFirst().elementsEqual(["--navigate-finder"]) {
    exit(FinderBridge.runNavigationHelper())
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = Controller()
app.delegate = controller
app.run()
