import AppKit
import CryptoKit
import SwiftUI

// A volume sequence assigns a size to each part. 7zz repeats the last size.
// Normalize binary suffixes to bytes so the UI and engine use the same units.
enum DialogVolume {
  static let presets = [
    "10M", "100M", "1000M", "650M - CD", "700M - CD", "4092M - FAT",
    "4480M - DVD", "8128M - DVD DL", "23040M - BD",
  ]
  static func sizes(_ text: String) -> [UInt64]? {
    let source = presets.contains(text) ? String(text.prefix { $0 != " " }) : text
    var tokens = source.lowercased().split(whereSeparator: { $0.isWhitespace })[...]
    let units = ["b": 0, "k": 10, "m": 20, "g": 30, "t": 40]
    var parts = [UInt64]()
    while let token = tokens.popFirst() {
      let digits = token.prefix { $0.isASCII && $0.isNumber }
      guard let value = UInt64(digits), value > 0 else { return nil }
      var unit = String(token.dropFirst(digits.count))
      if unit.isEmpty, let next = tokens.first, let first = next.first, first.isLetter {
        unit = String(tokens.removeFirst())
      }
      if unit.count > 1 {
        guard let first = unit.first, "kmgt".contains(first),
          ["b", "ib"].contains(String(unit.dropFirst()))
        else { return nil }
        unit = String(first)
      }
      guard let bits = units[unit.isEmpty ? "b" : unit], value <= (UInt64(Int64.max) >> bits) else {
        return nil
      }
      parts.append(value << bits)
    }
    return parts
  }
  static func switches(_ parts: [UInt64]) -> [String] { parts.map { "-v" + String($0) + "b" } }
}

enum DialogCodec {
  static func levels(_ format: String) -> [Int] {
    switch format {
    case "7z": return Array(0...9)
    case "xz": return Array(1...9)
    case "zip": return [0, 1, 3, 5, 7, 9]
    case "gzip": return [1, 5, 7, 9]
    case "bzip2": return [1, 3, 5, 7, 9]
    default: return [0]
    }
  }

  static func blocks(_ format: String) -> [String] {
    guard format == "7z" || format == "xz" else { return [""] }
    var list = [""]
    if format == "7z" { list.append("off") }
    for power in 0...16 {
      if power < 10 {
        list.append(String(1 << power) + "m")
      } else {
        list.append(String(1 << (power - 10)) + "g")
      }
    }
    list.append("on")
    return list
  }

  static func precisions(_ format: String, _ method: String) -> [(Int, String)] {
    var values: [(Int, String)] = [(-1, tr("Auto"))]
    if format == "zip" {
      values.append((0, "Windows • 100 ns"))
      values.append((1, "Unix • 1 s"))
      values.append((2, "DOS • 2 s"))
    } else if format == "tar" && method == "POSIX" {
      values.append((1, "Unix • 1 s"))
      values.append((19, "1 ms"))
      values.append((22, "1 μs"))
      values.append((0, "Windows • 100 ns"))
      values.append((3, "1 ns"))
    }
    return values
  }
}

enum ArchiveInput {
  static func isDirectory(_ path: String) -> Bool {
    var directory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &directory)
      && directory.boolValue
  }

  static func validPassword(_ value: String) -> Bool {
    value.utf8.count <= 2047 && !value.utf8.contains(0)
      && value.rangeOfCharacter(from: .newlines) == nil
  }

  // Archive output data only. This module is never launched by the macOS app.
  static func bundledModule(in bundle: Bundle = .main) -> URL? {
    guard let module = bundle.url(forResource: "7z", withExtension: "sfx"),
      let properties = try? module.resourceValues(forKeys: [
        .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
      ]),
      properties.isRegularFile == true, properties.isSymbolicLink != true,
      properties.fileSize == 214016,
      let bytes = try? Data(contentsOf: module)
    else { return nil }
    let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    guard digest == "73af2700392aa92bc9342ae63844dfeed157d8d68bd356326a9bddb5e9e312d7" else {
      return nil
    }
    return module
  }
  static func sfxPath(_ path: String, enabled: Bool) -> String {
    let source = path as NSString
    let ext = source.pathExtension.lowercased()
    if enabled {
      return ext == "exe" ? path : (ext == "7z" ? source.deletingPathExtension : path) + ".exe"
    }
    return ext == "exe" ? source.deletingPathExtension + ".7z" : path
  }
}

// Only retain destination directories and explicitly listed non-destructive choices.
// Never serialize a dialog, command line, password, file name, or SFX module path.
private enum DestinationHistory: String {
  case add = "archive.recentDirectories"
  case extract = "extract.recentDirectories"

  var paths: [String] {
    UserDefaults.standard.stringArray(forKey: rawValue) ?? []
  }

  func remember(_ path: String) {
    let directory = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
    let temporary = FileManager.default.temporaryDirectory.standardizedFileURL.path
    guard !directory.hasPrefix(temporary + "/") else { return }
    let previous = paths.filter { $0 != directory }
    UserDefaults.standard.set([directory] + previous.prefix(15), forKey: rawValue)
  }

  func clear() { UserDefaults.standard.removeObject(forKey: rawValue) }
}

private struct CompressionOptions: Codable {
  var level: Int
  var method: String
  var dictionary: Int
  var word: Int
  var block: String
  var threads: Int
  var memoryLimit: String

  private static func key(_ format: String) -> String { "archive.compression." + format }

  static func saved(for format: String) -> Self? {
    guard let data = UserDefaults.standard.data(forKey: key(format)) else { return nil }
    return try? JSONDecoder().decode(Self.self, from: data)
  }

  func save(for format: String) {
    if let data = try? JSONEncoder().encode(self) {
      UserDefaults.standard.set(data, forKey: Self.key(format))
      UserDefaults.standard.set(format, forKey: "archive.lastFormat")
    }
  }
}

private enum DialogColors {
  static func face(_ mode: ColorScheme) -> Color { Color(white: mode == .dark ? 0.165 : 0.941) }
  static func edge(_ mode: ColorScheme) -> Color { Color(white: mode == .dark ? 0.45 : 0.65) }
  static func input(_ mode: ColorScheme) -> Color { Color(white: mode == .dark ? 0.10 : 1) }
}

