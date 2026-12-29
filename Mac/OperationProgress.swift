import SwiftUI

/// CPercentPrinter prints a percentage, or whole MiB when the total size is unknown.
/// Its Unix implementation erases the previous reading with backspaces.
struct OperationReading: Equatable {
  var percent: Int?
  var processedMiB: UInt64?
  var fileCount: UInt64?
  var detail = ""

  init(_ chunk: String) {
    for line in chunk.split(whereSeparator: { $0 == "\u{8}" || $0.isNewline }).reversed() {
      let text = line.trimmingCharacters(in: .whitespaces)
      if text.isEmpty { continue }
      let fields = text.split(maxSplits: 1, whereSeparator: \.isWhitespace)
      guard let first = fields.first else { continue }
      if first.last == "%", let n = Int(first.dropLast()), (0...100).contains(n) {
        percent = n
      } else if first.last == "M", let size = UInt64(first.dropLast()) {
        processedMiB = size
      } else {
        detail = text
        return
      }
      if fields.count == 2 {
        let rest = fields[1].split(maxSplits: 1, whereSeparator: \.isWhitespace)
        if let n = rest.first.flatMap({ UInt64($0) }) {
          fileCount = n
          detail = rest.count == 2 ? String(rest[1]) : ""
        } else {
          detail = String(fields[1])
        }
      }
      return
    }
  }

  static func duration(_ elapsed: TimeInterval) -> String {
    let n = Int(min(3_599_999, max(0, elapsed)))
    return String(format: "%02d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
  }
}

/// Time is charged to an operation only while its subprocess is running.
struct OperationClock {
  private var stoppedAt: Date?
  private var excluded: TimeInterval = 0
  var paused: Bool { stoppedAt != nil }

  mutating func setPaused(_ value: Bool, at now: Date = Date()) {
    guard value != paused else { return }
    if let stoppedAt { excluded += max(0, now.timeIntervalSince(stoppedAt)) }
    stoppedAt = value ? now : nil
  }

  func elapsed(since start: Date, at now: Date) -> TimeInterval {
    max(0, (stoppedAt ?? now).timeIntervalSince(start) - excluded)
  }
}

/// Parse only complete, labelled 7zz records. A scan of an archive reports the
/// input archive's length, which is not the selected members' uncompressed size.
struct OperationSummary {
  var total: UInt64?
  var packed: UInt64?
  var files: UInt64?
  var errors: Int = 0
  var seconds: Double?
  var isUpdate = false
  var complete = false
  var messages = [String]()
  var reading = OperationReading("")
  var scanned: UInt64?
  private var retained: UInt64 = 0
  private var adding = false
  private var extracting = false

  init(_ output: String) {
    for raw in output.split(whereSeparator: { $0 == "\u{8}" || $0.isNewline }) {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if line.isEmpty { continue }
      let next = OperationReading(line)
      if next.percent != nil || next.processedMiB != nil {
        reading = next
        continue
      }
      messages.append(line)
      func after(_ prefix: String) -> UInt64? {
        guard line.hasPrefix(prefix) else { return nil }
        return UInt64(
          line.dropFirst(prefix.count).drop(while: \.isWhitespace).prefix(while: \.isNumber))
      }
      func bytes(_ text: String) -> UInt64? {
        guard let range = text.range(of: " bytes") else { return nil }
        return text[..<range.lowerBound].split(whereSeparator: \.isWhitespace).last.flatMap {
          UInt64($0)
        }
      }
      if line.hasPrefix("Add new data to archive:") {
        total = bytes(line)
        adding = true
        complete = false
        files = nil
        reading = OperationReading("")
      } else if line.hasPrefix("Keep old data in archive:") {
        retained = bytes(line) ?? 0
        isUpdate = true
      } else if line.hasPrefix("Extracting archive:") || line.hasPrefix("Testing archive:") {
        total = nil
        packed = nil
        files = nil
        scanned = nil
        complete = false
        extracting = true
        reading = OperationReading("")
      } else if let size = after("Archive size:") {
        packed = size
      } else if let size = after("Compressed:") {
        packed = size
      } else if let size = after("Physical Size = ") {
        scanned = size
      } else if let size = after("Size:") {
        total = size
      } else if let count = after("Files:") ?? after("Files read from disk:") {
        files = count
      } else if line.hasPrefix("ERROR:") || line.hasPrefix("ERROR ") {
        errors += 1
      } else if line.hasPrefix("Global  Time =") {
        let terms = line.split(whereSeparator: \.isWhitespace)
        if terms.count > 3, let value = Double(terms[3]), value.isFinite, value > 0 {
          seconds = value
        }
      } else if line == "Everything is Ok" {
        complete = true
      } else if !extracting && !adding && line.first?.isNumber == true && line.contains(" file") {
        scanned = bytes(line)
      }
    }
  }

