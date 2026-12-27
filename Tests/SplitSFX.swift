import Foundation

@main struct SplitSFXChecks {
  static func main() throws {
    let fm = FileManager.default
    let cwd = fm.currentDirectoryPath
    let folder = URL(fileURLWithPath: cwd)
    let module = folder.appendingPathComponent("7z.sfx")
    let engine = Engine()
    let payload = Data((0..<115000).map { UInt8(truncatingIfNeeded: $0) })
    let name = "foo + Ж.txt"
    let source = folder.appendingPathComponent(name)
    try payload.write(to: source)
    func create(
      _ stem: String, key: String = "", options: [String] = [],
      progress: @escaping (String) -> Void = { _ in }
    ) throws -> [URL] {
      let target = folder.appendingPathComponent(stem + ".exe")
      let flags = ["-t7z", "-sfx" + module.path, "-v20k", "-v30k", "-mx0"]
      return try SplitSFX.create(
        target: target.path, switches: flags + options, sources: ["./" + name], cwd: cwd,
        password: key, engine: engine, generation: engine.generation, progress: progress)
    }
    for (stem, password) in [("архив + 42.test", ""), ("私密", "key42")] {
      let files = try create(stem, key: password, options: password.isEmpty ? [] : ["-mhe=on"])
      precondition(files.count >= 5)
      precondition(files[0].lastPathComponent == stem + ".exe")
      precondition(fm.contentsEqual(atPath: files[0].path, andPath: module.path))
      for (i, u) in files.dropFirst().enumerated() {
        precondition(u.lastPathComponent == stem + ".7z." + String(format: "%03d", i + 1))
      }
      let first = try Data(contentsOf: files[1])
      let second = try Data(contentsOf: files[2])
      precondition(first.count == 20480 && second.count == 30720)
      let out = folder.appendingPathComponent("export " + stem)
      _ = try engine.run(["x", "-o" + out.path, "--", files[1].path], cwd: cwd, password: password)
      precondition(
        fm.contentsEqual(atPath: out.appendingPathComponent(name).path, andPath: source.path))
      if !password.isEmpty {
        do {
          _ = try engine.run(["t", "--", files[1].path], cwd: cwd, password: "wrong")
          fatalError("Bad password accepted")
        } catch EngineError.wrongPassword {}
      }
      if let folder = ProcessInfo.processInfo.environment["SEVENZIP_SFX_FIXTURES"] {
        let base = "parts-" + (password.isEmpty ? "plain" : "headers")
        for source in files {
          let leaf = base + String(source.lastPathComponent.dropFirst(stem.count))
          try fm.copyItem(at: source, to: URL(fileURLWithPath: folder).appendingPathComponent(leaf))
        }
      }
      try fm.removeItem(at: files[2])
      do {
        _ = try engine.run(["t", "--", files[1].path], cwd: cwd, password: password)
        fatalError("Missing volume accepted")
      } catch {}
    }
    let old = Data("original".utf8)
    for ext in ["exe", "7z", "7z.009", "7z.001"] {
      let file = folder.appendingPathComponent("collision." + ext)
      try old.write(to: file)
      do {
        _ = try create("collision")
        fatalError("Collision accepted")
      } catch CocoaError.fileWriteFileExists {}
      let data = try Data(contentsOf: file)
      precondition(data == old)
      try fm.removeItem(at: file)
    }
    do {
      _ = try create("forbidden", options: ["-sdel"])
      fatalError("Deletion allowed")
    } catch CocoaError.fileWriteInvalidFileName {}
    precondition(fm.fileExists(atPath: source.path))
    do {
      _ = try create("cancel") { _ in engine.cancel() }
      fatalError("Cancel ignored")
    } catch EngineError.cancelled {}
    let files = try fm.contentsOfDirectory(atPath: cwd)
    precondition(
      !files.contains {
        $0.hasPrefix(".7zip-sfx-") || $0.hasPrefix("cancel.") || $0.hasPrefix("collision.")
      })
    print(
      "PASS split Windows SFX naming, original stub, unequal parts, encrypted round-trip, missing volumes, no overwrite and cancellation"
    )
  }
}
