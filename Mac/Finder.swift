import SwiftUI

/// Only presentation settings are shared with the extension. Finder file paths,
/// passwords and selections must never enter distributed notifications.
struct FinderPreferences: Equatable, Codable {
  static let storage = "FinderMenu.v1"
  static let signal = Notification.Name("local.sevenzip.filemanager.finder.presentation")
  static let query = Notification.Name("local.sevenzip.filemanager.finder.requestPresentation")
  var cascade = true
  var icons = true
  var deduplicate = true
  var disabled: Set<String> = ["crc-root"]
  var language = "en"

  init() {
    if let data = UserDefaults.standard.data(forKey: Self.storage),
      let stored = try? JSONDecoder().decode(Self.self, from: data)
    {
      self = stored
    }
    language = Languages.code
  }

  func save() {
    var copy = self
    copy.language = Languages.code
    guard let data = try? JSONEncoder().encode(copy) else { return }
    UserDefaults.standard.set(data, forKey: Self.storage)
    copy.broadcast()
  }

  func broadcast() {
    guard let data = try? JSONEncoder().encode(self),
      let payload = String(data: data, encoding: .utf8)
    else { return }
    DistributedNotificationCenter.default().postNotificationName(
      Self.signal, object: payload, userInfo: nil, deliverImmediately: true)
  }
}

struct FinderRequest: Identifiable {
  let id = UUID()
  let action: String
  let paths: [String]

  static let algorithms = [
    "CRC32", "CRC64", "XXH64", "MD5", "SHA1", "SHA256", "SHA384", "SHA512", "SHA3-256", "BLAKE2sp",
  ]
  static let forcedTypes = Dictionary(
    uniqueKeysWithValues: ArchiveNaming.openTypes.map { ($0.1, $0.0) })
  static let basic: Set<String> = [
    "mail", "mail-7z", "mail-zip",
    "open", "extract", "here", "folder", "test", "add", "7z", "zip", "hash", "sha256-file",
    "checksum-test",
  ]
  var algorithm: String? {
    if action == "hash" { return "*" }
    return Self.algorithms.first { action == "hash-" + $0.lowercased() }
  }
  static func decode(_ input: URL) -> FinderRequest? {
    guard input.scheme == "sevenzip-local", let action = input.host, input.port == nil,
      input.user == nil, input.password == nil, input.path.isEmpty, input.fragment == nil,
      let query = URLComponents(url: input, resolvingAgainstBaseURL: false)?.queryItems,
      !query.isEmpty, query.allSatisfy({ $0.name == "path" && $0.value != nil })
    else { return nil }
    let paths = query.compactMap(\.value)
    let request = FinderRequest(action: action, paths: paths)
    guard basic.contains(action) || request.algorithm != nil || forcedTypes[action] != nil,
      (action != "open" && forcedTypes[action] == nil) || paths.count == 1,
      paths.allSatisfy({ $0.hasPrefix("/") && !$0.utf8.contains(0) && fm.fileExists(atPath: $0) })
    else { return nil }
    return request
  }
}

