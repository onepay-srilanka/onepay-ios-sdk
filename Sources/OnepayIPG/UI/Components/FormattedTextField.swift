import SwiftUI
import UIKit

/// A text field that formats as the customer types (card number, expiry,
/// phone). The text is formatted inside `shouldChangeCharactersIn`, so every
/// keystroke sees the field as it is shown and the cursor stays after the
/// character just typed. SwiftUI's `TextField` can drop keystrokes when its
/// text is rewritten while it has focus.
///
/// A secure field hides its text the way Flutter's `obscureText` does: each
/// character shows as "•" in the SDK font, and the character just typed
/// stays readable for three caret blinks (3 s).
struct FormattedTextField: UIViewRepresentable {
    @Environment(\.onepayTheme) private var t

    let placeholder: String
    @Binding var text: String
    @Binding var isFocused: Bool
    var format: (String) -> String = { $0 }
    var keyboardType: UIKeyboardType = .default
    var contentType: UITextContentType?
    var isSecure = false
    var capitalization: UITextAutocapitalizationType = .none
    var returnKey: UIReturnKeyType = .default
    /// Letter spacing as a fraction of the font size.
    var tracking: CGFloat = 0
    var accessibilityLabel: String?
    var isEnabled = true
    var onReturn: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = FlutterLineTextField()
        field.delegate = context.coordinator
        field.font = OnepayFont.uiFont(17, weight: 400)
        field.adjustsFontForContentSizeCategory = false
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.smartInsertDeleteType = .no
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Only as tall as a line of text, like SwiftUI's TextField.
        field.setContentHuggingPriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        field.addTarget(context.coordinator, action: #selector(Coordinator.editingChanged(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        let font = OnepayFont.uiFont(17, weight: 400)
        // `.tracking` keeps the font's kerning, like Flutter's letterSpacing; `.kern`
        // would turn it off.
        let spacing = font.pointSize * tracking
        field.defaultTextAttributes = [.font: font, .foregroundColor: UIColor(t.ink), .tracking: spacing]
        field.attributedPlaceholder = NSAttributedString(
            string: placeholder, attributes: [.foregroundColor: UIColor(t.ink3), .font: font, .tracking: spacing]
        )
        field.tintColor = UIColor(t.leaf)
        field.keyboardType = keyboardType
        field.textContentType = contentType
        field.autocapitalizationType = capitalization
        field.returnKeyType = returnKey
        let shown = context.coordinator.display(text)
        if field.text != shown { field.text = shown }
        field.accessibilityLabel = accessibilityLabel ?? placeholder
        field.accessibilityValue = isSecure ? "\(text.count) characters" : nil
        field.isEnabled = isEnabled
        // Focus changes go through the run loop: they call back into SwiftUI.
        if isFocused, !field.isFirstResponder, isEnabled {
            DispatchQueue.main.async { if field.window != nil { field.becomeFirstResponder() } }
        } else if !isFocused, field.isFirstResponder {
            DispatchQueue.main.async { field.resignFirstResponder() }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: FormattedTextField
        init(_ parent: FormattedTextField) { self.parent = parent }

        /// Index of the character a secure field shows in the clear, and the
        /// timer that hides it again.
        private var revealed: Int?
        private var hideTimer: Timer?
        static let obscuring: Character = "\u{2022}"

        /// What the field shows for `text`.
        func display(_ text: String) -> String {
            guard parent.isSecure else { return text }
            return String(text.enumerated().map { i, ch in i == revealed ? ch : Self.obscuring })
        }

        private func secureChange(_ field: UITextField, range: NSRange, string: String) -> Bool {
            let real = parent.text
            guard let swiftRange = Range(range, in: real) else { return false }
            let updated = parent.format(real.replacingCharacters(in: swiftRange, with: string))
            hideTimer?.invalidate()
            revealed = nil
            if updated.count == real.count + 1 {
                revealed = min(range.location, updated.count - 1)
                hideTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self, weak field] _ in
                    guard let self, let field else { return }
                    self.revealed = nil
                    self.show(field, self.parent.text, cursor: field.selectedTextRange)
                }
            }
            let cursor = min(range.location + string.count, updated.count)
            show(field, updated, cursor: nil, at: cursor)
            parent.text = updated
            field.sendActions(for: .valueChanged)
            return false
        }

