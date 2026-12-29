import AppKit
import SwiftUI

extension Notification.Name {
  static let focusLocation = Notification.Name("SevenZip.focusLocation")
}

/// Keep edits local to the field until Return, so a partially typed address
/// never becomes a window title, bookmark, or target for a file operation.
struct LocationBar: View {
  @ObservedObject var panel: Panel
  let active: Bool
  let activate: () -> Void

  @AppStorage("macOS27Style") private var modern = false
  @State private var editing = false

  var body: some View {
    if modern {
      HStack(spacing: 5) {
        navigationButton("chevron.up", "Up One Level", panel.up)
          .disabled(!panel.inside && panel.directory == "/")
        AddressControl(owner: self, editState: $editing)
          .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28)
          .overlay {
            if !editing {
              LocationTrail(panel: panel, activate: activate)
                .padding(.trailing, 24)
            }
          }
          .padding(.leading, 9).padding(.trailing, 6)
          .frame(height: 32)
          .modifier(PathMaterial())
          .overlay {
            Capsule().strokeBorder(
              editing
                ? Color.accentColor.opacity(0.74) : Color.primary.opacity(active ? 0.11 : 0.055),
              lineWidth: editing ? 1.5 : 0.75
            ).allowsHitTesting(false)
          }
          .clipShape(Capsule())
        navigationButton("arrow.clockwise", "Refresh", panel.refresh)
      }
      .frame(height: 36)
      .disabled(panel.busy || panel.loading)
      .onDisappear { editing = false }
    } else {
      classic
    }
  }

  private func navigationButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void)
    -> some View
  {
    Button {
      activate()
      action()
    } label: {
      Image(systemName: symbol)
        .font(.system(size: 13, weight: .semibold))
        .frame(width: 30, height: 30)
    }
    .buttonStyle(PathButtonStyle())
    .help(tr(label)).accessibilityLabel(tr(label))
  }

  private var classic: some View {
    HStack(spacing: 3) {
      Button {
        activate()
        panel.up()
      } label: {
        Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(.blue)
          .frame(width: 26, height: 24)
      }.buttonStyle(.plain).modifier(Hover()).help(tr("Up One Level"))
      HStack(spacing: 4) {
        Button {
          NotificationCenter.default.post(name: .focusLocation, object: panel)
        } label: {
          Image(
            nsImage: NSWorkspace.shared.icon(
              forFile: panel.inside ? panel.archive : panel.directory)
          )
          .resizable().frame(width: 16, height: 16)
        }.buttonStyle(.plain).help(tr("Address") + " (⌘L)")
        AddressControl(owner: self)
      }.padding(.leading, 4).frame(height: 23)
        .background(Color(nsColor: .textBackgroundColor))
        .overlay(
          Rectangle().strokeBorder(active ? Color.gray : Color.gray.opacity(0.4)).allowsHitTesting(
            false))
    }.padding(.trailing, 2).frame(height: 27).disabled(panel.busy || panel.loading)
  }
}

private struct PathMaterial: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var opaque

  func body(content: Content) -> some View {
    if opaque {
      content.background(Color(nsColor: .textBackgroundColor), in: Capsule())
    } else {
      #if compiler(>=6.2)
        if #available(macOS 26, *) {
          content.background { Capsule().fill(.clear).glassEffect(.regular, in: Capsule()) }
        } else {
          content.background(.regularMaterial, in: Capsule())
        }
      #else
        content.background(.regularMaterial, in: Capsule())
      #endif
    }
  }
}

private struct PathButtonStyle: ButtonStyle {
  @State private var hovered = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label.contentShape(Capsule())
      .background(
        Color.primary.opacity(configuration.isPressed ? 0.15 : hovered ? 0.08 : 0), in: Capsule()
      )
      .onHover { hovered = $0 }
  }
}

private struct LocationTrail: View {
  @ObservedObject var panel: Panel
  let activate: () -> Void

  private struct Segment: Identifiable {
    let title: String
    let icon: String
    let id: String
  }