final class FinderServices: NSObject, NSApplicationDelegate, ObservableObject {
  var activePanels = [Panel]()
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if activePanels.contains(where: { $0.busy }) {
      let alert = NSAlert()
      alert.messageText = tr("An operation is still running.")
      alert.informativeText = tr("Wait for completion or cancel the operation before quitting.")
      alert.runModal()
      return .terminateCancel
    }
    let pending = activePanels.flatMap(\.unsavedFiles)
    guard !pending.isEmpty else { return .terminateNow }
    let alert = NSAlert()
    alert.messageText = tr("Some changes have not been saved to the archive.")
    alert.informativeText = pending.prefix(8).map { url($0).lastPathComponent }.joined(
      separator: "\n")
    alert.addButton(withTitle: tr("Save Copies…"))
    alert.addButton(withTitle: tr("Cancel"))
    alert.addButton(withTitle: tr("Discard Changes")).hasDestructiveAction = true
    switch alert.runModal() {
    case .alertFirstButtonReturn:
      let picker = NSOpenPanel()
      picker.canCreateDirectories = true
      picker.canChooseDirectories = true
      picker.canChooseFiles = false
      guard picker.runModal() == .OK, let destination = picker.url else { return .terminateCancel }
      do {
        for file in pending {
          let src = url(file)
          var dst = destination.appendingPathComponent(src.lastPathComponent)
          var i = 1
          while fm.fileExists(atPath: dst.path) {
            dst = destination.appendingPathComponent("\(i)-" + src.lastPathComponent)
            i += 1
          }
          try fm.copyItem(at: src, to: dst)
          guard fm.contentsEqual(atPath: file, andPath: dst.path) else {
            throw CocoaError(.fileWriteUnknown)
          }
        }
      } catch {
        NSAlert(error: error).runModal()
        return .terminateCancel
      }
    case .alertThirdButtonReturn: break
    default: return .terminateCancel
    }
    for panel in activePanels { for file in pending { panel.forgetEdits(at: file) } }
    return .terminateNow
  }
  @Published var request: FinderRequest?
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.servicesProvider = self
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(reply(_:)), name: FinderPreferences.query, object: nil)
    FinderPreferences().broadcast()
  }
  @objc private func reply(_ notification: Notification) {
    FinderPreferences().broadcast()
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

  @objc func sevenZip(
    _ pasteboard: NSPasteboard, userData: String,
    error: AutoreleasingUnsafeMutablePointer<NSString?>
  ) {
    let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    var files =
      (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL])?.map(\.path)
      ?? []
    if files.isEmpty {
      files =
        pasteboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType"))
        as? [String] ?? []
    }
    guard !files.isEmpty else {
      error.pointee = tr("Select files") as NSString
      return
    }
    request = FinderRequest(action: userData, paths: files)
    NSApp.activate(ignoringOtherApps: true)
    NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
  }
}

extension Panel {
  func receivedURL(_ input: URL) {
    guard sheet == nil, !busy else { return }
    if input.isFileURL {
      navigate(input.path)
      return
    }
    guard let request = FinderRequest.decode(input), !busy, sheet == nil else { return }
    // A URL may come from outside Finder. Confirm before performing any write.
    let action = request.action
    if ["here", "folder", "7z", "zip", "sha256-file", "mail", "mail-7z", "mail-zip"].contains(
      action)
    {
      let command: String
      switch action {
      case "here", "folder": command = tr("Extract")
      case "mail", "mail-7z", "mail-zip": command = tr("Compress and email…")
      case "sha256-file": command = "SHA-256 → .sha256"
      default: command = tr("Add to archive…") + " (" + action + ")"
      }
      let extra = request.paths.count > 5 ? "\n… (\(request.paths.count))" : ""
      guard
        ask(command + "\n" + request.paths.prefix(5).joined(separator: "\n") + extra, confirm: true)
          != nil
      else { return }
    }
    handle(request)
  }

  func createChecksums(_ paths: [String]) {
    guard let first = paths.first, paths.allSatisfy({ parent($0) == parent(first) }) else {
      message(tr("Select files"))
      return
    }
    let folder = parent(first)
    let stem = ArchiveNaming.base(paths.map(url), hash: true)
    let dest = child(folder, stem + ".sha256")
    guard !fm.fileExists(atPath: dest) else {
      show(CocoaError(.fileWriteFileExists).localizedDescription + "\n" + dest)
      return
    }
    run(
      ["a", "-thash", "-scrcSHA256", "-spd", "--", dest] + paths.map { url($0).lastPathComponent },
      cwd: folder
    ) {
      [self] _, _ in changed()
    }
  }

  func verifyChecksums(_ paths: ArraySlice<String>, _ results: String = "") {
    guard let file = paths.first else {
      show(tr("No errors") + "\n" + results)
      return
    }
    run(["t", "-thash", "-spd", "--", file], cwd: parent(file)) { [self] out, _ in
      verifyChecksums(paths.dropFirst(), results + out)
    }
  }

