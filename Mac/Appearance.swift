import SwiftUI

/// The settings window previews the interface using the same store as the
/// workspace. Dismissing it restores the last applied choice, including after
/// multiple switches. The separate light/dark preference is never overwritten.
final class InterfacePreview: ObservableObject {
  private let store: UserDefaults
  private static let key = "macOS27Style"
  @Published private var saved: Bool
  @Published var modern: Bool {
    didSet {
      if modern != oldValue { store.set(modern, forKey: Self.key) }
    }
  }
  init(store: UserDefaults = .standard) {
    self.store = store
    let selected = store.bool(forKey: Self.key)
    saved = selected
    modern = selected
  }
  var changed: Bool { saved != modern }
  func apply() { saved = modern }
  func cancel() { if changed { modern = saved } }
}
