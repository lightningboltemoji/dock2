import AppKit
import Dock2Core
import Dock2System
import QuickLookThumbnailing

/// What a drop does ([files](product/files/README.md#drag-and-drop)): within one volume it moves and ⌥
/// makes it a copy; across volumes it copies and ⌘ makes it a move, as in Finder.
@MainActor
enum DropRule {
    static func moves(_ urls: [URL], to folder: URL, allowed: NSDragOperation) -> Bool {
        let sameVolume = urls.allSatisfy { sameVolume($0, folder) }
        // ⌥ leaves only copy; ⌘ leaves only generic, Finder's "move".
        if allowed == .copy { return false }
        if allowed == .generic || allowed == .move { return true }
        return sameVolume
    }

    static func fileURLs(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// Nothing dropped into itself, or where it already is, or anywhere not a folder: a server, Network.
    static func accepts(_ urls: [URL], into folder: URL) -> Bool {
        folder.isFileURL && !urls.isEmpty && !urls.contains { folder.canonical == $0.canonical || folder.path.hasPrefix($0.path + "/") }
    }

    private static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        let first = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        let second = try? b.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        return first.map { second?.isEqual($0) ?? false } ?? false
    }
}

/// A key a column hands to Files rather than handling itself.
enum ColumnKey {
    case left, right, open, enclosing, quickLook
    /// `~` or `/`: a path, typed into the path bar.
    case path(String)
}

/// Files' columns ([files](product/files/README.md#layout)), Finder's column view on the pane's grid: rows on a
/// 28pt pitch, an 18pt icon on the margin, 13pt names past it; then the preview. They scroll to keep the current one
/// in view and by a wheel or a swipe, with no scroller: columns out of sight fade at the edge they are past.
@MainActor
final class ColumnsView: NSView {
    static let columnWidth = FilesLayout.columnWidth
    static let previewWidth = FilesLayout.previewWidth

    private let scroll = NSScrollView()
    private let strip = NSView()
    private(set) var columns: [ColumnView] = []
    let preview = PreviewView()
    /// ⌘F's results, in the columns' place.
    let results = ColumnView()
    private var isSearching = false

