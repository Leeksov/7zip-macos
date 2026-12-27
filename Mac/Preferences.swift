import AppKit
import SwiftUI
import UniformTypeIdentifiers

func absoluteURL(_ text: String) -> URL? {
  let expanded = (text as NSString).expandingTildeInPath
  guard expanded.hasPrefix("/"), !expanded.utf8.contains(0) else { return nil }
  return URL(fileURLWithPath: expanded).standardizedFileURL
}

struct FolderPreferences: Equatable {
  enum Location: String { case system, current, specified }

  var location =
    Location(rawValue: UserDefaults.standard.string(forKey: "workLocation") ?? "") ?? .system
  var specified = UserDefaults.standard.string(forKey: "workFolder") ?? ""
  var removableOnly = UserDefaults.standard.object(forKey: "workRemovableOnly") as? Bool ?? true

  private var validDirectory: URL? {
    guard let folder = absoluteURL(specified),
      (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
      FileManager.default.isWritableFile(atPath: folder.path)
    else { return nil }
    return folder
  }

  var validationError: String? {
    location == .specified && validDirectory == nil
      ? tr("Choose an existing, writable working folder.") : nil
  }

  func save() {
    guard validationError == nil else { return }
    let defaults = UserDefaults.standard
    defaults.set(location.rawValue, forKey: "workLocation")
    defaults.set(specified, forKey: "workFolder")
    defaults.set(removableOnly, forKey: "workRemovableOnly")
  }

  /// nil leaves 7zz's default working directory next to the destination archive.
  static func workDirectory(for path: String) -> String? {
    let prefs = FolderPreferences()
    guard prefs.location != .current else { return nil }
    if prefs.removableOnly {
      // The requested archive or one of its parent directories may not exist yet.
      guard var ancestor = absoluteURL(path) else { return nil }
      while ancestor.path != "/" && !FileManager.default.fileExists(atPath: ancestor.path) {
        ancestor.deleteLastPathComponent()
      }
      guard
        let volume = try? ancestor.resolvingSymlinksInPath().resourceValues(
          forKeys: [.volumeIsRemovableKey, .volumeIsEjectableKey]),
        volume.volumeIsRemovable == true || volume.volumeIsEjectable == true
      else { return nil }
    }
    if prefs.location == .specified, let folder = prefs.validDirectory {
      return folder.path
    }
    return FileManager.default.temporaryDirectory.path
  }
}

struct ToolPreferences: Equatable {
  var viewer = UserDefaults.standard.string(forKey: "externalViewer") ?? ""
  var editor = UserDefaults.standard.string(forKey: "externalEditor") ?? ""
  var diff = UserDefaults.standard.string(forKey: "externalDiff") ?? ""

  private static func application(_ text: String) -> URL? {
    guard let url = absoluteURL(text), url.pathExtension.lowercased() == "app",
      let bundle = Bundle(url: url), bundle.bundleIdentifier != Bundle.main.bundleIdentifier,
      bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
      let binary = bundle.executableURL, FileManager.default.isExecutableFile(atPath: binary.path)
    else { return nil }
    return url
  }

  var validationError: String? {
    for value in [viewer, editor, diff] where !value.isEmpty && Self.application(value) == nil {
      return tr("Choose a macOS application or leave the field blank.") + "\n" + value
    }
    return nil
  }

  func save() {
    guard validationError == nil else { return }
    let defaults = UserDefaults.standard
    defaults.set(viewer, forKey: "externalViewer")
    defaults.set(editor, forKey: "externalEditor")
    defaults.set(diff, forKey: "externalDiff")
  }

  /// Resolve only the explicitly selected app bundle. Paths are file URLs, never shell arguments.
  static func open(_ role: String, paths: [String]) -> Bool {
    let prefs = ToolPreferences()
    let tool: String
    switch role {
    case "viewer": tool = prefs.viewer
    case "editor": tool = prefs.editor
    case "diff": tool = prefs.diff
    default: return false
    }
    guard let app = application(tool), paths.count == (role == "diff" ? 2 : 1) else { return false }
    let files = paths.compactMap(absoluteURL)
    guard files.count == paths.count,
      files.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) })
    else { return false }
    NSWorkspace.shared.open(
      files, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()
    ) {
      _, error in
      if let error {
        DispatchQueue.main.async { NSAlert(error: error).runModal() }
      }
    }
    return true
  }
}