  var ratio: String? {
    guard !extracting, adding, let total, let packed else { return nil }
    let original = Double(total) + Double(retained)
    guard original > 0 else { return nil }
    return String(format: "%.1f %%", 100 * Double(packed) / original)
  }
  var processed: Double? {
    if complete, let total { return Double(total) }
    if let mib = reading.processedMiB { return Double(mib) * 1_048_576 }
    if let total, let percent = reading.percent { return Double(total) * Double(percent) / 100 }
    return nil
  }
  static func length(_ bytes: Double) -> String {
    if bytes < 1024 { return String(format: "%.0f B", bytes) }
    if bytes < 1_048_576 { return String(format: "%.1f KiB", bytes / 1024) }
    if bytes < 1_073_741_824 { return String(format: "%.1f MiB", bytes / 1_048_576) }
    return String(format: "%.2f GiB", bytes / 1_073_741_824)
  }
}

struct OperationLog: View {
  @AppStorage("macOS27Style") private var modern = false
  let log: String
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    let report = OperationSummary(log)
    let plain = report.messages.joined(separator: "\n")
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        if let n = report.files { Text(tr("Files:") + " " + n.formatted()) }
        if let raw = report.total {
          Text(tr("Processed:") + " " + OperationSummary.length(Double(raw)))
        }
        if let packed = report.packed {
          Text(tr("Compressed size:") + " " + OperationSummary.length(Double(packed)))
        }
        if let ratio = report.ratio { Text(tr("Compression ratio:") + " " + ratio) }
      }.lineLimit(1).minimumScaleFactor(0.7)
      if let seconds = report.seconds {
        HStack {
          Text(tr("Elapsed time:") + String(format: " %.3f s", seconds))
          if let bytes = report.processed {
            Text(tr("Speed:") + " " + OperationSummary.length(bytes / seconds) + "/s")
          }
        }
      }
      ScrollView([.horizontal, .vertical]) {
        Text(verbatim: plain).textSelection(.enabled).font(.system(size: 12, design: .monospaced))
          .fixedSize().padding(8)
      }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: modern ? 12 : 0))
        .overlay(
          RoundedRectangle(cornerRadius: modern ? 12 : 0).strokeBorder(
            .gray.opacity(modern ? 0.18 : 0.55)))
      HStack {
        Button(tr("Copy")) {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(plain, forType: .string)
        }
        Button(tr("Save…")) {
          let panel = NSSavePanel()
          panel.nameFieldStringValue = "7-Zip.log"
          if panel.runModal() == .OK, let file = panel.url {
            do { try plain.write(to: file, atomically: true, encoding: .utf8) } catch {
              NSAlert(error: error).runModal()
            }
          }
        }
        Spacer()
        Button(tr("Close")) { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.frame(width: modern ? 680 : 650, height: modern ? 406 : 380).modifier(
      DialogWindow(title: tr("Last operation")))
  }
}

struct OperationProgress: View {
  @AppStorage("macOS27Style") private var modern = false
  let title: String
  let status: String
  let started: Date
  let cancel: () -> Void
  /// The subprocess is the source of truth. A completed process cannot be paused.
  var pause: (() -> Bool)? = nil
  var background: ((Bool) -> Void)? = nil
  @Environment(\.colorScheme) private var mode
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var compact = false
  @State private var cancelling = false
  @State private var summary = OperationSummary("")
  private var reading: OperationReading { summary.reading }
  @State private var clock = OperationClock()

  private var percentLabel: String {
    reading.percent.map { "\($0)%" } ?? ""
  }

