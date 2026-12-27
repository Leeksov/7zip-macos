import AppKit

extension Panel {
  func dropFiles(_ urls: [URL], into folder: Entry?) -> Bool {
    guard !busy, !loading, sheet == nil, !urls.isEmpty,
      urls.allSatisfy({ $0.isFileURL && $0.path != "/" && !$0.path.isEmpty })
    else { return false }
    guard let folder else {
      add(urls.map(\.path))
      return true
    }
    guard folder.folder, rows.contains(where: { $0.id == folder.id && $0.folder }) else {
      return false
    }
    if inside {
      guard requireWritable(), ArchiveUpdate.valid(folder.id) else { return false }
      updateArchive(urls.map { ($0.path, folder.id + "/" + $0.lastPathComponent) })
    } else {
      let inputs = urls.map { item -> Entry in
        let isFolder =
          (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory)
          ?? item.hasDirectoryPath
        return Entry(
          id: item.path, name: item.lastPathComponent, folder: isFolder, size: -1, packed: -1,
          modified: "", attributes: "", crc: "")
      }
      transferFiles(to: folder.id + "/", move: false, inputs: inputs)
    }
    return true
  }

  /// In a split window the other pane can be an archive, not just its enclosing folder.
  func routeTransfer(_ move: Bool, samePane: Bool = false) {
    guard !busy, !loading, !selected.isEmpty else { return }
    guard !samePane, otherDirectory?() != nil, let target = partner, target.inside else {
      transfer(move, samePane: samePane)
      return
    }
    guard !target.busy, !target.loading, target.sheet == nil else {
      NSSound.beep()
      return
    }
    let task = tr(move ? "Move to" : "Copy to")
    guard ask(task + "\n" + target.currentLocation, confirm: true) != nil else { return }
    sendToArchive(target, move: move)
  }

  func sendToArchive(_ target: Panel, move: Bool) {
    guard self !== target, !busy, !loading, !target.busy, !target.loading, target.inside,
      target.requireWritable(), !move || requireWritable()
    else { return }
    let sourceArchive = archive
    let dest = target.archive
    let prefix = target.prefix
    let picked = selected
    let selectedIDs = Set(picked.map(\.id))
    let inputs = picked.filter { entry in
      !entry.id.indices.contains {
        entry.id[$0] == "/" && selectedIDs.contains(String(entry.id[..<$0]))
      }
    }
    let names = inputs.map { ($0.id as NSString).lastPathComponent }
    guard !inputs.isEmpty, Set(names.map { $0.lowercased() }).count == names.count else {
      show(tr("Select items with distinct file names."))
      return
    }
    let originals = inside ? [archive] : inputs.map(\.id)
    let stamps = originals.compactMap { TransferStamp($0) }
    guard stamps.count == originals.count, let destination = TransferStamp(dest),
      !stamps.contains(where: { $0.sameFile(as: destination) })
    else {
      show(tr("Source and destination must be different."))
      return
    }
    func write(_ files: [URL]) {
      guard target.archive == dest, target.prefix == prefix, !target.busy, !target.loading,
        target.sheet == nil,
        TransferStamp(dest) == destination
      else {
        show(tr("The destination changed. Try again."))
        return
      }
      let pairs = zip(files, names).map { ($0.path, prefix + $1) }
      target.updateArchive(pairs) { [weak self, weak target] in
        guard move, let self, let target else { return }
        self.verifyMove(
          files: files, entries: inputs, originalArchive: sourceArchive, sourcePaths: originals,
          baseline: stamps, target: target, ids: pairs.map { $0.1 })
      }
    }
    if inside {
      withMemberFiles(inputs) { files, _ in write(files) }
    } else {
      write(inputs.map { url($0.id) })
    }
  }

  // Verify content before offering to remove any source. A folder merged into a
  // nonempty destination may contain extra entries, so keep the originals if in doubt.
  private func verifyMove(
    files: [URL], entries: [Entry], originalArchive: String, sourcePaths: [String],
    baseline: [TransferStamp], target: Panel, ids: [String]
  ) {
    guard archive == originalArchive, !busy, !loading, sheet == nil,
      let saved = TransferStamp(target.archive)
    else { return }
    let dest = target.archive
    let key = target.password
    let types = target.archiveType.map { ["-t" + $0] } ?? []
    let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let generation = engine.generation
    busy = true
    mayPause = true
    operation = tr("Verifying copied files")
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      let result = Result { () throws -> Void in
        try fm.createDirectory(
          at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: scratch) }
        let options = ["x", "-spd", "-aos", "-o" + scratch.path] + types + ["--", dest] + ids
        _ = try engine.run(
          options, cwd: scratch.path, password: key, generation: generation, progress: { _ in })
        for (src, id) in zip(files, ids) {
          try engine.checkCancellation(generation)
          guard fm.contentsEqual(atPath: src.path, andPath: child(scratch.path, id)) else {
            throw CocoaError(.fileReadCorruptFile)
          }
        }
      }
      DispatchQueue.main.async { [self] in
        busy = false
        guard case .success = result, engine.generation == generation, archive == originalArchive,
          sourcePaths.compactMap({ TransferStamp($0) }) == baseline, TransferStamp(dest) == saved
        else {
          show(tr("The destination could not be verified. The original items were kept."))
          return
        }
        let question = NSAlert()
        question.messageText = tr("Files copied and verified")
        question.informativeText =
          dest + "\n" + tr("Remove the originals?") + "\n"
          + entries.prefix(6).map(\.name).joined(separator: "\n")
        question.addButton(withTitle: tr("Keep originals"))
        question.addButton(withTitle: tr(inside ? "Remove from archive" : "Move to Trash"))
        guard question.runModal() == .alertSecondButtonReturn, TransferStamp(dest) == saved,
          sourcePaths.compactMap({ TransferStamp($0) }) == baseline
        else { return }
        if inside {
          archiveDelete(entries.map(\.id), password: password)
        } else {
          do {
            for item in files { try fm.trashItem(at: item, resultingItemURL: nil) }
            changed()
          } catch { show(error.localizedDescription) }
        }
      }
    }
  }
}

private struct TransferStamp: Equatable {
  let dev: dev_t, inode: ino_t, seconds: Int, nanos: Int, size: off_t
  init?(_ path: String) {
    var value = stat()
    guard lstat(path, &value) == 0, value.st_mode & S_IFMT != S_IFLNK else { return nil }
    dev = value.st_dev
    inode = value.st_ino
    seconds = value.st_ctimespec.tv_sec
    nanos = value.st_ctimespec.tv_nsec
    size = value.st_size
  }
  func sameFile(as other: Self) -> Bool { dev == other.dev && inode == other.inode }
}
