import AppKit
import SwiftUI

struct AboutDialog: View {
  @AppStorage("macOS27Style") private var modern = false
  @Environment(\.dismiss) private var dismiss
  @State private var showLicense = false
  private let version =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "26.06"
  #if arch(arm64)
    private let architecture = "arm64"
  #else
    private let architecture = "x64"
  #endif

  var body: some View {
    if modern {
      VStack(spacing: 10) {
        Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
          .frame(width: 92, height: 92)
          .shadow(color: .black.opacity(0.13), radius: 8, y: 4)
          .accessibilityHidden(true)
        Text("7-Zip").font(.system(size: 26, weight: .bold))
        Text(verbatim: "\(version)  ·  \(architecture)  ·  2026-11-06")
          .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        VStack(spacing: 5) {
          Text(tr("Unofficial macOS port")).fontWeight(.medium)
          Text(verbatim: "Copyright © 1999–2026 Igor Pavlov")
          Text(tr("7-Zip is free software"))
        }
        .multilineTextAlignment(.center).foregroundStyle(.secondary)
        .padding(.vertical, 8)
        HStack(spacing: 20) {
          if let address = URL(string: "https://www.7-zip.org/") {
            Link(destination: address) {
              Label("7-zip.org", systemImage: "safari")
            }
          }
          licenseButton
        }.buttonStyle(.link)
        Button(tr("OK")) { dismiss() }
          .buttonStyle(DialogButton(width: 104, primary: true)).keyboardShortcut(.defaultAction)
          .padding(.top, 8)
      }.frame(width: 312)
        .modifier(DialogWindow(title: tr("About 7-Zip")))
    } else {
      classic
    }
  }

  private var classic: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let file = Bundle.main.url(forResource: "Logo", withExtension: "png"),
        let logo = NSImage(contentsOf: file)
      {
        Image(nsImage: logo).interpolation(.none).resizable().frame(width: 110, height: 63)
          .accessibilityLabel("7-Zip")
      }
      Text("7-Zip \(version) (\(architecture))").padding(.top, 4)
      Text(verbatim: "2026-11-06")
      Text(verbatim: "Copyright (c) 1999-2026 Igor Pavlov").lineLimit(1).minimumScaleFactor(0.85)
      Text(tr("7-Zip is free software")).fixedSize(horizontal: false, vertical: true)
      Text(tr("Unofficial macOS port")).foregroundStyle(.secondary)
      licenseButton
      HStack {
        Button("www.7-zip.org") {
          if let url = URL(string: "https://www.7-zip.org/") { NSWorkspace.shared.open(url) }
        }.buttonStyle(DialogButton(width: 96))
        Spacer()
        Button(tr("OK")) { dismiss() }
          .buttonStyle(DialogButton(width: 96, primary: true)).keyboardShortcut(.defaultAction)
      }.padding(.top, 14)
    }.frame(width: 220, alignment: .leading)
      .modifier(DialogWindow(title: tr("About 7-Zip")))
  }

  private var licenseButton: some View {
    Button {
      showLicense = true
    } label: {
      if modern { Label(tr("License"), systemImage: "doc.text") } else { Text(tr("License")) }
    }.buttonStyle(.link)
      .popover(isPresented: $showLicense) {
        ScrollView {
          Text(verbatim: license).font(.system(size: 12, design: .monospaced))
            .textSelection(.enabled).padding()
        }.frame(width: 520, height: 340)
      }
  }

  private var license: String {
    ["License", "SFX-NOTICE", "Windows-License", "copying", "unRarLicense", "CREDITS"].compactMap {
      file in
      Bundle.main.url(forResource: file, withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }.joined(separator: "\n\n")
  }
}

private struct ScratchFolder: Identifiable {
  let id: String
  let node: UInt64
  let modified: Date
  let bytes: Int64
  let files: Int
  let folders: Int
  let member: String
  var name: String { URL(fileURLWithPath: id).lastPathComponent }

