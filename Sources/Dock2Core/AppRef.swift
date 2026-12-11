import Foundation

/// An application, named by bundle identifier so it survives the app moving, with the path it was found
/// at for when it has none.
public struct AppRef: Sendable, Hashable, Codable, CustomStringConvertible {
    public var bundleIdentifier: String?
    public var path: String
    /// Listed by its path though it may have a bundle identifier: a link to it, followed to whichever copy it
    /// leads to. Not part of what identifies the app.
    public var isByPath = false

    public init(bundleIdentifier: String?, path: String, isByPath: Bool = false) {
        self.bundleIdentifier = bundleIdentifier
        self.path = path
        self.isByPath = isByPath
    }

    private enum CodingKeys: String, CodingKey { case bundleIdentifier, path }

    /// What identifies the app: its bundle identifier, which LaunchServices compares without case, else
    /// its path.
    public var identity: String {
        bundleIdentifier.map { "id:\($0.lowercased())" } ?? "path:\(path)"
    }

    public static func == (lhs: AppRef, rhs: AppRef) -> Bool { lhs.identity == rhs.identity }
    public func hash(into hasher: inout Hasher) { hasher.combine(identity) }

    public var description: String { bundleIdentifier ?? path }

    public static let finder = AppRef(bundleIdentifier: "com.apple.finder", path: "/System/Library/CoreServices/Finder.app")
}
