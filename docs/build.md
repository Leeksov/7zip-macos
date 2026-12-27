<p align="center"><a href="../README.md">Home</a> &nbsp;·&nbsp; <a href="guide.md">Guide</a> &nbsp;·&nbsp; <a href="gallery.md">Gallery</a> &nbsp;·&nbsp; <strong>Build</strong> &nbsp;·&nbsp; <a href="parity.md">Windows comparison</a> &nbsp;·&nbsp; <a href="verification.md">Tests</a></p>

# Build and package

[Compile](#build-from-source) · [Command line](#launch-from-a-terminal) · [DMG](#package-a-disk-image) · [Source map](#source-map)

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

## Package a disk image

The disk image is optional. The packaging script reads the signed app, lays out the Finder window, adds an Applications shortcut and verifies the mounted result. The application does not need Python or dmgbuild at runtime.

The release packaging was tested with Python 3.13 and dmgbuild 2.0.0. From the repository root, after running `./build.sh`, use the following commands.

```sh
python3.13 -m venv .build/packaging
source .build/packaging/bin/activate
python -m pip install dmgbuild==2.0.0
./packaging/package.sh
deactivate
```

By default, the script writes `../7-Zip-macOS.dmg` and `../7-Zip-macOS.dmg.sha256`. Set `DIST_DIR` to change the output directory. Set `APP_PATH` to the absolute path of a bundle named `7-Zip.app` to package a different build.

To create the ZIP and its checksum, start at the repository root.

```sh
cd ..
ditto -c -k --norsrc --keepParent 7-Zip.app 7-Zip-macOS.zip
shasum -a 256 7-Zip-macOS.zip > 7-Zip-macOS.zip.sha256
```

## Source map

| Location | Responsibility |
| --- | --- |
| [Mac](../Mac) | SwiftUI views, AppKit controls, archive operations and the C++ process bridge |
| [FinderExtension](../FinderExtension) | Finder Sync menus and URL routing |
| [CPP](../CPP), [C](../C), [Asm](../Asm) | 7-Zip 26.06 sources and the [benchmark callback bridge](../CPP/7zip/UI/Console/BenchCon.cpp) |
| [Mac/SFX](../Mac/SFX) | Windows decompression module, provenance and pinned checksum |
| [Mac/Languages](../Mac/Languages) | 93 catalogs, upstream language files and the generator |
| [Tests](../Tests) | Archive, Finder, UI component, benchmark and Windows self-extraction checks |
| [packaging](../packaging) | Finder disk image layout and verification script |
| [DOC](../DOC) | Original 7-Zip documentation and license information |

After editing language sources, run `python3 Mac/Languages/Source/generate.py`. The generated catalogs are checked in, so building the app does not require the generator.

[Run the tests](verification.md) · [Contribution guide](../CONTRIBUTING.md)
