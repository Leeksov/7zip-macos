import Foundation

@main struct MutationTests {
  static func main() throws {
    let base = URL(fileURLWithPath: fm.currentDirectoryPath)
    let fixtures: [(String, [String])] = [
      ("zip", []), ("7z", []), ("tar", []), ("wim", []), ("zip", ["-mem=AES256"]),
      ("zip", ["-mem=ZipCrypto"]), ("7z", ["-mhe=on"]), ("7z", ["-mhe=off"]),
    ]
    for (format, options) in fixtures {
      let engine = Engine()
      let dir = base.appendingPathComponent(UUID().uuidString)
      try fm.createDirectory(at: dir, withIntermediateDirectories: false)
      let file = dir.appendingPathComponent("menu." + format)
      let pw = options.isEmpty ? "" : "test password"
      let headers = options.contains("-mhe=on")
      let first = "nested/literal*.txt"
      let second = "nested/literal2.txt"
      let contents = Data("hello".utf8)
      let keeper = Data("keep this".utf8)
      try fm.createDirectory(
        at: dir.appendingPathComponent("nested"), withIntermediateDirectories: false)
      for (item, data) in [(first, contents), (second, keeper), ("keeper", keeper)] {
        try data.write(to: dir.appendingPathComponent(item))
      }
      _ = try engine.run(
        ["a", "-spd"] + options + ["--", file.path, "nested", "keeper"], cwd: dir.path, password: pw
      )
      func mutate(_ action: ArchiveEditAction, _ key: String, abort: Bool = false) throws {
        let job = ArchiveUpdate(
          path: file.path, sources: [], password: key, encryptedHeaders: headers, engine: engine,
          format: format, action: action)
        try job.commit { _ in if abort { engine.cancel() } }
      }
      func reject(_ action: ArchiveEditAction, _ key: String, abort: Bool = false) throws {
        let before = try Data(contentsOf: file)
        do {
          try mutate(action, key, abort: abort)
          fatalError("Expected rollback")
        } catch {
          let current = try Data(contentsOf: file)
          precondition(before == current)
          let files = try fm.contentsOfDirectory(atPath: dir.path)
          precondition(!files.contains { $0.hasPrefix(".7zip-") })
        }
      }
      try reject(.delete(["absent"]), pw)
      try reject(.rename(first, second), pw)
      try reject(.rename(first, "../outside"), pw)
      try reject(.rename("nested", "nested/new"), pw)
      try reject(.delete([first]), pw, abort: true)
      if !pw.isEmpty {
        try reject(.delete([first]), "wrong")
        try reject(.rename(first, "new"), "")
      }
      try mutate(.rename("nested", "folder"), pw)
      try mutate(.delete(["folder/literal*.txt"]), pw)
      _ = try engine.run(["x", "-odst", "--", file.path], cwd: dir.path, password: pw)
      let matching = try Data(contentsOf: dir.appendingPathComponent("dst/folder/literal2.txt"))
      precondition(matching == keeper)
      precondition(
        !fm.fileExists(atPath: dir.appendingPathComponent("dst/folder/literal*.txt").path))
      let saved = try Data(contentsOf: dir.appendingPathComponent("dst/keeper"))
      precondition(saved == keeper)
      if !pw.isEmpty {
        let list = try engine.run(
          ["l", "-slt", "-ba", "--", file.path], cwd: dir.path, password: pw)
        precondition(Entry.parse(list).filter { $0.metadata["Encrypted"] == "+" }.count == 2)
      }
      if headers {
        do {
          _ = try engine.run(["l", "-ba", "--", file.path], cwd: dir.path)
          fatalError("Encrypted names were exposed")
        } catch EngineError.passwordRequired {}
      }
      try mutate(.delete(["folder"]), pw)
      let final = try engine.run(
        ["l", "-slt", "-ba", "--", file.path], cwd: dir.path, password: pw)
      precondition(Entry.parse(final).map(\.id) == ["keeper"])
      print("PASS transactional rename and delete", format, options)
    }
  }
}
