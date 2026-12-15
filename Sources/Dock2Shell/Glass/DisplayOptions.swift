import AppKit
import Dock2System

@MainActor
enum DisplayOptions {
    static var reduceMotion: Bool { forced("DOCK2_REDUCE_MOTION") || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var reduceTransparency: Bool {
        forced("DOCK2_REDUCE_TRANSPARENCY") || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }
    static var increaseContrast: Bool { forced("DOCK2_INCREASE_CONTRAST") || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    static func observe(_ changed: @escaping @MainActor () -> Void) -> NSObjectProtocol {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                          object: nil, queue: .main) { _ in MainActor.assumeIsolated { changed() } }
    }

    private static func forced(_ name: String) -> Bool {
        LaunchEnvironment.variables[name] == "1"
    }
}
