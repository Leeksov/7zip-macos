<p align="center"><a href="../README.md">Home</a> &nbsp;·&nbsp; <a href="guide.md">Guide</a> &nbsp;·&nbsp; <strong>Gallery</strong> &nbsp;·&nbsp; <a href="build.md">Build</a> &nbsp;·&nbsp; <a href="parity.md">Windows comparison</a> &nbsp;·&nbsp; <a href="verification.md">Tests</a></p>

# Screenshot gallery

[macOS 27 style](#macos-27-style) · [Browse](#browse) · [Archive dialogs](#archive-dialogs) · [Edit and inspect](#edit-and-inspect) · [Benchmark](#benchmark) · [Options](#options) · [Help](#offline-help)

The English views below were rendered with the app’s native macOS components using sample paths and data. Select an image to see it at full resolution.

## macOS 27 style

The optional [macOS 27 style](guide.md#appearance) uses a glass toolbar, a collapsible sidebar and interactive path segments. These sample windows show the same archive with both color schemes.

| Light | Dark |
| --- | --- |
| [![macOS 27 style in light mode](images/macos27-light.png)](images/macos27-light.png) | [![macOS 27 style in dark mode](images/macos27-dark.png)](images/macos27-dark.png) |

Press **F9** to browse the source archive alongside its extracted files.

[![Two panels with sidebar and path controls](images/macos27-dual.png)](images/macos27-dual.png)

| Create an archive | Extract files |
| --- | --- |
| [![Compression and encryption in dark mode](images/macos27-add.png)](images/macos27-add.png) | [![Destination and overwrite options](images/macos27-extract.png)](images/macos27-extract.png) |
| **Text editor** | **Benchmark** |
| [![Editing Swift source in dark mode](images/macos27-editor.png)](images/macos27-editor.png) | [![Two completed LZMA benchmark passes](images/macos27-benchmark.png)](images/macos27-benchmark.png) |

Open **Tools → Options → Settings** to switch layouts. The light, dark and system color choices work with either layout.

<p align="center"><a href="images/macos27-settings.png"><img alt="macOS 27 style toggle and appearance choices" width="600" src="images/macos27-settings.png"></a></p>

## Browse

The remaining screenshots show the classic layout, which is selected on first launch.

| Light | Dark |
| --- | --- |
| [![Classic light layout](images/overview-light.png)](images/overview-light.png) | [![Classic dark layout](images/overview-dark.png)](images/overview-dark.png) |

Press **F9** to work in two panels. Here the left side shows a source archive and the right side shows a local folder.

[![Archive and local folder in two panels](images/dual.png)](images/dual.png)

| Light appearance | Dark appearance |
| --- | --- |
| [![Source archive in light mode](images/light.png)](images/light.png) | [![Source archive in dark mode](images/dark.png)](images/dark.png) |

## Archive dialogs

| Create an archive | Extract files |
| --- | --- |
| [![Add to archive](images/add.png)](images/add.png) | [![Extract to a subfolder](images/extract.png)](images/extract.png) |
| Select the method, level, volume size and encryption. | Choose which paths to keep and how to handle duplicate names. |

### Windows self-extraction

The **Create SFX archive** option uses the bundled Windows launcher and changes the output extension to `.exe`. [How to distribute split volumes](guide.md#make-a-windows-self-extractor).

<p align="center"><a href="images/sfx.png"><img alt="Create SFX archive enabled" width="726" src="images/sfx.png"></a></p>

## Edit and inspect

Open the viewer with **F3** or the editor with **F4**. The toolbar provides encoding, hex display, search and line navigation.

[![Editing an English Markdown file in the built-in editor](images/editor.png)](images/editor.png)

| Copy to a folder or filename | Inspect an archive entry |
| --- | --- |
| [![Copy files](images/transfer.png)](images/transfer.png) | [![Properties and compression details](images/properties.png)](images/properties.png) |

### Last operation

**Tools → Last operation** shows the file count, input and output sizes, compression ratio and an exportable log.

<p align="center"><a href="images/log.png"><img alt="Completed compression log for Field Notes.7z" width="676" src="images/log.png"></a></p>

## Benchmark

Two real LZMA passes with a 384 KiB dictionary and two worker threads. Results depend on the machine. [How the benchmark works](verification.md#benchmark-implementation).

<p align="center"><a href="images/benchmark.png"><img alt="Compression and decompression ratings" width="720" src="images/benchmark.png"></a></p>

## Options

Choose **Tools → Options** to reach these six tabs.

| System associations | Finder integration |
| --- | --- |
| [![System](images/settings-system.png)](images/settings-system.png) | [![7-Zip](images/settings-7zip.png)](images/settings-7zip.png) |
| **Working directory** | **External applications** |
| [![Folders](images/settings-folders.png)](images/settings-folders.png) | [![Editor](images/settings-editor.png)](images/settings-editor.png) |
| **File manager** | **Language coverage** |
| [![Settings](images/settings-settings.png)](images/settings-settings.png) | [![Language](images/settings-language.png)](images/settings-language.png) |

## Offline help

Press **F1** to open the contents tree, index and search.

[![File Manager help topic with contents tree](images/help.png)](images/help.png)

[Back to the top](#screenshot-gallery) · [Quick start](guide.md)