    var onSelect: ((Int, [FileEntry]) -> Void)?
    var onKey: ((Int, ColumnKey) -> Bool)?
    var onOpen: ((Int, FileEntry) -> Void)?
    var onRename: ((FileEntry) -> Void)?
    /// Items dropped into a folder, to move or copy there.
    var onDrop: (([URL], URL, _ moving: Bool) -> Void)?
    /// A problem's button, pressed.
    var onRemedy: ((FileProblem) -> Void)?
    /// The button under a column's message — Allow Access…, Try Again, Connect As… — pressed, with its folder.
    var onMessageButton: ((URL) -> Void)?
    /// A row's ⏏, pressed.
    var onEject: ((FileEntry) -> Void)?
    /// A right-click in a column, on an item or between them: its menu.
    var onMenu: ((Int, FileEntry?) -> NSMenu?)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.documentView = strip
        scroll.contentView.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
                                               object: scroll.contentView)
        addSubview(scroll)
        strip.addSubview(preview)
        results.isHidden = true
        results.onSelect = { [weak self] entries in self?.onSelect?(-1, entries) }
        results.onOpen = { [weak self] entry in self?.onOpen?(-1, entry) }
        results.onRemedy = { [weak self] problem in self?.onRemedy?(problem) }
        results.onMenu = { [weak self] entry in self?.onMenu?(-1, entry) }
        addSubview(results)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// One column per listing, the preview after them when it has something to show.
    /// ⌘F's results beside the preview, in place of the columns; nil for the columns again.
    func showResults(_ listing: ColumnView.Listing?, preview item: PreviewView.Item?) {
        isSearching = listing != nil
        scroll.isHidden = isSearching
        results.isHidden = !isSearching
        if let listing { results.show(listing) }
        if isSearching {
            preview.removeFromSuperview()
            addSubview(preview)
            preview.show(item)
        } else if preview.superview !== strip {
            preview.removeFromSuperview()
            strip.addSubview(preview)
        }
        needsLayout = true
    }

    func show(_ listings: [ColumnView.Listing], focus: Int, preview item: PreviewView.Item?) {
        let arriving = columns.count
        while columns.count < listings.count {
            let column = ColumnView()
            let index = columns.count
            column.onSelect = { [weak self] entries in self?.onSelect?(index, entries) }
            column.onKey = { [weak self] key in self?.onKey?(index, key) ?? false }
            column.onOpen = { [weak self] entry in self?.onOpen?(index, entry) }
            column.onRename = { [weak self] entry in self?.onRename?(entry) }
            column.onDrop = { [weak self] urls, folder, moving in self?.onDrop?(urls, folder, moving) }
            column.onRemedy = { [weak self] problem in self?.onRemedy?(problem) }
            column.onMessageButton = { [weak self] folder in self?.onMessageButton?(folder) }
            column.onEject = { [weak self] entry in self?.onEject?(entry) }
            column.onMenu = { [weak self] entry in self?.onMenu?(index, entry) }
            strip.addSubview(column)
            columns.append(column)
        }
        while columns.count > listings.count { columns.removeLast().removeFromSuperview() }
        for (index, (column, listing)) in zip(columns, listings).enumerated() {
            column.show(listing)
            column.table.hasKeys = index == focus
        }
        preview.show(item)
        layoutStrip(scrolledTo: scroll.contentView.bounds.minX)
        follow(Place(folders: listings.map(\.folder), focus: focus,
                     selection: listings.indices.contains(focus) ? listings[focus].selection : [],
                     preview: preview.hasItem, width: bounds.width))
        scrolled()
        // One column more is a folder opened beside the last; a tab or a path arrives whole.
        if arriving > 0, columns.count == arriving + 1 { columns.last?.arrive() }
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        results.frame = CGRect(x: 0, y: 0, width: bounds.width - Self.previewWidth, height: bounds.height)
        if isSearching {
            preview.isHidden = !preview.hasItem
            preview.frame = CGRect(x: bounds.width - Self.previewWidth, y: 0, width: Self.previewWidth, height: bounds.height)
        } else {
            layoutStrip(scrolledTo: scroll.contentView.bounds.minX)
            if var place = revealed {
                place.width = bounds.width
                follow(place)
            }
        }
        scrolled()
    }

    /// Over the strip's edges, as far as the icons, where a column scrolled out of sight is past them.
    private let edge: CAGradientLayer = {
        let layer = CAGradientLayer()
        layer.startPoint = CGPoint(x: 0, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 0.5)
        return layer
    }()

    @objc private func scrolled() {
        let shown = scroll.contentView.bounds
        let before = !isSearching && shown.minX > 0.5
        let after = !isSearching && shown.maxX < contentWidth - 0.5
        let inset = Double(FilesLayout.contentInset / max(bounds.width, 1))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edge.frame = bounds
        edge.colors = [before ? CGColor.clear : CGColor.black, CGColor.black, CGColor.black, after ? CGColor.clear : CGColor.black]
        edge.locations = [0, inset, 1 - inset, 1].map { NSNumber(value: $0) }
        layer?.mask = before || after ? edge : nil
        CATransaction.commit()
    }

    /// Where the keys are and what they hold, at the width the strip last scrolled to show them. Shown again unchanged,
    /// as a folder's refresh shows it, it leaves the strip where the person scrolled it.
    private struct Place: Equatable {
        var folders: [URL]
        var focus: Int
        var selection: [URL]
        var preview: Bool
        var width: CGFloat
    }

    private var revealed: Place?

    /// The columns and the preview, without the room kept past them.
    private var contentWidth: CGFloat {
        CGFloat(columns.count) * Self.columnWidth + (preview.hasItem ? Self.previewWidth : 0)
    }

    /// As wide as the strip is scrolled to, so columns closing leave room on the right rather than slide.
    private func layoutStrip(scrolledTo x: CGFloat) {
        let height = bounds.height
        let end = CGFloat(columns.count) * Self.columnWidth
        let width = max(bounds.width, contentWidth, x + bounds.width)
        for (index, column) in columns.enumerated() {
            column.frame = CGRect(x: CGFloat(index) * Self.columnWidth, y: 0, width: Self.columnWidth, height: height)
            column.hasDivider = column.frame.maxX < width
        }
        preview.isHidden = !preview.hasItem
        preview.frame = CGRect(x: end, y: 0, width: Self.previewWidth, height: height)
        strip.frame = CGRect(x: 0, y: 0, width: width, height: height)
    }

    /// What a click in the columns left on screen stays put until the strip has to move.
    private var holding = false

    /// Scrolls to the keys when where they are, what they hold or the room for them changed since it last did. A new
    /// place or width, the first column on screen no longer the same folder, lets go of a hold.
    private func follow(_ place: Place) {
        guard place != revealed else { return }
        let first = Int((scroll.contentView.bounds.minX / Self.columnWidth).rounded(.down)) + 1
        let same = revealed.map { $0.width == place.width && place.folders.count >= first
            && $0.folders.prefix(first) == place.folders.prefix(first) } ?? false
        holding = same && holding
        revealed = place
        reveal(place.focus, clicked: same && columns.contains { $0.table.isClicking })
    }

    /// To the far end by whole columns, never past the column with the keys. A click moves the strip the least that
    /// shows them both and holds it there; held, it stays while it still shows them.
    private func reveal(_ focus: Int, clicked: Bool = false) {
        let x = scroll.contentView.bounds.minX
        let keys = CGFloat(focus) * Self.columnWidth
        let farEnd = (max(0, contentWidth - bounds.width) / Self.columnWidth).rounded(.up) * Self.columnWidth
        let nearest = min(keys, max(farEnd, x))
        let target = clicked || (holding && nearest == x) ? nearest : min(keys, farEnd)
        holding = clicked || (holding && target == x)
        layoutStrip(scrolledTo: target)
        scroll.contentView.scroll(to: CGPoint(x: target, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func focus(_ index: Int) {
        guard columns.indices.contains(index) else { return }
        window?.makeFirstResponder(columns[index].table)
    }

    func cancelEditing() -> Bool {
        columns.contains { $0.cancelEditing() }
    }

    /// Where a menu for a column's selection opens: beside its row, or at the column's top.
    func anchor(for index: Int, selection: URL?) -> (view: NSView, point: CGPoint) {
        guard columns.indices.contains(index) else { return (self, CGPoint(x: 20, y: bounds.maxY - 20)) }
        let column = columns[index]
        if let selection, let rect = column.rowRect(selection) {
            return (column, CGPoint(x: rect.maxX - 40, y: rect.minY))
        }
        return (column, CGPoint(x: 20, y: column.bounds.maxY - 10))
    }
}

/// One folder's items: Finder's rows, the selection a rounded band — the accent colour in the column with
/// the keys, grey in the ones before it.
@MainActor
final class ColumnView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    struct Listing {
        var folder: URL
        var entries: [FileEntry]
        var selection: [URL]
        /// Shown in place of the items — a place macOS keeps closed, an error — or beneath them, about them.
        var message: String?
        /// Beside each name, where it is: for search's results.
        var details: [URL: String] = [:]
        /// Beneath a name, what could not be done to it.
        var problems: [URL: FileProblem] = [:]
        /// Folders macOS keeps closed to dock2: a lock in place of the chevron.
        var locked: Set<URL> = []
        /// The button beneath the message: Allow Access… for a locked place, Try Again, Connect As….
        var button: String?
    }

    let table = ColumnTable()
    private let scroll = ColumnScrollView()
    private let separator = CALayer()
    /// Rows scrolled towards the pane's top and foot fade on the inset that keeps them clear of its corners.
    private let scrollEdges: CAGradientLayer = {
        let layer = CAGradientLayer()
        layer.colors = [CGColor(gray: 0, alpha: 0), CGColor.black, CGColor.black, CGColor(gray: 0, alpha: 0)]
        return layer
    }()
    /// False where the pane's own edge ends the column.
    var hasDivider = true {
        didSet { if hasDivider != oldValue { needsLayout = true } }
    }
    private let message = NSTextField(wrappingLabelWithString: "")
    private let messageButton = NSButton(title: "", target: nil, action: nil)
    private var entries: [FileEntry] = []
    private var updating = false
    /// The row being renamed, which a reload must not take away; a listing that adds or removes items
    /// waits until it is done.
    private var editingRow: Int?
    private var waiting: Listing?
    private var folder: URL?
    private var isClosed = false
    private var details: [URL: String] = [:]
    private var problems: [URL: FileProblem] = [:]
    private var locked: Set<URL> = []
    var onDrop: (([URL], URL, Bool) -> Void)?
    var onRemedy: ((FileProblem) -> Void)?
    var onMessageButton: ((URL) -> Void)?
    var onEject: ((FileEntry) -> Void)?
    var onSelect: (([FileEntry]) -> Void)?
    var onKey: ((ColumnKey) -> Bool)?
    var onOpen: ((FileEntry) -> Void)?
    var onRename: ((FileEntry) -> Void)?
    var onMenu: ((FileEntry?) -> NSMenu?)?

    static let rowHeight: CGFloat = 28
    /// How far from the pane's top and foot a row has gone altogether.
    private static let fadeStart: CGFloat = 4

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        let column = NSTableColumn(identifier: .init("name"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.focusRingType = .none
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.onKey = { [weak self] key in self?.onKey?(key) ?? false }
        table.onDragExit = { [weak self] in self?.hover(nil) }
        table.onReselect = { [weak self] in
            guard let self else { return }
            self.onSelect?(self.selected)
        }
        table.onSlowClick = { [weak self] row in
            guard let self, self.entries.indices.contains(row) else { return }
            self.onRename?(self.entries[row])
        }
        table.onMenu = { [weak self] row in
            guard let self else { return nil }
            return self.onMenu?(self.entries.indices.contains(row) ? self.entries[row] : nil)
        }
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: false)
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
        table.registerForDraggedTypes([.fileURL])
        table.draggingDestinationFeedbackStyle = .regular
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: FilesLayout.bandInset, left: 0, bottom: FilesLayout.bandInset, right: 0)
        // On top of the content's: the scroller stops on the margin, short of the corners.
        let scrollerInset = FilesLayout.contentInset - FilesLayout.bandInset
        scroll.scrollerInsets = NSEdgeInsets(top: scrollerInset, left: 0, bottom: scrollerInset, right: 0)
        scroll.wantsLayer = true
        scroll.layer!.mask = scrollEdges
        addSubview(scroll)
        separator.backgroundColor = NSColor.separatorColor.cgColor
        layer!.addSublayer(separator)
        message.font = .systemFont(ofSize: 12)
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        message.isHidden = true
        addSubview(message)
        messageButton.bezelStyle = .push
        messageButton.controlSize = .small
        messageButton.target = self
        messageButton.action = #selector(messageButtonPressed)
        messageButton.isHidden = true
        addSubview(messageButton)
    }

    @objc private func messageButtonPressed() {
        if let folder { onMessageButton?(folder) }
    }

    /// Slides out from the column it opened from, and fades up; under Reduce Motion it only fades.
    func arrive() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.16
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer?.add(fade, forKey: "arrive")
        guard !DisplayOptions.reduceMotion else { return }
        let slide = CASpringAnimation(keyPath: "transform.translation.x")
        slide.fromValue = -14
        slide.toValue = 0
        slide.isAdditive = true
        slide.stiffness = 320
        slide.damping = 26
        slide.duration = slide.settlingDuration
        layer?.add(slide, forKey: "slide")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ listing: Listing) {
        if editingRow != nil, listing.entries.map(\.url) != entries.map(\.url) {
            waiting = listing
            return
        }
        updating = true
        defer { updating = false }
        folder = listing.folder
        isClosed = listing.message != nil && listing.entries.isEmpty
        let problems = listing.problems.filter { url, _ in listing.entries.contains { $0.url == url } }
        if listing.details != details || problems != self.problems || listing.locked != locked {
            details = listing.details
            self.problems = problems
            locked = listing.locked
            table.reloadData()
        }
        if listing.entries != entries {
            let old = entries
            entries = listing.entries
            if old.map(\.url) == entries.map(\.url) {
                let changed = IndexSet(entries.indices.filter { old[$0] != entries[$0] && $0 != editingRow })
                if !changed.isEmpty { table.reloadData(forRowIndexes: changed, columnIndexes: [0]) }
            } else {
                table.reloadData()
            }
        }
        let rows = IndexSet(listing.selection.compactMap { url in entries.firstIndex { $0.url == url } })
        if rows != table.selectedRowIndexes { table.selectRowIndexes(rows, byExtendingSelection: false) }
        if let first = rows.first { table.scrollRowToVisible(first) }
        message.stringValue = listing.message ?? ""
        message.isHidden = listing.message == nil
        messageButton.title = listing.button ?? ""
        messageButton.isHidden = listing.button == nil
        needsLayout = true
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        table.tableColumns.first?.width = bounds.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // A divider runs edge to edge across what it divides.
        separator.frame = CGRect(x: bounds.width - 0.5, y: 0, width: 0.5, height: bounds.height)
        separator.backgroundColor = NSColor.separatorColor.cgColor
        separator.isHidden = !hasDivider
        scrollEdges.frame = bounds
        let height = max(bounds.height, 1)
        let start = NSNumber(value: Double(Self.fadeStart / height)), end = NSNumber(value: Double(FilesLayout.bandInset / height))
        scrollEdges.locations = [start, end, NSNumber(value: 1 - end.doubleValue), NSNumber(value: 1 - start.doubleValue)]
        CATransaction.commit()
        let button = messageButton.fittingSize
        if entries.isEmpty {
            message.frame = CGRect(x: 16, y: bounds.height / 2 - 30, width: bounds.width - 32, height: 60)
            messageButton.frame = CGRect(x: (bounds.width - button.width) / 2, y: message.frame.minY - button.height + 12,
                                         width: button.width, height: button.height)
        } else {
            // Beneath the last row, at its height.
            let width = bounds.width - 32
            let height = (message.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? 0).rounded(.up)
            let rowsEnd = bounds.height - FilesLayout.bandInset - CGFloat(entries.count) * Self.rowHeight
            message.frame = CGRect(x: 16, y: rowsEnd - 12 - height, width: width, height: height)
            messageButton.frame = CGRect(x: (bounds.width - button.width) / 2, y: message.frame.minY - button.height - 6,
                                         width: button.width, height: button.height)
        }
    }

    var selected: [FileEntry] { table.selectedRowIndexes.map { entries[$0] } }

    func rowRect(_ url: URL) -> CGRect? {
        guard let row = entries.firstIndex(where: { $0.url == url }) else { return nil }
        return convert(table.rect(ofRow: row), from: table)
    }

    /// The row's name made editable in place; `done` hears the new name when ↩ or a click elsewhere ends
    /// it, nil when Esc does.
    func edit(_ url: URL, done: @escaping (String?) -> Void) {
        guard let row = entries.firstIndex(where: { $0.url == url }) else { return }
        table.scrollRowToVisible(row)
        guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? FileCell else { return }
        editingRow = row
        cell.beginEditing { [weak self] name in
            self?.editingRow = nil
            done(name)
            if let waiting = self?.waiting {
                self?.waiting = nil
                self?.show(waiting)
            }
        }
    }

    /// Esc while renaming: the old name stays. False when nothing was being renamed.
    func cancelEditing() -> Bool {
        guard let row = editingRow, let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? FileCell else { return false }
        cell.cancelEditing()
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: FileCell.identifier, owner: nil) as? FileCell ?? FileCell()
        cell.show(entries[row], detail: details[entries[row].url], problem: problems[entries[row].url], locked: locked.contains(entries[row].url))
        cell.onRemedy = { [weak self] problem in self?.onRemedy?(problem) }
        cell.onEject = { [weak self] entry in self?.onEject?(entry) }
        return cell
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard entries.indices.contains(row), let problem = problems[entries[row].url] else { return Self.rowHeight }
        return Self.rowHeight + FileCell.problemHeight(problem, width: tableView.tableColumns.first?.width ?? ColumnsView.columnWidth)
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = SelectionRowView()
        view.isOutlined = row == table.outlinedRow
        return view
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        entries[row].name
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updating else { return }
        onSelect?(selected)
    }

    /// A file, a folder, a mounted share — not a server, or a share before it mounts.
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        entries[row].url.isFileURL ? entries[row].url as NSURL : nil
    }

    /// Onto a folder's row, into that folder; anywhere else, into this column's.
    private func target(_ tableView: NSTableView, row: Int, operation: NSTableView.DropOperation) -> URL? {
        if operation == .on, entries.indices.contains(row), entries[row].isFolder { return entries[row].url }
        tableView.setDropRow(-1, dropOperation: .on)
        return isClosed ? nil : folder
    }

    /// The folder a drag is held over, and the wait before it opens: Finder's spring-loading, which a
    /// table's own drag handling never offers. The system's delay and its switch apply.
    private var springRow: Int?
    private var spring: DispatchWorkItem?

    private func hover(_ row: Int?) {
        guard row != springRow else { return }
        springRow = row
        spring?.cancel()
        spring = nil
        let global = UserDefaults(suiteName: UserDefaults.globalDomain)
        guard let row, entries.indices.contains(row), entries[row].isFolder,
              global?.object(forKey: "com.apple.springing.enabled") as? Bool ?? true else { return }
        let delay = global?.object(forKey: "com.apple.springing.delay") as? Double ?? 0.5
        let open = DispatchWorkItem { [weak self] in
            guard let self, self.springRow == row, self.entries.indices.contains(row) else { return }
            self.onSelect?([self.entries[row]])
        }
        spring = open
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: open)
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        hover(operation == .on ? row : nil)
        let urls = DropRule.fileURLs(info)
        guard let target = target(tableView, row: row, operation: operation), DropRule.accepts(urls, into: target) else { return [] }
        return DropRule.moves(urls, to: target, allowed: info.draggingSourceOperationMask) ? .move : .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation operation: NSTableView.DropOperation) -> Bool {
        hover(nil)
        let urls = DropRule.fileURLs(info)
        let into = operation == .on && entries.indices.contains(row) && entries[row].isFolder ? entries[row].url : folder
        guard let into, !isClosed || into != folder, DropRule.accepts(urls, into: into) else { return false }
        onDrop?(urls, into, DropRule.moves(urls, to: into, allowed: info.draggingSourceOperationMask))
        return true
    }

    @objc private func doubleClicked() {
        guard table.clickedRow >= 0 else { return }
        onOpen?(entries[table.clickedRow])
    }
}

