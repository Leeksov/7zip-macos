import Darwin
import SwiftUI

struct Volumes: View {
  @AppStorage("macOS27Style") private var modern = false
  @Environment(\.accessibilityReduceTransparency) private var opaque
  let path: String
  let combine: Bool
  let done: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var directory = ""
  @State private var sizes = "10M"
  @State private var job: Task<Void, Never>?
  @State private var fraction = 0.0
  @State private var errorText = ""
  @State private var preview: VolumeJob.Parts?
  @State private var confirmCount = 0
  private var source: URL { URL(fileURLWithPath: path) }
  private let presets = [
    "10M", "100M", "1000M", "650M - CD", "700M - CD",
    "4092M - FAT", "4480M - DVD", "8128M - DVD DL", "23040M - BD",
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: modern ? 15 : 10) {
      if modern {
        HStack(spacing: 12) {
          Image(systemName: combine ? "square.stack.3d.up.fill" : "scissors")
            .font(.system(size: 23, weight: .medium)).foregroundStyle(Color.accentColor)
            .frame(width: 44, height: 44)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
          VStack(alignment: .leading, spacing: 4) {
            Text(combine ? tr("Combine Files") : tr("Split File")).font(.title3.bold())
            Text(verbatim: source.lastPathComponent).lineLimit(1).truncationMode(.middle)
              .foregroundStyle(.secondary).help(path)
          }
          Spacer()
        }
      } else {
        Text(
          (combine ? tr("Combine Files") : tr("Split File")) + " • " + source.lastPathComponent
        )
        .font(.headline).lineLimit(1).truncationMode(.middle)
      }
      Group {
        Text(combine ? tr("Combine to") : tr("Split to")).fontWeight(modern ? .medium : nil)
        HStack {
          TextField("", text: $directory)
          Button {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.directoryURL = URL(fileURLWithPath: directory)
            if panel.runModal() == .OK, let url = panel.url { directory = url.path }
          } label: {
            if modern {
              Image(systemName: "folder").frame(width: 20).accessibilityLabel(tr("Browse"))
            } else {
              Text("…")
            }
          }.help(tr("Browse"))
        }
        if combine {
          if let preview {
            VStack(alignment: .leading, spacing: 4) {
              Text(preview.name).bold()
              HStack {
                Text(tr("Files:") + " " + String(preview.urls.count))
                Text(
                  tr("Total size:") + " "
                    + ByteCountFormatter.string(
                      fromByteCount: Int64(preview.total), countStyle: .file))
              }
              Text(preview.displayNames.joined(separator: "\n")).textSelection(.enabled)
            }
            .font(.callout).lineLimit(4).truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading).padding(modern ? 12 : 0)
            .background {
              if modern {
                RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.5))
              }
            }
          } else if errorText.isEmpty {
            ProgressView().controlSize(.small)
          }
        } else {
          Text(tr("Split to volumes, bytes")).fontWeight(modern ? .medium : nil)
          HStack {
            TextField("10M", text: $sizes).frame(width: 158)
            Menu(modern ? tr("Split to") : "") {
              ForEach(presets, id: \.self) { value in Button(value) { sizes = value } }
            }.frame(width: modern ? 135 : 30)
          }
        }
      }.disabled(job != nil)
      if job != nil {
        ProgressView(value: fraction) { Text(combine ? tr("Combining…") : tr("Splitting…")) }
      }
      if !errorText.isEmpty {
        Text(errorText).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Spacer()
        Button("OK") { run(approved: 0) }.keyboardShortcut(.defaultAction).disabled(
          job != nil || (combine && preview == nil))
        Button(tr("Cancel")) {
          if let job { job.cancel() } else { dismiss() }
        }.keyboardShortcut(.cancelAction)
      }
    }
    .padding(modern ? 22 : 18).frame(width: modern ? 502 : 482)
    .background {
      if modern {
        if opaque {
          Color(nsColor: .windowBackgroundColor)
        } else {
          Rectangle().fill(.regularMaterial)
        }
      }
    }
    .onAppear { directory = source.deletingLastPathComponent().path }
    .task(id: path) {
      guard combine else { return }
      let input = source
      let scan = Task.detached { try VolumeJob.inspect(input) }
      do {
        let parts = try await withTaskCancellationHandler(
          operation: { try await scan.value }, onCancel: { scan.cancel() })
        try Task.checkCancellation()
        preview = parts
      } catch {
        if !Task.isCancelled { errorText = error.localizedDescription }
      }
    }
    .interactiveDismissDisabled(job != nil)
    .alert(
      tr("Are you sure you want to split file into %@ volumes?").replacingOccurrences(
        of: "%@", with: String(confirmCount)),
      isPresented: Binding(
        get: { confirmCount > 0 }, set: { if !$0 { confirmCount = 0 } })
    ) {
      let count = confirmCount
      Button(tr("Create")) { run(approved: count) }
      Button(tr("Cancel"), role: .cancel) {}
    }
  }

  private func run(approved: Int) {
    let input = source
    let target = directory
    let spec = combine ? nil : sizes
    let checked = preview
    errorText = ""
    fraction = 0
    job = Task { @MainActor in
      let worker = Task.detached(priority: .userInitiated) {
        try VolumeJob.transfer(input, target, spec, approved, preview: checked) { value in
          DispatchQueue.main.async { fraction = value }
        }
      }
      defer { job = nil }
      do {
        try await withTaskCancellationHandler(
          operation: { try await worker.value },
          onCancel: { worker.cancel() })
        dismiss()
        done()
      } catch VolumeJob.confirm(let count) {
        confirmCount = count
      } catch is CancellationError {
        dismiss()
      } catch {
        errorText = error.localizedDescription
      }
    }
  }
}

