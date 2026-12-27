import Foundation

@main struct ProgressTests {
  static func main() throws {
    let transfer = OperationSummary(
      "2 files, 1024 bytes\nAdd new data to archive: 2 files, 1024 bytes\n  0%\u{8}    \u{8} 50% 1 item"
    )
    precondition(
      transfer.total == 1024 && transfer.processed == 512 && transfer.reading.fileCount == 1)
    let selected = OperationSummary(
      "Testing archive: test.zip\nPhysical Size = 24\nSize: 10\nCompressed: 24\nEverything is Ok\n")
    precondition(selected.total == 10 && selected.packed == 24 && selected.ratio == nil)
    var clock = OperationClock()
    let epoch = Date(timeIntervalSince1970: 0)
    clock.setPaused(true, at: epoch.addingTimeInterval(2))
    clock.setPaused(false, at: epoch.addingTimeInterval(8))
    precondition(clock.elapsed(since: epoch, at: epoch.addingTimeInterval(9)) == 3)
    let engine = Engine()
    let cwd = FileManager.default.currentDirectoryPath
    try Data(repeating: 32, count: 65536).write(to: URL(fileURLWithPath: "one"))
    let log = try engine.run(["a", "-bt", "-bsp1", "--", "a.zip", "one"], cwd: cwd)
    let report = OperationSummary(log)
    precondition(
      report.total == 65536 && report.complete && report.ratio != nil && report.files == 1)
    try Data(repeating: 24, count: 1024).write(to: URL(fileURLWithPath: "two"))
    let amended = try engine.run(["a", "-bt", "-bsp1", "--", "a.zip", "two"], cwd: cwd)
    let update = OperationSummary(amended)
    precondition(update.total == 1024 && update.isUpdate && update.ratio != nil)
    let raw = try engine.run(["b", "-md18", "-mds=18", "-mmt1", "1"], cwd: cwd)
    var stats = BenchmarkResults("")
    for ch in raw { stats.append(String(ch)) }
    stats.append("", final: true)
    precondition(stats.completed == 1 && stats.total.count == 3 && stats.current.count == 8)
    precondition(stats.average == BenchmarkResults(raw).average && !stats.cpu.isEmpty)
    let row = "18:       12    10   1024   400   |         19    82   8412   4120\n"
    var batches = BenchmarkResults("")
    batches.append(String(repeating: row, count: 1001))
    precondition(batches.completed == 1001 && batches.total == ["46", "4718", "2260"])
    print(
      "PASS operation timing, packing ratios, selective extraction and incremental benchmark results"
    )
  }
}