/// A column's scroll view: up and down are its own, and a gesture that sets off sideways goes on whole to the strip.
/// Seeing every event costs AppKit's responsive scrolling, which would track a gesture's later events past this.
@MainActor
private final class ColumnScrollView: OverlayScrollView {
    /// Which way the gesture under way set off; nil until it moves.
    private var sideways: Bool?

    override func scrollWheel(with event: NSEvent) {
        // A gesture decides once, a wheel's click (no phase of either kind) each time.
        if event.phase == .mayBegin || event.phase == .began || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
            sideways = nil
        }
        if sideways == nil, event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
            sideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        }
        if sideways == true { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}

/// The table in a column: the keys Finder gives meaning to go to Files; ↑ ↓ and type-select stay its own.
@MainActor
final class ColumnTable: NSTableView {
    var onKey: ((ColumnKey) -> Bool)?
    /// A drag left the table: no folder is held over any more.
    var onDragExit: (() -> Void)?
    /// A click on what is already selected, which leaves the selection as it was: Finder still takes it as a
    /// selection, closing the columns past it.
    var onReselect: (() -> Void)?
    /// A click on the name of the item already selected in the column with the keys, not followed by another: a rename.
    var onSlowClick: ((Int) -> Void)?
    /// A right-click's menu, for the row under it, or -1 between rows.
    var onMenu: ((Int) -> NSMenu?)?
    /// The row a menu is open for, when the menu is for it alone: a selected row's band says so already.
    private(set) var outlinedRow = -1
    /// Whether Files gave this column the keys before the click now landing: the window hands a clicked table the
    /// keys before its `mouseDown`, so the first responder can't say.
    var hasKeys = false
    /// While a click on the table is being acted on: what it changes keeps the columns under the pointer still.
    private(set) var isClicking = false
    private var pendingRename: DispatchWorkItem?

