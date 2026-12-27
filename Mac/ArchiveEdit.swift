import SwiftUI

enum ArchiveEditAction {
  case update
  case delete([String])
  case rename(String, String)

  var title: String {
    switch self {
    case .update: return tr("Updating")
    case .delete: return tr("Deleting")
    case .rename: return tr("Renaming")
    }
  }

  /// ZIPs may contain directory prefixes without separate directory records.
  /// Require an exact change to the requested subtree, including literal * and ?.
  func expectedPaths(_ original: Set<String>) throws -> Set<String>? {
    switch self {
    case .update: return nil
    case .delete(let ids):
      let roots = Set(ids)
      guard !roots.isEmpty, roots.allSatisfy(ArchiveUpdate.valid) else {
        throw CocoaError(.fileWriteInvalidFileName)
      }
      var removed = Set<String>()
      var result = Set<String>()
      for id in original {
        if roots.contains(id) { removed.insert(id) }
        var drop = roots.contains(id)
        for slash in id.indices where id[slash] == "/" {
          let prefix = String(id[..<slash])
          if roots.contains(prefix) {
            removed.insert(prefix)
            drop = true
          }
        }
        if !drop { result.insert(id) }
      }
      guard removed == roots else { throw CocoaError(.fileNoSuchFile) }
      return result
    case .rename(let from, let to):
      guard ArchiveUpdate.valid(from), ArchiveUpdate.valid(to), from != to,
        !to.hasPrefix(from + "/")
      else { throw CocoaError(.fileWriteInvalidFileName) }
      guard !original.contains(where: { $0 == to || $0.hasPrefix(to + "/") }) else {
        throw CocoaError(.fileWriteFileExists)
      }
      var result = Set<String>()
      var changed = false
      for id in original {
        if id == from || id.hasPrefix(from + "/") {
          result.insert(to + id.dropFirst(from.count))
          changed = true
        } else {
          result.insert(id)
        }
      }
      guard changed else { throw CocoaError(.fileNoSuchFile) }
      return result
    }
  }
}

struct ArchiveUpdate {
  let path: String
  let sources: [(String, String)]
  let password: String
  let encryptedHeaders: Bool
  let engine: Engine
  var format: String? = nil
  var action: ArchiveEditAction = .update

  static func valid(_ id: String) -> Bool {
    !id.components(separatedBy: "/").contains(where: { ["", ".", ".."].contains($0) })
      && !id.contains("\\") && !id.utf8.contains(0) && id.rangeOfCharacter(from: .newlines) == nil
  }

