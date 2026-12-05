import AppKit
import Core
import SwiftUI
import Testing
@testable import UI

/// Hosts the real SwiftUI window content offscreen and checks layout and focus.
/// Set `DUALPANE_RENDER_PNG=/path/out.png` to also save a picture of it for visual review.
@MainActor
struct DualPaneLayoutTests {
    @Test func columnsFitPaneWidthAndActivePaneHasFocus() async throws {
        let provider = ScriptedProvider()
        for dir in ["Applications", "Documents", "Projects"] {
            try await provider.makeFolder("/\(dir)")
        }
        for (name, size) in [("notes.md", 2048), ("photo.jpg", 3_400_000), ("file2.txt", 10), ("file10.txt", 12)] {
            try await provider.makeFile("/\(name)", size: size)
        }
        let model = try DualPaneViewModel(
            left: PaneViewModel(provider: provider, path: .root),
            right: PaneViewModel(provider: provider, path: VFSPath("/missing"))
        )
        let window = Self.makeWindow(model)
        model.start()
        await model.left.settle()
        await model.right.settle()
        try await Task.sleep(for: .milliseconds(200)) // let SwiftUI apply the snapshots
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()

        let tables = Self.tables(in: content)
        #expect(tables.count == 2)
        for table in tables {
            let visibleWidth = try #require(table.enclosingScrollView?.contentView.bounds.width)
            let contentWidth = table.rect(ofColumn: table.numberOfColumns - 1).maxX
            #expect(contentWidth <= visibleWidth + 0.5, "last column clipped: \(contentWidth) > \(visibleWidth)")
        }
        #expect(tables.first?.numberOfRows == 7)
        #expect(window.firstResponder === tables.first, "the left (active) pane owns the keyboard")

        // A second tab swaps in a new table that must take over the keyboard.
        model.perform(.newTab, from: .left)
        try model.left.navigate(to: VFSPath("/Documents"))
        await model.left.settle()
        try await Task.sleep(for: .milliseconds(200))
        content.layoutSubtreeIfNeeded()
        let tabTables = Self.tables(in: content)
        #expect(tabTables.count == 2)
        #expect(tabTables.first !== tables.first)
        #expect(window.firstResponder === tabTables.first, "the new tab's table owns the keyboard")

        if let output = ProcessInfo.processInfo.environment["DUALPANE_RENDER_PNG"] {
            let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output))
        }
    }

    private static func makeWindow(_ model: DualPaneViewModel) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 420),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(
            rootView: DualPaneView(model: model)
                .frame(width: 1200, height: 420)
                .background(Color(nsColor: .windowBackgroundColor))
        )
        return window
    }

    /// The file tables only; the sidebar's `List` is an `NSTableView` too.
    private static func tables(in view: NSView) -> [NSTableView] {
        (view as? PaneNSTableView).map { [$0] } ?? view.subviews.flatMap(tables(in:))
    }
}
