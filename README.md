<img src="Resources/AppIcon.png" width="80" height="80" alt="Finder Path Bar icon">

# Finder Path Bar

**See the full path before you copy it.** Select a file in Finder and its path appears below the window, right down to the filename. Select a subfolder to copy its path without opening it.

Finder Path Bar is free and [open source](LICENSE). It works offline and doesn't upload your paths.

![Selecting Brand Guide.pdf shows its full path. After copying the path, selecting Assets shows the subfolder’s path.](docs/images/workflow.gif)

## Try it on your Mac

This source preview has been tested on Apple silicon with macOS 27.0.1. The build targets macOS 14 or later. Other macOS versions and Intel Macs still need testing.

1. On a Mac with the Xcode Command Line Tools installed, open Terminal in the source folder and run the commands below.

   ```sh
   ./scripts/build.sh
   open -R build/FinderPathBar.app
   ```

2. In the Finder window that opens, move `FinderPathBar.app` to **Applications**. If you have an older copy running, quit it from its menu first. Open the new copy from the location where you plan to keep it.
3. Choose **Request Access** and follow the [illustrated permissions guide](docs/permissions.md). The app lives in the menu bar.
4. Open a local folder in Finder. Switch to **List** (⌘2) or **Icons** (⌘1), and leave about 40 points below the window. Select a file, click **Copy File Path**, and paste into a blank text document. You'll see the same path you just saw in Finder, including the filename.

The build uses the Swift compiler and macOS frameworks supplied by Apple. The preview uses a local development signature. A downloaded preview may be blocked by Gatekeeper. Building from source is the installation path for this release preview.

## What gets copied?

| Finder selection | What you get |
| --- | --- |
| One file, such as `Brand Guide.pdf` | The full path, including its filename and extension |
| One subfolder, such as `Assets` | The full path to that subfolder, with the current window still at its parent |
| Nothing selected, or several items selected | The folder you are browsing |

To jump somewhere else, click the displayed path, type or paste a local directory such as `~/Downloads`, and press **Return**. **Esc** discards the edit. The editor starts at the folder you are browsing.

The bar follows the active Finder window in list and icon views. It hides in full screen, when space below the window runs out, and when Finder cannot supply a single path, such as in Recents or search. The menu bar icon shows the current status. English and Simplified Chinese are available, and the bar follows the system appearance.

## Privacy

Finder Path Bar reads the name and location of the selected item without opening the file to read its contents. It requires no account, collects no usage analytics, and keeps no path history. Its local diagnostic logs record states and errors and omit full paths and clipboard text.

**Why the permissions?** Accessibility helps the bar follow the active Finder window. Automation lets it ask Finder for the current folder and selection, and open a folder when you choose **Go**. You can review both permissions before setup and turn them off later. [Illustrated permissions guide](docs/permissions.md).

**What happens when I copy?** Clicking the copy button puts the displayed path on the macOS clipboard. The path editor reads clipboard text when you paste. If you use Universal Clipboard, macOS can make copied text available on your other nearby Apple devices.

You can inspect how the app [reads the Finder selection](Sources/FinderBridge.swift), [identifies the window](Sources/TargetObserver.swift), [handles copying and logging](Sources/Controller.swift), and [handles paste](Sources/PathBarPanel.swift).

## Development

Run the local checks from the project folder. They cover path input, window geometry, stale results, and timeouts in validation and navigation. They can run without opening Finder or granting Accessibility.

```sh
./scripts/test.sh
```

[MIT License](LICENSE)
