import AppKit
import SwiftUI

enum EditorEncoding: String, CaseIterable {
  case utf8 = "UTF-8"
  case little = "UTF-16 LE"
  case big = "UTF-16 BE"
  case cyrillic = "Windows-1251"
  case western = "Windows-1252"
  var codec: String.Encoding {
    switch self {
    case .utf8: return .utf8
    case .little: return .utf16LittleEndian
    case .big: return .utf16BigEndian
    case .cyrillic: return .windowsCP1251
    case .western: return .windowsCP1252
    }
  }
  var signature: Data {
    switch self {
    case .utf8: return Data([0xef, 0xbb, 0xbf])
    case .little: return Data([0xff, 0xfe])
    case .big: return Data([0xfe, 0xff])
    default: return Data()
    }
  }
  static func detect(_ data: Data) -> EditorEncoding {
    for enc in [EditorEncoding.little, .big, .utf8] where data.starts(with: enc.signature) {
      return enc
    }
    return .utf8
  }
  func decode(_ data: Data) -> String? {
    guard let text = String(data: data, encoding: codec), !text.utf8.contains(0),
      text.data(using: codec, allowLossyConversion: false) == data
    else { return nil }
    return text
  }
  func encode(_ text: String) throws -> Data {
    guard let data = text.data(using: codec, allowLossyConversion: false),
      let recovered = decode(data), recovered.utf8.elementsEqual(text.utf8)
    else {
      throw EditorIssue.lossy
    }
    return data
  }
}

enum EditorIssue: LocalizedError {
  case lossy, changed, decode, range, missing
  var errorDescription: String? {
    switch self {
    case .lossy:
      return tr("The selected encoding cannot represent all characters. The file was not saved.")
    case .changed: return tr("The file changed on disk. Your edits have not been saved.")
    case .decode: return tr("Cannot display this page in the selected encoding.")
    case .range: return tr("Position outside the file.")
    case .missing: return tr("Text not found.")
    }
  }
}

struct EditorFile {
  static let maxText = 16 * 1024 * 1024
  static let pageSize = 4096
  static let chunk = 256 * 1024
  let url: URL
  let size: UInt64
  let original: Data?
  let text: String?
  let encoding: EditorEncoding
  let mark: Data
  var paged: Bool { size > Self.maxText }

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

  init(_ url: URL, as requested: EditorEncoding? = nil) throws {
    self.url = url
    let file = try Self.openRegular(url)
    defer { try? file.close() }
    size = try file.seekToEnd()
    try file.seek(toOffset: 0)
    let count = size > Self.maxText ? Self.chunk : Int(size)
    let data = try file.read(upToCount: count) ?? Data()
    guard data.count == count else { throw EditorIssue.changed }
    let enc = requested ?? EditorEncoding.detect(data)
    encoding = enc
    mark = data.starts(with: enc.signature) ? enc.signature : Data()
    original = size <= Self.maxText ? data : nil
    if size > Self.maxText {
      text = try? Self.window(file, offset: 0, size: size, encoding: enc, skip: mark.count)
    } else {
      text = enc.decode(Data(data.dropFirst(mark.count)))
    }
  }

  // Page boundaries move right to avoid splitting UTF-8 or UTF-16 surrogate pairs.
  static func window(
    _ file: FileHandle, offset: UInt64, size: UInt64, encoding: EditorEncoding, skip: Int
  ) throws -> String {
    func boundary(_ point: UInt64) throws -> UInt64 {
      if point >= size { return size }
      if point == 0 { return UInt64(skip) }
      try file.seek(toOffset: point)
      let sample = try file.read(upToCount: 4) ?? Data()
      switch encoding {
      case .utf8: return point + UInt64(sample.prefix(while: { $0 & 0xc0 == 0x80 }).count)
      case .little, .big:
        guard sample.count >= 2 else { return point }
        let high = sample[encoding == .little ? 1 : 0]
        return point + ((0xdc...0xdf).contains(high) ? 2 : 0)
      default: return point
      }
    }
    let first = try boundary(offset)
    let last = try boundary(offset + UInt64(chunk))
    guard last >= first else { throw EditorIssue.range }
    try file.seek(toOffset: first)
    let data = try file.read(upToCount: Int(last - first)) ?? Data()
    guard let value = encoding.decode(data) else { throw EditorIssue.decode }
    return value
  }

