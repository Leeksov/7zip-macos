import AppKit
import SwiftUI

// Match Panel.Entry without depending on the C++ backend or a built app.
struct Entry: Identifiable, Hashable {
  let id: String, name: String, folder: Bool, size: Int64, packed: Int64, modified: String,
    attributes: String, crc: String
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
  }
}
