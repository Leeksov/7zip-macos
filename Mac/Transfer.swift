import AppKit
import SwiftUI

/// A trailing slash denotes a directory. Only a single input can target a new file name.
enum TransferPath {
  static func folder(_ path: String) -> String {
    path.isEmpty || path.hasSuffix("/") ? path : path + "/"
  }

  static func resolve(_ text: String, sources: [String]) throws -> String {
    guard !text.isEmpty, !text.utf8.contains(0), let first = sources.first else {
      throw CocoaError(.fileWriteInvalidFileName)
    }
    let expanded = (text as NSString).expandingTildeInPath
    let base = URL(fileURLWithPath: first, isDirectory: false).deletingLastPathComponent()
    let target = URL(fileURLWithPath: expanded, isDirectory: false, relativeTo: base)
      .absoluteURL.standardizedFileURL
    var isDirectory: ObjCBool = false
    let exists = FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory)
    let folderRequested = sources.count > 1 || text.hasSuffix("/")
    guard !(exists && !isDirectory.boolValue && folderRequested) else {
      throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: target.path])
    }
    return folderRequested || isDirectory.boolValue ? folder(target.path) : target.path
  }
}

private struct TransferSummary {
  var folders = 0
  var files = 0
  var bytes: Int64 = 0
  var missing = 0
  var directory: String?
  var names: [String] = []

  init(_ sources: [String]) {
    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
    for (index, path) in sources.enumerated() {
      if Task.isCancelled { return }
      let file = URL(fileURLWithPath: path, isDirectory: false)
      let values = try? file.resourceValues(forKeys: keys)
      let folder = values?.isDirectory == true && values?.isSymbolicLink != true
      if folder {
        folders += 1
      } else if let size = values?.fileSize {
        files += 1
        bytes += Int64(size)
      } else {
        missing += 1
      }
      let parent = file.deletingLastPathComponent().path
      if index == 0 { directory = parent }
      if parent != directory { directory = nil }
      if index < 8 { names.append(file.lastPathComponent + (folder ? "/" : "")) }
    }
    if directory == nil { names = Array(sources.prefix(8)) }
    if names.count < sources.count { names.append("…") }
  }
}

struct TransferDialog: View {
  @AppStorage("macOS27Style") private var modern = false
  let sources: [String]
  let initial: String
  let move: Bool
  let onRun: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var destination = ""
  @State private var summary: TransferSummary?
  @State private var error = ""
  @State private var recents: [String] = []
  @FocusState private var editing: Bool
  private let historyKey = "transfer.recentDirectories"

  private func browse() {
    let picker = NSOpenPanel()
    picker.canChooseFiles = false
    picker.canChooseDirectories = true
    picker.canCreateDirectories = true
    picker.allowsMultipleSelection = false
    picker.message = tr("Select destination folder.")
    picker.prompt = tr("Choose")
    if let current = try? TransferPath.resolve(destination, sources: sources) {
      let target = URL(fileURLWithPath: current, isDirectory: current.hasSuffix("/"))
      picker.directoryURL = target.hasDirectoryPath ? target : target.deletingLastPathComponent()
    }
    if picker.runModal() == .OK, let selected = picker.url {
      destination = TransferPath.folder(selected.path)
    }
  }

  private func submit() {
    do {
      let path = try TransferPath.resolve(destination, sources: sources)
      let directory =
        path.hasSuffix("/")
        ? path : TransferPath.folder((path as NSString).deletingLastPathComponent)
      let temp = TransferPath.folder(
        FileManager.default.temporaryDirectory.standardizedFileURL.path)
      if !directory.hasPrefix(temp) {
        let recent = [directory] + recents.filter { $0 != directory }.prefix(19)
        UserDefaults.standard.set(recent, forKey: historyKey)
      }
      onRun(path)
    } catch {
      self.error = error.localizedDescription
    }
  }

  private var controls: some View {
    HStack(spacing: modern ? 9 : 5) {
      HStack(spacing: 0) {
        TextField("", text: $destination)
          .focused($editing)
          .accessibilityLabel(move ? tr("Move to") : tr("Copy to"))
          .onSubmit { submit() }
        Menu {
          ForEach(recents, id: \.self) { path in
            Button(path) { destination = path }
          }
          Divider()
          Button(tr("Clear History")) {
            recents.removeAll()
            UserDefaults.standard.removeObject(forKey: historyKey)
          }
        } label: {
          Image(systemName: "chevron.down")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24, height: 22)
        .disabled(recents.isEmpty).help(tr("Folders History")).accessibilityLabel(
          tr("Folders History"))
      }
      Button(action: browse) {
        if modern {
          Image(systemName: "folder").font(.body.weight(.medium))
        } else {
          Text(verbatim: "…")
        }
      }.buttonStyle(DialogButton(width: modern ? 42 : 34))
        .help(tr("Browse")).accessibilityLabel(tr("Browse"))
    }
  }

