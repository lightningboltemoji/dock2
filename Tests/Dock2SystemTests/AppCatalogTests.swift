import Dock2Core
@testable import Dock2System
import Foundation
import Testing

private func makeApp(_ path: URL, id: String, name: String, display: String? = nil, build: String = "1") throws {
    let contents = path.appendingPathComponent("Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    var info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundlePackageType": "APPL", "CFBundleVersion": build]
    info["CFBundleDisplayName"] = display
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        .write(to: contents.appendingPathComponent("Info.plist"))
}

/// A folder of the test's own, as its real path: the temporary folder is itself behind a link.
private func makeFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dock2-apps-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

/// As Finder's Make Alias writes one.
private func makeAlias(at alias: URL, to target: URL) throws {
    let data = try target.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
    try URL.writeBookmarkData(data, to: alias)
}

@Suite struct AppCatalogTests {
    @Test func scanFindsAppsInVendorFoldersButNotHelpersInsideApps() throws {
        let root = try makeFolder()
        try makeApp(root.appendingPathComponent("Editor.app"), id: "test.editor", name: "Editor")
        try makeApp(root.appendingPathComponent("Editor.app/Contents/Helpers/Editor Helper.app"), id: "test.helper", name: "Helper")
        try makeApp(root.appendingPathComponent("Vendor/Suite/Tool.app"), id: "test.tool", name: "ToolBundleName")
        let apps = AppCatalog.scan([root])
        let ids = Set(apps.compactMap(\.ref.bundleIdentifier))
        #expect(ids.isSuperset(of: ["test.editor", "test.tool", "com.apple.finder"]))
        #expect(!ids.contains("test.helper"))
        #expect(apps.first { $0.ref.bundleIdentifier == "test.tool" }?.names == ["ToolBundleName", "Tool"])
    }

    /// Its display name, else its bundle name, else its file's: as macOS names it running, and not as the Dock does.
    @Test func anAppIsCalledWhatItCallsItself() throws {
        let root = try makeFolder()
        let both = root.appendingPathComponent("Biko.app"), one = root.appendingPathComponent("IDE Community.app")
        let none = root.appendingPathComponent("Plain.app")
        try makeApp(both, id: "test.both", name: "biko-bundle", display: "bikō")
        try makeApp(one, id: "test.one", name: "IDE")
        try makeApp(none, id: "test.none", name: "")
        #expect([both, one, none].map(AppCatalog.name(of:)) == ["bikō", "IDE", "Plain"])
        // Found by any of them.
        #expect(AppCatalog.app(at: both)?.names == ["bikō", "Biko", "biko-bundle"])
    }

    @Test func scanFindsAppsByTheirLinks() throws {
        let root = try makeFolder(), hidden = try makeFolder()
        let first = hidden.appendingPathComponent("1/First.app"), second = hidden.appendingPathComponent("1/Second.app")
        try makeApp(first, id: "test.first", name: "First")
        try makeApp(second, id: "test.second", name: "Second")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("First.app"), withDestinationURL: first)
        try makeAlias(at: root.appendingPathComponent("Second"), to: second)
        try makeAlias(at: root.appendingPathComponent("Folder"), to: hidden)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Gone.app"), withDestinationURL: hidden.appendingPathComponent("Gone.app"))
        let apps = AppCatalog.scan([root]).filter { $0.ref != .finder }
        #expect(Set(apps.map(\.ref.bundleIdentifier)) == ["test.first", "test.second"])
        #expect(apps.allSatisfy { $0.link?.deletingLastPathComponent().lastPathComponent == root.lastPathComponent })
        #expect(apps.allSatisfy { $0.url.path.contains(hidden.lastPathComponent) })
    }
}

/// An app that keeps its versions in a folder of its own, and one link to the version it is at.
@MainActor
@Suite struct AppLinkTests {
    @Test(arguments: [true, false]) func aPinnedLinkIsTheAppItLeadsToAndFollowsIt(symlink: Bool) throws {
        let folder = try makeFolder(), id = "test.link.\(UUID().uuidString)"
        let versions = ["1", "2"].map { folder.appendingPathComponent("\($0)/Example.app") }
        for (index, version) in versions.enumerated() { try makeApp(version, id: id, name: "Example", build: "\(index + 1)") }
        let link = folder.appendingPathComponent(symlink ? "Example.app" : "Example")
        func point(to version: URL) throws {
            try? FileManager.default.removeItem(at: link)
            if symlink { try FileManager.default.createSymbolicLink(at: link, withDestinationURL: version) } else { try makeAlias(at: link, to: version) }
        }
        func path(_ url: URL?) -> String? { url?.resolvingSymlinksInPath().path }
        try point(to: versions[1])

        let directory = AppDirectory()
        // As the settings file lists it, it is the app running: one tile, lit.
        let pinned = directory.resolve(AppRef(bundleIdentifier: nil, path: link.path, isByPath: true))
        let running = AppRef(bundleIdentifier: id, path: versions[1].path)
        #expect(pinned == running && pinned.isByPath && pinned.path == link.path)
        #expect(path(directory.locate(pinned)) == path(versions[1]) && directory.entry(running)?.version == "2")
        // Dropped from Finder, the link itself is kept.
        #expect(AppLink.app(at: link).map { $0.isByPath && $0.path == link.path && $0 == running } == true)

        // Back a version: LaunchServices would still open the newer.
        try point(to: versions[0])
        #expect(path(directory.locate(pinned)) == path(versions[0]))
        // Asked for by its identifier alone, too.
        #expect(path(directory.locate(AppRef(bundleIdentifier: id, path: ""))) == path(versions[0]))
        #expect(directory.forgetChanged([try #require(AppCatalog.app(at: link))]) && directory.entry(pinned)?.version == "1")
    }

