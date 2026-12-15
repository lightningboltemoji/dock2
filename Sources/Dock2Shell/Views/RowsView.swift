import AppKit
import Dock2Core

/// `more` is a section's title that opens the rest of its section; `message` stands where there is nothing to show.
struct RowModel {
    enum Kind { case item, title, more, message }
    var id: String
    var kind: Kind
    /// Asked for only while the row is on screen: a list can hold thousands of files.
    var icon: (@MainActor () -> NSImage?)?
    var title: String
    var subtitle: String?
    /// A state shown on the right when the row is not selected: "Running".
    var accessory: String?
    /// Drawn in whatever room the row leaves them.
    var marks: [ListNode.Accessory] = []
    /// What ↩ does, said on the selected row.
    var primary: String?
    /// What its × does, shown under the pointer: the item's ⌘⌫ action.
    var removal: String?
    var dimmed = false
    /// In a tree, how deep it stands; nil in a flat list, which keeps no column for a chevron.
    var depth: Int?
    /// In a tree, whether what is under it shows; nil for an item with nothing under it.
    var open: Bool?

    var isSelectable: Bool { kind == .item || kind == .more }
    var spoken: String { [title, subtitle, accessory].compactMap { $0 }.joined(separator: ", ") }
}

/// Search's results read up from the field, and a view's list down from the top (`fromTop`); the far end scrolls.
@MainActor
final class RowsView: NSView {
    typealias Metrics = PanelMetrics.Row

    static let rowHeight = Metrics.regular.height
    static let titleHeight = 8 * PanelMetrics.unit
    /// What a title stands in: its row, less the gap that keeps it with the rows it heads.
    static let titleLine = 6 * PanelMetrics.unit
    /// Between the field and the first row, and above the last: as far as a band is from the pane's side.
    static let padding = PanelMetrics.padding
    static let maximumHeight: CGFloat = 8 * rowHeight
    /// Taller than the rows ever are: a mask this high clips nothing above them.
    static let unbounded: CGFloat = 4000

    /// How far up the rows reach, padding included: the pointer is theirs only within it. Nil for the whole view.
    var reach: CGFloat?
    var onClick: ((String) -> Void)?
    var onDoubleClick: ((String) -> Void)?
    var onRemove: ((String) -> Void)?
    var onDisclose: ((String) -> Void)?
    var metrics = Metrics.regular
    /// The first row at the top rather than by the field: set before the first rows are shown.
    var fromTop = false {
        didSet {
            document.fromTop = fromTop
            // The clip view takes its document's flippedness as the document is given to it.
            scroll.documentView = document
        }
    }

