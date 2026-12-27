import Foundation

@main private struct Tests {
  static func main() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let fm = FileManager.default
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let entry = dir.appendingPathComponent("Note 1.txt")
    try Data().write(to: entry)
    let file = dir.appendingPathComponent("descript.ion")
    func bytes() throws -> Data { try Data(contentsOf: file) }
    func check(_ condition: @autoclosure () throws -> Bool) throws {
      if try !condition() { fatalError("Unexpected sidecar contents") }
    }
    func rejects(_ operation: () throws -> Void) {
      do {
        try operation()
        fatalError("Expected operation to fail")
      } catch {}
    }
    let fresh = try Sidecar.Edit(path: entry.path)
    try fresh.save("  ")
    try check(!fm.fileExists(atPath: file.path))
    try fresh.save("First comment")
    try check(try bytes() == Data("\"Note 1.txt\" First comment\r\n".utf8))
    try check(Sidecar.comment(for: entry.path) == "First comment")
    rejects { try fresh.save("Conflict") }
    try Sidecar.Edit(path: entry.path).save("Привет")
    try check(try bytes() == Data("\u{feff}\r\n\"Note 1.txt\" Привет\r\n".utf8))
    try check(Sidecar.comment(for: entry.path) == "Привет")
    try Sidecar.Edit(path: entry.path).save("")
    try check(Sidecar.comment(for: entry.path) == nil)
    let other = "other.txt  unrelated   \n# row\r\n"
    let suffix = "\u{4}private metadata"
    try Data((other + "\"NOTE 1.TXT\"\told" + suffix + "\r\nlast.txt value").utf8).write(to: file)
    let previous = try Sidecar.Edit(path: entry.path)
    try check(previous.comment == "old")
    try previous.save("New")
    try check(
      try bytes() == Data((other + "\"Note 1.txt\" New" + suffix + "\r\nlast.txt value").utf8))
    try check(Sidecar.comment(for: entry.path) == "New")
    rejects { try previous.save("Stale") }
    let current = try Sidecar.Edit(path: entry.path)
    rejects { try current.save("line\nline") }
    try Data([0xff, 0xfe, 65, 0]).write(to: file)
    rejects { _ = try Sidecar.Edit(path: entry.path) }
    try check(try bytes() == Data([0xff, 0xfe, 65, 0]))
    try fm.removeItem(at: file)
    try fm.createSymbolicLink(at: file, withDestinationURL: entry)
    rejects { _ = try Sidecar.Edit(path: entry.path) }
    try check(Sidecar.comment(for: entry.path) == nil)
    try check(try Data(contentsOf: entry).isEmpty)
    print(
      "PASS: descript.ion quoting, UTF-8 BOM, case matching, removal, opaque metadata, stale edits, invalid encoding and symlinks"
    )
  }
}
