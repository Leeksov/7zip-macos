import AppKit

@main struct ClipboardTests {
  static func main() throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let base = fm.currentDirectoryPath
    func path(_ relative: String) -> String { child(base, relative) }
    func data(_ relative: String) -> Data? { try? Data(contentsOf: url(path(relative))) }
    for dir in ["src", "target", "final", "src/nested"] {
      try fm.createDirectory(atPath: path(dir), withIntermediateDirectories: false)
    }
    for name in ["one.txt", "two.txt", "møve.txt", "nested/item.txt"] {
      try Data(name.utf8).write(to: url(path("src/" + name)))
    }
    let p = Panel()
    p.overwriteResponse = { _ in "q" }
    defer { for dir in p.tempPaths { try? fm.removeItem(atPath: dir) } }
    func wait() {
      let deadline = Date().addingTimeInterval(30)
      while (p.busy || p.loading) && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
      }
      precondition(!p.busy && !p.loading && p.sheet == nil, p.report)
    }
    func visit(_ dir: String, _ names: [String] = []) {
      p.navigate(path(dir), synchronous: true)
      p.selection = Set(p.rows.filter { names.contains($0.name) }.map(\.id))
      precondition(p.selected.count == names.count)
    }
    visit("src", ["one.txt", "two.txt"])
    let names = p.selected.map(\.name)
    p.copyText(paths: false, board: board)
    precondition(board.string(forType: .string) == names.joined(separator: "\r\n"))
    p.copyText(paths: true, board: board)
    precondition(board.string(forType: .string) == p.selected.map(\.id).joined(separator: "\n"))
    p.copySelection(cut: false, board: board)
    precondition(board.pasteboardItems?.count == 2)
    visit("target")
    p.pasteSelection(board: board)
    wait()
    for name in names {
      precondition(
        data("src/" + name) == Data(name.utf8) && data("target/" + name) == Data(name.utf8))
    }
    visit("src", ["møve.txt"])
    p.copySelection(cut: true, board: board)
    visit("target")
    p.pasteSelection(board: board)
    wait()
    precondition(data("src/møve.txt") == nil && data("target/møve.txt") == Data("møve.txt".utf8))

    // Even an identical pasteboard file URL loses cut authority after a new write.
    visit("src", ["one.txt"])
    p.copySelection(cut: true, board: board)
    board.clearContents()
    precondition(board.writeObjects([url(path("src/one.txt")) as NSURL]))
    visit("final")
    p.pasteSelection(board: board)
    wait()
    precondition(data("src/one.txt") != nil && data("final/one.txt") == data("src/one.txt"))

    // A replacement file at the same path must not inherit the cut operation.
    visit("src", ["one.txt"])
    p.copySelection(cut: true, board: board)
    try fm.moveItem(atPath: path("src/one.txt"), toPath: path("src/saved.txt"))
    try Data("replacement".utf8).write(to: url(path("src/one.txt")))
    visit("final")
    p.pasteSelection(board: board)
    precondition(p.sheet == .report && !p.busy)
    p.sheet = nil
    precondition(data("src/one.txt") == Data("replacement".utf8))
    precondition(data("final/one.txt") == Data("one.txt".utf8))

    // Copy an archive subtree into a local folder, then add a local file into that archive.
    _ = try p.engine.run(["a", "-tzip", "--", path("test.zip"), "nested"], cwd: path("src"))
    p.load(path("test.zip"))
    wait()
    p.selection = ["nested"]
    p.copySelection(cut: false, board: board)
    board.clearContents()
    board.setString("Changed during extraction", forType: .string)
    wait()
    precondition(board.string(forType: .string) == "Changed during extraction")
    p.copySelection(cut: false, board: board)
    wait()
    visit("target")
    p.pasteSelection(board: board)
    wait()
    precondition(data("target/nested/item.txt") == Data("nested/item.txt".utf8))
    visit("src", ["two.txt"])
    p.copySelection(cut: false, board: board)
    p.load(path("test.zip"))
    wait()
    p.display("nested/")
    p.pasteSelection(board: board)
    wait()
    _ = try p.engine.run(["x", "-ocheck", "--", "test.zip"], cwd: base)
    precondition(data("check/nested/two.txt") == Data("two.txt".utf8))
    precondition(data("check/nested/item.txt") == Data("nested/item.txt".utf8))
    precondition(data("src/two.txt") != nil)
    print(
      "PASS isolated pasteboard: names, paths, local copy/cut, stale cut, replaced source, concurrent clipboard change, ZIP subtree export and nested insertion"
    )
  }
}
