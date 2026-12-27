import Foundation

@main struct MemoryTests {
  static func main() {
    let name = "test.memory." + UUID().uuidString
    let prefs = UserDefaults(suiteName: name)!
    defer { prefs.removePersistentDomain(forName: name) }
    var calls = 0
    let batch = MemoryBatch(defaults: prefs, ram: 16) { required, allowed, file, ram in
      calls += 1
      precondition(allowed == 2 && ram == 16)
      if required == 4 { return .init(allow: true, repeatAction: true, saveGB: nil) }
      if required == 8 { return .init(allow: false, repeatAction: true, saveGB: 6) }
      fatalError("Unexpected request")
    }
    precondition(batch.decide(required: 4, allowed: 2, file: "a") == 4)
    precondition(batch.decide(required: 3, allowed: 2, file: "b") == 4)
    precondition(calls == 1 && prefs.object(forKey: "memoryGB") == nil)
    precondition(batch.decide(required: 8, allowed: 2, file: "c") == 0)
    precondition(batch.decide(required: 12, allowed: 2, file: "d") == 0)
    precondition(calls == 2 && batch.skipped == ["c", "d"])
    precondition(prefs.integer(forKey: "memoryGB") == 6 && prefs.bool(forKey: "limitMemory"))
    let next = MemoryBatch(defaults: prefs) { _, _, _, _ in nil }
    precondition(next.decide(required: 3, allowed: 1, file: "x") == nil)
    precondition(next.skipped.isEmpty)
    let invalid = MemoryBatch(defaults: prefs) { _, _, _, _ in
      .init(allow: true, repeatAction: true, saveGB: 0)
    }
    precondition(invalid.decide(required: 9, allowed: 1, file: "x") == nil)
    precondition(prefs.integer(forKey: "memoryGB") == 6)
    print("PASS: bounded memory approvals, skip, cancellation and explicit persistence")
  }
}
