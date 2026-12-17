import AppKit
import Dock2Core
import Dock2System

/// Get Info, on a card over the columns: the item's icon, name and kind beside what Finder's Get Info lists of it, in
/// sections that scroll. It shows; it changes nothing.
@MainActor
final class InfoCard: NSView {
    private let card = NSView()
    private let icon = NSImageView()
    private let name = NSTextField(wrappingLabelWithString: "")
    private let summary = NSTextField(labelWithString: "")
    private let scroll = OverlayScrollView()
    private let sheet = Sheet()
    private var info: FileInfo?
    private var size: SizeWalk.Total?
    private var sizeField: NSTextField?
    /// The sheet's text, top down: a section's heading, or a row, whose label is empty for a line of its own.
    private enum Line {
        case heading(NSTextField)
        case row(label: NSTextField, value: NSTextField)
    }

    private var lines: [Line] = []

    private static let iconSize: CGFloat = 128
    /// The icon's side of the card, as wide as a column.
    private static let sideWidth = FilesLayout.columnWidth
    private static let rowGap: CGFloat = 6
    private static let sectionGap: CGFloat = 20
    private static let labelGap: CGFloat = 12

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.wantsLayer = true
        card.layer!.cornerRadius = PanelMetrics.cardRadius
        card.layer!.cornerCurve = .continuous
        addSubview(card)
        icon.imageScaling = .scaleProportionallyUpOrDown
        name.font = .systemFont(ofSize: PanelMetrics.titleFont, weight: .semibold)
        name.alignment = .center
        name.maximumNumberOfLines = 3
        name.lineBreakMode = .byCharWrapping
        name.cell?.truncatesLastVisibleLine = true
        summary.font = .systemFont(ofSize: PanelMetrics.detailFont)
        summary.textColor = .secondaryLabelColor
        summary.alignment = .center
        summary.lineBreakMode = .byTruncatingTail
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = sheet
        for view in [icon, name, summary, scroll] { card.addSubview(view) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// What it can say before `info` is read.
    func begin(_ url: URL, title: String) {
        info = nil
        size = nil
        icon.image = FileIcons.icon(for: url)
        name.stringValue = title
        summary.stringValue = ""
        clearSheet()
        setAccessibilityLabel("Info, \(title)")
        needsLayout = true
    }

    func show(_ info: FileInfo, icon image: NSImage) {
        self.info = info
        icon.image = image
        icon.contentTintColor = image.isTemplate ? .secondaryLabelColor : nil
        name.stringValue = info.name
        clearSheet()
        for section in info.sections {
            if let title = section.title { lines.append(.heading(Self.heading(title))) }
            for row in section.rows {
                let label = NSTextField(labelWithString: row.label)
                label.font = .systemFont(ofSize: PanelMetrics.detailFont)
                label.textColor = .secondaryLabelColor
                label.alignment = .right
                label.lineBreakMode = .byTruncatingTail
                let value: NSTextField
                switch row.value {
                case .text(let text): value = Self.text(text, secondary: row.label.isEmpty)
                case .size:
                    value = Self.text("", secondary: false)
                    sizeField = value
                }
                lines.append(.row(label: label, value: value))
            }
        }
        for line in lines {
            switch line {
            case .heading(let field): sheet.addSubview(field)
            case .row(let label, let value):
                sheet.addSubview(label)
                sheet.addSubview(value)
            }
        }
        setSize(info.size ?? size)
        scroll.contentView.scroll(to: .zero)
        needsLayout = true
    }

    /// A walk's running total, or a file's own size.
    func setSize(_ total: SizeWalk.Total?) {
        size = total
        let walked = info?.walks ?? true
        let sentence = total.map { total in
            guard total.done || total.items > 0 else { return "Calculating…" }
            if total.partial, total.items == 0 { return "Dock2 can't see inside" }
            let text = FileInfoText.size(bytes: total.bytes, onDisk: total.onDisk, items: walked ? total.items : nil, partial: total.partial)
            return total.done ? text : text + " so far…"
        }
        sizeField?.stringValue = sentence ?? "Calculating…"
        var parts = [info?.kind]
        if let total, total.done { parts.append(ByteCountFormatter.string(fromByteCount: total.onDisk, countStyle: .file)) }
        summary.stringValue = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        needsLayout = true
    }

    private func clearSheet() {
        sheet.subviews.forEach { $0.removeFromSuperview() }
        lines = []
        sizeField = nil
    }

    private static func heading(_ title: String) -> NSTextField {
        let field = NSTextField(labelWithString: title)
        field.font = .systemFont(ofSize: PanelMetrics.headingFont, weight: .semibold)
        field.textColor = .secondaryLabelColor
        return field
    }

    private static func text(_ string: String, secondary: Bool) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: string)
        field.font = .systemFont(ofSize: PanelMetrics.detailFont)
        field.textColor = secondary ? .secondaryLabelColor : .labelColor
        field.isSelectable = false
        return field
    }

    override func layout() {
        super.layout()
        let inset = PanelMetrics.cornerInset
        card.frame = CGRect(x: inset, y: inset, width: max(0, bounds.width - 2 * inset), height: max(0, bounds.height - 2 * inset))
        let side = Self.sideWidth - inset
        let content = side - 2 * FilesLayout.contentInset
        var y = card.bounds.height - 24 - Self.iconSize
        icon.frame = CGRect(x: (side - Self.iconSize) / 2, y: y, width: Self.iconSize, height: Self.iconSize)
        let nameHeight = name.sizeThatFits(CGSize(width: content, height: 80)).height
        y -= 12 + nameHeight
        name.frame = CGRect(x: FilesLayout.contentInset, y: y, width: content, height: nameHeight)
        let summaryHeight = summary.intrinsicContentSize.height
        y -= 2 + summaryHeight
        summary.frame = CGRect(x: FilesLayout.contentInset, y: y, width: content, height: summaryHeight)
        scroll.frame = CGRect(x: side, y: 0, width: max(0, card.bounds.width - side), height: card.bounds.height)
        layoutSheet(width: scroll.frame.width)
        effectiveAppearance.performAsCurrentDrawingAppearance { card.layer?.backgroundColor = FilesLayout.card.cgColor }
    }

    /// Each section's heading, then its rows, labels right-aligned to one edge and values wrapping beside them.
    private func layoutSheet(width: CGFloat) {
        let inset = FilesLayout.contentInset
        let labelWidth = min(160, lines.compactMap { line -> CGFloat? in
            guard case .row(let label, _) = line, !label.stringValue.isEmpty else { return nil }
            // A truncating label's intrinsic width is a few points short.
            return ceil(label.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: 40)).width)
        }.max() ?? 0)
        var y = FilesLayout.bandInset + 4
        for (index, line) in lines.enumerated() {
            switch line {
            case .heading(let field):
                if index > 0 { y += Self.sectionGap - Self.rowGap }
                let height = field.intrinsicContentSize.height
                field.frame = CGRect(x: inset, y: y, width: width - 2 * inset, height: height)
                y += height + Self.rowGap
            case .row(let label, let value):
                let alone = label.stringValue.isEmpty
                let x = alone ? inset : inset + labelWidth + Self.labelGap
                let valueWidth = max(40, width - x - inset)
                let valueHeight = value.sizeThatFits(CGSize(width: valueWidth, height: .greatestFiniteMagnitude)).height
                let labelHeight = label.intrinsicContentSize.height
                label.isHidden = alone
                label.frame = CGRect(x: inset, y: y, width: labelWidth, height: labelHeight)
                value.frame = CGRect(x: x, y: y, width: valueWidth, height: valueHeight)
                y += max(labelHeight, valueHeight) + Self.rowGap
            }
        }
        sheet.frame = CGRect(x: 0, y: 0, width: width, height: max(y + FilesLayout.bandInset, scroll.contentSize.height))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    /// Read from the top.
    private final class Sheet: NSView {
        override var isFlipped: Bool { true }
    }
}