  func extractHere(_ paths: ArraySlice<String>) {
    guard let first = paths.first else {
      if !inside { changed() }
      return
    }
    run(
      ["x", "-aou", "-spd", "-bsp1", "-o" + parent(first), "--", first],
      cwd: fm.temporaryDirectory.path
    ) { [self] _, _ in
      extractHere(paths.dropFirst())
    }
  }
  func prepareMail(_ paths: [String], format: String) {
    guard !paths.isEmpty else { return }
    let scratch = fm.temporaryDirectory.appendingPathComponent(
      "7-Zip-" + UUID().uuidString, isDirectory: true)
    do {
      try fm.createDirectory(
        at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    } catch {
      show(error.localizedDescription)
      return
    }
    tempPaths.append(scratch.path)
    incoming = paths
    let stem = ArchiveNaming.base(paths.map(url))
    let ext = format == "mail-zip" ? "zip" : "7z"
    mailTarget = scratch.appendingPathComponent(stem + "." + ext).path
    if format == "mail" {
      sheet = .mail
    } else {
      compressForEmail(mailTarget, ["-t" + ext, "-mx=5"], "")
    }
  }

  /// Create a new attachment only. Updating an existing archive could include
  /// unrelated files in the draft. No recipient is supplied and no mail is sent.
  func compressForEmail(_ path: String, _ switches: [String], _ pw: String) {
    sheet = nil
    guard let first = incoming.first else { return }
    let base = parent(first)
    let absolute = switches.contains("-spf") || switches.contains("-spf2")
    let relative = incoming.map {
      !absolute && parent($0) == base ? "./" + url($0).lastPathComponent : $0
    }
    let destination = url(path)
    let split = switches.contains { $0.hasPrefix("-v") }
    func volumes() -> [URL] {
      let dir = destination.deletingLastPathComponent()
      let prefix = destination.lastPathComponent + "."
      return ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter
      {
        let name = $0.lastPathComponent
        return name.hasPrefix(prefix) && name.count >= prefix.count + 3
          && name.dropFirst(prefix.count).allSatisfy(\.isNumber)
      }.sorted {
        $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
      }
    }
    guard !fm.fileExists(atPath: path), !split || volumes().isEmpty else {
      show(CocoaError(.fileWriteFileExists).localizedDescription + "\n" + path)
      return
    }
    // A temporary attachment must never become the only copy of the input.
    if switches.contains("-sdel") {
      show(
        tr("Delete files after compression") + " — "
          + tr("The operation is not supported for this folder."))
      return
    }
    func compose(_ attachments: [URL]) {
      guard !attachments.isEmpty, attachments.allSatisfy({ fm.fileExists(atPath: $0.path) }) else {
        show(CocoaError(.fileReadNoSuchFile).localizedDescription)
        return
      }
      #if FINDER_MENU_TESTS
        report = attachments.map(\.path).joined(separator: "\n")
      #else
        guard let service = NSSharingService(named: .composeEmail),
          service.canPerform(withItems: attachments)
        else {
          show(
            tr("Compress and email…") + "\n" + CocoaError(.featureUnsupported).localizedDescription
              + "\n" + path)
          return
        }
        service.perform(withItems: attachments)
      #endif
    }
    if createVolumesIfNeeded(
      path: path, switches: switches, paths: relative, base: base, password: pw, completed: compose)
    {
      return
    }
    run(["a", "-bsp1", "-spd"] + switches + ["--", path] + relative, pw, cwd: base) { _, _ in
      compose(split ? volumes() : [destination])
    }
  }

  func quickAdd(_ paths: [String], _ format: String) {
    guard let first = paths.first else { return }
    let stem = ArchiveNaming.base(paths.map(url))
    let path = child(parent(first), stem + "." + format)
    if fm.fileExists(atPath: path) && ask(tr("Update archive?") + "\n" + path, confirm: true) == nil
    {
      return
    }
    incoming = paths
    compress(path, ["-t" + format, "-mx=5"], "")
  }
  func unpackFolders(_ paths: ArraySlice<String>) {
    guard let path = paths.first else {
      refresh()
      return
    }
    let dest = child(parent(path), ArchiveNaming.folder(url(path)))
    let switches = FinderPreferences().deduplicate ? ["-spe"] : []
    run(["x", "-aou"] + switches + ["-spd", "-bsp1", "-o" + dest, "--", path]) { [self] _, _ in
      unpackFolders(paths.dropFirst())
    }
  }
  func handle(_ action: FinderRequest) {
    guard !busy, sheet == nil, let first = action.paths.first else {
      NSSound.beep()
      return
    }
    if let type = FinderRequest.forcedTypes[action.action] {
      load(first, type: type)
      return
    }
    if action.action == "open" {
      navigate(first)
      return
    }
    if let method = action.algorithm {
      run(["h", "-scrc" + method, "-spd", "--"] + action.paths, cwd: parent(first)) {
        [self] out, _ in show(out)
      }
      return
    }
    if action.action == "checksum-test" {
      verifyChecksums(action.paths[...])
      return
    }
    // Finder may grant access to specific files without granting directory
    // enumeration. Work directly from the selection, including mixed folders.
    switch action.action {
    case "mail", "mail-7z", "mail-zip":
      prepareMail(action.paths, format: action.action)
      return
    case "add":
      presentFinderSelection(action.paths)
      add(action.paths)
      return
    case "zip", "7z":
      quickAdd(action.paths, action.action)
      return
    case "folder":
      unpackFolders(action.paths[...])
      return
    case "sha256-file":
      createChecksums(action.paths)
      return
    case "here":
      extractHere(action.paths[...])
      return
    default: break
    }
    presentFinderSelection(action.paths)
    switch action.action {
    case "extract": sheet = .extract
    case "test": test()
    default: break
    }
  }
}

/// Keep the in-app shell menu aligned with Finder. Work on the actual
/// panel selection so this also supports hidden items and Flat View.
struct ArchiveMenu: View {
  @ObservedObject var p: Panel

