import Foundation

/// Shared by the Finder extension and the app. Keep suggested names and actual
/// output paths in sync with UI/Common/ArchiveName.cpp and Explorer/ContextMenu.cpp.
enum ArchiveNaming {
  static let openTypes = [
    ("*", "as-all"), ("#", "as-parser"), ("#:e", "as-exe"), ("7z", "as-7z"),
    ("zip", "as-zip"), ("cab", "as-cab"), ("rar", "as-rar"),
  ]

  static func base(_ files: [URL], hash: Bool = false) -> String {
    guard let first = files.first else { return "Archive" }
    var name =
      files.count == 1
      ? first.lastPathComponent : first.deletingLastPathComponent().lastPathComponent
    // Keep compound extensions and dotfiles. A SHA-256 manifest includes the original extension.
    if !hash && files.count == 1 && !first.hasDirectoryPath,
      let dot = name.firstIndex(of: "."), dot != name.startIndex, dot == name.lastIndex(of: ".")
    {
      name = String(name[..<dot])
    }
    name = leaf(name)
    let protected: Set<String> = hash ? ["sha256"] : ["7z", "zip", "tar", "wim"]
    let stems = Set(
      files.compactMap { file -> String? in
        guard protected.contains(file.pathExtension.lowercased()) else { return nil }
        return file.deletingPathExtension().lastPathComponent.lowercased()
      })
    let key = name.lowercased()
    guard stems.contains(key) else { return name }
    var suffix = 2
    while stems.contains(key + "_\(suffix)") { suffix += 1 }
    return name + "_\(suffix)"
  }

  /// Handle first volumes such as Photos.7z.001 and Photos.part01.rar.
  static func folder(_ file: URL) -> String {
    let name = file.lastPathComponent
    guard !file.pathExtension.isEmpty else { return leaf(name + "~") }
    let ext = file.pathExtension.lowercased()
    let stem = file.deletingPathExtension().lastPathComponent
    let previous = (stem as NSString).pathExtension.lowercased()
    if (ext == "001" && ["7z", "bz2", "gz", "rar", "zip"].contains(previous))
      || (ext == "rar" && ["part1", "part01", "part001"].contains(previous))
    {
      return leaf((stem as NSString).deletingPathExtension)
    }
    return leaf(stem)
  }

  static func outputFolder(_ destination: String, for file: URL) -> String {
    let path = URL(fileURLWithPath: destination, isDirectory: true)
    guard path.lastPathComponent == "*" else { return destination }
    return path.deletingLastPathComponent().appendingPathComponent(folder(file), isDirectory: true)
      .path
  }

  static func display(_ name: String) -> String {
    let singleLine = name.components(separatedBy: .newlines).joined(separator: " ")
    return singleLine.count > 64
      ? String(singleLine.prefix(32)) + " … " + String(singleLine.suffix(32)) : singleLine
  }

  // Never let a generated folder refer to an ancestor or the multi-archive marker.
  private static func leaf(_ name: String) -> String {
    let trimmed = String(name.reversed().drop(while: { $0.isWhitespace }).reversed())
    return ["", ".", "..", "/", "*"].contains(trimmed) ? "Archive" : trimmed
  }
}
