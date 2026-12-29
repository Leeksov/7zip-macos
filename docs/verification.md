<p align="center"><a href="../README.md">Home</a> &nbsp;·&nbsp; <a href="guide.md">Guide</a> &nbsp;·&nbsp; <a href="gallery.md">Gallery</a> &nbsp;·&nbsp; <a href="build.md">Build</a> &nbsp;·&nbsp; <a href="parity.md">Windows comparison</a> &nbsp;·&nbsp; <strong>Tests</strong></p>

# Verification and platform notes

[Test suites](#reproduce-the-checks) · [Passwords](#password-and-replacement-tests) · [Recovery](#conflicts-transfer-and-recovery) · [Benchmark](#benchmark-implementation) · [Limitations](#platform-differences)

The DMG and ZIP contain the same universal application. The [appearance tests](../Tests/AppearanceTests.swift) check live switching and persistence. The listing and scrolling suites run in both the classic layout and [macOS 27 style](gallery.md#macos-27-style). [See the packaging checks](#disk-image).

## Disk image

The [packaging script](../packaging/package.sh) checks the source signature, verifies the image, mounts it read-only and validates the app signature and Applications shortcut. It compares the app executable, bundled engine, Finder extension and Windows SFX module with their originals. See [the build guide](build.md#package-a-disk-image) to repeat the process.

## Reproduce the checks

Build with `./build.sh` first. The tests use the executable bundled in the app. To point them at another build, set `SEVENZIP_ENGINE` to an absolute path to its `Contents/MacOS/7zz`. Run the following in a logged-in macOS session.

| Command | Coverage | Local result on Apple Silicon |
| --- | --- | --- |
| `./Tests/test.sh` | Compression settings, Unicode names, encryption, overwrite rules, volumes, checksums, damaged input, archive updates and cancellation | 99 passed |
| `./Tests/actions.sh` | File manager operations, hidden files, multi-folder selections, digest values, file URL pasteboards, navigation failures, drag promises, conflicts and transfers | 44 passed |
| `./Tests/Finder.sh` | Finder Sync menu construction and selectors, URL routing, cascaded and flat menus, format selection and email attachments | 31 routes, 200 suffixes |
| `./Tests/Overwrite.sh` | Plain ZIP, AES ZIP and both 7z header modes with single-character passwords, skip, replace, rename, pause and cancellation | 32 passed |
| `./Tests/Editor.sh` | Text encodings, save conflicts, paging, byte boundaries and hex view | Passed |
| `./Tests/Volumes.sh` | Numbered and alphabetic suffixes, missing parts, existing outputs and rollover | Passed |
| `./Tests/Appearance.sh` | Switch interfaces while a window is open, keep the selected entry, preview, apply and cancel in a private settings domain | Passed |
| `./Tests/Listing.sh` | Metadata values, background sorting, selection and column visibility | Passed |
| `./Tests/Clipboard.sh` | Private pasteboard, local cut, archive copy, stale files and cross-folder insertion | Passed |
| `./Tests/Members.sh` | Diff and hashes inside ZIP and encrypted 7z, path and link handling | Passed |
| `./Tests/Sidecar.sh` | Quoted names, UTF-8 comments, conflicts, symlinks and metadata retention | Passed |
| `./Tests/Dialog.sh` | 7z codecs, XZ blocks, unequal volume sizes, timestamp options and hash files | Passed |
| `./Tests/Memory.sh` | Memory limit decisions, repeats, skip, cancellation and persistence | Passed |
| `./Tests/Prompts.sh` | Real replacement prompt parsing, input and output metadata, malformed replies | Passed |
| `./Tests/Progress.sh` | Timings, ratios, pause intervals and incremental benchmark results | Passed |
| `./Tests/SFX.sh` | Bundled launcher verification, output names, four codecs, two encryption modes, wrong passwords and damaged data | 12 round trips |
| `./Tests/SplitSFX.sh` | Windows volume naming, unequal part sizes, encrypted data, missing parts, collisions and cancellation | Passed |
| `./Tests/BenchCore.sh` | All 29 settings, exact 384 and 1,536 KiB data blocks, frequency callbacks and console compatibility | Passed |
| `./Tests/Benchmark.sh` | Real 384 KiB two-pass run, stop and restart, aggregation, display units and log retention | Passed |
| `./Tests/Mutation.sh` | Transactional rename and delete in four formats, with encrypted ZIP and 7z variants | 8 passed |
| `./Tests/TreeTransfer.sh` | Directory merge, cancellation, aliases, conflict policies, skipped items and concurrent changes | Passed |
| `./Tests/Refresh.sh` | Wheel interpolation, total distance and idle behavior with a visible 10,000-row list | Requires a visible window; see notes below |

Set `SEVENZIP_REQUIRE_BUNDLED=1` for the two SFX suites to require the module in the built app. The suites overlap. The menu test creates a real AppKit menu with an injected selection and delivery callback. It invokes the selectors and checks their requests. Separate tests exercise the host and the bundled engine. In test builds, email composition is disabled and the generated attachments are inspected instead. The tests do not send mail, change default applications or drive the Finder desktop.

A separate local integration check registered the app, verified that Finder connected to the extension, opened a ZIP through the URL handler and called **Extract Here** through macOS Services. The extracted bytes matched the original. The service operates on the supplied file paths without enumerating their containing folders. macOS can still request access to a protected source or destination. The placement and visibility of the contextual submenu in a live right-click session were not visually verified.

The scroll benchmark measures changes to the clip view position. A Preview 4 measurement with 10,000 rows on a 120 Hz ProMotion display recorded 119.6 updates per second over 2.57 seconds. The median interval was 8.35 ms and the 95th percentile was 10.53 ms. Actual frame presentation depends on the compositor, display, power settings and workload. Native trackpad momentum remains under AppKit control. The wheel display link stops at rest and respects Reduce Motion.

### Password and replacement tests

Use `./Tests/test.sh --passwords` for the encrypted extraction subset or `./Tests/update.sh` for the replacement subset. Password tests include ZipCrypto, ZIP AES-128/192/256, an independent Info-ZIP sample, and 7z with both visible and encrypted headers. For each variant the suite exercises a whole archive, a folder, and a single file without paths, with absent, incorrect and correct passwords. It checks bytes, filenames and the absence of partial files from failed attempts.

The bridge preflights selected records before extraction. This costs an additional pass over the compressed data. In-archive replacements, renames and deletions use a staged copy and require enough free space for both the new archive and the inputs. The app only replaces the original after testing the result. A file copy already in progress may finish before a cancellation takes effect.

### Conflicts, transfer and recovery

The extraction dialog defaults to asking before overwrite. Its answers are passed to the bundled 7-Zip console through a dedicated input channel. Detection depends on the console prompts in version 26.06. The automated checks answer prompts programmatically. Archive views with duplicate names and forced parser views are read-only to avoid updating ambiguous entries. The Move command asks for confirmation before removing entries from an archive.

Alphabetic volumes can be combined from a first part such as `.aa` or `.aaa`. Missing intermediate parts are rejected. A missing final volume cannot always be inferred without an independent inventory. Passwords and destructive compression switches are excluded from saved dialog settings.

### Benchmark implementation

The bundled helper has an opt-in macOS reporting mode. It calls upstream `Bench` using the selected dictionary size in KiB, sends live encode/decode results to Swift, and computes ratings with the upstream routines. An initial query obtains defaults and estimates memory for the selected settings. The app refuses to start a run whose estimate exceeds its safety threshold. The 4 GiB option is tested as a configuration, without allocating a 4 GiB dictionary in CI. The normal `7zz b` command still produces the standard console report.

## Platform differences

- The macOS interface follows the classic Windows file manager. Window buttons, application associations, file open panels, trash, sharing and Finder extension management use macOS APIs. The app registers as an alternate viewer for 200 suffixes. These are filename hints, not 200 distinct archive formats.
- Finder controls where the extension appears. Settings can hide individual commands. Some commands only apply to a single file or to items in one folder. Writing via the extension's URL handler can require confirmation. Email actions prepare a draft in the configured mail client.
- macOS does not provide the Windows registry, 32-bit Explorer integration, NTFS alternate stream handling or Zone.Identifier propagation through this port. Extended Attributes supports inspection and export of macOS metadata. File associations apply to the current user. Support for large memory pages depends on the platform and the engine.
- The app carries an unmodified Windows GUI stub as data. The build and the Add dialog verify its SHA-256 digest. The macOS tests compare the module and extracted contents byte for byte. For trusted branch builds, a separate Windows job verifies the launcher digest, runs the self-extractors produced on macOS and checks the contents of all 12 individual archives and both multipart sets. Pull requests skip this Windows execution step. For split SFX, distribute every volume with the matching launcher. The app disables deleting inputs during split SFX creation.
- RAR is read-only. Single-stream compressors accept one input file. ZIP creation accepts printable ASCII passwords, with a 99-character AES limit. Use 7z for Unicode passwords. The built-in editor accepts text up to 16 MiB in UTF-8, UTF-16LE, UTF-16BE, Windows-1251 and Windows-1252. Larger files open read-only, with search limited to the current page. Binary files have a hex viewer.
- Sorting counts immediate children in local directories. Dragging out of an archive uses macOS file promises in all four views. The tests verify exported contents without simulating a drag in Finder. Symbolic links are excluded from this export path. The offline manual is written for this port. The language page measures the original catalogs. Port-specific strings can fall back to English, and some scripts need an appropriate font.
- Both executable architectures were built and checked. Local runtime tests were performed on Apple Silicon. See the [CI history](https://github.com/Leeksov/7zip-macos/actions/workflows/build.yml) for hosted builds. The preview has not been tested on every macOS version, every archive variant, or every Windows interaction.

## Development

[Build and package](build.md) · [Source map](build.md#source-map) · [Contribution guide](../CONTRIBUTING.md)
