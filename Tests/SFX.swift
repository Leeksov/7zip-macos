import Foundation

private struct Failure: Error, CustomStringConvertible {
  let description: String
  init(_ value: String) { description = value }
}

private func check(_ condition: Bool, _ why: String) throws {
  if !condition { throw Failure(why) }
}

@main
struct SFXTests {
  static func main() throws {
    let fm = FileManager.default
    let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
    let engine = Engine()
    guard let module = ArchiveInput.bundledModule(in: .main) else {
      throw Failure("Add dialog could not locate the bundled SFX module")
    }
    let stub = try Data(contentsOf: module)
    let stem = cwd.appendingPathComponent("Новая папка/日本.release").path
    for (input, enabled, expected) in [
      (stem + ".7z", true, stem + ".exe"),
      (stem + ".7Z", true, stem + ".exe"),
      (stem + ".exe", true, stem + ".exe"),
      (stem + ".EXE", false, stem + ".7z"),
      (stem, true, stem + ".exe"),
      (stem + ".7z", false, stem + ".7z"),
    ] {
      try check(
        ArchiveInput.sfxPath(input, enabled: enabled) == expected, "SFX name conversion failed")
    }
    // A package resource with the correct length and PE header but one changed byte
    // must not be used. Keep this isolated from the real module and from the app.
    let badBundle = cwd.appendingPathComponent("Invalid.bundle")
    let resources = badBundle.appendingPathComponent("Contents/Resources")
    try fm.createDirectory(at: resources, withIntermediateDirectories: true)
    var modified = stub
    modified[modified.count - 1] ^= 0x80
    try modified.write(to: resources.appendingPathComponent("7z.sfx"))
    guard let package = Bundle(url: badBundle),
      package.url(forResource: "7z", withExtension: "sfx") != nil
    else {
      throw Failure("Invalid module test fixture not available")
    }
    try check(ArchiveInput.bundledModule(in: package) == nil, "Modified module was accepted")
    print("PASS SFX automatic naming and module integrity")
    let magic = Data([0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c])
    let folder = "Source + 文档"
    let member = folder + "/Вложено/Пример 🐈.bin"
    let sibling = folder + "/empty.txt"
    let payload = Data((0..<65536).map { UInt8(truncatingIfNeeded: ($0 / 19) ^ ($0 * 13)) })
    try fm.createDirectory(
      at: cwd.appendingPathComponent(member).deletingLastPathComponent(),
      withIntermediateDirectories: true)
    try payload.write(to: cwd.appendingPathComponent(member))
    try Data().write(to: cwd.appendingPathComponent(sibling))

    func run(_ args: [String], _ password: String = "") throws -> String {
      try engine.run(args, cwd: cwd.path, password: password)
    }

    // Mirrors g_7zSfxMethods in CPP/7zip/UI/GUI/CompressDialog.cpp.
    for codec in ["Copy", "LZMA", "LZMA2", "PPMd"] {
      for mode in ["plain", "data", "headers"] {
        let encrypted = mode != "plain"
        let key = encrypted ? "test-key 東京 42" : ""
        let base = "Архив \(codec) \(mode)"
        let output = URL(
          fileURLWithPath: ArchiveInput.sfxPath(
            cwd.appendingPathComponent(base + ".7z").path, enabled: true))
        let destination = cwd.appendingPathComponent(base + " extracted")
        var flags = [
          "a", "-bt", "-bsp1", "-spd", "-up1q1r2x2y2z2w2",
          "-t7z", "-sfx" + module.path, "-mx=5", "-m0=" + codec,
        ]
        if encrypted { flags.append(mode == "headers" ? "-mhe=on" : "-mhe=off") }
        _ = try run(flags + ["--", output.path, "./" + folder], key)

        // macOS tests treat the Windows launcher as data. The separate Windows job runs it.
        let archive = try Data(contentsOf: output)
        try check(archive.starts(with: stub), "\(base): stub changed")
        try check(
          archive.dropFirst(stub.count).starts(with: magic), "\(base): missing 7z signature")
        let index = try run(["l", "-slt", "-spd", "--", output.path], key)
        try check(
          index.contains("Type = 7z\n") && index.contains("Offset = \(stub.count)\n"),
          "\(base): invalid archive offset")
        try check(index.contains("Path = " + member + "\n"), "\(base): nested path missing")
        let expected = codec.uppercased()
        let methods = index.split(separator: "\n").filter { $0.hasPrefix("Method = ") }
        try check(
          methods.contains { line in
            line.dropFirst("Method = ".count).split(separator: " ").contains { token in
              token.split(separator: ":").first?.uppercased() == expected
            }
          }, "\(base): expected \(codec), found \(methods)")
        try check(index.contains("Encrypted = +") == encrypted, "\(base): wrong encryption")
        if mode == "headers" {
          do {
            _ = try run(["l", "-slt", "--", output.path])
            throw Failure("\(base): listing without password succeeded")
          } catch EngineError.passwordRequired {}
        } else {
          let visible = try run(["l", "-slt", "--", output.path])
          try check(visible.contains("Path = " + member + "\n"), "\(base): name was hidden")
        }
        let extract = ["x", "-aou", "-spd", "-o" + destination.path, "--", output.path]
        if encrypted {
          do {
            _ = try run(extract, "bad fixture password")
            throw Failure("\(base): wrong password accepted")
          } catch EngineError.wrongPassword {}
          try check(
            !fm.fileExists(atPath: destination.path), "\(base): incorrect password wrote files")
        }
        _ = try run(["t", "-spd", "--", output.path], key)
        _ = try run(extract, key)
        let bytes = try Data(contentsOf: destination.appendingPathComponent(member))
        let empty = try Data(contentsOf: destination.appendingPathComponent(sibling))
        try check(bytes == payload && empty.isEmpty, "\(base): bad extracted bytes")
        if let folder = ProcessInfo.processInfo.environment["SEVENZIP_SFX_FIXTURES"] {
          let path = URL(fileURLWithPath: folder).appendingPathComponent(codec + "-" + mode + ".exe")
          try archive.write(to: path, options: .withoutOverwriting)
        }
        if mode == "plain" {
          var corrupt = archive
          corrupt[stub.count + 32] ^= 0x80  // first packed byte, after the 7z signature header
          let broken = cwd.appendingPathComponent("damaged " + base + ".exe")
          try corrupt.write(to: broken)
          do {
            _ = try run(["t", "--", broken.path])
            throw Failure("\(base): corrupt data passed integrity test")
          } catch EngineError.failed {}
        }
        print("PASS SFX", codec, mode)
      }
    }
    print("PASS 12 SFX round trips, four corruption checks and eight wrong-password retries")
  }
}
