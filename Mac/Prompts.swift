import AppKit
import UniformTypeIdentifiers

/// The caller supplies the extracted member prompt verbatim, or the two paths
/// of a file-manager copy. Display the destination first in both cases.
struct ReplacementDetails: Equatable {
  struct File: Equatable {
    let path: String
    let size: String
    let modified: String

    init(local path: String) {
      self.path = path
      let info = try? FileManager.default.attributesOfItem(atPath: path)
      if let bytes = info?[.size] as? NSNumber {
        size = tr("{0} bytes").replacingOccurrences(of: "{0}", with: bytes.stringValue)
      } else {
        size = ""
      }
      if let date = info?[.modificationDate] as? Date {
        modified = DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .medium)
      } else {
        modified = ""
      }
    }

    init?(record: String) {
      var values: [String: String] = [:]
      for line in record.split(separator: "\n") {
        guard
          let marker = ["  Path:     ", "  Size:     ", "  Modified: "].first(where: {
            line.hasPrefix($0)
          }),
          values[marker] == nil
        else { return nil }
        values[marker] = String(line.dropFirst(marker.count))
      }
      guard let path = values["  Path:     "], !path.isEmpty else { return nil }
      self.path = path
      size = values["  Size:     "] ?? ""
      modified = values["  Modified: "] ?? ""
    }
  }

  let existing: File
  let incoming: File

  init?(_ text: String) {
    let header = "Would you like to replace the existing file:\n"
    if text.hasPrefix(header) {
      let sections = String(text.dropFirst(header.count)).components(
        separatedBy: "\nwith the file from archive:\n")
      guard sections.count == 2, let old = File(record: sections[0]),
        let new = File(record: sections[1])
      else { return nil }
      existing = old
      incoming = new
    } else {
      let paths = text.components(separatedBy: "\n→ ")
      guard paths.count == 2, paths.allSatisfy({ $0.hasPrefix("/") && !$0.contains("\n") }) else {
        return nil
      }
      existing = File(local: paths[1])
      incoming = File(local: paths[0])
    }
  }
}

enum ArchivePrompts {
  static func password(title: String) -> String? {
    precondition(Thread.isMainThread)
    return MainActor.assumeIsolated {
      let dialog = PromptWindow(title: tr("Enter password"), width: 376, height: 146)
      return dialog.password(title: title)
    }
  }

  static func overwrite(_ prompt: String) -> String {
    precondition(Thread.isMainThread)
    guard let details = ReplacementDetails(prompt) else { return "q" }
    return MainActor.assumeIsolated {
      let dialog = PromptWindow(title: tr("Confirm File Replace"), width: 506, height: 320)
      return dialog.overwrite(details)
    }
  }
}

@MainActor private final class PromptWindow: NSObject, NSWindowDelegate {
  let panel: NSPanel
  private let body: NSView
  private let width: CGFloat
  private let height: CGFloat
  private let masked = NSSecureTextField()
  private let visible = NSTextField()
  private var response = "q"