enum VolumeJob: LocalizedError {
  case message(String)
  case confirm(Int)
  var errorDescription: String? {
    if case .message(let text) = self { return text }
    return nil
  }

  static func parse(_ text: String) throws -> [Int] {
    let invalid = message(
      tr("Enter a positive size in bytes or use the suffix K, M, G or T."))
    var tokens = text.uppercased().prefix { $0 != "-" }.split(whereSeparator: \.isWhitespace)[...]
    var result: [Int] = []
    while let token = tokens.popFirst() {
      let digits = token.prefix(while: \.isNumber)
      guard var size = Int(digits), size > 0 else { throw invalid }
      var unit = String(token.dropFirst(digits.count))
      if unit.isEmpty, let next = tokens.first, next.first?.isLetter == true {
        unit = String(tokens.removeFirst())
      }
      if unit.hasSuffix("B") { unit.removeLast() }
      guard let power = ["", "K", "M", "G", "T"].firstIndex(of: unit),
        size <= Int.max >> (10 * power)
      else { throw invalid }
      size <<= 10 * power
      result.append(size)
    }
    guard !result.isEmpty else { throw invalid }
    return result
  }

  struct Parts: Equatable {
    let name: String
    let urls: [URL]
    let sizes: [Int]
    let total: Int

    var displayNames: [String] {
      let names = urls.prefix(2).map(\.lastPathComponent)
      guard let last = urls.last, urls.count > 2 else { return names }
      return names + (urls.count > 3 ? ["…"] : []) + [last.lastPathComponent]
    }
  }

  private static func length(_ url: URL) throws -> Int {
    let values = try url.resourceValues(forKeys: [
      .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
    ])
    guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize
    else { throw message(tr("Select a regular file.")) }
    return size
  }

