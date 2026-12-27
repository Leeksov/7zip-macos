import AppKit
import UniformTypeIdentifiers

/// The panel may have navigated elsewhere by the time Finder requests the data.
/// Capture the archive and member name at drag start, and never write over a file.
final class ArchivePromise: NSObject, NSFilePromiseProviderDelegate {
  private static let jobs: OperationQueue = {
    let queue = OperationQueue()
    queue.name = "7-Zip file promises"
    queue.maxConcurrentOperationCount = 2
    return queue
  }()
  let archive: String
  let member: Entry
  let format: String?
  let password: String

  init?(panel: Panel, member: Entry) {
    guard panel.inside, !panel.duplicatePaths, !panel.busy, !panel.loading,
      !member.id.components(separatedBy: "/").contains(where: { ["", ".", ".."].contains($0) }),
      !member.id.contains("\\"), !member.id.contains("\n"), !member.id.contains("\r")
    else { return nil }
    self.archive = panel.archive
    self.member = member
    self.format = panel.archiveType
    self.password = panel.password
  }

  var name: String { (member.id as NSString).lastPathComponent }

  func provider() -> NSFilePromiseProvider {
    let type: UTType =
      member.folder
      ? .folder : (UTType(filenameExtension: (name as NSString).pathExtension) ?? .data)
    let promise = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
    promise.userInfo = self  // AppKit's delegate reference is weak.
    return promise
  }

  func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
    Self.jobs
  }

  func filePromiseProvider(
    _ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String
  ) -> String { name }

  func filePromiseProvider(
    _ filePromiseProvider: NSFilePromiseProvider, writePromiseTo destination: URL,
    completionHandler: @escaping (Error?) -> Void
  ) {
    do {
      try deliver(to: destination)
      completionHandler(nil)
    } catch { completionHandler(error) }
  }

  func deliver(to destination: URL) throws {
    guard destination.isFileURL, !fm.fileExists(atPath: destination.path) else {
      throw CocoaError(.fileWriteFileExists)
    }
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(
      at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: temp) }
    let types = format.map { ["-t" + $0] } ?? []
    let args = ["x", "-spd", "-o" + temp.path, "-aou"] + types + ["--", archive, member.id]
    let engine = Engine()
    var key = password
    while true {
      do {
        _ = try engine.run(args, cwd: parent(archive), password: key)
        break
      } catch EngineError.passwordRequired {
        key = try requestPassword()
      } catch EngineError.wrongPassword {
        key = try requestPassword()
      }
    }
    var staged = temp
    for part in member.id.split(separator: "/") {
      staged.appendPathComponent(String(part))
      let type = try fm.attributesOfItem(atPath: staged.path)[.type] as? FileAttributeType
      guard type == .typeDirectory || type == .typeRegular else {
        throw CocoaError(.fileReadUnsupportedScheme)
      }
    }
    if member.folder,
      let tree = fm.enumerator(at: staged, includingPropertiesForKeys: [.isSymbolicLinkKey])
    {
      for case let file as URL in tree {
        if try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
          throw CocoaError(.fileReadUnsupportedScheme)
        }
      }
    }
    try fm.moveItem(at: staged, to: destination)
  }

  private func requestPassword() throws -> String {
    let answer = DispatchQueue.main.sync {
      Panel().ask(tr("Enter password") + "\n" + self.name, secret: true)
    }
    guard let answer, !answer.isEmpty else { throw EngineError.cancelled }
    return answer
  }
}
