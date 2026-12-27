import AppKit
import UniformTypeIdentifiers

/// A temporary copy may be handed to another app only after every component
/// has been checked. In particular, never follow an archived link to a local file.
enum MemberFiles {
  static func isRelative(_ id: String) -> Bool {
    !id.contains("\\") && !id.utf8.contains(0)
      && id.rangeOfCharacter(from: .newlines) == nil
      && !id.components(separatedBy: "/").contains(where: { ["", ".", ".."].contains($0) })
  }

  static func validate(_ entries: [Entry], in root: URL) throws -> [URL] {
    guard !entries.isEmpty else { throw CocoaError(.fileNoSuchFile) }
    return try entries.map { entry in
      guard isRelative(entry.id) else { throw CocoaError(.fileReadInvalidFileName) }
      let parts = entry.id.split(separator: "/")
      var path = root
      for (index, part) in parts.enumerated() {
        path.appendPathComponent(String(part), isDirectory: false)
        let info = try fm.attributesOfItem(atPath: path.path)
        let regular = index == parts.count - 1 && !entry.folder
        let expected: FileAttributeType = regular ? .typeRegular : .typeDirectory
        guard info[.type] as? FileAttributeType == expected else {
          throw CocoaError(.fileReadUnsupportedScheme)
        }
        if regular, entry.size >= 0, (info[.size] as? NSNumber)?.int64Value != entry.size {
          throw CocoaError(.fileReadCorruptFile)
        }
      }
      if entry.folder {
        var failure: Error?
        guard
          let tree = fm.enumerator(
            at: path, includingPropertiesForKeys: [.fileResourceTypeKey],
            errorHandler: { _, error in
              failure = error
              return false
            })
        else { throw CocoaError(.fileReadNoPermission) }
        for case let file as URL in tree {
          let type = try file.resourceValues(forKeys: [.fileResourceTypeKey]).fileResourceType
          guard type == .regular || type == .directory else {
            throw CocoaError(.fileReadUnsupportedScheme)
          }
        }
        if let failure { throw failure }
      }
      return path
    }
  }

  static func canOpenAsDocument(_ file: URL) -> Bool {
    let ext = file.pathExtension.lowercased()
    guard
      ![
        "command", "sh", "bash", "zsh", "scpt", "workflow", "terminal", "exe", "msi", "pkg", "dmg",
        "app", "webloc", "inetloc", "url", "desktop", "lnk",
      ].contains(ext),
      !fm.isExecutableFile(atPath: file.path),
      let type = UTType(filenameExtension: ext),
      !type.conforms(to: .executable), !type.conforms(to: .script),
      !type.conforms(to: .bundle), !type.conforms(to: .application),
      !type.conforms(to: .aliasFile)
    else { return false }
    return type.conforms(to: .data)
  }
}

