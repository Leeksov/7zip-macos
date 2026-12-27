import SwiftUI
import UniformTypeIdentifiers

private struct PreferencePath: View {
  let label: String
  @Binding var value: String
  var folder = false

  private func browse() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = folder
    panel.canChooseFiles = !folder
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = folder
    panel.message = folder ? tr("Specify a location for temporary archive files.") : label
    if !folder { panel.allowedContentTypes = [.applicationBundle] }
    if let current = absoluteURL(value) {
      panel.directoryURL = folder ? current : current.deletingLastPathComponent()
    } else if !folder {
      panel.directoryURL =
        FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first
    }
    if panel.runModal() == .OK, let url = panel.url { value = url.path }
  }

  var body: some View {
    HStack(spacing: 5) {
      TextField("", text: $value).accessibilityLabel(label)
      Button("…", action: browse).buttonStyle(DialogButton(width: 32))
        .accessibilityLabel(tr("Choose") + " " + label)
    }
  }
}

struct FolderOptions: View {
  @Binding var draft: FolderPreferences

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      Text(tr("Working folder"))
      Picker(tr("Working folder"), selection: $draft.location) {
        Text(tr("System temp folder")).tag(FolderPreferences.Location.system)
        Text(tr("Current")).tag(FolderPreferences.Location.current)
        Text(tr("Specified:")).tag(FolderPreferences.Location.specified)
      }.pickerStyle(.radioGroup).labelsHidden().toggleStyle(.automatic)
      PreferencePath(label: tr("Working folder"), value: $draft.specified, folder: true)
        .padding(.leading, 19).disabled(draft.location != .specified)
      Toggle(tr("Use for removable drives only"), isOn: $draft.removableOnly)
        .padding(.top, 4)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct ExternalToolOptions: View {
  @Binding var draft: ToolPreferences

  private func row(_ label: String, _ path: Binding<String>) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label)
      PreferencePath(label: label, value: path)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      row(tr("View") + ":", $draft.viewer)
      row(tr("Editor:"), $draft.editor)
      row(tr("Diff:"), $draft.diff)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}
