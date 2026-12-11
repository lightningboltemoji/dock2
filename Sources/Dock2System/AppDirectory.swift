import AppKit
import Dock2Core

/// Where an app is, what it is called, and what it looks like — looked up once per app and kept. What it looks
/// like is the icon dock2 shows for it: one the user gave it (`[icons]`), else its own
/// ([icons](product/icons.md)).
@MainActor
public final class AppDirectory {
    public struct Entry {
        public let url: URL
        public let name: String
        /// What dock2 shows it wearing.
        public fileprivate(set) var icon: NSImage
        /// What it wears everywhere else: the one it draws on its Dock tile (`DockTilePlugIns`), else Finder's.
        public fileprivate(set) var own: NSImage
        /// The build it was looked up at.
        public let version: String?
        /// What draws its tile, if it does so itself (`DockTilePlugIns`).
        let tilePlugIn: URL?
    }

    private var entries: [AppRef: Entry] = [:]
    /// The apps the settings list by a path, by path, as `resolve` last found them.
    private var listed: [String: AppRef] = [:]
    /// The links in the application folders, as the catalog last found them.
    private var links: [AppRef: URL] = [:]
    public let files: TileIconFiles
    /// Draws one of Cairo's pictures, at whatever size it is drawn.
    private let picture: @MainActor (PictureIcon) -> NSImage?
    /// Draws the Files tile's own icon.
    private let filesTileOwn: @MainActor () -> NSImage?
    public private(set) var icons = TileIcons.none
    private let plugIns = DockTilePlugIns()
    private var filesTile: NSImage?
    /// An icon changed: the user gave a tile another, or a file it names was checked.
    public var onIconsChange: (() -> Void)?
    /// An app drew itself another icon.
    public var onOwnIconChange: ((AppRef) -> Void)?
    /// What draws an app's own icon holds too much memory: the app's name, and how many bytes.
    public var onHeavyIcon: ((String, Int) -> Void)?

    public init(files: TileIconFiles = TileIconFiles(), picture: @escaping @MainActor (PictureIcon) -> NSImage? = { _ in nil },
                filesTile: @escaping @MainActor () -> NSImage? = { nil }) {
        self.files = files
        self.picture = picture
        filesTileOwn = filesTile
        files.onChange = { [weak self] in self?.iconsChanged() }
        plugIns.onChange = { [weak self] app in self?.ownIconChanged(app) }
        plugIns.onHeavy = { [weak self] app, bytes in self?.onHeavyIcon?(self?.entry(app)?.name ?? app.description, bytes) }
    }

    /// Nil when nothing with the app's bundle identifier is installed and nothing is at its path.
    public func entry(_ app: AppRef) -> Entry? {
        let app = resolve(app)
        if let entry = entries[app] { return entry }
        guard let url = locate(app) else { return nil }
        let own = plugIns.picture(of: app) ?? NSWorkspace.shared.icon(forFile: url.path)
        let entry = Entry(url: url, name: AppCatalog.name(of: url), icon: icon(for: .app(app)) ?? own, own: own,
                          version: AppCatalog.version(of: url), tilePlugIn: DockTilePlugIns.plugIn(of: url))
        entries[app] = entry
        return entry
    }

    /// The Files tile's own icon: dock2's, never Finder's, which Finder's own tile wears beside it.
    public var filesOwn: NSImage {
        filesTileOwn() ?? NSWorkspace.shared.icon(for: .folder)
    }

    /// The Files tile's: the `files` entry, else its own.
    public var filesIcon: NSImage {
        if let filesTile { return filesTile }
        let icon = icon(for: .files) ?? filesOwn
        filesTile = icon
        return icon
    }

    /// The app at `url` as dock2 shows it, where it is listed by its location: Open With.
    public func icon(ofAppAt url: URL) -> NSImage {
        let app = AppRef(bundleIdentifier: Bundle(url: url)?.bundleIdentifier, path: url.path)
        return icon(for: .app(app)) ?? plugIns.picture(of: app) ?? NSWorkspace.shared.icon(forFile: url.path)
    }

    /// What the user gave the tile to wear, drawn; nil for its own, or a file not yet checked or refused.
    public func icon(for key: TileIconKey) -> NSImage? {
        icons[key].flatMap { draw($0, for: key) }
    }

