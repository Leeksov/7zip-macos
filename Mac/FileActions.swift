import AppKit
import Darwin

/// Keep metadata operations tied to the selected inode while a dialog is open.
private final class FileMetadata {
  static let commentKey = "com.apple.metadata:kMDItemFinderComment"
  private let descriptor: Int32

  init(_ path: String) throws {
    let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
    guard fd >= 0 else { throw Self.failure() }
    descriptor = fd
  }

  deinit { close(descriptor) }

  private static func failure() -> NSError {
    NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
  }

  func names() throws -> [String] {
    let size = flistxattr(descriptor, nil, 0, 0)
    guard size >= 0 else { throw Self.failure() }
    guard size > 0 else { return [] }
    var data = [CChar](repeating: 0, count: size)
    let count = flistxattr(descriptor, &data, size, 0)
    guard count >= 0 else { throw Self.failure() }
    return data.prefix(count).split(separator: 0)
      .compactMap { String(bytes: $0.map { UInt8(bitPattern: $0) }, encoding: .utf8) }
      .sorted()
  }

  func read(_ name: String) throws -> Data? {
    let size = fgetxattr(descriptor, name, nil, 0, 0, 0)
    if size < 0 && errno == ENOATTR { return nil }
    guard size >= 0 else { throw Self.failure() }
    // Resource forks can be much larger than ordinary attributes.
    guard size <= 64 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
    guard size > 0 else { return Data() }
    var data = Data(count: size)
    let count = data.withUnsafeMutableBytes {
      fgetxattr(descriptor, name, $0.baseAddress, size, 0, 0)
    }
    guard count >= 0 else { throw Self.failure() }
    data.count = count
    return data
  }

  static func commentText(_ data: Data?) throws -> String {
    guard let data else { return "" }
    guard let text = try PropertyListSerialization.propertyList(from: data, format: nil) as? String
    else { throw CocoaError(.fileReadCorruptFile) }
    return text
  }

  func saveComment(_ text: String, previous: Data?) throws {
    let key = Self.commentKey
    guard try read(key) == previous else { throw CocoaError(.fileWriteFileExists) }
    if text.isEmpty {
      if previous != nil && fremovexattr(descriptor, key, 0) != 0 { throw Self.failure() }
      return
    }
    let bytes = try PropertyListSerialization.data(
      fromPropertyList: text, format: .binary, options: 0)
    let result = bytes.withUnsafeBytes {
      fsetxattr(
        descriptor, key, $0.baseAddress, $0.count, 0, previous == nil ? XATTR_CREATE : XATTR_REPLACE
      )
    }
    guard result == 0 else { throw Self.failure() }
  }

  static func preview(_ data: Data) -> String {
    let prefix = data.prefix(2048)
    if data.isEmpty { return tr("Empty") }
    if data.count <= 2048,
      let object = try? PropertyListSerialization.propertyList(from: data, format: nil)
    {
      return String(describing: object)
    }
    if let text = String(data: prefix, encoding: .utf8), !text.contains("\0") { return text }
    return stride(from: 0, to: prefix.count, by: 16).map { offset in
      prefix[offset..<min(offset + 16, prefix.count)].map { String(format: "%02X", $0) }
        .joined(separator: " ")
    }.joined(separator: "\n")
  }
}

enum FileComparison {
  static func run(_ process: Process, paths: [String]) throws -> String {
    for path in paths {
      guard try fm.attributesOfItem(atPath: path)[.type] as? FileAttributeType == .typeRegular
      else { throw CocoaError(.fileReadUnsupportedScheme) }
    }
    let pipe = Pipe()
    process.executableURL = url("/usr/bin/diff")
    process.arguments = ["-u", "--"] + paths
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let input = pipe.fileHandleForReading
    let limit = 256 * 1024
    var data = Data()
    defer {
      try? input.close()
      if process.isRunning { process.terminate() }
      process.waitUntilExit()
    }
    while data.count <= limit, let block = try input.read(upToCount: 16384), !block.isEmpty {
      data.append(block)
    }
    if data.count > limit {
      return String(decoding: data.prefix(limit), as: UTF8.self) + "\n" + tr("Output truncated.")
    }
    process.waitUntilExit()
    if process.terminationStatus == 0 { return tr("Files are identical.") }
    return String(decoding: data, as: UTF8.self)
  }
}

