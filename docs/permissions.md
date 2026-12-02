# Set up Finder permissions

Open Finder Path Bar from the place where you plan to keep it. In its first-run dialog, choose **Request Access**. You can reopen the dialog from the app’s menu bar icon under **Permission Help…**.

## 1. Allow Accessibility

Open **System Settings → Privacy & Security → Accessibility**. Turn on **FinderPathBar** so the app can follow the active Finder window and place the bar below it.

Accessibility is a system-wide permission. Finder Path Bar checks which Finder window is active and uses left-click and drag events to keep the bar aligned as you move that window. It doesn't record your screen or monitor your typing in other apps.

<img src="images/accessibility.png" width="466" alt="The FinderPathBar entry with its Accessibility switch turned on">

If the entry is missing, use the add button to choose the copy of the app you opened. macOS may ask you to authenticate.

## 2. Allow Automation for Finder

When macOS asks whether Finder Path Bar can control Finder, choose **Allow**. To check later, open **System Settings → Privacy & Security → Automation**, expand **FinderPathBar**, and turn on **Finder**. This lets the app read your selection and open a folder when you choose **Go**.

<img src="images/automation.png" width="466" alt="The expanded FinderPathBar entry in Automation, with Finder switched on">

The screenshots show the English labels on the test Mac. System Settings displayed the app name as **FinderPathBar**. The icon can vary between builds.

## Make your first copy

Choose **Check Again** from the app’s menu bar icon. Open a local folder in any Finder view. Select a file, click **Copy File Path**, and paste into an empty text document. The pasted path should end with the selected filename. Select a second item while holding **Command** to try copying both paths, one per line.

If the menu still reports a missing permission, quit the app and reopen the same copy. A local development build can require fresh permission after an update. Check the two entries above for the copy you now use.

## Turn access off

Choose **Quit Finder Path Bar** from the menu bar icon. In **System Settings → Privacy & Security → Accessibility**, turn off **FinderPathBar**. Under **Automation**, expand **FinderPathBar** and turn off **Finder**.

[Back to Finder Path Bar](../README.md)
