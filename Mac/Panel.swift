import SwiftUI

let fm = FileManager.default
func url(_ s: String) -> URL { URL(fileURLWithPath: s) }
func child(_ dir: String, _ name: String) -> String { url(dir).appendingPathComponent(name).path }
func parent(_ p: String) -> String { url(p).deletingLastPathComponent().path }
struct Entry: Identifiable, Hashable {
  let id: String, name: String, folder: Bool, size: Int64, packed: Int64, modified: String,
    attributes: String, crc: String
  var metadata: [String: String] = [:]
  static func parse(_ output: String) -> [Entry] { listing(output).entries }
  static func listing(_ output: String) -> (entries: [Entry], duplicates: Bool) {
    var duplicates = false
    var entries = [Entry]()
    var seen = Set<String>()
    for block in output.components(separatedBy: "\n\n") {
      var fields = [String: String]()
      for line in block.split(separator: "\n") {
        if let range = line.range(of: " = ") {
          fields[String(line[..<range.lowerBound])] = String(line[range.upperBound...])
        }
      }
      guard var id = fields["Path"], !id.isEmpty else { continue }
      while id.hasSuffix("/") { id.removeLast() }
      guard !id.isEmpty else { continue }
      guard seen.insert(id).inserted else {
        duplicates = true
        continue
      }
      let attr = fields["Attributes"] ?? ""
      let folder = fields["Folder"] == "+" || attr.hasPrefix("D") || attr.hasPrefix(" d")
      entries.append(
        Entry(
          id: id, name: String(id.split(separator: "/").last ?? ""), folder: folder,
          size: Int64(fields["Size"] ?? "") ?? -1, packed: Int64(fields["Packed Size"] ?? "") ?? -1,
          modified: String((fields["Modified"] ?? "").prefix(19)), attributes: attr,
          crc: fields["CRC"] ?? "", metadata: fields))
    }
    return (entries, duplicates)
  }
  static func list(_ dir: String, hidden: Bool, flat: Bool) throws -> [Entry] {
    let keys: [URLResourceKey] = [
      .isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey, .isHiddenKey,
      .isWritableKey,
    ]
    var opts: FileManager.DirectoryEnumerationOptions = hidden ? [] : [.skipsHiddenFiles]
    if !flat { opts.insert(.skipsSubdirectoryDescendants) }
    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US_POSIX")
    date.dateFormat = "yyyy-MM-dd HH:mm:ss"
    var failure: Error?
    guard
      let enumerator = fm.enumerator(
        at: url(dir), includingPropertiesForKeys: keys, options: opts,
        errorHandler: { u, e in
          if u.path == dir { failure = e }
          return true
        })
    else { throw CocoaError(.fileReadNoPermission) }
    var result = [Entry]()
    let resourceKeys = Set(keys)
    for case let file as URL in enumerator {
      let v = try? file.resourceValues(forKeys: resourceKeys)
      let folder = v?.isDirectory == true
      let attr =
        (folder ? "D" : "") + (v?.isHidden == true ? "H" : "") + (v?.isWritable == false ? "R" : "")
        + (v?.isSymbolicLink == true ? "L" : "")
      // FileManager can resolve /var to /private/var during enumeration. Keep
      // row IDs relative to the path used by Finder and by the address field.
      let name =
        flat
        ? file.pathComponents.suffix(max(1, enumerator.level)).joined(separator: "/")
        : file.lastPathComponent
      var precision = [String: String]()
      var info = stat()
      if Darwin.lstat(file.path, &info) == 0 {
        let stamp = info.st_mtimespec
        precision["Modified"] =
          date.string(from: Date(timeIntervalSince1970: Double(stamp.tv_sec)))
          + String(format: ".%09ld", stamp.tv_nsec)
      }
      result.append(
        Entry(
          id: (dir == "/" ? "/" : dir + "/") + name,
          name: name,
          folder: folder, size: folder ? -1 : Int64(v?.fileSize ?? 0), packed: -1,
          modified: String((precision["Modified"] ?? "").prefix(19)), attributes: attr, crc: "",
          metadata: precision))
    }
    if let failure { throw failure }
    return result
  }
}
enum Modal: String, Identifiable {
  case add, extract, split, combine, report, editor, settings, benchmark, mail, help, about,
    temporary, foldersHistory, properties, copyTo, moveTo, lastOperation
  var id: String { rawValue }
}