  private struct Selection {
    let paths: [String]
    let base: String
    let hashBase: String
    let dir: String
    let includesFolder: Bool
    let commonParent: Bool

    init(_ entries: [Entry]) {
      paths = entries.map(\.id)
      includesFolder = entries.contains(where: { $0.folder })
      let files = entries.map { URL(fileURLWithPath: $0.id, isDirectory: $0.folder) }
      base = ArchiveNaming.display(ArchiveNaming.base(files))
      hashBase = ArchiveNaming.display(ArchiveNaming.base(files, hash: true))
      dir = files.count == 1 ? ArchiveNaming.display(ArchiveNaming.folder(files[0])) : "*"
      let firstParent = files.first?.deletingLastPathComponent()
      commonParent = files.allSatisfy { $0.deletingLastPathComponent() == firstParent }
    }
  }

  private func checksums(_ items: Selection) -> some View {
    Menu("CRC SHA") {
      ForEach(FinderRequest.algorithms + ["*"], id: \.self) { method in
        Button(method) {
          p.run(["h", "-scrc" + method, "-spd", "--"] + items.paths) { out, _ in p.show(out) }
        }
      }
      if items.commonParent || !items.includesFolder { Divider() }
      if items.commonParent {
        Button("SHA-256 → “" + items.hashBase + ".sha256”") { p.createChecksums(items.paths) }
      }
      if !items.includesFolder {
        Button(tr("Calculate checksum") + " · " + tr("Test")) {
          p.verifyChecksums(items.paths[...])
        }
      }
    }
  }

  @ViewBuilder private func archiveActions(_ prefs: FinderPreferences, _ items: Selection)
    -> some View
  {
    let hidden = prefs.disabled
    if !items.includesFolder && !items.paths.isEmpty {
      if items.paths.count == 1, let first = items.paths.first {
        if !hidden.contains("open") { Button(tr("Open archive")) { p.load(first) } }
        if !hidden.contains("as") {
          Menu(tr("Open archive")) {
            if hidden.contains("open") { Button(tr("Open archive")) { p.load(first) } }
            ForEach(ArchiveNaming.openTypes, id: \.1) { pair in
              Button(pair.0) { p.load(first, type: pair.0) }
            }
          }
        }
      }
      if !hidden.contains("extract") { Button(tr("Extract") + "…") { p.sheet = .extract } }
      if !hidden.contains("here") { Button(tr("Extract Here")) { p.extractHere(items.paths[...]) } }
      if !hidden.contains("folder") {
        Button(tr("Extract to:") + " “" + items.dir + "/”") { p.unpackFolders(items.paths[...]) }
      }
      if !hidden.contains("test") { Button(tr("Test archive")) { p.test() } }
    }
    if !hidden.contains("add") { Button(tr("Add to archive…")) { p.add() } }
    if !items.paths.isEmpty {
      ForEach(["7z", "zip"], id: \.self) { format in
        if !hidden.contains(format) {
          Button(
            tr("Add to {0}").replacingOccurrences(
              of: "{0}", with: "“" + items.base + "." + format + "”")
          ) {
            p.quickAdd(items.paths, format)
          }
        }
      }
      if !hidden.contains("mail") {
        Button(tr("Compress and email…")) { p.prepareMail(items.paths, format: "mail") }
      }
      ForEach(["7z", "zip"], id: \.self) { format in
        if !hidden.contains("mail-" + format) {
          Button(
            tr("Compress to {0} and email").replacingOccurrences(
              of: "{0}", with: "“" + items.base + "." + format + "”")
          ) {
            p.prepareMail(items.paths, format: "mail-" + format)
          }
        }
      }
      if !hidden.contains("crc") { checksums(items) }
    }
  }

