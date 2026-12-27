import AppKit

extension Panel {
  func sidecarComment() {
    guard !inside, !loading, !busy, selection.count == 1, let item = selected.first else { return }
    do {
      let edit = try Sidecar.Edit(path: item.id)
      let alert = NSAlert()
      alert.messageText = tr("Comment") + " — " + edit.name
      alert.informativeText =
        tr(edit.existing ? "Update descript.ion" : "Create descript.ion") + "\n" + edit.file.path
      let input = NSTextField(string: edit.comment)
      input.frame = NSRect(x: 0, y: 0, width: 400, height: 24)
      input.usesSingleLineMode = true
      alert.accessoryView = input
      alert.window.initialFirstResponder = input
      alert.addButton(withTitle: tr("Save"))
      alert.addButton(withTitle: tr("Cancel"))
      guard alert.runModal() == .alertFirstButtonReturn else { return }
      try edit.save(input.stringValue)
      changed()
    } catch { message(error.localizedDescription) }
  }
}