/// Keep the same button roles and hit targets on older deployment targets.
private struct DialogSurface: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var opaque
  let prominent: Bool

  @ViewBuilder func body(content: Content) -> some View {
    #if compiler(>=6.2)
      if #available(macOS 26, *), !opaque {
        if prominent {
          content.glassEffect(.regular.tint(Color.accentColor).interactive(), in: Capsule())
            .background(Color.accentColor, in: Capsule())
        } else {
          content.glassEffect(.regular.interactive(), in: Capsule())
        }
      } else {
        fallback(content)
      }
    #else
      fallback(content)
    #endif
  }

  private func fallback(_ content: Content) -> some View {
    content.background(prominent ? Color.accentColor : Color(nsColor: .controlColor), in: Capsule())
      .overlay(Capsule().strokeBorder(.primary.opacity(0.10)))
  }
}

private struct DialogSection: ViewModifier {
  @Environment(\.colorScheme) var mode
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
    content.padding(13)
      .background(Color.white.opacity(mode == .dark ? 0.06 : 0.53), in: shape)
      .overlay(shape.strokeBorder(.primary.opacity(mode == .dark ? 0.09 : 0.07)))
  }
}

struct DialogButton: ButtonStyle {
  @AppStorage("macOS27Style") private var modern = false
  @Environment(\.colorScheme) var mode
  @Environment(\.isEnabled) var enabled
  var width: CGFloat = 80
  var primary = false
  @State private var hovered = false
  @ViewBuilder func makeBody(configuration: Configuration) -> some View {
    if modern {
      configuration.label
        .font(.system(size: 13, weight: primary ? .semibold : .regular))
        .lineLimit(1).minimumScaleFactor(0.8)
        .foregroundStyle(primary || mode == .dark ? Color.white : Color.black)
        .padding(.horizontal, width < 60 ? 6 : 12)
        .frame(minWidth: width, minHeight: width < 60 ? 26 : 30)
        .modifier(DialogSurface(prominent: primary))
        .contentShape(Capsule())
        .opacity(enabled ? (configuration.isPressed ? 0.74 : 1) : 0.46)
    } else {
      classic(configuration)
    }
  }

  private func classic(_ configuration: Configuration) -> some View {
    configuration.label.lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 4).frame(
      minWidth: width, minHeight: 24
    )
    .background(Color(white: mode == .dark ? 0.23 : 0.89))
    .backgroundStyle(.clear)
    .overlay(
      Rectangle().fill(Color.blue.opacity(configuration.isPressed ? 0.24 : hovered ? 0.11 : 0))
    )
    .overlay(
      Rectangle().strokeBorder(
        primary || hovered ? Color.blue : DialogColors.edge(mode), lineWidth: primary ? 2 : 1)
    )
    .contentShape(Rectangle()).onHover { hovered = $0 }.opacity(enabled ? 1 : 0.5)
  }
}

private struct DialogInput: TextFieldStyle {
  @Environment(\.colorScheme) var mode
  @Environment(\.isEnabled) var enabled
  func _body(configuration: TextField<Self._Label>) -> some View {
    configuration.textFieldStyle(.plain).padding(.horizontal, 4)
      .frame(height: 22).background(enabled ? DialogColors.input(mode) : DialogColors.face(mode))
      .overlay(Rectangle().strokeBorder(DialogColors.edge(mode)))
  }
}

private struct DialogGroup: GroupBoxStyle {
  @Environment(\.colorScheme) var mode
  func makeBody(configuration: Configuration) -> some View {
    configuration.content.padding(.horizontal, 6).padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .overlay(Rectangle().strokeBorder(DialogColors.edge(mode).opacity(0.55)))
      .overlay(alignment: .topLeading) {
        configuration.label.padding(.horizontal, 4).background(DialogColors.face(mode))
          .offset(x: 8, y: -8)
      }.padding(.top, 8)
  }
}

private struct DialogCheck: ToggleStyle {
  @Environment(\.colorScheme) var mode
  @Environment(\.isEnabled) var enabled
  func makeBody(configuration: Configuration) -> some View {
    Button {
      configuration.isOn.toggle()
    } label: {
      HStack(spacing: 5) {
        Rectangle().fill(configuration.isOn ? Color.blue : DialogColors.input(mode))
          .frame(width: 13, height: 13)
          .overlay(
            Rectangle().strokeBorder(configuration.isOn ? Color.blue : DialogColors.edge(mode))
          )
          .overlay {
            if configuration.isOn {
              Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(
                .white)
            }
          }
        configuration.label
      }.contentShape(Rectangle())
    }.buttonStyle(.plain).opacity(enabled ? 1 : 0.5)
  }
}

struct SheetClose: NSViewRepresentable {
  let action: () -> Void
  class Handler: NSObject {
    var action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func close() { action() }
  }
  func makeCoordinator() -> Handler { Handler(action) }
  func makeNSView(context: Context) -> NSButton {
    let button = NSWindow.standardWindowButton(.closeButton, for: [.titled, .closable])!
    button.target = context.coordinator
    button.action = #selector(Handler.close)
    button.setAccessibilityLabel(tr("Close"))
    return button
  }
  func updateNSView(_ view: NSButton, context: Context) { context.coordinator.action = action }
}

struct DialogWindow: ViewModifier {
  @AppStorage("macOS27Style") private var modern = false
  @Environment(\.colorScheme) var mode
  @Environment(\.dismiss) var dismiss
  @Environment(\.accessibilityReduceTransparency) private var opaque
  var title: String
  var icon: String?

  private var symbol: String {
    if let icon { return icon }
    switch title {
    case tr("Add to archive"): return "archivebox.fill"
    case tr("Extract"): return "tray.and.arrow.down.fill"
    case tr("Benchmark"): return "gauge.with.dots.needle.67percent"
    case tr("Properties"): return "info.circle.fill"
    case tr("Folders History"): return "clock.fill"
    case tr("Last operation"): return "list.bullet.rectangle"
    case tr("Delete Temporary Files"): return "trash.fill"
    case tr("Copy"): return "doc.on.doc.fill"
    case tr("Move"): return "folder.fill"
    case tr("About 7-Zip"): return "app.fill"
    default: return "gearshape.fill"
    }
  }