    /// An app pinned by its identifier is the copy a link in the application folders leads to.
    @Test func theCatalogsLinkIsFollowed() throws {
        let folder = try makeFolder(), id = "test.link.\(UUID().uuidString)"
        let older = folder.appendingPathComponent("1/Example.app"), link = folder.appendingPathComponent("Example.app")
        try makeApp(older, id: id, name: "Example", build: "1")
        try makeApp(folder.appendingPathComponent("2/Example.app"), id: id, name: "Example", build: "2")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: older)
        let directory = AppDirectory()
        directory.forgetChanged([try #require(AppCatalog.app(at: link))])
        #expect(directory.entry(AppRef(bundleIdentifier: id, path: ""))?.version == "1")
    }

    @Test func onlyAnAppOrALinkToOneIsDroppedAsAnApp() throws {
        let folder = try makeFolder()
        let alias = folder.appendingPathComponent("Documents"), broken = folder.appendingPathComponent("Broken.app")
        try makeAlias(at: alias, to: folder)
        try FileManager.default.createSymbolicLink(at: broken, withDestinationURL: folder.appendingPathComponent("Nothing.app"))
        #expect([folder, alias, broken].allSatisfy { AppLink.app(at: $0) == nil })
        // Safari's link in Applications is the system's, and never moves: the app is pinned as any other.
        let safari = URL(fileURLWithPath: "/Applications/Safari.app")
        if AppLink.isLink(safari) { #expect(AppLink.app(at: safari).map { !$0.isByPath && $0.bundleIdentifier == "com.apple.Safari" } == true) }
    }

    /// As the Dock writes them, read off macOS 27.2: an alias gets an identifier it made up, and a symlink none.
    @Test func theSystemDocksLinksAreCopiedByPath() {
        func tile(_ data: [String: PlistValue], _ url: String) -> PlistValue {
            .dictionary(["tile-data": .dictionary(data.merging(["file-data": .dictionary(["_CFURLString": .string(url)])]) { $1 })])
        }
        let tiles = [tile(["bundle-identifier": .string("com.apple.mail")], "file:///System/Applications/Mail.app/"),
                     tile(["bundle-identifier": .string(":no-bundle:1296122707")], "file:///Applications/Probe/Xyz"),
                     tile([:], "/Applications/Probe/Abc.app")]
        let pinned = SystemDockSettings.read { $0 == "persistent-apps" ? .array(tiles) : nil }.pinned
        #expect(pinned.map(\.isByPath) == [false, true, true])
        #expect(pinned.map(\.bundleIdentifier) == ["com.apple.mail", nil, nil])
        #expect(pinned.map(\.path) == ["/System/Applications/Mail.app", "/Applications/Probe/Xyz", "/Applications/Probe/Abc.app"])
    }
}

@MainActor
@Suite struct AppDirectoryTests {
    @Test func anAppTheCatalogFindsElsewhereIsLookedUpAgain() throws {
        let directory = AppDirectory()
        let calculator = AppRef(bundleIdentifier: "com.apple.calculator", path: "/System/Applications/Calculator.app")
        let found = try #require(directory.entry(calculator))
        let same = AppCatalog.App(ref: calculator, url: found.url, names: ["Calculator"], version: found.version)
        #expect(found.version != nil && !directory.forgetChanged([same]))
        let updated = AppCatalog.App(ref: calculator, url: found.url, names: ["Calculator"], version: "999")
        #expect(directory.forgetChanged([updated]))
        _ = directory.entry(calculator)
        let moved = AppCatalog.App(ref: calculator, url: URL(fileURLWithPath: "/Applications/Calculator.app"), names: ["Calculator"],
                                   version: found.version)
        #expect(directory.forgetChanged([moved]))
    }

    @Test func anAppRunningFromElsewhereIsLookedUpAgain() throws {
        let directory = AppDirectory()
        let calculator = AppRef(bundleIdentifier: "com.apple.calculator", path: "/System/Applications/Calculator.app")
        let found = try #require(directory.entry(calculator))
        func running(at path: String) -> RunningApps.App {
            RunningApps.App(ref: AppRef(bundleIdentifier: "com.apple.calculator", path: path), pid: 1, isFinishedLaunching: true)
        }
        #expect(!directory.forgetMoved([running(at: found.url.path)]))
        #expect(directory.forgetMoved([running(at: "/opt/homebrew/Cellar/calculator/2/Calculator.app")]))
        #expect(!directory.forgetMoved([running(at: "/opt/homebrew/Cellar/calculator/2/Calculator.app")]))
    }
}
