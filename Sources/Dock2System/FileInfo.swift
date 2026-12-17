import AppKit
import CoreServices
import Dock2Core

/// What Finder's Get Info shows of an item, read without changing it: its kind and size, where it is, its dates,
/// what Spotlight knows of it, and who may read and write it.
public struct FileInfo: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public enum Value: Sendable, Equatable {
            case text(String)
            /// The size, which a folder's walk fills in (`SizeWalk`).
            case size
        }

        /// Empty for a line of its own.
        public var label: String
        public var value: Value

        init(_ label: String, _ text: String) {
            self.label = label
            value = .text(text)
        }

        init(size label: String) {
            self.label = label
            value = .size
        }
    }

    public struct Section: Sendable, Equatable {
        public var title: String?
        public var rows: [Row]
    }

    public var url: URL
    public var name: String
    /// "Folder", "PNG image"; empty for several.
    public var kind: String
    public var sections: [Section]
    /// A file's own size; nil for what a walk adds up, and for a disk, whose size is its capacity.
    public var size: SizeWalk.Total?
    /// A folder or a package, added up by a walk.
    public var walks: Bool

    /// Off the main thread: Spotlight's attributes, and a disk's, may take a while.
    public static func read(_ url: URL) -> FileInfo? {
        let keys: Set<URLResourceKey> = [
            .localizedNameKey, .localizedTypeDescriptionKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isAliasFileKey,
            .isVolumeKey, .creationDateKey, .contentModificationDateKey, .totalFileSizeKey, .fileSizeKey, .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey, .isUserImmutableKey, .tagNamesKey, .isReadableKey, .isWritableKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        let isVolume = values.isVolume == true
        let walks = values.isDirectory == true && !isVolume && values.isSymbolicLink != true
        let spotlight = MDItemCreateWithURL(nil, url as CFURL)
        func attribute<T>(_ name: CFString, as _: T.Type = T.self) -> T? {
            spotlight.flatMap { MDItemCopyAttribute($0, name) as? T }
        }

        var general: [Row] = []
        if !isVolume { general.append(Row(size: "Size")) }
        general.append(Row("Where", (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath))
        if values.isSymbolicLink == true || values.isAliasFile == true, let original = original(of: url, link: values.isSymbolicLink == true) {
            general.append(Row("Original", (original as NSString).abbreviatingWithTildeInPath))
        }
        if let created = values.creationDate { general.append(Row("Created", long(created))) }
        if let modified = values.contentModificationDate { general.append(Row("Modified", long(modified))) }
        if values.isPackage == true, let version = version(of: url) { general.append(Row("Version", version)) }
        if isVolume { general += volume(url) }
        if !walks, !isVolume, let app = NSWorkspace.shared.urlForApplication(toOpen: url),
           app.standardizedFileURL != url.resolvingSymlinksInPath().standardizedFileURL {
            general.append(Row("Opens with", AppCatalog.name(of: app)))
        }
        if let tags = values.tagNames, !tags.isEmpty { general.append(Row("Tags", tags.joined(separator: ", "))) }
        if let comment: String = attribute(kMDItemFinderComment), !comment.isEmpty { general.append(Row("Comments", comment)) }
        if values.isUserImmutable == true { general.append(Row("Locked", "Yes")) }

        var more: [Row] = []
        if let used: Date = attribute(kMDItemLastUsedDate) { more.append(Row("Last opened", long(used))) }
        if let width: Int = attribute(kMDItemPixelWidth), let height: Int = attribute(kMDItemPixelHeight) {
            more.append(Row("Dimensions", "\(width) × \(height)"))
        }
        if let space: String = attribute(kMDItemColorSpace) { more.append(Row("Color space", space)) }
        if let profile: String = attribute(kMDItemProfileName) { more.append(Row("Color profile", profile)) }
        if let seconds: Double = attribute(kMDItemDurationSeconds), seconds > 0 { more.append(Row("Duration", FileInfoText.duration(seconds))) }
        if let codecs: [String] = attribute(kMDItemCodecs), !codecs.isEmpty { more.append(Row("Codecs", codecs.joined(separator: ", "))) }
        if let pages: Int = attribute(kMDItemNumberOfPages) { more.append(Row("Pages", "\(pages)")) }
        if let authors: [String] = attribute(kMDItemAuthors), !authors.isEmpty { more.append(Row("Authors", authors.joined(separator: ", "))) }
        let device = [attribute(kMDItemAcquisitionMake, as: String.self), attribute(kMDItemAcquisitionModel, as: String.self)].compactMap { $0 }
        if !device.isEmpty { more.append(Row("Device", device.joined(separator: " "))) }
        // Said only where it differs from Created as they are shown, to the minute.
        if let made: Date = attribute(kMDItemContentCreationDate), long(made) != values.creationDate.map(long) {
            more.append(Row("Content created", long(made)))
        }
        if let sources: [String] = attribute(kMDItemWhereFroms), !sources.isEmpty { more.append(Row("Where from", sources.joined(separator: "\n"))) }

        var sections = [Section(title: nil, rows: general)]
        if !more.isEmpty { sections.append(Section(title: "More Info", rows: more)) }
        sections.append(Section(title: "Sharing & Permissions", rows: permissions(url, read: values.isReadable == true, write: values.isWritable == true)))

        var size: SizeWalk.Total?
        if !walks, !isVolume {
            let bytes = Int64(values.totalFileSize ?? values.fileSize ?? 0)
            size = SizeWalk.Total(bytes: bytes, onDisk: Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0), items: 0, done: true)
        }
        return FileInfo(url: url, name: values.localizedName ?? url.lastPathComponent, kind: values.localizedTypeDescription ?? "Item",
                        sections: sections, size: size, walks: walks)
    }

    /// Several items together: how many, what they add up to, and where they are when they are all in one folder.
    public static func several(_ urls: [URL]) -> FileInfo {
        let folders = Set(urls.map(\.parentFolder))
        var rows = [Row(size: "Size")]
        if folders.count == 1, let folder = folders.first { rows.append(Row("Where", (folder.path as NSString).abbreviatingWithTildeInPath)) }
        return FileInfo(url: urls[0], name: "\(urls.count) items", kind: "", sections: [Section(title: nil, rows: rows)],
                        size: nil, walks: true)
    }

    /// Where a link or an alias leads, read from it alone: an alias's bookmark resolved would mount what it is on.
    private static func original(of url: URL, link: Bool) -> String? {
        if link {
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) else { return nil }
            return target.hasPrefix("/") ? target : url.deletingLastPathComponent().appendingPathComponent(target).standardizedFileURL.path
        }
        guard let data = try? URL.bookmarkData(withContentsOf: url) else { return nil }
        return URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: data)?.path
    }

    private static func version(of url: URL) -> String? {
        guard let info = Bundle(url: url)?.infoDictionary else { return nil }
        let short = info["CFBundleShortVersionString"] as? String, build = info["CFBundleVersion"] as? String
        switch (short, build) {
        case (let short?, let build?) where build != short: return "\(short) (\(build))"
        case (let short?, _): return short
        case (nil, let build?): return build
        case (nil, nil): return nil
        }
    }

    private static func volume(_ url: URL) -> [Row] {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
                                         .volumeLocalizedFormatDescriptionKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return [] }
        var rows: [Row] = []
        let total = values.volumeTotalCapacity.map(Int64.init)
        let available = values.volumeAvailableCapacityForImportantUsage ?? values.volumeAvailableCapacity.map(Int64.init)
        let bytes: (Int64) -> String = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        if let total { rows.append(Row("Capacity", bytes(total))) }
        if let available { rows.append(Row("Available", bytes(available))) }
        if let total, let available { rows.append(Row("Used", bytes(max(0, total - available)))) }
        if let format = values.volumeLocalizedFormatDescription { rows.append(Row("Format", format)) }
        return rows
    }

    /// The owner, marked "(Me)" when it is this user, the group and everyone, each with what the mode gives them.
    private static func permissions(_ url: URL, read: Bool, write: Bool) -> [Row] {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return [Row("", FileInfoText.you(read: read, write: write))] }
        let owner = getpwuid(info.st_uid).map { String(cString: $0.pointee.pw_name) } ?? "\(info.st_uid)"
        let group = getgrgid(info.st_gid).map { String(cString: $0.pointee.gr_name) } ?? "\(info.st_gid)"
        let mode = UInt16(info.st_mode)
        return [
            Row("", FileInfoText.you(read: read, write: write)),
            Row(info.st_uid == getuid() ? "\(owner) (Me)" : owner, FileInfoText.access(mode, of: .owner)),
            Row(group, FileInfoText.access(mode, of: .group)),
            Row("everyone", FileInfoText.access(mode, of: .everyone)),
        ]
    }

    private static func long(_ date: Date) -> String {
        date.formatted(date: .complete, time: .shortened)
    }
}

