import AppKit
import SwiftUI

@main struct BenchmarkTests {
  @MainActor static func main() throws {
    _ = NSApplication.shared
    let sizes = BenchmarkSettings.dictionaries
    precondition(sizes.count == 29 && sizes.first == 256 << 10 && sizes.last == 4 << 30)
    precondition(sizes.contains(384 << 10) && sizes.contains(48 << 20))
    precondition(BenchmarkSettings.label(3 << 29) == "1536 MB")
    precondition(BenchmarkSettings().passes == 10)
    precondition(BenchmarkSettings.counts.last == 10_000_000)
    var test = BenchmarkReport()
    let record =
      "GUI ENC 1 1 1048576 2048 65536 2000000000 2000000000\nGUI DEC 1 1 2097152 3072 131072 1500000000 3000000000\n"
    for char in record { test.append(String(char)) }
    precondition(test.completed == 1)
    precondition(test.encoding.fields == ["1 MB", "2 KB/s", "100%", "2.000 GIPS", "2.000 GIPS"])
    precondition(
      (test.encoding + test.decoding).fields == [
        "3 MB", "2 KB/s", "150%", "1.750 GIPS", "2.500 GIPS",
      ])
    test.append(String(repeating: record, count: 21))
    precondition(test.completed == 22 && test.log(finished: true).contains("..."))
    precondition(test.encoding.fields.first == "22 MB")
    let engine = Engine()
    let options = BenchmarkSettings(bytes: 384 << 10, threads: 2, passes: 2)
    let query = try engine.run(options.args(mode: 2, count: 1), cwd: NSTemporaryDirectory())
    var info = BenchmarkReport()
    info.append(query)
    precondition(info.dictionary == options.bytes && info.threads == 2 && info.fits)
    precondition(info.initialDictionary > 0 && !info.cpu.isEmpty && !info.version.isEmpty)
    let session = BenchmarkSession()
    session.settings = options
    session.start()
    session.stop()
    session.start()
    let deadline = Date().addingTimeInterval(180)
    while session.running && Date() < deadline {
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    precondition(session.finished && !session.running, session.error)
    let r = session.report
    precondition(r.completed == 2 && r.encoding.count == 2 && r.dictionary == options.bytes)
    precondition(r.currentDecode.bytes > 0 && r.decoding.bytes > r.currentDecode.bytes)
    precondition(r.encoding.rating > 0 && r.decoding.rating > 0 && r.encoding.speed > 0)
    precondition(r.log(finished: true).contains("Frequency"))
    print(
      "PASS 29 dictionary choices, Windows units, exact 384 KiB, cancellation + restart, 2 real passes, cumulative totals"
    )
    if let file = CommandLine.arguments.dropFirst().first {
      let view = NSHostingView(
        rootView: Benchmark(session: session).environment(\.colorScheme, .light))
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.titled],
        backing: .buffered, defer: false)
      window.appearance = NSAppearance(named: .aqua)
      window.contentView = view
      view.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.3))
      let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: image)
      try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
      print(session.transcript())
    }
  }
}
