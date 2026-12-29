import SwiftUI

/// Text-mode parser retained for standard unmodified 7zz benchmark transcripts.
/// The graphical dialog consumes the typed callback stream in BenchmarkReport.
struct BenchmarkResults {
  var current = [String]()
  var average = [String]()
  var total = [String]()
  var completed = 0
  var cpu = ""
  var version = ""
  var ram = "—"
  var dictionary = "—"
  static func size(_ power: Int) -> String {
    power < 20 ? "\(1 << (power - 10)) KiB" : "\(1 << (power - 20)) MiB"
  }
  private var sums = [Int](repeating: 0, count: 8)
  private var nextIsCPU = false
  private var partial = ""
  init(_ output: String) {
    append(output, final: true)
  }
  mutating func append(_ chunk: String, final: Bool = false) {
    partial += chunk
    let output: String
    if final {
      output = partial
      partial = ""
    } else if let end = partial.lastIndex(of: "\n") {
      output = String(partial[...end])
      partial = String(partial[partial.index(after: end)...])
    } else {
      return
    }
    for line in output.split(whereSeparator: \.isNewline) {
      if nextIsCPU { cpu = String(line) }
      nextIsCPU = line.hasPrefix("PageSize:")
      if line.hasPrefix("7-Zip") { version = String(line.prefix(while: { $0 != ":" })) }
      let fields = line.split(whereSeparator: { $0.isWhitespace || $0 == "|" }).map(String.init)
      guard let tag = fields.first else { continue }
      if line.hasPrefix("RAM usage:"), fields.count >= 4 { ram = fields[2] + " MB" }
      if tag == "Tot:", fields.count == 4, completed <= 1000 { total = Array(fields.dropFirst()) }
      guard fields.count == 9, tag.hasSuffix(":") else { continue }
      if tag == "Avr:" && completed <= 1000 { average = Array(fields.dropFirst()) }
      if let power = Int(tag.dropLast()), (10...40).contains(power) {
        current = Array(fields.dropFirst())
        dictionary = Self.size(power)
        completed += 1
        for i in current.indices { sums[i] += Int(current[i]) ?? 0 }
        average = sums.map { String($0 / completed) }
        total = (1...3).map { String((sums[$0] + sums[$0 + 4]) / (2 * completed)) }
      }
    }
  }
}

/// Values are accumulated before rounding, as in CBenchmarkDialog::PrintBenchRes.
/// One pass contributes one encoding sample and one decoding sample to the total.
struct BenchmarkSample {
  var count: UInt64 = 0
  var bytes: UInt64 = 0
  var speed: UInt64 = 0
  var usage: UInt64 = 0
  var efficiency: UInt64 = 0
  var rating: UInt64 = 0

  static func + (a: Self, b: Self) -> Self {
    Self(
      count: a.count + b.count, bytes: a.bytes + b.bytes,
      speed: a.speed + b.speed, usage: a.usage + b.usage,
      efficiency: a.efficiency + b.efficiency, rating: a.rating + b.rating)
  }

  private func average(_ x: UInt64) -> UInt64 { x / max(1, count) }

  static func gips(_ value: UInt64) -> String {
    let mips = (value + 500_000) / 1_000_000
    return "\(mips / 1000)." + String(format: "%03d", Int(mips % 1000))
  }

  var percent: String { "\((average(usage) * 100 + 32768) / 65536)%" }
  var score: String { Self.gips(average(rating)) }
  var fields: [String] {
    guard count > 0 else { return Array(repeating: "...", count: 5) }
    let size = bytes >= 1 << 40 ? "\(bytes >> 30) GB" : "\(bytes >> 20) MB"
    return [
      size, "\(average(speed) >> 10) KB/s", percent,
      Self.gips(average(efficiency)) + " GIPS", score + " GIPS",
    ]
  }
}

struct BenchmarkReport {
  var initialDictionary = 0
  var initialThreads = 0
  var dictionary = 0
  var threads = 0
  var required: UInt64 = 0
  var memory: UInt64 = 0
  var cpu = ""
  var features = ""
  var version = ""
  var currentEncode = BenchmarkSample()
  var currentDecode = BenchmarkSample()
  var encoding = BenchmarkSample()
  var decoding = BenchmarkSample()
  var completed: Int { Int(decoding.count) }

  private var previousThreads = 0
  private var frequencyCount = 0
  private var frequencies = ""
  private var history: [String] = []
  private var pending = ""
  private var lastEncoding = BenchmarkSample()

