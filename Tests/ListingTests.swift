import AppKit
import SwiftUI

// Match Panel.Entry without depending on the C++ backend or a built app.
struct Entry: Identifiable, Hashable {
  let id: String, name: String, folder: Bool, size: Int64, packed: Int64, modified: String,
    attributes: String, crc: String
  var metadata: [String: String] = [:]
}

@main
private struct ListingTests {
  @MainActor static func main() async throws {
    _ = NSApplication.shared
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("Listing-" + UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    func directory(_ name: String, _ files: Int, _ children: Int) throws -> Entry {
      let path = root.appendingPathComponent(name)
      try fm.createDirectory(at: path, withIntermediateDirectories: true)
      for i in 0..<files { try Data().write(to: path.appendingPathComponent("file-\(i)")) }
      for i in 0..<children {
        let sub = path.appendingPathComponent("dir-\(i)")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data().write(to: sub.appendingPathComponent("not-counted"))
      }
      return Entry(
        id: path.path, name: name, folder: true, size: -1, packed: -1, modified: "",
        attributes: "D", crc: "")
    }

    let a = try directory("A", 10, 1)
    let b = try directory("B", 2, 3)
    let c = try directory("C", 0, 2)
    let rows = [a, b, c]
    let nested = Entry(
      id: a.id + "/file", name: "file", folder: false, size: 0, packed: 0, modified: "",
      attributes: "", crc: "")
    let ordered = [a, nested, b, c]
    let selected: Set<String> = [a.id, nested.id, c.id]
    precondition(ListingDrag.selected(a, among: ordered, ids: selected) == [a, c])
    precondition(ListingDrag.selected(b, among: ordered, ids: selected) == [b])
    let promise = NSPasteboardItem()
    precondition(ListingDrag.writer(a, archive: true, promise: nil) == nil)
    let writer = ListingDrag.writer(
      a, archive: true,
      promise: { entry in
        precondition(entry == a)
        return promise
      })
    precondition((writer as? NSPasteboardItem) === promise)
    let clipboard = NSPasteboard.withUniqueName()
    defer { clipboard.releaseGlobally() }
    let localWriters = [a, c].compactMap { ListingDrag.writer($0, archive: false, promise: nil) }
    precondition(clipboard.writeObjects(localWriters))
    precondition(ListingDrag.files(clipboard)?.map(\.path) == [a.id, c.id])
    clipboard.clearContents()
    clipboard.setString("https://example.invalid/", forType: .fileURL)
    precondition(ListingDrag.files(clipboard) == nil)
    print(
      "PASS: file promises, multi-selection, flat child deduplication and private file URL drops")
    let counts = await ListingOrder(key: "files").backgroundSort(rows)
    precondition(counts?.rows == [c, b, a], "Sort numeric counts without counting descendants")
    let cached = counts!.metadata
    precondition(cached[a.id]?.files == 10 && cached[a.id]?.folders == 1)
    let directories = await ListingOrder(key: "folders", ascending: false).backgroundSort(
      rows, cached: cached)
    precondition(directories?.rows == [b, c, a])
    let actualDates = await ListingOrder(key: "created").backgroundSort(rows)
    precondition(actualDates?.metadata[a.id]?.created != nil)
    let first = Date(timeIntervalSince1970: 0.011)
    let second = Date(timeIntervalSince1970: 0.012)
    let metadata = [
      a.id: ListingMetadata(created: second, accessed: first, comment: "Note 2"),
      b.id: ListingMetadata(created: first, accessed: second, comment: "Note 10"),
      c.id: ListingMetadata(),
    ]
    for (key, expected) in [
      ("created", [b, a, c]), ("accessed", [a, b, c]), ("comment", [a, b, c]),
    ] {
      let ascending = try ListingOrder(key: key).sorted(rows, metadata: metadata)
      let descending = try ListingOrder(key: key, ascending: false).sorted(rows, metadata: metadata)
      precondition(
        ascending == expected && descending == [expected[1], expected[0], c],
        "Use full timestamps, natural comments and missing values last")
    }
    for key in ["files", "folders", "created", "accessed", "comment"] {
      precondition(ListingOrder.property(key, archive: true) == "name")
    }
    let linked = Entry(
      id: a.id, name: "Link", folder: true, size: -1, packed: -1, modified: "", attributes: "DL",
      crc: "")
    let skipped = await ListingOrder(key: "files").backgroundSort([linked])
    precondition(skipped?.metadata.isEmpty == true)
    let cancelled = Task { await ListingOrder(key: "files").backgroundSort(rows) }
    cancelled.cancel()
    let ignored = await cancelled.value
    precondition(ignored == nil)
    print(
      "PASS: file and folder counts, dates, comments, missing data, cancellation and archive isolation"
    )
    try await checkHeaders(rows)
  }

  @MainActor static func checkHeaders(_ rows: [Entry]) async throws {
    var ids = Set<String>()
    let selection = Binding(get: { ids }, set: { ids = $0 })
    let view = Listing(
      rows: rows, selection: selection, archive: false, open: { _ in }, up: {}, remove: {},
      activate: {})
    let host = NSHostingView(rootView: view)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1500, height: 240),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = host
    defer { window.contentView = nil }
    host.layoutSubtreeIfNeeded()
    func find(_ v: NSView) -> NSTableView? {
      if let table = v as? NSTableView { return table }
      return v.subviews.lazy.compactMap(find).first
    }
    guard let table = find(host) else { fatalError("Missing details table") }
    for column in table.tableColumns {
      precondition(column.sortDescriptorPrototype?.key == column.identifier.rawValue)
    }
    table.selectRowIndexes([1], byExtendingSelection: false)
    precondition(ids == Set([rows[0].id]))
    func cell(_ row: Int, _ key: String) -> String? {
      let col = table.column(withIdentifier: NSUserInterfaceItemIdentifier(key))
      return (table.view(atColumn: col, row: row, makeIfNecessary: true) as? NSTableCellView)?
        .textField?.stringValue
    }
    func waitForOrder(_ key: String, _ ascending: Bool, _ expected: String) async throws {
      table.sortDescriptors = [NSSortDescriptor(key: key, ascending: ascending)]
      for _ in 0..<400 {
        try await Task.sleep(nanoseconds: 5_000_000)
        if cell(1, "name") == expected { return }
      }
      fatalError("Sort timeout for \(key)")
    }
    try await waitForOrder("files", true, "C")
    precondition(table.selectedRow == 3 && cell(3, "files") == "10")
    try await waitForOrder("files", false, "A")
    precondition(table.selectedRow == 1)
    try await waitForOrder("folders", false, "B")
    precondition(table.selectedRow == 3 && cell(1, "folders") == "3")
    table.sortDescriptors = [NSSortDescriptor(key: "comment", ascending: true)]
    table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: false)]
    try await Task.sleep(nanoseconds: 100_000_000)
    precondition(cell(1, "name") == "C" && ids == Set([rows[0].id]))
    print("PASS: sortable headers, asynchronous values, retained selection and superseded sort")
    func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
      let event = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "",
        charactersIgnoringModifiers: "",
        isARepeat: false, keyCode: code)!
      table.keyDown(with: event)
    }
    press(115)
    press(114)
    precondition(ids.isEmpty, "Parent must not be marked")
    press(114)
    press(114)
    precondition(ids == [rows[2].id, rows[1].id], "Insert should advance the caret")
    press(49)
    precondition(ids.count == 3)
    press(49)
    precondition(ids.count == 2)
    press(119)
    press(126, .shift)
    precondition(ids == [rows[0].id, rows[1].id])
    press(126, .shift)
    precondition(ids.count == 3)
    press(125, .shift)
    precondition(ids == [rows[0].id, rows[1].id])
    print("PASS: Insert, Space, Home, End and growing/shrinking Shift ranges")
    var archiveRows = rows
    archiveRows[0].metadata = [
      "Block": "10", "Method": "LZMA2:16", "Encrypted": "+",
      "Created": "2026-03-10 03:30:01.123456789",
    ]
    archiveRows[1].metadata = ["Block": "2", "Method": "Store", "Encrypted": "-"]
    archiveRows[2].metadata = [:]
    let archiveView = Listing(
      rows: archiveRows, selection: selection, archive: true, open: { _ in }, up: {}, remove: {},
      activate: {})
    host.rootView = archiveView
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(nanoseconds: 50_000_000)
    try await waitForOrder("archive.Block", true, "B")
    precondition(cell(1, "archive.Block") == "2" && cell(2, "archive.Block") == "10")
    precondition(cell(2, "archive.Encrypted") == "+" && cell(2, "archive.Method") == "LZMA2:16")
    precondition(cell(2, "archive.Created") == "2026-03-10 03:30:01.123456789")
    precondition(cell(3, "archive.Created") == "")
    try await waitForOrder("archive.Block", false, "A")
    precondition(cell(3, "name") == "C", "Missing archive fields must remain last")
    host.rootView = view
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(nanoseconds: 50_000_000)
    precondition(
      table.tableColumns.first(where: { $0.identifier.rawValue == "archive.Block" })?.isHidden
        == true)
    print("PASS: archive metadata columns, numeric sort, nanoseconds and local visibility")
  }
}