    override func menu(for event: NSEvent) -> NSMenu? {
        pendingRename?.cancel()
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard let menu = onMenu?(row) else { return nil }
        outline(selectedRowIndexes.contains(row) ? -1 : row)
        return menu
    }

    // The table's own outline is a square-cornered box the width of the row: Files draws its own.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {}

    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        outline(-1)
    }

    private func outline(_ row: Int) {
        guard row != outlinedRow else { return }
        for index in [outlinedRow, row] where index >= 0 && index < numberOfRows {
            (rowView(atRow: index, makeIfNecessary: false) as? SelectionRowView)?.isOutlined = index == row
        }
        outlinedRow = row
    }

    override func mouseDown(with event: NSEvent) {
        isClicking = true
        defer { isClicking = false }
        pendingRename?.cancel()
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        let before = selectedRowIndexes
        // Read before the click is acted on: a reselect can scroll the columns from under the pointer.
        let onSelectedName = row >= 0 && before == [row] && hasKeys
            && (view(atColumn: 0, row: row, makeIfNecessary: false) as? FileCell).map { $0.isOnName($0.convert(event.locationInWindow, from: nil)) } == true
        // The table's own loop runs until the button comes up: selecting, dragging, double-clicking.
        super.mouseDown(with: event)
        guard event.clickCount == 1, let up = window?.currentEvent, up.type == .leftMouseUp,
              hypot(up.locationInWindow.x - event.locationInWindow.x, up.locationInWindow.y - event.locationInWindow.y) < 4 else { return }
        if event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty, before.contains(row), selectedRowIndexes == before {
            onReselect?()
        }
        // ⌃-click is a right-click.
        guard onSelectedName, !event.modifierFlags.contains(.control) else { return }
        let rename = DispatchWorkItem { [weak self] in self?.onSlowClick?(row) }
        pendingRename = rename
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: rename)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        super.draggingExited(sender)
        onDragExit?()
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key: ColumnKey?
        switch Int(event.keyCode) {
        case 123 where flags.isEmpty: key = .left
        case 124 where flags.isEmpty: key = .right
        case 36, 76: key = .open
        case 125 where flags == .command: key = .open
        case 126 where flags == .command: key = .enclosing
        case 49 where flags.isEmpty: key = .quickLook
        default:
            let typed = event.characters ?? ""
            key = (typed == "~" || typed == "/") ? .path(typed) : nil
        }
        if let key, onKey?(key) == true { return }
        super.keyDown(with: event)
    }

    // The arrows' own handling of ← and → would move nothing in a one-column table: Files does it.
    override func moveLeft(_ sender: Any?) {}
    override func moveRight(_ sender: Any?) {}
}

