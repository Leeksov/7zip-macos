import Cocoa
import FinderSync

/// Finder reconstitutes menu items in another process. Use only a stable tag
/// and a selector on the principal class, never closures on individual items.
final class FinderSync: FIFinderSync {
  struct Options: Codable {
    var cascade = true
    var icons = true
    var disabled: Set<String> = ["crc-root"]
    var language = "en"
  }
  static let signal = Notification.Name("local.sevenzip.filemanager.finder.presentation")
  static let query = Notification.Name("local.sevenzip.filemanager.finder.requestPresentation")
  var options = Options()
  static let commands = [
    "open", "as-all", "as-parser", "as-exe", "as-7z", "as-zip", "as-cab", "as-rar",
    "extract", "here", "folder", "test", "add", "7z", "zip", "mail", "mail-7z", "mail-zip",
    "hash-crc32", "hash-crc64", "hash-xxh64", "hash-md5", "hash-sha1",
    "hash-sha256", "hash-sha384", "hash-sha512", "hash-sha3-256", "hash-blake2sp",
    "hash", "sha256-file", "checksum-test",
  ]
  private static let host = Bundle.main.bundleURL
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

  static func translations(_ resources: URL, languages: [String], preferred: [String]) -> [String:
    String]
  {
    let locales = Bundle.preferredLocalizations(from: languages, forPreferences: preferred)
    for code in locales + ["en"] {
      let file = resources.appendingPathComponent(code + ".lproj/Localizable.strings")
      if let data = try? Data(contentsOf: file),
        let dict = try? PropertyListDecoder().decode([String: String].self, from: data)
      {
        return dict
      }
    }
    return [:]
  }

  private var labels: [String: String]
  private let selection: () -> [URL]
  private let deliver: (URL) -> Void