        private func show(_ field: UITextField, _ text: String, cursor: UITextRange?, at offset: Int? = nil) {
            field.text = display(text)
            if let cursor {
                field.selectedTextRange = cursor
            } else if let offset, let position = field.position(from: field.beginningOfDocument, offset: offset) {
                field.selectedTextRange = field.textRange(from: position, to: position)
            }
        }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            if parent.isSecure { return secureChange(field, range: range, string: string) }
            let current = field.text ?? ""
            guard var swiftRange = Range(range, in: current) else { return false }
            var raw = current.replacingCharacters(in: swiftRange, with: string)
            var formatted = parent.format(raw)
            if string.isEmpty, formatted == current, swiftRange.lowerBound > current.startIndex {
                // Backspace over a separator the formatter puts back: remove
                // the digit before it instead.
                var start = swiftRange.lowerBound
                while start > current.startIndex {
                    start = current.index(before: start)
                    if !Self.isSeparator(current[start]) { break }
                }
                swiftRange = start..<swiftRange.upperBound
                raw = current.replacingCharacters(in: swiftRange, with: "")
                formatted = parent.format(raw)
            }
            if formatted == raw { return true } // Plain edit: let UIKit keep its own undo and cursor.

            // Keep the cursor after the same number of meaningful characters.
            let cursorInRaw = raw.distance(from: raw.startIndex, to: swiftRange.lowerBound) + string.count
            let kept = raw.prefix(cursorInRaw).filter { !Self.isSeparator($0) }.count
            var offset = 0
            var seen = 0
            for ch in formatted {
                if seen == kept { break }
                offset += 1
                if !Self.isSeparator(ch) { seen += 1 }
            }
            field.text = formatted
            if let position = field.position(from: field.beginningOfDocument, offset: min(offset, formatted.count)) {
                field.selectedTextRange = field.textRange(from: position, to: position)
            }
            parent.text = formatted
            field.sendActions(for: .valueChanged)
            return false
        }

        static func isSeparator(_ ch: Character) -> Bool { ch.isWhitespace || ch == "/" }

        @objc func editingChanged(_ field: UITextField) {
            if parent.isSecure { return } // The delegate keeps the real text.
            let value = field.text ?? ""
            if parent.text != value { parent.text = value }
        }

        func textFieldDidBeginEditing(_ field: UITextField) {
            if !parent.isFocused { parent.isFocused = true }
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            if revealed != nil {
                hideTimer?.invalidate()
                revealed = nil
                field.text = display(parent.text)
            }
            if parent.isFocused { parent.isFocused = false }
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.onReturn?()
            return false
        }
    }
}

/// Puts the line where Flutter's `TextField` does. Flutter adds a strut built
/// from the input style (17 pt, height 1.5, proportional leading) to the
/// line, so the baseline sits 0.0264 x size below where UIKit centres it.
private final class FlutterLineTextField: UITextField {
    private var nudge: CGFloat { (font?.pointSize ?? 17) * 0.0264 }

    override func textRect(forBounds bounds: CGRect) -> CGRect {
        super.textRect(forBounds: bounds).offsetBy(dx: 0, dy: nudge)
    }

    override func editingRect(forBounds bounds: CGRect) -> CGRect {
        super.editingRect(forBounds: bounds).offsetBy(dx: 0, dy: nudge)
    }

    override func placeholderRect(forBounds bounds: CGRect) -> CGRect {
        super.placeholderRect(forBounds: bounds).offsetBy(dx: 0, dy: nudge)
    }
}