  var fits: Bool {
    required > 0 && required + (1 << 20) <= memory / 16 * 15
  }
  var ramLabel: String {
    func mb(_ bytes: UInt64) -> String { "\((bytes + 1_048_575) >> 20) MB" }
    return required == 0 ? "..." : mb(required) + " / " + mb(memory)
  }

  static func line(_ a: BenchmarkSample, _ b: BenchmarkSample) -> String {
    let both = a + b
    let padding = String(repeating: " ", count: max(1, 6 - both.percent.count))
    return "\(a.score)  \(b.score)  \(both.score)" + padding + both.percent
  }

  func log(finished: Bool) -> String {
    guard !history.isEmpty else { return frequencies }
    var rows = history
    if completed > rows.count { rows.insert("...", at: 5) }
    if finished { rows += ["---------------------------", Self.line(encoding, decoding)] }
    let prefix = frequencies.isEmpty ? "" : frequencies + "\n"
    return prefix + "Compr  Decompr  Total   CPU\n" + rows.joined(separator: "\n")
  }

  mutating func append(_ chunk: String) {
    pending.append(chunk)
    while let end = pending.firstIndex(of: "\n") {
      let line = String(pending[..<end])
      pending.removeSubrange(...end)
      parse(line)
    }
  }

  private mutating func parse(_ line: String) {
    if line.hasPrefix("7-Zip") {
      version = line.components(separatedBy: " : ").first ?? ""
      version = version.replacingOccurrences(of: " (z)", with: "")
    }
    guard line.hasPrefix("GUI ") else { return }
    let words = line.split(separator: " ")
    guard words.count >= 3 else { return }
    let values = words.dropFirst(2).compactMap { UInt64($0) }
    switch words[1] {
    case "DEFAULT" where values.count == 2:
      initialThreads = Int(values[0])
      initialDictionary = Int(values[1])
    case "INFO" where values.count == 4:
      dictionary = Int(values[0])
      threads = Int(values[1])
      required = values[2]
      memory = values[3]
    case "CPU": cpu = String(line.dropFirst(8))
    case "FEATURES": features = String(line.dropFirst(13))
    case "FREQ" where values.count == 3:
      let n = Int(values[0])
      if n != previousThreads {
        frequencies += (previousThreads == 0 ? "" : "\n") + "\(n)T Frequency (MHz):\n"
        previousThreads = n
        frequencyCount = 0
      }
      if frequencyCount == (n > 1 ? 3 : 5) {
        frequencies += "\n"
        frequencyCount = 0
      }
      frequencyCount += 1
      if n > 1 { frequencies += " \(values[2])%" }
      frequencies += " \((values[1] + 500_000) / 1_000_000)"
    case "ENC", "DEC":
      guard values.count == 7 else { return }
      let sample = BenchmarkSample(
        count: 1, bytes: values[2], speed: values[3],
        usage: values[4], efficiency: values[5], rating: values[6])
      if words[1] == "ENC" {
        currentEncode = sample
        if values[1] == 1 {
          lastEncoding = sample
          encoding = encoding + sample
        }
      } else {
        currentDecode = sample
        if values[1] == 1 {
          decoding = decoding + sample
          history.append(Self.line(lastEncoding, sample))
          // Retain the first five and most recent fifteen, just like the Windows log.
          if history.count > 20 { history.remove(at: 5) }
        }
      }
    default: break
    }
  }
}

struct BenchmarkSettings: Equatable {
  static let dictionaries: [Int] = (34...62).map { (2 + ($0 & 1)) << ($0 / 2) }
  static let counts = [1, 2, 5, 10, 100, 1_000, 10_000, 100_000, 1_000_000, 10_000_000]
  static let threadsList =
    [1] + Array(stride(from: 2, through: max(2, ProcessInfo.processInfo.processorCount * 2), by: 2))
  var bytes: Int = 32 << 20
  var threads = max(1, ProcessInfo.processInfo.activeProcessorCount & ~1)
  var passes = 10

  static func label(_ size: Int) -> String {
    if size >= 1 << 31 { return "\(size >> 30) GB" }
    if size >= 1 << 21 { return "\(size >> 20) MB" }
    return "\(size >> 10) KB"
  }
  func args(mode: Int, count: Int) -> [String] {
    ["b", "-mgui=\(mode)", "-md\(bytes >> 10)k", "-mmt\(threads)", String(count)]
  }
}

