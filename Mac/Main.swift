import AppKit
import SwiftUI

struct Hover: ViewModifier {
  @State var over = false

  func body(content: Content) -> some View {
    content.contentShape(Rectangle()).background(over ? Color.blue.opacity(0.14) : .clear)
      .overlay(
        Rectangle().strokeBorder(over ? Color.blue.opacity(0.35) : .clear).allowsHitTesting(false)
      )
      .onHover { over = $0 }
  }
}
extension View {
  func classicMenu() -> some View {
    menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.horizontal, 3)
      .modifier(Hover())
  }
}
struct FileMenu: View {
  @ObservedObject var p: Panel
  var body: some View {
    Group {
      Button(tr("Open archive…")) {
        let panel = NSOpenPanel()
        if panel.runModal() == .OK, let path = panel.url?.path { p.load(path) }
      }.keyboardShortcut("o")
      Button(tr("Open") + "\tEnter") { if let e = p.selected.first { p.open(e) } }
      Button(tr("Open Inside") + "\tCtrl+PgDn") {
        if let e = p.selected.first { p.open(e, force: true) }
      }
      Menu(tr("Open as")) {
        ForEach(
          ["7z", "zip", "rar", "tar", "gzip", "bzip2", "xz", "wim", "iso", "dmg", "cab", "*", "#"],
          id: \.self
        ) { kind in
          Button(kind) { if let e = p.selected.first { p.load(e.id, type: kind) } }
        }
      }.disabled(p.inside || p.selection.count != 1 || p.selected.first?.folder == true)
      Button(tr("Open Inside") + " *") { if let e = p.selected.first { p.load(e.id, type: "*") } }
        .disabled(p.inside || p.selection.count != 1)
      Button(tr("Open Inside") + " #") { if let e = p.selected.first { p.load(e.id, type: "#") } }
        .disabled(p.inside || p.selection.count != 1)
      Button(tr("Open Outside") + "\t⇧Enter") {
        if let e = p.selected.first { NSWorkspace.shared.open(url(e.id)) }
      }.disabled(p.inside)
      Button(tr("View File") + "\tF3") { p.editor(false) }.disabled(p.selection.count != 1)
      Button(tr("Edit File") + "\tF4") { p.editor(true) }.disabled(p.selection.count != 1)
      if p.inside {
        Button(tr("Replace file…")) { p.replaceFile() }.disabled(
          p.selection.count != 1 || p.selected.first?.folder == true)
      }
      Button(tr("Show in Finder")) {
        NSWorkspace.shared.activateFileViewerSelecting([url(p.source)])
      }.disabled(p.source.isEmpty)
      Divider()
      Button(tr("Rename") + "\tF2") { p.create("Rename") }.disabled(
        p.selection.count != 1)
      Button(tr("Copy To…") + "\tF5") { p.transfer(false) }
      Button(tr("Move To…") + "\tF6") { p.transfer(true) }
      Button(tr("Delete") + "\tDel") { p.remove() }
      Divider()
      Button(tr("Split file…")) { p.sheet = .split }.disabled(
        p.inside || p.selection.count != 1 || p.selected.first?.folder == true)
      Button(tr("Combine files…")) { p.sheet = .combine }.disabled(
        p.inside || p.selection.count != 1)
      Divider()
      Button(tr("Link…")) { p.createLink() }.disabled(p.inside || p.selection.count != 1)
      Button(tr("Extended Attributes…")) { p.attributes() }.disabled(
        p.inside || p.selection.count != 1)
      Button(tr("Comment…") + "\tCtrl+Z") { p.comment() }.disabled(
        p.inside || p.selection.count != 1)
      Button(tr("Diff…")) { p.compareFiles() }.disabled(
        p.inside || !(1...2).contains(p.selection.count)
          || p.selected.contains(where: { $0.folder }))
      Button(tr("Properties") + "\t⌥Enter") { p.info() }
      Menu(tr("Calculate checksum")) {
        ForEach(
          [
            "CRC32", "CRC64", "XXH64", "MD5", "SHA1", "SHA256", "SHA384", "SHA512", "SHA3-256",
            "BLAKE2sp", "*",
          ], id: \.self
        ) { method in
          Button(method) {
            p.run(["h", "-scrc" + method, "-spd", "--"] + p.selected.map(\.id)) { s, _ in p.show(s)
            }
          }
        }
      }.disabled(p.inside || p.selection.isEmpty)
      Divider()
      Button(tr("Create Folder") + "\tF7") { p.create("Create Folder") }
      Button(tr("Create File")) { p.create("Create File") }.keyboardShortcut("n")
    }
  }
}
struct Bar: View {
  @ObservedObject var p: Panel
  @Binding var dual: Bool
  @Binding var theme: Int
  @AppStorage("language") var language = "en"

