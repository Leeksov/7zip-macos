import Cocoa

// Real Panel + bundled engine. No Finder events, UI automation or changes outside a disposable fixture.
private struct ActionFailure: LocalizedError {
  let reason: String
  var errorDescription: String? { reason }
}

private func check(_ condition: Bool, _ why: String) throws {
  if !condition { throw ActionFailure(reason: why) }
}

private final class Actions {
  var count = 0, failures = 0
  var root = URL(fileURLWithPath: ".")
  let engine = Engine()
  let content = Data("abc".utf8)
  let other = Data((0..<8192).map { UInt8(truncatingIfNeeded: $0) })
  let filename = "文档 Тест + #&.txt"
  let digests = [
    "crc32": "352441C2",
    "crc64": "2CD8094A1A277627",
    "xxh64": "44BC2CF5AD770999",
    "md5": "900150983cd24fb0d6963f7d28e17f72",
    "sha1": "a9993e364706816aba3e25717850c26c9cd0d89d",
    "sha256": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
    "sha384":
      "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7",
    "sha512":
      "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
    "sha3-256": "3a985da74fe225b2045c172d6bd390bd855f086e3e9d525b46bfe24511431532",
    "blake2sp": "70f75b58f1fecab821db43c88ad84edde5a52600616cd22517b7bb14d440a7d5",
  ]

  func path(_ name: String) -> String { root.appendingPathComponent(name).path }
  func write(_ data: Data, _ name: String) throws {
    let target = url(path(name))
    try fm.createDirectory(
      at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: target)
  }
  func compare(_ name: String, _ expected: Data) throws {
    let data = try Data(contentsOf: url(path(name)))
    try check(data == expected, "Unexpected bytes in " + name)
  }
  func test(_ title: String, _ body: (Panel) throws -> Void) {
    count += 1
    do {
      root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .resolvingSymlinksInPath()
      try fm.createDirectory(at: root, withIntermediateDirectories: false)
      defer { try? fm.removeItem(at: root) }
      let p = Panel()
      p.hidden = false
      try write(content, filename)
      try body(p)
      print("PASS", title)
    } catch {
      failures += 1
      print("FAIL", title, error.localizedDescription)
    }
  }

