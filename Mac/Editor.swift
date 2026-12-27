import AppKit
import SwiftUI

// Read a bounded amount even if the file is growing during the read.
struct EditorFile {
  static let maxText = 2 * 1024 * 1024
  static let pageSize = 4096
  let url: URL
  let size: UInt64
  let original: Data?
  let text: String?

  private static func openRegular(_ url: URL) throws -> FileHandle {
    let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var st = stat()
    guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG else {
      throw CocoaError(.fileReadUnsupportedScheme)
    }
    return h
  }

  init(_ url: URL) throws {
    self.url = url
    let file = try Self.openRegular(url)
    defer { try? file.close() }
    size = try file.seekToEnd()
    if size <= Self.maxText {
      try file.seek(toOffset: 0)
      let data = try file.read(upToCount: Self.maxText + 1) ?? Data()
      if data.count == size, !data.contains(0), let string = String(data: data, encoding: .utf8) {
        original = data
        text = string
        return
      }
    }
    original = nil
    text = nil
  }

  func save(_ value: String) throws {
    guard let original else { throw CocoaError(.fileWriteNoPermission) }
    let file = try Self.openRegular(url)
    defer { try? file.close() }
    guard try file.seekToEnd() == original.count else { throw CocoaError(.fileWriteFileExists) }
    try file.seek(toOffset: 0)
    let current = try file.read(upToCount: original.count + 1) ?? Data()
    guard current == original else { throw CocoaError(.fileWriteFileExists) }
    try Data(value.utf8).write(to: url, options: .atomic)
  }

  func hex(_ offset: UInt64) throws -> String {
    let file = try Self.openRegular(url)
    defer { try? file.close() }
    try file.seek(toOffset: offset)
    let data = try file.read(upToCount: Self.pageSize) ?? Data()
    var lines = [String]()
    let digits = Array("0123456789ABCDEF".utf8)
    for i in stride(from: 0, to: data.count, by: 16) {
      var bytes = [UInt8]()
      var ascii = [UInt8]()
      for byte in data[i..<min(i + 16, data.count)] {
        bytes += [digits[Int(byte >> 4)], digits[Int(byte & 15)], 32]
        ascii.append((32...126).contains(byte) ? byte : 46)
      }
      bytes += Array(repeating: 32, count: 48 - bytes.count)
      lines.append(
        String(format: "%012llX  ", offset + UInt64(i))
          + String(decoding: bytes + [32] + ascii, as: UTF8.self))
    }
    return lines.joined(separator: "\n")
  }
}

private struct EditorField: NSViewRepresentable {
  @Binding var value: String
  let writable: Bool
  final class Delegate: NSObject, NSTextViewDelegate {
    var field: EditorField
    init(_ field: EditorField) { self.field = field }
    func textDidChange(_ notification: Notification) {
      if let editor = notification.object as? NSTextView { field.value = editor.string }
    }
  }
  func makeCoordinator() -> Delegate { Delegate(self) }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    guard let view = scroll.documentView as? NSTextView else { return scroll }
    view.delegate = context.coordinator
    view.isRichText = false
    view.isEditable = writable
    view.isSelectable = true
    view.allowsUndo = writable
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.isAutomaticSpellingCorrectionEnabled = false
    view.isContinuousSpellCheckingEnabled = false
    view.isAutomaticLinkDetectionEnabled = false
    view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
    view.textContainerInset = NSSize(width: 5, height: 7)
    view.isHorizontallyResizable = true
    view.textContainer?.widthTracksTextView = false
    view.textContainer?.containerSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    scroll.hasHorizontalScroller = true
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.field = self
    guard let view = scroll.documentView as? NSTextView else { return }
    view.isEditable = writable
    if view.string.utf8.elementsEqual(value.utf8) { return }
    view.string = value
    view.scrollToBeginningOfDocument(nil)
  }
}

private struct EditorClose: NSViewRepresentable {
  let action: () -> Void
  class Handler: NSObject {
    var action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func close() { action() }
  }
  func makeCoordinator() -> Handler { Handler(action) }
  func makeNSView(context: Context) -> NSButton {
    let button = NSWindow.standardWindowButton(.closeButton, for: [.titled, .closable])!
    button.target = context.coordinator
    button.action = #selector(Handler.close)
    button.setAccessibilityLabel(tr("Close"))
    return button
  }
  func updateNSView(_ view: NSButton, context: Context) { context.coordinator.action = action }
}

struct Editor: View {
  let path: String
  let editable: Bool
  let onSave: () -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var mode
  @State private var document: EditorFile?
  @State private var value = ""
  @State private var offset: UInt64 = 0
  @State private var failure = ""
  @State private var confirm = false
  private var writable: Bool { editable && document?.text != nil }
  private var dirty: Bool { writable && !value.utf8.elementsEqual((document?.text ?? "").utf8) }
  private func close() { if dirty { confirm = true } else { dismiss() } }
  private func save() {
    guard let document, writable else { return }
    do {
      try document.save(value)
      onSave()
    } catch { failure = error.localizedDescription }
  }
  private func page(_ start: UInt64) {
    do {
      value = try document?.hex(start) ?? ""
      offset = start
    } catch { failure = error.localizedDescription }
  }
  var body: some View {
    VStack(spacing: 0) {
      ZStack(alignment: .leading) {
        Text(
          URL(fileURLWithPath: path).lastPathComponent + " — "
            + (writable ? tr("Edit File") : tr("View File"))
        )
        .lineLimit(1).truncationMode(.middle).padding(.horizontal, 42).frame(maxWidth: .infinity)
        EditorClose(action: close).frame(width: 14, height: 14).padding(.leading, 12)
      }.frame(height: 32)
      EditorField(value: $value, writable: writable)
        .overlay(Rectangle().strokeBorder(.gray.opacity(0.65)).allowsHitTesting(false))
      HStack {
        if let document {
          Text(document.text == nil ? "HEX" : "UTF-8")
          Divider()
          Text(document.size.formatted() + " B")
          if document.text == nil {
            Divider()
            Button("◀") { page(offset - UInt64(EditorFile.pageSize)) }.disabled(offset == 0)
            Text(String(format: "0x%08llX", offset))
            Button("▶") { page(offset + UInt64(EditorFile.pageSize)) }.disabled(
              offset + UInt64(EditorFile.pageSize) >= document.size)
            Text(tr("Read-only"))
          }
        }
        Spacer()
        if writable { Button(tr("Save"), action: save).keyboardShortcut("s").disabled(!dirty) }
        Button(tr("Close"), action: close).keyboardShortcut(.cancelAction)
      }.padding(.horizontal, 10).frame(height: 38)
    }
    .font(.system(size: 12)).frame(width: 805, height: 505)
    .background(Color(white: mode == .dark ? 0.165 : 0.941))
    .interactiveDismissDisabled(dirty)
    .onAppear {
      do {
        let item = try EditorFile(URL(fileURLWithPath: path))
        document = item
        value = try item.text ?? item.hex(0)
      } catch { failure = error.localizedDescription }
    }
    .alert(tr("Save changes?"), isPresented: $confirm) {
      Button(tr("Save"), action: save)
      Button(tr("No"), role: .destructive) { dismiss() }
      Button(tr("Cancel"), role: .cancel) {}
    }
    .alert(
      failure, isPresented: Binding(get: { !failure.isEmpty }, set: { if !$0 { failure = "" } })
    ) {
      Button("OK") { failure = "" }
    }
  }
}
