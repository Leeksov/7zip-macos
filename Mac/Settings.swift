import SwiftUI
import UniformTypeIdentifiers

// macOS associates applications with content types. Several suffixes may share a type.
private struct Association: Identifiable {
  let type: UTType
  let ext: String
  let current: URL?
  let applications: [URL]
  var id: String { ext }

  static func read() -> [Association] {
    let docs =
      Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
    let ws = NSWorkspace.shared
    return docs.flatMap { $0["CFBundleTypeExtensions"] as? [String] ?? [] }.compactMap { ext in
      guard ext != "*", let type = UTType(filenameExtension: ext) else { return nil }
      let current = ws.urlForApplication(toOpen: type)
      var apps = ws.urlsForApplications(toOpen: type)
      if let current, !apps.contains(current) { apps.insert(current, at: 0) }
      if !apps.contains(Bundle.main.bundleURL) { apps.insert(Bundle.main.bundleURL, at: 0) }
      return Association(type: type, ext: ext, current: current, applications: apps)
    }
  }
}

private struct TranslationInfo {
  var lines = [Int: String]()
  var credits = [String]()
  init(_ code: String) {
    guard
      let file = Bundle.main.url(
        forResource: code, withExtension: code == "en" ? "ttt" : "txt", subdirectory: "Lang"),
      let text = try? String(contentsOf: file, encoding: .utf8)
    else { return }
    var index = -1024
    for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
      .dropFirst()
    {
      if let id = Int(raw) {
        index = id
        continue
      }
      defer { index += 1 }
      if raw.hasPrefix(";") {
        let credit = raw.dropFirst().trimmingCharacters(in: .whitespaces)
        if !credit.isEmpty { credits.append(credit) }
      } else if !raw.trimmingCharacters(in: .whitespaces).isEmpty {
        lines[index] = raw
      }
    }
  }
  static let english = TranslationInfo("en")
  struct Title: Identifiable {
    let id: String
    let name: String
  }
  static let titles: [Title] = {
    var values: [Title] = []
    let system = Locale.current.language.languageCode?.identifier
    for (code, local) in Languages.options {
      let englishName: String = TranslationInfo(code).lines[1] ?? local
      var label = englishName + " : " + local
      if code == "en" { label += "  ---" } else if code == system { label += "  ***" }
      values.append(Title(id: code, name: label))
    }
    values.sort { lhs, rhs in
      if rhs.id == "en" { return false }
      if lhs.id == "en" { return true }
      return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
    }
    return values
  }()

  static func describe(_ code: String) -> String {
    let lang = TranslationInfo(code)
    let count = lang.lines.count
    let total = english.lines.count
    guard total > 0 else { return code }
    var result =
      [(code == "en" ? "-" : code) + " : \(count) / \(total) = \(count * 100 / total)%"]
      + lang.credits
    func difference(_ title: String, _ left: [Int: String], _ right: [Int: String]) {
      let ids = Set(left.keys).subtracting(right.keys)
      if ids.isEmpty { return }
      result.append("\n------ \(title): \(ids.count) :")
      for id in ids.sorted().prefix(50) { result.append("\(id) : " + (left[id] ?? "")) }
    }
    difference(tr("Missing lines"), english.lines, lang.lines)
    difference(tr("Extra lines"), lang.lines, english.lines)
    return result.joined(separator: "\n")
  }
}

private struct ManagerOptions: Equatable {
  static let checks: [(String, String, Bool)] = [
    ("showParent", "Show \"..\" item", true), ("realIcons", "Show real file icons", true),
    ("fullRow", "Full row select", true), ("gridLines", "Show grid lines", false),
    ("singleClick", "Single-click to open an item", false),
    ("alternativeSelection", "Alternative selection mode", false),
    ("systemMenu", "Show system menu", false), ("largePages", "Use large memory pages", false),
    ("hidden", "Show hidden files", false),
    ("dual", "2 Panels", false), ("arcBar", "Archive Toolbar", true),
    ("fileBar", "Standard Toolbar", true),
    ("big", "Large Buttons", true), ("labels", "Show Buttons Text", true),
  ]
  var flags = Dictionary(
    uniqueKeysWithValues: checks.map {
      ($0.0, UserDefaults.standard.object(forKey: $0.0) as? Bool ?? $0.2)
    })
  var theme = UserDefaults.standard.integer(forKey: "theme")
  var language = Languages.code
  var limit = UserDefaults.standard.bool(forKey: "limitMemory")
  var memory = UserDefaults.standard.object(forKey: "memoryGB") as? Int ?? 4
  func save() {
    let defaults = UserDefaults.standard
    for (key, value) in flags { defaults.set(value, forKey: key) }
    defaults.set(theme, forKey: "theme")
    defaults.set(limit, forKey: "limitMemory")
    defaults.set(memory, forKey: "memoryGB")
    defaults.set(language, forKey: "language")
  }
}

