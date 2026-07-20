import AppKit
import SwiftUI

struct FocusedTextEditor: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let backgroundColor: NSColor

    func makeNSView(context: Context) -> PlaceholderTextView {
        let scrollView = PlaceholderTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder

        let textView = scrollView.textView
        textView.delegate = context.coordinator
        textView.string = text
        textView.placeholder = placeholder
        textView.font = .systemFont(ofSize: 20)
        textView.textColor = .white
        textView.insertionPointColor = .white
        textView.backgroundColor = backgroundColor
        textView.drawsBackground = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.textContainerInset = NSSize(width: 14, height: 12)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false

        return scrollView
    }

    func updateNSView(_ nsView: PlaceholderTextView, context: Context) {
        let textView = nsView.textView
        if textView.string != text {
            textView.string = text
        }
        textView.placeholder = placeholder
        textView.backgroundColor = backgroundColor
        textView.needsDisplay = true
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding private var text: String

        init(text: Binding<String>) {
            _text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text = textView.string
        }
    }
}

final class PlaceholderTextView: NSScrollView {
    let textView = PlaceholderNSTextView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        documentView = textView
    }

    required init?(coder: NSCoder) {
        nil
    }
}

final class PlaceholderNSTextView: NSTextView {
    var placeholder = ""

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        guard string.isEmpty, !placeholder.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? .systemFont(ofSize: 20),
            .foregroundColor: NSColor.white.withAlphaComponent(0.55)
        ]
        let origin = CGPoint(x: textContainerInset.width, y: textContainerInset.height)
        placeholder.draw(at: origin, withAttributes: attributes)
    }
}