  func page(_ offset: UInt64) throws -> String {
    guard offset <= size else { throw EditorIssue.range }
    let file = try Self.openRegular(url)
    defer { try? file.close() }
    return try Self.window(file, offset: offset, size: size, encoding: encoding, skip: mark.count)
  }

  func save(_ value: String) throws {
    guard let original, text != nil else { throw CocoaError(.fileWriteNoPermission) }
    let output = try mark + encoding.encode(value)
    let file = try Self.openRegular(url)
    defer { try? file.close() }
    guard try file.seekToEnd() == original.count else { throw EditorIssue.changed }
    try file.seek(toOffset: 0)
    let current = try file.read(upToCount: original.count + 1) ?? Data()
    guard current == original else { throw EditorIssue.changed }
    try output.write(to: url, options: .atomic)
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

  static func find(_ query: String, in text: String, after cursor: Int, exact: Bool) throws
    -> NSRange
  {
    let source = text as NSString
    let pos = min(max(0, cursor), source.length)
    let flags: NSString.CompareOptions = exact ? [] : .caseInsensitive
    var range = source.range(
      of: query, options: flags, range: NSRange(location: pos, length: source.length - pos))
    if range.location == NSNotFound { range = source.range(of: query, options: flags) }
    guard !query.isEmpty, range.location != NSNotFound else { throw EditorIssue.missing }
    return range
  }
  static func line(_ number: Int, in text: String) throws -> NSRange {
    guard number > 0 else { throw EditorIssue.range }
    let source = text as NSString
    var pos = 0
    for _ in 1..<number {
      guard pos < source.length else { throw EditorIssue.range }
      let end = NSMaxRange(source.lineRange(for: NSRange(location: pos, length: 0)))
      if end == source.length && ![10, 13, 0x2028, 0x2029].contains(source.character(at: end - 1)) {
        throw EditorIssue.range
      }
      pos = end
    }
    return source.lineRange(for: NSRange(location: pos, length: 0))
  }
}

private final class EditorFocus {
  weak var view: NSTextView?
  func reveal(_ range: NSRange) {
    guard let view, NSMaxRange(range) <= (view.string as NSString).length else { return }
    view.window?.makeFirstResponder(view)
    view.setSelectedRange(range)
    view.scrollRangeToVisible(range)
  }
}
private struct EditorField: NSViewRepresentable {
  @AppStorage("macOS27Style") private var modern = false
  let focus: EditorFocus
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
    focus.view = view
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
    view.layoutManager?.allowsNonContiguousLayout = true
    view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
    view.textContainerInset = modern ? NSSize(width: 16, height: 14) : NSSize(width: 5, height: 7)
    if modern { scroll.borderType = .noBorder }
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
  @AppStorage("macOS27Style") private var modern = false
  let path: String
  let editable: Bool
  let onSave: () -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var mode
  @State private var document: EditorFile?
  @State private var focus = EditorFocus()
  @State private var value = ""
  @State private var hex = false
  @State private var offset: UInt64 = 0
  @State private var failure = ""
  @State private var confirm = false
  @State private var query = ""
  @State private var target = ""
  @State private var exact = false
  private enum Field { case query, target }
  @FocusState private var active: Field?
  private var writable: Bool {
    editable && !hex && document?.original != nil && document?.text != nil
  }
  private var dirty: Bool { writable && !value.utf8.elementsEqual((document?.text ?? "").utf8) }
  private var paginated: Bool { hex || document?.paged == true }
  private var stride: UInt64 { UInt64(hex ? EditorFile.pageSize : EditorFile.chunk) }
  private func close() { if dirty { confirm = true } else { dismiss() } }
  private func save() {
    guard let document, writable else { return }
    do {
      try document.save(value)
      onSave()
    } catch { failure = error.localizedDescription }
  }
  private func load(_ encoding: EditorEncoding? = nil) {
    guard !dirty else { return }
    do {
      let d = try EditorFile(URL(fileURLWithPath: path), as: encoding)
      if encoding != nil && d.text == nil { throw EditorIssue.decode }
      value = try d.text ?? d.hex(0)
      document = d
      offset = 0
      hex = d.text == nil
    } catch { failure = error.localizedDescription }
  }
  private func page(_ start: UInt64) {
    guard let d = document else { return }
    do {
      value = try hex ? d.hex(start) : d.page(start)
      offset = start
    } catch { failure = error.localizedDescription }
  }
  private func find() {
    let start = focus.view.map { NSMaxRange($0.selectedRange()) } ?? 0
    do { focus.reveal(try EditorFile.find(query, in: value, after: start, exact: exact)) } catch {
      failure = error.localizedDescription
    }
  }
  private func go() {
    do {
      let s = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if paginated {
        let n = s.hasPrefix("0x") ? UInt64(s.dropFirst(2), radix: 16) : UInt64(s)
        guard let n, let d = document, n < d.size else { throw EditorIssue.range }
        let base = n / stride * stride
        page(base)
        let relative = Int(n - base)
        let pos: Int
        if hex {
          pos = (relative / 16) * 80 + 14 + (relative % 16) * 3
        } else {
          var count = Int(base == 0 ? d.mark.count : 0)
          var index = 0
          for scalar in value.unicodeScalars {
            if count >= relative { break }
            switch d.encoding {
            case .utf8: count += scalar.utf8.count
            case .little, .big: count += scalar.utf16.count * 2
            default: count += 1
            }
            index += scalar.utf16.count
          }
          pos = index
        }
        DispatchQueue.main.async { focus.reveal(NSRange(location: pos, length: hex ? 2 : 0)) }
      } else {
        guard let n = Int(s) else { throw EditorIssue.range }
        focus.reveal(try EditorFile.line(n, in: value))
      }
    } catch { failure = error.localizedDescription }
  }
  private var classicToolbar: some View {
    HStack(spacing: 8) {
      Picker("", selection: Binding(get: { document?.encoding ?? .utf8 }, set: { load($0) })) {
        ForEach(EditorEncoding.allCases, id: \.self) { e in Text(e.rawValue).tag(e) }
      }.labelsHidden().frame(width: 142).disabled(dirty)
      Toggle("HEX", isOn: hexSelection).disabled(dirty)
      Divider()
      TextField(paginated ? tr("Find on page") : tr("Find"), text: $query).focused(
        $active, equals: .query
      ).onSubmit { find() }
      Toggle("Aa", isOn: $exact).help(tr("Match case"))
      Button(tr("Find Next"), action: find).keyboardShortcut("g").disabled(query.isEmpty)
      Divider()
      TextField(paginated ? tr("Byte offset") : tr("Line"), text: $target).focused(
        $active, equals: .target
      ).onSubmit { go() }.frame(width: 119)
      Button(tr("Go to"), action: go).disabled(target.isEmpty)
    }.textFieldStyle(.squareBorder).padding(.horizontal, 10).frame(height: 34)
      .background {
        Button("") { active = .query }.keyboardShortcut("f").opacity(0)
        Button("") { active = .target }.keyboardShortcut("g", modifiers: [.command, .option])
          .opacity(0)
      }
  }
  private var hexSelection: Binding<Bool> {
    Binding(
      get: { hex },
      set: { enabled in
        if enabled {
          guard !dirty, let d = document else { return }
          do {
            value = try d.hex(0)
            offset = 0
            hex = true
          } catch { failure = error.localizedDescription }
        } else {
          load(document?.encoding)
        }
      })
  }

