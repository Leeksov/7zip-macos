import Foundation

extension Suite {
  func appEdit(_ format: String, encrypted: Bool) {
    let options: [String] = encrypted ? (format == "7z" ? ["-mhe=on"] : ["-mem=AES256"]) : []
    let key = encrypted ? "ascii password" : ""
    test("App staging + commit " + format + " " + options.joined()) {
      let name = "App." + format
      try write(original, member)
      try write(sibling, keep)
      let payload = Data(repeating: 22, count: original.count)
      try write(payload, "source.bin")
      try run(["a", "-spd"] + options + ["--", name, "Папка 1"], key)
      let previous = try Data(contentsOf: path(name))
      func commit(_ memberID: String, _ suppliedKey: String) throws {
        let job = ArchiveUpdate(
          path: path(name).path, sources: [(path("source.bin").path, memberID)],
          password: suppliedKey, encryptedHeaders: encrypted && format == "7z",
          engine: engine)
        try job.commit { _ in }
      }
      var invalid = false
      do { try commit("../invalid", key) } catch { invalid = true }
      try require(invalid, "Invalid destination was accepted")
      try verify(name, previous)
      if encrypted {
        var denied = false
        do { try commit(member, "wrong") } catch { denied = true }
        try require(denied, "Wrong password was accepted during replacement")
        try verify(name, previous)
      }
      try commit(member, key)
      let log = try run(["l", "-ba", "-slt", "--", name], key)
      let entries = Entry.parse(log)
      try require(
        entries.contains { $0.id == member && $0.size == Int64(payload.count) }, "Wrong listing")
      if encrypted {
        try require(log.components(separatedBy: "Encrypted = +").count == 3, "Lost encryption")
      }
      try run(["x", "-odst", "--", name], key)
      try verify("dst/" + member, payload)
      try require(entries.filter { !$0.folder }.count == 2, "Unexpected extra file")
      try write(Data([66]), "source.bin")
      try commit(member, key)
      try run(["x", "-odst2", "--", name], key)
      try verify("dst2/" + member, Data([66]))
      try verify("dst2/" + keep, sibling)
      try verify("dst/" + keep, sibling)
    }
  }

  func updates() {
    for f in ["7z", "zip", "wim", "tar"] { appEdit(f, encrypted: false) }
    for f in ["7z", "zip"] { appEdit(f, encrypted: true) }
  }
}