  @ViewBuilder func body(content: Content) -> some View {
    if modern {
      VStack(spacing: 0) {
        ZStack(alignment: .leading) {
          HStack(spacing: 7) {
            Image(systemName: symbol).symbolRenderingMode(.monochrome)
              .foregroundStyle(Color.accentColor).accessibilityHidden(true)
            Text(title).lineLimit(1).minimumScaleFactor(0.76)
          }
          .font(.system(size: 15, weight: .semibold))
          .frame(maxWidth: .infinity).padding(.horizontal, 34)
          SheetClose(action: { dismiss() }).frame(width: 14, height: 14).padding(.leading, 17)
        }.frame(height: 48)
        content.padding(20)
      }
      .background {
        if opaque {
          Color(nsColor: .windowBackgroundColor)
        } else {
          Rectangle().fill(.regularMaterial)
        }
      }
      .font(.system(size: 13))
      .toggleStyle(.checkbox)
      .textFieldStyle(.roundedBorder)
      .buttonStyle(DialogButton())
    } else {
      classic(content)
    }
  }

  private func classic(_ content: Content) -> some View {
    VStack(spacing: 0) {
      ZStack(alignment: .leading) {
        Text(title).fontWeight(.semibold).frame(maxWidth: .infinity)
        SheetClose(action: { dismiss() }).frame(width: 14, height: 14).padding(.leading, 12)
      }.frame(height: 32).background(Color(white: mode == .dark ? 0.12 : 1))
      content.padding(13)
    }.background(DialogColors.face(mode)).font(.system(size: 12))
      .toggleStyle(DialogCheck()).groupBoxStyle(DialogGroup())
      .textFieldStyle(DialogInput()).buttonStyle(DialogButton())
  }
}

private struct DialogMenu<T: Hashable>: View {
  @AppStorage("macOS27Style") private var modern = false
  @Environment(\.colorScheme) var mode
  @Environment(\.isEnabled) var enabled
  var title: String
  @Binding var value: T
  let items: [(T, String)]
  var pickerAlignment: Alignment = .trailing
  @ViewBuilder var body: some View {
    if modern {
      Picker(title, selection: $value) {
        ForEach(items, id: \.0) { item in
          Text(item.1).lineLimit(1).tag(item.0)
        }
      }.labelsHidden().pickerStyle(.menu).buttonStyle(.automatic)
        .controlSize(.regular).frame(maxWidth: .infinity, alignment: pickerAlignment)
        .accessibilityLabel(title)
    } else {
      classic
    }
  }

  private var classic: some View {
    Menu {
      Picker(title, selection: $value) {
        ForEach(items, id: \.0) { item in Text(item.1).tag(item.0) }
      }.labelsHidden().pickerStyle(.inline)
    } label: {
      HStack {
        Text(items.first { $0.0 == value }?.1 ?? "").lineLimit(1).minimumScaleFactor(0.75)
        Spacer(minLength: 3)
        Image(systemName: "chevron.down").font(.system(size: 10))
      }.foregroundStyle(Color.primary).padding(.horizontal, 6).frame(height: 22)
        .background(Color(white: mode == .dark ? 0.215 : 0.913))
        .overlay(Rectangle().strokeBorder(DialogColors.edge(mode)))
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).opacity(0.02)
      .frame(maxWidth: .infinity).frame(height: 22)
      .overlay {
        HStack {
          Text(items.first { $0.0 == value }?.1 ?? "").lineLimit(1).minimumScaleFactor(0.75)
          Spacer(minLength: 2)
          Image(systemName: "chevron.down").font(.system(size: 10))
        }.padding(.horizontal, 6).frame(height: 22)
          .background(Color(white: mode == .dark ? 0.215 : 0.913))
          .overlay(Rectangle().strokeBorder(DialogColors.edge(mode)))
          .allowsHitTesting(false)
      }
      .accessibilityLabel(title).opacity(enabled ? 1 : 0.55)
  }
}

private struct PathEntry: View {
  @AppStorage("macOS27Style") private var modern = false
  @Binding var path: String
  var folder: Bool
  @State private var recents: [String] = []
  private var history: DestinationHistory { folder ? .extract : .add }
  var body: some View {
    HStack {
      HStack(spacing: 0) {
        TextField("", text: $path)
          .accessibilityLabel(folder ? tr("Extract to") : tr("Archive"))
        Menu {
          ForEach(recents, id: \.self) { directory in
            Button(directory) {
              let name = (path as NSString).lastPathComponent
              path =
                folder || name.isEmpty
                ? directory : (directory as NSString).appendingPathComponent(name)
            }
          }
          Divider()
          Button(tr("Clear History")) {
            history.clear()
            recents = []
          }
        } label: {
          Image(systemName: "chevron.down")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24, height: 22)
        .disabled(recents.isEmpty).help(tr("Folders History"))
        .accessibilityLabel(tr("Folders History"))
      }.onAppear { recents = history.paths }
      Button {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        if folder {
          let panel = NSOpenPanel()
          panel.canChooseDirectories = true
          panel.canChooseFiles = false
          panel.canCreateDirectories = true
          panel.directoryURL = url
          if panel.runModal() == .OK, let chosen = panel.url { path = chosen.path }
        } else {
          let panel = NSSavePanel()
          panel.directoryURL = url.deletingLastPathComponent()
          panel.nameFieldStringValue = url.lastPathComponent
          panel.prompt = tr("Choose")
          if panel.runModal() == .OK, let chosen = panel.url { path = chosen.path }
        }
      } label: {
        if modern { Image(systemName: "folder").font(.system(size: 14)) } else { Text("…") }
      }.buttonStyle(DialogButton(width: 34)).help(tr("Browse")).accessibilityLabel(tr("Browse"))
    }
  }
}

private struct PasswordEntry: View {
  @Binding var password: String
  var visible: Bool
  var body: some View {
    Group {
      if visible { TextField("", text: $password) } else { SecureField("", text: $password) }
    }.accessibilityLabel(tr("Password"))
  }
}

struct DialogButtons: View {
  @AppStorage("macOS27Style") private var modern = false
  @Environment(\.dismiss) private var dismiss
  var help: String
  var run: () -> Void
  @State private var showHelp = false
  var action: String? = nil

  @ViewBuilder var body: some View {
    if modern {
      HStack(spacing: 9) {
        Button {
          showHelp = true
        } label: {
          Image(systemName: "questionmark").font(.system(size: 13, weight: .semibold))
        }.buttonStyle(DialogButton(width: 26))
          .help(tr("Help")).accessibilityLabel(tr("Help"))
          .popover(isPresented: $showHelp) {
            Text(help).frame(width: 350, alignment: .leading).fixedSize(
              horizontal: false, vertical: true
            ).padding()
          }
        Spacer()
        Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(action ?? tr("OK"), action: run)
          .buttonStyle(DialogButton(width: 92, primary: true)).keyboardShortcut(.defaultAction)
      }
    } else {
      classic
    }
  }

