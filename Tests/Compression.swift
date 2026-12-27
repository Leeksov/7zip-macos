import Foundation

private struct Failure: LocalizedError {
  let message: String
  var errorDescription: String? { message }
}

func require(_ value: Bool, _ why: String) throws {
  if !value { throw Failure(message: why) }
}

final class Suite {
  let fm = FileManager.default
  let engine = Engine()
  let password = "Тест 存档 123"
  var passed = 0, failed = 0
  var dir = URL(fileURLWithPath: ".")
  let bytes = Data((0..<65536).map { UInt8(truncatingIfNeeded: ($0 * 13) ^ ($0 / 31)) })
  let original = Data("longer original payload".utf8)
  let sibling = Data("do not modify this".utf8)
  let member = "Папка 1/内側/тест 42.bin"
  let keep = "Папка 1/other/тест 42.bin"

  func test(_ title: String, _ body: () throws -> Void) {
    do {
      dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try fm.createDirectory(at: dir, withIntermediateDirectories: false)
      defer { try? fm.removeItem(at: dir) }
      try body()
      passed += 1
      print("PASS", title)
    } catch {
      failed += 1
      print("FAIL", title, error.localizedDescription)
    }
  }

  func path(_ file: String) -> URL { dir.appendingPathComponent(file) }
  func write(_ data: Data, _ name: String) throws {
    let file = path(name)
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: file)
    try fm.setAttributes(
      [.modificationDate: Date(timeIntervalSince1970: 1_750_000_000)], ofItemAtPath: file.path)
  }
  func verify(_ name: String, _ data: Data) throws {
    let got = try Data(contentsOf: path(name))
    try require(got == data, "Content mismatch in " + name)
  }
  @discardableResult
  func run(_ args: [String], _ secret: String = "") throws -> String {
    try engine.run(args, cwd: dir.path, password: secret)
  }

  func roundtrip(_ format: String, _ options: [String]) {
    test(([format] + options).joined(separator: " ")) {
      let input = "пример 🦊.bin"
      let ext = ["gzip": "gz", "bzip2": "bz2"][format] ?? format
      let archive = input + "." + ext
      try write(bytes, input)
      try run(["a", "-bsp1", "-spd", "-t" + format] + options + ["--", archive, "./" + input])
      try run(["t", "--", archive])
      try run(["x", "-oout", "--", archive])
      try verify("out/" + input, bytes)
    }
  }

  func edit(_ format: String, _ encryption: [String] = []) {
    let secret = encryption.isEmpty ? "" : (format == "zip" ? "test Password 123" : password)
    let archive = "Files." + format
    test("Replace, rename, delete, sibling preservation " + format + " " + encryption.joined()) {
      try write(original, member)
      try write(sibling, keep)
      try run(["a", "-spd"] + encryption + ["--", archive, "Папка 1"], secret)
      if !secret.isEmpty {
        do {
          try run(["t", "--", archive], "wrong")
          throw Failure(message: "Wrong password was accepted")
        } catch EngineError.wrongPassword {}
        if format == "7z" {
          do {
            try run(["l", "-ba", "-slt", "--", archive])
            throw Failure(message: "Expected encrypted headers")
          } catch EngineError.passwordRequired {}
        }
      }
      // Same timestamp, first identical size then a shorter payload. Check untouched records too.
      for (i, update) in [Data(repeating: 65, count: original.count), Data([42])].enumerated() {
        try write(update, member)
        try run(["u", "-up1q1r2x2y2z2w2", "-spd", "--", path(archive).path, member], secret)
        try run(["t", "--", archive], secret)
        let listing = try run(["l", "-ba", "-slt", "--", archive], secret)
        try require(
          listing.components(separatedBy: "Path = " + member + "\n").count == 2,
          "Duplicate or missing entry")
        if !secret.isEmpty {
          try require(
            listing.components(separatedBy: "Encrypted = +").count == 3, "Lost encryption")
          if encryption.contains("-mem=AES256") {
            try require(listing.components(separatedBy: "AES-256").count == 3, "Lost AES")
          }
        }
        let folder = "out" + String(i)
        try run(["x", "-o" + folder, "--", archive], secret)
        try verify(folder + "/" + member, update)
        try verify(folder + "/" + keep, sibling)
      }
      let renamed = "Папка 1/内側/new.bin"
      try run(["rn", "-spd", "--", archive, member, renamed], secret)
      try run(["x", "-oafter", "--", archive], secret)
      try verify("after/" + renamed, Data([42]))
      try verify("after/" + keep, sibling)
      try require(
        !fm.fileExists(atPath: path("after/" + member).path), "Rename retained old member")
      try run(["d", "-spd", "--", archive, renamed], secret)
      try run(["x", "-ofinal", "--", archive], secret)
      try require(!fm.fileExists(atPath: path("final/" + renamed).path), "Delete retained member")
      try verify("final/" + keep, sibling)
    }
  }

  func all() {
    for level in [0, 1, 3, 5, 7, 9] {
      let base = ["-mx=\(level)"]
      for format in ["gzip", "bzip2", "xz"] { roundtrip(format, base) }
      if level == 0 {
        roundtrip("7z", base)
        roundtrip("zip", base)
      } else {
        for method in ["LZMA", "LZMA2", "PPMd", "BZip2"] {
          roundtrip("7z", base + ["-m0=" + method, "-mmt=2"])
        }
        for method in ["Deflate", "Deflate64", "BZip2", "LZMA", "PPMd"] {
          roundtrip("zip", base + ["-mm=" + method, "-mmt=2"])
        }
      }
    }
    for f in ["tar", "wim"] { roundtrip(f, []) }
    for solid in ["off", "1m", "on"] {
      roundtrip("7z", ["-m0=LZMA2", "-md=4m", "-mfb=64", "-ms=" + solid, "-mmt=1"])
    }
    for f in ["zip", "7z", "tar", "wim"] { edit(f) }
    edit("zip", ["-mem=AES256"])
    edit("zip", ["-mem=ZipCrypto"])
    edit("7z", ["-mhe=on"])
    for f in ["7z", "zip"] {
      test("Volumes " + f) {
        try write(bytes, "sample")
        let file = "data." + f
        try run(["a", "-mx=0", "-v8k", "--", file, "sample"])
        try require(fm.fileExists(atPath: path(file + ".002").path), "No second volume")
        try run(["t", "--", file + ".001"])
        try run(["x", "-odst", "--", file + ".001"])
        try verify("dst/sample", bytes)
      }
    }
    test("Hashes") {
      try write(Data("abc".utf8), "sample")
      let hashes = try run(["h", "-scrc*", "--", "sample"]).lowercased()
      for h in [
        "352441c2", "900150983cd24fb0d6963f7d28e17f72",
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
      ] {
        try require(hashes.contains(h), "Missing digest " + h)
      }
    }
    test("Selective extraction and overwrite modes") {
      try write(bytes, member)
      try write(sibling, keep)
      try run(["a", "--", "a.zip", "Папка 1"])
      let name = path(member).lastPathComponent
      for mode in ["aos", "aoa", "aou", "aot"] {
        try write(original, mode + "/" + name)
        try run(["e", "-spd", "-" + mode, "-o" + mode, "--", "a.zip", member])
        let overwritten = ["aoa", "aot"].contains(mode)
        try verify(mode + "/" + name, overwritten ? bytes : original)
        let files = try fm.contentsOfDirectory(atPath: path(mode).path)
        let renamed = ["aou", "aot"].contains(mode)
        try require(files.count == (renamed ? 2 : 1), "Unexpected extracted files")
        if renamed, let copy = files.first(where: { $0 != name }) {
          try verify(mode + "/" + copy, overwritten ? original : bytes)
        }
      }
    }
    test("Reject damaged archive") {
      try write(bytes, "sample")
      try run(["a", "-mx=0", "--", "broken.zip", "sample"])
      var data = try Data(contentsOf: path("broken.zip"))
      data[2048] ^= 0x80
      try write(data, "broken.zip")
      do {
        try run(["t", "--", "broken.zip"])
        throw Failure(message: "Corruption undetected")
      } catch EngineError.failed {}
    }
  }
}

@main struct Compression {
  static func main() {
    let suite = Suite()
    if CommandLine.arguments.contains("--passwords") {
      suite.passwords()
    } else if CommandLine.arguments.contains("--updates") {
      suite.updates()
      suite.engineChecks()
    } else {
      suite.all()
      suite.passwords()
      suite.updates()
      suite.engineChecks()
    }
    print("TOTAL \(suite.passed) passed, \(suite.failed) failed")
    if suite.failed > 0 { exit(1) }
  }
}