@MainActor
final class BenchmarkSession: ObservableObject {
  @Published var settings = BenchmarkSettings()
  @Published private(set) var report = BenchmarkReport()
  @Published private(set) var running = false
  @Published private(set) var finished = false
  @Published private(set) var error = ""
  @Published private(set) var started = Date()
  @Published private(set) var elapsed: TimeInterval = 0
  private let engine = Engine()
  private var initialized = false

  func stop() {
    guard running else { return }
    engine.cancel()
    running = false
    elapsed = Date().timeIntervalSince(started)
  }

  func launch() {
    guard !initialized else { return }
    initialized = true
    start(useDefaults: true)
  }

  func start(useDefaults: Bool = false) {
    stop()
    error = ""
    report = BenchmarkReport()
    elapsed = 0
    started = Date()
    finished = false
    running = true
    let worker = engine
    let token = worker.generation
    let selection = settings
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let options = useDefaults ? ["b", "-mgui=2"] : selection.args(mode: 2, count: 1)
        let raw = try worker.run(
          options, cwd: NSTemporaryDirectory(), password: "", generation: token
        ) { _ in }
        var parsed = BenchmarkReport()
        parsed.append(raw)
        guard parsed.dictionary > 0, parsed.threads > 0, parsed.required > 0 else {
          throw EngineError.failed("7-Zip did not return benchmark settings.")
        }
        let ready = parsed
        let config = BenchmarkSettings(
          bytes: ready.dictionary, threads: ready.threads, passes: selection.passes)
        DispatchQueue.main.async {
          guard token == worker.generation else { return }
          self.settings = config
          self.report = ready
        }
        guard ready.fits else {
          throw EngineError.failed(
            tr("The operation requires big amount of memory (RAM).") + " " + ready.ramLabel)
        }

        // C++ runs the same Bench callbacks as the Windows dialog. Use bounded
        // batches to avoid retaining an unbounded subprocess transcript in RAM.
        var left = config.passes
        while left > 0 {
          let count = min(left, 1000)
          let args = config.args(mode: left == config.passes ? 1 : 3, count: count)
          _ = try worker.run(args, cwd: NSTemporaryDirectory(), password: "", generation: token) {
            chunk in
            DispatchQueue.main.async {
              guard token == worker.generation else { return }
              self.report.append(chunk)
            }
          }
          left -= count
        }
        DispatchQueue.main.async {
          guard token == worker.generation else { return }
          self.complete()
          self.finished =
            self.report.completed == config.passes
            && self.report.encoding.count == self.report.decoding.count
          if !self.finished { self.error = tr("Data error") }
        }
      } catch {
        let message = error.localizedDescription
        DispatchQueue.main.async {
          guard token == worker.generation else { return }
          self.complete()
          self.error = message
        }
      }
    }
  }
  private func complete() {
    elapsed = Date().timeIntervalSince(started)
    running = false
  }
  func transcript() -> String {
    let fields = [
      tr("Dictionary size:") + " " + BenchmarkSettings.label(settings.bytes),
      tr("Number of CPU threads:") + " \(settings.threads)",
      tr("Memory usage:") + " " + report.ramLabel,
      tr("Passes:") + " \(report.completed) / \(settings.passes)",
      tr("Compressing") + "\t" + report.encoding.fields.joined(separator: "\t"),
      tr("Decompressing") + "\t" + report.decoding.fields.joined(separator: "\t"),
      report.log(finished: finished), report.cpu, report.features, report.version, error,
    ]
    return fields.filter { !$0.isEmpty }.joined(separator: "\n")
  }
}

struct Benchmark: View {
  @AppStorage("macOS27Style") private var modern = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var theme
  @StateObject private var task: BenchmarkSession
  @State private var help = false
  private let autoStart: Bool
  private let columns: [CGFloat] = [69, 94, 77, 105, 98]
  private let gap: CGFloat = 5
  private var face: Color { Color(white: theme == .dark ? 0.165 : 0.941) }

  init() {
    _task = StateObject(wrappedValue: BenchmarkSession())
    autoStart = true
  }

  #if BENCHMARK_CAPTURE
    init(session: BenchmarkSession) {
      _task = StateObject(wrappedValue: session)
      autoStart = false
    }
  #endif

