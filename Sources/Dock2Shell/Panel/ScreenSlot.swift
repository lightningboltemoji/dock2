import AppKit
import Dock2Core

@MainActor
final class ScreenSlot: NSView {
    private(set) weak var held: NSView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer!.cornerRadius = PanelMetrics.paneRadius
        layer!.cornerCurve = .continuous
        layer!.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        held?.frame = bounds
    }

    func hold(_ view: NSView) {
        if held !== view { held?.removeFromSuperview() }
        held = view
        view.frame = bounds
        view.wantsLayer = true
        addSubview(view)
    }

    func release() {
        held?.removeFromSuperview()
        held = nil
    }
}
