import AppKit

// Cut is an in-process permission to move one exact selection. Another application's
// file URLs always mean copy, even if it publishes a custom "move" pasteboard type.
private enum FileClipboard {
  struct Identity: Equatable {
    let path: String
    let volume: UInt64
    let inode: UInt64

    init(_ path: String) throws {
      let attrs = try fm.attributesOfItem(atPath: path)
      guard let volume = attrs[.systemNumber] as? NSNumber,
        let inode = attrs[.systemFileNumber] as? NSNumber
      else {
        throw CocoaError(.fileReadUnknown)
      }
      self.path = path
      self.volume = volume.uint64Value
      self.inode = inode.uint64Value
    }
  }

  private struct Cut {
    let board: NSPasteboard.Name
    let revision: Int
    let sources: [Identity]
  }
  private static var pending: Cut?

  static func write(_ files: [URL], cut: Bool, board: NSPasteboard) throws {
    guard !files.isEmpty else { return }
    let identities = cut ? try files.map { try Identity($0.path) } : []
    board.clearContents()
    guard board.writeObjects(files.map { $0 as NSURL }) else {
      throw CocoaError(.fileWriteUnknown)
    }
    pending = cut ? Cut(board: board.name, revision: board.changeCount, sources: identities) : nil
  }

  static func read(_ board: NSPasteboard) throws -> ([Entry], Bool) {
    let revision = board.changeCount
    let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    let urls = board.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    var entries = [Entry]()
    var seen = Set<String>()
    for file in urls {
      guard file.isFileURL, ["", "localhost"].contains(file.host ?? ""),
        file.path.hasPrefix("/"), file.path != "/", !file.path.utf8.contains(0)
      else {
        throw CocoaError(.fileReadUnsupportedScheme)
      }
      guard seen.insert(file.path).inserted else { continue }
      let attrs = try fm.attributesOfItem(atPath: file.path)
      let kind = attrs[.type] as? FileAttributeType
      guard kind == .typeDirectory || kind == .typeRegular || kind == .typeSymbolicLink else {
        throw CocoaError(.fileReadUnsupportedScheme)
      }
      entries.append(
        Entry(
          id: file.path, name: file.lastPathComponent, folder: kind == .typeDirectory,
          size: (attrs[.size] as? NSNumber)?.int64Value ?? -1, packed: -1,
          modified: "", attributes: "", crc: ""))
    }
    guard board.changeCount == revision else { throw EngineError.cancelled }
    guard let move = pending, move.board == board.name, move.revision == revision else {
      return (entries, false)
    }
    guard try entries.map({ try Identity($0.id) }) == move.sources else {
      pending = nil
      throw EngineError.failed(tr("The cut files changed. Select them again before moving."))
    }
    return (entries, true)
  }

  static func consumeCut() { pending = nil }

  // Flat views may include both a folder and its descendants.
  static func roots(_ entries: [Entry]) -> [Entry] {
    let folders = Set(entries.filter(\.folder).map(\.id))
    guard !folders.isEmpty else { return entries }
    return entries.filter { entry in
      !entry.id.indices.contains { i in
        entry.id[i] == "/" && folders.contains(String(entry.id[..<i]))
      }
    }
  }
}

extension Panel {
  func copyNames() { copyText(paths: false, board: .general) }
  func copyPaths() { copyText(paths: true, board: .general) }
  func copySelection(cut: Bool) { copySelection(cut: cut, board: .general) }
  func pasteSelection() { pasteSelection(board: .general) }

  func copyText(paths: Bool, board: NSPasteboard) {
    guard !busy, !loading, sheet == nil, !selected.isEmpty else { return }
    let text = selected.map { row -> String in
      if !paths { return row.name }
      return inside ? archive + "/" + row.id : row.id
    }.joined(separator: paths ? "\n" : "\r\n")
    board.clearContents()
    board.setString(text, forType: .string)
  }

  func copySelection(cut: Bool, board: NSPasteboard) {
    guard !busy, !loading, sheet == nil else { return }
    let roots = FileClipboard.roots(selected)
    guard !roots.isEmpty else { return }
    if !inside {
      do { try FileClipboard.write(roots.map { url($0.id) }, cut: cut, board: board) } catch {
        show(error.localizedDescription)
      }
      return
    }

    guard !cut else {
      show(tr("Use Move To (F6) to extract entries and confirm their removal from the archive."))
      return
    }
    // Real file URLs also paste into Finder. ArchivePromise applies the same
    // path and symlink checks as a drag out of the archive.
    let exports = roots.compactMap { ArchivePromise(panel: self, member: $0) }
    guard exports.count == roots.count else {
      show(tr("Cannot copy ambiguous archive entries. Extract to a new folder instead."))
      return
    }
    let temporary = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let revision = board.changeCount
    let generation = engine.generation
    busy = true
    operation = tr("Copying")
    mayPause = false
    status = ""
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      let result = Result { () -> [URL] in
        try fm.createDirectory(
          at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var files = [URL]()
        for (index, item) in exports.enumerated() {
          try engine.checkCancellation(generation)
          DispatchQueue.main.async { self.status = item.name }
          let dir = temporary.appendingPathComponent(String(index))
          try fm.createDirectory(at: dir, withIntermediateDirectories: false)
          let target = dir.appendingPathComponent(item.name)
          try item.deliver(to: target)
          files.append(target)
        }
        try engine.checkCancellation(generation)
        return files
      }
      DispatchQueue.main.async { [self] in
        busy = false
        status = ""
        do {
          let files = try result.get()
          // The user may have copied something else during a long extraction.
          guard board.changeCount == revision else { throw EngineError.cancelled }
          try FileClipboard.write(files, cut: false, board: board)
          tempPaths.append(temporary.path)
        } catch {
          try? fm.removeItem(at: temporary)
          if case EngineError.cancelled = error { return }
          show(error.localizedDescription)
        }
      }
    }
  }

  func pasteSelection(board: NSPasteboard) {
    guard !busy, !loading, sheet == nil else { return }
    do {
      let (entries, cut) = try FileClipboard.read(board)
      let files = FileClipboard.roots(entries)
      guard !files.isEmpty else {
        NSSound.beep()
        return
      }
      if inside {
        guard requireWritable() else { return }
        if cut
          && ask(tr("Copy into this archive and keep the original files?"), confirm: true) == nil
        {
          return
        }
        if cut { FileClipboard.consumeCut() }
        add(files.map(\.id))
      } else {
        if cut {
          FileClipboard.consumeCut()
          if files.allSatisfy({ parent($0.id) == directory }) { return }
        }
        transferFiles(to: directory == "/" ? "/" : directory + "/", move: cut, inputs: files)
      }
    } catch EngineError.cancelled { return } catch { show(error.localizedDescription) }
  }
}
