import Foundation

enum EngineError: LocalizedError {
  case passwordRequired
  case wrongPassword(String)
  case cancelled
  case memoryLimit(required: Int, allowed: Int)
  case failed(String)
  static func memoryReport(_ output: String) -> EngineError? {
    guard output.contains("ERROR: Memory usage limit was exceeded.") else { return nil }
    let lines = output.split(whereSeparator: \.isNewline)
    func amount(_ label: String) -> Int? {
      guard let line = lines.last(where: { $0.hasSuffix(label) }),
        let token = line.split(whereSeparator: \.isWhitespace).first
      else { return nil }
      return Int(token)
    }
    guard let required = amount("GB : required memory usage size"),
      let allowed = amount("GB : allowed memory usage limit"), required > 0, allowed >= 0
    else { return nil }
    return .memoryLimit(required: required, allowed: allowed)
  }

  var errorDescription: String? {
    switch self {
    case .passwordRequired: return tr("Enter password.")
    case .wrongPassword(let log): return tr("Wrong password or damaged archive.") + "\n" + log
    case .cancelled: return tr("Operation cancelled.")
    case .memoryLimit(let required, let allowed):
      return tr("Memory usage limit was exceeded.") + " (\(required) GB / \(allowed) GB)"
    case .failed(let reason): return reason
    }
  }
}

private final class EngineOutput {
  var data = Data()
  let progress: (String) -> Void
  let overwrite: ((String) -> String)?
  init(_ progress: @escaping (String) -> Void, overwrite: ((String) -> String)?) {
    self.progress = progress
    self.overwrite = overwrite
  }

  static let ask: SZOverwrite = { raw, pointer, count in
    guard let raw, let pointer else { return 113 }  // q
    let sink = Unmanaged<EngineOutput>.fromOpaque(raw).takeUnretainedValue()
    let prompt = String(
      decoding: UnsafeRawBufferPointer(start: pointer, count: count), as: UTF8.self)
    let reply = sink.overwrite?(prompt).lowercased() ?? "q"
    guard reply.utf8.count == 1, let byte = reply.utf8.first else { return 113 }
    return Int32(byte)
  }
}

final class Engine: @unchecked Sendable {
  private let handle = sz_create()!
  deinit { sz_free(handle) }
  func cancel() { sz_cancel(handle) }
  func togglePause() -> Bool { sz_toggle_pause(handle) != 0 }
  func setBackground(_ enabled: Bool) { sz_set_background(handle, enabled ? 1 : 0) }
  func resumeIfPaused() { sz_resume(handle) }

  var generation: UInt64 { sz_generation(handle) }

  func checkCancellation(_ start: UInt64) throws {
    guard generation == start else { throw EngineError.cancelled }
  }

  func run(
    _ args: [String], cwd: String, password: String = "",
    overwrite: ((String) -> String)? = nil,
    progress: @escaping (String) -> Void = { _ in }
  ) throws -> String {
    try run(
      args, cwd: cwd, password: password, generation: generation, overwrite: overwrite,
      progress: progress)
  }

