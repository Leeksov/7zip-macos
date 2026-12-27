<div align="center">

# 7-Zip for macOS

**The familiar two-panel file manager, built with SwiftUI and the 7-Zip C++ engine.**

[![macOS build](https://github.com/Leeksov/7zip-macos/actions/workflows/build.yml/badge.svg)](https://github.com/Leeksov/7zip-macos/actions/workflows/build.yml)
![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-31363d)
![Architecture](https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-Universal-007aff)
![Engine](https://img.shields.io/badge/7--Zip-26.06-168347)

[**Download the preview**](https://github.com/Leeksov/7zip-macos/releases/tag/v26.06-mac.3) · [Build from source](#build-from-source) · [Screenshots](docs/gallery.md) · [Windows comparison](docs/parity.md) · [Tests and limitations](docs/verification.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/dark.png">
  <img alt="7-Zip browsing Swift and C++ source files inside a ZIP archive" src="docs/images/light.png" width="100%">
</picture>

</div>

This is an independent port of the [7-Zip](https://www.7-zip.org/) file manager. The app bundles its own universal `7zz` executable. No Homebrew installation or background server is required.

## New in Preview 3

Browse folders with path completion and restore your panels at launch. Compare archive members side by side or calculate their checksums without a manual extraction step. New archive columns show the codec, block number, host system and encryption status when available. Choose UTC or local time with up to nine fractional digits.

Copy files through the macOS clipboard and edit portable `descript.ion` comments. Create unequal archive volumes, select Deflate or Deflate64 for 7z, and export SHA manifests. Review the most recent operation under **Tools → Last operation**.

[Read the Windows feature comparison](docs/parity.md) · [Release notes](https://github.com/Leeksov/7zip-macos/releases/tag/v26.06-mac.3)

## Work with archives

- **Browse and edit in place.** Open a ZIP, enter a subfolder, select a file and choose **File → Replace file**. The app tests the updated copy before replacing the original. F3 opens the viewer and F4 opens the editor.
- **Create and extract.** Write 7z, ZIP, TAR, WIM, XZ, GZip and BZip2. Choose a method, dictionary, thread count, volume size and encryption where supported. Read other formats supported by the bundled engine, including RAR.
- **Use Finder.** Open archives, extract here or to a folder, create 7z or ZIP files, prepare an email draft, and compute or verify checksums. Customize the menu under **Tools → Options → 7-Zip**.
- **Make it yours.** Choose light, dark or system appearance. Switch between 93 language catalogs, four file views and one or two panels. Press F1 for searchable offline help.

![The source archive on the left and a local assets folder on the right](docs/images/dual.png)

<table>
<tr><td width="55%"><img alt="Compression options, volumes and encryption" src="docs/images/add.png"></td><td><img alt="Extraction destination, passwords and overwrite options" src="docs/images/extract.png"></td></tr>
</table>

## Install

1. Download the [universal preview](https://github.com/Leeksov/7zip-macos/releases/tag/v26.06-mac.3), unpack it and move **7-Zip.app** to Applications.
2. Launch the app. To enable contextual commands, use **Tools → Options → 7-Zip → Finder…** and enable the extension in macOS.
3. Right-click a file in Finder. The **7-Zip** submenu depends on your selection and the options you enabled. Five commands are also registered as macOS Services.

The preview is signed ad hoc and has not been notarized by Apple. macOS may block a downloaded copy. You can build locally from the same source. The app does not automatically change default file associations.

## Build from source

On a Mac with a recent Xcode toolchain and macOS SDK, run the following commands.

```sh
git clone https://github.com/Leeksov/7zip-macos.git
cd 7zip-macos
./build.sh
open ../7-Zip.app
```

The build produces a universal app for macOS 14 or later. To choose another destination, set `APP_PATH` to an absolute path ending in `.app`. The app and its extension must stay together.

## Launch from a terminal

Pass a folder or archive to the graphical app. An optional `-t` switch selects a format. The commands `a` and `x` bring up dialogs. Use `t` to test, `h` to calculate hashes or `b` to benchmark. For unattended work use the separate `7zz` executable.

```sh
app="/Applications/7-Zip.app/Contents/MacOS"
"$app/SevenZip" "$HOME/Downloads/example.zip" -tzip
"$app/SevenZip" x "$HOME/Downloads/example.zip"
"$app/7zz" t "$HOME/Downloads/example.zip"
```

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

Some keyboards require Fn for function keys. See [the gallery](docs/gallery.md) and [verification notes](docs/verification.md) for additional options and platform differences.

## Source and credits

The original 7-Zip engine, artwork and language resources are by Igor Pavlov and the 7-Zip contributors. The engine is vendored at [upstream revision d3296e3](https://github.com/ip7z/7zip/tree/d3296e39e1f1f92c7b41c0c3848e65640428d42d). The port lives in [Mac](Mac) and [FinderExtension](FinderExtension). See the [license terms](DOC/License.txt), [LGPL](DOC/copying.txt), [unRAR restriction](DOC/unRarLicense.txt) and [translator credits](Mac/Languages/CREDITS.txt).
