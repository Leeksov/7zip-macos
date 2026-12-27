import Foundation

@main struct TreeTransferTests {
  static func main() throws {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    func path(_ name: String) -> String { root.appendingPathComponent(name).path }
    func write(_ name: String, _ text: String) throws {
      let dest = root.appendingPathComponent(name)
      try fm.createDirectory(
        at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(text.utf8).write(to: dest)
    }
    func verify(_ name: String, _ expected: String?) {
      if let expected {
        precondition(fm.contents(atPath: path(name)) == Data(expected.utf8), name)
      } else {
        precondition(!fm.fileExists(atPath: path(name)), name)
      }
    }
    var prompts = [String]()
    func transfer(
      _ src: String, _ dst: String, _ move: Bool = false, _ answer: String = "y",
      check: () throws -> Void = {}, onConflict: () -> Void = {}
    ) throws {
      prompts.removeAll()
      try TreeTransfer.run(
        sources: [path(src)], destination: path(dst) + (dst.hasSuffix("/") ? "/" : ""), move: move,
        check: check,
        conflict: { detail in
          prompts.append(detail)
          onConflict()
          return answer
        }, progress: { _ in })
    }
    func refuse(_ action: () throws -> Void) throws {
      do {
        try action()
        fatalError("Transfer must reject unsafe targets")
      } catch CocoaError.fileWriteFileExists {}
    }
    for answer in ["y", "a", "n", "s", "u"] {
      let src = "base-\(answer)/source/tree"
      let dst = "base-\(answer)/dest/tree"
      try write(src + "/first", "new a")
      try write(src + "/folder/№.txt", "new b")
      try write(src + "/folder/.hidden", "new c")
      try write(dst + "/first", "old a")
      try write(dst + "/folder/№.txt", "old b")
      try write(dst + "/keep", "untouched")
      try transfer(src, "base-\(answer)/dest", false, answer)
      precondition(prompts.count == (["y", "n"].contains(answer) ? 2 : 1))
      let overwrite = ["y", "a"].contains(answer)
      verify(dst + "/first", overwrite ? "new a" : "old a")
      verify(dst + "/folder/№.txt", overwrite ? "new b" : "old b")
      verify(dst + "/folder/.hidden", "new c")
      verify(dst + "/keep", "untouched")
      verify(src + "/first", "new a")
      if answer == "u" {
        verify(dst + "/first_1", "new a")
        verify(dst + "/folder/№_1.txt", "new b")
      }
    }
    try write("src/tree/skip.bin", "src")
    try write("src/tree/sub/move.bin", "moved")
    try write("dest/tree/skip.bin", "dst")
    try write("dest/tree/sub/existing", "keep")
    try transfer("src/tree", "dest", true, "s")
    verify("src/tree/skip.bin", "src")
    verify("dest/tree/skip.bin", "dst")
    verify("dest/tree/sub/move.bin", "moved")
    verify("dest/tree/sub/existing", "keep")
    verify("src/tree/sub", nil)
    try transfer("src/tree", "dest", true, "u")
    verify("dest/tree/skip_1.bin", "src")
    verify("src/tree", nil)

    try write("batch/tree/1", "a")
    try write("batch/tree/deep/2", "b")
    try TreeTransfer.run(
      sources: [path("batch/tree/deep/2"), path("batch/tree")], destination: path("multiple"),
      move: false, check: {}, conflict: { _ in fatalError() }, progress: { _ in })
    verify("multiple/tree/deep/2", "b")
    verify("multiple/2", nil)
    try refuse { try transfer("batch/tree", "batch/tree/inside/new/") }
    verify("batch/tree/inside", nil)
    try refuse { try transfer("batch/tree", "batch") }
    try transfer("batch/tree", "batch", false, "u")
    verify("batch/tree_1/deep/2", "b")
    try write("merge/source/project/one", "to move")
    try write("merge/target/project/one", "retain")
    try transfer(
      "merge/source/project", "merge/target", true, "u",
      onConflict: {
        try! write("merge/source/project/added-during-merge", "new")
      })
    verify("merge/source/project/added-during-merge", "new")
    verify("merge/target/project/one", "retain")
    verify("merge/target/project/one_1", "to move")
    try fm.createSymbolicLink(atPath: path("link"), withDestinationPath: path("batch/tree"))
    try refuse { try transfer("batch/tree", "link/new/") }
    try fm.createSymbolicLink(
      atPath: path("multiple/tree/1-link"), withDestinationPath: path("batch/tree/1"))
    try refuse { try transfer("batch/tree/1", "multiple/tree/1-link") }
    try fm.linkItem(atPath: path("batch/tree/1"), toPath: path("hard"))
    try refuse { try transfer("batch/tree/1", "hard") }
    try write("conflict", "old")
    do {
      try transfer("batch/tree/1", "conflict", false, "q")
      fatalError("Cancel was ignored")
    } catch CocoaError.userCancelled {}
    verify("conflict", "old")
    var changed = false
    try refuse {
      try transfer(
        "batch/tree/1", "conflict", false, "y",
        onConflict: {
          try! write("conflict", "external change")
          changed = true
        })
    }
    precondition(changed)
    verify("conflict", "external change")
    verify("batch/tree/1", "a")
    var count = 0
    do {
      try transfer(
        "batch/tree/1", "conflict", false, "y",
        check: {
          count += 1
          if count == 6 { throw CocoaError(.userCancelled) }
        })
      fatalError("Staging cancellation was ignored")
    } catch CocoaError.userCancelled {}
    verify("conflict", "external change")
    let listing = try fm.contentsOfDirectory(atPath: root.path)
    precondition(!listing.contains { $0.hasPrefix(".7zip-copy-") })
    print(
      "PASS directory merges, nested moves, conflict policies, flat inputs, aliases, stale files and cancellation"
    )
  }
}