  private var segments: [Segment] {
    var parts = [Segment(title: "/", icon: "internaldrive", id: "/")]
    let home = NSHomeDirectory()
    if panel.inside && !panel.stack.isEmpty {
      // A nested archive lives in a temporary directory. Do not expose that
      // directory as an ancestor or bypass Panel.up()'s write-back prompt.
      parts = [
        Segment(
          title: (panel.archive as NSString).lastPathComponent,
          icon: "archivebox.fill", id: panel.archive)
      ]
    } else {
      var directory = ""
      for component in panel.directory.split(separator: "/") {
        directory += "/" + component
        let image: String
        switch directory {
        case home: image = "house.fill"
        case home + "/Downloads": image = "arrow.down.circle.fill"
        case home + "/Documents": image = "doc.fill"
        case home + "/Desktop": image = "desktopcomputer"
        case "/Applications": image = "square.grid.2x2.fill"
        case "/Volumes": image = "externaldrive.fill"
        default: image = "folder.fill"
        }
        parts.append(Segment(title: String(component), icon: image, id: directory))
      }
      if panel.inside {
        parts.append(
          Segment(
            title: (panel.archive as NSString).lastPathComponent,
            icon: "archivebox.fill", id: panel.archive))
      }
    }
    if panel.inside {
      var path = panel.archive + "/"
      for component in panel.prefix.split(separator: "/") {
        path += component + "/"
        parts.append(Segment(title: String(component), icon: "folder.fill", id: path))
      }
    }
    return parts
  }

  private func edit() {
    NotificationCenter.default.post(name: .focusLocation, object: panel)
  }

  private func visit(_ segment: Segment) {
    activate()
    if panel.inside && segment.id == panel.archive {
      panel.display("")
    } else if panel.inside && segment.id.hasPrefix(panel.archive + "/") {
      panel.display(String(segment.id.dropFirst(panel.archive.count + 1)))
    } else {
      panel.navigate(segment.id)
    }
  }

  private var separator: some View {
    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
      .foregroundStyle(Color.primary.opacity(0.35)).accessibilityHidden(true)
  }

