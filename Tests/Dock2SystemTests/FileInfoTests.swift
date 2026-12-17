@testable import Dock2System
import Foundation
import Testing

/// Against a folder of their own in the temporary directory.
@MainActor
@Suite struct FileInfoTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("dock2-info-\(UUID().uuidString)", isDirectory: true)

    init() throws {
        let files = FileManager.default
        try files.createDirectory(at: root.appendingPathComponent("folder/inner"), withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: root.appendingPathComponent("folder/a.txt"))
        try Data("abc".utf8).write(to: root.appendingPathComponent("folder/inner/b.txt"))
        try Data("xy".utf8).write(to: root.appendingPathComponent("folder/.hidden"))
        try files.createSymbolicLink(at: root.appendingPathComponent("folder/link"), withDestinationURL: root.appendingPathComponent("folder/a.txt"))
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Hidden items and links count, as Finder counts them; a link's size is its own, not what it leads to.
    @Test func aWalkCountsEverythingInside() {
        defer { cleanUp() }
        let total = SizeWalk.walk([root.appendingPathComponent("folder")], closed: { _ in false })
        #expect(total.done && !total.partial)
        #expect(total.items == 5)
        #expect(total.bytes >= 10 && total.onDisk >= total.bytes)
    }

    /// A folder closed to dock2 is counted, and nothing in it is looked at.
    @Test func aWalkPassesOverWhatIsClosed() {
        defer { cleanUp() }
        let inner = root.appendingPathComponent("folder/inner")
        let total = SizeWalk.walk([root.appendingPathComponent("folder")], closed: { $0.lastPathComponent == inner.lastPathComponent })
        #expect(total.partial && total.items == 4)
        let alone = SizeWalk.walk([inner], closed: { _ in true })
        #expect(alone.partial && alone.items == 0 && alone.bytes == 0)
    }

    /// Several items count themselves as well as what they hold.
    @Test func severalItemsCountThemselves() {
        defer { cleanUp() }
        let total = SizeWalk.walk([root.appendingPathComponent("folder/a.txt"), root.appendingPathComponent("folder/inner")], closed: { _ in false })
        #expect(total.items == 3 && total.bytes == 8)
        let several = FileInfo.several([root.appendingPathComponent("folder/a.txt"), root.appendingPathComponent("folder/inner")])
        #expect(several.name == "2 items" && several.walks)
        #expect(several.sections[0].rows.map(\.label) == ["Size", "Where"])
    }

    @Test func aFileSaysWhereItIsAndWhoMayUseIt() throws {
        defer { cleanUp() }
        let file = root.appendingPathComponent("folder/a.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        let info = try #require(FileInfo.read(file))
        #expect(info.name == "a.txt" && !info.walks && info.size?.bytes == 5 && info.size?.done == true)
        let general = info.sections[0].rows
        #expect(general.first == FileInfo.Row(size: "Size"))
        #expect(general.contains(FileInfo.Row("Where", (file.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)))
        let sharing = try #require(info.sections.last)
        #expect(sharing.title == "Sharing & Permissions")
        #expect(sharing.rows.map(\.value) == [.text("You can read and write"), .text("Read & Write"), .text("Read only"), .text("No Access")])
        #expect(sharing.rows[1].label.hasSuffix("(Me)") && sharing.rows[3].label == "everyone")
    }

    @Test func aLinkSaysWhereItLeads() throws {
        defer { cleanUp() }
        let info = try #require(FileInfo.read(root.appendingPathComponent("folder/link")))
        let original = info.sections[0].rows.first { $0.label == "Original" }
        #expect(original?.value == .text((root.appendingPathComponent("folder/a.txt").path as NSString).abbreviatingWithTildeInPath))
    }

    @Test func aFolderIsWalked() throws {
        defer { cleanUp() }
        let info = try #require(FileInfo.read(root.appendingPathComponent("folder")))
        #expect(info.walks && info.size == nil)
    }
}
