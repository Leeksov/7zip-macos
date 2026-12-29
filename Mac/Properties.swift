import AppKit
import Darwin
import SwiftUI

private struct PropertyRow: Identifiable {
  let id = UUID()
  let key: String
  let value: String
  init(_ key: String, _ value: String) {
    self.key = tr(key)
    self.value = value
  }
}

private struct PropertyTotals {
  var files = 0, folders = 0, skipped = 0
  var bytes: UInt64 = 0, allocated: UInt64 = 0
  var incomplete = false, missingPacked = false

  mutating func add(_ size: Int64, _ stored: Int64) {
    files += 1
    if size < 0 || bytes.addingReportingOverflow(UInt64(size)).overflow {
      incomplete = true
    } else {
      bytes += UInt64(size)
    }
    if stored < 0 || allocated.addingReportingOverflow(UInt64(stored)).overflow {
      missingPacked = true
    } else {
      allocated += UInt64(stored)
    }
  }

  func rows(archive: Bool) -> [PropertyRow] {
    var values = [
      PropertyRow("Files", files.formatted()), PropertyRow("Folders", folders.formatted()),
    ]
    values.append(
      PropertyRow("Size", incomplete ? tr("Unknown") : bytes.formatted() + " " + tr("bytes")))
    if !missingPacked {
      values.append(
        PropertyRow(
          archive ? "Packed Size" : "Size on disk", allocated.formatted() + " " + tr("bytes")))
    }
    if skipped > 0 { values.append(PropertyRow("Unreadable items", skipped.formatted())) }
    return values
  }

  // Resolve children relative to a directory descriptor. Never recurse through a
  // symlink, including one substituted between the stat and open operations.
  mutating func count(_ descriptor: Int32) throws {
    guard descriptor >= 0 else {
      skipped += 1
      return
    }
    guard let dir = fdopendir(descriptor) else {
      close(descriptor)
      skipped += 1
      return
    }
    defer { closedir(dir) }
    while true {
      try Task.checkCancellation()
      errno = 0
      guard let item = readdir(dir) else {
        if errno != 0 { skipped += 1 }
        break
      }
      try withUnsafeBytes(of: &item.pointee.d_name) { raw in
        let name = raw.baseAddress!.assumingMemoryBound(to: CChar.self)
        guard strcmp(name, ".") != 0, strcmp(name, "..") != 0 else { return }
        var st = stat()
        guard fstatat(descriptor, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
          skipped += 1
          return
        }
        if st.st_mode & S_IFMT == S_IFDIR {
          folders += 1
          try count(openat(descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC))
        } else {
          add(st.st_size, st.st_blocks * 512)
        }
      }
    }
  }
}

private struct PropertyRequest {
  let selected: [Entry]
  let directory: String, archive: String, password: String
  let type: String?
  let items: [Entry]

