import AppKit
import CoreServices
import SwiftUI
import UniformTypeIdentifiers

/// Shared by the details table and the three icon layouts. The cache is bounded
/// because an archive can contain many thousands of unique file extensions.
@MainActor
enum ListingIcons {
  private static let files: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.countLimit = 256
    return cache
  }()

  static func file(_ name: String) -> NSImage {
    let ext = (name as NSString).pathExtension.lowercased()
    if let cached = files.object(forKey: ext as NSString) { return cached }
    let type = UTType(filenameExtension: ext) ?? .data
    let icon = NSWorkspace.shared.icon(for: type)
    files.setObject(icon, forKey: ext as NSString)
    return icon
  }

  static let systemFolder = NSWorkspace.shared.icon(for: .folder)
  static let up =
    NSImage(systemSymbolName: "arrow.turn.up.left", accessibilityDescription: nil)?
    .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold)) ?? systemFolder

  static func modernIcon(_ entry: Entry?, realIcons: Bool) -> NSImage {
    guard let entry else { return up }
    if entry.folder { return systemFolder }
    return file(realIcons ? entry.name : "")
  }

  static let folder = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { _ in
    NSColor(srgbRed: 0.90, green: 0.62, blue: 0.12, alpha: 1).setFill()
    NSRect(x: 1, y: 2, width: 6, height: 2).fill()
    NSRect(x: 1, y: 3, width: 14, height: 11).fill()
    NSColor(srgbRed: 1, green: 0.92, blue: 0.68, alpha: 1).setFill()
    NSRect(x: 2, y: 4, width: 12, height: 2).fill()
    NSColor(srgbRed: 1, green: 0.81, blue: 0.31, alpha: 1).setFill()
    NSRect(x: 1, y: 6, width: 14, height: 7).fill()
    return true
  }
}

/// Keep local paths and archive member identifiers strictly separated.
/// File promises are written by the host only when a receiving app requests data.
@MainActor
enum ListingDrag {
  typealias Promise = (Entry) -> NSPasteboardWriting?
  typealias Destination = ([URL], Entry?) -> Bool

  static func writer(_ item: Entry, archive: Bool, promise: Promise?) -> NSPasteboardWriting? {
    if archive { return promise?(item) }
    guard item.id.hasPrefix("/") else { return nil }
    return NSURL(fileURLWithPath: item.id, isDirectory: item.folder)
  }

  static func selected(_ item: Entry, among ordered: [Entry], ids: Set<String>) -> [Entry] {
    guard ids.count > 1, ids.contains(item.id) else { return [item] }
    let all = ordered.filter { ids.contains($0.id) }
    // Flat view can include both a folder and its descendants.
    let parents = Set(all.filter(\.folder).map(\.id))
    guard !parents.isEmpty else { return all }
    return all.filter { file in
      !file.id.indices.contains { file.id[$0] == "/" && parents.contains(String(file.id[..<$0])) }
    }
  }

  static func files(_ board: NSPasteboard) -> [URL]? {
    guard let items = board.pasteboardItems, !items.isEmpty else { return nil }
    var paths = [URL]()
    for item in items {
      guard let string = item.string(forType: .fileURL), let path = URL(string: string),
        path.isFileURL, ["", "localhost"].contains(path.host ?? ""), path.path.hasPrefix("/"),
        !path.path.utf8.contains(0), path.path != "/"
      else { return nil }
      paths.append(path)
    }
    return paths
  }
}

/// A single lookup obtains both date fields or both immediate child counts.
/// Missing values are distinct from an empty directory or the Unix epoch.
struct ListingMetadata: Sendable {
  var created: Date?
  var accessed: Date?
  var createdNS: Int?
  var accessedNS: Int?
  var comment: String?
  var files: Int?
  var folders: Int?

  static func group(_ key: String) -> String? {
    switch key {
    case "created", "accessed": return "dates"
    case "files", "folders": return "counts"
    case "comment": return "comment"
    default: return nil
    }
  }

  static func read(_ path: String, group: String) throws -> Self {
    guard path.hasPrefix("/") else { return Self() }
    let url = URL(fileURLWithPath: path)
    switch group {
    case "dates":
      var attrs = stat()
      guard lstat(path, &attrs) == 0 else { return Self() }
      return Self(
        created: Date(timeIntervalSince1970: Double(attrs.st_birthtimespec.tv_sec)),
        accessed: Date(timeIntervalSince1970: Double(attrs.st_atimespec.tv_sec)),
        createdNS: attrs.st_birthtimespec.tv_nsec, accessedNS: attrs.st_atimespec.tv_nsec)
    case "comment":
      if let comment = Sidecar.comment(for: path) { return Self(comment: comment) }
      guard let item = MDItemCreate(nil, path as CFString),
        let comment = MDItemCopyAttribute(item, kMDItemFinderComment) as? String,
        !comment.isEmpty
      else { return Self() }
      return Self(comment: comment)
    case "counts":
      var failed = false
      guard
        let children = FileManager.default.enumerator(
          at: url, includingPropertiesForKeys: [.isDirectoryKey],
          options: [.skipsSubdirectoryDescendants],
          errorHandler: { _, _ in
            failed = true
            return false
          })
      else { return Self() }
      var files = 0
      var folders = 0
      for case let child as URL in children {
        try Task.checkCancellation()
        guard let directory = try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory
        else { return Self() }
        if directory { folders += 1 } else { files += 1 }
      }
      return failed ? Self() : Self(files: files, folders: folders)
    default: return Self()
    }
  }

  /// Return nil on ties so the caller can use the normal natural-name ordering.
  func precedes(_ other: Self, key: String, ascending: Bool) -> Bool? {
    func less<T: Comparable>(_ lhs: T?, _ rhs: T?) -> Bool? {
      if lhs == rhs { return nil }
      guard let lhs else { return false }
      guard let rhs else { return true }
      return ascending ? lhs < rhs : lhs > rhs
    }
    switch key {
    case "created": return less(created, other.created) ?? less(createdNS, other.createdNS)
    case "accessed": return less(accessed, other.accessed) ?? less(accessedNS, other.accessedNS)
    case "files": return less(files, other.files)
    case "folders": return less(folders, other.folders)
    case "comment":
      guard let comment, let rhs = other.comment else { return less(comment, other.comment) }
      let result = comment.localizedStandardCompare(rhs)
      if result == .orderedSame { return nil }
      return ascending ? result == .orderedAscending : result == .orderedDescending
    default: return nil
    }
  }
}

