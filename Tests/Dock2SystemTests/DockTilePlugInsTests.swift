import AppKit
import Dock2Core
@testable import Dock2System
import Testing

/// `dock2-tile` hosting the fixture app's plug-in (`Fixtures/tile.m`), both built by `make test`.
@MainActor
@Suite struct DockTilePlugInsTests {
    private static let built = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".build")
    private let app = AppRef(bundleIdentifier: "test.tile", path: "")
    private let plugIn = built.appendingPathComponent("fixtures/Tile.app/Contents/PlugIns/Tile.docktileplugin")

    /// For what stays so once it is. The fixture's picture does not: it is up for half a second, less than a busy
    /// main actor may take between two looks, so a test hears of it by `onChange`.
    private func wait(at location: SourceLocation = #_sourceLocation, until done: () -> Bool) async throws {
        let deadline = Date() + 10
        while !done(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(done(), "not so after 10 s", sourceLocation: location)
    }

    @Test func anAppDrawsItsTileAndTakesItBack() async throws {
        let plugIns = DockTilePlugIns(helpers: Self.built.appendingPathComponent("helpers"))
        var drawn: [[UInt8]?] = []
        plugIns.onChange = { [unowned plugIns] app in drawn.append(plugIns.picture(of: app).map(Self.middle)) }
        plugIns.run(for: [(app, plugIn, "1")])
        try await wait { drawn.count == 2 }
        #expect(drawn == [[255, 0, 0, 255], nil] && plugIns.picture(of: app) == nil)
    }

    /// The picture's middle pixel as a tile shows it, its colours converted: in sRGB, the fixture's red.
    private static func middle(_ image: NSImage) -> [UInt8] {
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(x: -2, y: -2, width: 5, height: 5))
        NSGraphicsContext.restoreGraphicsState()
        return pixel
    }

    @Test func theLastPictureOutlivesTheTile() async throws {
        let plugIns = DockTilePlugIns(helpers: Self.built.appendingPathComponent("helpers"))
        var changes = 0
        plugIns.onChange = { [unowned plugIns] _ in
            changes += 1
            plugIns.run(for: [])
        }
        plugIns.run(for: [(app, plugIn, "1")])
        try await wait { changes > 0 }
        try await Task.sleep(for: .seconds(1))
        #expect(changes == 1 && plugIns.picture(of: app) != nil)
    }

    @Test func aHelperGrownTooLargeIsSaidOnceAnHour() async throws {
        let plugIns = DockTilePlugIns(helpers: Self.built.appendingPathComponent("helpers"))
        var said: [Int] = []
        plugIns.onHeavy = { said.append($1) }
        var drew = false
        plugIns.onChange = { _ in drew = true }
        plugIns.run(for: [(app, plugIn, "1")])
        try await wait { drew }
        let now = Date()
        plugIns.checkMemory(now: now)
        #expect(said.isEmpty)
        // Not for being so once, as it launches.
        plugIns.checkMemory(over: 1 << 20, now: now)
        #expect(said.isEmpty)
        for minutes in [1, 2, 60, 61, 62] { plugIns.checkMemory(over: 1 << 20, now: now + Double(minutes) * 60) }
        #expect(said.count == 2 && said.allSatisfy { $0 > 1 << 20 && $0 < DockTilePlugIns.mostMemory })
    }

    @Test func anAppsPlugInIsFoundWhereItKeepsIt() {
        func found(_ app: String) -> String? {
            DockTilePlugIns.plugIn(of: URL(fileURLWithPath: "/System/Applications/\(app).app"))?.deletingLastPathComponent().lastPathComponent
        }
        #expect(DockTilePlugIns.plugIn(of: Self.built.appendingPathComponent("fixtures/Tile.app"))?.path == plugIn.path)
        #expect(found("Clock") == "PlugIns" && found("Calendar") == "Resources")
        #expect(found("Calculator") == nil && found("Shortcuts") == nil)
    }
}
