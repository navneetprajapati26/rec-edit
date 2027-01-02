import AppKit

/// Asks for the id and secret of the user's own app in a Mac window, so that the secret never passes through Flutter.
@MainActor
enum AppSecretSheet {
  static func ask(title: String, text: String, id idName: String, secret secretName: String,
                  over window: NSWindow?) async -> (id: String, secret: String)? {
    let id = NSTextField(), secret = NSSecureTextField()
    for (field, name) in [(id, idName), (secret, secretName)] {
      field.placeholderString = name
      field.setAccessibilityLabel(name)
      field.widthAnchor.constraint(equalToConstant: 300).isActive = true
    }
    let fields = NSStackView(views: [id, secret])
    fields.orientation = .vertical
    fields.spacing = 8
    fields.frame = NSRect(x: 0, y: 0, width: 300, height: 56)
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    alert.accessoryView = fields
    alert.addButton(withTitle: "Save")
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = id
    id.nextKeyView = secret
    let answer = if let window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
    return answer == .alertFirstButtonReturn ? (id.stringValue, secret.stringValue) : nil
  }
}
