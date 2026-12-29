<h1 align="center">
  <img src="docs/artwork/header.svg" width="100%" alt="7-Zip for macOS — Archive manager for Apple silicon and Intel, macOS 14 or later">
</h1>

<p align="center">
  <a href="https://github.com/Leeksov/7zip-macos/releases/latest/download/7-Zip-macOS.dmg"><img src="docs/artwork/download.svg" width="176" alt="Download DMG"></a>
  &nbsp;
  <a href="https://github.com/Leeksov/7zip-macos/releases/latest/download/7-Zip-macOS.zip"><img src="docs/artwork/zip.svg" width="152" alt="Download ZIP"></a>
</p>

<p align="center">
  <a href="https://github.com/Leeksov/7zip-macos/releases/latest">Release notes &amp; checksums</a> ·
  <a href="docs/guide.md">Quick start</a> ·
  <a href="docs/gallery.md">Screenshots</a> ·
  <a href="docs/build.md">Build from source</a> ·
  <a href="docs/parity.md">Windows comparison</a>
</p>

**7-Zip for macOS** is an independent port of the classic [7-Zip File Manager](https://www.7-zip.org/). Browse nested archives, edit a file in place or unpack a selection directly from Finder. The app includes the 7-Zip 26.06 engine and works offline.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/macos27-dark.png">
  <img src="docs/images/macos27-light.png" width="100%" alt="7-Zip browsing a source archive with README.md selected. The toolbar provides Add, Extract, Test, Copy, Move, Delete and Info.">
</picture>

The screenshots show the optional [macOS 27 style](docs/guide.md#appearance). Open **Tools → Options → Settings**, enable **macOS 27 style** and click **Apply**. The classic layout remains the default.

## Install

1. Open the **[DMG](https://github.com/Leeksov/7zip-macos/releases/latest/download/7-Zip-macOS.dmg)** and drag **7-Zip** to **Applications**. If you prefer the [ZIP](https://github.com/Leeksov/7zip-macos/releases/latest/download/7-Zip-macOS.zip), unpack it and move the app there.
2. Launch **7-Zip** from Applications. No Homebrew installation is required.
3. For the Finder menu, open **Tools → Options → 7-Zip → Finder…** and enable the extension in macOS. You can choose which commands to show.

> [!IMPORTANT]
> The app is signed ad hoc and has not been notarized by Apple. macOS may block a downloaded copy. You can [verify the download](docs/guide.md#verify-a-download) or [build it locally](docs/build.md).

## What you can do

| Task | Where to start |
| --- | --- |
| **Create an archive** | Click **Add**. Choose 7z, ZIP, TAR, WIM, XZ, GZip or BZip2. Set compression, volume size and encryption where supported. |
| **Unpack a selection** | Open an archive, select the entries and click **Extract**. RAR is supported for reading. |
| **Update a file** | Use **F3** to view, **F4** to edit or **File → Replace file** to substitute another file. The app tests the updated archive before replacing the original. |
| **Share with Windows users** | Choose **7z → Create SFX archive**. The Windows self-extractor is included. [See the SFX guide](docs/guide.md#make-a-windows-self-extractor). |
| **Check an archive** | Use **Test** to check integrity or **File → Calculate checksum** for hashes. Run **Tools → Benchmark** to measure LZMA performance. |

### Two panels, one window

Press **F9** to put a folder and an archive side by side. Select a file and press **F5** to copy it to the other panel. **Option + Up** opens the same location on both sides.

[![Archive and local folder in two panels](docs/images/macos27-dual.png)](docs/gallery.md#macos-27-style)

| Create and encrypt | Extract and resolve conflicts |
| :---: | :---: |
| [![Compression options](docs/images/macos27-add.png)](docs/guide.md#create-an-encrypted-archive) | [![Extraction options](docs/images/macos27-extract.png)](docs/guide.md#extract-files) |

Choose from **93 language catalogs**, four views and light, dark or system appearance. Press **F1** for offline help.

**[Explore the gallery →](docs/gallery.md)** &nbsp; · &nbsp; [Keyboard shortcuts](docs/guide.md#keyboard-shortcuts) &nbsp; · &nbsp; [Platform differences](docs/verification.md#platform-differences)

## Development

[![Build and test](https://github.com/Leeksov/7zip-macos/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/Leeksov/7zip-macos/actions/workflows/build.yml)

The interface uses **SwiftUI and AppKit**. A C++ bridge runs the bundled `7zz` helper. The Finder extension is a separate sandboxed target.

```sh
git clone https://github.com/Leeksov/7zip-macos.git
cd 7zip-macos
./build.sh
open ../7-Zip.app
```

[Source map and packaging](docs/build.md) · [Test suites](docs/verification.md) · [Contributing](CONTRIBUTING.md) · [Report a problem](https://github.com/Leeksov/7zip-macos/issues/new/choose)

## Credits and licensing

The original 7-Zip engine, artwork and language resources are by Igor Pavlov and the 7-Zip contributors. This project is based on [7-Zip 26.06](https://github.com/ip7z/7zip/tree/d3296e39e1f1f92c7b41c0c3848e65640428d42d).

[License terms](DOC/License.txt) · [GNU LGPL](DOC/copying.txt) · [unRAR restriction](DOC/unRarLicense.txt) · [SFX notice](Mac/SFX/SFX-NOTICE.txt) · [Translators](Mac/Languages/CREDITS.txt)