  private var modernToolbar: some View {
    HStack(spacing: 10) {
      Picker("", selection: Binding(get: { document?.encoding ?? .utf8 }, set: { load($0) })) {
        ForEach(EditorEncoding.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.labelsHidden().frame(width: 145).disabled(dirty).accessibilityLabel(tr("Encoding"))
      Toggle("HEX", isOn: hexSelection).toggleStyle(.button).disabled(dirty)
      Divider().frame(height: 17)
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(paginated ? tr("Find on page") : tr("Find"), text: $query)
          .textFieldStyle(.plain).focused($active, equals: .query).onSubmit { find() }
        if !query.isEmpty {
          Button {
            query = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }
          .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(tr("Clear"))
        }
        Toggle("Aa", isOn: $exact).toggleStyle(.button).controlSize(.small).help(tr("Match case"))
          .accessibilityLabel(tr("Match case"))
        Button(action: find) { Image(systemName: "chevron.down") }
          .buttonStyle(.plain).disabled(query.isEmpty).keyboardShortcut("g")
          .accessibilityLabel(tr("Find Next")).help(tr("Find Next"))
      }.padding(.horizontal, 10).frame(height: 30)
        .background(.regularMaterial, in: Capsule()).overlay(Capsule().strokeBorder(.quaternary))
      TextField(paginated ? tr("Byte offset") : tr("Line"), text: $target)
        .textFieldStyle(.roundedBorder).focused($active, equals: .target)
        .onSubmit { go() }.frame(width: 110)
      Button(action: go) { Label(tr("Go to"), systemImage: "arrow.right.to.line") }.disabled(
        target.isEmpty)
    }.lineLimit(1).controlSize(.regular).background {
      Button("") { active = .query }.keyboardShortcut("f").opacity(0)
      Button("") { active = .target }.keyboardShortcut("g", modifiers: [.command, .option]).opacity(
        0)
    }
  }

  private var modernEditor: some View {
    VStack(spacing: 12) {
      HStack(spacing: 8) {
        EditorClose(action: close).frame(width: 14, height: 14).padding(.trailing, 4)
        Image(systemName: hex ? "doc.binary" : "doc.plaintext").foregroundStyle(.tint)
        Text(URL(fileURLWithPath: path).lastPathComponent)
          .font(.headline).lineLimit(1).truncationMode(.middle)
        if dirty {
          Circle().fill(.tint).frame(width: 7, height: 7).accessibilityLabel(tr("Modified"))
        }
        Spacer()
        Text(writable ? tr("Edit File") : tr("View File")).font(.subheadline).foregroundStyle(
          .secondary)
      }.padding(.horizontal, 4)
      modernToolbar
      EditorField(focus: focus, value: $value, writable: writable)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.quaternary))
      footer
    }.padding(18).font(.body).frame(width: 855, height: 550)
      .background(.regularMaterial)
  }