    private let scroll = OverlayScrollView()
    private let document = RowsDocument()
    private(set) var rows: [RowModel] = []
    /// Each row's id, made unique where a list repeats one: what keeps a row's view.
    private var keys: [String] = []
    private var offsets: [CGFloat] = []
    private var visible: [String: RowView] = [:]
    private var spare: [RowView] = []
    private(set) var selection: String?
    /// A selection the owner chose, to bring to the middle once the rows have a height.
    private var centring: String?
    /// How solid the ground beneath is over time, as the panel plays it; nil, solid throughout.
    private var ground: Keyframes<Double>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.documentView = document
        scroll.contentView.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        addSubview(scroll)
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tile(refresh: false) }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    static func height(of row: RowModel, metrics: Metrics = .regular) -> CGFloat {
        switch row.kind {
        case .item, .message: metrics.height
        case .title, .more: titleHeight
        }
    }

    static func height(of rows: [RowModel]) -> CGFloat {
        guard !rows.isEmpty else { return 0 }
        var total: CGFloat = 0
        for row in rows {
            total += height(of: row)
            if total >= maximumHeight { break }
        }
        return min(total, maximumHeight) + 2 * padding
    }

    /// A row still in the list slides to its new place, unless its way would pass over another's: rows are text on
    /// clear glass, so it fades in there instead, as a new row does.
    func show(_ rows: [RowModel], selection: String?, centred: Bool = false) {
        let changes = !self.rows.isEmpty && !isHiddenOrHasHiddenAncestor
        let was = changes ? visible.mapValues { convert($0.frame, from: document).minY } : [:]
        self.rows = rows
        self.selection = selection
        centring = centred ? selection : nil
        keys = Self.keys(of: rows)
        if changes {
            let kept = Set(keys)
            for (key, view) in visible where !kept.contains(key) {
                visible[key] = nil
                leave(view)
            }
        }
        offsets = []
        offsets.reserveCapacity(rows.count)
        var y: CGFloat = 0
        for row in rows {
            offsets.append(y)
            y += Self.height(of: row, metrics: metrics)
        }
        scroll.frame = CGRect(x: 0, y: Self.padding, width: bounds.width, height: max(0, bounds.height - 2 * Self.padding))
        document.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(y, scroll.frame.height))
        revealSelection()
        tile(refresh: true)
        if changes {
            let moves = !DisplayOptions.reduceMotion
            let rise = moves ? GrowthMotion.rowRise : 0
            let now = visible.mapValues { convert($0.frame, from: document).minY }
            // Every row's way, by key: one leaving stays where it was, one arriving is where it lands.
            var paths = was.filter { now[$0.key] == nil }.mapValues { (from: $0, to: $0) }
            for (key, to) in now { paths[key] = (from: was[key] ?? to, to: to) }
            for (key, view) in visible {
                guard let from = was[key], let to = now[key] else {
                    view.arrive(rising: rise)
                    continue
                }
                guard abs(from - to) > 0.5 else { continue }
                let others = paths.filter { $0.key != key }.map(\.value)
                // A row's layer moves in the document's coordinates, whose y runs down when it reads from the top.
                if moves, !Self.crosses((from, to), others) { view.slide(from: fromTop ? to - from : from - to) } else { view.arrive(rising: rise) }
            }
        }
        announceSelection()
    }

    /// Whether a row moving along `path` would meet one of `others` on its way — a row standing still has its
    /// from and to the same — rather than at either end.
    private static func crosses(_ path: (from: CGFloat, to: CGFloat), _ others: [(from: CGFloat, to: CGFloat)]) -> Bool {
        others.contains { other in
            let closing = (path.from - path.to) - (other.from - other.to)
            guard abs(closing) > 0.5 else { return false }
            let meets = (other.to - path.to) / closing
            return meets > 0.02 && meets < 0.98
        }
    }

    private static func keys(of rows: [RowModel]) -> [String] {
        var seen: [String: Int] = [:]
        return rows.map { row in
            let count = seen[row.id, default: 0]
            seen[row.id] = count + 1
            return count == 0 ? row.id : "\(row.id)\u{0}\(count)"
        }
    }

    /// The ground's solidity over time, which the selection, let down to it, matches whichever row has it and whenever.
    func playGround(_ keyframes: Keyframes<Double>) {
        ground = keyframes
        for view in Array(visible.values) + spare { view.playGround(keyframes) }
    }

    func select(_ id: String?) {
        let changed = id != selection
        selection = id
        centring = nil
        for view in visible.values { view.setSelected(view.id == id) }
        revealSelection()
        if changed { announceSelection() }
    }

    // MARK: - Accessibility

    /// VoiceOver stays in the field while the arrows move the selection: the selected row is said aloud.
    private var announced: String?

    private func announceSelection() {
        guard let selection, selection != announced, let row = rows.first(where: { $0.id == selection }) else { return }
        announced = selection
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: row.spoken, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    override func isAccessibilityElement() -> Bool { !rows.isEmpty }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { "Results" }
    override func accessibilityChildren() -> [Any]? {
        visible.values.sorted { $0.frame.minY < $1.frame.minY }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let reach, convert(point, from: superview).y > reach { return nil }
        return super.hitTest(point)
    }

    private func rowFrame(_ index: Int) -> CGRect {
        CGRect(x: 0, y: offsets[index], width: bounds.width, height: Self.height(of: rows[index], metrics: metrics))
    }

    /// `refresh` redraws the views kept, for rows that changed.
    private func tile(refresh: Bool) {
        let sight = scroll.contentView.bounds.insetBy(dx: 0, dy: -metrics.height)
        var wanted: [String: Int] = [:]
        if let first = offsets.lastIndex(where: { $0 <= max(sight.minY, 0) }) ?? (offsets.isEmpty ? nil : 0) {
            var index = first
            while index < rows.count, offsets[index] < sight.maxY {
                wanted[keys[index]] = index
                index += 1
            }
        }
        for (key, view) in visible where wanted[key] == nil {
            visible[key] = nil
            retire(view)
        }
        for (key, index) in wanted {
            if let view = visible[key] {
                if refresh {
                    view.frame = rowFrame(index)
                    view.show(rows[index], selected: rows[index].id == selection, metrics: metrics)
                }
                continue
            }
            let view = spare.popLast() ?? makeView()
            view.isHidden = false
            view.frame = rowFrame(index)
            view.show(rows[index], selected: rows[index].id == selection, metrics: metrics)
            visible[key] = view
        }
    }

    private func retire(_ view: RowView) {
        view.stopMotion()
        view.isHidden = true
        spare.append(view)
    }

    private func leave(_ view: RowView) {
        view.leave { [weak self, weak view] in
            guard let self, let view else { return }
            self.retire(view)
        }
    }

    private func makeView() -> RowView {
        let view = RowView()
        view.onClick = { [weak self] id, count in count > 1 ? self?.onDoubleClick?(id) : self?.onClick?(id) }
        view.onRemove = { [weak self] id in self?.onRemove?(id) }
        view.onDisclose = { [weak self] id in self?.onDisclose?(id) }
        if let ground { view.playGround(ground) }
        document.addSubview(view)
        return view
    }

    private func revealSelection() {
        guard let index = rows.firstIndex(where: { $0.id == selection }) else {
            centring = nil
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
            return
        }
        let row = rowFrame(index), sight = scroll.contentView.bounds
        if centring != nil {
            // Not laid out yet: `layout` comes back to it.
            guard sight.height > 0 else { return }
            centring = nil
            guard sight.contains(row) else {
                document.scrollToVisible(row.insetBy(dx: 0, dy: -(sight.height - row.height) / 2))
                return
            }
        }
        // A title reads above its rows: before them in a view, after them in search's, which reads up from the field.
        let above = fromTop ? index - 1 : index + 1
        let isTitle = rows.indices.contains(above) && (rows[above].kind == .title || rows[above].kind == .more)
        document.scrollToVisible(isTitle ? row.union(rowFrame(above)) : row)
    }

    /// In this view's coordinates.
    func frame(of id: String) -> CGRect? {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
        return convert(rowFrame(index), from: document)
    }

    override func layout() {
        super.layout()
        scroll.frame = CGRect(x: 0, y: Self.padding, width: bounds.width, height: max(0, bounds.height - 2 * Self.padding))
        if centring != nil { revealSelection() }
    }
}

