import AppKit
import SwiftUI

/// Original, offline documentation for the macOS port. Topic IDs also let a dialog
/// open its own page without depending on the order of the contents tree.
private struct HelpTopic: Identifiable {
  let id: String
  let title: String
  let text: String
  let parent: String?
  let keywords: [String]
  let related: [String]

  init(
    _ id: String, _ title: String, _ parent: String?, _ text: String,
    keywords: [String] = [], related: [String] = []
  ) {
    self.id = id
    self.title = title
    self.text = text
    self.parent = parent
    self.keywords = keywords
    self.related = related
  }

  static let home = "start.htm"
  static let fileManager = "fm/index.htm"
  static let options = "fm/options.htm"
  static let general = "general/index.htm"
  static let cli = "cmdline/index.htm"

  static let all: [HelpTopic] = [
    .init(
      home, "7-Zip Start Page", nil,
      """
      Welcome to 7-Zip 26.06 for macOS. This independent file manager uses the 7-Zip engine by Igor Pavlov.

      To make a new archive, select files and choose Add. To unpack an archive, select it and choose Extract. Use Test to check its contents without writing files.

      This guide works offline. Open a book in Contents, look up a term in the Index or search the full text. Select a blue link to follow it and use Back to return.
      """, related: [general, fileManager, cli]),
    .init(
      general, "General Information", nil,
      """
      An archive combines files, names and folder information in one container. Compression can reduce its size. Different formats offer different trade-offs between compatibility, compression ratio and memory use.
      """),
    .init(
      "formats", "Supported formats", general,
      """
      Choose ZIP with Deflate for exchanging files with common archive utilities. Choose 7z with LZMA2 when compression ratio or encrypted file names matter.

      Use TAR for a directory tree. GZip, BZip2 and XZ each compress a single stream. To make a .tar.xz file, first create a .tar archive and then compress that file with XZ. To unpack, reverse these steps.

      The engine can also read RAR, ISO, CAB and many other formats. A format you can open may be read-only. In Terminal, run 7zz i to inspect the installed engine's format list.
      """, keywords: ["RAR", "ZIP", "TAR", "GZip", "BZip2", "XZ", "ISO", "WIM"],
      related: ["add", "extract"]),
    .init(
      "compression", "Compression and memory", general,
      """
      Store packs files without compressing them. Fast levels use less time. Higher levels generally use more CPU time and memory. JPEG images and compressed video often gain little from further compression.

      Larger dictionaries can help find repeated data, but the receiving computer must also have enough memory to extract the files. If memory is limited, try a smaller dictionary or fewer threads.

      Solid 7z archives compress groups of files together. A solid block can improve compression for similar files, while extracting one member may require decoding earlier data in that block.
      """, keywords: ["LZMA", "LZMA2", "Solid block", "Dictionary size", "Threads"],
      related: ["add", "benchmark"]),
    .init(
      "passwords", "Passwords and encryption", general,
      """
      Enter and confirm a password in Add to archive. For a 7z archive, enable Encrypt file names to require the password even for a directory listing. Save the password separately from the archive.

      For ZIP, use printable ASCII characters. ZIP AES passwords are limited to 99 characters in this engine. For non-ASCII passwords, choose 7z. Confirm that recipients can open your selected encryption method.

      During extraction, type the password exactly as saved. The app tests the selected entries before creating output. This takes additional time and prevents empty files from a failed password attempt.
      """, keywords: ["AES", "Encrypt file names", "ZipCrypto"], related: ["extract", "errors"]),
    .init(
      "errors", "Troubleshooting", general,
      """
      Cannot open an archive? Check that the download finished and that all volumes are in one folder. For a numbered set, open the first volume. A file extension alone does not establish its format.

      A CRC or data error can indicate damaged content or a wrong password. Try Test on a fresh copy. Keep the original until the extracted contents have been checked.

      If an update fails, check that the archive is writable, that the format supports updates and that its containing volume has space for a temporary copy.
      """, keywords: ["CRC error", "Data error", "Wrong password"], related: ["test", "volumes"]),
    .init(
      fileManager, "7-Zip File Manager", nil,
      """
      Browse folders and archives in the same window. Double-click a folder or archive to enter it. Click the up arrow to return to its parent.

      Press F9 to work with two panels. Click in the panel you want to use, select files, then press F5 to copy them. Right-click a selection for more commands.
      """),
    .init(
      "keys", "Menu items and shortcut keys", fileManager,
      """
      Enter     Open the selected item
      Backspace     Up one level
      Control + Page Down     Open inside
      Control + Page Up     Up one level
      Option + Return     Properties

      F1     Help
      F2     Rename
      F3     View
      F4     Edit
      F5     Copy to
      F6     Move to
      F7     Create folder
      F9     Switch between one and two panels

      Control + 1, 2, 3 or 4     Large icons, small icons, list or details
      Control + F3 through F7     Sort by name, type, date, size or unsorted
      Command + R     Refresh
      Command + L     Edit the location, then press Tab to complete a path
      Option + F1 or F2     Focus the left or right location
      Option + Up     Mirror the current location
      Option + Left or Right     Open the selected folder in the other panel
      Shift + F4     Create a file
      Shift + F5 or F6     Copy or move within the current panel
      Control + C     Copy names
      Command + C, X or V     Copy, cut or paste files
      Control + Z     Edit the local descript.ion comment
      Shift + Forward Delete     Request permanent deletion

      On a Mac keyboard, hold Fn or the Globe key to send a function key. Some shortcuts may be reserved by macOS.
      """, keywords: ["Keyboard", "Hotkeys", "Two panels", "Sorting", "Rename"]),
    .init(
      options, "Options dialog box", fileManager,
      """
      Open Tools → Options to configure the file manager. Use System to inspect which application opens each archive type. Changing an association may require confirmation from macOS.

      Use the 7-Zip tab for Finder menu commands, Folders for temporary storage and Editor for external applications. Settings controls how files are displayed and selected. Language changes the interface language.

      Use View to change the theme, file layout or toolbar buttons. This offline guide is in English.
      """, keywords: ["Language", "Settings", "Theme", "Associations", "Editor"],
      related: ["finder", "keys"]),
    .init(
      "add", "Add to archive", fileManager,
      """
      Select items and click Add. Check the destination name, choose the archive format and set the compression level. The available methods depend on the format.

      For an existing archive, review the update mode carefully. Synchronization may remove entries that are missing from the input. Leave Delete files after compression off if you need to keep the originals.

      Select 7z and enable Create SFX archive. The app uses the built-in 7z.sfx and changes the output extension to .exe. Choose LZMA2, LZMA, PPMd or Copy. Clear the volume size first. The resulting archive can extract itself on Windows. On macOS, use 7-Zip to open or extract it.
      """, keywords: ["Create archive", "Update mode", "SFX"],
      related: ["compression", "passwords", "volumes"]),
    .init(
      "extract", "Extract files", fileManager,
      """
      Select an archive and click Extract. To extract only some members, open the archive first and select those files. Verify the destination folder.

      Full paths preserves the folder hierarchy. Without paths places all members in one folder. Two different folders may contain files with the same name.

      Ask before overwrite prompts you for each conflict. You can apply your choice to the remaining files or cancel extraction. Auto rename gives a conflicting incoming file a new name. Skip leaves the existing copy untouched. Overwrite replaces it. Use a new folder when you are unsure.
      """, keywords: ["Unpack", "Overwrite", "Auto rename", "Path mode"],
      related: ["passwords", "test"]),
    .init(
      "edit", "Edit and replace files", fileManager,
      """
      Open the archive and navigate to the correct folder. Add files there or choose File → Replace file to use the contents of another file under the selected member's current name.

      Press F3 to view a file or F4 to edit up to 16 MiB of text. Choose UTF-8, UTF-16, Windows-1251 or Windows-1252. Larger files open in read-only pages. You can switch to a hexadecimal view. Saving an archived file starts an archive update.

      If an archive update fails, look under Tools → Recover unsaved edits. Before quitting you can save copies of outstanding edits.\n\n      After changing an archive inside another archive, go up one level and confirm whether to update the parent. Allow space for a temporary copy and wait for the update to finish.
      """, keywords: ["Nested archives", "Replace file", "View file"], related: ["test"]),
    .init(
      "test", "Test and calculate checksums", fileManager,
      """
      Select an archive and click Test. The engine reads the data and reports errors without extracting the files to your destination. A successful integrity test cannot establish who published the archive.

      To compare a download with a published checksum, select the downloaded file and choose a hash method in the File menu. Compare the entire result with the value provided by the publisher.
      """, keywords: ["CRC", "Hash", "SHA-256", "Integrity"], related: ["errors"]),
    .init(
      "volumes", "Split and combine files", fileManager,
      """
      To create a multi-volume archive, set a volume size in Add to archive. For example, 100M limits each part to 100 MiB. Keep every numbered part together and open the .001 file first.

      To split an ordinary file without archiving it, choose File → Split file. Select the first part and use Combine files to reconstruct the file. The app recognizes both numbered parts and alphabetic sequences such as .aa and .aaa. Check the result before deleting the parts.
      """, keywords: ["Volumes", ".001", "Multi-volume"]),
    .init(
      "finder", "Finder integration", fileManager,
      """
      In Finder, select files, open the shortcut menu and look for 7-Zip. Extract Here uses the archive's containing folder. Extract to a folder keeps the output together. The app may ask you to confirm operations that write files. You can also drag files or folders from the Details view of an archive to Finder. Dragging does not replace existing files.

      If the menu is missing, launch this copy of 7-Zip and check that its Finder extension is enabled in macOS System Settings. You can also use Finder's Services menu.
      """, keywords: ["Context menu", "Services", "Extension"]),
    .init(
      "benchmark", "Benchmark", fileManager,
      """
      Choose Tools → Last operation to view, copy or save the latest operation log. The log stays in memory and is limited to the last 65,536 characters.

      Open Tools → Benchmark to measure compression and decompression. The benchmark runs the original LZMA test at the selected dictionary size. The top rows show the active phase and the accumulated rows average completed passes. Ratings are shown in GIPS. Choose the dictionary size, number of threads and passes. Reduce these values if the test uses too much memory or slows other applications.

      For a fair comparison, use the same settings on each run. Current shows the active result. Average summarizes completed work. Performance on real files varies with their contents.
      """, keywords: ["Performance", "Speed", "CPU"]),
    .init(
      cli, "Command Line Version", nil,
      """
      The application includes the 7zz command-line engine. In Terminal, replace 7zz in the examples with the path to the executable inside your copy of the app.

      If the app is installed in Applications, try this command to display its built-in reference.

      "/Applications/7-Zip.app/Contents/MacOS/7zz" -h
      """, keywords: ["Terminal", "7zz"]),
    .init(
      "syntax", "Syntax and examples", cli,
      """
      7zz command [switches] archive [files]

      Quote names containing spaces. Use -- to stop interpreting the remaining arguments as switches or list files. Use -spd to treat wildcard characters in filenames literally.

      Create a ZIP archive from a folder
      7zz a -tzip -mx=5 -- project.zip "Project Files"

      List and test the archive
      7zz l -- project.zip
      7zz t -- project.zip

      Extract into a new folder
      7zz x -oRestored -aou -- project.zip
      """, keywords: ["Wildcards", "Examples"], related: ["commands", "switches"]),
    .init(
      "commands", "Commands", cli,
      """
      a     Add selected files
      b     Run the benchmark
      d     Delete selected members
      e     Extract into one folder
      h     Calculate hashes
      i     List available formats and codecs
      l     List archive members
      rn     Rename a member
      t     Test archive integrity
      u     Update an archive
      x     Extract with paths

      Commands that modify an archive work only with writable formats. Keep a backup before deleting or renaming entries.
      """, related: ["syntax", "switches"]),
    .init(
      "switches", "Frequently used switches", cli,
      """
      -t7z or -tzip     Choose a format
      -mx=0     Store without compression
      -mx=9     Use the highest compression level
      -mmt=2     Request two threads
      -v100m     Split into 100 MiB volumes
      -p     Prompt for a password
      -mhe=on     Encrypt 7z headers when using a password
      -oFolder     Extract into Folder
      -aou     Rename incoming files on conflict
      -aos     Skip conflicting files
      -slt     Show technical listing details

      Use 7zz -h for the complete list supported by this binary. Avoid typing passwords directly into shell commands.
      """, related: ["syntax", "commands"]),
  ]

