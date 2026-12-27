import AppKit

/// One instance per Extract or Test command. An exception is never reused in another batch.
final class MemoryBatch {
  struct Choice {
    let allow: Bool
    let repeatAction: Bool
    let saveGB: Int?
  }
  typealias Prompt = (_ required: Int, _ allowed: Int, _ file: String, _ ram: Int) -> Choice?

  var skipped = [String]()
  private var remembered: Int?
  private let defaults: UserDefaults
  private let prompt: Prompt
  private let ram: Int

  init(
    defaults: UserDefaults = .standard,
    ram: Int = Int(ProcessInfo.processInfo.physicalMemory >> 30),
    prompt: @escaping Prompt = MemoryRequest.show
  ) {
    self.defaults = defaults
    self.ram = max(1, ram)
    self.prompt = prompt
  }

  /// nil cancels, zero skips this archive, and a positive value is a finite -smemx limit in GiB.
  func decide(required: Int, allowed: Int, file: String) -> Int? {
    precondition(Thread.isMainThread)
    guard required > 0, allowed >= 0 else { return nil }
    if let prior = remembered {
      if prior == 0 {
        skipped.append(file)
        return 0
      }
      if required <= prior { return prior }
    }
    guard let choice = prompt(required, allowed, file, ram) else { return nil }
    if let saved = choice.saveGB {
      guard (1...65536).contains(saved) else { return nil }
      defaults.set(saved, forKey: "memoryGB")
      defaults.set(true, forKey: "limitMemory")
    }
    // A one-time allowance and the optional future limit are independent, as in 7-Zip.
    // Ask again if a subsequent archive would need a larger exception.
    guard !choice.allow || required <= 65536 else { return nil }
    let limit = choice.allow ? required : 0
    remembered = choice.repeatAction ? limit : nil
    if !choice.allow { skipped.append(file) }
    return limit
  }
}

private final class MemoryRequest: NSObject, NSTextFieldDelegate {
  private let alert = NSAlert()
  private let save = NSButton(
    checkboxWithTitle: tr("Change allowed limit for next operations"), target: nil, action: nil)
  private let amount = NSTextField()
  private let stepper = NSStepper()
  private let allow = NSButton(
    radioButtonWithTitle: tr("Allow archive unpacking"), target: nil, action: nil)
  private let skip = NSButton(
    radioButtonWithTitle: tr("Skip archive unpacking"), target: nil, action: nil)
  private let remember = NSButton(
    checkboxWithTitle: tr("Repeat selected action for current operation"), target: nil, action: nil)

  static func show(required: Int, allowed: Int, file: String, ram: Int) -> MemoryBatch.Choice? {
    let dialog = MemoryRequest()
    return dialog.run(required: required, allowed: allowed, file: file, ram: ram)
  }

  private var chosenLimit: Int? {
    let digits = amount.stringValue
    guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) }),
      let value = Int(digits), (1...65536).contains(value)
    else { return nil }
    return value
  }

  private func run(required: Int, allowed: Int, file: String, ram: Int) -> MemoryBatch.Choice? {
    alert.messageText = tr("Memory usage request")
    alert.alertStyle = .warning
    let intro = required >= ram ? tr("The operation was blocked by 7-Zip.") + "\n" : ""
    alert.informativeText =
      intro
      + [
        tr("The operation requires big amount of memory (RAM)."),
        "\(required) GB — " + tr("required memory usage size"),
        "\(allowed) GB — " + tr("allowed memory usage limit"),
        "\(ram) GB — " + tr("RAM size"),
      ].joined(separator: "\n")

    let body = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 194))
    let label = NSTextField(labelWithString: file)
    label.lineBreakMode = .byTruncatingMiddle
    label.isSelectable = true
    label.toolTip = file
    let units = NSTextField(labelWithString: "GB / \(ram) GB (RAM)")
    func put(_ control: NSControl, in parent: NSView, _ x: Int, _ y: Int, _ w: Int, _ h: Int = 22) {
      control.font = .systemFont(ofSize: 12)
      control.frame = NSRect(x: x, y: y, width: w, height: h)
      if let button = control as? NSButton {
        button.toolTip = button.title
        button.target = self
        button.action = #selector(update(_:))
      }
      parent.addSubview(control)
    }
    put(label, in: body, 0, 172, 440)
    put(save, in: body, 0, 145, 440)
    put(amount, in: body, 16, 117, 75)
    put(stepper, in: body, 92, 116, 19, 25)
    put(units, in: body, 120, 116, 290)
    amount.alignment = .right
    amount.delegate = self
    stepper.minValue = 1
    stepper.maxValue = 65536
    stepper.valueWraps = false
    stepper.target = self
    stepper.action = #selector(update(_:))
    stepper.integerValue = min(required, 65536)
    amount.integerValue = stepper.integerValue

    let group = NSBox(frame: NSRect(x: 0, y: 0, width: 440, height: 108))
    group.title = tr("Action")
    body.addSubview(group)
    guard let view = group.contentView else { return nil }
    put(allow, in: view, 5, 51, 410)
    put(skip, in: view, 5, 27, 410)
    put(remember, in: view, 22, 3, 395)
    allow.isEnabled = required <= 65536
    let fits = required < ram && allow.isEnabled
    allow.state = fits ? .on : .off
    skip.state = fits ? .off : .on
    alert.accessoryView = body
    alert.addButton(withTitle: tr("Continue"))
    alert.addButton(withTitle: tr("Cancel")).keyEquivalent = "\u{1b}"
    update(save)
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    let persist = save.state == .on
    guard !persist || chosenLimit != nil else { return nil }
    return MemoryBatch.Choice(
      allow: allow.state == .on, repeatAction: remember.state == .on,
      saveGB: persist ? chosenLimit : nil)
  }

  @objc private func update(_ sender: NSControl) {
    if sender === allow || sender === skip {
      allow.state = sender === allow ? .on : .off
      skip.state = sender === skip ? .on : .off
    }
    if sender === stepper { amount.integerValue = stepper.integerValue }
    amount.isEnabled = save.state == .on
    stepper.isEnabled = amount.isEnabled
    if let valid = chosenLimit { stepper.integerValue = valid }
    let valid = !amount.isEnabled || chosenLimit != nil
    amount.textColor = valid ? .labelColor : .systemRed
    alert.buttons.first?.isEnabled = valid
  }

  func controlTextDidChange(_ obj: Notification) { update(amount) }
}