  @ViewBuilder private var bar: some View {
    if let percent = reading.percent {
      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Rectangle().fill(Color(white: mode == .dark ? 0.095 : 0.91))
          Rectangle().fill(clock.paused ? Color.orange : Color(red: 0.025, green: 0.69, blue: 0.32))
            .frame(width: proxy.size.width * Double(percent) / 100)
            .animation(reduceMotion ? nil : .linear(duration: 0.11), value: percent)
        }
        .overlay(Rectangle().strokeBorder(.gray.opacity(0.65)))
      }.frame(height: compact ? 6 : 20)
        .accessibilityElement().accessibilityLabel(title).accessibilityValue(percentLabel)
    } else if clock.paused {
      Divider().overlay(Color.orange).accessibilityLabel(tr("Paused"))
    } else {
      ProgressView().progressViewStyle(.linear).tint(.green).accessibilityLabel(title)
    }
  }

  private func field(_ label: String, _ value: String) -> some View {
    HStack {
      Text(label).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(
        modern ? Color.secondary : Color.primary)
      Spacer(minLength: 4)
      Text(value).monospacedDigit()
    }
  }

  private var statistics: some View {
    TimelineView(.periodic(from: started, by: 1)) { context in
      let elapsed = clock.elapsed(since: started, at: context.date)
      let total = summary.total.map { OperationSummary.length(Double($0)) }
      let packed = (summary.packed ?? summary.scanned).map { OperationSummary.length(Double($0)) }
      let bytes = summary.processed
      let estimate = !summary.complete && reading.percent != nil ? "≈ " : ""
      let processed = bytes.map { estimate + OperationSummary.length($0) }
      let speed =
        elapsed >= 1 ? bytes.map { estimate + OperationSummary.length($0 / elapsed) + "/s" } : nil
      let remaining = reading.percent.flatMap { n -> String? in
        if n <= 0 || elapsed < 2 { return nil }
        return "≈ " + OperationReading.duration(elapsed * Double(100 - n) / Double(n))
      }
      HStack(alignment: .top, spacing: 14) {
        VStack(spacing: 5) {
          field(tr("Elapsed time:"), OperationReading.duration(elapsed))
          field(tr("Remaining time:"), remaining ?? "—")
          field(tr("Files:"), (summary.files ?? reading.fileCount)?.formatted() ?? "—")
          field(tr("Errors:"), summary.errors.formatted())
        }
        VStack(spacing: 5) {
          field(tr("Total size:"), total ?? "—")
          field(tr("Speed:"), speed ?? "—")
          field(tr("Processed:"), processed ?? "—")
          field(tr("Compressed size:"), packed ?? "—")
          field(tr("Compression ratio:"), summary.ratio ?? "—")
        }
      }.lineLimit(1).minimumScaleFactor(0.65)
    }
  }

  @ViewBuilder private var modernBar: some View {
    if clock.paused && reading.percent == nil {
      Capsule().fill(.orange.opacity(0.6)).frame(height: 5)
    } else {
      if let percent = reading.percent {
        GeometryReader { proxy in
          Capsule().fill(.quaternary)
            .overlay(alignment: .leading) {
              Capsule().fill(clock.paused ? Color.orange : Color.accentColor)
                .frame(width: proxy.size.width * Double(percent) / 100)
                .animation(reduceMotion ? nil : .linear(duration: 0.12), value: percent)
            }
        }.frame(height: 6).accessibilityElement().accessibilityLabel(title).accessibilityValue(
          percentLabel)
      } else {
        ProgressView().progressViewStyle(.linear).accessibilityLabel(title)
      }
    }
  }

  private var modernButtons: some View {
    HStack(spacing: 8) {
      if let background {
        Button {
          compact.toggle()
          background(compact)
        } label: {
          Label(
            tr(compact ? "Foreground" : "Background"),
            systemImage: compact ? "arrow.up.forward.square" : "arrow.down.backward.square")
        }.labelStyle(.iconOnly).help(tr(compact ? "Foreground" : "Background"))
      }
      Spacer(minLength: 2)
      if let pause {
        Button {
          clock.setPaused(pause())
        } label: {
          Label(
            tr(clock.paused ? "Continue" : "Pause"),
            systemImage: clock.paused ? "play.fill" : "pause.fill")
        }
      }
      Button(tr("Cancel")) {
        cancelling = true
        cancel()
        clock.setPaused(false)
      }
    }.buttonStyle(.bordered).disabled(cancelling).lineLimit(1)
      .minimumScaleFactor(0.7)
  }

  @ViewBuilder private var modernPanel: some View {
    let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
    let inner = VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 9) {
        Image(systemName: clock.paused ? "pause.fill" : "archivebox.fill")
          .foregroundStyle(clock.paused ? Color.orange : Color.accentColor)
          .font(.title3)
        Text(clock.paused ? tr("Paused") : title).font(.headline)
          .lineLimit(1).truncationMode(.middle)
        Spacer()
        Text(percentLabel).monospacedDigit().font(.headline)
        Button {
          compact.toggle()
          background?(compact)
        } label: {
          Image(systemName: compact ? "chevron.down" : "chevron.up")
            .frame(width: 18, height: 20)
        }.buttonStyle(.plain).foregroundStyle(.secondary)
          .accessibilityLabel(tr(compact ? "Foreground" : "Background"))
      }
      modernBar
      if !compact {
        if !reading.detail.isEmpty {
          Text(reading.detail).font(.subheadline).lineLimit(1).truncationMode(.middle)
            .help(reading.detail)
        }
        statistics.font(.system(size: 12))
        if !summary.messages.isEmpty {
          ScrollView([.horizontal, .vertical]) {
            Text(verbatim: summary.messages.suffix(4).joined(separator: "\n"))
              .font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled).fixedSize()
              .padding(7)
          }.frame(maxWidth: .infinity, minHeight: 38, maxHeight: 58, alignment: .topLeading)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        }
      }
      modernButtons
    }.padding(17).frame(maxWidth: compact ? 340 : 498)
      .font(.body)
    Group {
      #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
          inner.background(.regularMaterial, in: shape).glassEffect(.regular, in: shape)
        } else {
          inner.background(.regularMaterial, in: shape)
        }
      #else
        inner.background(.regularMaterial, in: shape)
      #endif
    }.overlay(shape.strokeBorder(.quaternary))
      .shadow(color: .black.opacity(0.16), radius: 20, y: 10)
      .padding(.horizontal, 10)
  }

  private var classicPanel: some View {
    VStack(spacing: 0) {
      HStack(spacing: 7) {
        if clock.paused {
          Label(tr("Paused"), systemImage: "pause.fill").foregroundStyle(
            mode == .dark ? .yellow : .primary)
        }
        Text(title).lineLimit(1).truncationMode(.middle).fontWeight(.semibold)
        Spacer()
        Text(percentLabel).monospacedDigit()
        Button {
          compact.toggle()
          background?(compact)
        } label: {
          Image(systemName: compact ? "chevron.down" : "chevron.up")
            .frame(width: 23, height: 23).contentShape(Rectangle())
        }.buttonStyle(.plain)
          .accessibilityLabel(tr(compact ? "Foreground" : "Background"))
      }
      .padding(.horizontal, 12).frame(height: 32)
      .background(Color(white: mode == .dark ? 0.12 : 1))
      VStack(alignment: .leading, spacing: 10) {
        if !compact {
          statistics
          if !reading.detail.isEmpty {
            Text(reading.detail).lineLimit(1).truncationMode(.middle).help(reading.detail)
          }
        }
        bar
        if !compact && !summary.messages.isEmpty {
          ScrollView([.horizontal, .vertical]) {
            Text(verbatim: summary.messages.suffix(4).joined(separator: "\n"))
              .font(.system(size: 10, design: .monospaced)).textSelection(.enabled).fixedSize()
              .padding(4)
          }.frame(maxWidth: .infinity, minHeight: 44, maxHeight: 58, alignment: .topLeading)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(Rectangle().strokeBorder(.gray.opacity(0.55)))
        }
        HStack {
          if let background {
            Button(tr(compact ? "Foreground" : "Background")) {
              compact.toggle()
              background(compact)
            }.buttonStyle(DialogButton(width: 92)).disabled(cancelling)
          }
          Spacer(minLength: 0)
          if let pause {
            Button(tr(clock.paused ? "Continue" : "Pause")) {
              clock.setPaused(pause())
            }.buttonStyle(DialogButton()).disabled(cancelling)
          }
          Button(tr("Cancel")) {
            cancelling = true
            cancel()
            clock.setPaused(false)
          }.buttonStyle(DialogButton()).disabled(cancelling)
        }
      }.padding(12)
    }
    .font(.system(size: 12))
    .frame(maxWidth: compact ? 320 : 485)
    .background(Color(white: mode == .dark ? 0.165 : 0.941))
    .overlay(Rectangle().strokeBorder(Color.gray.opacity(0.75)))
    .shadow(color: .black.opacity(0.18), radius: 11, y: 4)
    .padding(.horizontal, 10)
  }
  var body: some View {
    Group {
      if modern { modernPanel } else { classicPanel }
    }
    .onChange(of: status, initial: true) { _, chunk in
      summary = OperationSummary(chunk)
    }.onDisappear { if compact { background?(false) } }
  }
}
