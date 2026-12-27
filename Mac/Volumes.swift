import Darwin
import SwiftUI

struct Volumes: View {
  let path: String
  let combine: Bool
  let done: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var directory = ""
  @State private var sizes = "10M"
  @State private var job: Task<Void, Never>?
  @State private var fraction = 0.0
  @State private var errorText = ""
  @State private var confirmCount = 0
  private var source: URL { URL(fileURLWithPath: path) }
  private let presets = [
    "10M", "100M", "1000M", "650M - CD", "700M - CD",
    "4092M - FAT", "4480M - DVD", "8128M - DVD DL", "23040M - BD",
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(
        (combine ? tr("Combine Files") : tr("Split File")) + " • " + source.lastPathComponent
      )
      .font(.headline).lineLimit(1).truncationMode(.middle)
      Group {
        Text(combine ? tr("Combine to") : tr("Split to"))
        HStack {
          TextField("", text: $directory)
          Button("…") {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.directoryURL = URL(fileURLWithPath: directory)
            if panel.runModal() == .OK, let url = panel.url { directory = url.path }
          }
        }
        if combine {
          Text(
            tr("Consecutively numbered volumes will be combined into “%@”.")
              .replacingOccurrences(
                of: "%@", with: source.deletingPathExtension().lastPathComponent)
          )
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
          Text(tr("Split to volumes, bytes"))
          HStack {
            TextField("10M", text: $sizes).frame(width: 158)
            Menu("") {
              ForEach(presets, id: \.self) { value in Button(value) { sizes = value } }
            }.frame(width: 30)
          }
        }
      }.disabled(job != nil)
      if job != nil { ProgressView(value: fraction) }
      if !errorText.isEmpty {
        Text(errorText).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Spacer()
        Button("OK") { run(approved: 0) }.keyboardShortcut(.defaultAction).disabled(job != nil)
        Button(tr("Cancel")) {
          if let job { job.cancel() } else { dismiss() }
        }.keyboardShortcut(.cancelAction)
      }
    }
    .padding(18).frame(width: 482)
    .onAppear { directory = source.deletingLastPathComponent().path }
    .interactiveDismissDisabled(job != nil)
    .alert(
      tr("Are you sure you want to split file into %@ volumes?").replacingOccurrences(of: "%@", with: String(confirmCount)),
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
    errorText = ""
    fraction = 0
    job = Task { @MainActor in
      let worker = Task.detached(priority: .userInitiated) {
        try VolumeJob.transfer(input, target, spec, approved) { value in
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

  // A nil size specification joins a numeric sequence.
  static func transfer(
    _ source: URL, _ destination: String, _ spec: String?, _ approved: Int,
    progress: (Double) -> Void
  ) throws {
    let fm = FileManager.default
    let path = (destination as NSString).expandingTildeInPath
    guard path.hasPrefix("/") else { throw message(tr("Select destination folder.")) }
    let folder = URL(fileURLWithPath: path, isDirectory: true)
    let base = source.lastPathComponent
    func length(_ url: URL) throws -> Int {
      let values = try url.resourceValues(forKeys: [
        .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
      ])
      guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize
      else { throw message(tr("Select a regular file.")) }
      return size
    }

    var inputs = [URL]()
    var outputs = [(name: String, size: Int)]()
    var total = 0
    if let spec {
      inputs = [source]
      total = try length(source)
      let sizes = try parse(spec)
      var remaining = total
      var count = 0
      for n in sizes.dropLast() where remaining > 0 {
        remaining -= min(n, remaining)
        count += 1
      }
      if remaining > 0 { count += 1 + (remaining - 1) / sizes.last! }
      guard count > 1 else { throw message(tr("Volume size must be smaller than size of original file")) }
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
      let suffix = source.pathExtension
      let name = source.deletingPathExtension().lastPathComponent
      guard suffix.count >= 2, Int(suffix) == 1, name != ".", name != "..", !name.isEmpty
      else { throw message(tr("Select only first part of split file")) }
      let parent = source.deletingLastPathComponent()
      let prefix = name + "."
      var parts = [(Int, URL)]()
      for item in try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil) {
        try Task.checkCancellation()
        let file = item.lastPathComponent
        guard file.hasPrefix(prefix), let i = Int(file.dropFirst(prefix.count)), i > 0,
          file == prefix + String(format: "%0*ld", Int32(suffix.count), i)
        else { continue }
        parts.append((i, item))
      }
      for (i, url) in parts.sorted(by: { $0.0 < $1.0 }) {
        guard i == inputs.count + 1 else {
          throw message(
            tr("Volume %@ is missing.").replacingOccurrences(
              of: "%@", with: String(inputs.count + 1)))
        }
        inputs.append(url)
        let size = try length(url)
        guard size <= Int.max - total else { throw message(tr("File too large.")) }
        total += size
      }
      guard inputs.count > 1, total > 0 else {
        throw message(tr("Cannot find more than one part of split file"))
      }
      outputs = [(name, total)]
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
        for part in inputs {
          let input = try FileHandle(forReadingFrom: part)
          defer { try? input.close() }
          let n = try length(part)
          guard n <= total - written else { throw message(tr("Volume size changed.")) }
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
