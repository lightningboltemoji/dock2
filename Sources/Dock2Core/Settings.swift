import Dock2TOML
import Foundation

/// A setting: where it is kept, and its value until one is written.
public struct SettingKey<Value: Equatable & Sendable>: Sendable {
    /// Its identity: the dotted key it is written under, or its name in this Mac's state.
    public let name: String
    public let defaultValue: Value
    let storage: Storage

    enum Storage: Sendable {
        /// One or more keys of the config file, each carrying part of the value.
        case file([SettingPart<Value>])
        /// This Mac's state (`state.json`), by name.
        case machine(encode: @Sendable (Value) -> String, decode: @Sendable (String) -> Value?)
    }

    /// One key of the config file holding the whole value.
    init(_ path: [String], _ defaultValue: Value, _ codec: SettingCodec<Value>, help: String) {
        self.init(defaultValue, parts: [SettingPart(path, codec, help: help, get: { $0 }, set: { $0 = $1 })])
    }

    /// Several keys of the config file, each holding part of the value.
    init(_ defaultValue: Value, parts: [SettingPart<Value>]) {
        self.name = TOMLDocument.spell(parts[0].path)
        self.defaultValue = defaultValue
        self.storage = .file(parts)
    }

    /// Kept on this Mac, never in the shared file.
    init(machine name: String, _ defaultValue: Value) where Value: LosslessStringConvertible {
        self.name = name
        self.defaultValue = defaultValue
        self.storage = .machine(encode: { $0.description }, decode: { Value($0) })
    }

    init(machine name: String, _ defaultValue: Value) where Value: RawRepresentable, Value.RawValue == String {
        self.name = name
        self.defaultValue = defaultValue
        self.storage = .machine(encode: { $0.rawValue }, decode: { Value(rawValue: $0) })
    }

    public var isMachine: Bool {
        if case .machine = storage { return true }
        return false
    }

    public var paths: [[String]] {
        guard case .file(let parts) = storage else { return [] }
        return parts.map(\.path)
    }
}

/// One key of the config file, and the part of a setting's value it carries.
struct SettingPart<Value: Sendable>: Sendable {
    let path: [String]
    let help: String
    let legend: String?
    let read: @Sendable (TOMLValue, inout Value) throws -> Void
    let write: @Sendable (Value) -> TOMLValue

    init<Field>(_ path: [String], _ codec: SettingCodec<Field>, help: String,
                get: @escaping @Sendable (Value) -> Field, set: @escaping @Sendable (inout Value, Field) -> Void) {
        self.path = path
        self.help = help
        self.legend = codec.legend
        self.read = { value, whole in set(&whole, try codec.read(value)) }
        self.write = { codec.write(get($0)) }
    }
}

/// Every setting dock2 has. The config file's tables follow the Settings window's sections; `Settings.all`
/// lists them in order.
public enum Settings {
    // MARK: General
    public static let onboarded = SettingKey(["general", "onboarded"], false, .toggle,
                                             help: "The first launch is done; a Mac reading this file skips it.")
    public static let openAtLogin = SettingKey(["general", "open-at-login"], false, .toggle,
                                               help: "Dock2 opens when you log in. Applied at every launch, both ways.")
    /// ⌘space is offered at the first launch, never assumed.
    public static let summon = SettingKey(["general", "summon"], Shortcut.none, .shortcut(takesSpotlight: true),
                                          help: "Summons Dock2 from anywhere.")