  func local() throws -> [PropertyRow] {
    let paths = selected.isEmpty ? [directory] : selected.map(\.id)
    let roots = Set(paths)
    var totals = PropertyTotals()
    var result = [PropertyRow]()
    if paths.count > 1 { result.append(PropertyRow("Selected items", paths.count.formatted())) }
    for path in paths {
      try Task.checkCancellation()
      if paths.count > 1
        && path.indices.contains(where: {
          path[$0] == "/" && roots.contains(String(path[..<$0]))
        })
      {
        continue
      }
      var st = stat()
      guard lstat(path, &st) == 0 else {
        if paths.count == 1 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        totals.skipped += 1
        continue
      }
      let kind = st.st_mode & S_IFMT
      if paths.count == 1 {
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func time(_ t: timespec) -> String {
          date.string(from: Date(timeIntervalSince1970: Double(t.tv_sec)))
        }
        let title =
          kind == S_IFDIR
          ? "Folder" : kind == S_IFLNK ? "Symbolic link" : kind == S_IFREG ? "File" : "Other"
        result = [
          PropertyRow("Name", (path as NSString).lastPathComponent),
          PropertyRow("Path", path), PropertyRow("Type", tr(title)),
          PropertyRow("Modified", time(st.st_mtimespec)),
          PropertyRow("Created", time(st.st_birthtimespec)),
          PropertyRow("Accessed", time(st.st_atimespec)),
          PropertyRow("Permissions", String(format: "%04o", Int(st.st_mode & 0o7777))),
          PropertyRow("Owner ID", String(st.st_uid)), PropertyRow("Group ID", String(st.st_gid)),
          PropertyRow("Links", String(st.st_nlink)), PropertyRow("Inode", String(st.st_ino)),
        ]
        if kind == S_IFLNK,
          let link = try? FileManager.default.destinationOfSymbolicLink(atPath: path)
        {
          result.append(PropertyRow("Link target", link))
        }
      }
      if kind == S_IFDIR {
        if paths.count > 1 { totals.folders += 1 }
        try totals.count(open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC))
      } else {
        totals.add(st.st_size, st.st_blocks * 512)
      }
    }
    return result + totals.rows(archive: false)
  }

  func archived(_ engine: Engine, generation: UInt64) throws -> [PropertyRow] {
    let only = selected.count == 1 ? selected.first : nil
    var rows = [PropertyRow]()
    if let only {
      rows.append(PropertyRow("Path", only.id))
      if !only.modified.isEmpty { rows.append(PropertyRow("Modified", only.modified)) }
    } else if !selected.isEmpty {
      rows.append(PropertyRow("Selected items", selected.count.formatted()))
    }
    let wanted = Set(selected.map(\.id))
    var totals = PropertyTotals()
    var folders = Set<String>()
    for entry in items {
      try Task.checkCancellation()
      var included = wanted.isEmpty
      for slash in entry.id.indices where entry.id[slash] == "/" {
        let path = String(entry.id[..<slash])
        if wanted.contains(path) { included = true }
        if included && path != only?.id && !path.isEmpty { folders.insert(path) }
      }
      guard included || wanted.contains(entry.id) else { continue }
      if entry.folder {
        if entry.id != only?.id { folders.insert(entry.id) }
      } else {
        totals.add(entry.size, entry.packed)
      }
    }
    totals.folders = folders.count
    rows += totals.rows(archive: true)
    var st = stat()
    guard lstat(archive, &st) == 0 && st.st_mode & S_IFMT == S_IFREG else { return rows }
    var args = ["l", "-slt", "-sccUTF-8"]
    if let type { args.append("-t" + type) }
    if let only, !only.folder {
      args += ["-spd", "--", archive, only.id]
    } else {
      args += ["-x!*", "--", archive]
    }
    let listing = try engine.run(
      args, cwd: directory, password: password, generation: generation, progress: { _ in })
    let halves = listing.components(separatedBy: "\n----------\n")
    func fields(_ block: String, excluding keys: Set<String>) -> [PropertyRow] {
      block.split(separator: "\n").compactMap { line in
        guard let range = line.range(of: " = ") else { return nil }
        let key = String(line[..<range.lowerBound])
        let value = String(line[range.upperBound...])
        guard !value.isEmpty, !keys.contains(key) else { return nil }
        return PropertyRow(key, value)
      }
    }
    if halves.count > 1, only?.folder == false {
      rows += fields(halves[1], excluding: ["Path", "Size", "Packed Size", "Modified"])
    }
    rows.append(PropertyRow("Archive", archive))
    if let header = halves.first, let start = header.range(of: "\n--\n") {
      rows += fields(String(header[start.upperBound...]), excluding: ["Path"])
    }
    return rows
  }
}

struct PropertiesDialog: View {
  @AppStorage("macOS27Style") private var modern = false
  @ObservedObject var panel: Panel
  @Environment(\.dismiss) private var dismiss
  @State private var rows = [PropertyRow]()
  @State private var selection = Set<UUID>()
  @State private var error = ""
  @State private var loading = true
  @State private var engine = Engine()

