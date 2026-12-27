# Verification and platform notes

## Reproduce the checks

Build with `./build.sh` first. The tests use the executable bundled in the app. To point them at another build, set `SEVENZIP_ENGINE` to an absolute path to its `Contents/MacOS/7zz`. Run the following in a logged-in macOS session.

| Command | Coverage | Local result on Apple Silicon |
| --- | --- | --- |
| `./Tests/test.sh` | Compression settings, Unicode names, encryption, overwrite rules, volumes, checksums, damaged input, archive updates and cancellation | 98 passed |
| `./Tests/actions.sh` | File manager operations, hidden files, multi-folder selections, digest values, file URL pasteboards and navigation failures | 29 passed |
| `./Tests/Finder.sh` | Finder Sync menu construction and selectors, URL routing, cascaded and flat menus, format selection and email attachments | 31 routes, 200 suffixes |
| `./Tests/Refresh.sh` | Wheel interpolation, total distance and idle behavior with a visible 10,000-row list | 120.0 position updates/s on a 120 Hz display |

The suites overlap. The menu test creates a real AppKit menu with an injected selection and delivery callback. It invokes the selectors and checks their requests. Separate tests exercise the host and the bundled engine. In test builds, email composition is disabled and the generated attachments are inspected instead. The tests do not send mail, change default applications or drive the Finder desktop.

A separate local integration check registered the app, verified that Finder connected to the extension, opened a ZIP through the URL handler and called **Extract Here** through macOS Services. The extracted bytes matched the original. The placement and visibility of the contextual submenu in a live right-click session were not visually verified.

The scroll benchmark measures changes to the clip view position. One 2.60-second measurement on ProMotion gave an 8.35 ms median and a 10.02 ms 95th percentile between updates. Actual frame presentation depends on the compositor, display, power settings and workload. Native trackpad momentum remains under AppKit control. The wheel display link stops at rest and respects Reduce Motion.

### Password and replacement tests

Use `./Tests/test.sh --passwords` for the encrypted extraction subset or `./Tests/update.sh` for the replacement subset. Password tests include ZipCrypto, ZIP AES-128/192/256, an independent Info-ZIP sample, and 7z with both visible and encrypted headers. For each variant the suite exercises a whole archive, a folder, and a single file without paths, with absent, incorrect and correct passwords. It checks bytes, filenames and the absence of partial files from failed attempts.

The bridge preflights selected records before extraction. This costs an additional pass over the compressed data. Direct in-archive replacements use a staged copy and require enough free space for both the new archive and the inputs. The app only replaces the original after testing the result. A file copy already in progress may finish before a cancellation takes effect.

## Platform differences

- The macOS interface follows the classic Windows file manager. Window buttons, application associations, file open panels, trash, sharing and Finder extension management use macOS APIs. The app registers as an alternate viewer for 200 suffixes. These are filename hints, not 200 distinct archive formats.
- Finder controls where the extension appears. Settings can hide individual commands. Some commands only apply to a single file or to items in one folder. Writing via the extension's URL handler can require confirmation. Email actions prepare a draft in the configured mail client.
- macOS does not provide the Windows registry, 32-bit Explorer integration, NTFS alternate stream handling or Zone.Identifier propagation through this port. Extended Attributes supports inspection and export of macOS metadata. File associations apply to the current user. Support for large memory pages depends on the platform and the engine.
- Windows self-extracting archives require an original, trusted `7z.sfx` module chosen by the user. No Windows executable is bundled. Four SFX variants were created with the 26.06 module and verified as archives. The Windows executables were not launched.
- RAR is read-only. Single-stream compressors accept one input file. ZIP creation accepts printable ASCII passwords, with a 99-character AES limit. Use 7z for Unicode passwords. The built-in text editor handles UTF-8 input up to 2 MiB. Larger and binary files have a paged hex viewer.
- Additional local metadata columns are display-only. Directory child counts cover immediate children. The offline manual is written for this port. The language page measures the original catalogs. Port-specific strings can fall back to English, and some scripts need an appropriate font.
- Both executable architectures were built and checked. Runtime tests were performed on Apple Silicon. The preview has not been tested on every macOS version, every archive variant, or every Windows interaction.

## Development

The port includes upstream 7-Zip 26.06 sources under `Asm`, `C`, `CPP` and `DOC`. The app uses a bundled helper and a C++ bridge that launches it without a shell. The SwiftUI views live in `Mac`. `FinderExtension` is a separate sandboxed target. To regenerate the 93 catalogs after changing language sources, run `python3 Mac/Languages/Source/generate.py`. The checked-in catalogs let users build without Python.

[Project home](../README.md) · [Screenshots](gallery.md)