  private var classic: some View {
    HStack {
      Spacer()
      Button(tr("OK"), action: run).buttonStyle(DialogButton(primary: true)).keyboardShortcut(
        .defaultAction)
      Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
      Button(tr("Help")) { showHelp = true }
        .popover(isPresented: $showHelp) {
          Text(help).frame(width: 350, alignment: .leading).fixedSize(
            horizontal: false, vertical: true
          ).padding()
        }
    }.buttonStyle(DialogButton())
  }
}

private struct SectionHeading: View {
  @AppStorage("macOS27Style") private var modern = false
  let title: String
  let symbol: String
  var body: some View {
    if modern {
      HStack(spacing: 6) {
        Image(systemName: symbol).foregroundStyle(Color.accentColor).accessibilityHidden(true)
        Text(tr(title))
      }.font(.system(size: 13, weight: .semibold))
    } else {
      Text(tr(title))
    }
  }
}

private func sectionLabel(_ title: String, symbol: String) -> some View {
  SectionHeading(title: title, symbol: symbol)
}

struct ExtractDialog: View {
  @AppStorage("macOS27Style") private var modern = false
  @State private var path: String
  let onRun: (String, [String], String) -> Void
  @State private var password = ""
  @State private var visible = false
  @State private var command = "x"
  @State private var overwrite = "-ask"
  @State private var eliminate = false
  @State private var subfolder = false
  @State private var folder = ""
  @State private var invalid = false
  @State private var invalidPassword = false

  init(path: String, splitPath: Bool = false, onRun: @escaping (String, [String], String) -> Void) {
    let url = URL(fileURLWithPath: path)
    let split = splitPath && path != "/" && !url.lastPathComponent.isEmpty
    _path = State(initialValue: split ? url.deletingLastPathComponent().path : path)
    _folder = State(initialValue: split ? url.lastPathComponent : "")
    _subfolder = State(initialValue: split)
    let prefs = UserDefaults.standard
    _command = State(initialValue: prefs.bool(forKey: "extract.flatten") ? "e" : "x")
    _eliminate = State(initialValue: prefs.bool(forKey: "extract.eliminateDuplicateRoot"))
    let prior = prefs.string(forKey: "extract.conflicts") ?? "-ask"
    _overwrite = State(initialValue: ["-aou", "-aos"].contains(prior) ? prior : "-ask")
    self.onRun = onRun
  }

  private func run() {
    var destination = (path as NSString).expandingTildeInPath
    guard ArchiveInput.validPassword(password) else {
      invalidPassword = true
      return
    }
    guard destination.hasPrefix("/"), !destination.utf8.contains(0),
      !subfolder
        || (!folder.contains("/") && !folder.utf8.contains(0) && !["", ".", ".."].contains(folder))
    else {
      invalid = true
      return
    }
    if subfolder { destination = (destination as NSString).appendingPathComponent(folder) }
    if FileManager.default.fileExists(atPath: destination) && !ArchiveInput.isDirectory(destination)
    {
      invalid = true
      return
    }
    var switches = [command, overwrite]
    if command == "x" && eliminate { switches.append("-spe") }
    let prefs = UserDefaults.standard
    prefs.set(command == "e", forKey: "extract.flatten")
    prefs.set(eliminate, forKey: "extract.eliminateDuplicateRoot")
    // Replacing and renaming existing files require an explicit choice each time.
    prefs.set(
      ["-aou", "-aos"].contains(overwrite) ? overwrite : "-ask", forKey: "extract.conflicts")
    DestinationHistory.extract.remember((path as NSString).expandingTildeInPath)
    onRun(destination, switches, password)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: modern ? 15 : 10) {
      if modern {
        HStack {
          Text(tr("Extract to:")).fontWeight(.medium)
          PathEntry(path: $path, folder: true)
        }
      } else {
        Text(tr("Extract to:"))
        PathEntry(path: $path, folder: true)
      }
      HStack(alignment: .top, spacing: 24) {
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Toggle("", isOn: $subfolder).accessibilityLabel(tr("Subfolder"))
            TextField(tr("Subfolder"), text: $folder).disabled(!subfolder)
          }
          Text(tr("Path mode:"))
          DialogMenu(
            title: tr("Path mode"), value: $command,
            items: [("x", tr("Full pathnames")), ("e", tr("No pathnames"))],
            pickerAlignment: .leading)
          Toggle(tr("Eliminate duplication of root folder"), isOn: $eliminate).disabled(
            command != "x")
          Text(tr("Overwrite mode:"))
          DialogMenu(
            title: tr("Overwrite mode"), value: $overwrite,
            items: [
              ("-ask", tr("Ask before overwrite")),
              ("-aoa", tr("Overwrite without prompt")), ("-aos", tr("Skip existing files")),
              ("-aou", tr("Auto rename")),
              ("-aot", tr("Auto rename existing files")),
            ], pickerAlignment: .leading)
        }.frame(width: modern ? 305 : 290)
        GroupBox {
          VStack(alignment: .leading, spacing: 10) {
            PasswordEntry(password: $password, visible: visible)
            Toggle(tr("Show password"), isOn: $visible)
          }.padding(6)
        } label: {
          sectionLabel("Password", symbol: "lock.fill")
        }
      }
      Divider()
      DialogButtons(
        help: tr(
          "No pathnames puts all files in one folder. Ask before overwrite lets you replace, skip or rename files when names match."
        ), run: run, action: tr("Extract"))
    }.frame(width: modern ? 625 : 589).modifier(DialogWindow(title: tr("Extract")))
      .alert(tr("Password is too long or contains a line break."), isPresented: $invalidPassword) {
        Button(tr("OK")) {}
      }
      .alert(tr("Enter an absolute folder path and a valid subfolder name."), isPresented: $invalid)
    {
      Button(tr("OK")) {}
    }
  }
}

struct AddDialog: View {
  @AppStorage("macOS27Style") private var modern = false
  @State private var path: String
  let onRun: (String, [String], String) -> Void
  @State private var format = "7z"
  @State private var level = 5
  @State private var method = "LZMA2"
  @State private var dictionary = 0
  @State private var word = 0
  @State private var block = ""
  @State private var threads = 0
  @State private var volumes = ""
  @State private var parameters = ""
  @State private var update = ""
  @State private var pathMode = ""
  @State private var precision = -1
  @State private var tinyVolume = false
  @State private var shared = false
  @State private var delete = false
  @State private var password = ""
  @State private var repeatPassword = ""
  @State private var visible = false
  @State private var headers = false
  @State private var encryption = "AES256"
  @State private var links = false
  @State private var hardLinks = false
  @State private var latest = false
  @State private var preserve = false
  @State private var modified = true
  @State private var memoryLimit = ""
  @State private var created = false
  @State private var accessed = false
  @State private var options = false
  @State private var confirm = false
  @State private var message = ""
  @State private var warning = false