/// Only recognized property names get columns. In particular a crafted string
/// in a member name cannot add arbitrary cells to a table or preference keys.
enum ArchiveColumns {
  static let prefix = "archive."
  static let fields = [
    "Encrypted", "Method", "Block", "Created", "Accessed", "Comment", "Host OS", "Version",
    "Characteristics", "Offset", "Volume Index", "Solid", "Dictionary Size", "Headers Size",
    "Physical Size", "Virtual Size", "Virtual Address", "CPU", "User", "Group", "Mode",
    "Symbolic Link", "Hard Link", "Links", "Stream ID", "ID", "SHA-1", "SHA-256", "Type",
    "Extension", "Code Page", "Cluster Size", "File System", "Short Name", "Change Time",
    "Alternate Stream", "Position", "Unpack Size", "Last Access", "Volumes", "Flags", "Checksum",
  ]
  static let numbers: Set<String> = [
    "Offset", "Block", "Volume Index", "Version", "Dictionary Size", "Headers Size",
    "Physical Size",
    "Virtual Size", "Virtual Address", "Links", "Stream ID", "ID", "Code Page", "Cluster Size",
    "Unpack Size", "Position", "Volumes",
  ]
  static let dates: Set<String> = ["Created", "Accessed", "Change Time", "Last Access"]
  static func width(_ field: String) -> CGFloat {
    if dates.contains(field) { return 162 }
    if ["Encrypted", "Block", "Version", "Solid"].contains(field) { return 83 }
    return 125
  }
  static func key(_ sort: String) -> String? {
    guard sort.hasPrefix(prefix) else { return nil }
    return String(sort.dropFirst(prefix.count))
  }
}

struct ListingOrder: Equatable, Sendable {
  var key: String = "name"
  var ascending = true

  var metadataGroup: String? { ListingMetadata.group(key) }

  static func property(_ preference: String, archive: Bool = false) -> String {
    if !archive && preference.hasPrefix(ArchiveColumns.prefix) { return "name" }
    if archive && ListingMetadata.group(preference) != nil { return "name" }
    switch preference {
    case "type": return "extension"
    case "none": return "unsorted"
    default: return preference
    }
  }

  static func shortcut(_ function: Int) -> String? {
    switch function {
    case 3: return "name"
    case 4: return "extension"
    case 5: return "modified"
    case 6: return "size"
    case 7: return "unsorted"
    default: return nil
    }
  }

  /// Keep folders together regardless of the direction used for the selected property.
  func sorted(_ rows: [Entry], metadata: [String: ListingMetadata] = [:]) throws -> [Entry] {
    guard key != "unsorted" else { return rows }
    let field = ArchiveColumns.key(key)
    let numeric = field.map(ArchiveColumns.numbers.contains) ?? false
    var comparisons = 0
    var extensions = [String: String]()
    if key == "extension" {
      for row in rows {
        extensions[row.id] = (row.name as NSString).pathExtension.lowercased()
      }
    }
    return try rows.sorted { a, b in
      comparisons += 1
      if comparisons % 1024 == 0 { try Task.checkCancellation() }
      if a.folder != b.folder { return a.folder }
      if !metadata.isEmpty,
        let result = (metadata[a.id] ?? ListingMetadata()).precedes(
          metadata[b.id] ?? ListingMetadata(), key: key, ascending: ascending)
      {
        return result
      }
      let x = ascending ? a : b
      let y = ascending ? b : a
      if let field {
        let lhs = x.metadata[field] ?? ""
        let rhs = y.metadata[field] ?? ""
        if lhs != rhs {
          if lhs.isEmpty || rhs.isEmpty { return ascending ? !lhs.isEmpty : lhs.isEmpty }
          if numeric, let l = UInt64(lhs), let r = UInt64(rhs), l != r { return l < r }
          let cmp = lhs.localizedStandardCompare(rhs)
          if cmp != .orderedSame { return cmp == .orderedAscending }
        }
      }
      switch key {
      case "size" where x.size != y.size: return x.size < y.size
      case "packed" where x.packed != y.packed: return x.packed < y.packed
      case "modified":
        let lhs = x.metadata["Modified"] ?? x.modified
        let rhs = y.metadata["Modified"] ?? y.modified
        if lhs != rhs { return lhs < rhs }
        return x.name.localizedStandardCompare(y.name) == .orderedAscending
      case "attributes" where x.attributes != y.attributes: return x.attributes < y.attributes
      case "crc" where x.crc != y.crc: return x.crc < y.crc
      case "extension" where extensions[x.id] != extensions[y.id]:
        return (extensions[x.id] ?? "") < (extensions[y.id] ?? "")
      default: return x.name.localizedStandardCompare(y.name) == .orderedAscending
      }
    }
  }

  /// Cancel superseded work when changing folders or clicking consecutive columns.
  func backgroundSort(_ rows: [Entry], cached: [String: ListingMetadata] = [:]) async
    -> (rows: [Entry], metadata: [String: ListingMetadata])?
  {
    let work = Task.detached(priority: .userInitiated) {
      var values = cached
      if let group = metadataGroup {
        for entry in rows {
          try Task.checkCancellation()
          if group == "counts" && (!entry.folder || entry.attributes.contains("L")) { continue }
          if values[entry.id] == nil {
            values[entry.id] = try autoreleasepool {
              try ListingMetadata.read(entry.id, group: group)
            }
          }
        }
      }
      return (try sorted(rows, metadata: values), values)
    }
    return await withTaskCancellationHandler {
      let result = try? await work.value
      return Task.isCancelled ? nil : result
    } onCancel: {
      work.cancel()
    }
  }
}

/// The synthetic ".." row is deliberately absent from the model and all file operations.
struct Listing: NSViewRepresentable {
  let rows: [Entry]
  @Binding var selection: Set<String>
  let archive: Bool
  let open: (Entry) -> Void
  let up: () -> Void
  let remove: () -> Void
  let activate: () -> Void
  var promise: ListingDrag.Promise? = nil
  var dropInto: ListingDrag.Destination? = nil
  var paneWidth: CGFloat = 0

