import SwiftUI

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
  init(_ output: String) {
    var sums = [Int](repeating: 0, count: 8)
    var nextIsCPU = false
    for line in output.split(whereSeparator: \.isNewline) {
      if nextIsCPU { cpu = String(line) }
      nextIsCPU = line.hasPrefix("PageSize:")
      if line.hasPrefix("7-Zip") { version = String(line.prefix(while: { $0 != ":" })) }
      let fields = line.split(whereSeparator: { $0.isWhitespace || $0 == "|" }).map(String.init)
      guard let tag = fields.first else { continue }
      if line.hasPrefix("RAM usage:"), fields.count >= 4 { ram = fields[2] + " MB" }
      if tag == "Tot:", fields.count == 4 { total = Array(fields.dropFirst()) }
      guard fields.count == 9, tag.hasSuffix(":") else { continue }
      if tag == "Avr:" { average = Array(fields.dropFirst()) }
      if let power = Int(tag.dropLast()), (10...40).contains(power) {
        current = Array(fields.dropFirst())
        dictionary = Self.size(power)
        completed += 1
        for i in current.indices { sums[i] += Int(current[i]) ?? 0 }
        average = sums.map { String($0 / completed) }
      }
    }
  }
}

struct Benchmark: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var mode
  @State private var power = 25
  @State private var threads = min(4, ProcessInfo.processInfo.activeProcessorCount)
  @State private var passes = 1
  @State private var running = false
  @State private var log = ""
  @State private var engine = Engine()
  @State private var showingHelp = false
  @State private var results = BenchmarkResults("")
  @State private var start = Date()
  @State private var finish = Date()
  private let processors = ProcessInfo.processInfo.activeProcessorCount
  private func stop() {
    engine.cancel()
    running = false
    finish = Date()
  }
  private func run() {
    if running { stop() }
    results = BenchmarkResults("")
    // Avoid starting an LZMA run likely to exhaust memory. The actual RAM
    // figure comes from the console program once it has chosen its settings.
    let estimate = ((1 << power) * 16 + (12 << 20)) * max(1, threads / 2)
    if UInt64(estimate) > ProcessInfo.processInfo.physicalMemory * 3 / 4 {
      log = tr("The operation requires big amount of memory (RAM).")
      return
    }
    log = ""
    start = Date()
    running = true
    // Fix both ends of the dictionary sweep. Each numeric result is now
    // exactly one requested pass, with no smaller dictionaries mixed in.
    let args = ["b", "-md\(power)", "-mds=\(power)", "-mmt\(threads)", String(passes)]
    let worker = engine
    let generation = worker.generation
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result {
        try worker.run(args, cwd: NSTemporaryDirectory(), password: "", generation: generation) {
          chunk in
          DispatchQueue.main.async {
            guard worker.generation == generation else { return }
            log += chunk
            if chunk.contains("\n") { results = BenchmarkResults(log) }
          }
        }
      }
      DispatchQueue.main.async {
        guard worker.generation == generation else { return }
        running = false
        finish = Date()
        switch result {
        case .success(let out):
          log = out
          results = BenchmarkResults(out)
        case .failure(let error): log += "\n" + error.localizedDescription
        }
      }
    }
  }
  private func cell(_ text: String, _ width: CGFloat) -> some View {
    Text(text).lineLimit(1).minimumScaleFactor(0.65)
      .frame(width: width, alignment: .trailing)
  }
  private func row(_ title: String, _ size: String, _ values: [String], _ index: Int) -> some View {
    HStack(spacing: 4) {
      Text(title).lineLimit(1).minimumScaleFactor(0.65).frame(width: 92, alignment: .leading)
      cell(size, 65)
      cell(values.count > index ? values[index] : "—", 78)
      cell(values.count > index + 1 ? values[index + 1] + " %" : "—", 70)
      cell(values.count > index + 2 ? values[index + 2] : "—", 95)
      cell(values.count > index + 3 ? values[index + 3] : "—", 76)
    }.monospacedDigit()
  }
  private func group(_ title: String, _ index: Int) -> some View {
    GroupBox(title) {
      VStack(spacing: 7) {
        row(tr("Current"), results.dictionary, results.current, index)
        row(tr("Resulting"), results.dictionary, results.average, index)
      }.padding(5)
    }
  }
  private var controls: some View {
    HStack(spacing: 12) {
      Grid(alignment: .leading, verticalSpacing: 7) {
        GridRow {
          Text(tr("Dictionary size:"))
          Picker("", selection: $power) {
            ForEach(18...32, id: \.self) { i in Text(BenchmarkResults.size(i)).tag(i) }
          }.frame(width: 106)
          Text(tr("Memory usage:") + " " + results.ram)
        }
        GridRow {
          Text(tr("Number of CPU threads:"))
          Picker("", selection: $threads) {
            ForEach(1...processors, id: \.self) { i in Text("\(i)").tag(i) }
          }.frame(width: 106)
          Text("/ \(processors)")
        }
      }
      Spacer()
      VStack {
        Button(tr("Restart")) { run() }
        Button(tr("Stop")) { stop() }.disabled(!running)
      }.buttonStyle(.bordered)
    }
  }
  private var stats: some View {
    VStack(alignment: .leading, spacing: 9) {
      controls
      Divider()
      HStack(spacing: 4) {
        Spacer()
        cell(tr("Size"), 65)
        cell(tr("Speed:").trimmingCharacters(in: CharacterSet(charactersIn: ":")), 78)
        cell(tr("CPU Usage"), 70)
        cell(tr("Rating / Usage"), 95)
        cell(tr("Rating"), 76)
      }.padding(.trailing, 12)
      group(tr("Compressing"), 0)
      group(tr("Decompressing"), 4)
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          TimelineView(.periodic(from: start, by: 1)) { context in
            let seconds = max(0, Int((running ? context.date : finish).timeIntervalSince(start)))
            Text(
              tr("Elapsed time:")
                + String(format: " %02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            )
            .monospacedDigit()
          }
          HStack(spacing: 4) {
            Text(tr("Passes:") + " \(results.completed) /")
            Picker("", selection: $passes) {
              ForEach([1, 2, 3, 5, 10, 20, 100, 1000], id: \.self) { i in Text("\(i)").tag(i) }
            }.labelsHidden().frame(width: 76)
          }
        }
        Spacer()
        GroupBox(tr("Total Rating")) {
          HStack(spacing: 4) {
            let values = results.total
            cell(values.count == 3 ? values[0] + " %" : "—", 70)
            cell(values.count == 3 ? values[1] : "—", 95)
            cell(values.count == 3 ? values[2] : "—", 76)
          }.padding(5).monospacedDigit()
        }
      }
      HStack {
        Text(results.cpu)
        Spacer()
        Text(results.version)
      }
      HStack {
        Text(ProcessInfo.processInfo.operatingSystemVersionString)
        Spacer()
        Text("KiB/s   ·   %   ·   MIPS")
      }.foregroundStyle(.secondary)
    }.fixedSize(horizontal: true, vertical: true)
  }
  var body: some View {
    VStack(spacing: 0) {
      ZStack(alignment: .leading) {
        Text(tr("Benchmark")).fontWeight(.semibold).frame(maxWidth: .infinity)
        SheetClose(action: { dismiss() }).frame(width: 14, height: 14).padding(.leading, 12)
      }.frame(height: 32).background(Color(white: mode == .dark ? 0.12 : 1))
      HStack(alignment: .top, spacing: 12) {
        stats
        ScrollViewReader { reader in
          ScrollView([.horizontal, .vertical]) {
            Text(log).textSelection(.enabled).font(.system(size: 10, design: .monospaced))
              .fixedSize().padding(6).id("output")
          }.onChange(of: log) { _, _ in reader.scrollTo("output", anchor: .bottomLeading) }
        }.frame(width: 236, height: 340)
          .background(Color(nsColor: .textBackgroundColor))
          .overlay(Rectangle().strokeBorder(.gray.opacity(0.6)))
      }.padding(12)
      Divider()
      HStack {
        if running { ProgressView().controlSize(.small) }
        Spacer()
        Button(tr("Help")) { showingHelp = true }
          .popover(isPresented: $showingHelp) {
            VStack(alignment: .leading, spacing: 7) {
              Text("7-Zip  ·  LZMA").fontWeight(.semibold)
              Text("7zz b -md\(power) -mds=\(power) -mmt\(threads) \(passes)").monospaced()
              Text(tr("Speed:") + " KiB/s")
              Text(tr("CPU Usage") + "  ·  100% = 1 CPU")
              Text(tr("Rating") + "  ·  MIPS")
              Text(tr("Rating / Usage") + "  ·  MIPS × 100 / %")
            }.padding()
          }
        Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
      }.padding(10)
    }.font(.system(size: 12)).background(Color(white: mode == .dark ? 0.165 : 0.941))
      .onAppear { run() }.onDisappear { stop() }
      .onChange(of: [power, threads, passes]) { _, _ in run() }
  }
}