  private let inputs: [String]
  @State private var module: URL?
  private var sfx: Bool { module != nil && format == "7z" }

  init(path: String, inputs: [String] = [], onRun: @escaping (String, [String], String) -> Void) {
    self.inputs = inputs
    self.onRun = onRun
    let last = UserDefaults.standard.string(forKey: "archive.lastFormat") ?? "7z"
    let single = inputs.count == 1 && !ArchiveInput.isDirectory(inputs[0])
    let valid = Self.formats.contains(last) && (single || !["gzip", "bzip2", "xz"].contains(last))
    let selected = valid && (path as NSString).pathExtension.lowercased() == "7z" ? last : "7z"
    let choices = Self.defaults(for: selected)
    _format = State(initialValue: selected)
    let suffix = selected == "hash" ? choices.method.lowercased() : selected
    _path = State(initialValue: Self.replacingExtension(of: path, from: "7z", to: suffix))
    _method = State(initialValue: choices.method)
    _level = State(initialValue: choices.level)
    _word = State(initialValue: choices.word)
    _dictionary = State(initialValue: choices.dictionary)
    _threads = State(initialValue: choices.threads)
    _block = State(initialValue: choices.block)
    _memoryLimit = State(initialValue: choices.memoryLimit)
    _headers = State(initialValue: UserDefaults.standard.bool(forKey: "archive.encryptNames"))
  }

  private func enableModule() {
    guard let url = ArchiveInput.bundledModule() else {
      return fail(tr("The bundled 7z.sfx is missing or damaged. Reinstall 7-Zip."))
    }
    module = url
    if !Self.sfxMethods.contains(method) {
      method = "LZMA2"
      dictionary = 0
      word = 0
    }
    update = ""
    path = ArchiveInput.sfxPath(path, enabled: true)
  }

  private func disableModule() {
    module = nil
    path = ArchiveInput.sfxPath(path, enabled: false)
  }

  private var sfxControls: some View {
    HStack {
      Toggle(
        tr("Create SFX archive"),
        isOn: Binding(
          get: { sfx },
          set: { enabled in
            if enabled { enableModule() } else { disableModule() }
          }))
      Spacer()
      Text("Windows").foregroundStyle(.secondary)
    }
    .disabled(format != "7z")
    .help(tr("Create a Windows .exe with the built-in 7z.sfx module."))
  }

  private static let formats = ["7z", "zip", "tar", "wim", "xz", "gzip", "bzip2", "hash"]
  private static let sfxMethods = ["LZMA2", "LZMA", "PPMd", "Copy"]
  private var methods: [String] { sfx ? Self.sfxMethods : Self.methods(for: format) }
  private static func methods(for format: String) -> [String] {
    switch format {
    case "7z": return ["LZMA2", "LZMA", "PPMd", "BZip2", "Deflate", "Deflate64", "Copy"]
    case "hash": return ["SHA256", "SHA1"]
    case "zip": return ["Deflate", "Deflate64", "BZip2", "LZMA", "PPMd"]
    case "tar": return ["GNU", "POSIX"]
    case "xz": return ["LZMA2"]
    case "gzip": return ["Deflate"]
    case "bzip2": return ["BZip2"]
    default: return ["Copy"]
    }
  }
  private static func defaults(for format: String) -> CompressionOptions {
    let available = methods(for: format)
    let storeOnly = ["tar", "wim", "hash"].contains(format)
    guard let saved = CompressionOptions.saved(for: format),
      available.contains(saved.method), DialogCodec.levels(format).contains(saved.level),
      !storeOnly || saved.level == 0,
      (0...1024).contains(saved.dictionary)
        || (saved.method.hasPrefix("LZMA") && [-64, -256].contains(saved.dictionary)),
      (0...273).contains(saved.word),
      (0...ProcessInfo.processInfo.activeProcessorCount).contains(saved.threads),
      ["", "10%", "25%", "50%", "75%", "80%", "90%", "100%"].contains(saved.memoryLimit),
      DialogCodec.blocks(format).contains(saved.block)
    else {
      return CompressionOptions(
        level: storeOnly ? 0 : 5, method: available[0],
        dictionary: 0, word: 0, block: "", threads: 0, memoryLimit: "")
    }
    return saved
  }

  private static func replacingExtension(of path: String, from old: String, to new: String)
    -> String
  {
    let ext = ["gzip": "gz", "bzip2": "bz2", "hash": "sha256"]
    guard old != new, (path as NSString).pathExtension.lowercased() == (ext[old] ?? old) else {
      return path
    }
    return (path as NSString).deletingPathExtension + "." + (ext[new] ?? new)
  }

  private func changeFormat(from old: String, to new: String) {
    if module != nil { disableModule() }
    let prior = old == "hash" ? method.lowercased() : old
    path = Self.replacingExtension(of: path, from: prior, to: new)
    precision = -1
    if new == "hash" {
      delete = false
      update = ""
      volumes = ""
      parameters = ""
    }
    let saved = Self.defaults(for: new)
    method = saved.method
    if new == "hash" && method == "SHA1" {
      path = Self.replacingExtension(of: path, from: "sha256", to: "sha1")
    }
    level = saved.level
    dictionary = saved.dictionary
    word = saved.word
    threads = saved.threads
    block = saved.block
    memoryLimit = saved.memoryLimit
    encryption = "AES256"
  }