  // Match CSplitVolName in CPP/7zip/Archive/Common/MultiStream.h. Work in
  // ASCII suffix bytes to support widths larger than a machine integer.
  static func inspect(_ source: URL) throws -> Parts {
    let file = source.lastPathComponent
    let alpha = file.lowercased().hasSuffix("aa")
    let prefix: String
    let first: [UInt8]
    if alpha {
      prefix = String(file.reversed().drop(while: { $0 == "a" || $0 == "A" }).reversed())
      first = Array(file.dropFirst(prefix.count).utf8)
    } else {
      let ext = file.reversed().prefix(while: { $0 != "." }).reversed()
      guard ext.count >= 2, ext.count < file.count, ext.dropLast().allSatisfy({ $0 == "0" }),
        ext.last == "0" || ext.last == "1"
      else { throw message(tr("Select only first part of split file")) }
      prefix = String(file.dropLast(ext.count))
      first = Array(String(ext).utf8)
    }
    let stem = prefix.hasSuffix(".") ? String(prefix.dropLast()) : prefix
    let name = stem.isEmpty ? "file" : stem
    guard name != ".", name != ".." else {
      throw message(tr("Cannot detect file as part of split file"))
    }
    let zero: UInt8 = alpha ? first.last! : 48
    let base: UInt8 = alpha ? 26 : 10
    let parent = source.deletingLastPathComponent()
    var pieces = [([UInt8], URL)]()
    for item in try FileManager.default.contentsOfDirectory(
      at: parent, includingPropertiesForKeys: nil)
    {
      try Task.checkCancellation()
      let filename = item.lastPathComponent
      guard filename.hasPrefix(prefix) else { continue }
      let suffix = Array(filename.dropFirst(prefix.count).utf8)
      guard suffix.count >= first.count else { continue }
      if alpha {
        let extra = suffix.count - first.count
        guard extra.isMultiple(of: 2), suffix.prefix(extra / 2).allSatisfy({ ($0 | 32) == 122 }),
          suffix.allSatisfy({ (97...122).contains($0 | 32) })
        else { continue }
      } else {
        guard suffix.allSatisfy({ (48...57).contains($0) }),
          suffix.count == first.count || suffix.first != 48
        else { continue }
      }
      pieces.append((suffix, item))
    }
    pieces.sort { a, b in
      if a.0.count != b.0.count { return a.0.count < b.0.count }
      return a.0.lexicographicallyPrecedes(b.0)
    }
    var expected = first
    var skipIndex = 0
    var urls = [URL]()
    var sizes = [Int]()
    var total = 0
    for (index, piece) in pieces.enumerated() {
      let (suffix, item) = piece
      try Task.checkCancellation()
      // A sequence beginning at .001 does not include a sibling .000.
      if !alpha && suffix.count == first.count && suffix.lexicographicallyPrecedes(first) {
        continue
      }
      if suffix != expected {
        throw message(
          tr("Volume %@ is missing.").replacingOccurrences(
            of: "%@", with: prefix + String(decoding: expected, as: UTF8.self)))
      }
      let size = try length(item)
      guard size <= Int.max - total else { throw message(tr("File too large.")) }
      urls.append(item)
      sizes.append(size)
      total += size

      // GNU split can grow the suffix by two characters at the rollover:
      // yz -> zaaa. Fixed-width sequences instead continue with za.
      var carry = true
      for i in expected.indices.reversed() {
        let start: UInt8 = alpha ? (expected[i] >= 97 ? 97 : 65) : 48
        if expected[i] == start + base - 1 {
          expected[i] = start
          continue
        }
        expected[i] += 1
        carry = false
        if i == skipIndex && expected[i] == start + base - 1 {
          let next = pieces[(index + 1)...].first
          if skipIndex > 0 || (next?.0.count ?? 0) > expected.count {
            expected += [zero, zero]
            skipIndex += 1
          }
        }
        break
      }
      if carry && !alpha {
        expected.insert(49, at: 0)
        skipIndex = -1
      }
    }
    guard urls.count > 1, total > 0 else {
      throw message(tr("Cannot find more than one part of split file"))
    }
    return Parts(name: name, urls: urls, sizes: sizes, total: total)
  }

