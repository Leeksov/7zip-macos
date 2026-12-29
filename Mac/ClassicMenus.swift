import SwiftUI

struct FavoriteSlots: View {
  @ObservedObject var panel: Panel
  @AppStorage("favoriteSlots") private var data = Data()
  private var paths: [Int: String] {
    (try? JSONDecoder().decode([Int: String].self, from: data)) ?? [:]
  }
  static func activate(_ index: Int, in panel: Panel, assign: Bool = false) {
    let store = UserDefaults.standard
    var slots =
      (try? JSONDecoder().decode(
        [Int: String].self, from: store.data(forKey: "favoriteSlots") ?? Data())) ?? [:]
    if assign {
      slots[index] = panel.address
      store.set(try? JSONEncoder().encode(slots), forKey: "favoriteSlots")
    } else if let path = slots[index] {
      panel.navigate(path)
    }
  }
  var body: some View {
    Menu(tr("Favorites")) { entries }.classicMenu()
  }
  @ViewBuilder var entries: some View {
    Menu(tr("Add folder to Favorites as")) {
      ForEach(0..<10, id: \.self) { i in
        Button("\(tr("Bookmark")) \(i)\t⌥⇧\(i)") { Self.activate(i, in: panel, assign: true) }
      }
    }
    Divider()
    ForEach(0..<10, id: \.self) { i in
      Button((paths[i] ?? "–") + "\t⌥\(i)") { Self.activate(i, in: panel) }.disabled(
        paths[i] == nil)
    }
    Divider()
    Button(tr("Clear favorites")) { data = Data() }
  }
}

struct FolderHistory: View {
  @ObservedObject var panel: Panel
  @Environment(\.dismiss) var dismiss
  @State var selected: String?
  var body: some View {
    VStack {
      List(panel.history, id: \.self, selection: $selected) { path in
        Text(path).lineLimit(1).truncationMode(.middle).tag(path)
      }
      HStack {
        Spacer()
        Button("OK") {
          guard let selected else { return }
          panel.sheet = nil
          panel.navigate(selected)
        }.keyboardShortcut(.defaultAction).disabled(selected == nil)
        Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
      }
    }.padding(12).frame(width: 570, height: 325).modifier(
      DialogWindow(title: tr("Folders History")))
  }
}

struct SelectionCommands: View {
  @ObservedObject var panel: Panel
  static func perform(_ key: UInt16, flags: NSEvent.ModifierFlags, panel p: Panel) {
    if key == 67 {
      p.selection = Set(p.rows.map(\.id)).subtracting(p.selection)
      return
    }
    let add = key == 69
    if flags.contains(.shift) {
      p.selection = add ? Set(p.rows.map(\.id)) : []
    } else {
      let ids: [String]
      if flags.contains(.option) {
        guard let first = p.selected.first else { return }
        let ext = url(first.name).pathExtension.lowercased()
        ids = p.rows.filter { url($0.name).pathExtension.lowercased() == ext }.map(\.id)
      } else {
        guard let mask = p.ask(tr("Mask"), "*") else { return }
        ids = p.rows.filter { fnmatch(mask.lowercased(), $0.name.lowercased(), 0) == 0 }.map(\.id)
      }
      if add { p.selection.formUnion(ids) } else { p.selection.subtract(ids) }
    }
  }
  var body: some View {
    Menu(tr("Edit")) { entries }.classicMenu()
  }
  @ViewBuilder var entries: some View {
    Button(tr("Cut") + "\t⌘X") { panel.copySelection(cut: true) }.disabled(
      panel.inside || panel.selection.isEmpty)
    Button(tr("Copy") + "\t⌘C") { panel.copySelection(cut: false) }.disabled(
      panel.selection.isEmpty)
    Button(tr("Paste") + "\t⌘V") { panel.pasteSelection() }
    Button(tr("Copy Names") + "\tCtrl+C") { panel.copyNames() }.disabled(panel.selection.isEmpty)
    Button(tr("Copy Paths")) { panel.copyPaths() }.disabled(panel.selection.isEmpty)
    Divider()
    Button(tr("Select All") + "\t⇧ Num +") { Self.perform(69, flags: .shift, panel: panel) }
    Button(tr("Deselect All") + "\t⇧ Num −") { Self.perform(78, flags: .shift, panel: panel) }
    Button(tr("Invert Selection") + "\tNum *") { Self.perform(67, flags: [], panel: panel) }
    Divider()
    Button(tr("Select…") + "\tNum +") { Self.perform(69, flags: [], panel: panel) }
    Button(tr("Deselect…") + "\tNum −") { Self.perform(78, flags: [], panel: panel) }
    Divider()
    Button(tr("Select by Type") + "\t⌥ Num +") { Self.perform(69, flags: .option, panel: panel) }
    Button(tr("Deselect by Type") + "\t⌥ Num −") {
      Self.perform(78, flags: .option, panel: panel)
    }
  }
}

struct SortCommands: View {
  var archive: Bool
  @AppStorage("sortKey") private var sort = "name"
  var body: some View {
    Picker(tr("Sort"), selection: $sort) {
      Text(tr("Name") + "\tCtrl+F3").tag("name")
      Text(tr("Type") + "\tCtrl+F4").tag("type")
      Text(tr("Modified") + "\tCtrl+F5").tag("modified")
      Text(tr("Size") + "\tCtrl+F6").tag("size")
      if !archive {
        Text(tr("Created")).tag("created")
        Text(tr("Accessed")).tag("accessed")
        Text(tr("Comment")).tag("comment")
        Text(tr("Folders")).tag("folders")
        Text(tr("Files")).tag("files")
      }
      if archive {
        ForEach(
          ["Method", "Block", "Encrypted", "Created", "Accessed", "Host OS", "Offset", "Comment"],
          id: \.self
        ) { key in
          Text(tr(key)).tag("archive." + key)
        }
      }
      Text(tr("Unsorted") + "\tCtrl+F7").tag("none")
    }.pickerStyle(.inline)
  }
}

struct TimeCommands: View {
  @AppStorage("timeUTC") var utc = false
  @AppStorage("timeFormat") private var format = "second"
  var body: some View {
    Menu(Date().formatted(.iso8601.year().month().day())) {
      Toggle("UTC", isOn: $utc)
      Divider()
      Picker(tr("Time"), selection: $format) {
        Text("yyyy-MM-dd").tag("date")
        Text("yyyy-MM-dd HH:mm").tag("minute")
        Text("yyyy-MM-dd HH:mm:ss").tag("second")
        Text("yyyy-MM-dd HH:mm:ss.0000000").tag("seven")
        Text("yyyy-MM-dd HH:mm:ss.000000000").tag("nano")
      }.pickerStyle(.inline)
    }
  }
}

struct SystemActions: View {
  @ObservedObject var p: Panel
  @AppStorage("systemMenu") var enabled = false
  var body: some View {
    if enabled && !p.inside, let first = p.selected.first {
      Divider()
      Menu(tr("Open With")) {
        ForEach(NSWorkspace.shared.urlsForApplications(toOpen: url(first.id)), id: \.self) {
          application in
          Button(application.deletingPathExtension().lastPathComponent) {
            NSWorkspace.shared.open(
              p.selected.map { url($0.id) }, withApplicationAt: application, configuration: .init())
          }
        }
      }
      Button(tr("Copy Path")) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(
          p.selected.map(\.id).joined(separator: "\n"), forType: .string)
      }
      ShareLink(items: p.selected.map { url($0.id) })
    }
  }
}