  private func option(
    _ title: String, _ field: WritableKeyPath<BenchmarkSettings, Int>,
    _ values: [Int], _ label: @escaping (Int) -> String
  ) -> some View {
    Menu {
      ForEach(values, id: \.self) { value in
        Button {
          if task.settings[keyPath: field] != value {
            task.settings[keyPath: field] = value
            task.start()
          }
        } label: {
          if value == task.settings[keyPath: field] {
            Label(label(value), systemImage: "checkmark")
          } else {
            Text(label(value))
          }
        }
      }
    } label: {
      Text(label(task.settings[keyPath: field]))
    }
    .menuStyle(.borderlessButton).menuIndicator(.hidden).opacity(0.02)
    .frame(width: 99, height: 23)
    .overlay {
      HStack {
        Text(label(task.settings[keyPath: field])).monospacedDigit()
        Spacer()
        Image(systemName: "chevron.down").font(.system(size: 10))
      }.padding(.horizontal, 6).frame(height: 23)
        .background(Color(white: theme == .dark ? 0.21 : 0.91))
        .overlay(Rectangle().strokeBorder(.gray.opacity(0.7)))
        .allowsHitTesting(false)
    }.accessibilityLabel(title).accessibilityValue(label(task.settings[keyPath: field]))
  }

  private var controls: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 15) {
        Text(tr("Dictionary size:"))
        Text(tr("Number of CPU threads:"))
      }.frame(width: 146, alignment: .leading).lineLimit(1).minimumScaleFactor(0.7)
      VStack(spacing: 8) {
        option(
          tr("Dictionary size:"), \.bytes, BenchmarkSettings.dictionaries, BenchmarkSettings.label)
        option(tr("Number of CPU threads:"), \.threads, BenchmarkSettings.threadsList, String.init)
      }
      VStack(alignment: .leading, spacing: 0) {
        Text(tr("Memory usage:"))
        Text(task.report.ramLabel).monospacedDigit().foregroundStyle(
          task.report.required > 0 && !task.report.fits ? Color.red : Color.primary)
        Text("/ \(ProcessInfo.processInfo.activeProcessorCount)").padding(.top, 10)
      }.frame(maxWidth: .infinity, alignment: .leading).lineLimit(1).minimumScaleFactor(0.7)
      VStack(spacing: 8) {
        Button(tr("Restart")) { task.start() }.buttonStyle(DialogButton(width: 90, primary: true))
        Button(tr("Stop")) { task.stop() }.buttonStyle(DialogButton(width: 90)).disabled(
          !task.running)
      }
    }
  }

  private func cells(_ strings: [String], first: Int = 0) -> some View {
    HStack(spacing: gap) {
      ForEach(first..<columns.count, id: \.self) { i in
        Text(strings[i]).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
          .frame(width: columns[i], alignment: .trailing)
      }
    }
  }

  private func border(_ title: String) -> some View {
    Rectangle().strokeBorder(Color.gray.opacity(0.55))
      .overlay(alignment: .topLeading) {
        Text(tr(title)).padding(.horizontal, 4).background(face).offset(x: 7, y: -8)
      }
  }

  private func group(_ title: String, current: BenchmarkSample, resulting: BenchmarkSample)
    -> some View
  {
    VStack(spacing: 6) {
      HStack {
        Text(tr("Current")).lineLimit(1).minimumScaleFactor(0.7)
        Spacer(minLength: 0)
        cells(current.fields)
      }
      HStack {
        Text(tr("Resulting")).lineLimit(1).minimumScaleFactor(0.7)
        Spacer(minLength: 0)
        cells(resulting.fields)
      }
    }.padding(.horizontal, 11).padding(.top, 15).padding(.bottom, 8).overlay(border(title))
  }

  private var summary: some View {
    HStack(alignment: .top, spacing: 12) {
      VStack(alignment: .leading, spacing: 5) {
        TimelineView(.periodic(from: task.started, by: 1)) { context in
          HStack {
            Text(tr("Elapsed time:"))
            Spacer()
            Text(
              task.running
                ? "\(Int(max(0,context.date.timeIntervalSince(task.started)))) s"
                : String(format: "%.3f s", task.elapsed))
          }
        }
        HStack {
          Text(tr("Passes:"))
          Spacer()
          Text("\(task.report.completed) /")
        }
        option(tr("Passes:"), \.passes, BenchmarkSettings.counts, String.init)
      }.frame(width: 191).monospacedDigit()
      Spacer()
      let score = task.finished ? task.report.encoding + task.report.decoding : BenchmarkSample()
      cells(score.fields, first: 2).padding(.horizontal, 11).frame(height: 51)
        .overlay(border("Total Rating"))
    }
  }

  private var featureLabel: String {
    // The full kernel build is still available in the tooltip and copied report.
    task.report.features.components(separatedBy: " : ")
      .filter { !$0.hasPrefix("Darwin Kernel Version ") }
      .joined(separator: " : ")
  }
  private var stats: some View {
    VStack(alignment: .leading, spacing: 0) {
      controls
      let titles = [
        tr("Size"), tr("Speed:").trimmingCharacters(in: CharacterSet(charactersIn: ":")),
        tr("CPU Usage"), tr("Rating / Usage"), tr("Rating"),
      ]
      cells(titles).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 11).padding(
        .top, 16)
      group("Compressing", current: task.report.currentEncode, resulting: task.report.encoding)
        .padding(.top, 11)
      group("Decompressing", current: task.report.currentDecode, resulting: task.report.decoding)
        .padding(.top, 16)
      Text(task.error.isEmpty ? " " : task.error).foregroundStyle(.red).lineLimit(1)
        .minimumScaleFactor(0.65).frame(height: 25).help(task.error)
      summary
      VStack(alignment: .leading, spacing: 5) {
        Text(task.report.cpu).lineLimit(1)
        HStack {
          Text(ProcessInfo.processInfo.operatingSystemVersionString)
          Spacer()
          Text(task.report.version)
        }
        Text(featureLabel).lineLimit(2).truncationMode(.middle).help(task.report.features)
      }.frame(maxWidth: .infinity, minHeight: 71, alignment: .topLeading).padding(.top, 9)
    }.frame(width: 584)
  }

  private var output: some View {
    let report = task.report.log(finished: task.finished)
    return ScrollViewReader { reader in
      ScrollView {
        Text(report).textSelection(.enabled).font(.system(size: 11, design: .monospaced))
          .frame(maxWidth: .infinity, alignment: .leading).id("end")
      }.onChange(of: report) { _, _ in
        if task.finished { reader.scrollTo("end", anchor: .bottom) }
      }
    }.frame(width: 223, height: modern ? 305 : 399)
  }

  private func nativePicker(
    _ title: String, _ field: WritableKeyPath<BenchmarkSettings, Int>,
    _ values: [Int], _ label: @escaping (Int) -> String
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(tr(title)).font(.caption).foregroundStyle(.secondary)
        .lineLimit(1).minimumScaleFactor(0.7)
      Picker(
        tr(title),
        selection: Binding(
          get: { task.settings[keyPath: field] },
          set: { newValue in
            guard newValue != task.settings[keyPath: field] else { return }
            task.settings[keyPath: field] = newValue
            task.start()
          })
      ) {
        ForEach(values, id: \.self) { value in Text(label(value)).tag(value) }
      }.labelsHidden().pickerStyle(.menu).buttonStyle(.automatic)
    }.frame(width: 128, alignment: .leading)
  }

  private var modernControls: some View {
    HStack(alignment: .bottom, spacing: 12) {
      nativePicker(
        "Dictionary size:", \.bytes, BenchmarkSettings.dictionaries, BenchmarkSettings.label)
      nativePicker("Number of CPU threads:", \.threads, BenchmarkSettings.threadsList, String.init)
      nativePicker("Passes:", \.passes, BenchmarkSettings.counts, String.init)
      Spacer(minLength: 4)
      VStack(alignment: .leading, spacing: 5) {
        Text(tr("Memory usage:")).font(.caption).foregroundStyle(.secondary)
        Text(task.report.ramLabel).monospacedDigit()
          .foregroundStyle(
            task.report.required > 0 && !task.report.fits ? Color.red : Color.primary
          )
          .lineLimit(1).minimumScaleFactor(0.75)
      }.padding(.bottom, 5)
      Button {
        task.start()
      } label: {
        Label(tr("Restart"), systemImage: "arrow.clockwise")
      }
      .buttonStyle(.borderedProminent)
      Button {
        task.stop()
      } label: {
        Label(tr("Stop"), systemImage: "stop.fill")
      }
      .buttonStyle(.bordered).disabled(!task.running)
    }
  }

  private func metrics(
    _ title: String, _ symbol: String, _ current: BenchmarkSample, _ average: BenchmarkSample
  ) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      Label(tr(title), systemImage: symbol).font(.headline).foregroundStyle(.tint)
      HStack {
        Text(tr("Current")).foregroundStyle(.secondary)
        Spacer(minLength: 0)
        cells(current.fields)
      }
      Divider()
      HStack {
        Text(tr("Resulting")).fontWeight(.medium)
        Spacer(minLength: 0)
        cells(average.fields)
      }
    }.lineLimit(1).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true).padding(13)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
      .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.quaternary))
  }

  private var modernSummary: some View {
    let combined = task.finished ? task.report.encoding + task.report.decoding : BenchmarkSample()
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label(tr("Total Rating"), systemImage: "gauge.with.dots.needle.67percent").font(.headline)
        Spacer()
        Text("\(task.report.completed) / \(task.settings.passes)").monospacedDigit()
        TimelineView(.periodic(from: task.started, by: 1)) { context in
          let elapsed =
            task.running ? max(0, context.date.timeIntervalSince(task.started)) : task.elapsed
          Text(String(format: "%.1f s", elapsed)).monospacedDigit().foregroundStyle(.secondary)
            .help(tr("Elapsed time:"))
        }
      }
      ProgressView(
        value: min(Double(task.report.completed), Double(task.settings.passes)),
        total: Double(task.settings.passes)
      )
      .progressViewStyle(.linear)
      HStack {
        Image(systemName: "cpu").foregroundStyle(.secondary)
        Text(task.report.cpu).lineLimit(1).truncationMode(.middle)
        Spacer()
        cells(combined.fields, first: 2).fontWeight(.semibold)
      }.font(.system(size: 12))
    }.padding(13).background(
      Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 15))
  }

  private var modernContent: some View {
    let titles = [
      tr("Size"), tr("Speed:").trimmingCharacters(in: CharacterSet(charactersIn: ":")),
      tr("CPU Usage"), tr("Rating / Usage"), tr("Rating"),
    ]
    return VStack(alignment: .leading, spacing: 14) {
      modernControls
      HStack(alignment: .top, spacing: 14) {
        VStack(spacing: 10) {
          cells(titles).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true
          )
          .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 13)
          metrics(
            "Compressing", "arrow.down.right.and.arrow.up.left", task.report.currentEncode,
            task.report.encoding)
          metrics(
            "Decompressing", "arrow.up.left.and.arrow.down.right", task.report.currentDecode,
            task.report.decoding)
          modernSummary
        }.frame(width: 608)
        VStack(alignment: .leading, spacing: 10) {
          Label(tr("Benchmark"), systemImage: "waveform.path.ecg").font(.headline)
          output
        }.padding(12)
          .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
          .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.quaternary))
      }
      if !task.error.isEmpty {
        Text(task.error).foregroundStyle(.red).lineLimit(2).help(task.error)
      }
      VStack(alignment: .leading, spacing: 3) {
        Text(ProcessInfo.processInfo.operatingSystemVersionString + "  ·  " + task.report.version)
        Text(featureLabel).lineLimit(1).truncationMode(.middle).help(task.report.features)
      }.foregroundStyle(.secondary).font(.caption)
    }.font(.system(size: 13)).frame(width: 869)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: modern ? 16 : 8) {
      if modern {
        modernContent
      } else {
        HStack(alignment: .top, spacing: 14) {
          stats
          output
        }
      }
      HStack {
        Button(tr("Copy")) {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(task.transcript(), forType: .string)
        }.disabled(task.report.dictionary == 0)
        Spacer()
        Button(tr("Help")) { help = true }
          .popover(isPresented: $help) {
            VStack(alignment: .leading, spacing: 8) {
              Text("7-Zip · LZMA").fontWeight(.semibold)
              Text(
                tr("Changing the dictionary, thread count or number of passes restarts the test."))
              Text(
                tr(
                  "Size is the processed volume. Speed is measured in KiB per second. CPU usage is 100% per logical processor."
                ))
              Text(
                tr(
                  "Rating is measured in GIPS. Rating / Usage normalizes it to one fully utilized CPU thread. Total Rating is shown after all passes finish."
                ))
            }.padding(16).frame(width: 363).fixedSize(horizontal: false, vertical: true)
          }
        Button(tr("Cancel")) {
          task.stop()
          dismiss()
        }.keyboardShortcut(.cancelAction)
        if !modern { Spacer().frame(width: 223) }
      }
    }.modifier(DialogWindow(title: tr("Benchmark")))
      .onAppear { if autoStart { task.launch() } }
      .onDisappear { task.stop() }
  }
}
