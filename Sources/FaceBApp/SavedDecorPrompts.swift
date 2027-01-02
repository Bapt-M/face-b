import AppKit
import FaceBCore

/// The questions asked when saved decors are named, put back or deleted.
@MainActor
enum SavedDecorPrompts {
    enum Unsaved { case save, replace, cancel }

    /// Returns `nil` when the user gives up.
    static func name(suggestion: String, among decors: [SavedDecor]) -> String? {
        var text = suggestion
        while true {
            let field = NSTextField(string: text)
            field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
            field.placeholderString = "Nom du décor"
            let alert = NSAlert()
            alert.messageText = "Enregistrer le décor actuel"
            alert.informativeText = "Les objets, les images des cadres, le cadrage et la place des paroles sont gardés."
            alert.accessoryView = field
            alert.addButton(withTitle: "Enregistrer")
            alert.addButton(withTitle: "Annuler")
            alert.window.initialFirstResponder = field
            guard run(alert) == .alertFirstButtonReturn else { return nil }
            text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            guard let old = decors.named(text) else { return text }
            if confirm("Remplacer « \(old.name) » ?", "Un décor porte déjà ce nom. Son contenu actuel sera perdu.", "Remplacer") {
                return text
            }
        }
    }

    static func unsaved(_ decor: Decor, before name: String) -> Unsaved {
        let alert = NSAlert()
        alert.messageText = "Enregistrer d’abord le décor « \(decor.label) » en place ?"
        alert.informativeText = "« \(name) » va prendre sa place. Sans enregistrement, l’aménagement actuel sera perdu."
        alert.addButton(withTitle: "Enregistrer…")
        alert.addButton(withTitle: "Annuler")
        alert.addButton(withTitle: "Ne pas enregistrer").hasDestructiveAction = true
        return switch run(alert) {
        case .alertFirstButtonReturn: .save
        case .alertThirdButtonReturn: .replace
        default: .cancel
        }
    }

    static func confirmDeletion(of name: String) -> Bool {
        confirm("Supprimer « \(name) » ?", "Le décor affiché sur le bureau ne change pas.", "Supprimer")
    }

    static func show(_ error: any Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Le décor n’a pas pu être enregistré."
        alert.informativeText = error.localizedDescription
        _ = run(alert)
    }

    private static func confirm(_ title: String, _ text: String, _ action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: action).hasDestructiveAction = true
        alert.addButton(withTitle: "Annuler")
        return run(alert) == .alertFirstButtonReturn
    }

    private static func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApp.activate()
        return alert.runModal()
    }
}