  private var encryptable: Bool { format == "7z" || format == "zip" }
  private var compressible: Bool { !["tar", "wim", "hash"].contains(format) }
  private var timeChoices: [(Int, String)] { DialogCodec.precisions(format, method) }
  private var canCreateTime: Bool { format == "7z" || (format == "zip" && precision <= 0) }
  private var canAccessTime: Bool { canCreateTime || (format == "tar" && method == "POSIX") }
  private var canModifyTime: Bool { encryptable || format == "gzip" || format == "tar" }
  private var levels: [(Int, String)] {
    let labels: [Int: String] = [
      0: tr("Store"), 1: tr("Fastest"), 3: tr("Fast"), 5: tr("Normal"), 7: tr("Maximum"),
      9: tr("Ultra"),
    ]
    return DialogCodec.levels(format).map { n in
      let suffix = labels[n].map { " — " + $0 } ?? ""
      return (n, String(n) + suffix)
    }
  }
  private var blockChoices: [(String, String)] {
    DialogCodec.blocks(format).map { token in
      switch token {
      case "": return (token, tr("Auto"))
      case "on": return (token, tr("Solid"))
      case "off": return (token, tr("Non-solid"))
      default:
        return (token, String(token.dropLast()) + " " + tr(token.hasSuffix("m") ? "MB" : "GB"))
      }
    }
  }
  private var lzma: Bool { method.hasPrefix("LZMA") && level != 0 }
  private var allowsLimit: Bool { compressible && level > 0 && method != "Copy" }
  private var dictionaryChoices: [(Int, String)] {
    var choices: [(Int, String)] = [(0, tr("Auto"))]
    if method == "BZip2" {
      for unit in 1...9 {
        let value: Int = unit * 100
        choices.append((value, String(value) + " " + tr("KB")))
      }
    } else if lzma || method == "PPMd" {
      // Existing presets use MiB values. Negative LZMA choices denote KiB.
      if lzma {
        choices.append((-64, "64 " + tr("KB")))
        choices.append((-256, "256 " + tr("KB")))
      }
      let maximum = method == "PPMd" && format == "zip" ? 256 : 1024
      let compact = method == "PPMd" && format == "zip"
      let values: [Int] =
        compact
        ? [1, 2, 4, 8, 16, 32, 64, 128, 256]
        : [1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256, 384, 512, 768, 1024]
      for value in values where value <= maximum {
        choices.append((value, String(value) + " " + tr("MB")))
      }
    }
    return choices
  }
  private var wordChoices: [(Int, String)] {
    var values: [Int] = []
    if method == "PPMd" {
      values =
        format == "zip" ? Array(2...16) : [2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32]
    } else if method.hasPrefix("Deflate") || lzma {
      values = [8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256]
      values.append(lzma ? 273 : (method == "Deflate64" ? 257 : 258))
    }
    return [(0, tr("Auto"))] + values.map { ($0, String($0)) }
  }
  private var processors: Int { ProcessInfo.processInfo.activeProcessorCount }
  private var volume: String {
    volumes.trimmingCharacters(in: .whitespacesAndNewlines)
  }
  private var extra: [String] {
    parameters.split(whereSeparator: { $0.isWhitespace }).map(String.init)
  }
  private func fail(_ reason: String) {
    message = reason
    warning = true
  }

  private func validate() {
    let target = (path as NSString).expandingTildeInPath
    if !target.hasPrefix("/") || target.hasSuffix("/") || target.utf8.contains(0)
      || ArchiveInput.isDirectory(target)
    {
      return fail(tr("Enter an absolute path for the archive."))
    }
    let targetURL = URL(fileURLWithPath: target).standardizedFileURL.resolvingSymlinksInPath()
    if inputs.contains(where: {
      URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath() == targetURL
    }) {
      return fail(tr("The archive cannot replace one of its input files."))
    }
    if !inputs.isEmpty, ["xz", "gzip", "bzip2"].contains(format),
      inputs.count != 1 || ArchiveInput.isDirectory(inputs[0])
    {
      return fail(tr("Select one regular file for this archive format."))
    }
    if sfx, let module {
      guard ArchiveInput.bundledModule() == module, Self.sfxMethods.contains(method)
      else {
        return fail(tr("The bundled 7z.sfx is missing or damaged. Reinstall 7-Zip."))
      }
      guard volume.isEmpty || !delete else {
        return fail(tr("Disable deletion of source files before creating a split SFX archive."))
      }
      guard targetURL.pathExtension.lowercased() == "exe",
        !FileManager.default.fileExists(atPath: target)
      else {
        return fail(tr("Choose a new .exe file for the self-extracting archive."))
      }
    }
    guard ArchiveInput.validPassword(password) else {
      return fail(tr("Password is too long or contains a line break."))
    }
    if format == "zip"
      && (!password.utf8.allSatisfy({ (32...126).contains($0) })
        || (encryption.hasPrefix("AES") && password.utf8.count > 99))
    {
      return fail(
        tr(
          "ZIP passwords must have at most 99 printable ASCII characters. For other passwords, select 7z."
        ))
    }
    if !visible && password != repeatPassword { return fail(tr("Passwords do not match")) }
    if !encryptable && !password.isEmpty {
      return fail(
        tr("This format does not support encryption. Choose 7z or zip or remove the password."))
    }
    guard let parts = DialogVolume.sizes(volume) else {
      return fail(tr("Enter a volume size, e.g. 100M."))
    }
    if format == "hash", FileManager.default.fileExists(atPath: target) {
      return fail(tr("Choose a new checksum file."))
    }
    if !sfx
      && !extra.allSatisfy({ !$0.hasPrefix("-") && !$0.hasPrefix("@") && !$0.utf8.contains(0) })
    {
      return fail(tr("Enter method options without -m, e.g. fb=64."))
    }
    if let last = parts.last, last < 102400 { tinyVolume = true } else { confirmDeletion() }
  }

  private func confirmDeletion() {
    if delete || update == "-uq0x1z1" { confirm = true } else { run() }
  }