  var links: [HelpTopic] {
    if related.isEmpty { return Self.all.filter { $0.parent == id } }
    return related.compactMap { key in Self.all.first { $0.id == key } }
  }

  var searchTerms: String { ([title, text] + keywords).joined(separator: " ") }
}

struct HelpCenter: View {
  @AppStorage("macOS27Style") private var modern = false
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var mode
  @State private var topic: HelpTopic
  @State private var previous: [HelpTopic] = []
  @State private var next: [HelpTopic] = []
  @State private var sidebar = true
  @State private var tab = 0
  @State private var query = ""
  @State private var expanded = Set<String>()
  @State private var scale: CGFloat = 1
  @FocusState private var focus: Bool

  init(topic: String = "fm/index.htm") {
    let current = HelpTopic.all.first { $0.id == topic } ?? HelpTopic.all[0]
    _topic = State(initialValue: current)
    if let parent = current.parent { _expanded = State(initialValue: [parent]) }
  }

  private func select(_ page: HelpTopic) {
    topic = page
    if let parent = page.parent { expanded.insert(parent) }
  }
  private func open(_ page: HelpTopic) {
    guard page.id != topic.id else { return }
    previous.append(topic)
    next.removeAll()
    select(page)
  }
  private var pageText: String {
    ([topic.title, topic.text] + topic.links.map(\.title)).joined(separator: "\n\n")
  }
  private func printPage() {
    let info = NSPrintInfo.shared.copy() as! NSPrintInfo
    info.horizontalPagination = .fit
    info.isVerticallyCentered = false
    let size = info.imageablePageBounds.size
    let text = NSTextView(frame: NSRect(origin: .zero, size: size))
    text.string = pageText
    text.font = NSFont.systemFont(ofSize: 12)
    text.textColor = .black
    text.backgroundColor = .white
    text.isVerticallyResizable = true
    text.sizeToFit()
    let job = NSPrintOperation(view: text, printInfo: info)
    job.jobTitle = topic.title
    job.run()
  }

