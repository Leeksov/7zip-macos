import Foundation

/// Shared filesystem transfer worker for Copy To, Move To and clipboard paste.
/// Existing directories merge. An overwrite decision only applies to files.
enum TreeTransfer {
  private static let fm = FileManager.default

  private struct ID: Hashable {
    let device: dev_t
    let inode: ino_t
  }

  /// Keep an identity and change stamp across the asynchronous prompt and staging copy.
  private struct Item: Equatable {
    let id: ID
    let kind: mode_t
    let length: off_t
    let changed: Int
    let nanoseconds: Int

    static func read(_ url: URL) throws -> Item? {
      var st = stat()
      if lstat(url.path, &st) != 0 {
        if errno == ENOENT { return nil }
        throw NSError(
          domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: url.path])
      }
      return Item(
        id: ID(device: st.st_dev, inode: st.st_ino), kind: st.st_mode & S_IFMT,
        length: st.st_size, changed: st.st_ctimespec.tv_sec, nanoseconds: st.st_ctimespec.tv_nsec)
    }

    static func require(_ url: URL) throws -> Item {
      guard let item = try read(url) else {
        throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
      }
      return item
    }
  }

  private static func conflictError(_ url: URL) -> CocoaError {
    CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: url.path])
  }

  private static func path(_ input: String) throws -> URL {
    guard input.hasPrefix("/"), !input.utf8.contains(0),
      !input.split(separator: "/").contains("..")
    else { throw CocoaError(.fileWriteInvalidFileName) }
    return URL(fileURLWithPath: input, isDirectory: false).standardizedFileURL
  }

  /// Check even non-existent targets before creating directories. Do not follow a
  /// destination symlink into an unrelated tree. macOS aliases /tmp, /var and /etc.
  private static func checkParents(_ url: URL, excluding roots: Set<ID>) throws {
    var parent = url.deletingLastPathComponent()
    while parent.path != "/" {
      if let node = try Item.read(parent) {
        let systemAlias = node.kind == S_IFLNK && ["/var", "/tmp", "/etc"].contains(parent.path)
        guard node.kind == S_IFDIR || systemAlias, !roots.contains(node.id) else {
          throw conflictError(parent)
        }
      }
      parent.deleteLastPathComponent()
    }
  }

  private static func autoName(_ target: URL, directory: Bool, check: () throws -> Void) throws
    -> URL
  {
    let base = directory ? target : target.deletingPathExtension()
    let ext = directory || target.pathExtension.isEmpty ? "" : "." + target.pathExtension
    let folder = target.deletingLastPathComponent()
    for i in 1...Int.max {
      try check()
      let candidate = folder.appendingPathComponent(
        base.lastPathComponent + "_\(i)" + ext, isDirectory: false)
      if try Item.read(candidate) == nil { return candidate }
    }
    throw conflictError(target)
  }

  static func run(
    sources: [String], destination: String, move: Bool,
    check: () throws -> Void, conflict: (String) -> String, progress: (String) -> Void
  ) throws {
    guard !sources.isEmpty else { return }
    try check()
    let dest = try path(destination)
    let targetFolder = destination.hasSuffix("/") || sources.count > 1
    let isDirectory = try Item.read(dest)?.kind == S_IFDIR
    let container = (targetFolder || isDirectory) ? dest : dest.deletingLastPathComponent()
    let entries = try sources.map { value -> (URL, Item) in
      try check()
      let source = try path(value)
      guard source.path != "/" else { throw conflictError(source) }
      return (source, try Item.require(source))
    }
    let sourceIDs = Set(entries.map { $0.1.id })
    let directories = Set(entries.compactMap { $0.1.kind == S_IFDIR ? $0.1.id : nil })
    // A flat view can select both a directory and some of its descendants.
    var unique = Set<String>()
    let roots = try entries.filter { source, _ in
      guard unique.insert(source.path).inserted else { return false }
      if !directories.isEmpty {
        var parent = source.deletingLastPathComponent()
        while parent.path != "/" {
          if directories.contains(try Item.require(parent).id) { return false }
          parent.deleteLastPathComponent()
        }
      }
      return true
    }
    try checkParents(
      container.appendingPathComponent("item", isDirectory: false), excluding: directories)
    try check()
    try fm.createDirectory(at: container, withIntermediateDirectories: true)
    var policy: String?

    func transfer(_ source: URL, _ item: Item, _ proposed: URL) throws {
      try check()
      guard item.kind == S_IFDIR || item.kind == S_IFREG || item.kind == S_IFLNK else {
        throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSFilePathErrorKey: source.path])
      }
      let parent = proposed.deletingLastPathComponent()
      let parentID = try Item.require(parent).id
      progress(source.lastPathComponent)
      var target = proposed
      let existing = try Item.read(proposed)
      if let existing, existing.kind == S_IFDIR && item.kind == S_IFDIR && existing.id != item.id {
        // Merging two aliases of one folder, or into its ancestor, would
        // change entries that are still due to be visited.
        guard !sourceIDs.contains(existing.id), try Item.require(source).id == item.id else {
          throw conflictError(proposed)
        }
        var ancestor = source.deletingLastPathComponent()
        while ancestor.path != "/" {
          guard try Item.require(ancestor).id != existing.id else { throw conflictError(proposed) }
          ancestor.deleteLastPathComponent()
        }
        let children = try fm.contentsOfDirectory(atPath: source.path).sorted()
        for name in children {
          try check()
          guard try Item.require(source).id == item.id, try Item.require(proposed).id == existing.id
          else {
            throw conflictError(proposed)
          }
          let child = source.appendingPathComponent(name, isDirectory: false)
          try transfer(
            child, Item.require(child), proposed.appendingPathComponent(name, isDirectory: false))
        }
        if move {
          try check()
          guard try Item.require(source).id == item.id else { throw conflictError(source) }
          // Never recursively delete a merged source. Skipped and newly added
          // files must remain, even if they appeared after the initial listing.
          if rmdir(source.path) != 0 && errno != ENOTEMPTY && errno != EEXIST {
            throw NSError(
              domain: NSPOSIXErrorDomain, code: Int(errno),
              userInfo: [NSFilePathErrorKey: source.path])
          }
        }
        return
      }
      var replace = false
      if let existing {
        let answer = policy ?? conflict(source.path + "\n→ " + proposed.path)
        if ["a", "s", "u"].contains(answer) { policy = answer }
        switch answer {
        case "s", "n": return
        case "a", "y":
          guard item.kind == S_IFREG, existing.kind == S_IFREG, item.id != existing.id,
            !sourceIDs.contains(existing.id)
          else { throw conflictError(proposed) }
          replace = true
        case "u": target = try autoName(proposed, directory: item.kind == S_IFDIR, check: check)
        default: throw CocoaError(.userCancelled)
        }
      }
      try check()
      guard try Item.require(source) == item, try Item.require(parent).id == parentID else {
        throw conflictError(target)
      }
      if replace {
        let stage = parent.appendingPathComponent(
          ".7zip-copy-" + UUID().uuidString, isDirectory: false)
        defer { try? fm.removeItem(at: stage) }
        try fm.copyItem(at: source, to: stage)
        try check()
        guard try Item.read(target) == existing, try Item.require(source) == item,
          try Item.require(parent).id == parentID
        else { throw conflictError(target) }
        _ = try fm.replaceItemAt(target, withItemAt: stage, options: .usingNewMetadataOnly)
        if move {
          try check()
          guard try Item.require(source) == item else { throw conflictError(source) }
          try fm.trashItem(at: source, resultingItemURL: nil)
        }
      } else if move {
        try fm.moveItem(at: source, to: target)
      } else {
        try fm.copyItem(at: source, to: target)
      }
    }

    for (source, item) in roots {
      let target =
        targetFolder || isDirectory
        ? container.appendingPathComponent(source.lastPathComponent, isDirectory: false) : dest
      try transfer(source, item, target)
    }
  }
}
