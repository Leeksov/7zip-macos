import AppKit
import SwiftUI

/// A single, low-contrast backdrop behind the navigation controls. Keep the
/// file list opaque so names, selection and metadata remain easy to read.
struct WorkspaceBackground: View {
  @Environment(\.colorScheme) var scheme
  @Environment(\.accessibilityReduceTransparency) var reduceTransparency
  var body: some View {
    ZStack {
      Color(nsColor: .windowBackgroundColor)
      if !reduceTransparency {
        LinearGradient(
          colors: [
            Color.accentColor.opacity(scheme == .dark ? 0.13 : 0.10),
            Color.clear,
            Color.indigo.opacity(scheme == .dark ? 0.08 : 0.055),
          ], startPoint: .topLeading, endPoint: .bottomTrailing)
      }
    }.ignoresSafeArea()
  }
}

struct WorkspaceSurface: ViewModifier {
  var active = false
  @Environment(\.accessibilityReduceTransparency) var reduceTransparency
  @Environment(\.colorSchemeContrast) var contrast
  func body(content: Content) -> some View {
    let edge = RoundedRectangle(cornerRadius: 19, style: .continuous)
    content
      .background {
        if reduceTransparency {
          edge.fill(Color(nsColor: .controlBackgroundColor))
        } else {
          edge.fill(.regularMaterial)
        }
      }
      .clipShape(edge)
      .overlay(
        edge.strokeBorder(
          active
            ? Color.accentColor.opacity(0.65)
            : .primary.opacity(contrast == .increased ? 0.35 : 0.11), lineWidth: active ? 1.5 : 0.75
        )
        .allowsHitTesting(false)
      )
      .shadow(color: .black.opacity(0.045), radius: 5, y: 2)
  }
}

private struct Place: Identifiable {
  let path: String
  let label: String
  let symbol: String
  var id: String { path }
}

struct Places: View {
  @ObservedObject var panel: Panel
  @AppStorage("favoriteSlots") private var saved = Data()
  @State private var disks: [Place] = []
  @State private var hovered: String?
  private var shortcuts: [Place] {
    let home = NSHomeDirectory()
    return [
      Place(path: home, label: tr("Home"), symbol: "house"),
      Place(path: home + "/Desktop", label: tr("Desktop"), symbol: "menubar.dock.rectangle"),
      Place(path: home + "/Documents", label: tr("Documents"), symbol: "doc.on.doc"),
      Place(path: home + "/Downloads", label: tr("Downloads"), symbol: "arrow.down.circle"),
      Place(path: "/Applications", label: tr("Applications"), symbol: "square.grid.2x2"),
    ]
  }
  private var favorites: [Place] {
    guard let slots = try? JSONDecoder().decode([Int: String].self, from: saved) else { return [] }
    var used = Set(shortcuts.map(\.path))
    return slots.keys.sorted().compactMap { index in
      guard let path = slots[index], used.insert(path).inserted else { return nil }
      return Place(path: path, label: (path as NSString).lastPathComponent, symbol: "star")
    }
  }
  private var recents: [Place] {
    var seen = Set((shortcuts + favorites + disks).map(\.path))
    seen.insert(panel.currentLocation)
    return Array(
      panel.history.compactMap { path -> Place? in
        guard seen.insert(path).inserted, !path.isEmpty else { return nil }
        let title = (path as NSString).lastPathComponent
        let ext = (title as NSString).pathExtension.lowercased()
        return Place(
          path: path, label: title,
          symbol: archiveExtensions.contains(ext) ? "doc.zipper" : "folder")
      }.prefix(7))
  }
  private func reloadDisks() {
    let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeIsInternalKey]
    let volumes =
      FileManager.default.mountedVolumeURLs(
        includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
    var result = [Place]()
    for volume in volumes where volume.path == "/" || volume.path.hasPrefix("/Volumes/") {
      let values = try? volume.resourceValues(forKeys: Set(keys))
      let name = values?.volumeLocalizedName ?? volume.lastPathComponent
      result.append(
        Place(
          path: volume.path, label: name,
          symbol: values?.volumeIsInternal == false ? "externaldrive" : "internaldrive"))
    }
    disks = result.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
  }
  private func group(_ title: String, _ places: [Place]) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        .padding(.leading, 10).padding(.bottom, 5)
      ForEach(places) { place in
        let isCurrent = panel.currentLocation == place.path
        Button {
          panel.navigate(place.path)
        } label: {
          HStack(spacing: 8) {
            Image(systemName: place.symbol).font(.system(size: 14, weight: .medium))
              .foregroundStyle(Color.accentColor).frame(width: 20)
            Text(place.label).font(.system(size: 13, weight: isCurrent ? .medium : .regular))
              .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
          }.padding(.horizontal, 9).frame(height: 31)
            .background(
              isCurrent
                ? Color.accentColor.opacity(0.17)
                : .primary.opacity(hovered == place.path ? 0.06 : 0),
              in: RoundedRectangle(cornerRadius: 9)
            )
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
          .onHover { hovered = $0 ? place.path : nil }
          .help(place.path)
          .accessibilityAddTraits(isCurrent ? .isSelected : [])
          .contextMenu {
            Button(tr("Open")) { panel.navigate(place.path) }
            Button(tr("Copy Path")) {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(place.path, forType: .string)
            }
          }
      }
    }
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 21) {
        group(tr("Places"), shortcuts)
        if !favorites.isEmpty { group(tr("Favorites"), favorites) }
        if !disks.isEmpty { group(tr("Locations"), disks) }
        if !recents.isEmpty { group(tr("Recent"), recents) }
      }.padding(.horizontal, 8).padding(.vertical, 15)
    }.scrollIndicators(.automatic).frame(width: 182)
      .modifier(WorkspaceSurface())
      .disabled(panel.busy || panel.loading || panel.sheet != nil)
      .onAppear(perform: reloadDisks)
      .onReceive(
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)
      ) { _ in reloadDisks() }
      .onReceive(
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)
      ) { _ in reloadDisks() }
  }
}

