<p align="center"><a href="../README.md">Home</a> &nbsp;·&nbsp; <strong>Guide</strong> &nbsp;·&nbsp; <a href="gallery.md">Gallery</a> &nbsp;·&nbsp; <a href="build.md">Build</a> &nbsp;·&nbsp; <a href="parity.md">Windows comparison</a> &nbsp;·&nbsp; <a href="verification.md">Tests</a></p>

# Quick start

[Install](#install) · [Appearance](#appearance) · [Verify a download](#verify-a-download) · [Finder](#use-finder) · [Editing](#edit-a-file-in-an-archive) · [Shortcuts](#keyboard-shortcuts)

## Install

Choose one [release download](https://github.com/Leeksov/7zip-macos/releases/latest). Both packages contain the same universal application for macOS 14 and later.

| Package | Installation |
| --- | --- |
| **[DMG](https://github.com/Leeksov/7zip-macos/releases/latest/download/7-Zip-macOS.dmg)** | Open the disk image, drag **7-Zip** onto **Applications**, eject the image and launch the installed copy. |
| **[ZIP](https://github.com/Leeksov/7zip-macos/releases/latest/download/7-Zip-macOS.zip)** | Unpack the file and move the entire **7-Zip.app** bundle to Applications. |

> [!NOTE]
> The app has an ad hoc signature and has not been notarized by Apple. If macOS blocks the downloaded copy, you can [build the same source locally](build.md).

## Appearance

Open **Tools → Options → Settings** or press **Command + ,** and switch on **macOS 27 style**. The app previews the change immediately. Choose **Apply** to keep it or **OK** to save and close. **Cancel** restores the last applied design. The classic interface is the default.

The style switch is independent of **System default**, **Light** and **Dark**. Use the sidebar button to hide or show Places when the window is wide enough. Click an ancestor in the path to open it. Press **Command + L** to edit the path. Archive settings and your selection stay in place when you switch styles.

The new design uses native glass on supported systems and standard materials on older systems. It respects Reduce Transparency and Reduce Motion. [Compare the appearances](gallery.md#macos-27-style).

## Verify a download

Download the matching `.sha256` file from the [same release](https://github.com/Leeksov/7zip-macos/releases/latest). Keep it beside the downloaded file, without renaming either one. Open Terminal in that folder and run the relevant command.

```sh
# Disk image
shasum -a 256 -c 7-Zip-macOS.dmg.sha256

# ZIP
shasum -a 256 -c 7-Zip-macOS.zip.sha256
```

Look for `OK` beside the filename. A matching checksum shows that the file is identical to the published download. It does not provide Apple notarization.

## Use Finder

1. Open the installed app and choose **Tools → Options → 7-Zip**.
2. Click **Finder…** and enable the extension in macOS.
3. Choose the commands to display. Turn **Cascaded context menu** on to group them under **7-Zip**.
4. Right-click a file in Finder. Choose **Open archive**, **Extract Here** or **Test archive**.

Some items depend on the selection. If the submenu is missing, check that the installed copy is enabled. You can also use Finder’s **Services** menu. The **System** tab controls default file handlers separately.

[View the Finder settings](gallery.md#options)

## Create an encrypted archive

Select your files, click **Add** and choose **7z**. Enter and confirm a password. Enable **Encrypt file names** if you also want to hide the list of files. Click **OK**, then select the finished archive and click **Test**.

For ZIP creation, use printable ASCII characters. ZIP AES accepts up to 99 characters. For a Unicode password, choose 7z. The app does not save archive passwords in the dialog history.

## Extract files

Open an archive and select files or folders. Click **Extract**, choose the destination and review **Overwrite mode**. Use **Full pathnames** to preserve the folder structure. With **No pathnames**, entries from different folders may share a name.

To unpack separate archives into separate folders, select them together. A final `*` in the destination stands for the individual archive name. The app tests the selected entries before writing, so large extractions require an additional pass.

## Edit a file in an archive

- **F3** opens the viewer. **F4** opens the editor. Save the document to update its archive.
- To use a different local file, choose **File → Replace file**. The selected entry keeps its original name and location.
- To move a file between archives, press **F9**, open the destination in the other panel and press **F6**. The app verifies the copied data before asking whether to remove the source.
- When leaving a changed nested archive, confirm the update to its parent. If an update fails, check **Tools → Recover unsaved edits** before quitting.

[View the editor and archive properties](gallery.md#edit-and-inspect)

## Make a Windows self-extractor

Click **Add**, choose **7z** and check **Create SFX archive**. The original 7-Zip module is included. For a single `.exe`, leave the volume field empty. For a split archive, distribute the launcher and **all** its parts together.

```text
Photos.exe
Photos.7z.001
Photos.7z.002
Photos.7z.003
```

The launcher runs on Windows. On macOS, open the first numbered part. [View the SFX dialog](gallery.md#windows-self-extraction).

## Keyboard shortcuts

| Action | Keys |
| --- | --- |
| Open, go up | Return, Backspace |
| Rename, view, edit | F2, F3, F4 |
| Copy, move, create folder | F5, F6, F7 |
| Toggle two panels | F9 |
| Focus the address bar, complete a path | Command + L, Tab |
| Focus the left or right address bar | Option + F1 or F2 |
| Mirror location or open a subfolder in the other panel | Option + Up or Option + Left / Right |
| Create file, copy here, move here | Shift + F4, F5 or F6 |
| Copy names, edit a portable comment | Control + C, Control + Z |
| Copy, cut, paste files | Command + C, X or V |
| Change view | Control + 1 through 4 |
| Sort by name, type, time, size, or reset | Control + F3 through F7 |
| Assign or recall a favorite | Option + Shift + digit, Option + digit |

On some Mac keyboards, hold **Fn** or the Globe key to send a function key. Use **F1** for offline help. For command-line examples, see [Launch from a terminal](build.md#launch-from-a-terminal).