  // Never discover cleanup candidates by scanning the system-wide temporary directory.
  // Inspect only the tracked, inactive scratch directories supplied by the panels.
  static func identity(_ path: String) -> UInt64? {
    let fm = FileManager.default
    let url = URL(fileURLWithPath: path, isDirectory: true)
    guard UUID(uuidString: url.lastPathComponent) != nil,
      url.deletingLastPathComponent().resolvingSymlinksInPath().path
        == fm.temporaryDirectory.resolvingSymlinksInPath().path,
      let attributes = try? fm.attributesOfItem(atPath: path),
      attributes[.type] as? FileAttributeType == .typeDirectory,
      (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
    else { return nil }
    return (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
  }

  init?(_ path: String) {
    guard let inode = Self.identity(path) else { return nil }
    let base = URL(fileURLWithPath: path)
    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
    var failed = false
    guard
      let items = FileManager.default.enumerator(
        at: base, includingPropertiesForKeys: Array(keys),
        errorHandler: { _, _ in
          failed = true
          return false
        }
      )
    else { return nil }
    var total: Int64 = 0
    var fileCount = 0
    var folderCount = 0
    var child = ""
    for case let file as URL in items {
      guard !Task.isCancelled, let values = try? file.resourceValues(forKeys: keys) else {
        return nil
      }
      if values.isSymbolicLink == true {
        items.skipDescendants()
        fileCount += 1
        child = file.lastPathComponent
      } else if values.isDirectory == true {
        folderCount += 1
      } else {
        fileCount += 1
        child = file.lastPathComponent
        total += Int64(values.fileSize ?? 0)
      }
    }
    guard !failed, inode == Self.identity(path) else { return nil }
    id = path
    node = inode
    modified =
      (try? base.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
      ?? .distantPast
    files = fileCount
    folders = folderCount
    bytes = total
    member = fileCount == 1 ? child : ""
  }
}

struct TemporaryFiles: View {
  @AppStorage("macOS27Style") private var modern = false
  let paths: [String]
  /// Only directories actually moved to Trash are reported.
  let done: ([String]) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var rows: [ScratchFolder] = []
  @State private var selected = Set<String>()
  @State private var sort = [KeyPathComparator(\ScratchFolder.modified, order: .reverse)]
  @State private var loading = true
  @State private var confirmation = false
  @State private var error = ""

  private static let timestamp: DateFormatter = {
    let result = DateFormatter()
    result.locale = Locale(identifier: "en_US_POSIX")
    result.dateFormat = "yyyy-MM-dd HH:mm"
    return result
  }()

  private func reveal() {
    NSWorkspace.shared.activateFileViewerSelecting(
      rows.filter { selected.contains($0.id) }.map { URL(fileURLWithPath: $0.id) })
  }

  private func moveToTrash() {
    var removed = [String]()
    for row in rows where selected.contains(row.id) && paths.contains(row.id) {
      do {
        guard ScratchFolder.identity(row.id) == row.node else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.trashItem(at: URL(fileURLWithPath: row.id), resultingItemURL: nil)
        removed.append(row.id)
      } catch {
        self.error = error.localizedDescription
        break
      }
    }
    if !removed.isEmpty {
      rows.removeAll { removed.contains($0.id) }
      selected.subtract(removed)
      done(removed)
    }
  }

  var body: some View {
    VStack(spacing: modern ? 16 : 10) {
      Table(rows, selection: $selected, sortOrder: $sort) {
        TableColumn(tr("Name"), value: \.name) { row in
          HStack(spacing: modern ? 7 : 4) {
            Image(systemName: "folder.fill").foregroundStyle(
              modern ? Color.accentColor : Color.yellow)
            Text(verbatim: row.name).lineLimit(1).truncationMode(.middle).help(row.id)
          }
        }.width(min: 140, ideal: 190)
        TableColumn(tr("Modified"), value: \.modified) { row in
          Text(verbatim: Self.timestamp.string(from: row.modified))
        }.width(modern ? 140 : 125)
        TableColumn(tr("Size"), value: \.bytes) { row in
          Text(verbatim: ByteCountFormatter.string(fromByteCount: row.bytes, countStyle: .file))
            .frame(maxWidth: .infinity, alignment: .trailing)
        }.width(80)
        TableColumn(tr("Files"), value: \.files) { row in
          Text(row.files.formatted()).frame(maxWidth: .infinity, alignment: .trailing)
        }.width(60)
        TableColumn(tr("Folders"), value: \.folders) { row in
          Text(row.folders.formatted()).frame(maxWidth: .infinity, alignment: .trailing)
        }.width(60)
        TableColumn(tr("Name 2"), value: \.member).width(min: 120, ideal: 140)
      }.tableStyle(.inset(alternatesRowBackgrounds: modern))
        .environment(\.defaultMinListRowHeight, modern ? 28 : 19)
        .clipShape(RoundedRectangle(cornerRadius: modern ? 12 : 0, style: .continuous))
        .overlay {
          if modern {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .strokeBorder(.primary.opacity(0.09))
              .allowsHitTesting(false)
          }
        }
        .overlay {
          if loading {
            ProgressView()
          } else if rows.isEmpty && modern {
            ContentUnavailableView(tr("No temporary files to delete."), systemImage: "tray")
          } else if rows.isEmpty {
            Text(tr("No temporary files to delete.")).foregroundStyle(.secondary)
          }
        }
        .onChange(of: sort) { _, value in rows.sort(using: value) }
        .onDeleteCommand { if !selected.isEmpty { confirmation = true } }
      if !error.isEmpty { Text(error).foregroundStyle(.red) }
      HStack {
        if modern {
          Label("\(selected.count) / \(rows.count)", systemImage: "checkmark.circle")
            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        } else {
          Text("\(selected.count) / \(rows.count)")
        }
        Spacer()
        Button(tr("Show in Finder")) { reveal() }.disabled(selected.isEmpty)
        Button(tr("Delete")) { confirmation = true }.disabled(selected.isEmpty)
        Button(tr("Close")) { dismiss() }.keyboardShortcut(.cancelAction)
      }
    }.frame(width: modern ? 810 : 780, height: modern ? 400 : 375)
      .modifier(DialogWindow(title: tr("Delete Temporary Files")))
      .alert(tr("Move the selected temporary folders to Trash?"), isPresented: $confirmation) {
        Button(tr("Move to Trash"), role: .destructive) { moveToTrash() }
        Button(tr("Cancel"), role: .cancel) {}
      }
      .task {
        let inputs = Set(paths)
        let scan = Task.detached(priority: .userInitiated) { inputs.compactMap(ScratchFolder.init) }
        let folders = await withTaskCancellationHandler(
          operation: { await scan.value }, onCancel: { scan.cancel() })
        guard !Task.isCancelled else { return }
        rows = folders.sorted(using: sort)
        loading = false
      }
  }
}