  private var footer: some View {
    HStack {
      if let d = document {
        Text(d.size.formatted() + " B")
        if !d.mark.isEmpty { Text("BOM") }
        if paginated {
          Divider()
          Button("◀") { page(offset - stride) }.disabled(offset == 0)
          Text(String(format: "0x%08llX", offset))
          Text("/ " + String(format: "0x%08llX", d.size))
          Button("▶") { page(offset + stride) }.disabled(offset + stride >= d.size)
        }
        if !writable { Text(tr("Read-only")) }
      }
      Spacer()
      if writable { Button(tr("Save"), action: save).keyboardShortcut("s").disabled(!dirty) }
      Button(tr("Close"), action: close).keyboardShortcut(.cancelAction)
    }.padding(.horizontal, modern ? 3 : 10).frame(height: modern ? 28 : 36)
  }
  private var classicEditor: some View {
    VStack(spacing: 0) {
      ZStack(alignment: .leading) {
        Text(
          (dirty ? "* " : "") + URL(fileURLWithPath: path).lastPathComponent + " — "
            + (writable ? tr("Edit File") : tr("View File"))
        )
        .lineLimit(1).truncationMode(.middle).padding(.horizontal, 42).frame(maxWidth: .infinity)
        EditorClose(action: close).frame(width: 14, height: 14).padding(.leading, 12)
      }.frame(height: 30)
      Divider()
      classicToolbar
      EditorField(focus: focus, value: $value, writable: writable)
        .overlay(Rectangle().strokeBorder(.gray.opacity(0.65)).allowsHitTesting(false))
      footer
    }
    .font(.system(size: 12)).frame(width: 825, height: 530)
    .background(Color(white: mode == .dark ? 0.165 : 0.941))
  }
  var body: some View {
    Group {
      if modern { modernEditor } else { classicEditor }
    }
    .interactiveDismissDisabled(dirty)
    .onAppear { if document == nil { load() } }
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
