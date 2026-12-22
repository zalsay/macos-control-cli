import AppKit
import SwiftUI
import XCTest
@testable import Safarier

@MainActor
final class EmbeddedBrowserTabBarTests: XCTestCase {
    func testChromeTabShapeGeometry() {
        XCTAssertTrue(ChromeTabShape().path(in: .zero).isEmpty)

        let rect = CGRect(x: 0, y: 0, width: 100, height: 29)
        let path = ChromeTabShape(topRadius: 8, bottomRadius: 8).path(in: rect)
        let bounds = path.boundingRect
        XCTAssertEqual(bounds.origin.x, 0, accuracy: 1e-3)
        XCTAssertEqual(bounds.origin.y, 0, accuracy: 1e-3)
        XCTAssertEqual(bounds.width, 100, accuracy: 1e-3)
        XCTAssertEqual(bounds.height, 29, accuracy: 1e-3)

        // Top convex corners exclude outer corner pixels and include interior top edge.
        XCTAssertFalse(path.contains(CGPoint(x: 9, y: 1)))
        XCTAssertFalse(path.contains(CGPoint(x: 91, y: 1)))
        XCTAssertTrue(path.contains(CGPoint(x: 20, y: 1)))
        XCTAssertTrue(path.contains(CGPoint(x: 80, y: 1)))

        // Bottom concave corners exclude the concave notches and include flared bottom feet.
        XCTAssertFalse(path.contains(CGPoint(x: 2, y: 23)))
        XCTAssertFalse(path.contains(CGPoint(x: 4, y: 25)))
        XCTAssertFalse(path.contains(CGPoint(x: 98, y: 23)))
        XCTAssertFalse(path.contains(CGPoint(x: 96, y: 25)))
        XCTAssertTrue(path.contains(CGPoint(x: 2, y: 28.5)))
        XCTAssertTrue(path.contains(CGPoint(x: 7, y: 27)))
        XCTAssertTrue(path.contains(CGPoint(x: 98, y: 28.5)))
        XCTAssertTrue(path.contains(CGPoint(x: 93, y: 27)))
    }

    func testTabSeparatorVisibilityRules() {
        let count = 5
        // Selected tab 1, no hover: only seams 2-3 and 3-4 show a separator.
        XCTAssertFalse(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 0, count: count, selectedIndex: 1, hoveredIndex: nil))
        XCTAssertFalse(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 1, count: count, selectedIndex: 1, hoveredIndex: nil))
        XCTAssertTrue(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 2, count: count, selectedIndex: 1, hoveredIndex: nil))
        XCTAssertTrue(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 3, count: count, selectedIndex: 1, hoveredIndex: nil))
        XCTAssertFalse(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 4, count: count, selectedIndex: 1, hoveredIndex: nil))

        // Selected tab 1, hovered tab 3: seams flanking both 1 and 3 are hidden.
        XCTAssertFalse(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 0, count: count, selectedIndex: 1, hoveredIndex: 3))
        XCTAssertFalse(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 1, count: count, selectedIndex: 1, hoveredIndex: 3))
        XCTAssertFalse(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 2, count: count, selectedIndex: 1, hoveredIndex: 3))
        XCTAssertFalse(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 3, count: count, selectedIndex: 1, hoveredIndex: 3))
        XCTAssertFalse(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 4, count: count, selectedIndex: 1, hoveredIndex: 3))

        // Selected tab 0, no hover: seams 1-2, 2-3, and 3-4 show separators.
        XCTAssertFalse(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 0, count: count, selectedIndex: 0, hoveredIndex: nil))
        XCTAssertTrue(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 1, count: count, selectedIndex: 0, hoveredIndex: nil))
        XCTAssertTrue(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 2, count: count, selectedIndex: 0, hoveredIndex: nil))
        XCTAssertTrue(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 3, count: count, selectedIndex: 0, hoveredIndex: nil))
        XCTAssertFalse(EmbeddedBrowserTabLayout.showsTrailingSeparator(at: 4, count: count, selectedIndex: 0, hoveredIndex: nil))
    }

    func testEmbeddedTabStripHidesScrollbarsEvenWhenAlwaysShown() {
        let key = "AppleShowScrollBars"
        let previous = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set("Always", forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        _ = NSApplication.shared
        let strip = EmbeddedBrowserTabScrollStrip(selection: Optional(0)) {
            ForEach(0..<10, id: \.self) { index in
                EmbeddedBrowserTabItem(
                    title: "Tab \(index)",
                    icon: nil,
                    isSelected: index == 0,
                    showsTrailingSeparator: EmbeddedBrowserTabLayout.showsTrailingSeparator(
                        at: index,
                        count: 10,
                        selectedIndex: 0,
                        hoveredIndex: nil
                    ),
                    onSelect: {},
                    onClose: {}
                )
                .frame(minWidth: 120, idealWidth: 180, maxWidth: 220)
                .id(index)
            }
        }

        let host = NSHostingView(rootView: strip.frame(width: 300, height: EmbeddedBrowserTabScrollStrip<Int, EmptyView>.stripHeight))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 34)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))

        var scrollViews: [NSScrollView] = []
        func collect(_ view: NSView) {
            if let scrollView = view as? NSScrollView {
                scrollViews.append(scrollView)
            }
            for subview in view.subviews {
                collect(subview)
            }
        }
        collect(host)

        XCTAssertFalse(scrollViews.isEmpty, "Expected an NSScrollView backing the horizontal tab strip")
        for scrollView in scrollViews {
            XCTAssertFalse(scrollView.hasHorizontalScroller)
            XCTAssertFalse(scrollView.hasVerticalScroller)
            XCTAssertTrue(scrollView.subviews.compactMap { $0 as? NSScroller }.isEmpty)
            XCTAssertEqual(scrollView.frame.height, 34, accuracy: 0.5)
        }
    }
}
