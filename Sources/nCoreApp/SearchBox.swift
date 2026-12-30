import AppKit
import NCoreKit
import SwiftUI

/// Keresőmező az eszköztárban, az elején a keresés helyének választójával.
/// A rendszer `.searchable` mezőjébe nem kerülhet választó, ezért saját.
struct SearchBox: View {
    @Binding var text: String
    /// nil, ha itt nem választható a keresés helye.
    var field: Binding<SearchField>?
    let prompt: String
    let width: CGFloat
    /// Ha változik, a mező megkapja a fókuszt.
    let focus: Int
    let submit: () -> Void
    let clear: () -> Void
    @State private var focused = false

    var body: some View {
        HStack(spacing: 6) {
            if let field {
                Menu {
                    Picker("Keresés helye", selection: field) {
                        ForEach(SearchField.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: { Text(field.wrappedValue.label) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help("Miben keressen. A következő keresésre érvényes.")
                    .accessibilityLabel("Keresés helye").accessibilityValue(field.wrappedValue.label)
                Divider().frame(height: 14)
            } else {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            }
            SearchTextField(text: $text, prompt: prompt, focus: focus, focused: $focused, submit: submit, clear: clear)
            if !text.isEmpty {
                Button(action: clear) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help("Törlés").accessibilityLabel("Keresés törlése")
            }
        }
        .padding(.horizontal, 8).frame(height: 28)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(focused ? AnyShapeStyle(Color.accentColor.opacity(0.7)) : AnyShapeStyle(.separator), lineWidth: focused ? 2 : 1)
        }
        .frame(width: width)
        .help(prompt)
    }
}

/// AppKit-mező, mert az eszköztárban a SwiftUI fókuszkezelése nem megbízható.
private struct SearchTextField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let focus: Int
    @Binding var focused: Bool
    let submit: () -> Void
    let clear: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.cell?.isScrollable = true
        field.cell?.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        // Írás közben ne nyúljon hozzá, hogy az ékezetek összetétele ne szakadjon meg.
        if field.stringValue != text { field.stringValue = text }
        if field.placeholderAttributedString?.string != prompt {
            // Az alapszín sötét módban alig látszana.
            field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [
                .foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            ])
            field.setAccessibilityLabel(prompt)
        }
        if context.coordinator.focus != focus {
            context.coordinator.focus = focus
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchTextField
        var focus: Int
        init(_ parent: SearchTextField) {
            self.parent = parent
            focus = parent.focus
        }

        func controlTextDidChange(_ n: Notification) {
            if let field = n.object as? NSTextField { parent.text = field.stringValue }
        }
        func controlTextDidBeginEditing(_ n: Notification) { parent.focused = true }
        func controlTextDidEndEditing(_ n: Notification) { parent.focused = false }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                parent.submit()
            case #selector(NSResponder.cancelOperation(_:)):
                if parent.text.isEmpty { control.window?.makeFirstResponder(nil) } else { parent.clear() }
            default: return false
            }
            return true
        }
    }
}
