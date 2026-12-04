import AppKit
import PerlustraCore

/// Plain-text input for both single-line cells and cells that contain line breaks.
final class CellEditor: NSView, NSTextViewDelegate {
    private let scroll = NSScrollView()
    let input = NSTextView()
    private let look: CellLook
    private let verticalInset: CGFloat
    private let original: String
    private var finished = false
    var hasChanges: Bool { input.string != original }
    var onChange: (() -> Void)?
    var onFinish: ((_ text: String?, _ move: GridPoint?) -> Void)?

    init(text: String, original: String, look: CellLook, zoom: CGFloat) {
        self.original = original
        self.look = look
        verticalInset = 2 * zoom
        super.init(frame: .zero)

        wantsLayer = true
        layer?.borderWidth = 1
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = input
        addSubview(scroll)
        input.textContainerInset = NSSize(width: SheetMetrics.padX * zoom, height: 0)
        input.textContainer?.lineFragmentPadding = 0
        input.textContainer?.widthTracksTextView = true
        input.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        input.isHorizontallyResizable = false
        input.isVerticallyResizable = true
        input.autoresizingMask = [.width]
        input.allowsUndo = true
        input.isRichText = false
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.isAutomaticTextReplacementEnabled = false
        input.isAutomaticSpellingCorrectionEnabled = false
        input.string = text
        input.font = look.font
        input.alignment = look.align
        input.delegate = self
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        resizeInput()
    }

    private func resizeInput() {
        guard bounds.width > 0, bounds.height > 0, let container = input.textContainer, let layout = input.layoutManager else { return }
        // Establish the wrapping width before using the text height to align inside the cell.
        input.setFrameSize(NSSize(width: bounds.width, height: max(bounds.height, input.frame.height)))
        layout.ensureLayout(for: container)
        let textHeight = max(look.lineHeight, layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
        let free = max(0, bounds.height - textHeight)
        let top: CGFloat
        switch look.vAlign {
        case .top: top = min(verticalInset, free)
        case .center: top = free / 2
        case .bottom: top = max(0, free - verticalInset)
        }
        scroll.frame = NSRect(x: 0, y: top, width: bounds.width, height: bounds.height - top)
        input.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        input.setFrameSize(NSSize(width: scroll.contentSize.width, height: max(textHeight, scroll.contentSize.height)))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let fill = look.fill ?? Theme.sheet
        let text = look.attrs[.foregroundColor] as? NSColor ?? Theme.ink
        layer?.backgroundColor = resolved(fill)
        input.backgroundColor = fill
        input.textColor = text
        input.insertionPointColor = text
        layer?.borderColor = resolved(Theme.emberNS)
    }

    func begin() {
        guard window?.makeFirstResponder(input) == true else { return }
        let end = NSRange(location: input.string.utf16.count, length: 0)
        input.setSelectedRange(end)
        input.scrollRangeToVisible(end)
    }

    func finish(commit: Bool, move: GridPoint? = nil) {
        guard !finished else { return }
        finished = true
        onFinish?(commit ? input.string : nil, move)
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            return false
        case #selector(NSResponder.insertNewline(_:)):
            let modifiers = NSApp.currentEvent?.modifierFlags ?? []
            if modifiers.contains(.option) {
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            finish(commit: true, move: GridPoint(row: modifiers.contains(.shift) ? -1 : 1, col: 0))
        case #selector(NSResponder.insertTab(_:)):
            finish(commit: true, move: GridPoint(row: 0, col: 1))
        case #selector(NSResponder.insertBacktab(_:)):
            finish(commit: true, move: GridPoint(row: 0, col: -1))
        case #selector(NSResponder.cancelOperation(_:)):
            finish(commit: false, move: GridPoint(row: 0, col: 0))
        default:
            return false
        }
        return true
    }

    func textDidChange(_ notification: Notification) {
        resizeInput()
        onChange?()
    }

    func textDidEndEditing(_ notification: Notification) {
        finish(commit: true)
    }
}
