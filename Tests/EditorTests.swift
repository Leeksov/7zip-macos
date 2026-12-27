import Foundation

@main struct EditorTests {
  static func main() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("file")
    for e in EditorEncoding.allCases {
      let start = e == .western ? "café €" : "Привет!"
      let text = start + "\r\nHello\n"
      let bytes = try e.signature + e.encode(text)
      try bytes.write(to: url)
      let d = try EditorFile(url, as: e.signature.isEmpty ? e : nil)
      precondition(d.text == text && d.encoding == e)
      try d.save(text + "!")
      let output = try Data(contentsOf: url)
      precondition(output == bytes + Data("!".data(using: e.codec)!))
      do {
        try d.save("a")
        fatalError("missed conflict")
      } catch EditorIssue.changed {}
      if e.signature.isEmpty {
        let c = try EditorFile(url, as: e)
        do {
          try c.save("🍕")
          fatalError("lossy save")
        } catch EditorIssue.lossy {}
        let check = try Data(contentsOf: url)
        precondition(check == output)
      }
    }
    try Data().write(to: url)
    let empty = try EditorFile(url)
    precondition(empty.text == "")
    try empty.save("hi")
    let range = try EditorFile.find("ABC", in: "🤣abc abc", after: 5, exact: false)
    precondition(range.location == 6)
    let line = try EditorFile.line(2, in: "🤣\r\nabc\n")
    precondition(line.location == 4)
    for e in [EditorEncoding.utf8, .big, .little] {
      let unit = e == .utf8 ? 1 : 2
      let start = String(repeating: "A", count: (EditorFile.chunk - e.signature.count) / unit - 1)
      let text = start + "🐈" + "hello"
      let bytes = try e.signature + e.encode(text)
      try bytes.write(to: url)
      let file = try FileHandle(forWritingTo: url)
      try file.truncate(atOffset: UInt64(EditorFile.maxText + 12))
      try file.close()
      let d = try EditorFile(url)
      precondition(d.paged && d.text == start + "🐈" && d.original == nil)
      let hex = try d.hex(4096)
      precondition(hex.hasPrefix("000000001000") && hex.split(separator: "\n").count == 256)
    }
    let link = dir.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
    do {
      _ = try EditorFile(link)
      fatalError("opened link")
    } catch {}
    print("Editor checks passed")
  }
}