/// The selection, a rounded band let down through the pane to the ground, and a little past it while the table has
/// the keys. A row a menu is open for is outlined in the band's place.
@MainActor
private final class SelectionRowView: NSTableRowView {
    var isOutlined = false {
        didSet { if isOutlined != oldValue { needsDisplay = true } }
    }

    private let inset = GroundInset()

    override init(frame: CGRect) {
        super.init(frame: frame)
        inset.cornerRadius = FilesLayout.bandRadius
        inset.isHidden = true
        // Beneath the cells, which the table adds over it.
        addSubview(inset, positioned: .below, relativeTo: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var band: CGRect { bounds.insetBy(dx: FilesLayout.bandInset, dy: 0) }

    override var isSelected: Bool {
        didSet { inset.isHidden = !isSelected }
    }

    override var isEmphasized: Bool {
        didSet { inset.isFocused = isEmphasized }
    }

    override func layout() {
        super.layout()
        inset.frame = band
    }

    override func drawSelection(in dirtyRect: NSRect) {}

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard isOutlined else { return }
        let path = NSBezierPath(roundedRect: band.insetBy(dx: 1, dy: 1), xRadius: FilesLayout.bandRadius - 1, yRadius: FilesLayout.bandRadius - 1)
        path.lineWidth = 2
        NSColor.controlAccentColor.setStroke()
        path.stroke()
    }

    /// The ground is the panel's, focused or not: what is on it is drawn as on the pane.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

/// A row: the icon, the name, and a › for a folder; a cloud for an item not on this Mac; ⏏ for one that ejects.
@MainActor
private final class FileCell: NSTableCellView, NSTextFieldDelegate {
    static let identifier = NSUserInterfaceItemIdentifier("file")
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let accessory = NSImageView()
    private let detail = NSTextField(labelWithString: "")
    private let problemText = NSTextField(wrappingLabelWithString: "")
    private let remedy = NSButton(title: "", target: nil, action: nil)
    private let eject = NSButton(image: NSImage(systemSymbolName: "eject.fill", accessibilityDescription: "Eject")!, target: nil, action: nil)
    private var problem: FileProblem?
    private var entry: FileEntry?
    private var isFolder = false
    var onRemedy: ((FileProblem) -> Void)?
    var onEject: ((FileEntry) -> Void)?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        imageView = icon
        textField = name
        name.font = .systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingMiddle
        accessory.contentTintColor = .tertiaryLabelColor
        accessory.imageScaling = .scaleNone
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingHead
        detail.alignment = .right
        problemText.font = Self.problemFont
        problemText.textColor = .secondaryLabelColor
        // A wrapping label, its last line truncated: a plain label stays one line whatever its line break.
        problemText.lineBreakMode = .byWordWrapping
        problemText.maximumNumberOfLines = 2
        problemText.cell?.wraps = true
        problemText.cell?.truncatesLastVisibleLine = true
        remedy.bezelStyle = .inline
        remedy.controlSize = .small
        remedy.font = .systemFont(ofSize: 10, weight: .medium)
        remedy.target = self
        remedy.action = #selector(remedyPressed)
        eject.isBordered = false
        eject.imagePosition = .imageOnly
        eject.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        eject.contentTintColor = .secondaryLabelColor
        eject.target = self
        eject.action = #selector(ejectPressed)
        for view in [icon, name, accessory, detail, problemText, remedy, eject] { addSubview(view) }
    }

    @objc private func remedyPressed() {
        if let problem { onRemedy?(problem) }
    }

    @objc private func ejectPressed() {
        if let entry { onEject?(entry) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): endEditing(commit: true)
        case #selector(NSResponder.cancelOperation(_:)): endEditing(commit: false)
        default: return false
        }
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        endEditing(commit: true)
    }

