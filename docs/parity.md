# Windows feature comparison

The reference is the desktop file manager in [7-Zip 26.06](https://github.com/ip7z/7zip/tree/d3296e39e1f1f92c7b41c0c3848e65640428d42d). The main inventory comes from [resource.rc](../CPP/7zip/UI/FileManager/resource.rc), the command dispatcher in [MyLoadMenu.cpp](../CPP/7zip/UI/FileManager/MyLoadMenu.cpp) and shortcuts in [PanelKey.cpp](../CPP/7zip/UI/FileManager/PanelKey.cpp). Windows CE-only controls, commented-out commands and third-party extensions are outside this comparison.

**Supported** means the primary operation is available. **Partial** identifies a difference in behavior or scope. **Platform** identifies a Windows facility with a different macOS implementation or no direct counterpart. These are source-review findings. [Verification notes](verification.md) describe the checks that ran.

## File manager

Windows filenames below are relative to [FileManager](../CPP/7zip/UI/FileManager). The macOS entry points are [Main.swift](../Mac/Main.swift), [Panel.swift](../Mac/Panel.swift) and [ClassicMenus.swift](../Mac/ClassicMenus.swift).

| Area | Status | macOS behavior and remaining differences | Windows source |
| --- | --- | --- | --- |
| Toolbar | Supported | Add, Extract, Test, Copy, Move, Delete and Info. Both button groups, two icon sizes and labels are configurable. | App.cpp |
| Open and Open Inside | Supported | Browse archives and nested archives. Automatic, explicit format and parser views are available. | PanelItemOpen.cpp |
| Open Outside, View, Edit and Diff | Partial | View, edit and compare files. Opening a document extracted to a temporary location is distinct from editing it and saving it back. macOS uses Launch Services. Open Outside asks before launching an archived document and uses a temporary copy without automatic write-back. Some file types are excluded. Windows process tracking differs. | PanelItemOpen.cpp |
| Rename, Create Folder, Create File, Delete | Partial | Works on disk and in writable archive formats. Duplicate names and forced parser views restrict archive changes. Edits including rename and delete are staged and tested. Local deletion uses Trash by default. Permanent deletion requires explicit confirmation. | PanelOperations.cpp |
| Copy To and Move To | Partial | Includes folder merges, file-level conflict choices, two-panel transfers and archive-to-archive copying. Moves into another archive check the extracted contents and request confirmation before removing the originals. Moving out to disk requires a fresh folder. | App.cpp, PanelCopy.cpp, CopyDialog.rc |
| Split and Combine | Supported | Split by one or more part sizes and join numeric or alphabetic sequences. An absent final part may be undetectable without a manifest. | PanelSplitFile.cpp, SplitUtils.cpp |
| Properties, Comment and Link | Partial | Properties and folder totals, Finder comments, portable `descript.ion` comments, hard links and symbolic links. Windows directory junctions and WSL-specific link formats are unavailable. | PanelMenu.cpp, FSFolder.cpp, LinkDialog.rc |
| CRC and hashes | Supported | CRC-32, CRC-64, XXH64, MD5, SHA-1, SHA-256, SHA-384, SHA-512, SHA3-256, BLAKE2sp and all algorithms. Reading members can require temporary disk space. | PanelCrc.cpp |
| Edit and selection | Supported | Select all, clear, invert, select or deselect by mask or type, and alternative selection. Windows Control + C copies names. macOS also offers file clipboard operations. | PanelSelect.cpp, PanelMenu.cpp |
| View | Supported | Four view modes, sort by name, type, time or size, unsorted mode, flat view, two panels, five timestamp display levels and independent UTC selection, manual and automatic refresh. Fractional digits and extra columns depend on what the archive or filesystem reports. | PanelItems.cpp, PanelSort.cpp, MyLoadMenu.cpp |
| Location, history and Favorites | Supported | Parent and root navigation, path completion, folder history, mounted volumes and ten numbered bookmarks. The app can remember panel folders and view modes. It does not reopen temporary nested archives. | PanelFolderChange.cpp, ViewSettings.cpp |
| Drag and drop | Partial | Drop local files onto local or archive folders, export individual files and selections from every view via macOS file promises. Windows-specific OLE drop targets, shell verbs and right-drag menus differ. | PanelDrag.cpp |
| Computer and Network | Platform | Local and mounted network volumes appear through macOS paths. There is no Windows drive-letter, raw-device or network-provider namespace. | RootFolder.cpp, FSDrives.cpp, NetFolder.cpp |
| Alternate streams | Platform | Inspect or export macOS extended attributes. NTFS alternate stream browsing and editing are separate Windows operations. | AltStreamsFolder.cpp |
| Exit and integration | Platform | Native window controls and Quit. Windows registry-driven version-control verbs and COM plug-in menus do not run on macOS. | FM.cpp, MyLoadMenu.cpp |

### Keyboard and commands outside the menu

F1 opens Help. F2 through F7 cover Rename, View, Edit, Copy, Move and Create Folder. F9 toggles two panels. Control + 1 through 4 changes view, Control + F3 through F7 changes sorting, and Option + F12 opens history. The numeric keypad controls selection. Option + digit recalls a bookmark and Option + Shift + digit assigns one. macOS may reserve function keys or require Fn.

Shift + F4 creates a file. Shift + F5 or F6 targets the same panel. Option + F1 or F2 focuses a panel's location. Option + Up mirrors the current location, and Option + Left or Right opens a selected folder in the other panel. Shift + Forward Delete requests permanent deletion. The Windows-specific right Control bookmark modifier is not required on macOS. A menu match alone does not establish that every physical key combination works on every keyboard.

## Archive operations and tools

The Windows dialogs live in [GUI](../CPP/7zip/UI/GUI) and [FileManager](../CPP/7zip/UI/FileManager). The port calls the bundled engine through [Engine.cpp](../Mac/Engine.cpp) and [Engine.swift](../Mac/Engine.swift).

| Area | Status | macOS behavior and remaining differences | Windows source |
| --- | --- | --- | --- |
| Add to archive | Partial | Format, update mode, compression method, dictionary, word and solid block sizes, thread count, volumes, advanced parameters, encryption and time options vary by encoder. Add supports relative, full and absolute pathnames, format-specific timestamp precision and checksum lists. Memory figures are estimates. External Windows codec DLLs are unavailable. | GUI/CompressDialog.cpp, GUI/CompressOptionsDialog.rc |
| Self-extracting archive | Supported | Select 7z and enable SFX. The original 26.06 GUI stub is bundled and checked before use. Single files and a separate Windows launcher plus numbered volumes are supported. The launcher targets Windows. | GUI/UpdateGUI.cpp, Common/OpenArchive.cpp, Bundles/SFXWin |
| Extract and Test | Partial | Extract complete archives or selected entries with full or flattened paths, test integrity, remove duplicate root folders and choose among five conflict policies. Unrestricted absolute extraction and Windows file security restoration are excluded. The app tests selected entries before extraction. | GUI/ExtractDialog.cpp, GUI/ExtractGUI.cpp |
| Passwords and conflicts | Partial | Password prompts and retries, replacement, skipping, applying a choice to all remaining conflicts, automatic renaming and cancellation. The console prompt adapter targets this bundled engine version. The password visibility toggle and file replacement choices use native modal windows. Their visual presentation differs from the Windows dialogs. | FileManager/PasswordDialog.rc, FileManager/OverwriteDialog.rc |
| Progress and messages | Partial | Pause, resume, cancel, elapsed time and progress from the engine. Available counters depend on the command. During a job some rates and sizes are estimates. Background mode requests macOS background priority for the running helper. Last Operation retains a bounded log. A file copy already in progress may finish before cancellation takes effect. | FileManager/ProgressDialog2a.rc, FileManager/MessagesDialog.rc |
| Benchmark | Supported | Uses the same C++ LZMA callbacks, all 29 dictionary choices, worker controls, ten passes by default, memory estimates, per-phase speeds, CPU usage and ratings. Results depend on hardware and OS. Long runs are divided into batches of at most 1,000 passes. | GUI/BenchmarkDialog.cpp, Common/Bench.cpp, Console/BenchCon.cpp |
| Delete Temporary Files | Partial | Review tracked, inactive scratch directories and confirm cleanup. The app does not search for other programs’ temporary folders. | FileManager/BrowseDialog2.cpp |
| Help and About | Partial | Searchable offline documentation, index, print, software version, credits and license information. The manual describes this port and is written in English. | FileManager/AboutDialog.rc, FileManager/MyLoadMenu.cpp |
| Startup and automation | Platform | Launch with a file or directory path and an optional -tFORMAT, or use the graphical a, x, t, l, h and b commands. File URLs, Finder and the full bundled 7zz CLI are also available. The Windows 7zFM.exe and 7zG.exe command-line interfaces and IPC are not interchangeable with macOS launch services. | FileManager/FM.cpp, GUI/GUI.cpp |

## Options and Finder

The [six Windows pages](../CPP/7zip/UI/FileManager/OptionsDialog.cpp) map to [Settings.swift](../Mac/Settings.swift), [FinderOptions.swift](../Mac/FinderOptions.swift) and [FolderOptions.swift](../Mac/FolderOptions.swift).

| Page | Status | macOS behavior and remaining differences | Windows source |
| --- | --- | --- | --- |
| System | Platform | The user can choose handlers for macOS content types. There is no all-users registry column or per-extension registry override. | SystemPage.rc |
| 7-Zip | Platform | Finder Sync activation, menu layout, icons, duplicate-root handling and individual actions. No separate 32-bit Explorer registration or Zone.Identifier stream propagation. | MenuPage2.rc |
| Folders | Supported | System temporary folder, current folder or a specified working folder, optionally for removable media only. | FoldersPage2.rc |
| Editor | Platform | Choose macOS applications for viewing, editing and comparing files instead of Windows executable command lines. | EditPage2.rc |
| Settings | Partial | Parent row, real icons, full-row selection, grid, single-click, alternative selection, system menu, memory cap and large page request. Effective memory behavior depends on the OS and engine. When the engine reports a memory limit during testing or extraction preflight, the app offers a bounded retry, skip or cancel. Repeat applies to the batch. The implementation responds to the console diagnostic rather than a Windows COM callback. | SettingsPage2.rc, MemDialog.rc |
| Language | Partial | 93 original catalogs, source credits and coverage information. The original line count excludes macOS-specific additions, which can fall back to English. | LangPage.rc, LangUtils.cpp |

[Explorer/ContextMenu.cpp](../CPP/7zip/UI/Explorer/ContextMenu.cpp) defines the Windows shell commands. [FinderSync.swift](../FinderExtension/FinderSync.swift) and [Finder.swift](../Mac/Finder.swift) implement automatic and forced opening, extraction, testing, Add, quick ZIP and 7z creation, three email-draft actions, ten digests, all digests, SHA-256 manifest generation and verification. Selection, file type and user settings determine which commands appear. Finder controls placement. Services provide a smaller fallback menu.

[Project home](../README.md) · [Screenshots](gallery.md) · [Verification](verification.md)
