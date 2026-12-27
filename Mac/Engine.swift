import Foundation

enum EngineError: LocalizedError {
  case passwordRequired
  case wrongPassword(String)
  case cancelled
  case failed(String)

  var errorDescription: String? {
    switch self {
    case .passwordRequired: return tr("Enter password.")
    case .wrongPassword(let log): return tr("Wrong password or damaged archive.") + "\n" + log
    case .cancelled: return tr("Operation cancelled.")
    case .failed(let reason): return reason
    }
  }
}

private final class EngineOutput {
  var data = Data()
  let progress: (String) -> Void
  init(_ progress: @escaping (String) -> Void) { self.progress = progress }
}

final class Engine: @unchecked Sendable {
  private let handle = sz_create()!
  deinit { sz_free(handle) }
  func cancel() { sz_cancel(handle) }

  var generation: UInt64 { sz_generation(handle) }

  func checkCancellation(_ start: UInt64) throws {
    guard generation == start else { throw EngineError.cancelled }
  }

  func run(
    _ args: [String], cwd: String, password: String = "",
    progress: @escaping (String) -> Void = { _ in }
  ) throws -> String {
    try run(args, cwd: cwd, password: password, generation: generation, progress: progress)
  }

  func run(
    _ args: [String], cwd: String, password: String, generation start: UInt64,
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
    if ["x", "e"].contains(command), let end = args.firstIndex(of: "--") {
      _ = try run(
        ["t", "-bsp1", "-spd"] + args[..<end].filter { $0.hasPrefix("-t") } + Array(args[end...]),
        cwd: cwd, password: password,
        generation: start, progress: progress)
    }
    var arguments = args
    let prefs = UserDefaults.standard
    if prefs.bool(forKey: "largePages") { arguments.insert("-slp", at: 1) }
    if ["x", "e", "t"].contains(command), prefs.bool(forKey: "limitMemory") {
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
    if ["e", "x"].contains(command),
      !switches.contains(where: { $0.hasPrefix("-ao") || $0 == "-y" })
    {
      arguments.insert("-aos", at: 1)
    }
    let capture = EngineOutput(progress)
    let argv = ([executable.path] + arguments).map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    // A null in the middle of argv would silently truncate the command.
    guard !argv.dropLast().contains(where: { $0 == nil }) else { throw POSIXError(.ENOMEM) }
    let code = sz_run_checked(
      handle, start, argv, cwd, password,
      { raw, pointer, count in
        guard let raw, let pointer else { return }
        let sink = Unmanaged<EngineOutput>.fromOpaque(raw).takeUnretainedValue()
        let chunk = UnsafeRawBufferPointer(start: pointer, count: count)
        sink.data.append(contentsOf: chunk)
        sink.progress(String(decoding: chunk, as: UTF8.self))
      }, Unmanaged.passUnretained(capture).toOpaque())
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
