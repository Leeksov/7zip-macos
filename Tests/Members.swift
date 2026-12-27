import AppKit

@main
struct MemberTests {
  static func main() throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    let root = fm.currentDirectoryPath
    let panel = Panel()
    defer { for dir in panel.tempPaths { try? fm.removeItem(atPath: dir) } }
    func wait() {
      let deadline = Date().addingTimeInterval(30)
      while (panel.busy || panel.loading) && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
      }
      precondition(!panel.busy && !panel.loading, "Timed out")
    }
    let one = "folder/nested/sample.txt"
    let two = "folder/other/sample.txt"
    let sha = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    for (name, data) in [
      (one, "abc"), (two, "hello"), ("-a*.txt", "literal"), ("-aa.txt", "ignored"),
    ] {
      let path = child(root, name)
      try fm.createDirectory(atPath: parent(path), withIntermediateDirectories: true)
      try Data(data.utf8).write(to: url(path))
    }
    let engine = Engine()
    for (archive, secret) in [("sample.zip", ""), ("locked.7z", "test-password")] {
      _ = try engine.run(
        ["a", "-spd", "--", archive, "folder", "-a*.txt", "-aa.txt"], cwd: root, password: secret)
      let path = child(root, archive)
      let original = try Data(contentsOf: url(path))
      panel.load(path)
      wait()
      precondition(panel.sheet == nil, panel.report)
      panel.password = secret
      panel.selection = ["folder"]
      panel.hashSelection("SHA256")
      wait()
      precondition(
        panel.sheet == .report && panel.report.contains(sha) && panel.report.contains("Files: 2"),
        panel.report)
      panel.sheet = nil
      panel.selection = ["-a*.txt"]
      panel.hashSelection("CRC32")
      wait()
      precondition(
        panel.sheet == .report && panel.report.contains("-a*.txt")
          && !panel.report.contains("-aa.txt"), panel.report)
      panel.sheet = nil
      panel.flat = true
      panel.display("")
      panel.selection = [one, two]
      var paths = [String]()
      panel.withMemberFiles(panel.selected) { files, _ in paths = files.map(\.path) }
      wait()
      precondition(paths.count == 2 && paths[0] != paths[1], panel.report)
      let difference = try FileComparison.run(Process(), paths: paths)
      precondition(difference.contains("abc") && difference.contains("hello"))
      let same = try FileComparison.run(Process(), paths: [paths[0], paths[0]])
      precondition(same == tr("Files are identical."))
      precondition(MemberFiles.canOpenAsDocument(url(paths[0])))
      let after = try Data(contentsOf: url(path))
      precondition(after == original)
      panel.flat = false
      print(
        "PASS", archive,
        "hash nested folder, wildcard name, compare staged members, preserve archive")
    }
    for id in ["../bad", "/tmp/bad", "folder//bad", "folder/./bad", "bad\nname", "bad\\name"] {
      precondition(!MemberFiles.isRelative(id))
    }
    let link = child(root, "link")
    try fm.createSymbolicLink(atPath: link, withDestinationPath: child(root, "folder"))
    let linked = Entry(
      id: "link/nested/sample.txt", name: "sample.txt", folder: false, size: 3, packed: -1,
      modified: "", attributes: "", crc: "")
    do {
      _ = try MemberFiles.validate([linked], in: url(root))
      fatalError("Followed a symlink")
    } catch CocoaError.fileReadUnsupportedScheme {}
    let executable = child(root, "launch.command")
    try Data("fixture".utf8).write(to: url(executable))
    precondition(!MemberFiles.canOpenAsDocument(url(executable)))
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: child(root, one))
    precondition(!MemberFiles.canOpenAsDocument(url(child(root, one))))
    panel.navigate(root, synchronous: true)
    panel.selection = Set(panel.rows.filter { $0.name == "sample.zip" }.map(\.id))
    precondition(panel.selection.count == 1)
    panel.hashSelection("SHA256")
    wait()
    precondition(panel.report.contains("SHA256 for data:"), panel.report)
    print("PASS path validation, symlinks, executable rejection and local checksum")
  }
}
