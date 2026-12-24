import AppKit
import SwiftUI

/// A request to select a range of the intake text, in UTF-16 units, and
/// scroll it into view. A new `id` repeats the reveal even for the same range.
struct IntakeTextReveal: Equatable {
    let id: Int
    let range: NSRange
}

/// The plain-text intake editor. An `NSTextView` because the OCR review list
/// must select a line and scroll the editor to it, which SwiftUI's
/// `TextEditor` does not do on request.
struct IntakeTextView: NSViewRepresentable {
    @Binding var text: String
    let reveal: IntakeTextReveal?
    let font: NSFont
    /// On for corrected text only, whose lines are all `headword<TAB>meanings`.
    let alignsColumns: Bool
    let accessibilityLabel: String

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.delegate = context.coordinator
        textView.string = text
        textView.font = font
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        // Intake text is data: substitutions would rewrite `-` separators,
        // quotes and headwords behind the reviewer's back.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.setAccessibilityLabel(accessibilityLabel)
        return scrollView
    }

    /// Lines up the meanings of `headword<TAB>meanings` lines. The half
    /// character keeps a gap after a headword that ends at a column.
    private func setColumnStyle(of textView: NSTextView) {
        let style = NSMutableParagraphStyle()
        if alignsColumns {
            style.tabStops = []
            style.defaultTabInterval = font.maximumAdvancement.width * 16.5
        }
        textView.defaultParagraphStyle = style
        textView.typingAttributes[.paragraphStyle] = style
        guard let storage = textView.textStorage else { return }
        storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: storage.length))
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.text = $text
        if textView.string != text {
            context.coordinator.replaceText(of: textView, with: text)
        }
        if context.coordinator.hasAlignedColumns != alignsColumns {
            context.coordinator.hasAlignedColumns = alignsColumns
            setColumnStyle(of: textView)
        }
        guard let reveal, reveal.id != context.coordinator.revealedID else { return }
        context.coordinator.revealedID = reveal.id
        guard NSMaxRange(reveal.range) <= (textView.string as NSString).length else { return }
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(reveal.range)
        textView.scrollRangeToVisible(reveal.range)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var revealedID: Int?
        var hasAlignedColumns = false
        private var isReplacingText = false

        init(text: Binding<String>) {
            self.text = text
        }

        /// Writes outside text (an applied fix, a new OCR result) as one
        /// undoable edit: assigning `string` would leave typed undo actions
        /// pointing at ranges of the old text.
        func replaceText(of textView: NSTextView, with newText: String) {
            let fullRange = NSRange(location: 0, length: (textView.string as NSString).length)
            guard textView.shouldChangeText(in: fullRange, replacementString: newText) else { return }
            isReplacingText = true
            textView.replaceCharacters(in: fullRange, with: newText)
            textView.didChangeText()
            isReplacingText = false
        }

        func textDidChange(_ notification: Notification) {
            // The binding already holds an outside write; echoing it back
            // would modify state during a view update.
            guard !isReplacingText, let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}