  private func copy(_ valuesOnly: Bool) {
    let text = rows.filter { selection.isEmpty || selection.contains($0.id) }.map {
      valuesOnly ? $0.value : $0.key + "\t" + $0.value
    }.joined(separator: "\n")
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }

  private var summary: some View {
    let count = panel.selection.count
    let single = count == 1 ? panel.selected.first : nil
    let title =
      single?.name
      ?? (count == 0
        ? (panel.inside ? panel.archive : panel.directory)
        : tr("{0} object(s) selected").replacingOccurrences(of: "{0}", with: count.formatted()))
    let location = panel.inside ? panel.archive : panel.directory
    return HStack(spacing: 12) {
      Image(
        systemName: single?.folder == true
          ? "folder.fill"
          : count > 1
            ? "doc.on.doc.fill" : single == nil && panel.inside ? "doc.zipper" : "doc.fill"
      )
      .font(.system(size: 25)).symbolRenderingMode(.hierarchical).foregroundStyle(Color.accentColor)
      .frame(width: 42, height: 42)
      .background(Color.accentColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 11))
      VStack(alignment: .leading, spacing: 3) {
        Text(verbatim: title).font(.headline)
        if title != location { Text(verbatim: location).font(.callout).foregroundStyle(.secondary) }
      }.lineLimit(1).truncationMode(.middle).textSelection(.enabled)
      Spacer(minLength: 0)
    }
  }

  var body: some View {
    VStack(spacing: modern ? 14 : 9) {
      if modern { summary }
      Table(rows, selection: $selection) {
        TableColumn(tr("Property")) { row in
          if modern {
            Text(verbatim: row.key).fontWeight(.medium).foregroundStyle(.secondary)
          } else {
            Text(verbatim: row.key)
          }
        }.width(min: 110, ideal: modern ? 176 : 155, max: 225)
        TableColumn(tr("Value")) { row in
          Text(verbatim: row.value).lineLimit(1).truncationMode(.middle).help(row.value)
        }
      }
      .tableStyle(.inset(alternatesRowBackgrounds: modern))
      .environment(\.defaultMinListRowHeight, modern ? 28 : 19)
      .clipShape(RoundedRectangle(cornerRadius: modern ? 12 : 0, style: .continuous))
      .overlay {
        if modern {
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(.primary.opacity(0.09))
            .allowsHitTesting(false)
        }
      }
      .overlay { if loading { ProgressView() } }
      .onCopyCommand {
        rows.filter { selection.contains($0.id) }.map {
          NSItemProvider(object: ($0.key + "\t" + $0.value) as NSString)
        }
      }
      if !error.isEmpty { Text(error).textSelection(.enabled).lineLimit(3) }
      HStack {
        Button(tr("Copy")) { copy(false) }.keyboardShortcut("c").disabled(rows.isEmpty)
        Button(tr("Copy value")) { copy(true) }.disabled(selection.isEmpty)
        Spacer()
        Button(tr(loading ? "Cancel" : "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
      }
    }
    .frame(width: modern ? 620 : 560, height: modern ? 476 : 390).modifier(
      DialogWindow(title: tr("Properties"))
    )
    .task {
      let request = PropertyRequest(
        selected: panel.selected, directory: panel.directory, archive: panel.archive,
        password: panel.password, type: panel.archiveType, items: panel.items)
      let worker = engine
      let generation = worker.generation
      let job = Task.detached(priority: .userInitiated) {
        try Task.checkCancellation()
        return try request.archive.isEmpty
          ? request.local() : request.archived(worker, generation: generation)
      }
      await withTaskCancellationHandler {
        do { rows = try await job.value } catch {
          if !Task.isCancelled { self.error = error.localizedDescription }
        }
        loading = false
      } onCancel: {
        job.cancel()
        worker.cancel()
      }
    }
  }
}
