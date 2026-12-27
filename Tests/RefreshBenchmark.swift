import AppKit
import QuartzCore
import SwiftUI

// Match Listing's data contract without loading an archive or reading user files.
struct Entry: Identifiable, Hashable {
  let id: String, name: String, folder: Bool, size: Int64, packed: Int64, modified: String,
    attributes: String, crc: String
  var metadata: [String: String] = [:]
}

@MainActor
private final class Samples: NSObject {
  var times: [CFTimeInterval] = []
  @objc func changed(_ note: Notification) {
    times.append(CACurrentMediaTime())
  }
}

@main
private struct RefreshBenchmark {
  @MainActor
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    func pump(until deadline: Date) {
      while Date() < deadline {
        if let event = app.nextEvent(
          matching: .any, until: deadline, inMode: .default, dequeue: true)
        {
          app.sendEvent(event)
          app.updateWindows()
        }
      }
    }
    let rows = (1...10_000).map { index in
      Entry(
        id: String(index), name: "Archive member \(index).txt", folder: false,
        size: Int64(index * 17), packed: Int64(index * 11), modified: "2026-02-01 01:02:03",
        attributes: "A", crc: "6DE849BA")
    }
    let listing = Listing(
      rows: rows, selection: .constant([]), archive: true, open: { _ in },
      up: {}, remove: {}, activate: {})
    let host = NSHostingView(rootView: listing)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 480),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "7-Zip · Scroll benchmark · 10,000 rows"
    window.center()
    window.contentView = host
    window.orderFrontRegardless()
    defer { window.orderOut(nil) }
    pump(until: Date().addingTimeInterval(0.35))

    func find(_ view: NSView) -> HighRefreshScrollView? {
      if let scroll = view as? HighRefreshScrollView { return scroll }
      return view.subviews.lazy.compactMap(find).first
    }
    guard let scroll = find(host), let screen = window.screen else {
      fatalError("Run this benchmark in a logged-in macOS desktop session.")
    }
    let deadline = Date().addingTimeInterval(6)
    while ((scroll.documentView as? NSTableView)?.numberOfRows != rows.count + 1
      || !window.occlusionState.contains(.visible)) && Date() < deadline
    {
      pump(until: Date().addingTimeInterval(0.05))
    }
    guard window.occlusionState.contains(.visible),
      (scroll.documentView as? NSTableView)?.numberOfRows == rows.count + 1
    else {
      print("Benchmark could not display the test rows. Check visibility and retry.")
      exit(1)
    }
    let samples = Samples()
    let clip = scroll.contentView
    clip.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      samples, selector: #selector(Samples.changed),
      name: NSView.boundsDidChangeNotification, object: clip)
    defer { NotificationCenter.default.removeObserver(samples) }

    let initial = clip.bounds.minY
    // Repeated wheel inputs are less frequent than display refreshes. Measure
    // changes to the production clip view, not the input or requested cadence.
    let count = 64
    let step = CGFloat(60)
    for _ in 0..<count {
      guard scroll.animateWheel(by: step) else {
        print("Lost visibility or reached limit. Check the test window and retry.")
        exit(1)
      }
      pump(until: Date().addingTimeInterval(0.04))
    }
    pump(until: Date().addingTimeInterval(0.2))
    let final = clip.bounds.minY
    guard abs(final - initial - step * CGFloat(count)) < 1 else {
      print("Wheel distance \(final-initial) differs from target \(step * CGFloat(count)).")
      exit(1)
    }
    let sampleCount = samples.times.count
    pump(until: Date().addingTimeInterval(0.2))
    precondition(samples.times.count == sampleCount, "Scrolling continued at rest.")
    let timestamps = samples.times.dropFirst(12).dropLast(12)
    precondition(timestamps.count > 1, "Too few position changes to measure.")
    let duration = timestamps.last! - timestamps.first!
    let intervals = zip(timestamps.dropFirst(), timestamps).map { ($0 - $1) * 1_000 }.sorted()
    print("Display maximum: \(screen.maximumFramesPerSecond) Hz")
    print(
      String(
        format: "Observed clip updates: %.1f/s (%.2f s)", Double(intervals.count) / duration,
        duration))
    print(
      String(
        format: "Interval median: %.2f ms, p95: %.2f ms",
        intervals[intervals.count / 2], intervals[intervals.count * 95 / 100]))
    print("Distance and idle checks passed. This measures scrolling updates, not GPU presentation.")
  }
}
