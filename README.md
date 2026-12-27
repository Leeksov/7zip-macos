<div align="center">

# 7-Zip for macOS

**The familiar two-panel file manager, built with SwiftUI and the 7-Zip C++ engine.**

[![macOS build](https://github.com/Leeksov/7zip-macos/actions/workflows/build.yml/badge.svg)](https://github.com/Leeksov/7zip-macos/actions/workflows/build.yml)
![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-31363d)
![Architecture](https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-Universal-007aff)
![Engine](https://img.shields.io/badge/7--Zip-26.06-168347)

[**Download the preview**](https://github.com/Leeksov/7zip-macos/releases/tag/v26.06-mac.4) · [Build from source](#build-from-source) · [Screenshots](docs/gallery.md) · [Windows comparison](docs/parity.md) · [Tests and limitations](docs/verification.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/dark.png">
  <img alt="7-Zip browsing Swift and C++ source files inside a ZIP archive" src="docs/images/light.png" width="100%">
</picture>

</div>

This is an independent port of the [7-Zip](https://www.7-zip.org/) file manager. The app bundles its own universal `7zz` executable. No Homebrew installation or background server is required.

## New in Preview 4

**Create a Windows self-extracting archive.** Select your files, click **Add**, choose **7z** and check **Create SFX archive**. The app supplies the original 7-Zip 26.06 module automatically and changes the destination to `.exe`. For a multipart archive, keep the launcher and every `.7z.001`, `.7z.002` and subsequent part together. On macOS, open the first volume.

**Run the original LZMA benchmark.** Choose **Tools → Benchmark**. The app calls the same C++ benchmark entry point as the Windows dialog, with 29 dictionary choices from 256 KiB through 4 GiB. See live compression and decompression results, CPU usage, estimated memory, frequency measurements and total GIPS. The example below uses two real passes with a 384 KiB dictionary.

<p align="center"><img width="690" src="docs/images/benchmark.png" alt="7-Zip LZMA benchmark with a 384 KiB dictionary, two CPU threads and two completed passes"></p>

Folder drops work in every file view. Copy files from one open archive into a folder in another. Merge existing local folders, review file conflicts and recover unsaved edits before quitting.

[Windows feature comparison](docs/parity.md) · [Release notes](https://github.com/Leeksov/7zip-macos/releases/tag/v26.06-mac.4)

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

1. Download the [universal preview](https://github.com/Leeksov/7zip-macos/releases/tag/v26.06-mac.4), unpack it and move **7-Zip.app** to Applications.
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

The original 7-Zip engine, artwork and language resources are by Igor Pavlov and the 7-Zip contributors. The engine is based on [upstream revision d3296e3](https://github.com/ip7z/7zip/tree/d3296e39e1f1f92c7b41c0c3848e65640428d42d). The port lives in [Mac](Mac) and [FinderExtension](FinderExtension). The opt-in [benchmark bridge](CPP/7zip/UI/Console/BenchCon.cpp) leaves ordinary console runs unchanged. See [the Windows module notice](Mac/SFX/SFX-NOTICE.txt) for the origin and checksum of the bundled self-extractor. See the [license terms](DOC/License.txt), [LGPL](DOC/copying.txt), [unRAR restriction](DOC/unRarLicense.txt) and [translator credits](Mac/Languages/CREDITS.txt).
