import AppKit
import SwiftUI

struct PasteAwareTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var fontSize: CGFloat = 21
    let onSubmit: () -> Void
    let onPaste: () -> Void
    let onTab: () -> Void

    func makeNSView(context: Context) -> PastingTextField {
        let textField = PastingTextField()
        textField.delegate = context.coordinator
        textField.focusRingType = .none
        textField.isBordered = false
        textField.isBezeled = false
        textField.drawsBackground = false
        textField.isEditable = true
        textField.isSelectable = true
        textField.font = .systemFont(ofSize: fontSize, weight: .regular)
        textField.textColor = .labelColor
        textField.placeholderFontSize = fontSize
        textField.setAdaptivePlaceholder(placeholder)
        textField.lineBreakMode = .byTruncatingMiddle
        textField.usesSingleLineMode = true
        textField.onPaste = onPaste

        DispatchQueue.main.async {
            textField.window?.makeFirstResponder(textField)
        }

        return textField
    }

    func updateNSView(_ nsView: PastingTextField, context: Context) {
        if nsView.stringValue != text {
            nsView.stringValue = text
        }

        nsView.onPaste = onPaste
        if nsView.placeholderFontSize != fontSize {
            nsView.placeholderFontSize = fontSize
            nsView.font = .systemFont(ofSize: fontSize, weight: .regular)
        }
        nsView.setAdaptivePlaceholder(placeholder)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onSubmit: onSubmit, onTab: onTab)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        @Binding private var text: String
        private let onSubmit: () -> Void
        private let onTab: () -> Void

        init(text: Binding<String>, onSubmit: @escaping () -> Void, onTab: @escaping () -> Void) {
            _text = text
            self.onSubmit = onSubmit
            self.onTab = onTab
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let textField = obj.object as? NSTextField else { return }
            text = textField.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                onSubmit()
                return true
            }

            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                onTab()
                return true
            }

            return false
        }
    }
}

final class PastingTextField: NSTextField {
    var onPaste: (() -> Void)?
    private var adaptivePlaceholder = ""

    override var acceptsFirstResponder: Bool {
        true
    }

    override var allowsVibrancy: Bool {
        true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .iBeam)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeKey()
            window.makeFirstResponder(self)
        }
    }

    var placeholderFontSize: CGFloat = 21

    private static let truncatingTail: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    func setAdaptivePlaceholder(_ value: String) {
        adaptivePlaceholder = value
        // Resolve the colour against this field's own appearance, which can differ from the app's (island chrome is dark).
        var color = NSColor.labelColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            color = NSColor(cgColor: NSColor.labelColor.withAlphaComponent(0.62).cgColor) ?? .labelColor
        }
        placeholderAttributedString = NSAttributedString(
            string: value,
            attributes: [
                .foregroundColor: color,
                .font: NSFont.systemFont(ofSize: placeholderFontSize, weight: .regular),
                // A narrow field (beside the island) ends the hint with an ellipsis instead of cutting it.
                .paragraphStyle: Self.truncatingTail
            ]
        )
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()

        if !adaptivePlaceholder.isEmpty {
            setAdaptivePlaceholder(adaptivePlaceholder)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let vKeyCode: UInt16 = 9
        let isPasteShortcut = event.modifierFlags.contains(.command)
            && event.keyCode == vKeyCode

        guard isPasteShortcut else {
            return super.performKeyEquivalent(with: event)
        }

        if let editor = currentEditor() {
            editor.paste(self)
        } else if let pastedText = NSPasteboard.general.string(forType: .string) {
            stringValue = pastedText
            delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: self))
        }

        DispatchQueue.main.async { [weak self] in
            self?.onPaste?()
        }

        return true
    }
}