  /// Respect an explicit choice from the header menu. In the automatic
  /// layout, give the filename priority over optional archive metadata.
  private func initiallyVisible(_ key: String) -> Bool {
    guard modern && paneWidth > 0 else { return key != "accessed" }
    if let field = ArchiveColumns.key(key) {
      switch field {
      case "Method": return paneWidth >= 815
      case "Encrypted": return paneWidth >= 930
      default: return false
      }
    }
    switch key {
    case "size": return true
    case "modified": return paneWidth >= 480
    case "packed": return paneWidth >= 600
    case "crc": return paneWidth >= 700
    case "attributes": return paneWidth >= (archive ? 1040 : 630)
    case "created": return paneWidth >= 780
    case "folders": return paneWidth >= 880
    case "files": return paneWidth >= 960
    case "comment": return paneWidth >= 1120
    default: return false
    }
  }

  @AppStorage("macOS27Style") private var modern = false
  @AppStorage("showParent") private var showParent = true
  @AppStorage("realIcons") private var realIcons = true
  @AppStorage("fullRow") private var fullRow = true
  @AppStorage("gridLines") private var gridLines = false
  @AppStorage("singleClick") private var singleClick = false
  @AppStorage("alternativeSelection") private var alternativeSelection = false
  @AppStorage("sortKey") private var sortKey = "name"
  @AppStorage("timeUTC") private var timeUTC = false
  @AppStorage("timeFormat") private var timeFormat = "second"

  private static let extras = ["created", "comment", "folders", "files", "accessed"]
  private static let columns: [(key: String, title: String, width: CGFloat)] = [
    ("name", "Name", 310), ("size", "Size", 103), ("packed", "Packed Size", 103),
    ("modified", "Modified", 154), ("attributes", "Attributes", 85), ("crc", "CRC", 82),
    ("created", "Created", 154), ("comment", "Comment", 135), ("folders", "Folders", 72),
    ("files", "Files", 72), ("accessed", "Accessed", 154),
  ]

