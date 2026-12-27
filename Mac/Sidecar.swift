import Darwin
import Foundation

/// 7-Zip FSFolder.cpp and TextPairs.cpp use UTF-8 "descript.ion" files.
/// Preserve lines from other applications, including their control-D metadata.
enum Sidecar {
  struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
  }
  private static let bom = Data([0xef, 0xbb, 0xbf])
  private static let maxBytes = 16 * 1024 * 1024

  private struct Stamp: Equatable {
    let device: dev_t, inode: ino_t, bytes: off_t, seconds: Int, nanos: Int, mode: mode_t
    init(_ info: stat) throws {
      guard info.st_mode & S_IFMT == S_IFREG else {
        throw Failure("The description file is not a regular file.")
      }
      guard info.st_size <= maxBytes else { throw Failure("The description file exceeds 16 MiB.") }
      device = info.st_dev
      inode = info.st_ino
      bytes = info.st_size
      seconds = info.st_mtimespec.tv_sec
      nanos = info.st_mtimespec.tv_nsec
      mode = info.st_mode
    }
  }

  private static func stamp(_ file: URL) throws -> Stamp? {
    var info = stat()
    guard lstat(file.path, &info) == 0 else {
      if errno == ENOENT { return nil }
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    return try Stamp(info)
  }

  private struct Pair {
    let name: String, value: String, suffix: String
    init?(_ line: String) {
      let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { return nil }
      let end: String.Index
      if text.first == "\"" {
        guard let quote = text.dropFirst().firstIndex(of: "\"") else { return nil }
        name = String(text[text.index(after: text.startIndex)..<quote])
        end = text.index(after: quote)
      } else {
        guard let i = text.firstIndex(where: { $0 == " " || $0 == "\t" }) else { return nil }
        name = String(text[..<i])
        end = i
      }
      let rest = text[end...].trimmingCharacters(in: .whitespacesAndNewlines)
      let cut = rest.firstIndex(of: "\u{4}") ?? rest.endIndex
      value = String(rest[..<cut])
      suffix = String(rest[cut...])
    }
  }

  private final class Contents {
    let stamp: Stamp
    let data: Data
    let text: String
    let values: [String: String]
    init(_ file: URL, stamp: Stamp) throws {
      let fd = Darwin.open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
      guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
      let reader = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
      defer { try? reader.close() }
      var info = stat()
      guard fstat(fd, &info) == 0, try Stamp(info) == stamp else { throw Sidecar.changed() }
      self.stamp = stamp
      data = try reader.read(upToCount: Sidecar.maxBytes + 1) ?? Data()
      guard data.count == stamp.bytes else { throw Sidecar.changed() }
      let body = data.starts(with: Sidecar.bom) ? data.dropFirst(3) : data[...]
      guard let string = String(data: body, encoding: .utf8), !string.utf8.contains(0) else {
        throw Failure(
          "Cannot edit this description file without changing its encoding. UTF-8 is required.")
      }
      text = string
      var entries = [String: String]()
      string.enumerateLines { line, _ in
        if let pair = Pair(line) { entries[pair.name.lowercased()] = pair.value }
      }
      values = entries
    }
  }

  private static let cache: NSCache<NSString, Contents> = {
    let c = NSCache<NSString, Contents>()
    c.countLimit = 64
    c.totalCostLimit = 32 * 1024 * 1024
    return c
  }()
  private static func changed() -> Failure {
    Failure("The description file changed. Reopen the comment and try again.")
  }
  private static func read(_ file: URL, cached: Bool = false) throws -> Contents? {
    guard let stamp = try stamp(file) else { return nil }
    if cached, let found = cache.object(forKey: file.path as NSString), found.stamp == stamp {
      return found
    }
    let contents = try Contents(file, stamp: stamp)
    cache.setObject(
      contents, forKey: file.path as NSString,
      cost: contents.data.count + contents.values.count * 160)
    return contents
  }
  static func comment(for path: String) -> String? {
    let target = URL(fileURLWithPath: path, isDirectory: false)
    let file = target.deletingLastPathComponent().appendingPathComponent(
      "descript.ion", isDirectory: false)
    return try? read(file, cached: true)?.values[target.lastPathComponent.lowercased()]
  }

  struct Edit {
    let file: URL, name: String
    private let original: Contents?
    var existing: Bool { original != nil }
    var comment: String { original?.values[name.lowercased()] ?? "" }
    init(path: String) throws {
      let target = URL(fileURLWithPath: path, isDirectory: false)
      name = target.lastPathComponent
      guard !name.isEmpty, !name.contains("\""),
        name == name.trimmingCharacters(in: .whitespacesAndNewlines),
        name.rangeOfCharacter(from: .newlines) == nil
      else { throw Failure("This name cannot be represented in descript.ion.") }
      file = target.deletingLastPathComponent().appendingPathComponent(
        "descript.ion", isDirectory: false)
      original = try Sidecar.read(file)
    }
    func save(_ input: String) throws {
      let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
      guard value.rangeOfCharacter(from: .newlines) == nil, !value.contains("\u{4}"),
        !value.utf8.contains(0)
      else { throw Failure("A description must fit on one line.") }
      guard !value.utf8.elementsEqual(comment.utf8) else { return }
      let quoted = name.contains(" ") || name.contains("\t") ? "\"" + name + "\"" : name
      var body = ""
      var matched = false
      let text = original?.text ?? ""
      text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byLines) {
        line, range, whole, _ in
        guard let line, let pair = Pair(line), pair.name.lowercased() == name.lowercased() else {
          body += text[whole]
          return
        }
        let suffix = pair.suffix
        if !matched, !value.isEmpty || !suffix.isEmpty {
          body += quoted + " " + value + suffix + text[range.upperBound..<whole.upperBound]
        }
        matched = true
      }
      if !matched && !value.isEmpty {
        if !body.isEmpty && !body.hasSuffix("\r\n") && !body.hasSuffix("\n")
          && !body.hasSuffix("\r")
        {
          body += "\r\n"
        }
        body += quoted + " " + value + "\r\n"
      }
      var data = Data(body.utf8)
      if original?.data.starts(with: Sidecar.bom) == true {
        data.insert(contentsOf: Sidecar.bom, at: 0)
      } else if !body.utf8.allSatisfy({ $0 < 128 }) {
        data.insert(contentsOf: [0xef, 0xbb, 0xbf, 13, 10], at: 0)
      }
      guard data.count <= Sidecar.maxBytes else {
        throw Failure("The description file exceeds 16 MiB.")
      }
      let current = try Sidecar.read(file)
      guard original?.stamp == current?.stamp, original?.data == current?.data else {
        throw Sidecar.changed()
      }
      if let current {
        guard access(file.path, W_OK) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        let stage = file.deletingLastPathComponent().appendingPathComponent(
          ".7zip-" + UUID().uuidString)
        try data.write(to: stage, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: stage) }
        guard chmod(stage.path, current.stamp.mode & 0o777) == 0,
          try Sidecar.stamp(file) == current.stamp
        else { throw Sidecar.changed() }
        _ = try FileManager.default.replaceItemAt(file, withItemAt: stage)
      } else {
        try data.write(to: file, options: .withoutOverwriting)
      }
      Sidecar.cache.removeObject(forKey: file.path as NSString)
    }
  }
}
