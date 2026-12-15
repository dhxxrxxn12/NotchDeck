import CoreGraphics
import XCTest
@testable import NotchDeckCore

final class NotchDeckTests: XCTestCase {
    private func makeViewModel() -> NotchViewModel {
        let vm = NotchViewModel()
        vm.hapticsEnabled = false // no haptics in the test host
        return vm
    }

    // MARK: Geometry

    func testCollapsedSizeEqualsNotch() {
        let g = NotchGeometry(notchSize: CGSize(width: 185, height: 32), isSimulated: false)
        XCTAssertEqual(g.size(for: .collapsed), CGSize(width: 185, height: 32))
    }

    func testLiveSizeIsNotchPlusWings() {
        let g = NotchGeometry(notchSize: CGSize(width: 185, height: 32), isSimulated: false)
        XCTAssertEqual(g.size(for: .live), CGSize(width: 361, height: 32))
        XCTAssertEqual(g.liveSidePadding, 88, accuracy: 0.001)
    }

    func testExpandedSizeAndShapeParams() {
        let g = NotchGeometry(notchSize: CGSize(width: 200, height: 32), isSimulated: false)
        XCTAssertEqual(g.size(for: .expanded), CGSize(width: 640, height: 180))
        let p = g.shapeParams(for: .expanded)
        XCTAssertEqual(p.topInset, 220, accuracy: 0.001) // (640-200)/2
        XCTAssertEqual(p.scoop, 18, accuracy: 0.001)
        XCTAssertEqual(p.bottomRadius, 24, accuracy: 0.001)
    }

    func testFrameIsTopCenter() {
        let g = NotchGeometry(notchSize: CGSize(width: 200, height: 32), isSimulated: false)
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let f = g.frame(for: .expanded, in: screen)
        XCTAssertEqual(f.midX, screen.midX, accuracy: 0.001)
        XCTAssertEqual(f.maxY, screen.maxY, accuracy: 0.001)
        XCTAssertEqual(f.width, 640, accuracy: 0.001)
        XCTAssertEqual(f.height, 180, accuracy: 0.001)
    }

    func testSimulatedNotchFallback() {
        let g = NotchGeometry(notchSize: NotchGeometry.simulatedNotchSize, isSimulated: true)
        // Simulated pill: fully rounded bottom.
        XCTAssertEqual(g.shapeParams(for: .live).bottomRadius, 16, accuracy: 0.001)
    }

    // MARK: State machine

    func testExpandCollapseRoundTrip() {
        let vm = makeViewModel()
        XCTAssertEqual(vm.state, .collapsed)
        vm.expand()
        XCTAssertEqual(vm.state, .expanded)
        vm.collapse()
        XCTAssertEqual(vm.state, .collapsed)
    }

    func testCollapseGoesToLiveWhenActivityRunning() {
        let vm = makeViewModel()
        vm.hasLiveActivity = true
        XCTAssertEqual(vm.state, .live)
        vm.expand()
        vm.collapse()
        XCTAssertEqual(vm.state, .live)
        vm.hasLiveActivity = false
        XCTAssertEqual(vm.state, .collapsed)
    }

    func testToggle() {
        let vm = makeViewModel()
        vm.toggle()
        XCTAssertEqual(vm.state, .expanded)
        vm.toggle()
        XCTAssertEqual(vm.state, .collapsed)
    }

    func testOnStateChangeFiresOnlyOnChange() {
        let vm = makeViewModel()
        var seen: [PanelState] = []
        vm.onStateChange = { seen.append($0) }
        vm.expand()
        vm.expand() // no-op: already expanded
        vm.collapse()
        XCTAssertEqual(seen, [.expanded, .collapsed])
    }
}
