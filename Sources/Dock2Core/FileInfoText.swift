import Foundation

/// What Get Info says of an item, in Finder's words.
public enum FileInfoText {
    /// "12,345 bytes (16 KB on disk) for 3 items". `items` is said for a folder, or for several, and `partial` for a total
    /// that left out what dock2 can't see. The sizes are `ByteCountFormatter`'s, as Finder's are: "KB", where the format
    /// style says "kB".
    public static func size(bytes: Int64, onDisk: Int64, items: Int? = nil, partial: Bool = false, locale: Locale = .current) -> String {
        let disk = onDisk == 0 ? "Zero bytes" : ByteCountFormatter.string(fromByteCount: onDisk, countStyle: .file)
        var text = bytes == 0 ? "Zero bytes" : "\(bytes.formatted(.number.locale(locale))) bytes (\(disk) on disk)"
        if let items { text += items == 1 ? " for 1 item" : " for \(items.formatted(.number.locale(locale))) items" }
        return partial ? "At least " + text.prefix(1).lowercased() + text.dropFirst() : text
    }

    /// One of owner, group and everyone's privileges, from a mode's bits for it: its read and write bits.
    public static func access(_ mode: UInt16, of who: Who) -> String {
        let bits = (mode >> who.rawValue) & 0o7
        switch (bits & 0o4 != 0, bits & 0o2 != 0) {
        case (true, true): return "Read & Write"
        case (true, false): return "Read only"
        case (false, true): return "Write only (Drop Box)"
        case (false, false): return "No Access"
        }
    }

    public enum Who: UInt16 {
        case owner = 6, group = 3, everyone = 0
    }

    /// The line above the privileges: what this user may do, which ACLs and being root can make differ from them.
    public static func you(read: Bool, write: Bool) -> String {
        switch (read, write) {
        case (true, true): "You can read and write"
        case (true, false): "You can only read"
        case (false, true): "You can only write (Drop Box)"
        case (false, false): "You have no access"
        }
    }

    /// "1:05", "1:02:03".
    public static func duration(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