  var body: some View {
    if p.inside {
      Menu("7-Zip") {
        Button(tr("Add to archive…")) { p.add() }.disabled(!p.mayWrite)
        Button(tr("Extract") + "…") { p.sheet = .extract }
        Button(tr("Extract Here")) { p.extract(p.directory, ["x", "-aou"], "") }
        Button(tr("Test archive")) { p.test() }
        Button(tr("Replace file…")) { p.replaceFile() }.disabled(
          !p.mayWrite || p.selection.count != 1 || p.selected.first?.folder == true)
      }
    } else {
      let prefs = FinderPreferences()
      let items = Selection(p.selected)
      if prefs.cascade {
        Menu("7-Zip") { archiveActions(prefs, items) }
      } else {
        archiveActions(prefs, items)
      }
      if !items.paths.isEmpty && !prefs.disabled.contains("crc-root")
        && (prefs.cascade || prefs.disabled.contains("crc"))
      {
        checksums(items)
      }
    }
  }
}

/// 7zFM accepts a path followed by an optional -tFORMAT. Also expose a small
/// read-only launch vocabulary for scripts that need the graphical application.
/// Add and Extract always present a dialog. No shell or unrestricted switches.
enum ManagerLaunch: Equatable {
  case browse(String, String?)
  case operation(String, [String])
  case benchmark

  static func parse(_ arguments: [String], cwd: URL) -> ManagerLaunch? {
    guard !arguments.isEmpty else { return nil }
    var words = arguments
    let literal = words.first == "--"
    if literal { words.removeFirst() }
    guard let first = words.first, literal || !first.hasPrefix("-") else { return nil }
    if !literal && words == ["b"] { return .benchmark }
    var command: String?
    if !literal, words.count > 1, ["a", "x", "t", "l", "h"].contains(first) {
      command = words.removeFirst()
    }
    var format: String?
    if !literal, command == nil || command == "l", words.count == 2, let last = words.last,
      last.hasPrefix("-t")
    {
      let token = String(last.dropFirst(2))
      guard !token.isEmpty, token.count <= 48,
        token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "*#:.".contains($0)) })
      else { return nil }
      format = token
      words.removeLast()
    }
    guard
      words.allSatisfy({ !$0.isEmpty && !$0.utf8.contains(0) && (literal || !$0.hasPrefix("-")) })
    else { return nil }
    let paths = words.map {
      URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, relativeTo: cwd)
        .standardizedFileURL.path
    }
    if let command, command != "l" {
      guard let action = ["a": "add", "x": "extract", "t": "test", "h": "hash"][command] else {
        return nil
      }
      return .operation(action, paths)
    }
    return paths.count == 1 ? .browse(paths[0], format) : nil
  }
  func start(in panel: Panel) {
    switch self {
    case .browse(let path, let type):
      if let type { panel.load(path, type: type) } else { panel.navigate(path) }
    case .operation(let action, let paths):
      guard paths.allSatisfy({ fm.fileExists(atPath: $0) }) else {
        panel.show(tr("Path not found"))
        return
      }
      panel.handle(FinderRequest(action: action, paths: paths))
    case .benchmark: panel.sheet = .benchmark
    }
  }
}
