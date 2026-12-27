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

/// A single lookup obtains both date fields or both immediate child counts.
/// Missing values are distinct from an empty directory or the Unix epoch.
struct ListingMetadata: Sendable {
  var created: Date?
  var accessed: Date?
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
      let dates = try? url.resourceValues(forKeys: [.creationDateKey, .contentAccessDateKey])
      return Self(created: dates?.creationDate, accessed: dates?.contentAccessDate)
    case "comment":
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
    case "created": return less(created, other.created)
    case "accessed": return less(accessed, other.accessed)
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

struct ListingOrder: Equatable, Sendable {
  var key: String = "name"
  var ascending = true

  var metadataGroup: String? { ListingMetadata.group(key) }

  static func property(_ preference: String, archive: Bool = false) -> String {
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
      switch key {
      case "size" where x.size != y.size: return x.size < y.size
      case "packed" where x.packed != y.packed: return x.packed < y.packed
      case "modified" where x.modified != y.modified: return x.modified < y.modified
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
  var promise: ((Entry) -> NSPasteboardWriting?)? = nil

  @AppStorage("showParent") private var showParent = true
  @AppStorage("realIcons") private var realIcons = true
  @AppStorage("fullRow") private var fullRow = true
  @AppStorage("gridLines") private var gridLines = false
  @AppStorage("singleClick") private var singleClick = false
  @AppStorage("alternativeSelection") private var alternativeSelection = false
  @AppStorage("sortKey") private var sortKey = "name"
  @AppStorage("timeFormat") private var timeFormat = "second"

  private static let extras = ["created", "comment", "folders", "files", "accessed"]
  private static let columns: [(key: String, title: String, width: CGFloat)] = [
    ("name", "Name", 310), ("size", "Size", 103), ("packed", "Packed Size", 103),
    ("modified", "Modified", 154), ("attributes", "Attributes", 85), ("crc", "CRC", 82),
    ("created", "Created", 154), ("comment", "Comment", 135), ("folders", "Folders", 72),
    ("files", "Files", 72), ("accessed", "Accessed", 154),
  ]

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> NSScrollView {
    let table = FileTable()
    let delegate = context.coordinator
    table.controller = delegate
    table.style = .plain
    table.backgroundColor = NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? NSColor(white: 0.125, alpha: 1) : .white
    }
    table.rowHeight = 19
    table.intercellSpacing = NSSize(width: 4, height: 0)
    table.allowsMultipleSelection = true
    table.allowsEmptySelection = true
    table.allowsColumnReordering = true
    table.usesAlternatingRowBackgroundColors = false
    table.usesAutomaticRowHeights = false
    table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
    table.focusRingType = .none
    table.setDraggingSourceOperationMask(.copy, forLocal: false)
    for (key, title, width) in Self.columns {
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
      column.headerCell = DetailHeader(textCell: tr(title))
      column.minWidth = key == "name" ? 114 : 48
      column.width = width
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
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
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
      fill.setFill()
      rect.fill()
      edge.setStroke()
      NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }
  }

  final class FileTable: NSTableView {
    weak var controller: Coordinator?

    override func becomeFirstResponder() -> Bool {
      let result = super.becomeFirstResponder()
      if result { controller?.owner.activate() }
      return result
    }

    override func mouseDown(with event: NSEvent) {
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
          if controller?.owner.singleClick == true { controller?.enter(index) }
          return
        }
      }
      super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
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
      switch event.keyCode {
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
      case 36, 76: controller.enter(selectedRow)
      case 125 where command: controller.enter(selectedRow)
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
      switch lastFormat {
      case "date": return String(string.prefix(10))
      case "minute": return String(string.prefix(16))
      case "utc":
        guard let value = local.date(from: string) else { return string }
        return utc.string(from: value)
      default: return string
      }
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
        guard let spec = Listing.columns.first(where: { $0.key == column.identifier.rawValue })
        else { continue }
        let title = tr(spec.title)
        if title != column.title {
          column.title = title
          table.headerView?.needsDisplay = true
        }
      }
    }

