import AppKit

@MainActor
final class Stage {
    /// The shapes of the shared glass, in the order they are drawn: the platter, the sideline's puck beside it.
    enum Shape: Int, CaseIterable { case platter, puck, panel }

    let window = StageWindow()
    /// The root view, in the stage's coordinates: the screen's, less its origin.
    let view = StageView()
    let glass = GlassView(recipe: .platter(dark: false))
    private(set) var screen: NSScreen
    private var shapes: [Shape: GlassLayer.Shape] = [:]

    init(screen: NSScreen) {
        self.screen = screen
        window.contentView = view
        view.addSubview(glass)
        view.onAppearanceChange = { [weak self] dark in self?.glass.recipe = .platter(dark: dark) }
        glass.recipe = .platter(dark: view.isDark)
    }

    var scale: CGFloat { screen.backingScaleFactor }

    /// The stage's bounds: what a layout is computed in.
    var bounds: CGRect { CGRect(origin: .zero, size: screen.frame.size) }

    /// A point in screen coordinates, in the stage's.
    func local(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - screen.frame.minX, y: point.y - screen.frame.minY)
    }

    func move(to screen: NSScreen) {
        self.screen = screen
        place()
    }

    func setGlass(_ shape: Shape, _ value: GlassLayer.Shape?, motion: Motion? = nil) {
        setGlass([shape: value], motion: motion)
    }

    /// Sets shapes of the shared glass together, over `motion` if given: one change of shape, not several.
    func setGlass(_ values: [Shape: GlassLayer.Shape?], motion: Motion? = nil) {
        for (shape, value) in values { shapes[shape] = value }
        glass.setShapes(Shape.allCases.compactMap { shapes[$0] }, motion: motion)
    }

    /// The glass and all it holds faded in or out — over `motion`, or at once: a hidden dock under Reduce
    /// Motion.
    func fadeGlass(visible: Bool, over motion: Motion?) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = motion?.duration ?? 0
            context.timingFunction = motion?.timing
            glass.animator().alphaValue = visible ? 1 : 0
        }
    }

    func show() {
        place()
        window.orderFrontRegardless()
    }

    private func place() {
        window.place(on: screen)
        glass.frame = view.bounds
    }
}

@MainActor
final class StageView: NSView {
    var onAppearanceChange: ((Bool) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var isDark: Bool {
        effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?(isDark)
    }
}