struct StatusStrip: View {
  @ObservedObject var panel: Panel
  private var count: String {
    let total = panel.rows.count.formatted()
    let selected = panel.selection.count.formatted()
    if panel.selection.isEmpty { return total + " " + tr(panel.rows.count == 1 ? "item" : "items") }
    return selected + " " + tr("of") + " " + total + " " + tr("selected")
  }
  var body: some View {
    HStack(spacing: 7) {
      if panel.busy {
        ProgressView().controlSize(.small)
        Text(panel.operation).lineLimit(1)
        Spacer()
        Button(tr("Cancel")) { panel.engine.cancel() }.controlSize(.small)
      } else {
        Image(systemName: panel.inside ? "doc.zipper" : "folder").foregroundStyle(Color.accentColor)
        Text(count).monospacedDigit().lineLimit(1)
        if !panel.selection.isEmpty {
          let bytes = panel.selected.reduce(Int64(0)) { sum, row in
            let amount = max(0, row.size)
            return min(Int64.max - amount, sum) + amount
          }
          if bytes > 0 {
            Text("·")
            Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
              .monospacedDigit().lineLimit(1)
          }
        }
        Spacer(minLength: 2)
        if panel.selection.count == 1, let item = panel.selected.first {
          Text(item.name).truncationMode(.middle).lineLimit(1)
        }

      }
    }.font(.system(size: 11.5)).foregroundStyle(.secondary)
      .padding(.horizontal, 12).frame(height: 30)
  }
}

/// The classic bar and the system menu bar use the same command definitions.
/// Focus follows the active pane, including when a second pane is closed.
struct WorkspaceCommands: Commands {
  @FocusedObject private var focused: Panel?
  @AppStorage("macOS27Style") private var modern = false
  @AppStorage("dual") private var dual = false
  @AppStorage("theme") private var theme = 0
  @AppStorage("showPlaces") private var showPlaces = true
  @AppStorage("language") private var language = "en"
  private var current: Panel? {
    guard let p = focused, p.sheet == nil, !p.busy, !p.loading else { return nil }
    return p
  }
  var body: some Commands {
    CommandGroup(replacing: .appSettings) {
      Button(tr("Settings") + "…") { current?.sheet = .settings }
        .keyboardShortcut(",").disabled(current == nil)
    }
    CommandGroup(replacing: .appInfo) {
      Button(tr("About 7-Zip…")) { current?.sheet = .about }.disabled(current == nil)
    }
    CommandGroup(after: .newItem) {
      if modern, let p = current {
        FileMenu(p: p)
        Divider()
        ArchiveMenu(p: p)
      }
    }
    CommandGroup(after: .pasteboard) {
      if modern, let p = current {
        Divider()
        SelectionCommands(panel: p).entries
      }
    }
    CommandGroup(after: .toolbar) {
      if modern, let p = current {
        Toggle(tr("Show Sidebar"), isOn: $showPlaces)
          .keyboardShortcut("s", modifiers: [.option, .command])
        Bar(p: p, dual: $dual, theme: $theme).viewItems
      }
    }
    CommandMenu(tr("Favorites")) {
      if let p = current { FavoriteSlots(panel: p).entries }
    }
    CommandMenu(tr("Tools")) {
      if let p = current { Bar(p: p, dual: $dual, theme: $theme).toolsItems }
    }
    CommandGroup(replacing: .help) {
      if let p = current { Bar(p: p, dual: $dual, theme: $theme).helpItems }
    }
  }
}
