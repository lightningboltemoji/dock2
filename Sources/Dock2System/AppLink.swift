import Dock2Core
import Foundation

/// A link to an app, a symlink or a Finder alias: what an app that keeps its versions in a folder of its own
/// leaves in Applications, and points at the next one as it updates.
public enum AppLink {
    /// Whether the item at `url` is a link of either kind.
    public static func isLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == true
    }

    /// What is at `url`, links followed: nil when nothing is, or a link there leads nowhere. Never mounts or asks.
    public static func target(of url: URL) -> URL? {
        guard let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]),
              FileManager.default.fileExists(atPath: target.path) else { return nil }
        return target
    }

    /// The app at `url`, or that a link there leads to; nil for anything else. A link is kept by its own path, so
    /// the app is followed as it moves the link — except to one of the system's, as Safari's is, which stays put.
    public static func app(at url: URL) -> AppRef? {
        guard let target = target(of: url), target.pathExtension == "app" else { return nil }
        let id = Bundle(url: target)?.bundleIdentifier
        let isByPath = isLink(url) && !target.path.hasPrefix("/System/")
        return AppRef(bundleIdentifier: id, path: isByPath ? url.path : target.path, isByPath: isByPath)
    }
}