final class Panel: ObservableObject {
  @Published var rows = [Entry]() {
    didSet {
      byID = Dictionary(
        rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
  }
  private var byID = [String: Int]()
  private var readToken = UUID()
  private var finderSelection = false
  private var directoryEvents: DispatchSourceFileSystemObject?
  private var pendingReload: DispatchWorkItem?
  @Published var autoRefresh = UserDefaults.standard.bool(forKey: "autoRefresh") {
    didSet {
      UserDefaults.standard.set(autoRefresh, forKey: "autoRefresh")
      watchDirectory()
    }
  }
  private(set) var started = Date()
  var operation = "7-Zip"
  private(set) var archiveType: String?
  private(set) var duplicatePaths = false
  var mayWrite: Bool {
    !inside
      || (!duplicatePaths
        && (archiveType.map { ["7z", "zip", "tar", "wim"].contains($0) } ?? true))
  }
  var mayPause = false
  var overwriteResponse: (String) -> String = Panel.confirmOverwrite
  static func confirmOverwrite(_ prompt: String) -> String {
    ArchivePrompts.overwrite(prompt)
  }
  func requireWritable() -> Bool {
    if !mayWrite {
      show(
        tr(
          duplicatePaths
            ? "This archive has duplicate entry names. Extract to a new folder to keep both copies."
            : "This view is read-only. Reopen the archive with automatic format detection."))
    }
    return mayWrite
  }
  static func renamedMember(_ old: String, to name: String) -> String {
    guard let slash = old.lastIndex(of: "/") else { return name }
    return String(old[...slash]) + name
  }
  @Published var loading = false
  private func watchDirectory() {
    directoryEvents?.cancel()
    pendingReload?.cancel()
    directoryEvents = nil
    guard autoRefresh, !inside, !finderSelection else { return }
    let fd = Darwin.open(directory, O_EVTONLY | O_CLOEXEC)
    guard fd >= 0 else { return }
    let events = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
    events.setCancelHandler { Darwin.close(fd) }
    events.setEventHandler { [weak self] in
      guard let self else { return }
      pendingReload?.cancel()
      let job = DispatchWorkItem { [weak self] in
        guard let self, !busy, !loading, !inside, sheet == nil, fm.fileExists(atPath: directory)
        else { return }
        navigate(directory, preserve: selection)
      }
      pendingReload = job
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: job)
    }
    directoryEvents = events
    events.resume()
  }
  deinit { directoryEvents?.cancel() }
  @Published var selection = Set<String>()
  @Published var address = ""
  @Published var archive = ""
  @Published var directory = NSHomeDirectory()
  @Published var prefix = ""
  @Published var sheet: Modal?
  @Published var busy = false {
    didSet {
      if busy {
        started = Date()
        readToken = UUID()
        loading = false
      }
    }
  }
  @Published var status = ""
  @Published var report = ""
  @Published var lastOperationLog = ""
  weak var partner: Panel?
  var samePaneTransfer = false
  var transferInitial: String {
    if samePaneTransfer && !inside, let e = selected.first { return e.id }
    return transferTarget
  }
  var currentLocation: String { inside ? archive + "/" + prefix : directory }
  func restore(_ key: String, store: UserDefaults = .standard) {
    guard address.isEmpty, !busy, !loading else { return }
    let saved = store.integer(forKey: key + ".mode")
    if (1...4).contains(saved) { viewMode = saved }
    let resume = store.object(forKey: "restorePanels") as? Bool ?? true
    if resume {
      history = store.stringArray(forKey: key + ".history") ?? []
      if let path = store.string(forKey: key + ".folder"), path.hasPrefix("/"),
        fm.isReadableFile(atPath: path), url(path).hasDirectoryPath
      {
        flat = store.bool(forKey: key + ".flat") && path != "/" && path != NSHomeDirectory()
        navigate(path)
        return
      }
    }
    navigate(NSHomeDirectory())
  }
  func remember(_ key: String, store: UserDefaults = .standard) {
    store.set(viewMode, forKey: key + ".mode")
    let resume = store.object(forKey: "restorePanels") as? Bool ?? true
    guard resume else {
      for suffix in [".folder", ".flat", ".history"] { store.removeObject(forKey: key + suffix) }
      return
    }
    let tmp = fm.temporaryDirectory.standardizedFileURL.path + "/"
    let paths = history.filter { !$0.hasPrefix(tmp) && !$0.hasPrefix("/private" + tmp) }
    store.set(paths, forKey: key + ".history")
    if !finderSelection && !directory.hasPrefix(tmp) && !directory.hasPrefix("/private" + tmp) {
      store.set(directory, forKey: key + ".folder")
      store.set(flat && !inside, forKey: key + ".flat")
    }
  }
  var transferTarget: String { samePaneTransfer ? directory : otherDirectory?() ?? directory }
  @Published var history = [String]()
  @Published var hidden = UserDefaults.standard.bool(forKey: "hidden")
  @Published var flat = false
  var items = [Entry](), password = "", incoming = [String](), refreshOther: (() -> Void)?,
    otherDirectory: (() -> String?)?
  @Published var viewMode = 4
  var encrypted = false, encryptedHeaders = false, editMode = false, editorPath = "", editID = ""
  var mailTarget = ""
  var tempPaths = [String]()
  // A modified temporary document stays recoverable until a verified write-back
  // or an explicit user decision at quit. Never infer success from sheet dismissal.
  private struct EditStamp: Equatable {
    let device: dev_t, inode: ino_t, bytes: off_t, seconds: Int, nanos: Int
    init?(_ path: String) {
      var st = stat()
      guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { return nil }
      device = st.st_dev
      inode = st.st_ino
      bytes = st.st_size
      seconds = st.st_ctimespec.tv_sec
      nanos = st.st_ctimespec.tv_nsec
    }
  }
  private var edits = [String: EditStamp]()
  func trackEdits(at path: String) { if let stamp = EditStamp(path) { edits[path] = stamp } }
  func forgetEdits(at path: String) { edits.removeValue(forKey: path) }
  var unsavedFiles: [String] {
    edits.compactMap { path, old in
      guard let now = EditStamp(path), now != old else { return nil }
      return path
    }.sorted()
  }
  func cleanupTemporaryFiles() {
    let keep = unsavedFiles
    for folder in tempPaths where !keep.contains(where: { $0.hasPrefix(folder + "/") }) {
      try? fm.removeItem(atPath: folder)
    }
  }
  var disposablePaths: [String] {
    let protected =
      stack.flatMap { [$0.archive, $0.file] } + [archive, editorPath, directory] + unsavedFiles
    return tempPaths.filter { path in
      !protected.contains(where: { $0 == path || $0.hasPrefix(path + "/") })
    }
  }
  var stack = [
    (
      archive: String, prefix: String, password: String, headers: Bool, member: String,
      file: String, mtime: Date?, type: String?
    )
  ]()
  let engine = Engine()
  var selected: [Entry] {
    if selection.count > 128 { return rows.filter { selection.contains($0.id) } }
    return selection.compactMap { byID[$0] }.sorted().map { rows[$0] }
  }
  var inside: Bool { !archive.isEmpty }
  var source: String { inside ? archive : selected.first?.id ?? "" }
  var names: [String] { inside ? selected.map(\.id) : [] }
  var target: String {
    let base = ArchiveNaming.base(incoming.map(url))
    return inside ? archive : child(directory, base + ".7z")
  }
  var destination: String {
    if inside { return transferTarget }
    guard !source.isEmpty else { return directory }
    let leaf = selection.count > 1 ? "*" : ArchiveNaming.folder(url(source))
    return child(parent(source), leaf)
  }
  func message(_ s: String) {
    let alert = NSAlert()
    alert.messageText = "7-Zip"
    alert.informativeText = String(tr(s).prefix(1600))
    alert.runModal()
  }
  func ask(_ title: String, _ initial: String = "", secret: Bool = false, confirm: Bool = false)
    -> String?
  {
    if secret { return ArchivePrompts.password(title: tr(title)) }
    let a = NSAlert()
    a.messageText = tr(title)
    let box = NSTextField()
    if !confirm {
      box.frame = NSRect(x: 0, y: 0, width: 380, height: 24)
      box.stringValue = initial
      a.accessoryView = box
      a.window.initialFirstResponder = box
    }
    a.addButton(withTitle: "OK")
    a.addButton(withTitle: tr("Cancel"))
    return a.runModal() == .alertFirstButtonReturn ? box.stringValue : nil
  }
  func show(_ s: String) {
    report = s
    sheet = .report
  }
  func apply(_ list: [Entry]) {
    rows = list
    selection.removeAll()
    address = inside ? archive + "/" + prefix : directory
    history.removeAll { $0 == address }
    history.insert(address, at: 0)
    history = Array(history.prefix(24))
  }
  func presentFinderSelection(_ paths: [String]) {
    guard let first = paths.first else { return }
    readToken = UUID()
    loading = false
    finderSelection = true
    flat = false
    directory = parent(first)
    archive = ""
    archiveType = nil
    duplicatePaths = false
    password = ""
    items = []
    prefix = ""
    stack = []
    watchDirectory()
    var ids = Set<String>()
    let inputs = paths.filter { ids.insert($0).inserted }
    let list = inputs.map { path -> Entry in
      let file = url(path)
      let props = try? file.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
      return Entry(
        id: path, name: parent(path) == directory ? file.lastPathComponent : path,
        folder: props?.isDirectory == true, size: Int64(props?.fileSize ?? 0), packed: -1,
        modified: "", attributes: "", crc: "")
    }
    apply(list)
    selection = ids
  }

  func navigate(_ path: String, synchronous: Bool = false, preserve: Set<String> = []) {
    guard !busy, sheet == nil else { return }
    let p = (path as NSString).expandingTildeInPath
    let full = url(p.hasPrefix("/") ? p : child(directory, p)).standardizedFileURL.path
    var isDir: ObjCBool = false
    if fm.fileExists(atPath: full, isDirectory: &isDir) {
      if !isDir.boolValue {
        load(full)
        return
      }
      let token = UUID()
      readToken = token
      let includeHidden = hidden
      let recursive = flat
      func finish(_ result: Result<[Entry], Error>) {
        guard token == readToken else { return }
        loading = false
        switch result {
        case .success(let list):
          finderSelection = false
          directory = full
          archiveType = nil
          duplicatePaths = false
          archive = ""
          prefix = ""
          items = []
          password = ""
          stack = []
          apply(list)
          selection = preserve.filter { byID[$0] != nil }
          watchDirectory()
        case .failure(let e): message(e.localizedDescription)
        }
      }
      if synchronous {
        finish(Result { try Entry.list(full, hidden: includeHidden, flat: recursive) })
      } else {
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
          let result = Result { try Entry.list(full, hidden: includeHidden, flat: recursive) }
          DispatchQueue.main.async { finish(result) }
        }
      }
    } else {
      var file = full
      while file != "/" && !fm.fileExists(atPath: file) { file = parent(file) }
      if file != "/", fm.fileExists(atPath: file, isDirectory: &isDir), !isDir.boolValue {
        load(file, String(full.dropFirst(file.count + 1)) + "/")
      } else {
        message(tr("Path not found") + "\n" + full)
      }
    }
  }
  func display(_ pre: String) {
    prefix = pre
    let matches = items.filter { $0.id.hasPrefix(pre) && $0.id != pre }
    var visible = [Entry]()
    var seen = [String: Int]()
    for entry in matches {
      let tail = String(entry.id.dropFirst(pre.count))
      if flat {
        visible.append(
          Entry(
            id: entry.id, name: tail, folder: entry.folder, size: entry.size, packed: entry.packed,
            modified: entry.modified, attributes: entry.attributes, crc: entry.crc,
            metadata: entry.metadata))
      } else if let i = tail.firstIndex(of: "/") {
        let name = String(tail[..<i])
        let id = pre + name
        if seen[id] == nil {
          seen[id] = visible.count
          visible.append(
            Entry(
              id: id, name: name, folder: true, size: -1, packed: -1, modified: "", attributes: "D",
              crc: ""))
        }
      } else if seen[entry.id] == nil {
        seen[entry.id] = visible.count
        visible.append(entry)
      } else if let i = seen[entry.id] {
        visible[i] = entry
      }
    }
    apply(visible)
  }
  func run(
    _ args: [String], _ pw: String = "", cwd: String? = nil,
    memory: MemoryBatch? = nil, skip: (() -> Void)? = nil,
    then: @escaping (String, String) -> Void
  ) {
    guard !busy else { return }
    operation = tr(
      [
        "a": "Compressing", "u": "Updating", "l": "Opening", "x": "Extracting", "e": "Extracting",
        "t": "Testing", "h": "Calculating checksum", "d": "Deleting", "rn": "Renaming",
      ][args.first ?? ""] ?? "7-Zip")
    mayPause = true
    busy = true
    status = "7-Zip…"
    let base = cwd ?? directory
    let generation = engine.generation
    var command = args
    if let archiveType, inside, let end = args.firstIndex(of: "--"),
      args.indices.contains(end + 1), args[end + 1] == archive,
      ["x", "e", "t", "l", "d", "rn"].contains(args.first ?? ""),
      !args[..<end].contains(where: { $0.hasPrefix("-t") })
    {
      command.insert("-t" + archiveType, at: 1)
    }
    if ["a", "u", "x", "e", "t", "d", "rn", "h"].contains(command.first ?? "") {
      command.insert("-bt", at: 1)
    }
    let finalArgs = command
    let ask = command.prefix(while: { $0 != "--" }).contains("-ask")
    let responder = overwriteResponse
    let onConflict: ((String) -> String)? =
      ask
      ? { [weak self] prompt in
        DispatchQueue.main.sync {
          guard let self, self.busy, self.engine.generation == generation else { return "q" }
          return responder(prompt)
        }
      } : nil
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      var last = Date.distantPast
      var window = ""
      let result = Result {
        try engine.run(
          finalArgs, cwd: base, password: pw, generation: generation, overwrite: onConflict
        ) { chunk in
          guard args.first != "l" else { return }
          window.append(chunk)
          if window.utf8.count > 8192 {
            window = String(decoding: window.utf8.suffix(8192), as: UTF8.self)
          }
          if Date().timeIntervalSince(last) > 0.12 {
            last = Date()
            let line = window
            DispatchQueue.main.async { self.status = line }
          }
        }
      }
      DispatchQueue.main.async { [self] in
        busy = false
        status = ""
        switch result {
        case .success(let out):
          if args.first != "l" { lastOperationLog = String(out.suffix(65536)) }
          then(out, pw)
        case .failure(EngineError.passwordRequired), .failure(EngineError.wrongPassword(_)):
          if let s = self.ask(
            pw.isEmpty ? "Enter password" : "Incorrect password. Try again.", secret: true),
            !s.isEmpty
          {
            run(args, s, cwd: base, memory: memory, skip: skip, then: then)
          }
        case .failure(EngineError.memoryLimit(let required, let allowed)):
          guard let boundary = args.firstIndex(of: "--"), args.indices.contains(boundary + 1),
            !args[..<boundary].contains(where: { $0.hasPrefix("-smemx") })
          else {
            show(tr("Memory usage limit was exceeded."))
            return
          }
          let batch = memory ?? MemoryBatch()
          guard
            let limit = batch.decide(required: required, allowed: allowed, file: args[boundary + 1])
          else { return }
          if limit == 0 {
            skip?()
            return
          }
          var retry = args
          retry.insert("-smemx\(limit)g", at: 1)
          run(retry, pw, cwd: base, memory: batch, skip: skip, then: then)
        case .failure(EngineError.cancelled): break
        case .failure(let e):
          lastOperationLog = e.localizedDescription
          show(e.localizedDescription)
        }
      }
    }
  }
  func load(
    _ file: String, _ pre: String = "", nested: Entry? = nil, type: String? = nil,
    restoringParent: Bool = false,
    then: (() -> Void)? = nil
  ) {
    let saved = restoringParent ? stack.last : nil
    let chosen = saved?.type ?? type ?? (file == archive ? archiveType : nil)
    let types = chosen.map { ["-t" + $0] } ?? []
    run(
      ["l", "-slt", "-ba", "-sccUTF-8", "-spd"] + types + ["--", file],
      saved?.password ?? (file == archive ? password : "")
    ) {
      [self] log, pw in
      mayPause = false
      busy = true
      let token = engine.generation
      DispatchQueue.global(qos: .userInitiated).async { [self] in
        let parsed = Entry.listing(log)
        let hasEncryption = log.contains("\nEncrypted = +")
        DispatchQueue.main.async { [self] in
          busy = false
          guard engine.generation == token else { return }
          if let nested {
            stack.append(
              (
                archive, prefix, password, encryptedHeaders, nested.id, file,
                (try? fm.attributesOfItem(atPath: file)[.modificationDate] as? Date), archiveType
              ))
          } else if restoringParent {
            stack.removeLast()
          } else if file != archive {
            stack = []
          }
          encrypted = hasEncryption
          if file != archive { encryptedHeaders = !pw.isEmpty }
          if !pw.isEmpty && password.isEmpty { encryptedHeaders = true }
          if let saved { encryptedHeaders = saved.headers }
          items = parsed.entries
          duplicatePaths = parsed.duplicates
          archiveType = chosen
          directory = parent(file)
          finderSelection = false
          archive = file
          password = pw
          watchDirectory()
          display(pre)
          then?()
        }
      }
    }
  }
  func refresh() {
    guard !busy, sheet == nil else { return }
    if inside { load(archive, prefix) } else { navigate(directory) }
  }
  func changed() {
    if finderSelection {
      let remaining = rows.map(\.id).filter { fm.fileExists(atPath: $0) }
      if remaining.isEmpty { apply([]) } else { presentFinderSelection(remaining) }
    } else {
      refresh()
    }
    refreshOther?()
  }
  func up() {
    if inside && !prefix.isEmpty {
      let parts = prefix.split(separator: "/").dropLast()
      display(parts.isEmpty ? "" : parts.joined(separator: "/") + "/")
    } else {
      if inside, let prev = stack.last {
        let modified =
          (try? fm.attributesOfItem(atPath: prev.file)[.modificationDate] as? Date) != prev.mtime
        let save =
          modified
          && ask(tr("The nested archive has changed. Update the original archive?"), confirm: true)
            != nil
        load(prev.archive, prev.prefix, restoringParent: true) { [self] in
          if save {
            updateArchive([(prev.file, prev.member)], confirm: false) { [weak self] in
              self?.forgetEdits(at: prev.file)
            }
          }
        }
        return
      }
      let old = inside ? archive : directory
      navigate(inside ? directory : parent(directory), preserve: [old])
    }
  }
  func open(_ e: Entry, force: Bool = false, as type: String? = nil) {
    guard !busy else { return }
    if e.folder {
      if inside { display(e.id + "/") } else { navigate(e.id) }
      return
    }
    let isArchive =
      force || type != nil || archiveExtensions.contains(url(e.name).pathExtension.lowercased())
    if inside {
      if !isArchive {
        selection = [e.id]
        editor(false)
        return
      }
      let tmp = child(fm.temporaryDirectory.path, UUID().uuidString)
      run(["e", "-spd", "-o" + tmp, "--", archive, e.id], password) { [self] _, _ in
        let path = child(tmp, url(e.name).lastPathComponent)
        guard (try? fm.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeRegular
        else {
          message("Cannot open file")
          return
        }
        tempPaths.append(tmp)
        load(path, nested: e, type: type)
      }
    } else if isArchive {
      load(e.id, type: type)
    } else {
      NSWorkspace.shared.open(url(e.id))
    }
  }
  func add(_ paths: [String] = []) {
    guard requireWritable() else { return }
    incoming = paths.isEmpty && !inside ? selected.map(\.id) : paths
    if incoming.isEmpty {
      let panel = NSOpenPanel()
      panel.canChooseDirectories = true
      panel.allowsMultipleSelection = true
      guard panel.runModal() == .OK else { return }
      incoming = panel.urls.map(\.path)
    }
    if inside {
      updateArchive(incoming.map { ($0, prefix + url($0).lastPathComponent) })
    } else {
      sheet = .add
    }
  }
  func createVolumesIfNeeded(
    path: String, switches: [String], paths: [String], base: String, password: String,
    completed: @escaping ([URL]) -> Void
  ) -> Bool {
    guard switches.contains(where: { $0.hasPrefix("-sfx") }),
      switches.contains(where: { $0.hasPrefix("-v") })
    else { return false }
    guard !busy else { return true }
    let generation = engine.generation
    operation = tr("Creating split SFX archive")
    mayPause = true
    busy = true
    status = ""
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      var last = Date.distantPast
      var report = ""
      let result = Result {
        try SplitSFX.create(
          target: path, switches: switches, sources: paths, cwd: base, password: password,
          engine: engine, generation: generation
        ) { part in
          report = String((report + part).suffix(65536))
          if Date().timeIntervalSince(last) > 0.12 {
            last = Date()
            let snapshot = String(report.suffix(8192))
            DispatchQueue.main.async { self.status = snapshot }
          }
        }
      }
      let summary = report
      DispatchQueue.main.async { [self] in
        busy = false
        status = ""
        lastOperationLog = summary
        switch result {
        case .success(let files): completed(files)
        case .failure(EngineError.cancelled): break
        case .failure(let error): show(error.localizedDescription)
        }
      }
    }
    return true
  }
  func compress(_ path: String, _ switches: [String], _ pw: String) {
    sheet = nil
    guard let first = incoming.first else { return }
    let base = parent(first)
    let absolute = switches.contains("-spf") || switches.contains("-spf2")
    let paths =
      absolute
      ? incoming : incoming.map { parent($0) == base ? "./" + url($0).lastPathComponent : $0 }
    if createVolumesIfNeeded(
      path: path, switches: switches, paths: paths, base: base, password: pw,
      completed: { [self] _ in changed() })
    {
      return
    }
    let update = switches.contains(where: { $0.hasPrefix("-u") }) ? [] : ["-up1q1r2x2y2z2w2"]
    let args = ["a", "-bsp1", "-spd"] + update + switches + ["--", path] + paths
    guard fm.fileExists(atPath: path) else {
      run(args, pw, cwd: base) { [self] _, _ in changed() }
      return
    }
    run(["l", "-slt", "-ba", "-spd", "--", path], pw) { [self] listing, pass in
      if listing.contains("Encrypted = +") {
        run(["t", "-spd", "--", path], pass) { [self] _, verified in
          guard !verified.isEmpty else {
            message(tr("Enter password."))
            return
          }
          run(args, verified, cwd: base) { [self] _, _ in changed() }
        }
      } else {
        run(args, pass, cwd: base) { [self] _, _ in changed() }
      }
    }
  }
  func extract(_ dest: String, _ switches: [String], _ pw: String) {
    samePaneTransfer = false
    sheet = nil
    let files = inside ? [archive] : selected.map(\.id)
    let batch = MemoryBatch()
    func next(_ remaining: ArraySlice<String>) {
      guard let file = remaining.first else {
        refreshOther?()
        if !batch.skipped.isEmpty {
          show(tr("Skipped") + ":\n" + batch.skipped.joined(separator: "\n"))
        } else if !inside && !finderSelection {
          refresh()
        }
        return
      }
      run(
        switches + [
          "-spd", "-bsp1", "-o" + ArchiveNaming.outputFolder(dest, for: url(file)), "--", file,
        ] + names, pw.isEmpty ? password : pw, memory: batch, skip: { next(remaining.dropFirst()) }
      ) { _, _ in next(remaining.dropFirst()) }
    }
    next(files[...])
  }
  func test() {
    guard !source.isEmpty else {
      message("Select an archive.")
      return
    }
    let files = inside ? [archive] : selected.map(\.id)
    let batch = MemoryBatch()
    func next(_ rest: ArraySlice<String>, _ log: String) {
      guard let file = rest.first else {
        show(
          (batch.skipped.isEmpty
            ? tr("No errors") : tr("Skipped") + ":\n" + batch.skipped.joined(separator: "\n"))
            + "\n" + log)
        return
      }
      run(
        ["t", "-spd", "-bsp1", "--", file] + names, password, memory: batch,
        skip: { next(rest.dropFirst(), log) }
      ) { out, _ in
        next(rest.dropFirst(), log + out)
      }
    }
    next(files[...], "")
  }
  func remove() { remove(permanent: false) }
  func remove(permanent: Bool) {
    if permanent && !inside {
      guard !busy, !loading, !selected.isEmpty else { return }
      let alert = NSAlert()
      alert.alertStyle = .warning
      alert.messageText = tr("Permanently delete the selected items?")
      alert.informativeText =
        tr("This cannot be undone.") + "\n" + selected.prefix(5).map(\.id).joined(separator: "\n")
      alert.addButton(withTitle: tr("Cancel"))
      let button = alert.addButton(withTitle: tr("Delete"))
      button.hasDestructiveAction = true
      guard alert.runModal() == .alertSecondButtonReturn else { return }
      do { for item in selected { try fm.removeItem(atPath: item.id) } } catch {
        message(error.localizedDescription)
      }
      changed()
      return
    }
    guard requireWritable() else { return }
    guard !busy, !loading, !selection.isEmpty, !selected.isEmpty,
      ask(
        tr(inside ? "Remove from archive" : "Move to Trash") + " (\(selection.count))?",
        confirm: true) != nil
    else { return }
    if inside {
      archiveDelete(names, password: password)
    } else {
      do {
        for e in selected {
          if permanent {
            try fm.removeItem(at: url(e.id))
          } else {
            try fm.trashItem(at: url(e.id), resultingItemURL: nil)
          }
        }
      } catch {
        message(error.localizedDescription)
      }
      changed()
    }
  }
  // Extract into an empty directory first. Never remove originals if a conflict,
  // skipped member, or unsupported filename could make the extraction incomplete.
  private func moveOut() {
    let ids = names
    guard !ids.isEmpty, let destination = ask(tr("Move to"), transferTarget),
      destination.hasPrefix("/")
    else { return }
    let to = child(destination, url(archive).deletingPathExtension().lastPathComponent)
    guard !fm.fileExists(atPath: to) else {
      message(
        tr("Choose a destination without an existing folder named ") + url(to).lastPathComponent)
      return
    }
    let members = items.filter { entry in
      ids.contains(where: { entry.id == $0 || entry.id.hasPrefix($0 + "/") })
    }
    guard !members.isEmpty,
      members.allSatisfy({ entry in
        !entry.id.components(separatedBy: "/").contains(where: { ["", ".", ".."].contains($0) })
          && !entry.id.contains("\\")
      })
    else { return }
    run(["x", "-aou", "-spd", "-o" + to, "--", archive] + ids, password) { [self] _, pw in
      let files = members.filter { !$0.folder }
      guard !files.isEmpty, Set(files.map { $0.id.lowercased() }).count == files.count,
        files.allSatisfy({ item in
          guard let values = try? fm.attributesOfItem(atPath: child(to, item.id)) else {
            return false
          }
          return values[.type] as? FileAttributeType == .typeRegular
            && (values[.size] as? NSNumber)?.int64Value == item.size
        })
      else {
        message(tr("Check the extracted files. All original entries were kept."))
        return
      }
      refreshOther?()
      guard
        ask(
          tr("Extracted to") + " " + to + "\n"
            + tr("Delete the selected entries from the archive?"), confirm: true) != nil
      else { return }
      archiveDelete(ids, password: pw)
    }
  }

  func transfer(_ move: Bool, samePane: Bool = false) {
    samePaneTransfer = samePane
    if samePane, let first = selected.first { selection = [first.id] }
    guard !busy, !loading, !selection.isEmpty, !selected.isEmpty else { return }
    if inside {
      if move { if requireWritable() { moveOut() } } else { sheet = .extract }
      return
    }
    sheet = move ? .moveTo : .copyTo
  }

  func transferFiles(to dest: String, move: Bool, inputs: [Entry]? = nil) {
    sheet = nil
    let picked = inputs ?? selected
    guard !inside, !busy, !loading, !picked.isEmpty, dest.hasPrefix("/") else { return }
    let generation = engine.generation
    busy = true
    mayPause = false
    status = ""
    operation = tr(move ? "Moving" : "Copying")
    let respond = overwriteResponse
    let paths = picked.map(\.id)
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      var last = Date.distantPast
      let result = Result {
        try TreeTransfer.run(
          sources: paths, destination: dest, move: move,
          check: { try engine.checkCancellation(generation) },
          conflict: { prompt in
            DispatchQueue.main.sync { engine.generation == generation ? respond(prompt) : "q" }
          },
          progress: { name in
            if Date().timeIntervalSince(last) > 0.1 {
              last = Date()
              DispatchQueue.main.async { self.status = name }
            }
          })
      }
      DispatchQueue.main.async { [self] in
        busy = false
        status = ""
        switch result {
        case .success, .failure(EngineError.cancelled): changed()
        case .failure(let error as CocoaError) where error.code == .userCancelled: changed()
        case .failure(let error): show(error.localizedDescription)
        }
      }
    }
  }

  func create(_ kind: String) {
    guard requireWritable() else { return }
    let old = selected.first
    guard
      let name = ask(
        kind, kind == "Rename" ? (old.map { url($0.id).lastPathComponent } ?? "") : ""),
      !["", ".", ".."].contains(name), !name.contains("/")
    else { return }
    do {
      if inside && kind != "Rename" {
        guard !items.contains(where: { $0.id == prefix + name }) else {
          message(tr("File already exists"))
          return
        }
        let temp = child(fm.temporaryDirectory.path, UUID().uuidString)
        try fm.createDirectory(
          atPath: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        tempPaths.append(temp)
        let src = child(temp, name)
        if kind == "Create Folder" {
          try fm.createDirectory(atPath: src, withIntermediateDirectories: false)
        } else {
          try Data().write(to: url(src), options: .withoutOverwriting)
        }
        updateArchive([(src, prefix + name)])
        return
      }
      let path = child(directory, name)
      if kind == "Create Folder" {
        try fm.createDirectory(atPath: path, withIntermediateDirectories: false)
      } else if kind == "Create File" {
        try Data().write(to: url(path), options: .withoutOverwriting)
      } else if let old {
        if inside {
          let newID = Self.renamedMember(old.id, to: name)
          guard newID != old.id else { return }
          guard !items.contains(where: { $0.id == newID || $0.id.hasPrefix(newID + "/") }) else {
            message(tr("File already exists"))
            return
          }
          archiveRename(old.id, newID)
          return
        }
        try fm.moveItem(atPath: old.id, toPath: child(parent(old.id), name))
      }
      changed()
    } catch { message(error.localizedDescription) }
  }
  func info() { sheet = .properties }
}