  private var modernDetails: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let summary {
        HStack(spacing: 16) {
          if summary.folders > 0 {
            Label(tr("Folders") + ": " + summary.folders.formatted(), systemImage: "folder")
          }
          if summary.files > 0 {
            Label(tr("Files") + ": " + summary.files.formatted(), systemImage: "doc")
          }
          if summary.missing > 0 {
            Label(
              tr("Unknown") + ": " + summary.missing.formatted(), systemImage: "questionmark.circle"
            )
          }
          Spacer()
          Text(ByteCountFormatter.string(fromByteCount: summary.bytes, countStyle: .file))
            .help(summary.bytes.formatted() + " B")
        }.font(.callout.weight(.medium)).monospacedDigit()
        if let source = summary.directory {
          Text(verbatim: source).lineLimit(1).truncationMode(.middle).font(.callout)
            .foregroundStyle(.secondary).textSelection(.enabled)
        }
        Divider()
        ScrollView {
          VStack(alignment: .leading, spacing: 7) {
            ForEach(summary.names.indices, id: \.self) { i in
              if i < sources.count {
                HStack(spacing: 7) {
                  Image(nsImage: NSWorkspace.shared.icon(forFile: sources[i]))
                    .resizable().frame(width: 16, height: 16).accessibilityHidden(true)
                  Text(verbatim: summary.names[i]).lineLimit(1).truncationMode(.middle)
                    .help(sources[i]).textSelection(.enabled)
                }
              } else {
                Text("…").foregroundStyle(.secondary)
              }
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: CGFloat(max(1, min(summary.names.count, 6))) * 23)
      } else {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
      }
    }.padding(14).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
      .overlay(
        RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08)).allowsHitTesting(
          false))
  }

  private var details: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 3) {
        if let summary {
          HStack(spacing: 14) {
            if summary.folders > 0 { Text(tr("Folders") + ": " + summary.folders.formatted()) }
            if summary.files > 0 {
              Text(tr("Files") + ": " + summary.files.formatted())
              Text(tr("Size") + ": " + summary.bytes.formatted() + " B")
            }
            if summary.missing > 0 { Text(tr("Unknown") + ": " + summary.missing.formatted()) }
          }
          if let directory = summary.directory {
            Text(TransferPath.folder(directory)).lineLimit(1).truncationMode(.middle).padding(
              .top, 4)
          }
          ForEach(summary.names.indices, id: \.self) { i in
            Text(summary.names[i]).lineLimit(1).truncationMode(.middle).padding(.leading, 10)
          }
        } else {
          Text(
            tr("{0} object(s) selected").replacingOccurrences(
              of: "{0}", with: sources.count.formatted()))
        }
      }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
    }.frame(height: 126)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: modern ? 12 : 7) {
      Text(move ? tr("Move to:") : tr("Copy to:")).fontWeight(modern ? .medium : nil)
      controls
      if modern { modernDetails } else { details }
      if sources.count == 1 {
        Text(tr("End a new folder path with /, or enter a new file name."))
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 7) {
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(destination, forType: .string)
        } label: {
          if modern {
            Label(tr("Copy Path"), systemImage: "doc.on.doc")
          } else {
            Text(tr("Copy Path"))
          }
        }.disabled(destination.isEmpty)
        Spacer()
        Button(tr("OK"), action: submit).keyboardShortcut(.defaultAction)
          .buttonStyle(DialogButton(primary: true)).disabled(destination.isEmpty || sources.isEmpty)
        Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
      }
    }
    .frame(width: modern ? 530 : 500)
    .modifier(DialogWindow(title: move ? tr("Move") : tr("Copy")))
    .onAppear {
      destination =
        sources.count == 1 && initial == sources.first ? initial : TransferPath.folder(initial)
      recents = UserDefaults.standard.stringArray(forKey: historyKey) ?? []
      editing = true
    }
    .task {
      let worker = Task.detached(priority: .userInitiated) { [sources] in TransferSummary(sources) }
      await withTaskCancellationHandler {
        let result = await worker.value
        if !Task.isCancelled { summary = result }
      } onCancel: {
        worker.cancel()
      }
    }
    .alert("7-Zip", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
      Button(tr("OK")) { error = "" }
    } message: {
      Text(error)
    }
  }
}