  func run(
    _ args: [String], cwd: String, password: String, generation start: UInt64,
    overwrite: ((String) -> String)? = nil,
    progress: @escaping (String) -> Void
  ) throws -> String {
    try checkCancellation(start)
    guard let executable = Bundle.main.url(forAuxiliaryExecutable: "7zz"),
      let command = args.first?.lowercased()
    else {
      throw EngineError.failed(tr("7zz is missing from this application bundle."))
    }
    guard !password.utf8.contains(0), password.utf8.count <= 2047,
      password.rangeOfCharacter(from: .newlines) == nil
    else {
      throw EngineError.failed(tr("Password is too long or contains a line break."))
    }
    guard !cwd.utf8.contains(0), !args.contains(where: { $0.utf8.contains(0) }) else {
      throw CocoaError(.fileWriteInvalidFileName)
    }
    // On a wrong password the ZIP handler can create an empty output before failing.
    // Test the requested members before opening any output files, including on retries.
    let extract = ["e", "x"].contains(command)
    if extract {
      let end = args.firstIndex(of: "--") ?? args.endIndex
      let testOptions = args[1..<end].filter {
        !$0.hasPrefix("-") || $0.hasPrefix("-t") || $0.hasPrefix("-smemx")
      }
      _ = try run(
        ["t", "-bsp1", "-spd"] + testOptions + Array(args[end...]),
        cwd: cwd, password: password,
        generation: start, progress: progress)
    }
    var arguments = args
    let prefs = UserDefaults.standard
    if prefs.bool(forKey: "largePages") { arguments.insert("-slp", at: 1) }
    let hasLimit = args.prefix(while: { $0 != "--" }).contains(where: { $0.hasPrefix("-smemx") })
    if ["x", "e", "t"].contains(command), prefs.bool(forKey: "limitMemory"), !hasLimit {
      let gb = max(1, prefs.integer(forKey: "memoryGB"))
      arguments.insert("-smemx\(gb)g", at: 1)
    }
    if ["a", "u", "rn", "d"].contains(command), let end = args.firstIndex(of: "--"),
      args.indices.contains(end + 1), let dir = FolderPreferences.workDirectory(for: args[end + 1])
    {
      arguments.insert("-w" + dir, at: 1)
    }
    let switches = args.dropFirst().prefix(while: { $0 != "--" }).map { $0.lowercased() }
    if ["a", "u"].contains(command), !password.isEmpty, !switches.contains("-p") {
      arguments.insert("-p", at: 1)
    }
    let explicitPolicy = switches.contains { $0.hasPrefix("-ao") || $0 == "-y" }
    let ask = extract && overwrite != nil && !explicitPolicy
    if extract {
      // Only remove internal switches before "--". Member names are literal.
      let end = arguments.firstIndex(of: "--") ?? arguments.endIndex
      for i in (1..<end).reversed() {
        let option = arguments[i].lowercased()
        if option == "-ask" || (ask && option.hasPrefix("-bso")) {
          arguments.remove(at: i)
        }
      }
      if !ask && !explicitPolicy {
        arguments.insert("-aos", at: 1)
      }
    }
    let capture = EngineOutput(progress, overwrite: overwrite)
    let argv = ([executable.path] + arguments).map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    // A null in the middle of argv would silently truncate the command.
    guard !argv.dropLast().contains(where: { $0 == nil }) else { throw POSIXError(.ENOMEM) }
    let code = sz_run_interactive(
      handle, start, argv, cwd, password,
      { raw, pointer, count in
        guard let raw, let pointer else { return }
        let sink = Unmanaged<EngineOutput>.fromOpaque(raw).takeUnretainedValue()
        let chunk = UnsafeRawBufferPointer(start: pointer, count: count)
        sink.data.append(contentsOf: chunk)
        sink.progress(String(decoding: chunk, as: UTF8.self))
      }, ask ? EngineOutput.ask : nil, Unmanaged.passUnretained(capture).toOpaque())
    try checkCancellation(start)
    let log = String(decoding: capture.data, as: UTF8.self)
    let prompt = "Enter password:"
    if code == 0 {
      if command == "l", log.hasPrefix("\n" + prompt + "\n") {
        return String(log.dropFirst(prompt.count + 2))
      }
      return log
    }
    if code < 0 {
      throw EngineError.failed(tr("Could not start 7zz.") + " " + String(cString: strerror(-code)))
    }
    if command == "t", let error = EngineError.memoryReport(log) { throw error }
    let detail = String(log.suffix(4500))
    let prompted = log.hasPrefix(prompt + "\n") || log.contains("\n" + prompt + "\n")
    if prompted, password.isEmpty { throw EngineError.passwordRequired }
    if code == 255 { throw EngineError.cancelled }
    if prompted && log.localizedCaseInsensitiveContains("wrong password") {
      throw EngineError.wrongPassword(detail)
    }
    let message =
      code == 1 ? tr("Operation completed with warnings.") : tr("7-Zip error") + " (\(code))."
    throw EngineError.failed(message + "\n" + detail)
  }
}