    func show(_ entry: FileEntry, detail: String? = nil, problem: FileProblem? = nil, locked: Bool = false) {
        self.detail.stringValue = detail ?? ""
        self.detail.isHidden = detail == nil
        self.problem = problem
        problemText.stringValue = problem?.message ?? ""
        problemText.isHidden = problem == nil
        toolTip = problem?.message
        let remedyTitle = problem.flatMap { FilesScreen.title(of: $0.remedy) }
        remedy.title = remedyTitle ?? ""
        remedy.isHidden = remedyTitle == nil
        self.entry = entry
        icon.image = FileIcons.icon(for: entry)
        eject.isHidden = !entry.ejects
        name.stringValue = entry.name
        name.textColor = entry.isHidden ? .secondaryLabelColor : .labelColor
        isFolder = entry.isFolder
        let symbol = locked ? "lock.fill" : entry.isCloudOnly ? "icloud.and.arrow.down" : entry.isFolder ? "chevron.right" : nil
        accessory.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        accessory.isHidden = symbol == nil
        setAccessibilityLabel([entry.isFolder ? "\(entry.name), folder" : entry.name, locked ? "locked" : nil, problem?.message]
            .compactMap { $0 }.joined(separator: ", "))
        needsLayout = true
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let selected = backgroundStyle == .emphasized
            name.textColor = selected ? .alternateSelectedControlTextColor : .labelColor
            accessory.contentTintColor = selected ? .alternateSelectedControlTextColor : .tertiaryLabelColor
            eject.contentTintColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
            detail.textColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
            problemText.textColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
        }
    }

    private var editing: ((String?) -> Void)?

    /// Renaming in place, the name up to its extension selected, as Finder does.
    func beginEditing(done: @escaping (String?) -> Void) {
        editing = done
        name.isEditable = true
        name.isBezeled = false
        name.drawsBackground = true
        name.backgroundColor = .textBackgroundColor
        name.textColor = .labelColor
        name.delegate = self
        window?.makeFirstResponder(name)
        let base = (name.stringValue as NSString).deletingPathExtension
        name.currentEditor()?.selectedRange = NSRange(location: 0, length: (base.isEmpty ? name.stringValue : base).utf16.count)
    }

    func cancelEditing() { endEditing(commit: false) }

    func isOnName(_ point: CGPoint) -> Bool {
        name.frame.insetBy(dx: 0, dy: -2).contains(point)
    }

    private func endEditing(commit: Bool) {
        guard let done = editing else { return }
        editing = nil
        name.isEditable = false
        name.drawsBackground = false
        done(commit ? name.stringValue : nil)
    }

    override func layout() {
        super.layout()
        // The name's line keeps a plain row's place at the top; a problem takes the line below it.
        let line = CGRect(x: 0, y: bounds.height - ColumnView.rowHeight, width: bounds.width, height: ColumnView.rowHeight)
        let inset = FilesLayout.contentInset, nameX = Self.nameX, trailing = Self.trailing, side = FilesLayout.iconSize
        icon.frame = CGRect(x: inset, y: line.midY - side / 2, width: side, height: side)
        let nameHeight = name.intrinsicContentSize.height
        // A result's folder takes up to two fifths of the row, its name the rest.
        let fitting = detail.sizeThatFits(NSSize(width: CGFloat.greatestFiniteMagnitude, height: line.height)).width
        let detailWidth = detail.isHidden || detail.stringValue.isEmpty ? 0 : min(fitting.rounded(.up) + 2, (bounds.width - nameX - trailing) * 0.4)
        let ejectWidth: CGFloat = eject.isHidden ? 0 : 20
        name.frame = CGRect(x: nameX, y: line.midY - nameHeight / 2, width: bounds.width - nameX - trailing - detailWidth - ejectWidth, height: nameHeight)
        eject.frame = CGRect(x: bounds.width - trailing - 18, y: line.midY - 8, width: 18, height: 16)
        let detailHeight = detail.intrinsicContentSize.height
        detail.frame = CGRect(x: bounds.width - trailing - detailWidth, y: line.midY - detailHeight / 2, width: detailWidth, height: detailHeight)
        accessory.frame = CGRect(x: bounds.width - inset - 10, y: line.midY - 6, width: 10, height: 12)
        guard let problem else { return }
        // Beneath the name: the problem in up to two lines, then its remedy.
        let textHeight = Self.textHeight(problem.message, width: bounds.width - Self.problemInset)
        problemText.frame = CGRect(x: nameX, y: line.minY - textHeight, width: bounds.width - Self.problemInset, height: textHeight)
        let remedySize = remedy.fittingSize
        remedy.frame = CGRect(x: nameX - 4, y: problemText.frame.minY - 2 - remedySize.height, width: remedySize.width, height: remedySize.height)
    }

    private static let nameX = FilesLayout.contentInset + FilesLayout.nameX
    /// Room at the row's end for its chevron and the gap before it.
    private static let trailing = FilesLayout.contentInset + 14
    private static let problemFont = NSFont.systemFont(ofSize: 11)
    /// The text's left edge, under the name, and its right margin.
    private static let problemInset = nameX + FilesLayout.contentInset
    private static let remedyHeight: CGFloat = 22

    private static func textHeight(_ text: String, width: CGFloat) -> CGFloat {
        let line = (problemFont.ascender - problemFont.descender + problemFont.leading).rounded(.up)
        let fitted = (text as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                                     options: [.usesLineFragmentOrigin], attributes: [.font: problemFont]).height
        // A text field draws inside a couple of points of padding: without them the second line will not fit.
        return min(fitted.rounded(.up), 2 * line) + 4
    }

    /// What a problem adds to its row.
    static func problemHeight(_ problem: FileProblem, width: CGFloat) -> CGFloat {
        textHeight(problem.message, width: width - problemInset) + (FilesScreen.title(of: problem.remedy) == nil ? 4 : remedyHeight + 4)
    }
}

