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
      let dialog = PromptWindow(title: tr("Enter password"), password: true)
      return dialog.password(title: title)
    }
  }

  static func overwrite(_ prompt: String) -> String {
    precondition(Thread.isMainThread)
    guard let details = ReplacementDetails(prompt) else { return "q" }
    return MainActor.assumeIsolated {
      let dialog = PromptWindow(title: tr("Confirm File Replace"), password: false)
      return dialog.overwrite(details)
    }
  }
}

@MainActor private final class PromptWindow: NSObject, NSWindowDelegate {
  let panel: NSPanel
  private let modern: Bool
  private let body: NSView
  private let width: CGFloat
  private let height: CGFloat
  private let masked = NSSecureTextField()
  private let visible = NSTextField()
  private var response = "q"

  init(title: String, password: Bool) {
    modern = UserDefaults.standard.bool(forKey: "macOS27Style")
    width = password ? (modern ? 390 : 376) : (modern ? 532 : 506)
    height = password ? (modern ? 238 : 146) : (modern ? 392 : 320)
    let frame = NSRect(x: 0, y: 0, width: width, height: height)
    panel = NSPanel(
      contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    if modern {
      let surface = NSVisualEffectView(frame: frame)
      surface.material = .popover
      surface.blendingMode = .behindWindow
      surface.state = .followsWindowActiveState
      body = surface
    } else {
      body = NSView(frame: frame)
    }
    super.init()
    panel.title = title
    if modern {
      panel.titlebarAppearsTransparent = true
      panel.titleVisibility = .hidden
      panel.styleMask.insert(.fullSizeContentView)
      panel.isMovableByWindowBackground = true
    }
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
    item.bezelStyle = modern ? .rounded : .regularSquare
    if modern { item.controlSize = .large }
    item.font = .systemFont(ofSize: modern ? 13 : 12)
    item.sizeToFit()
    item.frame = NSRect(x: width - right - size, y: bottom, width: size, height: modern ? 36 : 26)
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

  private func heading(
    _ title: String, symbol: String, top: CGFloat, color: NSColor = .controlAccentColor
  ) {
    let image = NSImageView(frame: NSRect(x: 0, y: height - top - 34, width: width, height: 34))
    image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    image.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 27, weight: .medium)
    image.contentTintColor = color
    body.addSubview(image)
    let name = NSTextField(labelWithString: title)
    name.font = .systemFont(ofSize: 16, weight: .semibold)
    name.frame = NSRect(x: 20, y: height - top - 65, width: width - 40, height: 23)
    name.lineBreakMode = .byTruncatingMiddle
    name.alignment = .center
    name.toolTip = title
    body.addSubview(name)
  }

  func password(title: String) -> String? {
    if modern {
      let prompt = tr(title)
      let lines = prompt.components(separatedBy: .newlines)
      let retry = prompt == tr("Incorrect password. Try again.")
      heading(
        tr("Enter password"),
        symbol: retry ? "lock.trianglebadge.exclamationmark.fill" : "lock.fill",
        top: 17, color: retry ? .systemOrange : .controlAccentColor)
      if lines.count > 1 || lines.first != tr("Enter password") {
        let detail = NSTextField(
          labelWithString: lines.count > 1 ? lines.dropFirst().joined(separator: " ") : prompt)
        detail.frame = NSRect(x: 22, y: height - 102, width: width - 44, height: 19)
        detail.alignment = .center
        detail.textColor = .secondaryLabelColor
        detail.font = .systemFont(ofSize: 12)
        detail.lineBreakMode = .byTruncatingMiddle
        detail.toolTip = detail.stringValue
        body.addSubview(detail)
      }
    } else {
      label(
        title == "Enter password" || title == tr("Enter password")
          ? tr("Enter password:") : tr(title), top: 13)
    }
    for field in [masked as NSTextField, visible] {
      if modern {
        field.controlSize = .large
        field.frame = NSRect(x: 24, y: 98, width: width - 48, height: 30)
        field.placeholderString = tr("Password")
        field.bezelStyle = .roundedBezel
      } else {
        field.frame = NSRect(x: 14, y: 86, width: width - 28, height: 24)
        field.bezelStyle = .squareBezel
      }
      field.font = .systemFont(ofSize: 13)
      field.cell?.isScrollable = true
      field.setAccessibilityLabel(tr("Password"))
      body.addSubview(field)
    }
    visible.isHidden = true
    let check = NSButton(
      checkboxWithTitle: tr("Show password"), target: self, action: #selector(toggle(_:)))
    check.frame =
      modern
      ? NSRect(x: 24, y: 67, width: width - 48, height: 22)
      : NSRect(x: 14, y: 55, width: width - 28, height: 22)
    check.font = .systemFont(ofSize: modern ? 13 : 12)
    body.addSubview(check)
    if modern {
      button("Cancel", answer: "q", right: 198, bottom: 17, size: 172, shortcut: "\u{1B}")
      button("OK", answer: "ok", right: 20, bottom: 17, size: 172, shortcut: "\r")
    } else {
      button("OK", answer: "ok", right: 112, bottom: 13, shortcut: "\r")
      button("Cancel", answer: "q", right: 14, bottom: 13, shortcut: "\u{1B}")
    }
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

  private func fileCard(_ item: ReplacementDetails.File, title: String, top: CGFloat) {
    let y = height - top - 90
    let card = NSBox(frame: NSRect(x: 20, y: y, width: width - 40, height: 90))
    card.boxType = .custom
    card.titlePosition = .noTitle
    card.fillColor = .controlBackgroundColor
    card.borderColor = .separatorColor
    card.borderWidth = 0.5
    card.cornerRadius = 13
    body.addSubview(card)
    let path = item.path as NSString
    let icon = NSImageView(frame: NSRect(x: 34, y: y + 23, width: 44, height: 44))
    icon.image = NSWorkspace.shared.icon(
      for: UTType(filenameExtension: path.pathExtension) ?? .data)
    body.addSubview(icon)
    func row(
      _ value: String, _ bottom: CGFloat, _ font: NSFont, _ color: NSColor, selectable: Bool = true
    ) {
      let field = NSTextField(labelWithString: value)
      field.frame = NSRect(x: 90, y: y + bottom, width: width - 124, height: 18)
      field.textColor = color
      field.font = font
      field.isSelectable = selectable
      field.lineBreakMode = .byTruncatingMiddle
      field.toolTip = value
      body.addSubview(field)
    }
    row(
      title, 63, .systemFont(ofSize: 11, weight: .semibold), .secondaryLabelColor, selectable: false
    )
    let name = path.lastPathComponent
    row(
      name.hasSuffix(" ") ? "“" + name + "”" : name, 46, .systemFont(ofSize: 14, weight: .semibold),
      .labelColor)
    row(path.deletingLastPathComponent, 27, .systemFont(ofSize: 12), .secondaryLabelColor)
    let summary = [item.size, item.modified].filter { !$0.isEmpty }.joined(separator: "    ·    ")
    row(summary, 8, .monospacedDigitSystemFont(ofSize: 12, weight: .regular), .secondaryLabelColor)
  }

  func overwrite(_ details: ReplacementDetails) -> String {
    if modern {
      heading(tr("Confirm File Replace"), symbol: "doc.on.doc.fill", top: 15)
      fileCard(details.existing, title: tr("Destination"), top: 92)
      fileCard(details.incoming, title: tr("New File"), top: 192)
      // Return keeps the existing file. Esc cancels the entire operation.
      button("Replace All", answer: "a", right: 348, bottom: 56, size: 168)
      button("Skip All", answer: "s", right: 182, bottom: 56, size: 160)
      button("Auto Rename", answer: "u", right: 16, bottom: 56, size: 160)
      button("Cancel", answer: "q", right: 348, bottom: 16, size: 168, shortcut: "\u{1B}")
      button("Replace", answer: "y", right: 182, bottom: 16, size: 160)
      button("Skip", answer: "n", right: 16, bottom: 16, size: 160, shortcut: "\r")
      run()
      return response
    }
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
