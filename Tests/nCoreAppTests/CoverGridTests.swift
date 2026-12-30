import AppKit
import SwiftUI
import XCTest
@testable import nCoreApp

@MainActor
final class CoverGridTests: XCTestCase {
    private final class Store: ObservableObject {
        @Published var stars = 0
        var appeared = 0
    }

    private struct Sample: View {
        @ObservedObject var store: Store
        let sectioned: Bool

        var body: some View {
            CoverGrid { width in
                if sectioned {
                    ForEach(0..<6) { m in
                        Section { tiles(m, width) } header: { Text("Hónap \(m), csillag \(store.stars)").padding(.vertical, 12) }
                    }
                } else {
                    ForEach(0..<6) { tiles($0, width) }
                }
            } footer: {}
        }

        private func tiles(_ m: Int, _ width: CGFloat) -> some View {
            ForEach((0..<9).map { "film:\(m)-\($0)" }, id: \.self) { id in
                // A valódi csempék magassága is eltér, a cím egy vagy két soros.
                Color.gray.frame(width: width, height: width * 1.5 + (id.hashValue % 2 == 0 ? 20 : 45)).onAppear { store.appeared += 1 }
            }
        }
    }

    private func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    /// Egy csillag csak a csillagot változtathatja: a lap nem gördülhet el, és a csempék nem épülhetnek újra.
    private func check(sectioned: Bool) throws {
        let store = Store()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 650), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Sample(store: store, sectioned: sectioned))
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderBack(nil)
        defer { window.close() }
        spin(0.4)
        func find(_ v: NSView) -> NSScrollView? { v as? NSScrollView ?? v.subviews.lazy.compactMap(find).first }
        let scroll = try XCTUnwrap(find(window.contentView!))
        for _ in 0..<45 {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -25, wheel2: 0, wheel3: 0)!
            scroll.scrollWheel(with: NSEvent(cgEvent: e)!)
            spin(0.01)
        }
        spin(0.4)
        let y = scroll.contentView.bounds.minY, appeared = store.appeared
        XCTAssertGreaterThan(y, 500)
        for _ in 0..<20 { store.stars += 1; spin(0.02) }
        XCTAssertEqual(scroll.contentView.bounds.minY, y, accuracy: 1)
        XCTAssertEqual(store.appeared, appeared)
    }

    func testUpdatesKeepTheSectionedGridInPlace() throws { try check(sectioned: true) }
    func testUpdatesKeepThePlainGridInPlace() throws { try check(sectioned: false) }
}