  // Keep the original in place until the new archive passes its integrity test.
  func commit(generation: UInt64? = nil, _ progress: @escaping (String) -> Void) throws {
    let start = generation ?? engine.generation
    try engine.checkCancellation(start)
    guard !path.utf8.contains(0) else { throw CocoaError(.fileWriteInvalidFileName) }
    let typeSwitch = format.map { ["-t" + $0] } ?? []
    let original = url(path)
    let before = try fm.attributesOfItem(atPath: path)
    if case .update = action, sources.isEmpty { throw CocoaError(.fileWriteInvalidFileName) }
    guard before[.type] as? FileAttributeType == .typeRegular else {
      throw CocoaError(.fileWriteNoPermission)
    }
    let work = url(parent(path)).appendingPathComponent(".7zip-" + UUID().uuidString)
    let staging = work.appendingPathComponent("src")
    try fm.createDirectory(
      at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: work) }
    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
    // Create every parent before copying any inputs. A copied symlink can never
    // become a parent for a subsequent file, even on a case-insensitive volume.
    var pending = [(URL, URL)]()
    for (src, id) in sources {
      try engine.checkCancellation(start)
      guard Self.valid(id), !src.utf8.contains(0) else {
        throw CocoaError(.fileWriteInvalidFileName)
      }
      let source = url(src)
      let target = staging.appendingPathComponent(id)
      let type = try fm.attributesOfItem(atPath: src)[.type] as? FileAttributeType
      if type == .typeDirectory {
        var relation = FileManager.URLRelationship.other
        try fm.getRelationship(
          &relation, ofDirectoryAt: source.resolvingSymlinksInPath(),
          toItemAt: work.resolvingSymlinksInPath())
        guard relation == .other else { throw CocoaError(.fileWriteInvalidFileName) }
      } else if type != .typeRegular && type != .typeSymbolicLink {
        throw CocoaError(.fileReadUnsupportedScheme)
      }
      try fm.createDirectory(
        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      pending.append((source, target))
    }
    let output = work.appendingPathComponent("output")
    try fm.createDirectory(at: output, withIntermediateDirectories: false)
    let copy = output.appendingPathComponent(original.lastPathComponent)
    try engine.checkCancellation(start)
    try fm.copyItem(at: original, to: copy)
    func run(_ options: [String], _ ids: [String] = [], quiet: Bool = false) throws -> String {
      let args = options + typeSwitch + ["--", copy.path] + ids
      return try engine.run(
        args, cwd: staging.path, password: password, generation: start,
        progress: quiet ? { _ in } : progress)
    }
    func inventory() throws -> [String: Entry] {
      let output = try run(["l", "-ba", "-slt", "-spd", "-sccUTF-8"], quiet: true)
      let listing = Entry.listing(output)
      guard !listing.duplicates else { throw CocoaError(.fileWriteFileExists) }
      return Dictionary(uniqueKeysWithValues: listing.entries.map { ($0.id, $0) })
    }
    let initial = try inventory()
    let expected = try action.expectedPaths(Set(initial.keys))
    if password.isEmpty && initial.values.contains(where: { $0.metadata["Encrypted"] == "+" }) {
      throw EngineError.passwordRequired
    }
    // Read every input stream before an edit, even the ones about to be deleted.
    _ = try run(["t", "-bsp1", "-spd"])
    var flags = ["-spd", "-bsp1"]
    let kind = format ?? original.pathExtension.lowercased()
    if encryptedHeaders && !password.isEmpty && kind == "7z" { flags.append("-mhe=on") }
    switch action {
    case .update:
      for (source, target) in pending {
        try engine.checkCancellation(start)
        try fm.copyItem(at: source, to: target)
      }
      if !password.isEmpty && kind == "zip" { flags.append("-mem=AES256") }
      _ = try run(["u", "-up1q1r2x2y2z2w2", "-snl"] + flags, sources.map { $0.1 })
    case .delete(let ids):
      _ = try run(["d"] + flags, ids)
    case .rename(let from, let to):
      _ = try run(["rn"] + flags, [from, to])
    }
    _ = try run(["t", "-bsp1", "-spd"])
    let updated = try inventory()
    if let expected {
      guard expected == Set(updated.keys) else { throw CocoaError(.fileWriteUnknown) }
    } else {
      guard Set(initial.keys).isSubset(of: Set(updated.keys)) else {
        throw CocoaError(.fileWriteUnknown)
      }
      // Validate every staged descendant, not only the top-level folders. The
      // staging directory also contains synthetic parents for nested paths.
      var scanError: Error?
      guard
        let scan = fm.enumerator(
          at: staging,
          includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey],
          errorHandler: { _, error in
            scanError = error
            return false
          })
      else { throw CocoaError(.fileReadNoPermission) }
      var checked = Set<String>()
      for case let file as URL in scan {
        try engine.checkCancellation(start)
        let id = file.pathComponents.suffix(scan.level).joined(separator: "/")
        checked.insert(id)
        let values = try file.resourceValues(forKeys: [
          .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
        ])
        if values.isRegularFile == true {
          guard let item = updated[id], !item.folder, let size = values.fileSize,
            item.size == Int64(size)
          else { throw CocoaError(.fileWriteUnknown) }
        } else if values.isSymbolicLink == true {
          guard updated[id] != nil else { throw CocoaError(.fileWriteUnknown) }
        } else if updated[id] == nil && !updated.keys.contains(where: { $0.hasPrefix(id + "/") }) {
          throw CocoaError(.fileWriteUnknown)
        }
      }
      if let scanError { throw scanError }
      guard sources.allSatisfy({ checked.contains($0.1) }) else {
        throw CocoaError(.fileWriteUnknown)
      }
    }
    for old in initial.values {
      var target = old.id
      if case .rename(let from, let to) = action, old.id == from || old.id.hasPrefix(from + "/") {
        target = to + old.id.dropFirst(from.count)
      }
      guard let new = updated[target] else { continue }
      if old.metadata["Encrypted"] == "+" && new.metadata["Encrypted"] != "+" {
        throw CocoaError(.fileWriteUnknown)
      }
      if expected != nil && (new.size != old.size || new.crc != old.crc || new.folder != old.folder)
      {
        throw CocoaError(.fileWriteUnknown)
      }
    }
    if encryptedHeaders && kind == "7z" && !updated.isEmpty {
      // The payload test alone cannot detect accidental exposure of encrypted filenames.
      do {
        _ = try engine.run(
          ["l", "-ba", "-slt"] + typeSwitch + ["--", copy.path], cwd: staging.path, password: "",
          generation: start, progress: { _ in })
        throw CocoaError(.fileWriteUnknown)
      } catch EngineError.passwordRequired {}
    }
    let after = try fm.attributesOfItem(atPath: path)
    for key in [
      FileAttributeKey.systemNumber, .systemFileNumber, .modificationDate, .size, .posixPermissions,
    ] {
      guard let a = before[key] as? NSObject, a.isEqual(after[key]) else {
        throw CocoaError(.fileWriteFileExists)
      }
    }
    if let bits = before[.posixPermissions] as? NSNumber {
      try fm.setAttributes([.posixPermissions: bits.intValue & 0o777], ofItemAtPath: copy.path)
    }
    try engine.checkCancellation(start)
    _ = try fm.replaceItemAt(original, withItemAt: copy)
  }
}