    // MARK: Dock
    public static let dockStyle = SettingKey(["dock", "style"], DockStyle.glass, .word,
                                             help: "Liquid Glass, or the shelf of Mac OS X 10.6.")
    public static let tileSize = SettingKey(["dock", "tile-size"], 48.0, .number(DockMetrics.tileSizes, unit: "points"),
                                            help: "How large the tiles are.")
    public static let autohide = SettingKey(["dock", "autohide"], false, .toggle,
                                            help: "The dock hides until the pointer reaches the screen's edge.")
    public static let revealDelay = SettingKey(["dock", "reveal-delay"], DockMotion.revealDelay, .number(atLeast: 0, unit: "seconds"),
                                               help: "How long the pointer rests at the edge before the dock slides in.")
    public static let hideDelay = SettingKey(["dock", "hide-delay"], DockMotion.hideDelay, .number(atLeast: 0, unit: "seconds"),
                                             help: "How long after the pointer leaves the dock slides out.")
    /// A multiplier on the slide's duration: the system Dock's `autohide-time-modifier`.
    public static let slideTimeModifier = SettingKey(["dock", "slide-time-modifier"], 1.0, .number(atLeast: 0, unit: nil),
                                                     help: "A multiplier on the slide's duration; 0 is no slide.")
    /// Reveal-to-type: the pointer's dwell on the dock takes the keyboard.
    public static let pointerOpensSearch = SettingKey(["dock", "pointer-opens-search"], true, .toggle,
                                                      help: "The pointer resting on the dock opens search, and it takes what you type.")
    public static let numberBadges = SettingKey(["dock", "number-badges"], true, .toggle,
                                                help: "Holding ⌘ numbers the first nine tiles.")
    public static let bounce = SettingKey(["dock", "bounce-on-launch"], true, .toggle,
                                          help: "An app's tile bounces while it opens.")
    public static let showRunning = SettingKey(["dock", "show-running-apps"], true, .toggle,
                                               help: "Running apps that are not pinned have tiles too.")
    /// The system Dock's `minimize-to-application`, which dock2 holds off in the hidden Dock while it runs.
    public static let minimizeToApp = SettingKey(["dock", "minimize-into-app-icon"], false, .toggle,
                                                 help: "A minimised window goes into its app's tile rather than a tile of its own.")
    public static let pinned = SettingKey(["dock", "pinned"], [AppRef](), .apps,
                                          help: "The apps kept in the dock, left to right. An app not installed on this Mac is skipped.")
    public static let sidelined = SettingKey(["dock", "sidelined"], [AppRef](), .apps,
                                             help: "Apps that run without being wanted: off to the side, on a small puck of their own while they run.")

    // MARK: Search
    public static let fieldForm = SettingKey(["search", "field-form"], FieldForm.drop, .word,
                                             help: "What the search field is while nothing is typed.")
    /// A plugin's results are switched in Plugins, not here.
    public static let searchSourcesOff = SettingKey(["search", "sources-off"], [String](), .strings,
                                                    help: "Search's own sections switched off, by title.")
    public static let searchFirst = SettingKey(["search", "first-folders"], [String](), .paths,
                                               help: "Folders whose files rank first, with the home folders'.")
    public static let searchExcluded = SettingKey(["search", "excluded-folders"], [String](), .paths,
                                                  help: "Folders whose files search leaves out.")
    public static let pluginOrder = SettingKey(["search", "plugin-order"], [String](), .strings,
                                               help: "The plugins' sections in search, by plugin id; one not named follows, in the order it was installed.")

    // MARK: Clipboard
    public static let clipboardHistory = SettingKey(["clipboard", "history"], false, .toggle,
                                                    help: "Dock2 keeps what you copy.")
    public static let clipboardRetentionDays = SettingKey(["clipboard", "retention-days"], 30, .integer(atLeast: 1, unit: "days"),
                                                          help: "How long a copy is kept.")
    public static let clipboardIgnored = SettingKey(["clipboard", "ignored-apps"], ClipboardPolicy.ignoredByDefault, .strings,
                                                    help: "Apps whose copies are never kept, by bundle identifier.")
    public static let clipboardShortcut = SettingKey(["clipboard", "shortcut"], Shortcut.none, .shortcut(takesSpotlight: false),
                                                     help: "Opens Clipboard History from anywhere, and closes it again.")
    public static let clipboardPastes = SettingKey(["clipboard", "paste-on-return"], true, .toggle,
                                                   help: "↩ on an entry pastes it; off, it copies it.")
    /// The system's request for Accessibility has been made, at the first paste.
    public static let askedToPaste = SettingKey(machine: "askedToPaste", false)

