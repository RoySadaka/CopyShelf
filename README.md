<p align="center">
  <img src="assets/icon.png" width="96" alt="">
</p>

<h1 align="center">CopyShelf</h1>

<p align="center">
  A native clipboard history for macOS.<br>
  Press <kbd>Left Shift</kbd> <kbd>⌘</kbd> <kbd>V</kbd> to search your last 100 clips, edit one, or paste several together.
</p>

<p align="center">
  <a href="https://github.com/RoySadaka/CopyShelf/releases/latest"><strong>Download for Mac ↓</strong></a>
  &nbsp; · &nbsp; <a href="#install">Install</a>
  &nbsp; · &nbsp; <a href="#actions">Actions</a>
  &nbsp; · &nbsp; <a href="#shortcuts">Shortcuts</a>
  &nbsp; · &nbsp; <a href="#privacy">Privacy</a>
  &nbsp; · &nbsp; <a href="#build-from-source">Build from source</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/shelf-dark.png">
  <img alt="CopyShelf showing a place from Maps, a message, a photo, a pinned note and a Safari link over San Francisco Bay at sunset." src="assets/shelf.png" width="100%">
</picture>

<p align="center">
  <img alt="macOS 13 or later" src="https://img.shields.io/badge/macOS-13%2B-3066d6?logo=apple&amp;logoColor=white">
  &nbsp; <img alt="Apple silicon and Intel" src="https://img.shields.io/badge/Apple_silicon_%2B_Intel-Universal-394151">
  &nbsp; <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/License-MIT-32796b"></a>
</p>

## Install

