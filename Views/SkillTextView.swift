import AppKit
import SwiftUI

/// A request to show a range of the text: the editor's outline and checks
/// list send one, and the text view selects and scrolls to it.
struct SkillTextJump: Equatable {
    let range: NSRange
    /// Distinguishes two jumps to the same place.
    let token = UUID()
}

/// The skill editor's text (SPEC D90): an AppKit text view, so a 100 KB
/// SKILL.md types smoothly, colored by `SkillHighlighter`. A reference
/// mention is a link that opens (or creates) that file. Smart quotes and
/// dashes are off: they would change what an assistant reads.
///
/// The view reads its own text after each edit and reports the analysis
/// (`onAnalysis`), so the outline and checks beside it never read the text
/// a second time.
struct SkillTextView: NSViewRepresentable {
    @Binding var text: String
    var mode: SkillHighlighter.Mode = .markdown
    var context: SkillHighlighter.Context
    var isEditable = true
    @Binding var jump: SkillTextJump?
    var onAnalysis: (SkillHighlighter.Analysis) -> Void = { _ in }
    var onOpenReference: (String) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = NSTextView(usingTextLayoutManager: false)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: Space.s4, height: Space.s3)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.layoutManager?.allowsNonContiguousLayout = true
        // Links keep the highlighter's colors; they only change the cursor.
        textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        textView.setAccessibilityLabel(mode == .header ? "Skill header" : "Skill text")

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.documentView = textView

        context.coordinator.textView = textView
        textView.string = text
        textView.isEditable = isEditable
        context.coordinator.highlight()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        let previous = coordinator.parent
        coordinator.parent = self
        guard let textView = coordinator.textView else { return }
        textView.isEditable = isEditable
        if textView.string != text {
            let selection = textView.selectedRange()
            // Undo steps recorded against the old text would land in the new one.
            coordinator.undoManager.removeAllActions()
            textView.string = text
            let length = (text as NSString).length
            textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
            coordinator.highlight()
        } else if previous.context != self.context || previous.mode != mode {
            coordinator.highlight()
        }
        if let jump, coordinator.lastJump != jump {
            coordinator.lastJump = jump
            let length = (textView.string as NSString).length
            let range = NSRange(location: min(jump.range.location, length), length: 0)
            textView.window?.makeFirstResponder(textView)
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(NSRange(location: range.location, length: min(jump.range.length, length - range.location)))
            textView.showFindIndicator(for: NSRange(location: range.location, length: min(jump.range.length, length - range.location)))
            DispatchQueue.main.async { self.jump = nil }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SkillTextView
        weak var textView: NSTextView?
        var lastJump: SkillTextJump?
        /// This text's own undo steps, cleared when the text is replaced
        /// from outside (Revert, a change on disk).
        let undoManager = UndoManager()
        private var highlightPending = false

        init(_ parent: SkillTextView) {
            self.parent = parent
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            parent.text = textView.string
            // One analysis per turn of the run loop, however fast the typing.
            guard !highlightPending else { return }
            highlightPending = true
            DispatchQueue.main.async { [weak self] in
                self?.highlightPending = false
                self?.highlight()
            }
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let reference = link as? String else { return false }
            parent.onOpenReference(reference)
            return true
        }

        /// Colors the whole text from a fresh analysis and reports it.
        func highlight() {
            guard let textView, let storage = textView.textStorage else { return }
            let analysis = SkillHighlighter.analyze(textView.string, mode: parent.mode, context: parent.context)
            let fonts = Fonts(mode: parent.mode)
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.setAttributes(fonts.base, range: full)
            for span in analysis.spans where NSMaxRange(span.range) <= storage.length {
                storage.addAttributes(fonts.attributes(for: span), range: span.range)
            }
            storage.endEditing()
            textView.typingAttributes = fonts.base
            let report = parent.onAnalysis
            DispatchQueue.main.async { report(analysis) }
        }
    }

    /// The editor's type, from the system text styles, never fixed sizes.
    private struct Fonts {
        let body: NSFont
        let mono: NSFont
        let base: [NSAttributedString.Key: Any]

        init(mode: SkillHighlighter.Mode) {
            body = NSFont.preferredFont(forTextStyle: .body)
            mono = NSFont.monospacedSystemFont(ofSize: body.pointSize, weight: .regular)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 2
            base = [
                .font: mode == .header ? mono : body,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph
            ]
        }

        func attributes(for span: SkillHighlighter.Span) -> [NSAttributedString.Key: Any] {
            var attributes: [NSAttributedString.Key: Any] = [:]
            switch span.kind {
            case .headingMarker:
                attributes[.foregroundColor] = NSColor.tertiaryLabelColor
            case .heading(let level):
                let style: NSFont.TextStyle = level == 1 ? .title2 : level == 2 ? .title3 : .headline
                let size = NSFont.preferredFont(forTextStyle: style).pointSize
                attributes[.font] = NSFont.systemFont(ofSize: size, weight: .semibold)
            case .listMarker:
                attributes[.foregroundColor] = NSColor.secondaryLabelColor
            case .inlineCode:
                attributes[.font] = mono
                attributes[.backgroundColor] = NSColor.quaternaryLabelColor.withAlphaComponent(0.25)
            case .codeFence:
                attributes[.font] = mono
                attributes[.foregroundColor] = NSColor.tertiaryLabelColor
            case .codeBlock:
                attributes[.font] = mono
                attributes[.foregroundColor] = NSColor.secondaryLabelColor
            case .tool(let state):
                switch state {
                case .shared:
                    attributes[.foregroundColor] = NSColor.systemGreen
                case .notShared:
                    attributes[.foregroundColor] = NSColor.systemOrange
                case .unknown:
                    // Quiet but visible: the text keeps its color, a dotted
                    // underline marks it, and Checks names the closest id.
                    attributes[.underlineStyle] = NSUnderlineStyle.single.union(.patternDot).rawValue
                    attributes[.underlineColor] = NSColor.systemOrange
                }
            case .reference(let exists):
                attributes[.foregroundColor] = exists ? NSColor.systemTeal : NSColor.systemRed
                attributes[.underlineStyle] = exists
                    ? NSUnderlineStyle.single.rawValue
                    : NSUnderlineStyle.single.union(.patternDot).rawValue
                if let reference = span.reference {
                    attributes[.link] = reference
                }
            case .skillAddress(let served):
                attributes[.foregroundColor] = served ? NSColor.systemIndigo : NSColor.secondaryLabelColor
                if !served {
                    attributes[.underlineStyle] = NSUnderlineStyle.single.union(.patternDot).rawValue
                }
            case .headerDelimiter:
                attributes[.foregroundColor] = NSColor.tertiaryLabelColor
            case .headerKey:
                attributes[.foregroundColor] = NSColor.systemIndigo
            case .headerComment:
                attributes[.foregroundColor] = NSColor.secondaryLabelColor
            }
            if let note = span.note {
                attributes[.toolTip] = note
            }
            return attributes
        }
    }
}
