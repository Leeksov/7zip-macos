import Foundation

@main
struct VolumeTests {
  static func main() throws {
    let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let fm = FileManager.default
    let source = root.appendingPathComponent("Sample Ω.dat")
    let data = Data((0..<5407).map { UInt8(truncatingIfNeeded: $0) })
    try data.write(to: source)
    let target = root.appendingPathComponent("Joined")
    try VolumeJob.transfer(source, root.path, "1 K 2KB", 0) { _ in }
    let first = source.appendingPathExtension("001")
    let parts = try VolumeJob.inspect(first)
    precondition(parts.sizes == [1024, 2048, 2048, 287])
    try VolumeJob.transfer(first, target.path, nil, 0, preview: parts) { _ in }
    let restored = try Data(contentsOf: target.appendingPathComponent(source.lastPathComponent))
    precondition(restored == data)
    try expectFailure { try VolumeJob.transfer(first, target.path, nil, 0) { _ in } }
    try fm.removeItem(at: parts.urls[3])
    try expectFailure {
      try VolumeJob.transfer(
        first, root.appendingPathComponent("Changed").path, nil, 0, preview: parts
      ) { _ in }
    }

    func check(_ stem: String, _ suffixes: [String], _ output: String) throws {
      let dir = root.appendingPathComponent(UUID().uuidString)
      try fm.createDirectory(at: dir, withIntermediateDirectories: false)
      let urls = suffixes.map { dir.appendingPathComponent(stem + $0) }
      var expected = Data()
      for (i, url) in urls.enumerated() {
        let bytes = Data([UInt8(truncatingIfNeeded: i), UInt8(i >> 8), 0, 255])
        expected.append(bytes)
        try bytes.write(to: url)
      }
      let plan = try VolumeJob.inspect(urls[0])
      precondition(plan.name == output && plan.urls.count == urls.count)
      try VolumeJob.transfer(urls[0], dir.path, nil, 0, preview: plan) { _ in }
      let joined = dir.appendingPathComponent(output)
      let result = try Data(contentsOf: joined)
      precondition(result == expected)
      try fm.removeItem(at: joined)
      try fm.removeItem(at: urls[1])
      try expectFailure { try VolumeJob.transfer(urls[0], dir.path, nil, 0) { _ in } }
      precondition(!fm.fileExists(atPath: joined.path))
    }
    try check("a.", ["001", "002", "003"], "a")
    try check("b.", ["00", "01", "02"], "b")
    try check("c.", ["aa", "ab", "ac"], "c")
    try check("d.", ["aaa", "aab", "aac"], "d")
    try check("e.", ["AA", "AB", "AC"], "e")
    try check("x", ["aa", "ab", "ac"], "x")
    try check("", ["aa", "ab", "ac"], "file")
    let letters = Array("abcdefghijklmnopqrstuvwxyz")
    let sequence = letters.dropLast().flatMap { x in letters.map { y in String([x, y]) } }
    try check("f.", sequence + ["za", "zb"], "f")
    try check("g.", sequence + ["zaaa", "zaab"], "g")
    try check("h.", (1...101).map { String(format: "%02d", $0) }, "h")
    print("PASS: split, combine, rollover, gaps, stale preview and overwrite protection")
  }

  static func expectFailure(_ action: () throws -> Void) throws {
    do {
      try action()
      fatalError("Expected the operation to fail")
    } catch VolumeJob.message {}
  }
}