extension Panel {
  func replaceFile() {
    guard let entry = selected.first, inside, !entry.folder else { return }
    let panel = NSOpenPanel()
    panel.title = tr("Replace file…") + " " + entry.id
    guard panel.runModal() == .OK, let path = panel.url?.path else { return }
    updateArchive([(path, entry.id)])
  }
  func updateArchive(
    _ pairs: [(String, String)], confirm: Bool = true, onSuccess: (() -> Void)? = nil
  ) {
    guard !busy, !pairs.isEmpty, inside, requireWritable() else { return }
    let targets = Set(pairs.map { $0.1 })
    // ZIPs can omit directory records. Include children in overwrite prompts
    // even when a dropped folder has no explicit entry in the listing.
    let existing = items.lazy.filter { entry in
      if targets.contains(entry.id) { return true }
      for slash in entry.id.indices where entry.id[slash] == "/" {
        if targets.contains(String(entry.id[..<slash])) { return true }
      }
      return false
    }.prefix(8)
    if confirm && !existing.isEmpty
      && ask(
        tr("Replace files?") + "\n" + existing.map(\.id).joined(separator: "\n"),
        confirm: true) == nil
    {
      return
    }
    performEdit(.update, sources: pairs, key: password, onSuccess: onSuccess)
  }

  func archiveRename(_ from: String, _ to: String) {
    performEdit(.rename(from, to), sources: [], key: password)
  }

  func archiveDelete(_ ids: [String], password: String) {
    performEdit(.delete(ids), sources: [], key: password)
  }

  private func performEdit(
    _ action: ArchiveEditAction, sources pairs: [(String, String)], key: String,
    onSuccess: (() -> Void)? = nil
  ) {
    guard !busy, !loading, inside, requireWritable() else { return }
    var pw = key
    if encrypted && pw.isEmpty {
      guard let new = ask(tr("Enter password"), secret: true), !new.isEmpty else { return }
      pw = new
    }
    let job = ArchiveUpdate(
      path: archive, sources: pairs, password: pw, encryptedHeaders: encryptedHeaders,
      engine: engine, format: archiveType, action: action)
    mayPause = true
    let generation = engine.generation
    operation = action.title
    busy = true
    status = operation
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      var last = Date.distantPast
      var log = ""
      let result = Result {
        try job.commit(generation: generation) { chunk in
          log.append(chunk)
          if log.utf8.count > 65536 {
            log = String(decoding: log.utf8.suffix(65536), as: UTF8.self)
          }
          if Date().timeIntervalSince(last) > 0.15 {
            last = Date()
            let snapshot = String(log.suffix(8192))
            DispatchQueue.main.async { self.status = snapshot }
          }
        }
      }
      let completedLog = log
      DispatchQueue.main.async { [self] in
        busy = false
        status = ""
        lastOperationLog = completedLog
        switch result {
        case .success:
          password = job.password
          // The completion may depend on the peer's current selection. Refreshing
          // that panel before the callback could clear it or start another job.
          onSuccess?()
          changed()
        case .failure(EngineError.cancelled): break
        case .failure(EngineError.wrongPassword(_)), .failure(EngineError.passwordRequired):
          if let next = ask(tr("Incorrect password. Try again."), secret: true), !next.isEmpty {
            performEdit(action, sources: pairs, key: next, onSuccess: onSuccess)
          }
        case .failure(let e): show(e.localizedDescription)
        }
      }
    }
  }
  func editor(_ edit: Bool) {
    if edit && !requireWritable() { return }
    guard let e = selected.first, !e.folder else { return }
    editMode = edit
    editID = e.id
    if !inside {
      editorPath = e.id
      if ToolPreferences.open(edit ? "editor" : "viewer", paths: [e.id]) { return }
      sheet = .editor
      return
    }
    let tmp = child(fm.temporaryDirectory.path, UUID().uuidString)
    do {
      try fm.createDirectory(
        atPath: tmp, withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700])
    } catch {
      message(error.localizedDescription)
      return
    }
    tempPaths.append(tmp)
    run(["e", "-spd", "-o" + tmp, "--", archive, e.id], password) { [self] _, pw in
      password = pw
      editorPath = child(tmp, url(e.name).lastPathComponent)
      guard
        (try? fm.attributesOfItem(atPath: editorPath)[.type] as? FileAttributeType) == .typeRegular
      else { return }
      if edit { trackEdits(at: editorPath) }
      if ToolPreferences.open(edit ? "editor" : "viewer", paths: [editorPath]) {
        if edit
          && ask(
            tr("Finish editing in the external app, then click OK to update this archive."),
            confirm: true) != nil
        {
          saveEdit()
        }
        return
      }
      sheet = .editor
    }
  }
  func saveEdit() {
    sheet = nil
    if inside {
      let edited = editorPath
      updateArchive([(edited, editID)], confirm: false) { [weak self] in
        self?.forgetEdits(at: edited)
      }
    } else {
      changed()
    }
  }
}
