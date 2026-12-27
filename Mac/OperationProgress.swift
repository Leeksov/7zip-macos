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
    let n = Int(max(0, elapsed))
    return String(format: "%02d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
  }
}

struct OperationProgress: View {
  let title: String
  let status: String
  let started: Date
  let cancel: () -> Void
  @Environment(\.colorScheme) private var mode
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var compact = false
  @State private var cancelling = false
  @State private var reading = OperationReading("")

  private var percentLabel: String {
    reading.percent.map { "\($0)%" } ?? ""
  }

  @ViewBuilder private var bar: some View {
    if let percent = reading.percent {
      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Rectangle().fill(Color(white: mode == .dark ? 0.095 : 0.91))
          Rectangle().fill(Color(red: 0.025, green: 0.69, blue: 0.32))
            .frame(width: proxy.size.width * Double(percent) / 100)
            .animation(reduceMotion ? nil : .linear(duration: 0.11), value: percent)
        }
        .overlay(Rectangle().strokeBorder(.gray.opacity(0.65)))
      }.frame(height: compact ? 6 : 20)
        .accessibilityElement().accessibilityLabel(title).accessibilityValue(percentLabel)
    } else {
      ProgressView().progressViewStyle(.linear).tint(.green).accessibilityLabel(title)
    }
  }

  private func field(_ label: String, _ value: String) -> some View {
    HStack {
      Text(label).lineLimit(1).minimumScaleFactor(0.7)
      Spacer(minLength: 4)
      Text(value).monospacedDigit()
    }
  }

  private var statistics: some View {
    TimelineView(.periodic(from: started, by: 1)) { context in
      let elapsed = context.date.timeIntervalSince(started)
      VStack(spacing: 5) {
        field(tr("Elapsed time:"), OperationReading.duration(elapsed))
        if let percent = reading.percent, percent > 0, percent < 100, elapsed >= 2 {
          let remaining = elapsed * Double(100 - percent) / Double(percent)
          field(tr("Remaining time:"), "≈ " + OperationReading.duration(remaining))
        }
        if let count = reading.fileCount { field(tr("Files:"), count.formatted()) }
        if let size = reading.processedMiB { field(tr("Processed:"), size.formatted() + " MiB") }
      }
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 7) {
        Text(title).lineLimit(1).truncationMode(.middle).fontWeight(.semibold)
        Spacer()
        Text(percentLabel).monospacedDigit()
        Button {
          compact.toggle()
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
        HStack {
          Spacer()
          Button(tr("Cancel")) {
            cancelling = true
            cancel()
          }.buttonStyle(DialogButton()).disabled(cancelling)
        }
      }.padding(12)
    }
    .font(.system(size: 12))
    .frame(maxWidth: compact ? 286 : 444)
    .background(Color(white: mode == .dark ? 0.165 : 0.941))
    .overlay(Rectangle().strokeBorder(Color.gray.opacity(0.75)))
    .shadow(color: .black.opacity(0.18), radius: 11, y: 4)
    .padding(.horizontal, 10)
    .onChange(of: status, initial: true) { _, chunk in
      let next = OperationReading(chunk)
      if next != OperationReading("") { reading = next }
    }
  }
}
