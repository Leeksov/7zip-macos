import Foundation

extension Suite {
  // All secrets in this file are throwaway fixture values.
  private func makeSystemZip(_ archive: String, _ key: String) throws {
    let zip = Process()
    zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    zip.arguments = ["-q", "-r", "-P", key, archive, "source"]
    zip.currentDirectoryURL = dir
    try zip.run()
    zip.waitUntilExit()
    try require(zip.terminationStatus == 0, "Could not create Info-ZIP test fixture")
  }

  private func encryptedExtraction(
    _ label: String, _ options: [String],
    format: String = "zip", systemZip: Bool = false
  ) {
    test("Password extraction " + label) {
      let key = format == "7z" ? "Пароль 漢字 🐈 123" : "Test password 123!"
      let file = "encrypted." + format
      let folder = "source/inner"
      let leaf = systemZip ? "nested file.bin" : "данные 🦊.bin"
      let target = folder + "/" + leaf
      let other = "source/sibling.bin"
      try write(bytes, target)
      try write(sibling, other)
      try write(original, folder + "/two.txt")
      if systemZip {
        try makeSystemZip(file, key)
      } else {
        try run(["a", "-spd"] + options + ["--", file, "source"], key)
      }
      let listing = try run(["l", "-slt", "-ba", "-sccUTF-8", "-spd", "--", file], key)
      try require(
        listing.components(separatedBy: "Encrypted = +").count == 4,
        "Three encrypted files expected")
      if label.hasPrefix("AES-") {
        try require(listing.contains(label), "Unexpected ZIP encryption method")
      }
      let originalArchive = try Data(contentsOf: path(file))
      for (mode, destination, selected) in [
        ("x", "whole", []), ("x", "tree", [folder]), ("e", "flat", [target]),
      ] {
        let args =
          [
            mode, "-aou", "-spd", "-bsp1", "-o" + path(destination).path,
            "--", path(file).path,
          ] + selected
        try write(sibling, destination + "/existing")
        for supplied in ["", "incorrect-test-password"] {
          var rejected = false
          do {
            try run(args, supplied)
          } catch EngineError.passwordRequired where supplied.isEmpty {
            rejected = true
          } catch EngineError.wrongPassword where !supplied.isEmpty {
            rejected = true
          }
          try require(rejected, "Missing or incorrect password was not rejected")
          try verify(destination + "/existing", sibling)
          let files = try fm.subpathsOfDirectory(atPath: path(destination).path)
          try require(files == ["existing"], "Failed attempt created output: " + files.joined())
        }
        try run(args, key)
        let output = destination + "/"
        try verify(output + "existing", sibling)
        try verify(output + (mode == "e" ? leaf : target), bytes)
        if mode == "x" { try verify(output + folder + "/two.txt", original) }
        if selected.isEmpty { try verify(output + other, sibling) }
        let actual = try fm.subpathsOfDirectory(atPath: path(destination).path)
          .filter {
            (try? path(output + $0).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile)
              == true
          }
        let count = selected.isEmpty ? 4 : (mode == "x" ? 3 : 2)
        try require(
          actual.count == count, "Unexpected file or auto-renamed duplicate: " + actual.joined())
      }
      try verify(file, originalArchive)
    }
  }

  func passwords() {
    for bits in [128, 192, 256] {
      encryptedExtraction("AES-\(bits)", ["-mem=AES\(bits)"])
    }
    encryptedExtraction("ZipCrypto", ["-mem=ZipCrypto"])
    encryptedExtraction("Info-ZIP (/usr/bin/zip)", [], systemZip: true)
    encryptedExtraction("7z encrypted headers", ["-mhe=on"], format: "7z")
    encryptedExtraction("7z visible headers", ["-mhe=off"], format: "7z")
  }
}