1. Download the **.dmg** from the [latest release](https://github.com/RoySadaka/CopyShelf/releases/latest). Open it and drag **CopyShelf** into **Applications**.
2. Open CopyShelf. Look for the stack icon in the menu bar. Copy something with **⌘C**, then click the stack to open history.
3. Choose a clip and press **Return**. With automatic paste enabled, it goes straight into the active app. Otherwise, press **⌘V** to finish.

The download is locally signed and lacks Apple notarization. If macOS blocks the first launch, review the source or build it yourself. If you trust the download, use **System Settings → Privacy & Security → Open Anyway**.

<details>
<summary><strong>Set up the keyboard shortcut, automatic paste and Finder image copying</strong></summary>

Choose **Enable Paste** in the panel. The default **Left Shift + ⌘V** shortcut uses the same access as automatic paste. Check access under **CopyShelf Settings → General → Access**.

- **macOS 27.3 and later** uses **System Settings → Privacy & Security → System & App Protection Override**. CopyShelf checks for system-wide access. This permission gives the app broad control over your Mac, including access to sensitive data. Review the macOS warnings before you decide.
- **Earlier macOS versions** use **Privacy & Security → Accessibility**. Turn on CopyShelf there.
- **After an update**, macOS can keep the approval for an older build. If the switch is on but CopyShelf shows **Enable Paste**, remove the old entry with **−**. Use **+** to add CopyShelf from Applications again.

You can search, preview, edit, and copy clips manually without granting system-wide control.

</details>

## Actions

Right-click the menu bar icon and choose **Settings → Actions → Add Action**. Choose an action, enter a name, and click **Record Shortcut**. Press the keys you want to use, then complete the action and click **Save**.

- **Paste Text** inserts your saved text in the active app. Enable automatic paste first. CopyShelf leaves this text out of its history. After paste, it restores the previous clipboard unless you copied something new.
- **Run Apple Shortcut** runs a shortcut from the Shortcuts app on your Mac. Select it from the list. CopyShelf uses its ID, so you can rename the shortcut later. CopyShelf sends no clipboard input. The shortcut itself can request access to data.
- **Move Window to Next Display** moves the focused window and keeps its size if it fits.
- **Maximize Window on Next Display** fills the available space on the next display without entering full screen.

Window actions need Accessibility access and at least two displays. They leave the clipboard alone. Full-screen windows and apps that block moving or resizing may not respond.

Click an action to edit or delete it. Use its switch to turn it on or off. Existing text shortcuts appear as **Paste Text** actions.

New installations start with an empty Actions list. CopyShelf stores your actions locally without encryption in `~/Library/Application Support/CopyShelf/TextShortcuts.plist`. Other apps can read the clipboard during paste. Avoid passwords and other secrets.

## Three clips, one message

You copied a meeting spot from Maps, a time from Messages, and a reminder from Notes. Bring them together without switching apps again.

| Choose the order | Make the final edit |
| :--- | :--- |
| ![Numbered clips in CopyShelf showing the order in which three items will paste.](assets/join.png) | ![The three clips edited into a message about meeting at Battery Spencer.](assets/edit.png) |
| Press **⌘J** on each clip or **⌘-click** it. The numbers show the paste order. | Press **⌘E** to change the wording, then **⌘Return** to paste. The originals stay in history. |

For a simple list, skip the edit. Press **Return** to paste the selected text and links with a newline between them.

When you reopen history, the original clips are at the top in paste order. The combined text is just below them, ready to paste again.

## Find the right clip

- **Search by app and content.** Type `maps battery` to find “Battery Spencer” from Maps. Each word can match a different field. Use **Tab** to cycle through pinned clips, text, links, images, and files.
- **Preview with Space.** Press Space again to return to the same spot in history. Use the arrow keys to browse clips while the preview is open. For a screenshot, press **⌘T** to read its text with Apple Vision on your Mac.
- **Paste as plain text.** CopyShelf strips rich text and HTML formatting when you paste text from history. Images and file references keep their formats. Drag a single clip directly into another app.
- **Keep favorites close.** Press **⌘P** to pin a clip. Reusing a clip moves it to the top. New copies push the oldest unpinned clips out first.

<details>
<summary><strong>Copy an image from Finder’s Quick Look</strong></summary>

Select an image in Finder, press **Space**, then press **⌘C**. Use **⌘V** in the destination. If you select text in the image, Finder handles that text selection.

With **Copy images from Finder previews** enabled, CopyShelf checks the preview against the selected file before reading the original image. If the file is slow to open or the preview cannot be identified, Finder handles the copy. CopyShelf also checks for Quick Look’s empty rich-text result.

For a blocked file in Downloads, Desktop, or Documents, open **Settings → General → Files & Folders**. Allow the relevant folder and try again. File access is separate from automatic paste permission.

</details>

## Shortcuts

Open **Settings → Key Guide**, click a shortcut, then press a key with **Control**, **Option**, or **Command**. You can include **Shift**. Changes take effect immediately and are saved on this Mac. Press **Esc** to cancel or click the reset arrow beside a changed shortcut to restore its default.

The two history shortcuts work across apps. A custom **Clipboard History** shortcut can open the shelf without automatic paste access. The default shortcut distinguishes left and right Shift. Recorded alternatives accept either Shift key. The other shortcuts apply inside the shelf, including separate keys for editing a clip and submitting the edit.

### Default shortcuts

| Key | Action |
| --- | --- |
| <kbd>Left Shift</kbd> + <kbd>⌘V</kbd> | Open history beside the pointer. Right Shift leaves the shortcut to the active app. |
| <kbd>⌃⌘V</kbd> | Open the classic menu in groups of ten, from 1–10 to 91–100 |
| <kbd>↑</kbd> <kbd>↓</kbd> | Move through clips |
| <kbd>←</kbd> <kbd>→</kbd> | Jump ten clips with an empty search, or browse one at a time in preview |
| <kbd>Tab</kbd> / <kbd>⇧Tab</kbd> | Cycle through filters |
| <kbd>Space</kbd> / <kbd>⌘Y</kbd> | Toggle preview. Use ⌘Y while typing a search |
| <kbd>⌘1</kbd>–<kbd>⌘9</kbd> | Choose a result directly. Hold ⌘ to see the numbers |
| <kbd>Return</kbd> / double-click | Use the selection |
| <kbd>⌘C</kbd> | Copy the selection to the clipboard |
| <kbd>⌘P</kbd> | Pin or unpin |
| <kbd>⌘J</kbd> | Add or remove a text clip in a combined paste |
| <kbd>⌘E</kbd> → <kbd>⌘Return</kbd> | Edit a copy, then use the edited text |
| <kbd>⌘T</kbd> | Switch between an image and recognized text |
| <kbd>⌘⌫</kbd> | Delete a clip |
| <kbd>⌘,</kbd> | Open Settings |
| <kbd>Esc</kbd> | Step back from editing, preview, search, or filters, then close |

Click the menu bar icon to open history. Right-click it to pause recording, open Settings, check for updates, or quit. If the icon is hidden, open the running app again from Applications.

## Privacy

CopyShelf stores history locally in `~/Library/Application Support/CopyShelf/history.plist`. The file is **unencrypted**. CopyShelf skips items marked concealed, transient, or autogenerated by the source app. Other sensitive text can enter history.

- Your saved [actions](#actions) stay on your Mac. If you run an Apple shortcut, its own steps determine what it shares.
- With Accessibility access and the default history shortcut, CopyShelf checks key-down events for **Left Shift + ⌘V**. The shortcut uses the key code and modifier flags. It does not read typed text or save keystrokes.
- Choose **Pause History** before copying sensitive information. Recording stays off across restarts until you choose **Resume History**. CopyShelf skips anything you copied while paused, even if it is still on the clipboard.
- You can disable source app recording and Quick Look image copying in Settings.
- History holds up to **100 clips** within **64 MiB**. A single copy can use up to **20 MiB**. Pins share the budget, with a limit of 99 pins and 44 MiB. **Clear History** keeps pins by default.
- File clips reference the original files. Moving or deleting a file can break its reference. CopyShelf checks for changes every 250 ms, so rapid successive copies can be missed.
- **Check for Updates** requests the latest release from GitHub. That request includes the app version and excludes clipboard contents.

## Build from source

CopyShelf uses Swift, AppKit, SwiftUI, and Apple Vision. It has no third-party dependencies. Install Apple's Command Line Tools with `xcode-select --install` if needed.

```sh
git clone https://github.com/RoySadaka/CopyShelf.git
cd CopyShelf
./test.sh
./build.sh
```

Quit any running copy before opening `build/CopyShelf.app`. To update your installed copy, quit CopyShelf, replace it in Applications, then reopen it. Your history and actions stay in Application Support.

<details>
<summary><strong>Contribute or package a release</strong></summary>

Include the macOS version, source app, destination app, and steps to reproduce a bug. Use sample clipboard contents in screenshots. Run `./test.sh` and `./build.sh`, then check the affected workflow in a native Mac app. Run `./test.sh --ui` on a Mac desktop to also check preview and scroll behavior with sample clips.

To regenerate the icon, run `swift scripts/icon.swift`. To package a release, update both version fields in `Info.plist` and run `./release.sh`. Publish the resulting universal DMG and SHA-256 checksum under the matching `vX.Y.Z` tag.

</details>

---

Built by [Roy Sadaka](https://github.com/RoySadaka) · [MIT license](LICENSE) · [Report an issue](https://github.com/RoySadaka/CopyShelf/issues)
