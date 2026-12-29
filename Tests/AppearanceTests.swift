import AppKit
import SwiftUI

@main
struct AppearanceTests {
  @MainActor static func main() {
    _ = NSApplication.shared
    let defaults = UserDefaults.standard
    guard let domain = Bundle.main.bundleIdentifier, domain.hasPrefix("local.sevenzip.style-tests.")
    else {
      fatalError("Run via Tests/Appearance.sh in a private bundle")
    }
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(2, forKey: "theme")
    defaults.set("en", forKey: "language")
    defaults.set(false, forKey: "dual")
    let profile = InterfacePreview()
    precondition(!profile.modern && !profile.changed)
    let prefs = NSHostingView(rootView: SettingsDialog(appearance: profile))
    let prefsWindow = NSWindow(
      contentRect: NSRect(origin: .zero, size: prefs.fittingSize), styleMask: .borderless,
      backing: .buffered, defer: false)
    prefsWindow.contentView = prefs
    let panel = Panel()
    let sample = Entry(
      id: "README.md", name: "README.md", folder: false, size: 256, packed: 165,
      modified: "2026-01-01 10:11:12", attributes: "", crc: "")
    panel.archive = "/Example/Docs.zip"
    panel.items = [sample]
    panel.display("")
    panel.selection = [sample.id]
    let host = NSHostingView(rootView: Root(left: panel).environmentObject(FinderServices()))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1050, height: 550), styleMask: .titled,
      backing: .buffered, defer: false)
    window.contentView = host
    func find(_ v: NSView) -> NSTableView? {
      if let table = v as? NSTableView { return table }
      for child in v.subviews { if let table = find(child) { return table } }
      return nil
    }
    func update(_ modern: Bool) {
      RunLoop.main.run(until: Date().addingTimeInterval(0.35))
      prefs.layoutSubtreeIfNeeded()
      host.layoutSubtreeIfNeeded()
      guard let table = find(host) else { fatalError("Missing table") }
      precondition((prefs.fittingSize.width > 600) == modern, "Options did not change styles")
      precondition(table.rowHeight == (modern ? 27 : 19), "Wrong table style")
      precondition(
        table.numberOfRows == 2 && panel.selection == [sample.id]
          && panel.archive == "/Example/Docs.zip")
      precondition(defaults.integer(forKey: "theme") == 2)
    }
    update(false)
    profile.modern = true
    update(true)
    precondition(profile.changed)
    profile.cancel()
    update(false)
    profile.modern = true
    profile.apply()
    update(true)
    precondition(!profile.changed && InterfacePreview().modern)
    profile.modern = false
    update(false)
    profile.cancel()
    update(true)
    profile.modern = false
    profile.apply()
    update(false)
    precondition(!InterfacePreview().modern)
    print(
      "PASS classic default, live workspace and settings, retained selection, independent dark mode, Apply and Cancel in both directions"
    )
  }
}
