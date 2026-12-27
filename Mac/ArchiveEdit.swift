import SwiftUI

struct ArchiveUpdate {
  let path: String
  let sources: [(String, String)]
  let password: String
  let encryptedHeaders: Bool
  let engine: Engine
  var format: String? = nil

  // Keep the original in place until the new archive passes its integrity test.
  func commit(generation: UInt64? = nil, _ progress: @escaping (String) -> Void) throws {
    let start = generation ?? engine.generation
    try engine.checkCancellation(start)
    guard !path.utf8.contains(0) else { throw CocoaError(.fileWriteInvalidFileName) }
    let typeSwitch = format.map { ["-t" + $0] } ?? []
    let original = url(path)
    let before = try fm.attributesOfItem(atPath: path)
    guard before[.type] as? FileAttributeType == .typeRegular, !sources.isEmpty else {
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
      let parts = id.components(separatedBy: "/")
      guard !parts.contains(where: { ["", ".", ".."].contains($0) }), !id.contains("\\"),
        !src.utf8.contains(0), !id.utf8.contains(0), id.rangeOfCharacter(from: .newlines) == nil
      else { throw CocoaError(.fileWriteInvalidFileName) }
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
    if !password.isEmpty {
      _ = try engine.run(
        ["t", "-bsp1", "-spd"] + typeSwitch + ["--", copy.path], cwd: staging.path,
        password: password,
        generation: start,
        progress: progress)
    }
    for (source, target) in pending {
      try engine.checkCancellation(start)
      try fm.copyItem(at: source, to: target)
    }
    let members = sources.map { $0.1 }
    var flags = ["u", "-up1q1r2x2y2z2w2", "-spd", "-bsp1", "-snl"] + typeSwitch
    if !password.isEmpty {
      if (format ?? original.pathExtension.lowercased()) == "zip" { flags.append("-mem=AES256") }
      if encryptedHeaders && (format ?? original.pathExtension.lowercased()) == "7z" {
        flags.append("-mhe=on")
      }
    }
    _ = try engine.run(
      flags + ["--", copy.path] + members, cwd: staging.path, password: password, generation: start,
      progress: progress
    )
    _ = try engine.run(
      ["t", "-bsp1", "-spd"] + typeSwitch + ["--", copy.path], cwd: staging.path,
      password: password,
      generation: start,
      progress: progress)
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
  func updateArchive(_ pairs: [(String, String)], confirm: Bool = true) {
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
    var pw = password
    if encrypted && pw.isEmpty {
      guard let new = ask(tr("Enter password"), secret: true), !new.isEmpty else { return }
      pw = new
    }
    let job = ArchiveUpdate(
      path: archive, sources: pairs, password: pw, encryptedHeaders: encryptedHeaders,
      engine: engine, format: archiveType)
    mayPause = true
    let generation = engine.generation
    operation = tr("Updating")
    busy = true
    status = operation
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      var last = Date.distantPast
      let result = Result {
        try job.commit(generation: generation) { chunk in
          if Date().timeIntervalSince(last) > 0.15 {
            last = Date()
            DispatchQueue.main.async {
              self.status = String(chunk.suffix(160)).replacingOccurrences(of: "\u{8}", with: "")
            }
          }
        }
      }
      DispatchQueue.main.async { [self] in
        busy = false
        status = ""
        switch result {
        case .success:
          password = job.password
          changed()
        case .failure(EngineError.cancelled): break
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
    if inside { updateArchive([(editorPath, editID)], confirm: false) } else { changed() }
  }
}