  private func run() {
    guard let parts = DialogVolume.sizes(volume) else { return }
    var switches = ["-t" + format]
    if sfx, let module { switches.append("-sfx" + module.path) }
    if compressible { switches.append("-mx=\(level)") }
    if level != 0 {
      if format == "7z" {
        switches.append("-m0=" + method)

      } else if format == "zip" {
        switches.append("-mm=" + method)
      }
      if (format == "7z" || format == "xz") && !block.isEmpty {
        switches.append(block == "on" ? "-ms" : "-ms=" + block)
      }
      let prefix = format == "7z" ? "-m0" : "-m"
      if lzma && dictionary < 0 {
        switches.append(prefix + "d=" + String(-dictionary) + "k")
      } else if dictionary > 0 {
        let key = method == "PPMd" ? "mem=" : "d="
        switches.append(prefix + key + String(dictionary) + (method == "BZip2" ? "k" : "m"))
      }
      if word > 0 { switches.append(prefix + (method == "PPMd" ? "o=" : "fb=") + String(word)) }
      if allowsLimit && !memoryLimit.isEmpty { switches.append("-mmemuse=" + memoryLimit) }
      if compressible && format != "gzip" && method != "Copy" && threads > 0 {
        switches.append("-mmt=\(threads)")
      }
    }
    if format == "tar" || format == "hash" { switches.append("-mm=" + method) }
    if !update.isEmpty { switches.append(update) }
    switches += DialogVolume.switches(parts)
    if !pathMode.isEmpty { switches.append(pathMode) }
    if shared { switches.append("-ssw") }
    if delete { switches.append("-sdel") }
    if links { switches.append("-snl") }
    if hardLinks && ["tar", "wim"].contains(format) { switches.append("-snh") }
    if latest { switches.append("-stl") }
    if preserve { switches.append("-ssp") }
    if precision >= 0 && timeChoices.contains(where: { $0.0 == precision }) {
      switches.append("-mtp=" + String(precision))
    }
    if canModifyTime && !modified { switches.append("-mtm=off") }
    if canCreateTime && created { switches.append("-mtc=on") }
    if canAccessTime && accessed { switches.append("-mta=on") }
    if !password.isEmpty {
      if format == "7z" && headers { switches.append("-mhe=on") }
      if format == "zip" { switches.append("-mem=" + encryption) }
    }
    if !sfx { switches += extra.map { "-m" + $0 } }
    let target = (path as NSString).expandingTildeInPath
    DestinationHistory.add.remember((target as NSString).deletingLastPathComponent)
    CompressionOptions(
      level: level, method: method, dictionary: dictionary, word: word,
      block: block, threads: threads, memoryLimit: memoryLimit
    ).save(for: format)
    if format == "7z" && !password.isEmpty {
      UserDefaults.standard.set(headers, forKey: "archive.encryptNames")
    }
    onRun(target, switches, password)
  }

  private func row<T: Hashable>(_ label: String, _ value: Binding<T>, _ items: [(T, String)])
    -> some View
  {
    HStack {
      Text(label).lineLimit(2).minimumScaleFactor(0.82).frame(
        width: modern ? 153 : 140, alignment: .leading)
      DialogMenu(title: label, value: value, items: items)
    }
  }

  // Estimates adapted from CCompressDialog::GetMemoryUsage_Threads_Dict_DecompMem.
  private var memory: (String, String) {
    let n = threads == 0 ? processors : threads
    if level == 0 || method == "Copy" { return ("1 " + tr("MB"), "1 " + tr("MB")) }
    if method.hasPrefix("Deflate") {
      return ("≈ \(4*n + (format == "zip" && n > 1 ? n*64 : 0)) " + tr("MB"), "2 " + tr("MB"))
    }
    if method == "BZip2" {
      return ("≈ \(10*n + (format == "zip" && n > 1 ? n*64 : 0)) " + tr("MB"), "7 " + tr("MB"))
    }
    if method == "PPMd" {
      let size = (dictionary == 0 ? 1 << (level - 1) : dictionary) + 2
      let packed = format == "zip" ? (size + (n > 1 ? 64 : 0)) * n : size
      return ("≈ \(packed) " + tr("MB"), "≈ \(size) " + tr("MB"))
    }
    guard lzma else { return ("—", "—") }
    let defaults: [Int: Double] = [
      1: 0.25, 2: 1, 3: 4, 4: 16, 5: 32, 6: 64, 7: 128, 8: 256, 9: 256,
    ]
    let d: Double
    if dictionary < 0 {
      d = Double(-dictionary) / 1024.0
    } else {
      d = dictionary > 0 ? Double(dictionary) : (defaults[level] ?? 32)
    }
    let pair = level >= 5 && n > 1
    let serial = method == "LZMA" && format != "zip"
    let workers: Int = serial ? 1 : max(1, n / (pair ? 2 : 1))
    let scale: Double = d > 32 ? 1 : 2
    let hash: Double = max(level < 5 ? 1.0 : 0.25, d * scale)
    let tree: Double = level >= 5 ? 8 : 4
    let base: Double = hash + d * tree + (pair ? 8.0 : 2.0)
    let chunk: Double = max(d, min(256.0, max(1.0, d * 4.0)))
    var total: Double = level == 9 ? 29 : 0
    if workers == 1 || method == "LZMA" {
      let buffers: Double = (d + 0.0625 + (pair ? 1.0 : 0.0)) * 1.5
      let extra: Double = workers > 1 ? 64 : 0
      total += Double(workers) * (base + buffers + extra)
    } else {
      let queued = workers + workers / 8 + 1
      total += Double(workers) * (base + chunk)
      total += Double(queued) * chunk
    }
    return ("≈ \(Int(ceil(total))) " + tr("MB"), "≈ \(Int(ceil(d+2))) " + tr("MB"))
  }

  private var memoryRows: some View {
    VStack(spacing: 4) {
      HStack {
        Text(tr("Memory usage for Compressing:")).lineLimit(2).minimumScaleFactor(0.8)
        Spacer(minLength: 0)
        Text(memory.0).fixedSize()
        DialogMenu(
          title: tr("Memory usage for Compressing:"), value: $memoryLimit,
          items: [("", tr("Auto"))]
            + ["10%", "25%", "50%", "75%", "80%", "90%", "100%"].map { ($0, $0) }
        )
        .frame(width: modern ? 89 : 72).disabled(!allowsLimit)
      }
      HStack {
        Text(tr("Memory usage for Decompressing:"))
        Spacer()
        Text(memory.1)
      }
    }.help(tr("Estimate for the selected method without extra parameters"))
  }

  private var compression: some View {
    VStack(alignment: .leading, spacing: modern ? 10 : 9) {
      if modern { sectionLabel("Compression", symbol: "slider.horizontal.3") }
      row(tr("Archive format:"), $format, Self.formats.map { ($0, $0) })
        .onChange(of: format) { old, new in changeFormat(from: old, to: new) }
      row(tr("Compression level:"), $level, levels).disabled(!compressible)
      row(
        tr("Compression method:"),
        Binding(
          get: { method },
          set: { choice in
            if method != choice {
              if format == "hash" {
                path = Self.replacingExtension(
                  of: path, from: method.lowercased(), to: choice.lowercased())
              }
              precision = -1
              method = choice
              dictionary = 0
              word = 0
            }
          }), methods.map { ($0, $0) }
      )
      .disabled(methods.count == 1 || (level == 0 && compressible))
      row(tr("Dictionary size:"), $dictionary, dictionaryChoices).disabled(
        dictionaryChoices.count < 2 || level == 0)
      row(tr(method == "PPMd" ? "Order:" : "Word size:"), $word, wordChoices).disabled(
        wordChoices.count < 2 || level == 0)
      row(tr("Solid block size:"), $block, blockChoices).disabled(
        blockChoices.count < 2 || level == 0)
      row(
        tr("Number of CPU threads:"), $threads,
        [(0, tr("Auto") + " / \(processors)")] + (1...processors).map { ($0, String($0)) }
      )
      .disabled(!compressible || level == 0 || format == "gzip" || method == "Copy")
      if modern {
        Divider()
        memoryRows.font(.system(size: 12)).foregroundStyle(.secondary)
        Divider()
        HStack {
          Text(tr("Split to volumes, bytes:")).lineLimit(2).minimumScaleFactor(0.82)
            .frame(width: 153, alignment: .leading)
          volumeInput
        }
        HStack {
          Text(tr("Parameters:")).frame(width: 153, alignment: .leading)
          parameterInput
        }
      } else {
        memoryRows
        Text(tr("Split to volumes, bytes:"))
        volumeInput
        Text(tr("Parameters:"))
        parameterInput
        optionsButton
      }
    }.frame(width: modern ? 344 : 330)
  }