  private func storedWidth(_ key: String, default fallback: CGFloat) -> CGFloat {
    let saved = UserDefaults.standard.double(forKey: "columnWidth." + key)
    return saved >= 46 && saved <= 8192 ? CGFloat(saved) : fallback
  }
  private static func configure(_ table: NSTableView, modern: Bool) {
    table.style = .plain
    table.backgroundColor =
      modern
      ? .controlBackgroundColor
      : NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
          ? NSColor(white: 0.125, alpha: 1) : .white
      }
    table.rowHeight = modern ? 27 : 19
    table.intercellSpacing = NSSize(width: 4, height: 0)
    table.usesAlternatingRowBackgroundColors = modern
  }

  private static func header(_ title: String, modern: Bool) -> NSTableHeaderCell {
    if !modern { return DetailHeader(textCell: title) }
    let header = NSTableHeaderCell(textCell: title)
    header.font = .systemFont(ofSize: 12, weight: .medium)
    return header
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> NSScrollView {
    let table = FileTable()
    let delegate = context.coordinator
    table.controller = delegate
    Self.configure(table, modern: modern)
    table.allowsMultipleSelection = true
    table.allowsEmptySelection = true
    table.allowsColumnReordering = true
    table.usesAutomaticRowHeights = false
    table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
    table.focusRingType = .none
    table.setAccessibilityHelp(
      tr(
        "Use Shift with the arrow keys to select a range, Space to toggle and Insert to mark and advance."
      ))
    table.setDraggingSourceOperationMask(.copy, forLocal: false)
    table.setDraggingSourceOperationMask(.copy, forLocal: true)
    if dropInto != nil { table.registerForDraggedTypes([.fileURL]) }
    for (key, title, width) in Self.columns {
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
      column.headerCell = Self.header(tr(title), modern: modern)
      column.minWidth = key == "name" ? (modern ? 184 : 114) : 48
      column.width = storedWidth(key, default: width)
      column.resizingMask =
        key == "name" ? [.autoresizingMask, .userResizingMask] : [.userResizingMask]
      column.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: true)
      if ["size", "packed", "folders", "files"].contains(key) {
        column.headerCell.alignment = .right
      }
      table.addTableColumn(column)
    }
    table.sortDescriptors = [
      NSSortDescriptor(key: ListingOrder.property(sortKey, archive: archive), ascending: true)
    ]
    let menu = NSMenu()
    for column in table.tableColumns.dropFirst() {
      let item = menu.addItem(
        withTitle: column.title, action: #selector(Coordinator.toggleColumn(_:)), keyEquivalent: "")
      item.target = delegate
      item.representedObject = column
    }
    table.headerView?.menu = menu
    table.target = delegate
    table.doubleAction = #selector(Coordinator.doubleClick(_:))
    table.action = #selector(Coordinator.click(_:))
    table.dataSource = delegate
    table.delegate = delegate
    let scroll = HighRefreshScrollView()
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .lineBorder
    scroll.documentView = table
    delegate.update(self, table, force: true)
    return scroll
  }

  func updateNSView(_ view: NSScrollView, context: Context) {
    guard let table = view.documentView as? FileTable else { return }
    context.coordinator.update(self, table)
  }

  private final class DetailHeader: NSTableHeaderCell {
    override func draw(withFrame frame: NSRect, in view: NSView) {
      let dark = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      let tone: CGFloat = dark ? (isHighlighted ? 0.29 : 0.175) : (isHighlighted ? 0.89 : 0.985)
      NSColor(white: tone, alpha: 1).setFill()
      frame.fill()
      NSColor(white: dark ? 0.31 : 0.87, alpha: 1).setFill()
      NSRect(x: frame.maxX - 1, y: frame.minY, width: 1, height: frame.height).fill()
      NSRect(x: frame.minX, y: frame.maxY - 1, width: frame.width, height: 1).fill()
      let style = NSMutableParagraphStyle()
      style.alignment = alignment
      style.lineBreakMode = .byTruncatingTail
      let text = NSRect(
        x: frame.minX + 6, y: floor(frame.midY - 6), width: frame.width - 12, height: 16)
      (stringValue as NSString).draw(
        in: text,
        withAttributes: [
          .font: NSFont.systemFont(ofSize: 12),
          .foregroundColor: dark
            ? NSColor.white : NSColor(srgbRed: 0.23, green: 0.29, blue: 0.36, alpha: 1),
          .paragraphStyle: style,
        ])
      if let table = (view as? NSTableHeaderView)?.tableView,
        let sort = table.sortDescriptors.first,
        let column = table.tableColumns.first(where: { $0.identifier.rawValue == sort.key }),
        column.headerCell === self
      {
        drawSortIndicator(withFrame: frame, in: view, ascending: sort.ascending, priority: 0)
      }
    }

    override func drawSortIndicator(
      withFrame frame: NSRect, in view: NSView, ascending: Bool, priority: Int
    ) {
      guard priority == 0 else { return }
      let x = floor(frame.midX)
      let y = frame.minY + 2
      let mark = NSBezierPath()
      mark.move(to: NSPoint(x: x - 3, y: ascending ? y + 3 : y))
      mark.line(to: NSPoint(x: x, y: ascending ? y : y + 3))
      mark.line(to: NSPoint(x: x + 3, y: ascending ? y + 3 : y))
      NSColor.secondaryLabelColor.setStroke()
      mark.stroke()
    }
  }

  private final class DetailRow: NSTableRowView {
    weak var table: FileTable?
    override var interiorBackgroundStyle: NSView.BackgroundStyle {
      guard table?.controller?.owner.modern == true else { return .normal }
      return isSelected && isEmphasized ? .emphasized : .normal
    }
    override func drawSelection(in dirtyRect: NSRect) {
      let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      let fill =
        dark
        ? NSColor(srgbRed: 0.13, green: 0.31, blue: 0.49, alpha: 1)
        : NSColor(srgbRed: 0.80, green: 0.91, blue: 1, alpha: 1)
      let edge =
        dark
        ? NSColor(srgbRed: 0.28, green: 0.55, blue: 0.81, alpha: 1)
        : NSColor(srgbRed: 0.53, green: 0.73, blue: 0.94, alpha: 1)
      var rect = bounds
      if let table, table.controller?.owner.fullRow == false {
        let col = table.column(withIdentifier: NSUserInterfaceItemIdentifier("name"))
        if col >= 0 {
          let name = table.rect(ofColumn: col)
          rect.origin.x = name.minX
          rect.size.width = name.width
        }
      }
      if table?.controller?.owner.modern == true {
        let color =
          isEmphasized
          ? NSColor.selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor
        color.setFill()
        let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 0.5), xRadius: 7, yRadius: 7)
        shape.fill()
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
          NSColor.controlAccentColor.setStroke()
          shape.stroke()
        }
        return
      }
      fill.setFill()
      rect.fill()
      edge.setStroke()
      NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }
  }

  final class FileTable: NSTableView {
    weak var controller: Coordinator?

    // In alternative selection mode the keyboard caret may point to a row
    // without changing the set of marked files.
    var caret = -1 {
      didSet {
        for row in [oldValue, caret] where row >= 0 && row < numberOfRows {
          setNeedsDisplay(rect(ofRow: row))
        }
      }
    }
    private var rangeAnchor = -1
    private var marking = false
    var focusRow: Int { caret >= 0 && caret < numberOfRows ? caret : selectedRow }
    func resetCaret() {
      caret = -1
      rangeAnchor = -1
    }
    override func draw(_ dirtyRect: NSRect) {
      super.draw(dirtyRect)
      if caret >= 0 && caret < numberOfRows, window?.firstResponder === self {
        NSColor.keyboardFocusIndicatorColor.setStroke()
        NSBezierPath(rect: rect(ofRow: caret).insetBy(dx: 0.5, dy: 0.5)).stroke()
      }
    }
    private func moveCaret(to row: Int) {
      guard numberOfRows > 0 else { return }
      caret = max(0, min(row, numberOfRows - 1))
      scrollRowToVisible(caret)
      NSAccessibility.post(element: self, notification: .focusedUIElementChanged)
    }
    private func markFocused(advance: Bool, offset: Int) {
      guard numberOfRows > offset else { return }
      let current = focusRow < 0 ? offset : focusRow
      rangeAnchor = -1
      if current >= offset {
        marking = true
        if isRowSelected(current) {
          deselectRow(current)
        } else {
          selectRowIndexes([current], byExtendingSelection: true)
        }
        marking = false
      }
      moveCaret(to: current + (advance ? 1 : 0))
    }
    private func selectRange(to target: Int, offset: Int) {
      guard numberOfRows > offset else { return }
      if rangeAnchor < offset { rangeAnchor = max(offset, focusRow) }
      let end = min(numberOfRows - 1, max(offset, target))
      marking = true
      selectRowIndexes(
        IndexSet(integersIn: min(end, rangeAnchor)...max(end, rangeAnchor)),
        byExtendingSelection: false)
      marking = false
      moveCaret(to: end)
    }
    func changedSelection() { if !marking { resetCaret() } }

    override func becomeFirstResponder() -> Bool {
      let result = super.becomeFirstResponder()
      if result { controller?.owner.activate() }
      return result
    }

    override func mouseDown(with event: NSEvent) {
      resetCaret()
      controller?.owner.activate()
      if controller?.owner.alternativeSelection == true,
        event.clickCount == 1,
        event.modifierFlags.intersection([.shift, .command, .control]).isEmpty
      {
        let index = row(at: convert(event.locationInWindow, from: nil))
        if index >= (controller?.offset ?? 1) {
          window?.makeFirstResponder(self)
          if isRowSelected(index) {
            deselectRow(index)
          } else {
            selectRowIndexes([index], byExtendingSelection: true)
          }
          moveCaret(to: index)
          if controller?.owner.singleClick == true { controller?.enter(index) }
          return
        }
      }
      super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
      resetCaret()
      controller?.owner.activate()
      window?.makeFirstResponder(self)
      let index = row(at: convert(event.locationInWindow, from: nil))
      if index < 0 {
        deselectAll(nil)
      } else if !isRowSelected(index) {
        selectRowIndexes([index], byExtendingSelection: false)
      }
      super.rightMouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
      guard let controller else {
        super.keyDown(with: event)
        return
      }
      let command = event.modifierFlags.contains(.command)
      if event.modifierFlags.contains(.control) {
        if let n = [99, 118, 96, 97, 98].firstIndex(of: Int(event.keyCode)),
          let key = ListingOrder.shortcut(n + 3)
        {
          let current = sortDescriptors.first
          let asc = current?.key == key ? !(current?.ascending ?? false) : true
          sortDescriptors = [NSSortDescriptor(key: key, ascending: asc)]
          return
        }
        if event.keyCode == 0 {
          selectAll(nil)
          return
        }
      }
      let plain = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
      let code = event.keyCode
      if plain, [125, 126, 115, 119, 116, 121].contains(code), numberOfRows > 0 {
        let step = max(1, rows(in: visibleRect).length - 1)
        let current = focusRow >= 0 ? focusRow : controller.offset
        let target: Int
        switch code {
        case 115: target = 0
        case 119: target = numberOfRows - 1
        case 116: target = current - step
        case 121: target = current + step
        default: target = current + (code == 125 ? 1 : -1)
        }
        if event.modifierFlags.contains(.shift) {
          selectRange(to: target, offset: controller.offset)
          return
        }
        if controller.owner.alternativeSelection {
          rangeAnchor = -1
          moveCaret(to: target)
          return
        }
        if caret >= 0 {
          resetCaret()
          let next = max(0, min(numberOfRows - 1, target))
          selectRowIndexes([next], byExtendingSelection: false)
          scrollRowToVisible(next)
          return
        }
      }
      switch event.keyCode {
      case 114, 49:
        if plain && !event.modifierFlags.contains(.shift) {
          markFocused(advance: code == 114, offset: controller.offset)
        } else {
          super.keyDown(with: event)
        }
      case 69 where event.modifierFlags.contains(.shift): selectAll(nil)
      case 78 where event.modifierFlags.contains(.shift): deselectAll(nil)
      case 67:
        var remaining = IndexSet(
          integersIn: (controller.offset)..<max(controller.offset, numberOfRows))
        remaining.subtract(selectedRowIndexes)
        selectRowIndexes(remaining, byExtendingSelection: false)
      case 115, 119:
        guard numberOfRows > 0 else { return }
        let row = event.keyCode == 115 ? 0 : max(0, numberOfRows - 1)
        selectRowIndexes([row], byExtendingSelection: false)
        scrollRowToVisible(row)
      case 36, 76: controller.enter(focusRow)
      case 125 where command: controller.enter(focusRow)
      case 126 where command: controller.owner.up()
      case 51 where command, 117:
        if !controller.owner.selection.isEmpty { controller.owner.remove() }
      case 51: controller.owner.up()
      default: super.keyDown(with: event)
      }
    }

    override func selectAll(_ sender: Any?) {
      selectRowIndexes(
        IndexSet(
          integersIn: (controller?.offset ?? 1)..<max(controller?.offset ?? 1, numberOfRows)),
        byExtendingSelection: false)
    }
  }

  final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource {
    var owner: Listing
    private var items: [Entry] = []
    private var syncing = false
    private var sortTask: Task<Void, Never>?
    private var activeMetadataGroup: String?
    private var displayedSelection = Set<String>()
    private var language: String?
    var offset = 1
    private var lastSort: String?
    private var lastFormat: String?
    private var lastUTC = false
    private var archiveFields = Set<String>()
    private var lastModern: Bool?
    private var lastIcons: Bool?
    private var lastFullRow: Bool?
    private var visibleArchive: Bool?
    private weak var activeTable: NSTableView?
    private let local = Coordinator.formatter(.current)
    private let utc = Coordinator.formatter(TimeZone(secondsFromGMT: 0)!)
    private static func formatter(_ zone: TimeZone) -> DateFormatter {
      let f = DateFormatter()
      f.locale = Locale(identifier: "en_US_POSIX")
      f.timeZone = zone
      f.dateFormat = "yyyy-MM-dd HH:mm:ss"
      return f
    }
    private func date(_ string: String) -> String {
      let seconds = String(string.prefix(19))
      var result = seconds
      if lastUTC || lastFormat == "utc", let value = local.date(from: seconds) {
        result = utc.string(from: value)
      }
      switch lastFormat {
      case "date": return String(result.prefix(10))
      case "minute": return String(result.prefix(16))
      case "seven", "nano":
        let fraction = string.dropFirst(19)
        if fraction.first == "." {
          let count = lastFormat == "seven" ? 7 : 9
          let digits = fraction.dropFirst().prefix(while: { $0.isNumber }).prefix(count)
          if !digits.isEmpty { result += "." + digits }
        }
        return result
      default: return result
      }
    }

    /// Build archive-specific columns only when a source presents a property.
    /// Never traverse a member path via URLResourceValues or Spotlight.
    @MainActor private func prepareColumns(_ table: NSTableView, rows: [Entry]) {
      archiveFields.removeAll(keepingCapacity: true)
      guard owner.archive else { return }
      for item in rows { archiveFields.formUnion(item.metadata.keys) }
      for field in ArchiveColumns.fields where archiveFields.contains(field) {
        let key = ArchiveColumns.prefix + field
        let identifier = NSUserInterfaceItemIdentifier(key)
        if table.tableColumns.contains(where: { $0.identifier == identifier }) { continue }
        let column = NSTableColumn(identifier: identifier)
        column.headerCell = Listing.header(tr(field), modern: owner.modern)
        column.minWidth = 46
        column.width = owner.storedWidth(key, default: ArchiveColumns.width(field))
        column.resizingMask = .userResizingMask
        column.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: true)
        if ArchiveColumns.numbers.contains(field) { column.headerCell.alignment = .right }
        table.addTableColumn(column)
        let item = table.headerView?.menu?.addItem(
          withTitle: column.title, action: #selector(toggleColumn(_:)), keyEquivalent: "")
        item?.target = self
        item?.representedObject = column
      }
    }

    func tableViewColumnDidResize(_ notification: Notification) {
      // Ignore layout passes and automatic name-column growth on window resize.
      guard !syncing, let event = NSApp.currentEvent,
        event.type == .leftMouseDragged || event.type == .leftMouseUp,
        let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn
      else { return }
      UserDefaults.standard.set(
        Double(column.width), forKey: "columnWidth." + column.identifier.rawValue)
    }

    @objc func toggleColumn(_ sender: NSMenuItem) {
      guard let column = sender.representedObject as? NSTableColumn else { return }
      column.isHidden.toggle()
      sender.state = column.isHidden ? .off : .on
      UserDefaults.standard.set(!column.isHidden, forKey: "column." + column.identifier.rawValue)
    }

    @objc func click(_ sender: NSTableView) {
      guard owner.singleClick,
        NSEvent.modifierFlags.intersection([.command, .shift, .control]).isEmpty
      else { return }
      enter(sender.clickedRow)
    }

    deinit {
      sortTask?.cancel()
      queue.cancelAllOperations()
    }
    private let numbers: NumberFormatter = {
      let f = NumberFormatter()
      f.numberStyle = .decimal
      f.groupingSeparator = " "
      f.groupingSize = 3
      return f
    }()

    init(_ value: Listing) { owner = value }

    private func localize(_ table: NSTableView) {
      let code = Languages.code
      guard language != code else { return }
      language = code
      table.setAccessibilityLabel(tr("File list"))
      for column in table.tableColumns {
        let key = column.identifier.rawValue
        guard
          let raw = ArchiveColumns.key(key)
            ?? Listing.columns.first(where: { $0.key == key })?.title
        else { continue }
        let title = tr(raw)
        if title != column.title {
          column.title = title
          table.headerView?.needsDisplay = true
        }
      }
    }

    @MainActor func update(_ value: Listing, _ table: NSTableView, force: Bool = false) {
      let languageChanged = language != Languages.code
      localize(table)
      activeTable = table
      let newOffset = value.showParent ? 1 : 0
      let themeChanged = lastModern != value.modern
      if themeChanged && !force {
        let modern = value.modern
        Listing.configure(table, modern: modern)
        for column in table.tableColumns {
          if column.identifier.rawValue == "name" { column.minWidth = modern ? 184 : 114 }
          let cell = Listing.header(column.title, modern: modern)
          cell.alignment = column.headerCell.alignment
          column.headerCell = cell
        }
        table.headerView?.needsDisplay = true
      }
      lastModern = value.modern
      let redraw =
        themeChanged || lastUTC != value.timeUTC || offset != newOffset
        || lastFormat != value.timeFormat
        || lastIcons != value.realIcons
        || lastFullRow != value.fullRow
      offset = newOffset
      lastFormat = value.timeFormat
      lastUTC = value.timeUTC
      lastIcons = value.realIcons
      lastFullRow = value.fullRow
      let grid: NSTableView.GridLineStyle =
        value.gridLines ? [.solidHorizontalGridLineMask, .solidVerticalGridLineMask] : []
      if table.gridStyleMask != grid { table.gridStyleMask = grid }
      let resized = value.modern && owner.paneWidth != value.paneWidth
      let changedSource = owner.archive != value.archive
      let reload = force || owner.rows != value.rows || changedSource
      owner = value
      syncing = true
      defer { syncing = false }
      if reload { prepareColumns(table, rows: value.rows) }
      if visibleArchive != value.archive || languageChanged || reload || resized || themeChanged {
        visibleArchive = value.archive
        for item in table.headerView?.menu?.items ?? [] {
          guard let column = item.representedObject as? NSTableColumn else { continue }
          let key = column.identifier.rawValue
          let applicable: Bool
          if let field = ArchiveColumns.key(key) {
            applicable = value.archive && archiveFields.contains(field)
          } else if Listing.extras.contains(key) {
            applicable = !value.archive
          } else {
            applicable = !["packed", "crc"].contains(key) || value.archive
          }
          let visible =
            UserDefaults.standard.object(forKey: "column." + key) as? Bool
            ?? value.initiallyVisible(key)
          let hide = !applicable || !visible
          if column.isHidden != hide { column.isHidden = hide }
          item.isHidden = !applicable
          item.title = column.title
          item.state = column.isHidden ? .off : .on
        }
      }
      let obsolete =
        reload
        && (table.sortDescriptors.first?.key.flatMap(ArchiveColumns.key).map {
          !archiveFields.contains($0)
        } ?? false)
      let resort = lastSort != value.sortKey || changedSource || obsolete
      if resort {
        lastSort = value.sortKey
        table.sortDescriptors = [
          NSSortDescriptor(
            key: ListingOrder.property(value.sortKey, archive: value.archive), ascending: true)
        ]
      }
      if reload { clearMetadata() }
      if reload || resort {
        sort(table, newFolder: reload)
      } else if redraw {
        (table as? FileTable)?.resetCaret()
        table.reloadData()
        restoreSelection(table)
      } else if displayedSelection != value.selection {
        (table as? FileTable)?.resetCaret()
        restoreSelection(table)
        if let first = table.selectedRowIndexes.first {
          table.scrollRowToVisible(first)
        }
      }
    }

    private func selectedIDs(_ table: NSTableView) -> Set<String> {
      Set(
        table.selectedRowIndexes.compactMap { row in
          items.indices.contains(row - offset) ? items[row - offset].id : nil
        })
    }

    private func restoreSelection(_ table: NSTableView) {
      let ids = owner.selection
      displayedSelection = ids
      let indices =
        ids.isEmpty
        ? IndexSet()
        : IndexSet(
          items.indices.compactMap {
            ids.contains(items[$0].id) ? $0 + offset : nil
          })
      table.selectRowIndexes(indices, byExtendingSelection: false)
    }

    func enter(_ row: Int) {
      if offset == 1 && row == 0 {
        owner.up()
      } else if items.indices.contains(row - offset) {
        owner.open(items[row - offset])
      }
    }

    @objc func doubleClick(_ sender: NSTableView) {
      if !owner.singleClick { enter(sender.clickedRow) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count + offset }

    func tableViewSelectionDidChange(_ notification: Notification) {
      guard !syncing, let table = notification.object as? NSTableView else { return }
      owner.activate()
      (table as? FileTable)?.changedSelection()
      let ids = selectedIDs(table)
      displayedSelection = ids
      if owner.selection != ids { owner.selection = ids }
    }

    func tableView(
      _ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]
    ) {
      guard !syncing else { return }
      sort(tableView, newFolder: false)
    }

    private func sort(_ table: NSTableView, newFolder: Bool) {
      sortTask?.cancel()
      let descriptor = table.sortDescriptors.first
      let order = ListingOrder(
        key: ListingOrder.property(descriptor?.key ?? "unsorted", archive: owner.archive),
        ascending: descriptor?.ascending ?? true)
      let source = owner.rows
      let group = order.metadataGroup
      activeMetadataGroup = group
      if group == nil && (source.count < 512 || order.key == "unsorted") {
        display((try? order.sorted(source)) ?? source, in: table, reset: newFolder)
        return
      }
      // Never let an old directory accept clicks while its replacement is being sorted.
      if newFolder { display(group == nil ? [] : source, in: table, reset: true) }
      let cached = group.flatMap { values[$0] } ?? [:]
      sortTask = Task { @MainActor [weak self, weak table] in
        guard let result = await order.backgroundSort(source, cached: cached), !Task.isCancelled,
          let self, let table
        else { return }
        self.activeMetadataGroup = nil
        if let group { self.values[group] = result.metadata }
        self.display(result.rows, in: table, reset: newFolder)
      }
    }

    private func display(_ list: [Entry], in table: NSTableView, reset: Bool) {
      let previous = syncing
      syncing = true
      defer { syncing = previous }
      items = list
      (table as? FileTable)?.resetCaret()
      table.reloadData()
      restoreSelection(table)
      if let first = table.selectedRowIndexes.first {
        table.scrollRowToVisible(first)
      } else if reset && table.numberOfRows > 0 {
        table.scrollRowToVisible(0)
      }
    }

    func tableView(
      _ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int
    ) -> String? {
      guard tableColumn?.identifier.rawValue == "name", items.indices.contains(row - offset) else {
        return nil
      }
      return items[row - offset].name
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int)
      -> NSPasteboardWriting?
    {
      guard items.indices.contains(row - offset) else { return nil }
      let entry = items[row - offset]
      return ListingDrag.writer(entry, archive: owner.archive, promise: owner.promise)
    }

    private func folder(at row: Int) -> Entry? {
      guard items.indices.contains(row - offset), items[row - offset].folder else { return nil }
      return items[row - offset]
    }

    func tableView(
      _ table: NSTableView, validateDrop info: NSDraggingInfo,
      proposedRow: Int, proposedDropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
      guard owner.dropInto != nil, info.draggingSourceOperationMask.contains(.copy),
        info.draggingPasteboard.availableType(from: [.fileURL]) != nil
      else { return [] }
      // A file manager never inserts "between" rows. Target the actual folder
      // under the pointer, or highlight the entire panel for a background drop.
      let row = table.row(at: table.convert(info.draggingLocation, from: nil))
      let target = folder(at: row)
      if (info.draggingSource as? NSTableView) === table,
        target == nil || table.isRowSelected(row)
      {
        return []
      }
      table.setDropRow(target == nil ? -1 : row, dropOperation: .on)
      return .copy
    }

    func tableView(
      _ table: NSTableView, acceptDrop info: NSDraggingInfo,
      row: Int, dropOperation: NSTableView.DropOperation
    ) -> Bool {
      guard let drop = owner.dropInto, let files = ListingDrag.files(info.draggingPasteboard) else {
        return false
      }
      return drop(files, folder(at: row))
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
      let id = NSUserInterfaceItemIdentifier("DetailsRow")
      let view = tableView.makeView(withIdentifier: id, owner: self) as? DetailRow ?? DetailRow()
      view.identifier = id
      view.table = tableView as? FileTable
      return view
    }

    // Fetch extra values only for visible columns and rows. Keep filesystem work
    // off the main queue and invalidate pending results on directory changes.
    private let queue: OperationQueue = {
      let q = OperationQueue()
      q.maxConcurrentOperationCount = 3
      q.qualityOfService = .utility
      return q
    }()
    private var generation = 0
    private var pending = [String: Set<String>]()
    private var scheduled = false
    private var values = [String: [String: ListingMetadata]]()
    private var loading = [String: Set<String>]()

    private func clearMetadata() {
      generation += 1
      pending.removeAll()
      loading.removeAll()
      queue.cancelAllOperations()
      values.removeAll(keepingCapacity: false)
    }

    private func metadata(_ entry: Entry, key: String) -> String {
      let id = entry.id
      let counts = key == "files" || key == "folders"
      if counts && (!entry.folder || entry.attributes.contains("L")) { return "" }
      guard let group = ListingMetadata.group(key) else { return "" }
      if let value = values[group]?[id] { return render(value, key: key) }
      // An active sort already reads this group for every row. Do not send a
      // second directory enumeration to the viewport queue.
      if activeMetadataGroup == group || loading[group]?.contains(id) == true { return "" }
      // Skip transient rows when a scroll gesture crosses many pages.
      pending[id, default: []].insert(group)
      if !scheduled {
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) { [weak self] in
          self?.startVisibleRequests()
        }
      }
      return ""
    }

    private func displayedRows(_ table: NSTableView) -> NSRange {
      let visible = table.visibleRect
      let buffer = table.preparedContentRect
      return table.rows(in: visible.intersects(buffer) ? visible.union(buffer) : visible)
    }

    private func startVisibleRequests() {
      scheduled = false
      defer { pending.removeAll(keepingCapacity: true) }
      guard let table = activeTable,
        let visible = Range(displayedRows(table))
      else {
        return
      }
      for row in visible where items.indices.contains(row - offset) {
        let id = items[row - offset].id
        guard let groups = pending[id] else { continue }
        for group in groups {
          fetch(id, group: group)
        }
      }
    }

    private func render(_ value: ListingMetadata, key: String) -> String {
      switch key {
      case "created", "accessed":
        guard let timestamp = key == "created" ? value.created : value.accessed else { return "" }
        let ns = key == "created" ? value.createdNS : value.accessedNS
        let fraction = ns.map { String(format: ".%09d", $0) } ?? ""
        return date(local.string(from: timestamp) + fraction)
      case "files": return value.files.map(String.init) ?? ""
      case "folders": return value.folders.map(String.init) ?? ""
      case "comment": return value.comment ?? ""
      default: return ""
      }
    }

    private func fetch(_ id: String, group: String) {
      guard activeMetadataGroup != group, values[group]?[id] == nil,
        loading[group, default: []].insert(id).inserted
      else {
        return
      }
      let version = generation
      queue.addOperation { [weak self] in
        let loaded = (try? ListingMetadata.read(id, group: group)) ?? ListingMetadata()
        DispatchQueue.main.async { [weak self] in
          guard let self, self.generation == version, let table = self.activeTable else { return }
          self.loading[group]?.remove(id)
          guard self.values[group]?[id] == nil else { return }
          self.values[group, default: [:]][id] = loaded
          let visible = self.displayedRows(table)
          guard
            let target = Range(visible)?.first(where: {
              self.items.indices.contains($0 - self.offset) && self.items[$0 - self.offset].id == id
            })
          else { return }
          for field in Listing.extras where ListingMetadata.group(field) == group {
            let col = table.column(withIdentifier: NSUserInterfaceItemIdentifier(field))
            if col >= 0,
              let cell = table.view(atColumn: col, row: target, makeIfNecessary: false)
                as? NSTableCellView
            {
              let text = self.render(loaded, key: field)
              cell.textField?.stringValue = text
              cell.setAccessibilityValue(text)
            }
          }
        }
      }
    }

    private func formatted(_ n: Int64) -> String {
      n < 0 ? "" : numbers.string(from: NSNumber(value: n)) ?? String(n)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int)
      -> NSView?
    {
      guard let column = tableColumn else { return nil }
      let key = column.identifier.rawValue
      let reuseID =
        owner.modern ? NSUserInterfaceItemIdentifier("Finder." + key) : column.identifier
      let cell =
        tableView.makeView(withIdentifier: reuseID, owner: self) as? FileCell
        ?? FileCell(column: column, reuseID: reuseID, modern: owner.modern)
      cell.fullRow = owner.fullRow
      cell.applyInk()
      let entry = items.indices.contains(row - offset) ? items[row - offset] : nil
      var value = ""
      if key == "name" {
        let image: NSImage
        if owner.modern {
          image = ListingIcons.modernIcon(entry, realIcons: owner.realIcons)
        } else {
          image =
            (entry?.folder ?? true)
            ? ListingIcons.folder : ListingIcons.file(lastIcons == false ? "" : entry?.name ?? "")
        }
        if cell.imageView?.image !== image { cell.imageView?.image = image }
        value = entry?.name ?? ".."
      } else if let file = entry {
        switch key {
        case "size": value = file.folder && file.size == 0 ? "" : formatted(file.size)
        case "packed": value = file.folder && file.packed == 0 ? "" : formatted(file.packed)
        case "modified": value = date(file.metadata["Modified"] ?? file.modified)
        case "created", "comment", "folders", "files", "accessed":
          if !owner.archive {
            if let exact = file.metadata[key == "created" ? "Created" : "Accessed"],
              key == "created" || key == "accessed"
            {
              value = date(exact)
            } else {
              value = metadata(file, key: key)
            }
          }
        case "attributes": value = file.attributes
        case "crc": value = file.crc
        default:
          if owner.archive, let field = ArchiveColumns.key(key), let raw = file.metadata[field] {
            value = ArchiveColumns.dates.contains(field) ? date(raw) : raw
          }
        }
      }
      if cell.textField?.stringValue != value {
        cell.textField?.stringValue = value
        cell.setAccessibilityLabel(column.title)
        cell.setAccessibilityValue(value)
      }
      return cell
    }
  }

  private final class FileCell: NSTableCellView {
    let modern: Bool
    let primary: Bool
    var fullRow = true
    override var backgroundStyle: NSView.BackgroundStyle { didSet { applyInk() } }
    func applyInk() {
      guard modern else { return }
      let active = backgroundStyle == .emphasized && (primary || fullRow)
      textField?.textColor =
        active ? .alternateSelectedControlTextColor : (primary ? .labelColor : .secondaryLabelColor)
      imageView?.contentTintColor =
        active ? .alternateSelectedControlTextColor : .secondaryLabelColor
    }
    init(column: NSTableColumn, reuseID: NSUserInterfaceItemIdentifier, modern: Bool) {
      self.modern = modern
      primary = column.identifier.rawValue == "name"
      super.init(frame: NSRect(x: 0, y: 0, width: column.width, height: modern ? 27 : 19))
      identifier = reuseID
      let key = column.identifier.rawValue
      if key == "name" {
        let icon = NSImageView(
          frame: modern
            ? NSRect(x: 7, y: 4, width: 19, height: 19) : NSRect(x: 2, y: 1, width: 16, height: 16))
        icon.imageScaling = .scaleProportionallyDown
        addSubview(icon)
        imageView = icon
      }
      let label = NSTextField(labelWithString: "")
      label.font = .systemFont(ofSize: 12)
      label.lineBreakMode = .byTruncatingTail
      let numeric = ArchiveColumns.key(key).map(ArchiveColumns.numbers.contains) ?? false
      label.alignment =
        numeric || ["size", "packed", "folders", "files"].contains(key) ? .right : .left
      if modern {
        if key == "crc" {
          label.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        } else if numeric
          || ["size", "packed", "folders", "files", "modified", "created", "accessed"].contains(key)
        {
          label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        } else {
          label.font = .systemFont(ofSize: primary ? 13 : 12)
        }
      }
      let inset: CGFloat = modern ? (primary ? 31 : 3) : (primary ? 21 : 1)
      label.frame = NSRect(x: inset, y: 1, width: column.width - inset - 2, height: 17)
      if modern {
        label.frame = NSRect(x: inset, y: 5, width: column.width - inset - 5, height: 17)
      }
      label.autoresizingMask = [.width]
      addSubview(label)
      textField = label
    }
    required init?(coder: NSCoder) { nil }
  }
}