  @AppStorage("big") var big = true
  @AppStorage("labels") var labels = true
  @AppStorage("arcBar") var arcBar = true
  @AppStorage("fileBar") var fileBar = true
  @Environment(\.colorScheme) var mode
  private static let buttons = ["Add", "Extract", "Test", "Copy", "Move", "Delete", "Info"]
  private static let artwork: [[NSImage]] = [true, false].map { big in
    buttons.map { key in
      guard let path = Bundle.main.url(forResource: key + (big ? "" : "2"), withExtension: "png")
      else { return NSImage() }
      return NSImage(contentsOf: path) ?? NSImage()
    }
  }
  let toolbarLabels = [
    "Add", "Extract", "Test", "Copy", "Move", "Delete", "Info",
  ]
  func perform(_ i: Int) {
    switch i {
    case 0: p.add()
    case 1: if p.source.isEmpty { p.message(tr("Select an archive.")) } else { p.sheet = .extract }
    case 2: p.test()
    case 3: p.transfer(false)
    case 4: p.transfer(true)
    case 5: p.remove()
    default: p.info()
    }
  }
  var menu: some View {
    HStack(spacing: 0) {
      Menu(tr("File")) {
        FileMenu(p: p)
        Divider()
        Button(tr("Exit")) { NSApp.terminate(nil) }
      }.classicMenu()
      SelectionCommands(panel: p)
      Menu(tr("View")) {
        Picker(tr("View mode"), selection: $p.viewMode) {
          Text(tr("Large Icons")).tag(1)
          Text(tr("Small Icons")).tag(2)
          Text(tr("List")).tag(3)
          Text(tr("Details")).tag(4)
        }.pickerStyle(.inline)
        Divider()
        SortCommands(archive: p.inside)
        Divider()
        Toggle(
          tr("Flat View"),
          isOn: Binding(
            get: { p.flat },
            set: {
              p.flat = $0
              if p.inside { p.display(p.prefix) } else { p.refresh() }
            }))
        Toggle(tr("2 Panels") + "\tF9", isOn: $dual)
        TimeCommands()
        Menu(tr("Toolbars")) {
          Toggle(tr("Archive Toolbar"), isOn: $arcBar)
          Toggle(tr("Standard Toolbar"), isOn: $fileBar)
          Divider()
          Toggle(tr("Large Buttons"), isOn: $big)
          Toggle(tr("Show Buttons Text"), isOn: $labels)
        }
        Divider()
        Button(tr("Open Root Folder")) { p.navigate("/") }
        Button(tr("Up One Level")) { p.up() }
        Button(tr("Folders History") + "…\t⌥F12") { p.sheet = .foldersHistory }
        Toggle(tr("Auto Refresh"), isOn: $p.autoRefresh)
        Button(tr("Refresh")) { p.refresh() }.keyboardShortcut("r")
        Divider()
        Picker(tr("Theme"), selection: $theme) {
          Text(tr("System default")).tag(0)
          Text(tr("Light")).tag(1)
          Text(tr("Dark")).tag(2)
        }
      }.classicMenu()
      FavoriteSlots(panel: p)
      Menu(tr("Tools")) {
        Button(tr("Options…")) { p.sheet = .settings }.keyboardShortcut(",")
        Menu(language == "en" ? "Language" : tr("Language") + " / Language") {
          Picker(tr("Language"), selection: $language) {
            ForEach(Languages.options, id: \.0) { item in Text(item.1).tag(item.0) }
          }.pickerStyle(.inline)
        }
        Divider()
        Toggle(
          tr("Show hidden files"),
          isOn: Binding(
            get: { p.hidden },
            set: {
              p.hidden = $0
              UserDefaults.standard.set($0, forKey: "hidden")
              p.refresh()
            }))
        Button(tr("Benchmark")) { p.sheet = .benchmark }
        Divider()
        Button(tr("Delete Temporary Files…")) { p.sheet = .temporary }
      }.classicMenu()
      Menu(tr("Help")) {
        Button(tr("Contents") + "…\tF1") { p.sheet = .help }
        Divider()
        Button(tr("About 7-Zip…")) { p.sheet = .about }
      }.classicMenu()
      Spacer()
    }.frame(height: 22).padding(.leading, 4).background(Color(nsColor: .textBackgroundColor))
  }
  var body: some View {
    VStack(spacing: 0) {
      menu
      Divider()
      if arcBar || fileBar {
        HStack(spacing: 0) {
          ForEach(0..<7, id: \.self) { i in
            if i == 3 && arcBar && fileBar {
              Divider().padding(.vertical, 4).padding(.horizontal, 3)
            }
            if i < 3 ? arcBar : fileBar {
              Button {
                perform(i)
              } label: {
                VStack(spacing: 1) {
                  Image(nsImage: Self.artwork[big ? 0 : 1][i]).interpolation(.none).resizable()
                    .frame(width: big ? 48 : 24, height: big ? 36 : 24)
                  if labels { Text(tr(toolbarLabels[i])).lineLimit(1).minimumScaleFactor(0.7) }
                }.padding(.horizontal, 6).frame(minWidth: big ? 58 : 32, maxHeight: .infinity)
              }.buttonStyle(.plain).modifier(Hover()).help(tr(toolbarLabels[i]))
            }
          }
          Spacer(minLength: 0)
        }.padding(.leading, 3).frame(height: (big ? 42 : 30) + (labels ? 17 : 0))
        Divider()
      }
    }.disabled(p.busy || p.loading)
  }
}
struct Pane: View {
  @ObservedObject var p: Panel
  @State var preferencesVersion = 0
  let active: Bool
  let activate: () -> Void
  @Environment(\.colorScheme) var mode
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 3) {
        Button {
          activate()
          p.up()
        } label: {
          Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(
            .blue
          ).frame(width: 26, height: 24)
        }.buttonStyle(.plain).modifier(Hover()).help(tr("Up One Level"))
        HStack(spacing: 4) {
          Image(nsImage: NSWorkspace.shared.icon(forFile: p.inside ? p.archive : p.directory))
            .resizable().frame(width: 16, height: 16)
          TextField("", text: $p.address).textFieldStyle(.plain).onSubmit { p.navigate(p.address) }
          Menu("") { ForEach(p.history, id: \.self) { s in Button(s) { p.navigate(s) } } }
            .menuStyle(.borderlessButton).fixedSize()
        }.padding(.horizontal, 4).frame(height: 23).background(Color(nsColor: .textBackgroundColor))
          .overlay(Rectangle().strokeBorder(active ? Color.gray : Color.gray.opacity(0.4)))
      }.padding(.trailing, 2).frame(height: 27).onTapGesture { activate() }.disabled(p.busy)
      Group {
        if p.viewMode == 4 {
          Listing(
            rows: p.rows, selection: $p.selection, archive: p.inside, open: { p.open($0) },
            up: p.up, remove: p.remove, activate: activate,
            promise: { ArchivePromise(panel: p, member: $0)?.provider() })
        } else {
          IconListing(
            rows: p.rows, selection: $p.selection, mode: p.viewMode, open: { p.open($0) }, up: p.up,
            remove: p.remove, activate: activate, archive: p.inside)
        }
      }
      .id(preferencesVersion)
      .contextMenu {
        ArchiveMenu(p: p)
        Divider()
        FileMenu(p: p)
        SystemActions(p: p)
      }.disabled(p.busy || p.loading)
      .overlay(Rectangle().strokeBorder(Color.gray.opacity(0.5)).allowsHitTesting(false))
      .dropDestination(for: URL.self) { urls, _ in
        guard !p.busy, !p.loading, !urls.isEmpty else { return false }
        activate()
        p.add(urls.map(\.path))
        return true
      }
      HStack(spacing: 6) {
        if p.busy {
          ProgressView().controlSize(.small)
          Text(p.status.replacingOccurrences(of: "\u{8}", with: "")).lineLimit(1).truncationMode(
            .middle)
          Spacer()
          Button(tr("Cancel")) { p.engine.cancel() }.controlSize(.small)
        } else {
          Text("\(p.selection.count) / \(p.rows.count)").frame(minWidth: 165, alignment: .leading)
          Divider()
          Text(
            p.selection.isEmpty
              ? ""
              : p.selected.reduce(Int64(0)) {
                min(Int64.max - max(0, $1.size), $0) + max(0, $1.size)
              }.formatted()
          ).frame(minWidth: 90, alignment: .leading)
          Divider()
          Text(p.selection.count == 1 ? p.selected.first?.modified ?? "" : "").frame(
            minWidth: 92, alignment: .leading)
          Divider()
          Text(p.selection.count == 1 ? p.selected.first?.name ?? "" : "").lineLimit(1)
          Spacer(minLength: 0)
        }
      }.padding(.horizontal, 6).frame(height: 22)
    }.frame(minWidth: 350)
      .overlay {
        if p.busy {
          OperationProgress(
            title: p.operation, status: p.status, started: p.started, cancel: p.engine.cancel,
            pause: p.mayPause ? p.engine.togglePause : nil
          )
          .id(p.started).onDisappear { p.engine.resumeIfPaused() }
        } else if p.loading {
          ProgressView().controlSize(.small).padding(10).background(
            .regularMaterial, in: RoundedRectangle(cornerRadius: 5))
        }
      }
      .sheet(item: $p.sheet, onDismiss: { preferencesVersion += 1 }) { sheet in
        switch sheet {
        case .add: AddDialog(path: p.target, inputs: p.incoming, onRun: p.compress)
        case .extract:
          ExtractDialog(
            path: p.destination, splitPath: !p.inside && !p.source.isEmpty, onRun: p.extract)
        case .split, .combine: Volumes(path: p.source, combine: sheet == .combine, done: p.changed)
        case .mail: AddDialog(path: p.mailTarget, inputs: p.incoming, onRun: p.compressForEmail)
        case .foldersHistory: FolderHistory(panel: p)
        case .help: HelpCenter()
        case .about: AboutDialog()
        case .temporary:
          TemporaryFiles(paths: p.disposablePaths) { deleted in
            p.tempPaths.removeAll { deleted.contains($0) }
          }
        case .settings: SettingsDialog()
        case .benchmark: Benchmark()
        case .editor: Editor(path: p.editorPath, editable: p.editMode, onSave: p.saveEdit)
        case .properties: PropertiesDialog(panel: p)
        case .copyTo, .moveTo:
          TransferDialog(
            sources: p.selected.map(\.id), initial: p.otherDirectory?() ?? p.directory,
            move: sheet == .moveTo
          ) { dest in p.transferFiles(to: dest, move: sheet == .moveTo) }
        case .report:
          VStack {
            Text("7-Zip").font(.headline)
            ScrollView([.horizontal, .vertical]) {
              Text(p.report).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                .padding(10)
            }.background(Color(nsColor: .textBackgroundColor))
            Button(tr("Close")) { p.sheet = nil }.keyboardShortcut(.defaultAction)
          }.padding().frame(width: 630, height: 400)
        }
      }
  }
}
struct Root: View {
  @EnvironmentObject var services: FinderServices
  @AppStorage("hidden") var hidden = false
  @StateObject var left = Panel()
  @StateObject var right = Panel()
  @State var second = false
  @AppStorage("language") var language = "en"
  @AppStorage("dual") var dual = false
  @AppStorage("theme") var theme = 0
  @State var monitor: Any?
  @Environment(\.colorScheme) var mode
  var p: Panel { second && dual ? right : left }
  var body: some View {
    VStack(spacing: 0) {
      Bar(p: p, dual: $dual, theme: $theme)
      HSplitView {
        Pane(p: left, active: !dual || !second) { second = false }
        if dual { Pane(p: right, active: second) { second = true } }
      }
    }.id(language).environment(\.locale, Languages.locale)
      .environment(
        \.layoutDirection,
        Languages.locale.language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
      )
      .font(.system(size: 12)).background(Color(white: mode == .dark ? 0.165 : 0.941))
      .frame(minWidth: dual ? 750 : 625, minHeight: 345).navigationTitle(
        p.address.isEmpty ? "7-Zip" : p.address + "  -  7-Zip"
      )
      .preferredColorScheme(theme == 0 ? nil : theme == 1 ? .light : .dark)
      .onAppear {
        if left.address.isEmpty && !left.busy {
          left.navigate(NSHomeDirectory())
          right.navigate(NSHomeDirectory())
        }
        let a = left
        let b = right
        let split = $dual
        a.refreshOther = { [weak b] in if split.wrappedValue, b?.loading == false { b?.refresh() } }
        b.refreshOther = { [weak a] in if a?.loading == false { a?.refresh() } }
        a.otherDirectory = { [weak b] in split.wrappedValue ? b?.directory : nil }
        b.otherDirectory = { [weak a] in a?.directory }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
          guard NSApp.keyWindow?.sheetParent == nil, NSApp.modalWindow == nil, !p.busy, !p.loading,
            p.sheet == nil, !(NSApp.keyWindow?.firstResponder is NSTextView)
          else { return event }
          let control = event.modifierFlags.contains(.control)
          if control && [99, 118, 96, 97, 98].contains(event.keyCode) { return event }
          if event.modifierFlags.contains(.option),
            let digit = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25].firstIndex(of: Int(event.keyCode))
          {
            FavoriteSlots.activate(digit, in: p, assign: event.modifierFlags.contains(.shift))
            return nil
          }
          switch event.keyCode {
          case 69, 78, 67:
            SelectionCommands.perform(event.keyCode, flags: event.modifierFlags, panel: p)
          case 111 where event.modifierFlags.contains(.option): p.sheet = .foldersHistory
          case 36 where event.modifierFlags.contains(.shift):
            if !p.inside, let file = p.selected.first { NSWorkspace.shared.open(url(file.id)) }
          case 6 where control: if !p.inside, p.selection.count == 1 { p.comment() }
          case 42: p.navigate("/")
          case 48 where dual:
            second.toggle()
            NSApp.keyWindow?.selectNextKeyView(nil)
          case 18 where control || event.modifierFlags.contains(.command): p.viewMode = 1
          case 19 where control || event.modifierFlags.contains(.command): p.viewMode = 2
          case 20 where control || event.modifierFlags.contains(.command): p.viewMode = 3
          case 21 where control || event.modifierFlags.contains(.command): p.viewMode = 4
          case 36 where event.modifierFlags.contains(.option): p.info()
          case 116 where control: p.up()
          case 121 where control: if let item = p.selected.first { p.open(item, force: true) }
          case 45 where control: p.create("Create File")
          case 122: p.sheet = .help
          case 99: p.editor(false)
          case 118: p.editor(true)
          case 120: if p.selection.count == 1 { p.create("Rename") }
          case 96: p.transfer(false)
          case 97: p.transfer(true)
          case 98: p.create("Create Folder")
          case 101: dual.toggle()
          case 15 where control || event.modifierFlags.contains(.command): p.refresh()
          default: return event
          }
          return nil
        }
      }.onDisappear { if let monitor { NSEvent.removeMonitor(monitor) } }
      .onChange(of: language) { _, _ in FinderPreferences().broadcast() }
      .onChange(of: hidden) { _, value in
        for pane in [left, right] where pane.hidden != value {
          pane.hidden = value
          pane.refresh()
        }
      }
      .onReceive(services.$request.compactMap { $0 }) { event in
        DispatchQueue.main.async {
          guard services.request?.id == event.id else { return }
          services.request = nil
          p.handle(event)
        }
      }
      .onOpenURL { p.receivedURL($0) }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification))
    { _ in
      for pane in [left, right] {
        pane.engine.cancel()
        for path in pane.tempPaths { try? fm.removeItem(atPath: path) }
      }
    }
  }
}
@main struct SevenZipApp: App {
  @NSApplicationDelegateAdaptor(FinderServices.self) var services
  var body: some Scene {
    Window("7-Zip", id: "main") { Root().environmentObject(services) }
      .windowStyle(.titleBar).defaultSize(width: 975, height: 620)
  }
}