  @ViewBuilder private func tool(_ label: String, _ icon: String, action: @escaping () -> Void)
    -> some View
  {
    if modern {
      let button = Button(action: action) {
        Image(systemName: icon).font(.system(size: 14, weight: .medium))
          .frame(width: 24, height: 22)
      }.accessibilityLabel(tr(label)).help(tr(label))
      #if compiler(>=6.2)
        if #available(macOS 26, *), !opaque {
          button.buttonStyle(.glass)
        } else {
          button.buttonStyle(.bordered)
        }
      #else
        button.buttonStyle(.bordered)
      #endif
    } else {
      Button(action: action) {
        VStack(spacing: 3) {
          Image(systemName: icon).font(.system(size: 16))
          Text(tr(label)).font(.system(size: 11))
        }.padding(.horizontal, 6).frame(minWidth: 48, minHeight: 40).contentShape(Rectangle())
      }.buttonStyle(.plain)
    }
  }
  private var toolbar: some View {
    HStack(spacing: modern ? 6 : 1) {
      if modern {
        SheetClose(action: { dismiss() }).frame(width: 14, height: 14).padding(.trailing, 8)
      }
      tool(sidebar ? "Hide" : "Show", "sidebar.left") { sidebar.toggle() }
      tool("Back", "arrow.left") {
        if let page = previous.popLast() {
          next.append(topic)
          select(page)
        }
      }.disabled(previous.isEmpty).keyboardShortcut("[")
      tool("Forward", "arrow.right") {
        if let page = next.popLast() {
          previous.append(topic)
          select(page)
        }
      }.disabled(next.isEmpty).keyboardShortcut("]")
      if modern {
        Spacer()
        Text(tr("Help")).font(.system(size: 15, weight: .semibold))
        Spacer()
      }
      tool("Print", "printer", action: printPage).keyboardShortcut("p")
      Menu {
        Button(tr("Home")) { open(HelpTopic.all[0]) }
        Button(tr("Search")) {
          sidebar = true
          tab = 2
          focus = true
        }.keyboardShortcut("f")
        Button(tr("Copy")) {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(pageText, forType: .string)
        }
        Divider()
        Button(tr("Larger text")) { scale += 0.1 }.disabled(scale >= 1.5)
        Button(tr("Smaller text")) { scale -= 0.1 }.disabled(scale <= 0.9)
        Button(tr("Actual size")) { scale = 1 }
      } label: {
        Label(tr("Options"), systemImage: "list.clipboard")
      }
      .menuStyle(.borderlessButton).fixedSize()
      if !modern { Spacer() }
    }.padding(.leading, modern ? 16 : 4).padding(.trailing, modern ? 14 : 0)
      .padding(.vertical, modern ? 10 : 0)
  }
  private func row(_ page: HelpTopic, label: String? = nil, book: Bool = false) -> some View {
    HStack(spacing: 4) {
      if book {
        Button {
          if !expanded.insert(page.id).inserted { expanded.remove(page.id) }
        } label: {
          if modern {
            Image(systemName: expanded.contains(page.id) ? "chevron.down" : "chevron.forward")
              .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
              .frame(width: 14, height: 19).contentShape(Rectangle())
          } else {
            Image(systemName: expanded.contains(page.id) ? "minus.square" : "plus.square")
          }
        }.buttonStyle(.plain)
      }
      Button {
        open(page)
      } label: {
        HStack(spacing: modern ? 8 : 4) {
          Image(systemName: book ? "book.closed.fill" : "doc.text").foregroundStyle(
            modern ? Color.accentColor : book ? Color.purple : Color.secondary)
          Text(label ?? page.title).lineLimit(2).multilineTextAlignment(.leading)
          Spacer(minLength: 0)
        }.padding(.vertical, modern ? 6 : 2).padding(.horizontal, modern ? 7 : 0)
          .background(
            topic.id == page.id
              ? (modern ? Color.accentColor.opacity(0.17) : Color.blue.opacity(0.23)) : Color.clear,
            in: RoundedRectangle(cornerRadius: modern ? 8 : 0)
          )
          .contentShape(Rectangle())
      }.buttonStyle(.plain)
    }
  }

  private struct IndexItem: Identifiable {
    let term: String
    let page: HelpTopic
    var id: String { term + ":" + page.id }
  }
  private static let index: [IndexItem] = HelpTopic.all.flatMap { page in
    ([page.title] + page.keywords).map { IndexItem(term: $0, page: page) }
  }.sorted { $0.term.localizedCaseInsensitiveCompare($1.term) == .orderedAscending }

  private var navigation: some View {
    VStack(spacing: 6) {
      Picker("", selection: $tab) {
        Text(tr("Contents")).tag(0)
        Text(tr("Index")).tag(1)
        Text(tr("Search")).tag(2)
      }.pickerStyle(.segmented).labelsHidden().controlSize(modern ? .regular : .small)
      if tab != 0 {
        let input = TextField(tr(tab == 1 ? "Keyword" : "Search topics"), text: $query).focused(
          $focus)
        if modern {
          HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            input.textFieldStyle(.plain)
            if !query.isEmpty {
              Button {
                query = ""
              } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
              }
              .buttonStyle(.plain).accessibilityLabel(tr("Clear"))
            }
          }.padding(.horizontal, 9).frame(height: 30)
            .background(.quaternary.opacity(0.5), in: Capsule())
        } else {
          input.textFieldStyle(.squareBorder)
        }
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 1) {
          if tab == 0 {
            ForEach(HelpTopic.all.filter { $0.parent == nil }) { page in
              row(page, book: page.id != HelpTopic.home)
              if expanded.contains(page.id) {
                ForEach(page.links) { child in row(child).padding(.leading, 22) }
              }
            }
          } else if tab == 1 {
            ForEach(
              Self.index.filter { query.isEmpty || $0.term.localizedCaseInsensitiveContains(query) }
            ) { item in
              row(item.page, label: item.term)
            }
          } else {
            let hits = HelpTopic.all.filter {
              query.isEmpty || $0.searchTerms.localizedCaseInsensitiveContains(query)
            }
            if hits.isEmpty { Text(tr("No matches")).foregroundStyle(.secondary) }
            ForEach(hits) { page in row(page) }
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
      }.background(modern ? Color.clear : Color(nsColor: .textBackgroundColor))
        .border(modern ? Color.clear : Color.gray.opacity(0.6))
    }.padding(modern ? 12 : 7).frame(
      minWidth: modern ? 245 : 215, idealWidth: modern ? 260 : 235, maxWidth: modern ? 320 : 270)
  }

  private var article: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text(topic.title).font(
          modern
            ? .system(size: 24 * scale, weight: .bold) : .custom("Verdana-Bold", size: 20 * scale))
        Text(topic.text).font(
          modern ? .system(size: 14 * scale) : .custom("Verdana", size: 13 * scale)
        ).lineSpacing(modern ? 4 : 3)
          .fixedSize(horizontal: false, vertical: true).padding(.leading, modern ? 0 : 20)
        if !topic.links.isEmpty {
          if modern { Divider() }
          Text("In This Section").font(
            modern
              ? .system(size: 15 * scale, weight: .semibold)
              : .custom("Verdana-Bold", size: 13 * scale))
          VStack(alignment: .leading, spacing: 4) {
            ForEach(topic.links) { page in
              Button {
                open(page)
              } label: {
                if modern {
                  HStack {
                    Text(page.title).multilineTextAlignment(.leading)
                    Spacer(minLength: 12)
                    Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                  }.font(.system(size: 13 * scale, weight: .medium)).foregroundStyle(
                    Color.accentColor
                  )
                  .padding(.vertical, 4).contentShape(Rectangle())
                } else {
                  Text(page.title).underline().font(.custom("Verdana-Bold", size: 13 * scale))
                    .foregroundStyle(mode == .dark ? Color.cyan : Color.blue)
                }
              }.buttonStyle(.plain)
            }
          }.padding(.leading, modern ? 0 : 20)
        }
      }.textSelection(.enabled).padding(modern ? 24 : 16).frame(
        maxWidth: .infinity, alignment: .leading)
    }.id(topic.id).background(Color(nsColor: .textBackgroundColor)).frame(minWidth: 350)
  }
  var body: some View {
    VStack(spacing: 0) {
      if !modern {
        ZStack(alignment: .leading) {
          Text(tr("Help")).fontWeight(.semibold).frame(maxWidth: .infinity)
          SheetClose(action: { dismiss() }).frame(width: 14, height: 14).padding(.leading, 12)
        }.frame(height: 30).background(Color(white: mode == .dark ? 0.12 : 1))
      }
      toolbar
      if !modern { Divider() }
      HSplitView {
        if sidebar { navigation }
        article.clipShape(RoundedRectangle(cornerRadius: modern ? 15 : 0, style: .continuous))
          .padding(modern ? 10 : 0)
      }
    }.frame(width: modern ? 842 : 770, height: modern ? 548 : 500).font(
      .system(size: modern ? 13 : 12)
    )
    .background {
      if modern {
        if opaque {
          Color(nsColor: .windowBackgroundColor)
        } else {
          Rectangle().fill(.regularMaterial)
        }
      } else {
        Color(white: mode == .dark ? 0.165 : 0.941)
      }
    }
    .onExitCommand { dismiss() }
  }
}