/// The last column: a file's thumbnail, its name, what it is and how big, then its dates, as Finder's
/// preview lays them out; a folder's count; how many are selected.
@MainActor
final class PreviewView: NSView {
    enum Item {
        case file(FileEntry)
        case folder(FileEntry, count: Int?)
        case several(Int)
    }

    private let image = NSImageView()
    /// Under a thumbnail, which is a page lying on the pane; an icon brings its own.
    private let thumbnailShadow = CALayer()
    private var isThumbnail = false
    private let name = NSTextField(wrappingLabelWithString: "")
    private let summary = NSTextField(labelWithString: "")
    private let rule = CALayer()
    /// Each a label on the left and its value on the right.
    private var info: [(label: NSTextField, value: NSTextField)] = []
    private var item: Item?
    private var request: QLThumbnailGenerator.Request?
    var hasItem: Bool { item != nil }

    static let inset = FilesLayout.contentInset
    static let imageHeight: CGFloat = 164
    private static let thumbnailRadius: CGFloat = 8

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        image.imageScaling = .scaleProportionallyUpOrDown
        image.wantsLayer = true
        image.layer!.cornerCurve = .continuous
        image.layer!.masksToBounds = true
        layer!.addSublayer(thumbnailShadow)
        thumbnailShadow.shadowColor = .black
        thumbnailShadow.shadowOpacity = 0.22
        thumbnailShadow.shadowRadius = 10
        thumbnailShadow.shadowOffset = CGSize(width: 0, height: -3)
        name.font = .systemFont(ofSize: PanelMetrics.titleFont, weight: .semibold)
        name.alignment = .center
        name.maximumNumberOfLines = 3
        name.lineBreakMode = .byCharWrapping
        name.cell?.truncatesLastVisibleLine = true
        summary.font = .systemFont(ofSize: PanelMetrics.detailFont)
        summary.textColor = .secondaryLabelColor
        summary.alignment = .center
        summary.lineBreakMode = .byTruncatingTail
        for view in [image, name, summary] { addSubview(view) }
        layer!.addSublayer(rule)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ item: Item?) {
        self.item = item
        if let request { QLThumbnailGenerator.shared.cancel(request) }
        request = nil
        isThumbnail = false
        var rows: [(String, String)] = []
        switch item {
        case .file(let entry):
            image.image = FileIcons.icon(for: entry)
            name.stringValue = entry.name
            summary.stringValue = [entry.kind, entry.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }]
                .compactMap { $0 }.joined(separator: " · ")
            rows = Self.dates(entry)
            thumbnail(entry.url)
        case .folder(let entry, let count):
            image.image = FileIcons.icon(for: entry)
            name.stringValue = entry.name
            summary.stringValue = count.map { $0 == 1 ? "1 item" : "\($0) items" } ?? "Folder"
            rows = Self.dates(entry)
        case .several(let count):
            image.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 48, weight: .light))
            image.contentTintColor = .secondaryLabelColor
            name.stringValue = "\(count) items"
            summary.stringValue = ""
        case nil:
            image.image = nil
        }
        if case .several = item {} else { image.contentTintColor = nil }
        while info.count < rows.count {
            let label = NSTextField(labelWithString: ""), value = NSTextField(labelWithString: "")
            label.font = .systemFont(ofSize: PanelMetrics.headingFont)
            label.textColor = .secondaryLabelColor
            value.font = .systemFont(ofSize: PanelMetrics.headingFont)
            value.alignment = .right
            value.lineBreakMode = .byTruncatingTail
            addSubview(label)
            addSubview(value)
            info.append((label, value))
        }
        for (index, row) in info.enumerated() {
            row.label.isHidden = index >= rows.count
            row.value.isHidden = index >= rows.count
            guard index < rows.count else { continue }
            row.label.stringValue = rows[index].0
            row.value.stringValue = rows[index].1
        }
        rule.isHidden = rows.isEmpty
        needsLayout = true
    }

    /// Counts thumbnails asked for, so a late one for an item no longer shown is dropped.
    private var thumbnails = 0

    private func thumbnail(_ url: URL) {
        thumbnails += 1
        let generation = thumbnails
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 180, height: Self.imageHeight),
                                                   scale: window?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        self.request = request
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] representation, _ in
            let image = representation?.nsImage
            guard image != nil else { return }
            DispatchQueue.main.async {
                guard let self, self.thumbnails == generation else { return }
                let change = CATransition()
                change.duration = 0.16
                self.image.layer?.add(change, forKey: "thumbnail")
                self.image.image = image
                self.isThumbnail = true
                self.needsLayout = true
            }
        }
    }

    private static func dates(_ entry: FileEntry) -> [(String, String)] {
        [("Created", entry.created), ("Modified", entry.modified)].compactMap { label, date in
            date.map { (label, short($0)) }
        }
    }

    /// This year's to the minute, an older one's to the day: what the column has room for, and all that is still news.
    private static func short(_ date: Date) -> String {
        let thisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        return date.formatted(thisYear ? .dateTime.month(.abbreviated).day().hour().minute() : .dateTime.month(.abbreviated).day().year())
    }

    override func layout() {
        super.layout()
        let width = bounds.width - 2 * Self.inset
        var y = bounds.height - 20 - Self.imageHeight
        layoutImage(in: CGRect(x: Self.inset, y: y, width: width, height: Self.imageHeight))
        let nameHeight = name.sizeThatFits(CGSize(width: width, height: 60)).height
        y -= 16 + nameHeight
        name.frame = CGRect(x: Self.inset, y: y, width: width, height: nameHeight)
        let summaryHeight = summary.intrinsicContentSize.height
        y -= 2 + summaryHeight
        summary.frame = CGRect(x: Self.inset, y: y, width: width, height: summaryHeight)
        y -= 16
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rule.frame = CGRect(x: 0, y: y, width: bounds.width, height: 0.5)
        effectiveAppearance.performAsCurrentDrawingAppearance { rule.backgroundColor = NSColor.separatorColor.cgColor }
        CATransaction.commit()
        y -= 8
        for row in info where !row.label.isHidden {
            let height = row.label.intrinsicContentSize.height
            y -= height
            let labelWidth = ceil(row.label.sizeThatFits(NSSize(width: CGFloat.greatestFiniteMagnitude, height: height)).width)
            row.label.frame = CGRect(x: Self.inset, y: y, width: labelWidth, height: height)
            row.value.frame = CGRect(x: Self.inset + labelWidth + 8, y: y, width: width - labelWidth - 8, height: height)
            y -= 4
        }
    }

    /// A thumbnail fits its own frame in `box`, so its corners and shadow are the page's; an icon fills the box.
    private func layoutImage(in box: CGRect) {
        let size = image.image?.size ?? .zero
        let fit = isThumbnail && size.width > 0 && size.height > 0 ? min(box.width / size.width, box.height / size.height) : 0
        let fitted = CGSize(width: size.width * fit, height: size.height * fit)
        let frame = fit > 0 ? CGRect(x: box.midX - fitted.width / 2, y: box.maxY - fitted.height, width: fitted.width, height: fitted.height) : box
        image.frame = frame
        image.layer!.cornerRadius = isThumbnail ? Self.thumbnailRadius : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbnailShadow.isHidden = !isThumbnail
        thumbnailShadow.frame = frame
        thumbnailShadow.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: frame.size), cornerWidth: Self.thumbnailRadius,
                                            cornerHeight: Self.thumbnailRadius, transform: nil)
        CATransaction.commit()
    }
}