  func wait(_ p: Panel, _ sheet: Modal? = nil) throws {
    let end = Date().addingTimeInterval(30)
    while (p.busy || p.loading) && Date() < end {
      RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    if p.busy || p.loading {
      p.engine.cancel()
      throw ActionFailure(reason: "Timeout")
    }
    try check(
      p.sheet == sheet,
      "Expected \(String(describing: sheet)), got \(String(describing: p.sheet)) \(p.report)")
  }

  func invoke(_ p: Panel, _ action: String, _ names: [String], _ sheet: Modal? = nil) throws {
    var link = URLComponents()
    link.scheme = "sevenzip-local"
    link.host = action
    let paths = names.map(path)
    link.queryItems = paths.map { URLQueryItem(name: "path", value: $0) }
    guard let input = link.url, let request = FinderRequest.decode(input),
      request.paths == paths, request.action == action
    else {
      throw ActionFailure(reason: "Address decoding failed for " + action)
    }
    p.handle(request)
    try wait(p, sheet)
  }

  func fixture(_ archive: String, _ member: String, _ data: Data) throws {
    try write(data, "source/" + member)
    let target = url(path(archive))
    try fm.createDirectory(
      at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    _ = try engine.run(["a", "-tzip", "-spd", "--", target.path, member], cwd: path("source"))
  }

  func unpack(_ name: String, key: String = "") throws {
    _ = try engine.run(["x", "-spd", "-aos", "-oout", "--", name], cwd: root.path, password: key)
  }

  func run() {
    test("Parent archive reload failure keeps the nested selection and navigation stack") { p in
      try fixture("child.zip", "inner.txt", content)
      try fixture("parent.zip", "child.zip", Data(contentsOf: url(path("child.zip"))))
      try invoke(p, "open", ["parent.zip"])
      guard let first = p.rows.first else { throw ActionFailure(reason: "Missing archive") }
      p.open(first)
      try wait(p)
      defer { for folder in p.tempPaths { try? fm.removeItem(atPath: folder) } }
      let childPath = p.archive
      try fm.moveItem(atPath: path("parent.zip"), toPath: path("away.zip"))
      p.up()
      try wait(p, .report)
      try check(
        p.archive == childPath && p.rows.first?.id == "inner.txt" && p.stack.count == 1,
        "Failed return changed the archive")
      p.sheet = nil
      try fm.moveItem(atPath: path("away.zip"), toPath: path("parent.zip"))
      p.up()
      try wait(p)
      try check(
        p.archive == path("parent.zip") && p.stack.isEmpty, "Retry did not return to parent")
    }
    test("Open URL cannot redirect an active edit") { p in
      try fixture("one.zip", "entry.txt", content)
      try fixture("two.zip", "entry.txt", other)
      try invoke(p, "open", ["one.zip"])
      p.sheet = .editor
      p.receivedURL(url(path("two.zip")))
      try wait(p, .editor)
      try check(p.archive == path("one.zip"), "Edited archive changed during incoming open")
    }
    test("Overwrite callbacks work through Panel.extract on the main thread") { p in
      try fixture("test.zip", "conflict.txt", content)
      try write(other, "out/conflict.txt")
      try invoke(p, "open", ["test.zip"])
      var prompts = 0
      p.overwriteResponse = { question in
        precondition(Thread.isMainThread && question.contains("conflict.txt"))
        prompts += 1
        return prompts == 1 ? "n" : "y"
      }
      p.extract(path("out"), ["x", "-ask"], "")
      try wait(p)
      try compare("out/conflict.txt", other)
      p.extract(path("out"), ["x", "-ask"], "")
      try wait(p)
      try compare("out/conflict.txt", content)
      try check(prompts == 2, "Unexpected number of overwrite prompts")
    }
    test("Flat view renaming keeps nested directories and duplicate names are detected") { p in
      try fixture("original.zip", "inside/sub/before.txt", content)
      p.flat = true
      try invoke(p, "open", ["original.zip"])
      let member = p.rows.first!.id
      let newName = Panel.renamedMember(member, to: "after.txt")
      try check(newName == "inside/sub/after.txt", "Lost nested directory")
      p.run(["rn", "-spd", "--", p.archive, member, newName]) { _, _ in p.refresh() }
      try wait(p)
      try check(p.items.map(\.id) == [newName], "Wrong archived path after rename")
      let duplicates = Entry.listing("Path = file\nSize = 1\n\nPath = file\nSize = 2\n")
      try check(duplicates.duplicates, "Missing ambiguous record warning")
    }
    test("Copy to an exact path, replace, auto-rename and move to a directory") { p in
      p.navigate(root.path, synchronous: true)
      try write(other, "old.txt")
      p.overwriteResponse = { _ in "y" }
      p.selection = [path(filename)]
      p.transferFiles(to: path("old.txt"), move: false)
      try wait(p)
      try compare("old.txt", content)
      p.overwriteResponse = { _ in "u" }
      p.selection = [path(filename)]
      p.transferFiles(to: path("old.txt"), move: false)
      try wait(p)
      try compare("old_1.txt", content)
      p.selection = [path(filename)]
      p.transferFiles(to: path("new") + "/", move: true)
      try wait(p)
      try compare("new/" + filename, content)
      try check(!fm.fileExists(atPath: path(filename)), "Move left a duplicate")
    }
    test("Refuse to replace a file with itself") { p in
      p.navigate(root.path, synchronous: true)
      p.overwriteResponse = { _ in "y" }
      p.selection = [path(filename)]
      p.transferFiles(to: path(filename), move: false)
      try wait(p, .report)
      try compare(filename, content)
    }
    test("Drag an archive file or folder to Finder after leaving the archive") { p in
      try fixture("test.zip", "inner/entry.txt", content)
      try invoke(p, "open", ["test.zip"])
      guard let root = p.rows.first, let first = p.items.first,
        let folder = ArchivePromise(panel: p, member: root),
        let file = ArchivePromise(panel: p, member: first)
      else {
        throw ActionFailure(reason: "No promise")
      }
      let provider = file.provider()
      try check(provider.delegate != nil && file.name == "entry.txt", "Invalid file promise")
      p.up()
      try wait(p)
      try file.deliver(to: url(path("exported.txt")))
      try compare("exported.txt", content)
      try folder.deliver(to: url(path("exported-folder")))
      try compare("exported-folder/entry.txt", content)
      do {
        try file.deliver(to: url(path("exported.txt")))
        throw ActionFailure(reason: "Existing file was replaced")
      } catch CocoaError.fileWriteFileExists {}
    }
    test("Extract Here leaves the open archive and its selection intact") { p in
      try fixture("first.zip", "one.txt", content)
      try fixture("second.zip", "two.txt", other)
      try invoke(p, "open", ["first.zip"])
      p.selection = ["one.txt"]
      try invoke(p, "here", ["second.zip"])
      try compare("two.txt", other)
      try check(
        p.archive == path("first.zip") && p.selection == ["one.txt"],
        "Service replaced the active archive")
    }
    test("Finder selection does not enumerate unrelated siblings") { p in
      try write(content, "unrelated.txt")
      try invoke(p, "add", [filename], .add)
      try check(p.rows.map(\.id) == [path(filename)], "Listed the parent folder")
    }
    test("Archive columns and flat view preserve method, timestamp and CRC") { p in
      try fixture("test.zip", "dir/sample", other)
      try invoke(p, "open", ["test.zip"])
      guard let item = p.items.first else { throw ActionFailure(reason: "Missing member") }
      try check(
        item.metadata["CRC"] == item.crc && item.metadata["Method"] != nil, "Lost codec fields")
      p.flat = true
      p.display("")
      try check(p.rows.first?.metadata == item.metadata, "Flat view discarded archive fields")
    }
    test("Default extraction uses separate archive folders; logs survive refresh") { p in
      try fixture("first.zip", "same.txt", content)
      try fixture("second.zip", "same.txt", other)
      try invoke(p, "extract", ["first.zip", "second.zip"], .extract)
      try check(p.destination.hasSuffix("/*"), "Expected per-archive output folders")
      p.extract(p.destination, ["x", "-aos"], "")
      try wait(p)
      try compare("first/same.txt", content)
      try compare("second/same.txt", other)
      try check(p.lastOperationLog.contains("Everything is Ok"), "No extraction log")
    }
    test("Panel preferences and history clear independently of saved passwords") { p in
      let domain = "SevenZipTest." + UUID().uuidString
      let store = UserDefaults(suiteName: domain)!
      defer { store.removePersistentDomain(forName: domain) }
      p.viewMode = 2
      p.password = "do-not-store"
      p.history = ["/", "/Applications"]
      p.remember("left", store: store)
      try check(
        store.integer(forKey: "left.mode") == 2
          && store.stringArray(forKey: "left.history") == p.history, "History mismatch")
      try check(
        !String(describing: store.persistentDomain(forName: domain)).contains(p.password),
        "Password stored")
      store.set(false, forKey: "restorePanels")
      p.remember("left", store: store)
      try check(
        store.object(forKey: "left.history") == nil && store.object(forKey: "left.folder") == nil,
        "History not cleared")
    }
    test("File manager launch arguments, explicit formats, paths and dialogs") { p in
      try fixture("test archive.zip", "nested/name", other)
      let cwd = URL(fileURLWithPath: root.path, isDirectory: true)
      let archive = path("test archive.zip")
      let command = ManagerLaunch.parse(["test archive.zip", "-tzip"], cwd: cwd)
      try check(command == .browse(archive, "zip"), "Invalid typed launch")
      command?.start(in: p)
      try wait(p)
      try check(p.archive == archive && p.archiveType == "zip", "Archive launch failed")
      try check(ManagerLaunch.parse(["-psn_0_1"], cwd: cwd) == nil, "Unexpected Finder switch")
      try check(
        ManagerLaunch.parse(["a", "-sdel", "source"], cwd: cwd) == nil, "Unexpected switch")
      try check(ManagerLaunch.parse(["b"], cwd: cwd) == .benchmark, "Benchmark command missing")
      ManagerLaunch.parse(["x", archive], cwd: cwd)?.start(in: p)
      try wait(p, .extract)
      try check(p.selected.count == 1, "Unexpected extraction selection")
    }
    test("Copy from archive to a subfolder in the opposite archive") { p in
      let peer = Panel()
      try fixture("from.zip", "inside/first.bin", other)
      try fixture("to.zip", "target/kept.txt", content)
      try invoke(p, "open", ["from.zip"])
      try invoke(peer, "open", ["to.zip"])
      p.display("inside/")
      p.selection = ["inside/first.bin"]
      peer.display("target/")
      defer { p.cleanupTemporaryFiles() }
      p.sendToArchive(peer, move: false)
      try wait(p)
      try wait(peer)
      try unpack("to.zip")
      try compare("out/target/first.bin", other)
      try compare("out/target/kept.txt", content)
      try check(p.items.first?.id == "inside/first.bin", "Source archive changed")
    }
    test("Drop on archive directory, then rename and remove through the panel") { p in
      try fixture("drop.zip", "folder/existing.txt", content)
      try write(other, "file.dat")
      try invoke(p, "open", ["drop.zip"])
      try check(p.dropFiles([url(path("file.dat"))], into: p.rows.first), "Drop rejected")
      try wait(p)
      try check(p.items.contains { $0.id == "folder/file.dat" }, "Wrong target")
      p.archiveRename("folder/file.dat", "folder/renamed.dat")
      try wait(p)
      try check(p.items.contains { $0.id == "folder/renamed.dat" }, "Rename failed")
      p.archiveDelete(["folder/renamed.dat"], password: "")
      try wait(p)
      try unpack("drop.zip")
      try compare("out/folder/existing.txt", content)
      try check(!p.items.contains { $0.id == "folder/renamed.dat" }, "Delete failed")
    }
    test("Drop on local directory copies without removing its source") { p in
      try write(content, "folder/existing.txt")
      p.navigate(root.path, synchronous: true)
      guard let folder = p.rows.first(where: { $0.name == "folder" }) else {
        throw ActionFailure(reason: "No folder")
      }
      try check(p.dropFiles([url(path(filename))], into: folder), "Drop declined")
      try wait(p)
      try compare("folder/" + filename, content)
      try compare(filename, content)
    }
    test("Unsaved work survives cleanup until a successful archive write-back") { p in
      try write(content, "recovery/edit.txt")
      p.tempPaths = [path("recovery")]
      p.trackEdits(at: path("recovery/edit.txt"))
      try write(other, "recovery/edit.txt")
      p.cleanupTemporaryFiles()
      try compare("recovery/edit.txt", other)
      try check(p.disposablePaths.isEmpty, "Unsaved file offered for cleanup")
      p.forgetEdits(at: path("recovery/edit.txt"))
      p.cleanupTemporaryFiles()
      try check(!fm.fileExists(atPath: path("recovery")), "Clean file left behind")
    }
    test("open archive") { p in
      try fixture("test.zip", "nested/" + filename, content)
      try invoke(p, "open", ["test.zip"])
      try check(
        p.archive == path("test.zip") && p.rows.first?.name == "nested", "Wrong archive or root")
      try check(p.items.contains { $0.id == "nested/" + filename }, "Missing member")
    }
    for format in ["7z", "zip"] {
      test("quick add " + format) { p in
        try invoke(p, format, [filename])
        try unpack((filename as NSString).deletingPathExtension + "." + format)
        try compare("out/" + filename, content)
      }
      test("quick add multiple " + format) { p in
        try write(other, "tree/data")
        try invoke(p, format, [filename, "tree"])
        try unpack(root.lastPathComponent + "." + format)
        try compare("out/" + filename, content)
        try compare("out/tree/data", other)
      }
    }
    test("add sheet and encrypted compression") { p in
      try invoke(p, "add", [filename], .add)
      try check(p.incoming == [path(filename)], "Lost incoming selection")
      p.compress(path("secret.zip"), ["-tzip", "-mx=7", "-mm=Deflate", "-mem=AES256"], "fixture")
      try wait(p)
      try unpack("secret.zip", key: "fixture")
      try compare("out/" + filename, content)
    }
    test("extract sheet with mixed parents and hidden input") { p in
      try fixture("one.zip", "a", content)
      try fixture("other/.two.zip", "b", other)
      try invoke(p, "extract", ["one.zip", "other/.two.zip"], .extract)
      try check(p.selected.count == 2, "Lost selection")
      p.extract(path("out"), ["x", "-aou"], "")
      try wait(p)
      try compare("out/a", content)
      try compare("out/b", other)
    }
    test("extract here with collision and mixed parents") { p in
      try fixture("one.zip", "sample.dat", other)
      try fixture("dir/two.zip", "sample.dat", other)
      try write(content, "sample.dat")
      try invoke(p, "here", ["one.zip", "dir/two.zip"])
      try compare("sample.dat", content)
      try compare("sample_1.dat", other)
      try compare("dir/sample.dat", other)
    }
    test("extract folders and eliminate duplicate root") { p in
      try fixture("one.zip", "one/a", other)
      try fixture("two.zip", "b", content)
      try invoke(p, "folder", ["one.zip", "two.zip"])
      try compare("one/a", other)
      try compare("two/b", content)
    }
    test("test multiple archives") { p in
      try fixture("one.zip", "a", content)
      try fixture("other/.two.zip", "b", other)
      try invoke(p, "test", ["one.zip", "other/.two.zip"], .report)
      try check(p.report.components(separatedBy: "Everything is Ok").count == 3, p.report)
    }
    for method in FinderRequest.algorithms.map({ $0.lowercased() }) + ["*"] {
      let action = method == "*" ? "hash" : "hash-" + method
      test(action) { p in
        try invoke(p, action, [filename], .report)
        let expected = method == "*" ? Array(digests.values) : [digests[method] ?? "missing method"]
        try check(expected.allSatisfy { p.report.contains($0) }, p.report)
      }
    }
    test("single SHA-256 manifest, verify and detect modification") { p in
      let manifest = filename + ".sha256"
      try invoke(p, "sha256-file", [filename])
      let text = try String(contentsOfFile: path(manifest), encoding: .utf8)
      try check(text.contains(digests["sha256"]!) && text.contains(filename), text)
      try invoke(p, "checksum-test", [manifest], .report)
      try check(p.report.contains("Everything is Ok"), p.report)
      p.sheet = nil
      try write(other, filename)
      try invoke(p, "checksum-test", [manifest], .report)
      try check(!p.report.contains("Everything is Ok") && p.report.contains("ERROR"), p.report)
    }
    test("multiple SHA-256 entries and overwrite refusal") { p in
      let manifest = root.lastPathComponent + ".sha256"
      try write(other, "more.bin")
      try invoke(p, "sha256-file", [filename, "more.bin"])
      let data = try Data(contentsOf: url(path(manifest)))
      try check(
        String(decoding: data, as: UTF8.self).split(separator: "\n").count == 2, "Need both entries"
      )
      try invoke(p, "sha256-file", [filename, "more.bin"], .report)
      try compare(manifest, data)
    }
    test("Finder Service URL pasteboard and hidden files") { p in
      try write(other, "other/.hidden.bin")
      let pasteboard = NSPasteboard.withUniqueName()
      defer { pasteboard.releaseGlobally() }
      let files = [url(path(filename)), url(path("other/.hidden.bin"))]
      try check(pasteboard.writeObjects(files.map { $0 as NSURL }), "No pasteboard data")
      let service = FinderServices()
      var error: NSString?
      service.sevenZip(pasteboard, userData: "add", error: &error)
      guard let request = service.request else { throw ActionFailure(reason: "No request") }
      p.handle(request)
      try wait(p, .add)
      try check(Set(p.incoming) == Set(files.map(\.path)), "Service did not pass all paths")
      p.compress(path("service.7z"), ["-t7z", "-mx=3"], "")
      try wait(p)
      try unpack("service.7z")
      try compare("out/" + filename, content)
      try compare("out/.hidden.bin", other)
    }
    test("Empty Finder Service selection") { _ in
      let pasteboard = NSPasteboard.withUniqueName()
      defer { pasteboard.releaseGlobally() }
      let service = FinderServices()
      var error: NSString?
      service.sevenZip(pasteboard, userData: "extract", error: &error)
      try check(error != nil && service.request == nil, "Empty selection should fail")
    }
    test("Damaged input reports error and leaves destination alone") { p in
      try write(other, "damaged.zip")
      try invoke(p, "folder", ["damaged.zip"], .report)
      try check(
        !p.report.isEmpty && !fm.fileExists(atPath: path("damaged")), "Damaged archive accepted")
      try compare("damaged.zip", other)
    }
    test("Literal wildcard and dash in filenames") { p in
      try write(other, "-star*.txt")
      try write(content, "-star2.txt")
      try invoke(p, "zip", ["-star*.txt"])
      try unpack("-star*.zip")
      try compare("out/-star*.txt", other)
      try check(!fm.fileExists(atPath: path("out/-star2.txt")), "Wildcard expanded unexpectedly")
    }
    print("TOTAL \(count - failures) passed, \(failures) failed")
  }
}

@main struct FinderTests {
  static func main() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    let tests = Actions()
    tests.run()
    if tests.failures > 0 { exit(1) }
  }
}