    /// `icon` drawn as `key`'s tile wears it: a file through the shim its entry was checked into.
    public func draw(_ icon: TileIcon, for key: TileIconKey) -> NSImage? {
        switch icon {
        case .picture(let icon): picture(icon)
        case .file: files.shim(for: key).map { NSWorkspace.shared.icon(forFile: $0.path) }
        // Its own, never what it wears itself, so two entries cannot lead round to each other.
        case .app(let app): locate(app).map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
    }

    /// Takes `[icons]` as the settings now read, their paths relative to `base`: the settings file's folder.
    public func setIcons(_ icons: TileIcons, base: URL) {
        let changed = icons != self.icons
        self.icons = icons
        if files.update(icons, base: base) || changed { iconsChanged() }
    }

    /// The apps that have a tile: those that draw their own icon on it do, for as long as they have one.
    public func showTiles(of apps: [AppRef]) {
        plugIns.run(for: apps.compactMap { app in entry(app).flatMap { entry in entry.tilePlugIn.map { (app, $0, entry.version) } } })
    }

    private func ownIconChanged(_ app: AppRef) {
        guard let entry = entries[app] else { return }
        let own = plugIns.picture(of: app) ?? NSWorkspace.shared.icon(forFile: entry.url.path)
        entries[app]?.own = own
        entries[app]?.icon = icon(for: .app(app)) ?? own
        onOwnIconChange?(app)
    }

    private func iconsChanged() {
        filesTile = nil
        for (app, entry) in entries { entries[app]?.icon = icon(for: .app(app)) ?? entry.own }
        onIconsChange?()
    }

    /// Takes the catalog's links, and forgets each app it now finds changed since it was looked up: moved,
    /// replaced by a copy elsewhere, its link moved on, or updated in place, its icon perhaps new. True if it
    /// forgot any.
    @discardableResult
    public func forgetChanged(_ catalog: [AppCatalog.App]) -> Bool {
        links = Dictionary(catalog.compactMap { app in app.link.map { (app.ref, $0) } }) { first, _ in first }
        let changed = catalog.filter { app in
            entries[app.ref].map { $0.url.resolvingSymlinksInPath() != app.url.resolvingSymlinksInPath() || $0.version != app.version } ?? false
        }
        for app in changed { entries[app.ref] = nil }
        return !changed.isEmpty
    }

    /// Forgets each app now running from somewhere other than where it was looked up: moved or upgraded
    /// outside the catalog's folders, or another copy started. True if it forgot any.
    @discardableResult
    public func forgetMoved(_ running: [RunningApps.App]) -> Bool {
        let moved = running.filter { app in
            entries[app.ref].map { $0.url.standardizedFileURL.path != URL(fileURLWithPath: app.ref.path).standardizedFileURL.path } ?? false
        }
        for app in moved { entries[app.ref] = nil }
        return !moved.isEmpty
    }

    /// An app listed by a path with the bundle identifier of what is there, through a link, so that it equals
    /// itself running. With nothing there, as it was last found; one listed by its bundle identifier, as it is.
    public func resolve(_ app: AppRef) -> AppRef {
        guard app.isByPath, app.bundleIdentifier == nil else { return app }
        guard let target = AppLink.target(of: URL(fileURLWithPath: app.path)) else { return listed[app.path] ?? app }
        let resolved = AppRef(bundleIdentifier: Bundle(url: target)?.bundleIdentifier, path: app.path, isByPath: true)
        listed[app.path] = resolved
        return resolved
    }

    /// The copy that is running, else the one the user's link to it leads to now, else the installed copy
    /// LaunchServices prefers for the bundle identifier, else whatever is at the path.
    public func locate(_ app: AppRef) -> URL? {
        let app = resolve(app)
        if let id = app.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated }
            if let url = running.lazy.compactMap(\.bundleURL).first ?? link(to: app).flatMap(AppLink.target(of:))
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        }
        return AppLink.target(of: URL(fileURLWithPath: app.path))
    }

    /// The path the settings list the app by, else a link to it in the application folders.
    private func link(to app: AppRef) -> URL? {
        let listed = app.isByPath ? app : listed.values.first { $0 == app }
        return listed.map { URL(fileURLWithPath: $0.path) } ?? links[app]
    }
}
