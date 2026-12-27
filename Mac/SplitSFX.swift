import Darwin
import Foundation

/// On Windows the GUI stub reads NAME.7z.001 next to NAME.exe.
/// A direct macOS "7zz -sfx -v" call would instead write NAME.exe.001.
enum SplitSFX {
  private static func conflict(_ url: URL) -> CocoaError {
    CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: url.path])
  }

  /// Refuse stale higher-numbered parts as well as collisions with new parts.
  private static func checkDestination(_ stub: URL, volume: URL) throws {
    let dir = stub.deletingLastPathComponent()
    let prefix = volume.lastPathComponent.lowercased() + "."
    for file in try FileManager.default.contentsOfDirectory(
      at: dir, includingPropertiesForKeys: nil)
    {
      let name = file.lastPathComponent.lowercased()
      if name == stub.lastPathComponent.lowercased()
        || name == volume.lastPathComponent.lowercased()
      {
        throw conflict(file)
      }
      if name.hasPrefix(prefix) {
        let suffix = name.dropFirst(prefix.count)
        if suffix.count >= 3 && suffix.allSatisfy({ $0.isASCII && $0.isNumber }) {
          throw conflict(file)
        }
      }
    }
  }

  private struct Published {
    let path: String
    let device: dev_t
    let inode: ino_t

    init(_ source: URL, _ destination: URL) throws {
      var st = stat()
      guard lstat(source.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG else {
        throw CocoaError(.fileReadCorruptFile)
      }
      path = destination.path
      device = st.st_dev
      inode = st.st_ino
      // The private staging folder and destination share a filesystem. An
      // exclusive rename also protects a file created after our initial scan.
      guard renamex_np(source.path, path, UInt32(RENAME_EXCL)) == 0 else {
        let issue = errno
        if issue == EEXIST { throw SplitSFX.conflict(destination) }
        throw POSIXError(POSIXErrorCode(rawValue: issue) ?? .EIO)
      }
    }

    func rollback() {
      var st = stat()
      if lstat(path, &st) == 0, st.st_dev == device, st.st_ino == inode {
        _ = unlink(path)
      }
    }
  }

  /// The caller verifies the bundled module before requesting the operation.
  /// Return the launcher first, then all volumes in numeric order for attachment.
  static func create(
    target: String, switches: [String], sources: [String], cwd: String, password: String,
    engine: Engine, generation: UInt64, progress: @escaping (String) -> Void
  ) throws -> [URL] {
    try engine.checkCancellation(generation)
    let fm = FileManager.default
    let modules = switches.filter { $0.lowercased().hasPrefix("-sfx") }
    guard target.hasPrefix("/"), !target.hasSuffix("/"), !target.utf8.contains(0),
      !sources.isEmpty, modules.count == 1, modules[0].dropFirst(4).hasPrefix("/"),
      !modules[0].utf8.contains(0), switches.contains(where: { $0.hasPrefix("-v") }),
      !switches.contains(where: { $0.lowercased().hasPrefix("-sdel") || $0 == "--" })
    else { throw CocoaError(.fileWriteInvalidFileName) }

    let module = URL(fileURLWithPath: String(modules[0].dropFirst(4)))
    let stub = URL(fileURLWithPath: target)
    guard stub.pathExtension.lowercased() == "exe", module.lastPathComponent == "7z.sfx",
      try module.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
    else { throw CocoaError(.fileReadUnsupportedScheme) }
    let dir = stub.deletingLastPathComponent()
    let volume = stub.deletingPathExtension().appendingPathExtension("7z")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try checkDestination(stub, volume: volume)

    let stage = dir.appendingPathComponent(".7zip-sfx-" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(
      at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: stage) }
    let stagedVolume = stage.appendingPathComponent(volume.lastPathComponent)
    let options = switches.filter { $0 != modules[0] && $0 != "-t7z" }
    let command =
      ["a", "-t7z", "-spd", "-bsp1", "-xr!" + stage.lastPathComponent]
      + options + ["--", stagedVolume.path] + sources
    _ = try engine.run(
      command, cwd: cwd, password: password, generation: generation, progress: progress)
    try engine.checkCancellation(generation)

    let count = try fm.contentsOfDirectory(atPath: stage.path).count
    guard count > 0 else { throw CocoaError(.fileReadCorruptFile) }
    let parts = try (1...count).map { number -> URL in
      let digits = String(number)
      let suffix = String(repeating: "0", count: max(0, 3 - digits.count)) + digits
      let part = stagedVolume.appendingPathExtension(suffix)
      let info = try part.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
      guard info.isRegularFile == true, (info.fileSize ?? 0) > 0 else {
        throw CocoaError(.fileReadCorruptFile)
      }
      return part
    }
    _ = try engine.run(
      ["t", "-spd", "-bsp1", "--", parts[0].path], cwd: stage.path,
      password: password, generation: generation, progress: progress)
    let launcher = stage.appendingPathComponent(stub.lastPathComponent)
    try fm.copyItem(at: module, to: launcher)
    guard fm.contentsEqual(atPath: launcher.path, andPath: module.path) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    try checkDestination(stub, volume: volume)
    var published = [Published]()
    let destinations = parts.map { dir.appendingPathComponent($0.lastPathComponent) }
    do {
      // The launcher becomes visible only once every verified part is in place.
      for (part, destination) in zip(parts, destinations) {
        try engine.checkCancellation(generation)
        published.append(try Published(part, destination))
      }
      try engine.checkCancellation(generation)
      published.append(try Published(launcher, stub))
      return [stub] + destinations
    } catch {
      for file in published.reversed() { file.rollback() }
      throw error
    }
  }
}