    func update(_ value: Listing, _ table: NSTableView, force: Bool = false) {
      let languageChanged = language != Languages.code
      localize(table)
      activeTable = table
      let newOffset = value.showParent ? 1 : 0
      let redraw =
        offset != newOffset || lastFormat != value.timeFormat || lastIcons != value.realIcons
        || lastFullRow != value.fullRow
      offset = newOffset
      lastFormat = value.timeFormat
      lastIcons = value.realIcons
      lastFullRow = value.fullRow
      let grid: NSTableView.GridLineStyle =
        value.gridLines ? [.solidHorizontalGridLineMask, .solidVerticalGridLineMask] : []
      if table.gridStyleMask != grid { table.gridStyleMask = grid }
      let changedSource = owner.archive != value.archive
      let reload = force || owner.rows != value.rows || changedSource
      owner = value
      syncing = true
      defer { syncing = false }
      if visibleArchive != value.archive || languageChanged {
        visibleArchive = value.archive
        for item in table.headerView?.menu?.items ?? [] {
          guard let column = item.representedObject as? NSTableColumn else { continue }
          let key = column.identifier.rawValue
          let applicable =
            Listing.extras.contains(key)
            ? !value.archive : (!["packed", "crc"].contains(key) || value.archive)
          let visible =
            UserDefaults.standard.object(forKey: "column." + key) as? Bool ?? (key != "accessed")
          column.isHidden = !applicable || !visible
          item.isHidden = !applicable
          item.title = column.title
          item.state = column.isHidden ? .off : .on
        }
      }
      let resort = lastSort != value.sortKey || changedSource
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
        table.reloadData()
        restoreSelection(table)
      } else if displayedSelection != value.selection {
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
      // An archive member is never a host path. Its writer supplies the file on drop.
      if owner.archive { return owner.promise?(entry) }
      return NSURL(fileURLWithPath: entry.id)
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
        return lastFormat == "utc"
          ? utc.string(from: timestamp) : date(local.string(from: timestamp))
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
              cell.textField?.stringValue = self.render(loaded, key: field)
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
      let cell =
        tableView.makeView(withIdentifier: column.identifier, owner: self) as? FileCell
        ?? FileCell(column: column)
      let entry = items.indices.contains(row - offset) ? items[row - offset] : nil
      var value = ""
      if key == "name" {
        let image =
          (entry?.folder ?? true)
          ? ListingIcons.folder : ListingIcons.file(lastIcons == false ? "" : entry?.name ?? "")
        if cell.imageView?.image !== image { cell.imageView?.image = image }
        value = entry?.name ?? ".."
      } else if let file = entry {
        switch key {
        case "size": value = file.folder && file.size == 0 ? "" : formatted(file.size)
        case "packed": value = file.folder && file.packed == 0 ? "" : formatted(file.packed)
        case "modified": value = date(file.modified)
        case "created", "comment", "folders", "files", "accessed":
          if !owner.archive { value = metadata(file, key: key) }
        case "attributes": value = file.attributes
        case "crc": value = file.crc
        default: break
        }
      }
      if cell.textField?.stringValue != value { cell.textField?.stringValue = value }
      return cell
    }
  }

  private final class FileCell: NSTableCellView {
    init(column: NSTableColumn) {
      super.init(frame: NSRect(x: 0, y: 0, width: column.width, height: 19))
      identifier = column.identifier
      let key = column.identifier.rawValue
      if key == "name" {
        let icon = NSImageView(frame: NSRect(x: 2, y: 1, width: 16, height: 16))
        icon.imageScaling = .scaleProportionallyDown
        addSubview(icon)
        imageView = icon
      }
      let label = NSTextField(labelWithString: "")
      label.font = .systemFont(ofSize: 12)
      label.lineBreakMode = .byTruncatingTail
      label.alignment = ["size", "packed", "folders", "files"].contains(key) ? .right : .left
      let inset: CGFloat = key == "name" ? 21 : 1
      label.frame = NSRect(x: inset, y: 1, width: column.width - inset - 2, height: 17)
      label.autoresizingMask = [.width]
      addSubview(label)
      textField = label
    }
    required init?(coder: NSCoder) { nil }
  }
}