/// What items hold, added up off the main thread: bytes, what they take on disk, and how many items are inside,
/// hidden ones and what packages hold included, as Finder counts them. Links are counted, not followed.
public final class SizeWalk: Sendable {
    public struct Total: Sendable, Equatable {
        public var bytes: Int64 = 0
        public var onDisk: Int64 = 0
        public var items = 0
        /// Folders closed to dock2 were passed over, not counted.
        public var partial = false
        public var done = false
    }

    private let cancelled = Box(false)

    /// `update` hears the running total on the main queue, four times a second at most, and once more when done.
    /// What `closed` says is closed is passed over: looking in it would raise macOS's prompt.
    public init(_ roots: [URL], closed: @escaping @Sendable (URL) -> Bool, update: @escaping @MainActor @Sendable (Total) -> Void) {
        let cancelled = self.cancelled
        DispatchQueue.global(qos: .userInitiated).async {
            let total = Self.walk(roots, closed: closed, isCancelled: { cancelled.value }) { running in
                DispatchQueue.main.async { MainActor.assumeIsolated { if !cancelled.value { update(running) } } }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { if !cancelled.value { update(total) } } }
        }
    }

    public func cancel() {
        cancelled.value = true
    }

    /// Several roots count themselves too; one counts only what is inside it.
    static func walk(_ roots: [URL], closed: (URL) -> Bool, isCancelled: () -> Bool = { false }, report: (Total) -> Void = { _ in }) -> Total {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileSizeKey, .fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        var total = Total()
        var reported = Date()
        func add(_ url: URL, values: URLResourceValues?) {
            total.bytes += Int64(values?.totalFileSize ?? values?.fileSize ?? 0)
            total.onDisk += Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        for root in roots {
            let values = try? root.resourceValues(forKeys: Set(keys))
            if roots.count > 1 { total.items += 1 }
            guard values?.isDirectory == true, values?.isSymbolicLink != true else {
                add(root, values: values)
                continue
            }
            if closed(root) {
                total.partial = true
                continue
            }
            let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
            while let url = walker?.nextObject() as? URL {
                if isCancelled() { return total }
                let values = try? url.resourceValues(forKeys: Set(keys))
                total.items += 1
                if values?.isDirectory == true, values?.isSymbolicLink != true, closed(url) {
                    walker?.skipDescendants()
                    total.partial = true
                }
                add(url, values: values)
                if Date().timeIntervalSince(reported) > 0.25 {
                    reported = Date()
                    report(total)
                }
            }
        }
        total.done = true
        return total
    }
}