extension Panel {
  /// Materialize only the requested entries in a private, retained directory.
  /// Directory paths are preserved so two entries with the same basename stay distinct.
  func withMemberFiles(_ entries: [Entry], perform: @escaping ([URL], URL) -> Void) {
    guard !busy, !loading, inside, !entries.isEmpty else { return }
    guard !duplicatePaths, entries.allSatisfy({ MemberFiles.isRelative($0.id) }) else {
      show(tr("This selection has ambiguous archive paths."))
      return
    }
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    do {
      try fm.createDirectory(
        at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    } catch {
      show(error.localizedDescription)
      return
    }
    tempPaths.append(root.path)
    let args = ["x", "-spd", "-aou", "-bsp1", "-o" + root.path, "--", archive] + entries.map(\.id)
    run(args, password) { [self] _, key in
      password = key
      busy = true
      mayPause = false
      let token = engine.generation
      DispatchQueue.global(qos: .userInitiated).async {
        let checked = Result { try MemberFiles.validate(entries, in: root) }
        DispatchQueue.main.async { [self] in
          busy = false
          guard engine.generation == token else { return }
          switch checked {
          case .success(let paths): perform(paths, root)
          case .failure(let error): show(error.localizedDescription)
          }
        }
      }
    }
  }

  func openOutside() {
    guard !busy, !loading, selection.count == 1, let item = selected.first else { return }
    if !inside {
      NSWorkspace.shared.open(url(item.id))
      return
    }
    guard !item.folder else { return }
    withMemberFiles([item]) { [self] files, _ in
      guard let file = files.first else { return }
      guard MemberFiles.canOpenAsDocument(file),
        let app = NSWorkspace.shared.urlForApplication(toOpen: file),
        app.standardizedFileURL != Bundle.main.bundleURL.standardizedFileURL
      else {
        show(tr("Extract this file first, or use the built-in viewer."))
        return
      }
      let alert = NSAlert()
      alert.messageText = tr("Open Outside")
      alert.informativeText =
        item.id + "\n\n" + tr("Open a temporary copy with") + " "
        + app.deletingPathExtension().lastPathComponent + "?\n"
        + tr("Changes to this copy do not update the archive.")
      alert.addButton(withTitle: tr("Cancel"))
      alert.addButton(withTitle: tr("Open"))
      guard alert.runModal() == .alertSecondButtonReturn else { return }
      NSWorkspace.shared.open([file], withApplicationAt: app, configuration: .init()) { _, error in
        if let error { DispatchQueue.main.async { self.message(error.localizedDescription) } }
      }
    }
  }

  func compareSelection(other: Panel? = nil) {
    let entries = selected
    guard !busy, !loading, (1...2).contains(entries.count), !entries.contains(where: { $0.folder }),
      let window = NSApp.keyWindow
    else { return }
    var peer: Panel?
    var second: Entry?
    if entries.count == 1, let other, other !== self, !other.busy, !other.loading,
      other.sheet == nil
    {
      if other.selection.count == 1 {
        second = other.selected.first
      } else if other.selection.isEmpty {
        second = other.rows.first { $0.name == entries[0].name }
      }
      if second?.folder == true { second = nil }
      if second != nil { peer = other }
    }
    guard inside || second != nil else {
      compareFiles()
      return
    }
    var chosen: URL?
    if entries.count == 1, second == nil {
      let picker = NSOpenPanel()
      picker.title = tr("Select a second file")
      picker.directoryURL = url(otherDirectory?() ?? directory)
      guard picker.runModal() == .OK, let path = picker.url else { return }
      chosen = path
    }
    let peerArchive = peer?.archive
    func finish(_ files: [URL]) {
      var paths = files.map(\.path)
      if let chosen { paths.append(chosen.path) }
      if let peer, let second {
        if peer.inside {
          guard !peer.busy, !peer.loading, peer.sheet == nil, peer.archive == peerArchive else {
            return
          }
          peer.withMemberFiles([second]) { [self] otherFiles, _ in
            guard !busy, sheet == nil else { return }
            comparePaths(paths + otherFiles.map(\.path), window: window)
          }
          return
        }
        guard peerArchive?.isEmpty == true else { return }
        paths.append(second.id)
      }
      comparePaths(paths, window: window)
    }
    if inside {
      withMemberFiles(entries) { files, _ in finish(files) }
    } else {
      finish(entries.map { url($0.id) })
    }
  }

  func hashSelection(_ method: String) {
    guard !busy, !loading, !selection.isEmpty, !selected.isEmpty else { return }
    let args = ["h", "-scrc" + method, "-spd", "--"]
    if !inside {
      run(args + selected.map(\.id)) { [self] out, _ in show(out) }
      return
    }
    let rows = selected
    let folders = Set(rows.filter(\.folder).map(\.id))
    let entries = rows.filter { entry in
      !entry.id.indices.contains(where: {
        entry.id[$0] == "/" && folders.contains(String(entry.id[..<$0]))
      })
    }
    withMemberFiles(entries) { [self] _, root in
      run(args + entries.map(\.id), cwd: root.path) { [self] out, _ in
        if (try? fm.removeItem(at: root)) != nil { tempPaths.removeAll { $0 == root.path } }
        show(out)
      }
    }
  }
}
