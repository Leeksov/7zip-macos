import Cocoa
import FinderSync

@main struct FinderMenuTest {
  @MainActor static func main() throws {
    _ = NSApplication.shared
    let scratch = url(CommandLine.arguments[1]).standardizedFileURL
    let catalog = url(CommandLine.arguments[2])
    let languages = ["en", "ru", "de"]
    let labels = FinderSync.translations(catalog, languages: languages, preferred: ["en-US"])
    precondition(labels["Open archive"] == "Open archive")
    let russian = FinderSync.translations(catalog, languages: languages, preferred: ["ru"])
    precondition(russian["Open archive"] == "Открыть архив")

    let input = scratch.appendingPathComponent("пример #1 + ?%& 🗂.txt")
    let other = scratch.appendingPathComponent("test.txt")
    try Data("abc".utf8).write(to: input)
    try Data("xyz".utf8).write(to: other)
    let archive = scratch.appendingPathComponent("collection.zip")
    let e = Engine()
    _ = try e.run(
      ["a", "-tzip", "-spd", "--", archive.path, input.lastPathComponent], cwd: scratch.path)
    var selected = [input]
    var received = [URL]()
    let sync = FinderSync(labels: labels, selection: { selected }, deliver: { received.append($0) })
    func menu() -> NSMenu {
      guard let menu = sync.menu(for: .contextualMenuForItems),
        menu.items.first?.title == "7-Zip", let sub = menu.items.first?.submenu
      else { fatalError("Menu unavailable") }
      return sub
    }
    precondition(sync.menu(for: .contextualMenuForContainer) == nil)
    precondition(menu().items.first?.title == "Open archive")
    func click(_ menu: NSMenu) {
      for (index, item) in menu.items.enumerated() where !item.isSeparatorItem {
        if let branch = item.submenu {
          click(branch)
          continue
        }
        precondition(item.target === sync && item.tag > 0 && !item.title.isEmpty)
        let before = received.count
        menu.performActionForItem(at: index)
        precondition(received.count == before + 1)
      }
    }
    click(menu())
    let requests = received.compactMap(FinderRequest.decode)
    precondition(requests.map(\.action) == FinderSync.commands)
    precondition(requests.allSatisfy { $0.paths == [input.path] })
    precondition(FinderRequest.decode(URL(string: "sevenzip-local://invalid?path=/")!) == nil)
    func file(_ name: String) -> URL { scratch.appendingPathComponent(name, isDirectory: false) }
    precondition(ArchiveNaming.base([file("report.txt")]) == "report")
    precondition(ArchiveNaming.base([file("report.tar.gz")]) == "report.tar.gz")
    precondition(ArchiveNaming.base([file("report.7z")]) == "report_2")
    precondition(ArchiveNaming.base([file("report.txt")], hash: true) == "report.txt")
    precondition(ArchiveNaming.base([file(".env")]) == ".env")
    precondition(
      ArchiveNaming.base([scratch.appendingPathComponent("folder.pkg", isDirectory: true)])
        == "folder.pkg")
    let prefix = scratch.lastPathComponent
    precondition(
      ArchiveNaming.base([file(prefix + ".7z"), file(prefix + "_2.zip"), file(prefix + "_4.wim")])
        == prefix + "_3")
    for (name, stem) in [
      ("report.zip", "report"), ("report.ZIP.001", "report"), ("report.7z.001", "report"),
      ("report.part01.rar", "report"), ("report.PART001.RAR", "report"),
      ("report.tar.gz", "report.tar"), ("report", "report~"),
    ] {
      precondition(ArchiveNaming.folder(file(name)) == stem)
      precondition(
        ArchiveNaming.outputFolder(scratch.path + "/*", for: file(name)) == file(stem).path)
      selected = [file(name)]
      precondition(menu().items.contains { $0.title.contains("“" + stem + "/”") })
    }
    selected = [input]
    sync.options.disabled = ["open"]
    let openAs = menu().items.first!.submenu!
    precondition(openAs.items.first?.title == "Open archive")
    var prefs = FinderPreferences()
    prefs.cascade = false
    prefs.icons = false
    prefs.disabled = ["as", "open", "mail", "mail-7z", "mail-zip", "crc-root", "crc"]
    let encoded = try JSONEncoder().encode(prefs)
    sync.options = try JSONDecoder().decode(FinderSync.Options.self, from: encoded)
    let flat = sync.menu(for: .contextualMenuForItems)!
    precondition(flat.items.first?.title == "Extract…")
    precondition(flat.items.allSatisfy { $0.image == nil && $0.submenu == nil })
    sync.options.cascade = true
    sync.options.disabled.remove("crc-root")
    precondition(sync.menu(for: .contextualMenuForItems)?.items.last?.title == "CRC SHA")
    sync.options = FinderSync.Options()
    selected = []
    precondition(sync.menu(for: .contextualMenuForItems) == nil)
    selected = [scratch]
    received = []
    click(menu())
    precondition(!received.contains { $0.host == "open" || $0.host == "extract" })
    selected = [input, other]
    received = []
    click(menu())
    precondition(received.allSatisfy { FinderRequest.decode($0)?.paths == selected.map(\.path) })
    for ext in archiveExtensions {
      selected = [scratch.appendingPathComponent("item." + ext, isDirectory: false)]
      precondition(menu().items.first?.title == "Open archive")
    }
    print(
      "PASS NSMenu, URL round-trip and parser:", requests.count, "actions,",
      archiveExtensions.count, "extensions")
    let p = Panel()
    func wait() {
      let deadline = Date().addingTimeInterval(15)
      while (p.busy || p.loading) && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
      }
      precondition(!p.busy)
    }
    for request in requests where request.algorithm != nil {
      p.handle(request)
      wait()
      precondition(p.sheet == .report && p.report.contains("3 bytes"), p.report)
      p.sheet = nil
    }
    func perform(_ action: String, _ paths: [URL]) {
      p.handle(FinderRequest(action: action, paths: paths.map(\.path)))
      wait()
    }
    perform("sha256-file", [input])
    let manifest = input.appendingPathExtension("sha256")
    precondition(fm.fileExists(atPath: manifest.path), p.report)
    perform("checksum-test", [manifest])
    precondition(p.sheet == .report && p.report.contains("Everything is Ok"), p.report)
    p.sheet = nil
    perform("test", [archive])
    precondition(p.sheet == .report && p.report.contains("Everything is Ok"), p.report)
    p.sheet = nil
    perform("folder", [archive])
    let out = archive.deletingPathExtension().appendingPathComponent(input.lastPathComponent)
    let bytes = try Data(contentsOf: out)
    precondition(bytes == Data("abc".utf8))
    let namedVolume = scratch.appendingPathComponent("part.part01.rar")
    try fm.copyItem(at: archive, to: namedVolume)
    perform("folder", [namedVolume])
    let volumeBytes = try Data(
      contentsOf: scratch.appendingPathComponent("part/" + input.lastPathComponent))
    precondition(volumeBytes == Data("abc".utf8))
    perform("open", [archive])
    precondition(p.inside && p.rows.first?.name == input.lastPathComponent)
    perform("as-zip", [archive])
    precondition(p.inside && p.rows.first?.name == input.lastPathComponent && p.sheet == nil)
    perform("extract", [archive])
    precondition(p.sheet == .extract)
    p.sheet = nil
    perform("add", [input, other])
    precondition(p.sheet == .add && p.incoming.count == 2)
    p.sheet = nil
    for format in ["7z", "zip"] {
      perform(format, [input])
      let target = input.deletingPathExtension().appendingPathExtension(format)
      _ = try e.run(["t", "--", target.path], cwd: scratch.path)
    }
    #if FINDER_MENU_TESTS
      // Mail composition is compiled out. Check the real attachments instead.
      for command in ["mail", "mail-7z", "mail-zip"] {
        p.report = ""
        perform(command, [input])
        if command == "mail" {
          precondition(p.sheet == .mail)
          p.compressForEmail(p.mailTarget, ["-t7z", "-mx=3"], "")
          wait()
        }
        precondition(p.report == p.mailTarget, p.report)
        _ = try e.run(["t", "--", p.report], cwd: scratch.path)
        try fm.removeItem(atPath: parent(p.mailTarget))
      }
      print(
        "PASS Open as, flat and cascaded preferences, all three attachments (mail service disabled)"
      )
    #endif
    try fm.removeItem(at: input)
    perform("here", [archive])
    let unpacked = try Data(contentsOf: input)
    precondition(bytes == unpacked)
    print("PASS actions routed through real Panel, Swift bridge and 7zz")
  }
}