struct SettingsDialog: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var mode
  @State private var draft = ManagerOptions()
  @State private var finder = FinderPreferences()
  @State private var folders = FolderPreferences()
  @State private var tools = ToolPreferences()
  @State private var tab = 0
  @State private var associations = [Association]()
  @State private var pending = [UTType: URL]()
  @State private var selection = Set<String>()
  @State private var saving = false
  @State private var failure = ""
  @State private var help = false
  private var line: Color { Color(white: mode == .dark ? 0.39 : 0.73) }
  private var paper: Color { Color(white: mode == .dark ? 0.13 : 1) }
  private var page: Color { Color(white: mode == .dark ? 0.18 : 0.976) }
  private var changed: Bool {
    !pending.isEmpty || draft != ManagerOptions() || finder != FinderPreferences()
      || tools != ToolPreferences() || folders != FolderPreferences()
  }

  private func flags(_ range: Range<Int>) -> some View {
    ForEach(range, id: \.self) { i in
      let (key, label, initial) = ManagerOptions.checks[i]
      Toggle(
        tr(label),
        isOn: Binding(get: { draft.flags[key] ?? initial }, set: { draft.flags[key] = $0 })
      )
      .frame(minHeight: 21, alignment: .leading)
    }
  }

  private var options: some View {
    let ram = ProcessInfo.processInfo.physicalMemory >> 30
    return VStack(alignment: .leading, spacing: 2) {
      flags(0..<6)
      Spacer().frame(height: 8)
      flags(6..<7)
      Spacer().frame(height: 8)
      flags(7..<8).help(tr("Large page support depends on the operating system."))
      Spacer().frame(height: 10)
      Text(tr("Maximum amount of RAM memory usage allowed to unpack archives:"))
      HStack(spacing: 6) {
        Toggle(":", isOn: $draft.limit).accessibilityLabel(tr("Memory usage:"))
        TextField("", value: $draft.memory, format: .number.grouping(.never))
          .multilineTextAlignment(.center).frame(width: 58).disabled(!draft.limit)
        Stepper("", value: $draft.memory, in: 1...65536).labelsHidden().disabled(!draft.limit)
        Text("GB / \(ram) GB (RAM)")
      }.padding(.leading, 15)
      Divider().padding(.vertical, 8)
      Picker(tr("Theme"), selection: $draft.theme) {
        Text(tr("System default")).tag(0)
        Text(tr("Light")).tag(1)
        Text(tr("Dark")).tag(2)
      }.pickerStyle(.radioGroup).horizontalRadioGroupLayout()
      flags(8..<10)
      HStack(alignment: .top, spacing: 14) {
        VStack(alignment: .leading, spacing: 1) { flags(10..<12) }
        VStack(alignment: .leading, spacing: 1) { flags(12..<14) }
      }.padding(.top, 5)
    }
  }

  private var languages: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(tr("Language:"))
      Picker(tr("Language"), selection: $draft.language) {
        ForEach(TranslationInfo.titles) { item in Text(item.name).tag(item.id) }
      }.labelsHidden().frame(width: 290).buttonStyle(.automatic)
      ScrollView {
        Text(TranslationInfo.describe(draft.language)).textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
      }.padding(.top, 4)
    }
  }

  private func stage7Zip() {
    let rows = associations.filter { selection.contains($0.id) }
    let clear = rows.allSatisfy { pending[$0.type] == Bundle.main.bundleURL }
    for row in rows {
      pending[row.type] =
        clear || row.current == Bundle.main.bundleURL ? nil : Bundle.main.bundleURL
    }
  }

  private func application(_ row: Association) -> some View {
    let app = pending[row.type] ?? row.current
    return Menu {
      ForEach(row.applications, id: \.self) { item in
        Button {
          pending[row.type] = item == row.current ? nil : item
        } label: {
          Text((item == app ? "✓  " : "") + item.deletingPathExtension().lastPathComponent)
        }
      }
      if pending[row.type] != nil {
        Divider()
        Button(tr("Cancel")) { pending[row.type] = nil }
      }
    } label: {
      Text(app?.deletingPathExtension().lastPathComponent ?? "—")
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).help(app?.path ?? row.type.identifier)
  }

  private var system: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(tr("Associate 7-Zip with:"))
      HStack(spacing: 0) {
        Spacer().frame(width: 90)
        Button("+") { stage7Zip() }.buttonStyle(DialogButton(width: 58))
          .disabled(selection.isEmpty).frame(width: 160).help(tr("Associate 7-Zip with:"))
        Button(tr("Cancel")) { pending.removeAll() }.buttonStyle(DialogButton(width: 58))
          .disabled(pending.isEmpty).frame(width: 160)
      }
      VStack(spacing: 0) {
        HStack(spacing: 0) {
          Text(tr("Type")).padding(.leading, 7).frame(width: 90, alignment: .leading)
          Divider()
          Text(NSUserName()).frame(width: 160)
          Divider()
          Text("macOS").frame(width: 160)
          Spacer(minLength: 0)
        }.frame(height: 22)
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(associations) { row in
              HStack(spacing: 0) {
                HStack(spacing: 3) {
                  Image(nsImage: NSWorkspace.shared.icon(for: row.type)).resizable().frame(
                    width: 16, height: 16)
                  Text(row.ext)
                }.padding(.leading, 5).frame(width: 90, alignment: .leading)
                application(row).frame(width: 160)
                Text(row.current?.deletingPathExtension().lastPathComponent ?? "—").frame(
                  width: 160)
                Spacer(minLength: 0)
              }.frame(height: 18).lineLimit(1).contentShape(Rectangle())
                .background(
                  selection.contains(row.id)
                    ? Color.blue.opacity(0.26)
                    : pending[row.type] == nil ? Color.clear : Color.blue.opacity(0.12)
                )
                .onTapGesture {
                  if NSEvent.modifierFlags.contains(.command) {
                    if !selection.insert(row.id).inserted { selection.remove(row.id) }
                  } else {
                    selection = [row.id]
                  }
                }
            }
          }
        }
      }.background(paper).overlay(Rectangle().strokeBorder(line))
    }
  }

  @MainActor private func save(close: Bool) async {
    if let error = folders.validationError {
      tab = 2
      failure = error
      return
    }
    if let error = tools.validationError {
      tab = 3
      failure = error
      return
    }
    if draft.limit && !(1...65536).contains(draft.memory) {
      tab = 4
      failure = tr("Memory usage:") + " 1 – 65536 GB"
      return
    }
    saving = true
    defer { saving = false }
    for (type, handler) in pending {
      do {
        try await NSWorkspace.shared.setDefaultApplication(at: handler, toOpen: type)
        pending[type] = nil
      } catch {
        failure = type.identifier + "\n" + error.localizedDescription
        associations = Association.read()
        return
      }
    }
    folders.save()
    tools.save()
    draft.save()
    finder.language = draft.language
    finder.save()
    if close { dismiss() } else { associations = Association.read() }
  }

  private var tabs: some View {
    let labels = [
      tr("System"), "7-Zip", tr("Folders"), tr("Editor"), tr("Settings"), tr("Language"),
    ]
    return HStack(alignment: .bottom, spacing: 0) {
      ForEach(labels.indices, id: \.self) { i in
        Button {
          tab = i
        } label: {
          Text(labels[i]).lineLimit(1).minimumScaleFactor(0.74)
            .padding(.horizontal, 7).frame(height: tab == i ? 22 : 20)
            .background(tab == i ? page : Color.gray.opacity(0.06))
            .overlay(Rectangle().strokeBorder(line.opacity(0.6)))
            .overlay(alignment: .bottom) { if tab == i { page.frame(height: 2).offset(y: 1) } }
        }.buttonStyle(.plain)
      }
      Spacer(minLength: 0)
    }.zIndex(1)
  }

  var body: some View {
    VStack(spacing: 0) {
      tabs
      Group {
        switch tab {
        case 0: system
        case 1: FinderOptions(draft: $finder)
        case 2: FolderOptions(draft: $folders)
        case 3: ExternalToolOptions(draft: $tools)
        case 4: options
        default: languages
        }
      }.frame(width: 450, height: 454, alignment: .topLeading)
        .padding(14).background(page).overlay(Rectangle().strokeBorder(line.opacity(0.6)))
      HStack(spacing: 7) {
        if saving { ProgressView().controlSize(.small) }
        Spacer()
        Button(tr("OK")) { Task { await save(close: true) } }.buttonStyle(
          DialogButton(width: 73, primary: true)
        ).keyboardShortcut(.defaultAction)
        Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(tr("Apply")) { Task { await save(close: false) } }.disabled(!changed)
        Button(tr("Help")) { help = true }
      }.buttonStyle(DialogButton(width: 73)).padding(.top, 8)
    }.frame(width: 478).modifier(DialogWindow(title: tr("Options")))
      .disabled(saving).interactiveDismissDisabled(saving)
      .onAppear { associations = Association.read() }
      .sheet(isPresented: $help) { HelpCenter(topic: "fm/options.htm") }
      .alert(
        "7-Zip", isPresented: Binding(get: { !failure.isEmpty }, set: { if !$0 { failure = "" } })
      ) {
        Button("OK") { failure = "" }
      } message: {
        Text(failure)
      }
  }
}
