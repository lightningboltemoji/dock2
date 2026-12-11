import AppKit
import CoreServices
import Dock2Core

/// The apps search answers from ([apps](product/search/apps.md)): the system's application folders and the
/// user's, scanned off the main thread and watched, plus any app that runs from elsewhere. Exact, unlike the
/// Spotlight index, which lists every helper inside the system and every app a build leaves behind.
@MainActor
public final class AppCatalog {
    public struct App: Sendable, Equatable {
        public let ref: AppRef
        /// Where its bundle is: past the link, for an app found by one.
        public let url: URL
        /// What it is called (`name(of:)`), then its file's name and the bundle's others, where they differ.
        public let names: [String]
        /// Its build, which an update in place changes, and its pasted icon's date (`version(of:)`).
        public var version: String? = nil
        /// The link it was found by, if it was.
        public var link: URL? = nil
    }

    public nonisolated static let roots: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["/Applications", "/System/Applications", "/System/Library/CoreServices/Applications"]
            .map { URL(fileURLWithPath: $0) } + [home.appendingPathComponent("Applications")]
    }()

    public private(set) var apps: [App] = []
    public var onChange: (() -> Void)?
    private var watcher: FolderWatcher?
    private var usage: [AppRef: (count: Double, last: Date?)] = [:]

    public init() {}

    public func start() {
        rescan()
        watcher = FolderWatcher(paths: Self.roots.map(\.path)) { [weak self] in self?.rescan() }
    }

    private func rescan() {
        Task.detached(priority: .utility) {
            let apps = Self.scan(Self.roots)
            await MainActor.run {
                guard apps != self.apps else { return }
                self.apps = apps
                self.onChange?()
            }
        }
    }

    /// Every `.app` under `roots`, and every one a link there leads to, never descending into a bundle — so no
    /// helper inside an app — and at most three folders down, for vendors' folders in `/Applications`. Finder is
    /// added: it lives in CoreServices.
    nonisolated static func scan(_ roots: [URL]) -> [App] {
        var found: [App] = []
        var seen: Set<AppRef> = []
        func add(_ url: URL) {
            guard let app = app(at: url), seen.insert(app.ref).inserted else { return }
            found.append(app)
        }
        add(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isAliasFileKey],
                                                                  options: [.skipsPackageDescendants]) else { continue }
            for case let url as URL in enumerator {
                // Dot-files only: Safari in /Applications is a symlink flagged hidden.
                if url.lastPathComponent.hasPrefix(".") {
                    enumerator.skipDescendants()
                } else if url.pathExtension == "app" {
                    add(url)
                    enumerator.skipDescendants()
                } else if AppLink.isLink(url) {
                    add(url)
                } else if enumerator.level >= 3 {
                    enumerator.skipDescendants()
                }
            }
        }
        return found
    }

    /// The app at `url`, or that a link there leads to; nil for a link to anything else.
    public nonisolated static func app(at url: URL) -> App? {
        let isLink = AppLink.isLink(url)
        guard let target = AppLink.target(of: url), !isLink || target.pathExtension == "app" else { return nil }
        let bundle = Bundle(url: target)
        var names: [String] = []
        for name in [name(of: target), fileName(of: url)] + nameKeys.map({ bundle?.object(forInfoDictionaryKey: $0) as? String ?? "" })
        where !name.isEmpty && !names.contains(name) { names.append(name) }
        return App(ref: AppRef(bundleIdentifier: bundle?.bundleIdentifier, path: url.path), url: target, names: names,
                   version: version(of: target), link: isLink ? url : nil)
    }

    /// What the app calls itself, localised, as macOS does while it runs (`NSRunningApplication.localizedName`):
    /// its display name, else its bundle name, else its file's, which is all the system Dock goes by.
    public nonisolated static func name(of app: URL) -> String {
        let bundle = Bundle(url: app)
        return nameKeys.lazy.compactMap { bundle?.object(forInfoDictionaryKey: $0) as? String }.first { !$0.isEmpty } ?? fileName(of: app)
    }

    private nonisolated static let nameKeys = ["CFBundleDisplayName", "CFBundleName"]

    private nonisolated static func fileName(of url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// Its build, and when an icon of its own was last pasted on the bundle, by it or in Finder's Get Info. From
    /// the Info.plist on disk: `Bundle` keeps what it first read, through an update.
    public nonisolated static func version(of url: URL) -> String? {
        let build = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String
        let pasted = try? FileManager.default.attributesOfItem(atPath: url.appendingPathComponent("Icon\r").path)[.modificationDate] as? Date
        return pasted.map { "\(build ?? "") \($0.timeIntervalSince1970)" } ?? build
    }

    /// The system's own record of use (`kMDItemUseCount`, `kMDItemLastUsedDate`), read once per app: the
    /// apps' last tiebreak.
    public func systemUse(_ app: App) -> (count: Double, last: Date?) {
        if let cached = usage[app.ref] { return cached }
        var value: (Double, Date?) = (0, nil)
        if let item = MDItemCreateWithURL(kCFAllocatorDefault, app.url as CFURL) {
            // kMDItemUseCount has no constant in the SDK: it is named.
            let count = (MDItemCopyAttribute(item, "kMDItemUseCount" as CFString) as? NSNumber)?.doubleValue ?? 0
            let last = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
            value = (count, last)
        }
        usage[app.ref] = value
        return value
    }
}
