import FinderSync
import SwiftUI

struct FinderOptions: View {
  @Binding var draft: FinderPreferences
  @AppStorage("macOS27Style") private var modern = false
  @Environment(\.colorScheme) var colors
  @State private var active = FIFinderSyncController.isExtensionEnabled
  private var entries: [(String, String)] {
    let name = "“" + tr("<Archive>")
    return [
      ("open", tr("Open archive")),
      ("as", tr("Open archive") + "    ▶"),
      ("extract", tr("Extract") + "…"),
      ("here", tr("Extract Here")),
      ("folder", tr("Extract to:") + " “" + tr("<Folder>") + "/”"),
      ("test", tr("Test archive")),
      ("add", tr("Add to archive…")),
      ("7z", tr("Add to {0}").replacingOccurrences(of: "{0}", with: name + ".7z”")),
      ("zip", tr("Add to {0}").replacingOccurrences(of: "{0}", with: name + ".zip”")),
      ("mail", tr("Compress and email…")),
      (
        "mail-7z",
        tr("Compress to {0} and email").replacingOccurrences(of: "{0}", with: name + ".7z”")
      ),
      (
        "mail-zip",
        tr("Compress to {0} and email").replacingOccurrences(of: "{0}", with: name + ".zip”")
      ),
      ("crc-root", "CRC SHA    ▶"),
      ("crc", "7-Zip    ▶    CRC SHA    ▶"),
    ]
  }

  var body: some View {
    VStack(alignment: .leading, spacing: modern ? 10 : 6) {
      HStack {
        Toggle(
          tr("Integrate 7-Zip to shell context menu"),
          isOn: Binding(
            get: { active }, set: { _ in FIFinderSyncController.showExtensionManagementInterface() }
          ))
        Spacer(minLength: 0)
        Button("Finder…") { FIFinderSyncController.showExtensionManagementInterface() }
      }
      Toggle(tr("Cascaded context menu"), isOn: $draft.cascade)
      Toggle(tr("Icons in context menu"), isOn: $draft.icons)
      Toggle(tr("Eliminate duplication of root folder"), isOn: $draft.deduplicate)
      Text(tr("Context menu items:")).padding(.top, 3)
      ScrollView {
        VStack(alignment: .leading, spacing: 3) {
          ForEach(entries, id: \.0) { key, title in
            Toggle(
              title,
              isOn: Binding(
                get: { !draft.disabled.contains(key) },
                set: { enabled in
                  if enabled { draft.disabled.remove(key) } else { draft.disabled.insert(key) }
                })
            ).lineLimit(1).frame(height: modern ? 24 : 17)
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(modern ? 10 : 5)
      }.background(
        modern ? Color(nsColor: .textBackgroundColor) : Color(white: colors == .dark ? 0.125 : 1)
      )
      .clipShape(RoundedRectangle(cornerRadius: modern ? 12 : 0))
      .overlay(
        RoundedRectangle(cornerRadius: modern ? 12 : 0).strokeBorder(
          .gray.opacity(modern ? 0.25 : 0.65)))
    }.onReceive(
      NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
    ) { _ in
      active = FIFinderSyncController.isExtensionEnabled
    }
  }
}