  private func trail(_ parts: [Segment], count: Int) -> some View {
    HStack(spacing: 1) {
      if parts.count > count {
        Menu {
          ForEach(parts.dropLast(count).reversed()) { part in
            Button {
              visit(part)
            } label: {
              Label(part.title, systemImage: part.icon)
            }
          }
        } label: {
          Image(systemName: "ellipsis").frame(width: 18, height: 21)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
          .accessibilityLabel(tr("Parent folders"))
        separator
      }
      ForEach(parts.suffix(count)) { part in
        let current = part.id == parts.last?.id
        Button {
          if current { edit() } else { visit(part) }
        } label: {
          HStack(spacing: 5) {
            if current || part.icon != "folder.fill" {
              Image(systemName: part.icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(current ? Color.accentColor : Color.secondary)
            }
            if part.id != "/" || current {
              Text(part.title).lineLimit(1).truncationMode(.middle)
                .font(.system(size: 12.5, weight: current ? .semibold : .regular))
                .foregroundStyle(current ? Color.primary : Color.secondary)
            }
          }.padding(.horizontal, 5).frame(height: 23)
        }
        .buttonStyle(PathButtonStyle())
        .accessibilityLabel(current ? tr("Address") + " " + part.title : part.title)
        .help(current ? tr("Address") + " (⌘L)" : part.id)
        .layoutPriority(current ? 1 : 0)
        if !current { separator }
      }
    }
  }

  var body: some View {
    let parts = segments
    HStack(spacing: 0) {
      ViewThatFits(in: .horizontal) {
        if parts.count <= 6 { trail(parts, count: parts.count) }
        if parts.count > 3 { trail(parts, count: 3) }
        if parts.count > 2 { trail(parts, count: 2) }
        trail(parts, count: 1)
      }.layoutPriority(1)
      Color.clear.frame(minWidth: 3, maxWidth: .infinity).frame(height: 26)
        .contentShape(Rectangle()).onTapGesture(perform: edit)
    }
    .environment(\.layoutDirection, .leftToRight)
  }
}

private struct AddressControl: NSViewRepresentable {
  let owner: LocationBar
  var editState: Binding<Bool>? = nil

  func makeCoordinator() -> Coordinator { Coordinator(owner) }
  func makeNSView(context: Context) -> NSStackView {
    let c = context.coordinator
    let field = NSTextField()
    field.isBezeled = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.usesSingleLineMode = true
    field.lineBreakMode = .byTruncatingMiddle
    field.font = .systemFont(ofSize: editState == nil ? 12 : 13)
    field.alphaValue = editState == nil ? 1 : 0
    field.baseWritingDirection = .leftToRight
    field.cell?.isScrollable = true
    field.isAutomaticTextCompletionEnabled = false
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    field.setAccessibilityLabel(tr("Address"))
    field.toolTip = tr("Address") + "  ⌘L · Tab"
    field.delegate = c
    c.field = field

    let button = NSButton(
      image: NSImage(
        systemSymbolName: "chevron.down", accessibilityDescription: tr("Folders History"))!,
      target: c, action: #selector(Coordinator.dropdown))
    button.isBordered = false
    button.imageScaling = .scaleProportionallyDown
    button.widthAnchor.constraint(equalToConstant: 22).isActive = true
    button.heightAnchor.constraint(equalToConstant: 21).isActive = true
    button.toolTip = tr("Folders History")
    c.button = button
    let stack = NSStackView(views: [field, button])
    stack.spacing = 0
    stack.alignment = .centerY
    stack.setVisibilityPriority(.mustHold, for: field)
    stack.setVisibilityPriority(.mustHold, for: button)
    return stack
  }

  func updateNSView(_ stack: NSStackView, context: Context) {
    let c = context.coordinator
    c.owner = owner
    c.editState = editState
    let panel = owner.panel
    c.field?.isEnabled = !panel.busy && !panel.loading
    c.button?.isEnabled = !panel.busy && !panel.loading
    if c.current != panel.address {
      c.current = panel.address
      c.field?.stringValue = panel.address
      c.field?.currentEditor()?.string = panel.address
    }
  }

  final class Coordinator: NSObject, NSTextFieldDelegate {
    var owner: LocationBar
    var current = ""
    var editState: Binding<Bool>?
    weak var field: NSTextField?
    weak var button: NSButton?
    private var panel: Panel { owner.panel }
    private var ready: Bool { !panel.busy && !panel.loading && panel.sheet == nil }
    private var completion: DispatchWorkItem?

    init(_ owner: LocationBar) {
      self.owner = owner
      super.init()
      NotificationCenter.default.addObserver(
        self, selector: #selector(focus(_:)), name: .focusLocation, object: nil)
    }

    deinit {
      completion?.cancel()
      NotificationCenter.default.removeObserver(self)
    }

    @objc func focus(_ note: Notification) {
      guard ready, let field, let window = field.window else { return }
      if let target = note.object as? Panel {
        guard target === panel else { return }
      } else if !owner.active {
        return
      }
      owner.activate()
      field.alphaValue = 1
      if window.makeFirstResponder(field) {
        field.selectText(nil)
        showEditor()
      } else if editState != nil {
        field.alphaValue = 0
      }
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
      owner.activate()
      showEditor()
    }

    private func showEditor() {
      field?.alphaValue = 1
      editState?.wrappedValue = true
    }

    private func showTrail() {
      if let editState {
        field?.alphaValue = 0
        editState.wrappedValue = false
      }
    }
    func controlTextDidChange(_ obj: Notification) { completion?.cancel() }
    func controlTextDidEndEditing(_ obj: Notification) {
      completion?.cancel()
      field?.stringValue = current
      showTrail()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool
    {
      guard !textView.hasMarkedText() else { return false }
      switch selector {
      case #selector(NSResponder.insertNewline(_:)):
        visit(textView.string)
      case #selector(NSResponder.cancelOperation(_:)):
        finish()
      case #selector(NSResponder.insertTab(_:)):
        if textView.string.isEmpty || textView.string == current {
          finish()
        } else {
          complete(textView.string)
        }
      case #selector(NSResponder.complete(_:)):
        complete(textView.string)
      case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
        dropdown()
      default: return false
      }
      return true
    }

    private func finish() {
      completion?.cancel()
      field?.currentEditor()?.string = current
      field?.stringValue = current
      if field?.currentEditor() != nil || editState == nil {
        field?.window?.selectNextKeyView(field)
      }
      showTrail()
    }

    private func path(_ text: String) -> String {
      if text.isEmpty { return "/" }
      if let fileURL = URL(string: text), fileURL.isFileURL,
        fileURL.host == nil || fileURL.host == "localhost"
      {
        return fileURL.standardizedFileURL.path
      }
      let expanded = (text as NSString).expandingTildeInPath
      let base = panel.inside ? panel.archive + "/" + panel.prefix : panel.directory
      let full =
        expanded.hasPrefix("/") ? expanded : (base as NSString).appendingPathComponent(expanded)
      return URL(fileURLWithPath: full, isDirectory: false).standardizedFileURL.path
    }

    private func visit(_ input: String) {
      guard ready else { return }
      owner.activate()
      finish()
      if input == ".." {
        panel.up()
        return
      }
      let full = path(input)
      if panel.inside {
        if full == panel.archive {
          panel.display("")
          return
        }
        if full.hasPrefix(panel.archive + "/") {
          let id = String(full.dropFirst(panel.archive.count + 1))
          if let entry = panel.items.first(where: { $0.id == id }) {
            panel.open(entry)
          } else if panel.items.contains(where: { $0.id.hasPrefix(id + "/") }) {
            panel.display(id + "/")
          } else {
            panel.message(tr("Path not found") + "\n" + full)
          }
          return
        }
      }
      panel.navigate(full)
    }

    private func item(
      _ menu: NSMenu, _ title: String, _ path: String, _ symbol: String,
      indent: Int = 0, completing: Bool = false
    ) {
      let entry = menu.addItem(
        withTitle: title, action: completing ? #selector(fill(_:)) : #selector(choose(_:)),
        keyEquivalent: "")
      entry.target = self
      entry.representedObject = path
      entry.indentationLevel = min(12, indent)
      entry.toolTip = path
      entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
    private func popup(_ menu: NSMenu) {
      guard ready, let field, let container = field.superview else { return }
      menu.font = .systemFont(ofSize: 12)
      menu.minimumWidth = container.bounds.width
      menu.popUp(
        positioning: nil, at: NSPoint(x: 0, y: container.isFlipped ? container.bounds.maxY : 0),
        in: container)
    }

    @objc func dropdown() {
      guard ready else { return }
      owner.activate()
      let menu = NSMenu()
      var prefix = "/"
      item(menu, "/", "/", "internaldrive")
      let parts = current.split(separator: "/")
      for (index, part) in parts.enumerated() {
        prefix = (prefix as NSString).appendingPathComponent(String(part))
        item(
          menu, String(part), prefix, prefix == panel.archive ? "archivebox" : "folder",
          indent: index + 1)
      }
      menu.addItem(.separator())
      let home = FileManager.default.homeDirectoryForCurrentUser
      item(menu, tr("Home"), home.path, "house")
      for (name, symbol) in [
        ("Desktop", "desktopcomputer"), ("Documents", "doc"), ("Downloads", "arrow.down.circle"),
      ] {
        item(menu, tr(name), home.appendingPathComponent(name).path, symbol)
      }
      item(menu, tr("Computer"), "/Volumes", "desktopcomputer")
      let volumes =
        FileManager.default.mountedVolumeURLs(
          includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
      for volume in volumes {
        let name = FileManager.default.displayName(atPath: volume.path)
        item(
          menu, name, volume.path, volume.path == "/" ? "internaldrive" : "externaldrive", indent: 1
        )
      }
      if let data = UserDefaults.standard.data(forKey: "favoriteSlots"),
        let slots = try? JSONDecoder().decode([Int: String].self, from: data), !slots.isEmpty
      {
        menu.addItem(.separator())
        for digit in slots.keys.sorted() {
          if let path = slots[digit] { item(menu, "\(digit)  \(path)", path, "star") }
        }
      }
      if !panel.history.isEmpty {
        menu.addItem(.separator())
        let title = NSMenuItem(title: tr("Folders History"), action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        for recent in panel.history { item(menu, recent, recent, "clock") }
      }
      popup(menu)
    }
    @objc private func choose(_ sender: NSMenuItem) {
      if let value = sender.representedObject as? String { visit(value) }
    }
    @objc private func fill(_ sender: NSMenuItem) {
      if let value = sender.representedObject as? String { replace(value) }
    }
    private func replace(_ value: String) {
      guard let field else { return }
      if field.currentEditor() == nil {
        field.alphaValue = 1
        field.window?.makeFirstResponder(field)
      }
      showEditor()
      field.stringValue = value
      field.currentEditor()?.string = value
      field.currentEditor()?.selectedRange = NSRange(location: value.utf16.count, length: 0)
    }

    private func complete(_ input: String) {
      guard ready else { return }
      completion?.cancel()
      let full = path(input)
      let end = input.hasSuffix("/") || input == "~"
      let dir = end ? full : (full as NSString).deletingLastPathComponent
      let fragment = end ? "" : (full as NSString).lastPathComponent
      let hidden = panel.hidden || fragment.hasPrefix(".")
      let archive = panel.archive
      let inArchive = !archive.isEmpty && (dir == archive || dir.hasPrefix(archive + "/"))
      let entries = inArchive ? panel.items : []
      let work = DispatchWorkItem { [weak self] in
        var suggestions = Set<String>()
        func add(_ name: String, _ folder: Bool) {
          guard name.lowercased().hasPrefix(fragment.lowercased()), hidden || !name.hasPrefix(".")
          else { return }
          let path = (dir as NSString).appendingPathComponent(name)
          suggestions.insert(folder ? path + "/" : path)
        }
        if inArchive {
          let pre = String(dir.dropFirst(archive.count + 1))
          let prefix = pre.isEmpty ? "" : pre + "/"
          for entry in entries where entry.id.hasPrefix(prefix) {
            let suffix = entry.id.dropFirst(prefix.count)
            if let name = suffix.split(separator: "/", maxSplits: 1).first {
              add(String(name), entry.folder || suffix.contains("/"))
            }
          }
        } else {
          let files =
            (try? FileManager.default.contentsOfDirectory(
              at: URL(fileURLWithPath: dir), includingPropertiesForKeys: [.isDirectoryKey],
              options: hidden ? [] : .skipsHiddenFiles)) ?? []
          for file in files
          where file.lastPathComponent.lowercased().hasPrefix(fragment.lowercased()) {
            let folder = (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if folder || archiveExtensions.contains(file.pathExtension.lowercased()) {
              add(file.lastPathComponent, folder)
            }
          }
        }
        let sorted = suggestions.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        DispatchQueue.main.async { [weak self] in
          guard let self, self.ready, self.field?.currentEditor()?.string == input else { return }
          if sorted.count == 1 {
            self.replace(sorted[0])
            return
          }
          if sorted.isEmpty {
            NSSound.beep()
            return
          }
          let menu = NSMenu()
          for value in sorted.prefix(100) {
            self.item(
              menu, (value as NSString).lastPathComponent, value,
              value.hasSuffix("/") ? "folder" : "doc", completing: true)
          }
          self.popup(menu)
        }
      }
      completion = work
      DispatchQueue.global(qos: .userInitiated).async(execute: work)
    }
  }
}
