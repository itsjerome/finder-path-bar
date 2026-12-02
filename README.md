<img src="Resources/AppIcon.png" width="80" height="80" alt="Finder Path Bar icon">

# Finder Path Bar

**See the full path before you copy it.** Select a file in Finder to see its full path. Select several files to copy their paths together, or paste a path into the bar to jump to a file or folder.

Finder Path Bar is free and [open source](LICENSE). It works offline and doesn't upload your paths.

![Selecting Brand Guide.pdf shows its full path. After copying the path, selecting Assets shows the subfolder’s path.](docs/images/workflow.gif)

## How does this fit with Finder’s shortcuts?

| Built into Finder | What Finder Path Bar adds |
| --- | --- |
| **⌥⌘P** shows Finder’s path bar. Control-click a folder in it to copy its pathname. | See the full text path of a single selection and copy it with one click. |
| **⌥⌘C** copies the selected items as pathnames. | See the filename or selection count before copying. Option-click Copy to get the folder path. |
| **⇧⌘G** brings up Go to Folder. | Edit the path beside the Finder window. Paste a reference like `Sources/Controller.swift:42` to highlight that file. |

## Install

**[Download FinderPathBar.zip](https://github.com/itsjerome/finder-path-bar/releases/download/v0.4.0/FinderPathBar.zip)**, unzip it, and drag **FinderPathBar.app** to **Applications**. Quit an older copy before opening the new one. The universal binary targets macOS 14 or later on Apple silicon and Intel. Tested on Apple silicon with macOS 27.0.1. Intel hardware and earlier macOS versions still need testing.

Or install the same build with Homebrew:

```sh
brew install --cask itsjerome/tap/finder-path-bar
```

This build has an ad hoc signature and has not been notarized by Apple. The [release](https://github.com/itsjerome/finder-path-bar/releases/tag/v0.4.0) includes a SHA-256 checksum. If macOS blocks the first launch because it cannot verify the developer, you can review the download and use **System Settings → Privacy & Security → Open Anyway**. [Apple’s instructions](https://support.apple.com/en-us/102445).

<details>
<summary>Terminal alternative for a verified download</summary>

After comparing `shasum -a 256 ~/Downloads/FinderPathBar.zip` with the checksum on the release, move the app to Applications. To clear the download quarantine on this copy and open it:

```sh
xattr -d com.apple.quarantine /Applications/FinderPathBar.app
open /Applications/FinderPathBar.app
```

</details>

On first launch, choose **Request Access**. Accessibility lets the bar follow the Finder window. Automation lets it read your selection and navigate. [Illustrated setup and permission controls](docs/permissions.md).

## Try it with two files

In a local folder, Command-click two files, click **Copy Paths**, then paste into a blank document. Each selected item gets its own line.

| Finder selection | What Copy puts on the clipboard |
| --- | --- |
| One file, such as `Brand Guide.pdf` | The full path including the filename and extension |
| One subfolder, such as `Assets` | The selected folder’s full path |
| Several files or folders | All selected paths, one per line |
| Nothing selected | The folder you are browsing |

**Option-click** the copy button for the folder being browsed. When a selected subfolder becomes the active column in Columns view, Option-click copies its parent. The bar follows Icons (⌘1), List (⌘2), Columns (⌘3), and Gallery (⌘4). With at least 40 points of clearance it sits below Finder. In a tiled or maximized window with less space, it sits inside the bottom edge. Full-screen windows and locations without a single local folder, such as Recents, are skipped.

## Edit a path or use the keyboard

Click the displayed path to edit it. Enter a folder such as `~/Downloads` and press **Return** to open it in the same window. Enter a file path, such as `"Sources/Controller.swift:42:7"`, to reveal and select the file in Finder. Relative paths start at the folder being browsed. Finder highlights the file without opening an editor or moving to a line number. **Esc** cancels.

| Action | Default shortcut |
| --- | --- |
| Copy the current path or selection | **⌃⌥⌘C** |
| Edit the path | **⌃⌥⌘E** |

Open **Keyboard Shortcuts…** from the menu bar icon to change or disable either shortcut. Shortcuts are active when Finder is in front and the bar is ready. The interface follows the system appearance and supports English and Simplified Chinese.

## Privacy

Finder Path Bar reads the names and locations of the selected items without opening files to read their contents. It requires no account, collects no usage analytics, and keeps no path history. Its local diagnostic logs record states and errors and omit full paths and clipboard text.

**Why the permissions?** Accessibility helps the bar follow the active Finder window. Automation lets it ask Finder for the current folder and selection, and open a folder or reveal a file when you choose **Go**. You can review both permissions before setup and turn them off later. [Illustrated permissions guide](docs/permissions.md).

**What happens when I copy?** Clicking the copy button puts the selected paths on the macOS clipboard, or the browsing folder when nothing is selected. The path editor reads clipboard text when you paste. If you use Universal Clipboard, macOS can make copied text available on your other nearby Apple devices.

You can inspect how the app [reads the Finder selection](Sources/FinderBridge.swift), [identifies the window](Sources/TargetObserver.swift), [handles copying and logging](Sources/Controller.swift), and [handles paste](Sources/PathBarPanel.swift).

## Development

With the Xcode Command Line Tools installed, run `./scripts/build.sh` to build for your Mac, or `./scripts/build.sh --universal` to build both architectures. The app is written to `build/FinderPathBar.app`.

Run the local checks from the project folder. They cover path input, window geometry, stale results, and timeouts in validation and navigation. They can run without opening Finder or granting Accessibility.

```sh
./scripts/test.sh
```

[MIT License](LICENSE)
