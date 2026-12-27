<p align="center"><a href="../README.md">Home</a> &nbsp;·&nbsp; <a href="guide.md">Guide</a> &nbsp;·&nbsp; <a href="gallery.md">Gallery</a> &nbsp;·&nbsp; <a href="build.md">Build</a> &nbsp;·&nbsp; <strong>Windows comparison</strong> &nbsp;·&nbsp; <a href="verification.md">Tests</a></p>

# Windows feature comparison

[File manager](#file-manager) · [Keyboard](#keyboard-and-commands-outside-the-menu) · [Archives](#archive-operations-and-tools) · [Options and Finder](#options-and-finder)

The reference is the desktop file manager in [7-Zip 26.06](https://github.com/ip7z/7zip/tree/d3296e39e1f1f92c7b41c0c3848e65640428d42d). The main inventory comes from [resource.rc](../CPP/7zip/UI/FileManager/resource.rc), the command dispatcher in [MyLoadMenu.cpp](../CPP/7zip/UI/FileManager/MyLoadMenu.cpp) and shortcuts in [PanelKey.cpp](../CPP/7zip/UI/FileManager/PanelKey.cpp). Windows CE-only controls, commented-out commands and third-party extensions are outside this comparison.

| Status | Features | Meaning |
| --- | ---: | --- |
| ✅ Supported | 10 | The primary operation is available. |
| ◐ Partial | 13 | Behavior or scope differs from the Windows implementation. |
| ◆ Platform | 7 | macOS uses a different facility or has no direct equivalent. |

Expand a feature to see how it works and inspect the corresponding Windows source. The [verification notes](verification.md) describe what was tested.

## File manager

The macOS entry points are [Main.swift](../Mac/Main.swift), [Panel.swift](../Mac/Panel.swift) and [ClassicMenus.swift](../Mac/ClassicMenus.swift).

<details>
<summary>✅ &nbsp; <strong>Toolbar</strong> &nbsp; · &nbsp; Supported</summary>

Add, Extract, Test, Copy, Move, Delete and Info. Both button groups, two icon sizes and labels are configurable.

Windows source &nbsp; [`App.cpp`](../CPP/7zip/UI/FileManager/App.cpp)

</details>

<details>
<summary>✅ &nbsp; <strong>Open and Open Inside</strong> &nbsp; · &nbsp; Supported</summary>

Browse archives and nested archives. Automatic, explicit format and parser views are available.

Windows source &nbsp; [`PanelItemOpen.cpp`](../CPP/7zip/UI/FileManager/PanelItemOpen.cpp)

</details>

<details>
<summary>◐ &nbsp; <strong>Open Outside, View, Edit and Diff</strong> &nbsp; · &nbsp; Partial</summary>

View, edit and compare files. Opening a document extracted to a temporary location is distinct from editing it and saving it back. macOS uses Launch Services. Open Outside asks before launching an archived document and uses a temporary copy without automatic write-back. Some file types are excluded. Windows process tracking differs.

Windows source &nbsp; [`PanelItemOpen.cpp`](../CPP/7zip/UI/FileManager/PanelItemOpen.cpp)

</details>

<details>
<summary>◐ &nbsp; <strong>Rename, Create Folder, Create File, Delete</strong> &nbsp; · &nbsp; Partial</summary>

Works on disk and in writable archive formats. Duplicate names and forced parser views restrict archive changes. Edits including rename and delete are staged and tested. Local deletion uses Trash by default. Permanent deletion requires explicit confirmation.

Windows source &nbsp; [`PanelOperations.cpp`](../CPP/7zip/UI/FileManager/PanelOperations.cpp)

</details>

<details>
<summary>◐ &nbsp; <strong>Copy To and Move To</strong> &nbsp; · &nbsp; Partial</summary>

Includes folder merges, file-level conflict choices, two-panel transfers and archive-to-archive copying. Moves into another archive check the extracted contents and request confirmation before removing the originals. Moving out to disk requires a fresh folder.

Windows source &nbsp; [`App.cpp`](../CPP/7zip/UI/FileManager/App.cpp) · [`PanelCopy.cpp`](../CPP/7zip/UI/FileManager/PanelCopy.cpp) · [`CopyDialog.rc`](../CPP/7zip/UI/FileManager/CopyDialog.rc)

</details>

<details>
<summary>✅ &nbsp; <strong>Split and Combine</strong> &nbsp; · &nbsp; Supported</summary>

Split by one or more part sizes and join numeric or alphabetic sequences. An absent final part may be undetectable without a manifest.

Windows source &nbsp; [`PanelSplitFile.cpp`](../CPP/7zip/UI/FileManager/PanelSplitFile.cpp) · [`SplitUtils.cpp`](../CPP/7zip/UI/FileManager/SplitUtils.cpp)

</details>

<details>
<summary>◐ &nbsp; <strong>Properties, Comment and Link</strong> &nbsp; · &nbsp; Partial</summary>

Properties and folder totals, Finder comments, portable `descript.ion` comments, hard links and symbolic links. Windows directory junctions and WSL-specific link formats are unavailable.

Windows source &nbsp; [`PanelMenu.cpp`](../CPP/7zip/UI/FileManager/PanelMenu.cpp) · [`FSFolder.cpp`](../CPP/7zip/UI/FileManager/FSFolder.cpp) · [`LinkDialog.rc`](../CPP/7zip/UI/FileManager/LinkDialog.rc)

</details>

<details>
<summary>✅ &nbsp; <strong>CRC and hashes</strong> &nbsp; · &nbsp; Supported</summary>

CRC-32, CRC-64, XXH64, MD5, SHA-1, SHA-256, SHA-384, SHA-512, SHA3-256, BLAKE2sp and all algorithms. Reading members can require temporary disk space.

Windows source &nbsp; [`PanelCrc.cpp`](../CPP/7zip/UI/FileManager/PanelCrc.cpp)

</details>

<details>
<summary>✅ &nbsp; <strong>Edit and selection</strong> &nbsp; · &nbsp; Supported</summary>

Select all, clear, invert, select or deselect by mask or type, and alternative selection. Windows Control + C copies names. macOS also offers file clipboard operations.

Windows source &nbsp; [`PanelSelect.cpp`](../CPP/7zip/UI/FileManager/PanelSelect.cpp) · [`PanelMenu.cpp`](../CPP/7zip/UI/FileManager/PanelMenu.cpp)

</details>

<details>
<summary>✅ &nbsp; <strong>View</strong> &nbsp; · &nbsp; Supported</summary>

Four view modes, sort by name, type, time or size, unsorted mode, flat view, two panels, five timestamp display levels and independent UTC selection, manual and automatic refresh. Fractional digits and extra columns depend on what the archive or filesystem reports.

Windows source &nbsp; [`PanelItems.cpp`](../CPP/7zip/UI/FileManager/PanelItems.cpp) · [`PanelSort.cpp`](../CPP/7zip/UI/FileManager/PanelSort.cpp) · [`MyLoadMenu.cpp`](../CPP/7zip/UI/FileManager/MyLoadMenu.cpp)

</details>

<details>
<summary>✅ &nbsp; <strong>Location, history and Favorites</strong> &nbsp; · &nbsp; Supported</summary>

Parent and root navigation, path completion, folder history, mounted volumes and ten numbered bookmarks. The app can remember panel folders and view modes. It does not reopen temporary nested archives.

Windows source &nbsp; [`PanelFolderChange.cpp`](../CPP/7zip/UI/FileManager/PanelFolderChange.cpp) · [`ViewSettings.cpp`](../CPP/7zip/UI/FileManager/ViewSettings.cpp)

</details>

<details>
<summary>◐ &nbsp; <strong>Drag and drop</strong> &nbsp; · &nbsp; Partial</summary>

Drop local files onto local or archive folders, export individual files and selections from every view via macOS file promises. Windows-specific OLE drop targets, shell verbs and right-drag menus differ.

Windows source &nbsp; [`PanelDrag.cpp`](../CPP/7zip/UI/FileManager/PanelDrag.cpp)

</details>

<details>
<summary>◆ &nbsp; <strong>Computer and Network</strong> &nbsp; · &nbsp; Platform</summary>

Local and mounted network volumes appear through macOS paths. There is no Windows drive-letter, raw-device or network-provider namespace.

Windows source &nbsp; [`RootFolder.cpp`](../CPP/7zip/UI/FileManager/RootFolder.cpp) · [`FSDrives.cpp`](../CPP/7zip/UI/FileManager/FSDrives.cpp) · [`NetFolder.cpp`](../CPP/7zip/UI/FileManager/NetFolder.cpp)

</details>

<details>
<summary>◆ &nbsp; <strong>Alternate streams</strong> &nbsp; · &nbsp; Platform</summary>

Inspect or export macOS extended attributes. NTFS alternate stream browsing and editing are separate Windows operations.

Windows source &nbsp; [`AltStreamsFolder.cpp`](../CPP/7zip/UI/FileManager/AltStreamsFolder.cpp)

</details>

<details>
<summary>◆ &nbsp; <strong>Exit and integration</strong> &nbsp; · &nbsp; Platform</summary>

Native window controls and Quit. Windows registry-driven version-control verbs and COM plug-in menus do not run on macOS.

Windows source &nbsp; [`FM.cpp`](../CPP/7zip/UI/FileManager/FM.cpp) · [`MyLoadMenu.cpp`](../CPP/7zip/UI/FileManager/MyLoadMenu.cpp)

</details>


### Keyboard and commands outside the menu

F1 opens Help. F2 through F7 cover Rename, View, Edit, Copy, Move and Create Folder. F9 toggles two panels. Control + 1 through 4 changes view, Control + F3 through F7 changes sorting, and Option + F12 opens history. The numeric keypad controls selection. Option + digit recalls a bookmark and Option + Shift + digit assigns one. macOS may reserve function keys or require Fn.

Shift + F4 creates a file. Shift + F5 or F6 targets the same panel. Option + F1 or F2 focuses a panel's location. Option + Up mirrors the current location, and Option + Left or Right opens a selected folder in the other panel. Shift + Forward Delete requests permanent deletion. The Windows-specific right Control bookmark modifier is not required on macOS. A menu match alone does not establish that every physical key combination works on every keyboard.

## Archive operations and tools

The Windows dialogs live in [GUI](../CPP/7zip/UI/GUI) and [FileManager](../CPP/7zip/UI/FileManager). The port calls the bundled engine through [Engine.cpp](../Mac/Engine.cpp) and [Engine.swift](../Mac/Engine.swift).

<details>
<summary>◐ &nbsp; <strong>Add to archive</strong> &nbsp; · &nbsp; Partial</summary>

Format, update mode, compression method, dictionary, word and solid block sizes, thread count, volumes, advanced parameters, encryption and time options vary by encoder. Add supports relative, full and absolute pathnames, format-specific timestamp precision and checksum lists. Memory figures are estimates. External Windows codec DLLs are unavailable.

Windows source &nbsp; [`GUI/CompressDialog.cpp`](../CPP/7zip/UI/GUI/CompressDialog.cpp) · [`GUI/CompressOptionsDialog.rc`](../CPP/7zip/UI/GUI/CompressOptionsDialog.rc)

</details>

<details>
<summary>✅ &nbsp; <strong>Self-extracting archive</strong> &nbsp; · &nbsp; Supported</summary>

Select 7z and enable SFX. The original 26.06 GUI stub is bundled and checked before use. Single files and a separate Windows launcher plus numbered volumes are supported. The launcher targets Windows.

Windows source &nbsp; [`GUI/UpdateGUI.cpp`](../CPP/7zip/UI/GUI/UpdateGUI.cpp) · [`Common/OpenArchive.cpp`](../CPP/7zip/UI/Common/OpenArchive.cpp) · [`Bundles/SFXWin`](../CPP/7zip/Bundles/SFXWin)

</details>

<details>
<summary>◐ &nbsp; <strong>Extract and Test</strong> &nbsp; · &nbsp; Partial</summary>

Extract complete archives or selected entries with full or flattened paths, test integrity, remove duplicate root folders and choose among five conflict policies. Unrestricted absolute extraction and Windows file security restoration are excluded. The app tests selected entries before extraction.

Windows source &nbsp; [`GUI/ExtractDialog.cpp`](../CPP/7zip/UI/GUI/ExtractDialog.cpp) · [`GUI/ExtractGUI.cpp`](../CPP/7zip/UI/GUI/ExtractGUI.cpp)

</details>

<details>
<summary>◐ &nbsp; <strong>Passwords and conflicts</strong> &nbsp; · &nbsp; Partial</summary>

Password prompts and retries, replacement, skipping, applying a choice to all remaining conflicts, automatic renaming and cancellation. The console prompt adapter targets this bundled engine version. The password visibility toggle and file replacement choices use native modal windows. Their visual presentation differs from the Windows dialogs.

Windows source &nbsp; [`FileManager/PasswordDialog.rc`](../CPP/7zip/UI/FileManager/PasswordDialog.rc) · [`FileManager/OverwriteDialog.rc`](../CPP/7zip/UI/FileManager/OverwriteDialog.rc)

</details>

<details>
<summary>◐ &nbsp; <strong>Progress and messages</strong> &nbsp; · &nbsp; Partial</summary>

Pause, resume, cancel, elapsed time and progress from the engine. Available counters depend on the command. During a job some rates and sizes are estimates. Background mode requests macOS background priority for the running helper. Last Operation retains a bounded log. A file copy already in progress may finish before cancellation takes effect.

Windows source &nbsp; [`FileManager/ProgressDialog2a.rc`](../CPP/7zip/UI/FileManager/ProgressDialog2a.rc) · [`FileManager/MessagesDialog.rc`](../CPP/7zip/UI/FileManager/MessagesDialog.rc)

</details>

<details>
<summary>✅ &nbsp; <strong>Benchmark</strong> &nbsp; · &nbsp; Supported</summary>

Uses the same C++ LZMA callbacks, all 29 dictionary choices, worker controls, ten passes by default, memory estimates, per-phase speeds, CPU usage and ratings. Results depend on hardware and OS. Long runs are divided into batches of at most 1,000 passes.

Windows source &nbsp; [`GUI/BenchmarkDialog.cpp`](../CPP/7zip/UI/GUI/BenchmarkDialog.cpp) · [`Common/Bench.cpp`](../CPP/7zip/UI/Common/Bench.cpp) · [`Console/BenchCon.cpp`](../CPP/7zip/UI/Console/BenchCon.cpp)

</details>

<details>
<summary>◐ &nbsp; <strong>Delete Temporary Files</strong> &nbsp; · &nbsp; Partial</summary>

Review tracked, inactive scratch directories and confirm cleanup. The app does not search for other programs’ temporary folders.

Windows source &nbsp; [`FileManager/BrowseDialog2.cpp`](../CPP/7zip/UI/FileManager/BrowseDialog2.cpp)

</details>

<details>
<summary>◐ &nbsp; <strong>Help and About</strong> &nbsp; · &nbsp; Partial</summary>

Searchable offline documentation, index, print, software version, credits and license information. The manual describes this port and is written in English.

Windows source &nbsp; [`FileManager/AboutDialog.rc`](../CPP/7zip/UI/FileManager/AboutDialog.rc) · [`FileManager/MyLoadMenu.cpp`](../CPP/7zip/UI/FileManager/MyLoadMenu.cpp)

</details>

<details>
<summary>◆ &nbsp; <strong>Startup and automation</strong> &nbsp; · &nbsp; Platform</summary>

Launch with a file or directory path and an optional -tFORMAT, or use the graphical a, x, t, l, h and b commands. File URLs, Finder and the full bundled 7zz CLI are also available. The Windows 7zFM.exe and 7zG.exe command-line interfaces and IPC are not interchangeable with macOS launch services.

Windows source &nbsp; [`FileManager/FM.cpp`](../CPP/7zip/UI/FileManager/FM.cpp) · [`GUI/GUI.cpp`](../CPP/7zip/UI/GUI/GUI.cpp)

</details>


## Options and Finder

The [six Windows pages](../CPP/7zip/UI/FileManager/OptionsDialog.cpp) map to [Settings.swift](../Mac/Settings.swift), [FinderOptions.swift](../Mac/FinderOptions.swift) and [FolderOptions.swift](../Mac/FolderOptions.swift).

<details>
<summary>◆ &nbsp; <strong>System</strong> &nbsp; · &nbsp; Platform</summary>

The user can choose handlers for macOS content types. There is no all-users registry column or per-extension registry override.

Windows source &nbsp; [`SystemPage.rc`](../CPP/7zip/UI/FileManager/SystemPage.rc)

</details>

<details>
<summary>◆ &nbsp; <strong>7-Zip</strong> &nbsp; · &nbsp; Platform</summary>

Finder Sync activation, menu layout, icons, duplicate-root handling and individual actions. No separate 32-bit Explorer registration or Zone.Identifier stream propagation.

Windows source &nbsp; [`MenuPage2.rc`](../CPP/7zip/UI/FileManager/MenuPage2.rc)

</details>

<details>
<summary>✅ &nbsp; <strong>Folders</strong> &nbsp; · &nbsp; Supported</summary>

System temporary folder, current folder or a specified working folder, optionally for removable media only.

Windows source &nbsp; [`FoldersPage2.rc`](../CPP/7zip/UI/FileManager/FoldersPage2.rc)

</details>

<details>
<summary>◆ &nbsp; <strong>Editor</strong> &nbsp; · &nbsp; Platform</summary>

Choose macOS applications for viewing, editing and comparing files instead of Windows executable command lines.

Windows source &nbsp; [`EditPage2.rc`](../CPP/7zip/UI/FileManager/EditPage2.rc)

</details>

<details>
<summary>◐ &nbsp; <strong>Settings</strong> &nbsp; · &nbsp; Partial</summary>

Parent row, real icons, full-row selection, grid, single-click, alternative selection, system menu, memory cap and large page request. Effective memory behavior depends on the OS and engine. When the engine reports a memory limit during testing or extraction preflight, the app offers a bounded retry, skip or cancel. Repeat applies to the batch. The app responds to a console diagnostic. Windows uses a COM callback.

Windows source &nbsp; [`SettingsPage2.rc`](../CPP/7zip/UI/FileManager/SettingsPage2.rc) · [`MemDialog.rc`](../CPP/7zip/UI/FileManager/MemDialog.rc)

</details>

<details>
<summary>◐ &nbsp; <strong>Language</strong> &nbsp; · &nbsp; Partial</summary>

93 original catalogs, source credits and coverage information. The original line count excludes macOS-specific additions, which can fall back to English.

Windows source &nbsp; [`LangPage.rc`](../CPP/7zip/UI/FileManager/LangPage.rc) · [`LangUtils.cpp`](../CPP/7zip/UI/FileManager/LangUtils.cpp)

</details>


[Explorer/ContextMenu.cpp](../CPP/7zip/UI/Explorer/ContextMenu.cpp) defines the Windows shell commands. [FinderSync.swift](../FinderExtension/FinderSync.swift) and [Finder.swift](../Mac/Finder.swift) implement automatic and forced opening, extraction, testing, Add, quick ZIP and 7z creation, three email-draft actions, ten digests, all digests, SHA-256 manifest generation and verification. Selection, file type and user settings determine which commands appear. Finder controls placement. Services provide a smaller fallback menu.

[Project home](../README.md) · [Screenshots](gallery.md) · [Verification](verification.md)
