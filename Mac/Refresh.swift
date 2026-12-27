import AppKit
import QuartzCore

/// Interpolate discrete wheel steps against the display presenting the table.
/// AppKit already paces precision trackpads and preserves their momentum.
final class HighRefreshScrollView: NSScrollView {
  private var driver: CADisplayLink?
  private var start: CFTimeInterval = 0
  private var origin: CGFloat = 0
  private var destination: CGFloat = 0
  private var lastPosition: CGFloat = 0

  override func scrollWheel(with event: NSEvent) {
    guard !event.hasPreciseScrollingDeltas, event.phase.isEmpty, event.momentumPhase.isEmpty,
      event.scrollingDeltaX == 0, event.scrollingDeltaY != 0,
      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
      documentView?.isFlipped == true,
      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
      animateWheel(by: -event.scrollingDeltaY * verticalLineScroll)
    else {
      stop()
      super.scrollWheel(with: event)
      return
    }
  }

  /// Combine consecutive steps without losing distance. An external scroll
  /// (such as a selection change) takes priority over an animation in progress.
  @discardableResult
  func animateWheel(by distance: CGFloat) -> Bool {
    guard let screen = window?.screen, window?.occlusionState.contains(.visible) == true else {
      return false
    }
    var bounds = contentView.bounds
    origin = bounds.origin.y
    let continuing =
      driver != nil && origin == lastPosition && (destination - origin) * distance > 0
    bounds.origin.y = (continuing ? destination : origin) + distance
    destination = contentView.constrainBoundsRect(bounds).origin.y
    guard destination != origin else { return false }
    lastPosition = origin
    start = CACurrentMediaTime()
    if driver == nil {
      let link = displayLink(target: self, selector: #selector(advance(_:)))
      let rate = Float(min(120, max(1, screen.maximumFramesPerSecond)))
      link.preferredFrameRateRange = CAFrameRateRange(
        minimum: min(60, rate), maximum: rate, preferred: rate)
      driver = link
      link.add(to: .main, forMode: .common)
    }
    return true
  }

  @objc private func advance(_ link: CADisplayLink) {
    guard contentView.bounds.origin.y == lastPosition else {
      stop()
      return
    }
    let remaining = 1 - min(1, max(0, link.targetTimestamp - start) / 0.125)
    var position = contentView.bounds.origin
    position.y = destination + (origin - destination) * remaining * remaining * remaining
    contentView.scroll(to: position)
    reflectScrolledClipView(contentView)
    lastPosition = contentView.bounds.origin.y
    if remaining == 0 || lastPosition == destination { stop() }
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    stop()
    NotificationCenter.default.removeObserver(
      self, name: NSWindow.didChangeOcclusionStateNotification, object: window)
    super.viewWillMove(toWindow: newWindow)
    if let newWindow {
      NotificationCenter.default.addObserver(
        self, selector: #selector(visibilityChanged),
        name: NSWindow.didChangeOcclusionStateNotification, object: newWindow)
    }
  }

  @objc private func visibilityChanged() {
    if window?.occlusionState.contains(.visible) != true { stop() }
  }

  private func stop() {
    driver?.invalidate()
    driver = nil
  }
}