  static func transfer(
    _ source: URL, _ destination: String, _ spec: String?, _ approved: Int,
    preview: Parts? = nil, progress: (Double) -> Void
  ) throws {
    let fm = FileManager.default
    let path = (destination as NSString).expandingTildeInPath
    guard path.hasPrefix("/") else { throw message(tr("Select destination folder.")) }
    let folder = URL(fileURLWithPath: path, isDirectory: true)
    let base = source.lastPathComponent
    var inputs = [(URL, Int)]()
    var outputs = [(name: String, size: Int)]()
    var total = 0
    if let spec {
      total = try length(source)
      let sizes = try parse(spec)
      var remaining = total
      var count = 0
      for n in sizes.dropLast() where remaining > 0 {
        remaining -= min(n, remaining)
        count += 1
      }
      if remaining > 0 { count += 1 + (remaining - 1) / sizes.last! }
      guard count > 1 else {
        throw message(tr("Volume size must be smaller than size of original file"))
      }
      if count >= 100 && count != approved { throw confirm(count) }
      let width = max(3, String(count).count)
      remaining = total
      for i in 0..<count {
        try Task.checkCancellation()
        let n = min(remaining, sizes[min(i, sizes.count - 1)])
        outputs.append((base + "." + String(format: "%0*ld", Int32(width), i + 1), n))
        remaining -= n
      }
    } else {
      let parts = try inspect(source)
      if let preview, preview != parts { throw message(tr("Volume size changed.")) }
      inputs = Array(zip(parts.urls, parts.sizes))
      total = parts.total
      outputs = [(parts.name, total)]
    }

    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let staging = folder.appendingPathComponent(".7zip-" + UUID().uuidString)
    try fm.createDirectory(
      at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: staging) }
    var written = 0
    var lastUpdate = Date.distantPast
    func copy(_ input: FileHandle, _ output: FileHandle, _ amount: Int) throws {
      var left = amount
      while left > 0 {
        try Task.checkCancellation()
        guard let chunk = try input.read(upToCount: min(1 << 20, left)), !chunk.isEmpty
        else { throw message(tr("Unexpected end of data")) }
        try output.write(contentsOf: chunk)
        left -= chunk.count
        written += chunk.count
        if Date().timeIntervalSince(lastUpdate) > 0.06 || written == total {
          progress(Double(written) / Double(total))
          lastUpdate = Date()
        }
      }
    }
    let single = spec == nil ? nil : try FileHandle(forReadingFrom: source)
    defer { try? single?.close() }
    for (name, amount) in outputs {
      try Task.checkCancellation()
      if fm.fileExists(atPath: folder.appendingPathComponent(name).path) {
        throw message(tr("File “%@” already exists.").replacingOccurrences(of: "%@", with: name))
      }
      let temp = staging.appendingPathComponent(name)
      try Data().write(to: temp, options: .withoutOverwriting)
      let out = try FileHandle(forWritingTo: temp)
      if let single {
        try copy(single, out, amount)
      } else {
        for (part, n) in inputs {
          let input = try FileHandle(forReadingFrom: part)
          defer { try? input.close() }
          guard try input.seekToEnd() == UInt64(n) else {
            throw message(tr("Volume size changed."))
          }
          try input.seek(toOffset: 0)
          try copy(input, out, n)
        }
        guard written == total else { throw message(tr("Volume size changed.")) }
      }
      try out.close()
    }
    try Task.checkCancellation()
    // Publish only complete files. RENAME_EXCL also protects competing destination writes.
    for (name, _) in outputs {
      let from = staging.appendingPathComponent(name)
      let to = folder.appendingPathComponent(name)
      guard renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 else {
        throw message(
          tr("Could not save “%@”.").replacingOccurrences(of: "%@", with: name) + " "
            + String(cString: strerror(errno)))
      }
    }
  }
}