private final class RowsDocument: NSView {
    var fromTop = false
    override var isFlipped: Bool { fromTop }
}

@MainActor
private final class RowView: NSView, Hoverable {
    private let highlight = GroundInset()
    /// Everything but the selection, which fades as the row comes and goes while the selection does not.
    private let content = NSView()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let accessory = NSTextField(labelWithString: "")
    private let accessoryIcon = NSImageView()
    /// The ↩ after a title's words, a field of its own so that they keep their place as it comes and goes.
    private let returnMark = NSTextField(labelWithString: "↩")
    private let remove = NSImageView()
    private let chevron = NSImageView()
    private(set) var id = ""
    private var row: RowModel?
    private var isSelected = false
    /// Where the title and subtitle stop, the × aside.
    private var textEnd: CGFloat = 0
    private var marks: NSImage?
    /// The height its band and its trailing end are centred in.
    private var line: CGFloat = 0
    var onClick: ((String, Int) -> Void)?
    var onRemove: ((String) -> Void)?
    var onDisclose: ((String) -> Void)?
    var isHovered = false { didSet { if isHovered != oldValue { layoutTrailing() } } }

    static let roomForHint: CGFloat = 400

    private typealias Metrics = RowsView.Metrics
    private var metrics = Metrics.regular
    /// The ×, and the room around it a click takes.
    private static let removeSize: CGFloat = 16
    private static let removeSlop: CGFloat = 6
    /// What a title's words stop short of the margin by, selected or not: as if ↩ came after them in the same text.
    private static let returnRoom = NSAttributedString(string: " ↩", attributes: [.font: NSFont.systemFont(ofSize: PanelMetrics.headingFont)]).size().width

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        highlight.isHidden = true
        addSubview(highlight)
        content.wantsLayer = true
        addSubview(content)
        icon.imageScaling = .scaleProportionallyUpOrDown
        for field in [title, subtitle, accessory] {
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = 1
            content.addSubview(field)
        }
        content.addSubview(icon)
        content.addSubview(accessoryIcon)
        remove.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: Self.removeSize - 2, weight: .regular))
        remove.contentTintColor = .tertiaryLabelColor
        remove.isHidden = true
        content.addSubview(remove)
        chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        chevron.contentTintColor = .tertiaryLabelColor
        chevron.isHidden = true
        content.addSubview(chevron)
        title.font = .systemFont(ofSize: PanelMetrics.titleFont)
        subtitle.font = .systemFont(ofSize: PanelMetrics.detailFont)
        subtitle.textColor = .secondaryLabelColor
        accessory.font = .systemFont(ofSize: PanelMetrics.detailFont)
        accessory.textColor = .secondaryLabelColor
        accessory.alignment = .right
        returnMark.font = .systemFont(ofSize: PanelMetrics.headingFont)
        returnMark.textColor = .secondaryLabelColor
        returnMark.alignment = .right
        content.addSubview(returnMark)
        // The row speaks for its parts.
        for part in [icon, title, subtitle, accessory, accessoryIcon, returnMark, remove, chevron] as [NSView] { part.setAccessibilityElement(false) }
    }

    override func isAccessibilityElement() -> Bool { true }

    override func accessibilityRole() -> NSAccessibility.Role? {
        row?.kind == .title ? .staticText : .button
    }

    override func accessibilitySubrole() -> NSAccessibility.Subrole? {
        row?.kind == .title ? NSAccessibility.Subrole(rawValue: "AXHeading") : nil
    }

    override func accessibilityLabel() -> String? { row?.spoken }
    override func isAccessibilityExpanded() -> Bool { row?.open == true }
    override func accessibilityDisclosureLevel() -> Int { row?.depth ?? 0 }

    override func accessibilityChildren() -> [Any]? { [] }
    override func accessibilityHelp() -> String? { row?.primary }
    override func isAccessibilitySelected() -> Bool { !highlight.isHidden }

    override func accessibilityPerformPress() -> Bool {
        guard row?.isSelectable == true else { return false }
        onClick?(id, 2)
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let removal = row?.removal else { return nil }
        let id = self.id
        return [NSAccessibilityCustomAction(name: removal) { [weak self] in
            self?.onRemove?(id)
            return true
        }]
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ row: RowModel, selected: Bool, metrics: RowsView.Metrics) {
        let turns = self.row?.id == row.id && self.row?.open != nil && row.open != nil && self.row?.open != row.open
        self.row = row
        self.metrics = metrics
        id = row.id
        let width = bounds.width
        content.frame = bounds
        let isTitle = row.kind == .title || row.kind == .more
        line = isTitle ? RowsView.titleLine : bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlight.frame = CGRect(x: metrics.bandX, y: 0, width: width - 2 * metrics.bandX, height: line)
        highlight.cornerRadius = isTitle ? line / 2 : metrics.bandRadius
        CATransaction.commit()
        accessory.font = .systemFont(ofSize: isTitle ? PanelMetrics.headingFont : PanelMetrics.detailFont)
        showChevron(row, turning: turns)
        switch row.kind {
        case .item, .message:
            icon.isHidden = row.icon == nil
            icon.image = row.icon?()
            // A tree's row stands in by its depth, after its chevron's column.
            let inset = row.depth.map { CGFloat($0 + 1) * metrics.indent } ?? 0
            let box = metrics.iconBox
            icon.frame = CGRect(x: inset + metrics.plateX - (box - metrics.plate) / 2, y: (bounds.height - box) / 2, width: box, height: box)
            // A list without icons starts its text where they would.
            let left = inset + (row.icon == nil ? metrics.plateX : metrics.textX) - NSTextField.textInset
            title.stringValue = row.title
            title.textColor = .labelColor
            title.font = .systemFont(ofSize: metrics.title)
            subtitle.font = .systemFont(ofSize: metrics.subtitle)
            subtitle.stringValue = row.subtitle ?? ""
            subtitle.isHidden = row.subtitle == nil
            // A path's end tells two files apart; anything else reads from its start.
            subtitle.lineBreakMode = row.subtitle?.contains("/") == true ? .byTruncatingMiddle : .byTruncatingTail
            let titleHeight = title.intrinsicContentSize.height, subtitleHeight = subtitle.intrinsicContentSize.height
            let words = max(title.intrinsicContentSize.width, subtitle.isHidden ? 0 : subtitle.intrinsicContentSize.width)
            let trailing = reserveEnd(of: row, left: left, words: words)
            if subtitle.isHidden {
                title.frame = CGRect(x: left, y: (bounds.height - titleHeight) / 2, width: width - left - trailing, height: titleHeight)
            } else {
                let top = (bounds.height + titleHeight + subtitleHeight) / 2
                title.frame = CGRect(x: left, y: top - titleHeight, width: width - left - trailing, height: titleHeight)
                subtitle.frame = CGRect(x: left, y: top - titleHeight - subtitleHeight, width: width - left - trailing, height: subtitleHeight)
            }
        case .title, .more:
            icon.isHidden = true
            subtitle.isHidden = true
            title.stringValue = row.title
            title.font = .systemFont(ofSize: PanelMetrics.headingFont, weight: .semibold)
            title.textColor = .secondaryLabelColor
            let height = title.intrinsicContentSize.height
            let trailing = reserveEnd(of: row, left: metrics.plateX, words: 0)
            let end = row.kind == .more ? trailing : metrics.plateX
            title.frame = CGRect(x: metrics.plateX - NSTextField.textInset, y: (line - height) / 2, width: width - metrics.plateX - end, height: height)
        }
        alphaValue = row.dimmed ? 0.4 : 1
        setSelected(selected)
    }

    private func showChevron(_ row: RowModel, turning: Bool) {
        chevron.isHidden = row.open == nil || row.kind != .item
        guard let open = row.open, let depth = row.depth else { return }
        let size = chevron.image?.size ?? .zero
        let column = metrics.plateX + CGFloat(depth) * metrics.indent
        chevron.frameCenterRotation = 0
        chevron.frame = CGRect(x: column + (metrics.indent - size.width) / 2, y: (bounds.height - size.height) / 2,
                               width: size.width, height: size.height)
        let angle: CGFloat = open ? -90 : 0
        guard turning, !DisplayOptions.reduceMotion else { return chevron.frameCenterRotation = angle }
        chevron.frameCenterRotation = open ? 0 : -90
        NSAnimationContext.runAnimationGroup { context in
            context.duration = GrowthMotion.rowFadeIn
            context.allowsImplicitAnimation = true
            chevron.animator().frameCenterRotation = angle
        }
    }

    /// Draws the row's marks in what its words leave them, and returns how far from the row's end the words stop.
    private func reserveEnd(of row: RowModel, left: CGFloat, words: CGFloat) -> CGFloat {
        let width = bounds.width
        accessory.stringValue = row.accessory ?? ""
        let text = row.accessory == nil ? 0 : min(accessory.intrinsicContentSize.width, accessoryRoom)
        marks = AccessoryImages.image(row.marks, in: metrics.marksRoom(width: width, left: left, words: words, text: text))
        let gap = Metrics.trailingGap
        let room = width >= Self.roomForHint || row.accessory != nil ? min(150, width * 0.3) : metrics.trailingX
        let trailing = max(room, metrics.trailingX + (marks.map { $0.size.width + gap } ?? 0) + (text > 0 ? text + gap : 0))
        textEnd = width - trailing
        return trailing
    }

    func setSelected(_ selected: Bool) {
        highlight.isHidden = !selected
        isSelected = selected
        layoutTrailing()
    }

    func playGround(_ keyframes: Keyframes<Double>) {
        highlight.playSolidity(keyframes)
    }

    private var accessoryRoom: CGFloat { min(140, bounds.width * 0.3) }

    private func layoutTrailing() {
        guard let row else { return }
        var text = row.accessory ?? ""
        // A list beside a preview keeps its width for names.
        let hint = isSelected && row.isSelectable && bounds.width >= Self.roomForHint
        let opensSection = row.kind == .more
        if hint, !opensSection { text = row.primary.map { "\($0) ↩" } ?? "↩" }
        returnMark.isHidden = !(hint && opensSection)
        let removes = isHovered && row.removal != nil
        remove.isHidden = !removes
        remove.frame = CGRect(x: bounds.width - metrics.trailingX - Self.removeSize, y: (bounds.height - Self.removeSize) / 2,
                              width: Self.removeSize, height: Self.removeSize)
        let shown = hint || removes ? nil : marks
        accessoryIcon.image = shown
        accessoryIcon.isHidden = shown == nil
        let markSize = shown?.size ?? .zero
        accessoryIcon.frame = CGRect(x: bounds.width - metrics.trailingX - markSize.width, y: (bounds.height - markSize.height) / 2,
                                     width: markSize.width, height: markSize.height)
        let gap = Metrics.trailingGap
        let end = bounds.width - metrics.trailingX - (removes ? Self.removeSize + gap : shown.map { $0.size.width + gap } ?? 0)
        accessory.stringValue = text
        accessory.isHidden = text.isEmpty
        let height = accessory.intrinsicContentSize.height
        let width = accessoryRoom
        // The hovered row's names make room for the × and the text before it; the rest keep it.
        if row.kind == .item {
            let words = end - (text.isEmpty ? 0 : min(accessory.intrinsicContentSize.width, width) + gap)
            let stop = removes ? min(textEnd, words) : textEnd
            for field in [title, subtitle] { field.frame.size.width = max(0, stop - field.frame.minX) }
        }
        let stop = opensSection ? end - Self.returnRoom : end
        accessory.frame = CGRect(x: stop - width + NSTextField.textInset, y: (line - height) / 2, width: width, height: height)
        returnMark.frame = accessory.frame.offsetBy(dx: end - stop, dy: 0)
    }

    // MARK: - Motion

    private var isLeaving = false
    private var slides = 0

    override func hitTest(_ point: NSPoint) -> NSView? {
        isLeaving ? nil : super.hitTest(point)
    }

    func arrive(rising: CGFloat) {
        guard let layer = content.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = GrowthMotion.rowFadeIn
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.fillMode = .backwards
        layer.add(fade, forKey: "fade")
        if rising > 0 { Self.spring(layer, from: -rising, key: "rise") }
    }

    /// Springs back from `moved`, on top of any slide still going.
    func slide(from moved: CGFloat) {
        guard let layer else { return }
        slides += 1
        Self.spring(layer, from: moved, key: "slide.\(slides)")
    }

    func leave(_ done: @escaping @MainActor () -> Void) {
        isLeaving = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlight.isHidden = true
        CATransaction.commit()
        guard let layer = content.layer else { return done() }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? 1
        fade.toValue = 0
        fade.duration = GrowthMotion.rowFadeOut
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { done() } }
        layer.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    func stopMotion() {
        isLeaving = false
        layer?.removeAllAnimations()
        content.layer?.removeAllAnimations()
    }

    /// Added to wherever the layer is, on the panel's own spring: the layer's place is AppKit's.
    private static func spring(_ layer: CALayer, from offset: CGFloat, key: String) {
        let spring = CASpringAnimation(perceptualDuration: GrowthMotion.outResponse, bounce: 1 - GrowthMotion.outDamping)
        spring.keyPath = "transform.translation.y"
        spring.isAdditive = true
        spring.fromValue = offset
        spring.toValue = 0
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: key)
    }

    override func mouseDown(with event: NSEvent) {
        guard let row, row.isSelectable else { return }
        // The chevron's column, and everything before it.
        if row.open != nil, let depth = row.depth,
           convert(event.locationInWindow, from: nil).x < metrics.plateX + CGFloat(depth + 1) * metrics.indent {
            onDisclose?(id)
            return
        }
        if !remove.isHidden, remove.frame.insetBy(dx: -Self.removeSlop, dy: -Self.removeSlop).contains(convert(event.locationInWindow, from: nil)) {
            onRemove?(id)
            return
        }
        onClick?(id, event.clickCount)
    }
}

extension PanelMetrics.Row {
    /// The box an app's icon is drawn in: its plate fills `IconPlate.fraction` of it, so the plate is `plate` across.
    var iconBox: CGFloat { (plate / IconPlate.fraction).rounded() }
}