    // MARK: Plugins
    /// The plugin choices in a legacy `plugins.json` have been carried into the config file.
    public static let pluginChoicesImported = SettingKey(machine: "pluginChoicesImported", false)

    // MARK: Files
    /// What the user chose to let dock2 see; macOS's grant is per Mac, so the choice is too.
    public static let fileAccess = SettingKey(machine: "fileAccess", FileAccessChoice.notAsked)
    /// dock2 has reached for the local network, which raises macOS's prompt until it is answered: Settings
    /// reads Local Network only after.
    public static let askedLocalNetwork = SettingKey(machine: "askedLocalNetwork", false)
    public static let filesShortcut = SettingKey(["files", "shortcut"], Shortcut.none, .shortcut(takesSpotlight: false),
                                                 help: "Opens Files from anywhere, and closes it again.")
    /// The `fileViewer` takeover.
    public static let showInFinderTakeover = SettingKey(["files", "show-in-finder-opens-files"], true, .toggle,
                                                        help: "\"Show in Finder\", from any app, opens Files instead.")
    public static let foldersFirst = SettingKey(["files", "folders-first"], false, .toggle,
                                                help: "Folders sort before files, as Finder's \"Keep folders on top\" does.")
    public static let showHiddenFiles = SettingKey(["files", "show-hidden"], false, .toggle,
                                                   help: "Hidden files show in Files and its search; ⇧⌘. turns it over.")
    public static let previewColumn = SettingKey(["files", "preview-column"], true, .toggle,
                                                 help: "Files previews the selection in a column of its own.")
    /// The size the person dragged Files to, over its bar: a size for this Mac's display, so this Mac's.
    public static let filesSize = SettingKey(machine: "filesSize", ScreenSize(PanelMetrics.filesSize))
}

/// A screen's size on the panel, the panel's width by the height of all of it, in whole points: "960x520".
public struct ScreenSize: Equatable, Sendable, LosslessStringConvertible {
    public var width: Int
    public var height: Int

    public init(_ size: CGSize) {
        width = Int(size.width.rounded())
        height = Int(size.height.rounded())
    }

    public init?(_ description: String) {
        let parts = description.split(separator: "x").compactMap { Int($0) }
        guard parts.count == 2, parts.allSatisfy({ $0 > 0 }) else { return nil }
        width = parts[0]
        height = parts[1]
    }

    public var description: String { "\(width)x\(height)" }
    public var size: CGSize { CGSize(width: width, height: height) }
}

// MARK: - Values

/// The file access the user chose; whether macOS granted it is macOS's to say.
public enum FileAccessChoice: String, Sendable, Codable {
    case notAsked, fullDisk, folders, declined
}

/// A global shortcut: Spotlight's ⌘space taken over, a chord of the user's, or none.
public enum Shortcut: Sendable, Hashable, Codable {
    case commandSpace
    case chord(KeyChord)
    case none
}

/// A key and its modifiers, as Carbon's hot keys name them: a virtual key code and Carbon modifier bits.
public struct KeyChord: Sendable, Hashable, Codable {
    public var keyCode: UInt32
    public var modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// A stored chord may mark ⌃ with bit 13, Carbon's right shift, which macOS never reports; it reads as ⌃.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = try container.decode(UInt32.self, forKey: .keyCode)
        let stored = try container.decode(UInt32.self, forKey: .modifiers)
        modifiers = stored & Self.storedControl == 0 ? stored : stored & ~Self.storedControl | Self.control
    }

    /// Carbon's modifier bits.
    public static let command: UInt32 = 1 << 8
    public static let shift: UInt32 = 1 << 9
    public static let option: UInt32 = 1 << 11
    public static let control: UInt32 = 1 << 12
    private static let storedControl: UInt32 = 1 << 13

    /// The space bar's virtual key code.
    public static let space: UInt32 = 49
}