  private var volumeInput: some View {
    HStack {
      TextField(tr("e.g. 100M"), text: $volumes)
      Menu("") {
        Button(tr("Do not split")) { volumes = "" }
        ForEach(DialogVolume.presets, id: \.self) { size in
          Button(size) { volumes = size }
        }
      }.menuStyle(.borderlessButton).buttonStyle(.plain).frame(width: 26)
    }.disabled(format == "hash").help(
      tr("Separate sizes with spaces. The final size repeats."))
  }

  @ViewBuilder private var parameterInput: some View {
    if sfx {
      TextField(tr("Managed by 7z.sfx"), text: .constant("")).disabled(true)
    } else {
      TextField(tr("e.g. mc=32"), text: $parameters)
    }
  }

  private var optionsButton: some View {
    Button(tr("Options…")) { options = true }.popover(isPresented: $options) { advanced }
  }

  private var advanced: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(tr("Options")).font(.headline)
      Toggle(tr("Store symbolic links"), isOn: $links)
      Toggle(tr("Store hard links"), isOn: $hardLinks).disabled(
        !["tar", "wim"].contains(format))
      Divider()
      Text(tr("Time")).font(.headline)
      row(tr("Timestamp precision:"), $precision, timeChoices).disabled(timeChoices.count < 2)
      Toggle(tr("Store modification time"), isOn: $modified).disabled(!canModifyTime)
      Toggle(tr("Store creation time"), isOn: $created).disabled(!canCreateTime)
      Toggle(tr("Store last access time"), isOn: $accessed).disabled(!canAccessTime)
      Toggle(tr("Set archive time to latest file time"), isOn: $latest)
      Toggle(tr("Do not change source files last access time"), isOn: $preserve)
      HStack {
        Spacer()
        Button(tr("OK")) { options = false }
      }
    }.padding().frame(width: 390)
  }

  private var settings: some View {
    VStack(alignment: .leading, spacing: 10) {
      row(
        tr("Update mode:"), $update,
        [
          ("", tr("Add and replace files")), ("-ux1z1", tr("Update and add files")),
          ("-ur0x1z1", tr("Freshen existing files")), ("-uq0x1z1", tr("Synchronize files")),
        ]
      ).disabled(sfx || format == "hash")
      row(
        tr("Path mode:"), $pathMode,
        [
          ("", tr("Relative pathnames")), ("-spf2", tr("Full pathnames")),
          ("-spf", tr("Absolute pathnames")),
        ])
      GroupBox {
        VStack(alignment: .leading, spacing: 9) {
          sfxControls
          Toggle(tr("Compress shared files"), isOn: $shared)
          Toggle(tr("Delete files after compression"), isOn: $delete).disabled(format == "hash")
        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
      } label: {
        sectionLabel("Options", symbol: "switch.2")
      }
      GroupBox {
        VStack(alignment: .leading, spacing: 8) {
          Text(tr("Enter password:"))
          PasswordEntry(password: $password, visible: visible)
          Text(tr("Reenter password:")).disabled(visible)
          SecureField("", text: $repeatPassword).disabled(visible)
          Toggle(tr("Show password"), isOn: $visible)
          row(
            tr("Encryption method:"), $encryption,
            format == "zip"
              ? [
                ("AES256", "AES-256"), ("AES192", "AES-192"), ("AES128", "AES-128"),
                ("ZipCrypto", "ZipCrypto"),
              ] : [("AES256", "AES-256")]
          ).disabled(format != "zip")
          Toggle(tr("Encrypt file names"), isOn: $headers).disabled(
            format != "7z" || password.isEmpty)
        }.padding(6)
      } label: {
        sectionLabel("Encryption", symbol: "lock.fill")
      }
      .disabled(!encryptable && password.isEmpty && repeatPassword.isEmpty)
    }.frame(width: modern ? 368 : 346)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: modern ? 16 : 12) {
      HStack {
        Text(tr("Archive:")).fontWeight(modern ? .medium : nil)
        PathEntry(path: $path, folder: false)
      }
      HStack(alignment: .top, spacing: modern ? 18 : 24) {
        if modern {
          compression.modifier(DialogSection())
        } else {
          compression
        }
        settings
      }
      Divider()
      HStack {
        if modern { optionsButton }
        DialogButtons(
          help: tr(
            "7z and zip support encryption. For gzip, bzip2 and xz choose a single file. Use K, M, G or T for volumes. Separate sizes with spaces, e.g. 10M 100M. The final size repeats. Enter method options separated by spaces, without -m."
          ), run: validate, action: tr("Add"))
      }
    }.modifier(DialogWindow(title: tr("Add to archive")))
      .alert(message, isPresented: $warning) { Button(tr("OK")) {} }
      .alert(tr("Split to volumes, bytes:"), isPresented: $tinyVolume) {
        Button(tr("Continue"), action: confirmDeletion)
        Button(tr("Cancel"), role: .cancel) {}
      } message: {
        Text(tr("The final volume size is below 100 KB. This can create many files. Continue?"))
      }
      .alert(tr("Confirm Multiple File Delete"), isPresented: $confirm) {
        Button(tr("Continue"), role: .destructive, action: run)
        Button(tr("Cancel"), role: .cancel) {}
      } message: {
        Text(
          (delete ? tr("7-Zip will delete the source files after compression.") + " " : "")
            + (update == "-uq0x1z1" ? tr("Synchronization may delete archive entries.") : ""))
      }
  }
}
