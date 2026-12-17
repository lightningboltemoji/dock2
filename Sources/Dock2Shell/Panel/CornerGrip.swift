import AppKit

/// A corner of the grown panel, dragged to resize a screen that can be (`Screen.minimumSize`). The pointer over it takes
/// the resize cursor, as over a window's corner.
@MainActor
final class CornerGrip: NSView, Hoverable {
    let top: Bool
    let right: Bool
    /// How far the pointer has moved since the press, in points, up and right positive; `done` as it is let go.
    var onDrag: ((_ move: CGSize, _ done: Bool) -> Void)?
    private var pressed: CGPoint?

    init(top: Bool, right: Bool) {
        self.top = top
        self.right = right
        super.init(frame: .zero)
        wantsLayer = true
        // The window server passes a click through a pixel with no alpha, and a corner is past the glass's curve:
        // the least an 8-bit backing keeps, which no one sees.
        layer!.backgroundColor = CGColor(gray: 0, alpha: 1.5 / 255)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The panel's foot stays on the field, so a bottom corner only widens it.
    private var cursor: NSCursor {
        switch (top, right) {
        case (true, false): .frameResize(position: .topLeft, directions: .all)
        case (true, true): .frameResize(position: .topRight, directions: .all)
        case (false, false): .frameResize(position: .left, directions: .all)
        case (false, true): .frameResize(position: .right, directions: .all)
        }
    }

    var isHovered = false {
        didSet {
            guard isHovered != oldValue, pressed == nil else { return }
            (isHovered ? cursor : .arrow).set()
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: cursor)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressed = NSEvent.mouseLocation
        cursor.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return }
        let at = NSEvent.mouseLocation
        onDrag?(CGSize(width: at.x - pressed.x, height: at.y - pressed.y), false)
        cursor.set()
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed else { return }
        let at = NSEvent.mouseLocation
        self.pressed = nil
        onDrag?(CGSize(width: at.x - pressed.x, height: at.y - pressed.y), true)
        if !isHovered { NSCursor.arrow.set() }
    }
}