extension Panel {
  func createLink() {
    guard !inside, !busy, selection.count == 1, let item = selected.first else { return }
    let dialog = NSAlert()
    dialog.messageText = tr("Create Link")
    dialog.informativeText = item.id
    dialog.addButton(withTitle: tr("Create"))
    dialog.addButton(withTitle: tr("Cancel"))
    let linkType = NSPopUpButton()
    linkType.addItem(withTitle: tr("Symbolic link"))
    if !item.folder { linkType.addItem(withTitle: tr("Hard link")) }
    let field = NSTextField(string: item.id + ".link")
    let stack = NSStackView(views: [linkType, field])
    stack.orientation = .vertical
    stack.alignment = .leading
    field.widthAnchor.constraint(equalToConstant: 400).isActive = true
    stack.frame.size = stack.fittingSize
    dialog.accessoryView = stack
    dialog.window.initialFirstResponder = field
    guard dialog.runModal() == .alertFirstButtonReturn else { return }
    let path = (field.stringValue as NSString).expandingTildeInPath
    guard !path.isEmpty else { return }
    let target = path.hasPrefix("/") ? path : child(directory, path)
    // POSIX link() never recursively duplicates directory contents.
    let result =
      linkType.indexOfSelectedItem == 0 ? symlink(item.id, target) : link(item.id, target)
    guard result == 0 else {
      message(String(cString: strerror(errno)))
      return
    }
    changed()
  }

  func attributes() {
    guard !inside, !busy, selection.count == 1, let item = selected.first else { return }
    do {
      let file = try FileMetadata(item.id)
      let names = try file.names()
      guard !names.isEmpty else {
        message(tr("No extended attributes."))
        return
      }
      let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 400, height: 28))
      picker.addItems(withTitles: names)
      let dialog = NSAlert()
      dialog.messageText = tr("Extended Attributes")
      dialog.informativeText = item.id
      dialog.accessoryView = picker
      dialog.addButton(withTitle: tr("View"))
      dialog.addButton(withTitle: tr("Export…"))
      dialog.addButton(withTitle: tr("Cancel"))
      let answer = dialog.runModal()
      guard answer == .alertFirstButtonReturn || answer == .alertSecondButtonReturn,
        let key = picker.titleOfSelectedItem, let data = try file.read(key)
      else { return }
      if answer == .alertFirstButtonReturn {
        show(
          item.id + "\n" + key + " · " + String(data.count) + " B\n\n" + FileMetadata.preview(data))
      } else {
        let save = NSSavePanel()
        save.nameFieldStringValue = url(item.id).lastPathComponent + ".xattr"
        guard save.runModal() == .OK, let target = save.url else { return }
        try data.write(to: target, options: .withoutOverwriting)
        changed()
      }
    } catch { message(error.localizedDescription) }
  }

  func comment() {
    guard !inside, !busy, selection.count == 1, let item = selected.first else { return }
    do {
      let file = try FileMetadata(item.id)
      let previous = try file.read(FileMetadata.commentKey)
      let original = try FileMetadata.commentText(previous)
      let dialog = NSAlert()
      dialog.messageText = tr("Comment")
      dialog.informativeText = item.id
      dialog.addButton(withTitle: tr("Save"))
      dialog.addButton(withTitle: tr("Cancel"))
      let scroll = NSTextView.scrollableTextView()
      scroll.frame.size = NSSize(width: 400, height: 120)
      guard let view = scroll.documentView as? NSTextView else { return }
      view.isRichText = false
      view.allowsUndo = true
      view.string = original
      dialog.accessoryView = scroll
      dialog.window.initialFirstResponder = view
      guard dialog.runModal() == .alertFirstButtonReturn, view.string != original else { return }
      try file.saveComment(view.string, previous: previous)
      NSWorkspace.shared.noteFileSystemChanged(item.id)
      changed()
    } catch { message(error.localizedDescription) }
  }

  func compareFiles() {
    guard !inside, !busy, (1...2).contains(selection.count),
      let window = NSApp.keyWindow
    else { return }
    var paths = selected.map(\.id)
    if paths.count == 1 {
      let chooser = NSOpenPanel()
      chooser.title = tr("Select a second file")
      chooser.directoryURL = url(otherDirectory?() ?? directory)
      guard chooser.runModal() == .OK, let second = chooser.url else { return }
      paths.append(second.path)
    }
    guard paths.count == 2 else { return }
    comparePaths(paths, window: window)
  }

  func comparePaths(_ paths: [String], window: NSWindow) {
    guard paths.count == 2 else { return }
    if ToolPreferences.open("diff", paths: paths) { return }
    let process = Process()
    let dialog = NSAlert()
    dialog.messageText = tr("Comparing files…")
    dialog.informativeText = paths.joined(separator: "\n")
    dialog.addButton(withTitle: tr("Cancel"))
    var completed: Result<String, Error>?
    dialog.beginSheetModal(for: window) { answer in
      guard answer == .OK, let completed else {
        if process.isRunning { process.terminate() }
        return
      }
      switch completed {
      case .success(let output): self.show(output)
      case .failure(let error): self.message(error.localizedDescription)
      }
    }
    DispatchQueue.global(qos: .userInitiated).async { [paths] in
      let result = Result { try FileComparison.run(process, paths: paths) }
      DispatchQueue.main.async {
        guard dialog.window.sheetParent === window else { return }
        completed = result
        window.endSheet(dialog.window, returnCode: .OK)
      }
    }
  }
}
