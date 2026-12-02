import Foundation

@main
struct SelectionCheck {
    static func main() {
        let base = "/Projects/Demo"
        let file = FinderSelection(kind: .file, path: base + "/Brand Guide.pdf")
        let folder = FinderSelection(kind: .folder, path: base + "/Assets")
        var location = FinderReading(pid: 1, windowID: 1, bounds: .zero, path: base, view: .gallery)
        precondition(location.displayedPath == base && location.clipboardText(browsingFolder: false) == base)
        location.selection = [file]
        precondition(location.displayedPath == file.path && location.clipboardText(browsingFolder: false) == file.path)
        location.selection = [folder]
        precondition(location.displayedPath == folder.path && location.clipboardText(browsingFolder: true) == base)
        location.selection = [file, folder]
        precondition(location.displayedPath == "2 items selected in " + base)
        precondition(location.clipboardText(browsingFolder: false) == file.path + "\n" + folder.path)
        precondition(location.clipboardText(browsingFolder: true) == base)
        location.selection.reverse()
        precondition(location.clipboardText(browsingFolder: false) == folder.path + "\n" + file.path)
        let column = FinderReading(pid: 1, windowID: 1, bounds: .zero, path: folder.path,
                                   view: .column, selection: [folder])
        precondition(column.displayedPath == folder.path && column.clipboardText(browsingFolder: false) == folder.path)
        precondition(column.clipboardText(browsingFolder: true) == base)
        print("Selection checks passed for empty, single, multiple, order and containing folder.")
    }
}