  override init() {
    let host = Self.host
    let app = Bundle(url: host)
    labels = Self.translations(
      host.appendingPathComponent("Contents/Resources"),
      languages: app?.localizations ?? ["en"], preferred: Locale.preferredLanguages)
    selection = { FIFinderSyncController.default().selectedItemURLs() ?? [] }
    deliver = { link in
      NSWorkspace.shared.open(
        [link], withApplicationAt: host,
        configuration: NSWorkspace.OpenConfiguration()
      ) { _, error in
        if let error { NSLog("7-Zip Finder: %@", error.localizedDescription) }
      }
    }
    super.init()
    if let data = UserDefaults.standard.data(forKey: "FinderMenu.v1") { apply(data) }
    let center = DistributedNotificationCenter.default()
    center.addObserver(
      self, selector: #selector(changed(_:)), name: Self.signal, object: nil,
      suspensionBehavior: .deliverImmediately)
    center.postNotificationName(Self.query, object: nil, userInfo: nil, deliverImmediately: true)
    refreshVolumes()
    for event in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(volumeChanged(_:)),
        name: event, object: nil)
    }
  }

  #if FINDER_MENU_TESTS
    // Exercise the real menu and selectors without registering an extension,
    // reading Finder's selection, or opening any application.
    init(
      labels: [String: String], selection: @escaping () -> [URL], deliver: @escaping (URL) -> Void
    ) {
      self.labels = labels
      self.selection = selection
      self.deliver = deliver
      super.init()
    }
  #endif

  @objc private func changed(_ message: Notification) {
    guard let text = message.object as? String, text.utf8.count <= 4096 else { return }
    let data = Data(text.utf8)
    if apply(data) { UserDefaults.standard.set(data, forKey: "FinderMenu.v1") }
  }

  @discardableResult private func apply(_ data: Data) -> Bool {
    guard let settings = try? JSONDecoder().decode(Options.self, from: data),
      !settings.language.isEmpty, settings.language.utf8.count <= 20,
      settings.language.utf8.allSatisfy({
        (97...122).contains($0) || (48...57).contains($0) || $0 == 45
      })
    else { return false }
    let root = Self.host.appendingPathComponent("Contents/Resources")
    let file = root.appendingPathComponent(settings.language + ".lproj/Localizable.strings")
    if let bytes = try? Data(contentsOf: file),
      let dict = try? PropertyListDecoder().decode([String: String].self, from: bytes)
    {
      labels = dict
    }
    options = settings
    return true
  }

  @objc private func volumeChanged(_ notification: Notification) { refreshVolumes() }

  private func refreshVolumes() {
    var roots = Set(
      FileManager.default.mountedVolumeURLs(
        includingResourceValuesForKeys: nil,
        options: [.skipHiddenVolumes]) ?? [])
    roots.insert(URL(fileURLWithPath: "/", isDirectory: true))
    FIFinderSyncController.default().directoryURLs = roots
  }

  override func menu(for menuKind: FIMenuKind) -> NSMenu? {
    guard menuKind == .contextualMenuForItems else { return nil }
    let urls = selection()
    guard let first = urls.first, urls.allSatisfy({ $0.isFileURL }) else { return nil }
    let menu = NSMenu()
    func submenu(_ title: String, in parent: NSMenu) -> NSMenu {
      let branch = NSMenu(title: title)
      parent.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = branch
      return branch
    }
    let sub = options.cascade ? submenu("7-Zip", in: menu) : menu
    let icon =
      options.icons
      ? NSImage(contentsOf: Self.host.appendingPathComponent("Contents/Resources/FM.icns")) : nil
    icon?.size = NSSize(width: 16, height: 16)
    if options.cascade { menu.items.first?.image = icon }
    func tr(_ key: String, _ fallback: String) -> String { labels[key] ?? fallback }
    func add(_ title: String, _ command: String, to destination: NSMenu? = nil) {
      guard !options.disabled.contains(command), let index = Self.commands.firstIndex(of: command)
      else { return }
      let item = (destination ?? sub).addItem(
        withTitle: title, action: #selector(invoke(_:)), keyEquivalent: "")
      item.tag = index + 1
      item.target = self
      if !options.cascade, destination == nil { item.image = icon }
    }
    func separate(_ section: NSMenu) {
      if section.items.last?.isSeparatorItem == false { section.addItem(.separator()) }
    }
    let single = urls.count == 1
    let base = ArchiveNaming.display(ArchiveNaming.base(urls))
    let hashBase = ArchiveNaming.display(ArchiveNaming.base(urls, hash: true))
    let directories = urls.contains(where: { $0.hasDirectoryPath })
    let sameParent = urls.allSatisfy {
      $0.deletingLastPathComponent() == first.deletingLastPathComponent()
    }
    // Keep unknown suffixes and extensionless archives eligible for content detection.
    if !directories {
      if single { add(tr("Open archive", "Open archive"), "open") }
      if single && !options.disabled.contains("as") {
        let types = submenu(tr("Open archive", "Open archive"), in: sub)
        // The Windows Open As submenu retains auto-detection when the
        // standalone Open command is turned off.
        if options.disabled.contains("open") {
          let auto = types.addItem(
            withTitle: tr("Open archive", "Open archive"), action: #selector(invoke(_:)),
            keyEquivalent: "")
          auto.tag = 1
          auto.target = self
        }
        for (name, cmd) in ArchiveNaming.openTypes { add(name, cmd, to: types) }
        if !options.cascade { sub.items.last?.image = icon }
      }
      add(tr("Extract", "Extract") + "…", "extract")
      add(tr("Extract Here", "Extract Here"), "here")
      let dir = single ? ArchiveNaming.display(ArchiveNaming.folder(first)) : "*"
      add(
        tr("Extract to:", "Extract to:").trimmingCharacters(in: CharacterSet(charactersIn: ": "))
          + " “" + dir + "/”", "folder")
      add(tr("Test archive", "Test archive"), "test")
      separate(sub)
    }
    add(tr("Add to archive…", "Add to archive…"), "add")
    for format in ["7z", "zip"] {
      let title = tr("Add to {0}", "Add to {0}").replacingOccurrences(
        of: "{0}", with: "“" + base + "." + format + "”")
      add(title, format)
    }
    add(tr("Compress and email…", "Compress and email…"), "mail")
    for format in ["7z", "zip"] {
      let title = tr("Compress to {0} and email", "Compress to {0} and email").replacingOccurrences(
        of: "{0}", with: "“" + base + "." + format + "”")
      add(title, "mail-" + format)
    }
    func checksums(in parent: NSMenu) {
      separate(parent)
      let checksum = submenu("CRC SHA", in: parent)
      if parent === menu { parent.items.last?.image = icon }
      for method in [
        "CRC-32", "CRC-64", "XXH64", "MD5", "SHA-1", "SHA-256", "SHA-384", "SHA-512", "SHA3-256",
        "BLAKE2sp",
      ] {
        let code =
          method == "SHA3-256"
          ? "sha3-256" : method.lowercased().replacingOccurrences(of: "-", with: "")
        add(method, "hash-" + code, to: checksum)
      }
      add("*", "hash", to: checksum)
      if sameParent || !directories { checksum.addItem(.separator()) }
      if sameParent { add("SHA-256 → “" + hashBase + ".sha256”", "sha256-file", to: checksum) }
      if !directories {
        add(
          tr("Calculate checksum", "Checksum") + " · " + tr("Test", "Test"), "checksum-test",
          to: checksum)
      }
    }
    if !options.disabled.contains("crc") { checksums(in: sub) }
    if sub.items.last?.isSeparatorItem == true { sub.removeItem(at: sub.numberOfItems - 1) }
    if options.cascade && sub.items.isEmpty { menu.removeAllItems() }
    if !options.disabled.contains("crc-root")
      && (options.cascade || options.disabled.contains("crc"))
    {
      checksums(in: menu)
    }
    return menu.items.isEmpty ? nil : menu
  }

  @objc func invoke(_ sender: NSMenuItem) {
    let selected = selection()
    guard sender.tag > 0, sender.tag <= Self.commands.count, !selected.isEmpty,
      selected.allSatisfy({ $0.isFileURL })
    else { return }
    var link = URLComponents()
    link.scheme = "sevenzip-local"
    link.host = Self.commands[sender.tag - 1]
    link.queryItems = selected.map { URLQueryItem(name: "path", value: $0.path) }
    if let request = link.url { deliver(request) }
  }
}