  init(title: String, width: CGFloat, height: CGFloat) {
    self.width = width
    self.height = height
    let frame = NSRect(x: 0, y: 0, width: width, height: height)
    panel = NSPanel(
      contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    body = NSView(frame: frame)
    super.init()
    panel.title = title
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.appearance = NSApp.keyWindow?.effectiveAppearance
    panel.contentView = body
    panel.delegate = self
    panel.isRestorable = false
    panel.sharingType = .none
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    NSApp.abortModal()
    return false
  }

  private func label(_ text: String, x: CGFloat = 14, top: CGFloat, detail: Bool = false) {
    let field = NSTextField(labelWithString: text)
    field.frame = NSRect(x: x, y: height - top - 17, width: width - x - 14, height: 17)
    field.font = NSFont.systemFont(ofSize: 12)
    field.lineBreakMode = .byTruncatingMiddle
    field.isSelectable = detail
    field.toolTip = text
    body.addSubview(field)
  }

  private func button(
    _ text: String, answer: String, right: CGFloat, bottom: CGFloat, size: CGFloat = 90,
    shortcut: String = ""
  ) {
    let item = NSButton(title: tr(text), target: self, action: #selector(answer(_:)))
    item.identifier = NSUserInterfaceItemIdentifier(answer)
    item.bezelStyle = .regularSquare
    item.font = .systemFont(ofSize: 12)
    item.sizeToFit()
    item.frame = NSRect(x: width - right - size, y: bottom, width: size, height: 26)
    item.keyEquivalent = shortcut
    item.toolTip = item.title
    body.addSubview(item)
  }

  @objc private func answer(_ button: NSButton) {
    response = button.identifier?.rawValue ?? "q"
    NSApp.stopModal()
  }

  private func run() {
    panel.center()
    defer { panel.orderOut(nil) }
    if NSApp.runModal(for: panel) == .abort { response = "q" }
  }

  @objc private func toggle(_ button: NSButton) {
    let reveal = button.state == .on
    let old: NSTextField = reveal ? masked : visible
    let new: NSTextField = reveal ? visible : masked
    let selection = old.currentEditor()?.selectedRange
    panel.makeFirstResponder(nil)
    new.stringValue = old.stringValue
    old.stringValue = ""
    old.isHidden = true
    new.isHidden = false
    panel.makeFirstResponder(new)
    if let selection { new.currentEditor()?.selectedRange = selection }
  }

  func password(title: String) -> String? {
    label(
      title == "Enter password" || title == tr("Enter password")
        ? tr("Enter password:") : tr(title), top: 13)
    for field in [masked as NSTextField, visible] {
      field.frame = NSRect(x: 14, y: 86, width: width - 28, height: 24)
      field.font = .systemFont(ofSize: 13)
      field.bezelStyle = .squareBezel
      field.cell?.isScrollable = true
      field.setAccessibilityLabel(tr("Password"))
      body.addSubview(field)
    }
    visible.isHidden = true
    let check = NSButton(
      checkboxWithTitle: tr("Show password"), target: self, action: #selector(toggle(_:)))
    check.frame = NSRect(x: 14, y: 55, width: width - 28, height: 22)
    check.font = .systemFont(ofSize: 12)
    body.addSubview(check)
    button("OK", answer: "ok", right: 112, bottom: 13, shortcut: "\r")
    button("Cancel", answer: "q", right: 14, bottom: 13, shortcut: "\u{1B}")
    panel.initialFirstResponder = masked
    run()
    panel.makeFirstResponder(nil)
    defer {
      masked.stringValue = ""
      visible.stringValue = ""
    }
    guard response == "ok" else { return nil }
    return visible.isHidden ? masked.stringValue : visible.stringValue
  }

  private func file(_ item: ReplacementDetails.File, top: CGFloat) {
    let path = item.path as NSString
    let type = UTType(filenameExtension: path.pathExtension) ?? .data
    let icon = NSImageView(frame: NSRect(x: 15, y: height - top - 38, width: 34, height: 34))
    icon.image = NSWorkspace.shared.icon(for: type)
    body.addSubview(icon)
    label(path.deletingLastPathComponent, x: 60, top: top, detail: true)
    let name = path.lastPathComponent
    label(name.hasSuffix(" ") ? "“" + name + "”" : name, x: 60, top: top + 16, detail: true)
    label(item.size, x: 60, top: top + 32, detail: true)
    if !item.modified.isEmpty {
      label(tr("Modified") + ": " + item.modified, x: 60, top: top + 48, detail: true)
    }
  }

  func overwrite(_ details: ReplacementDetails) -> String {
    label(tr("Destination folder already contains processed file."), top: 13)
    label(tr("Would you like to replace the existing file"), top: 42)
    file(details.existing, top: 66)
    label(tr("with this one?"), top: 143)
    file(details.incoming, top: 167)
    button("Yes", answer: "y", right: 274, bottom: 46, size: 106)
    button("Yes to All", answer: "a", right: 160, bottom: 46, size: 106)
    button("Auto Rename", answer: "u", right: 14, bottom: 46, size: 138)
    button("No", answer: "n", right: 274, bottom: 13, size: 106, shortcut: "\r")
    button("No to All", answer: "s", right: 160, bottom: 13, size: 106)
    button("Cancel", answer: "q", right: 14, bottom: 13, size: 138, shortcut: "\u{1B}")
    run()
    return response
  }
}
