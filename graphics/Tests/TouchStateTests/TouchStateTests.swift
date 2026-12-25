import XCTest
@testable import TouchState

final class TouchStateTests: XCTestCase {
    private let landscape = TouchMetrics(viewWidth: 844, viewHeight: 390,
        logicalWidth: 1280, logicalHeight: 720, safeLeft: 44, safeBottom: 21, safeRight: 44)
    func testCorrectViewportAndLetterbox() throws {
        let state = try XCTUnwrap(TouchState())
        XCTAssertTrue(state.configure(landscape))
        let r = try XCTUnwrap(state.renderRect)
        XCTAssertEqual(r.width, 390 * 1280.0 / 720.0, accuracy: 1e-9)
        XCTAssertNil(state.logicalPoint(TouchPoint(1, 195)))
        let c = try XCTUnwrap(state.logicalPoint(r.center))
        XCTAssertEqual(c.x, 640, accuracy: 1e-9)
        XCTAssertEqual(c.y, 360, accuracy: 1e-9)
    }
    func testMultitouchAndQuickTap() throws {
        let state = try XCTUnwrap(TouchState())
        XCTAssertTrue(state.configure(landscape))
        let joystick = try XCTUnwrap(state.circle(.joystick))
        let jump = try XCTUnwrap(state.circle(.jump))
        let attack = try XCTUnwrap(state.circle(.attack))
        state.begin(finger: 1, at: joystick.center)
        state.move(finger: 1, to: TouchPoint(joystick.center.x + joystick.radius*2, joystick.center.y))
        state.begin(finger: 2, at: attack.center)
        state.begin(finger: 3, at: jump.center)
        state.end(finger: 3)
        let f = state.consume()
        XCTAssertEqual(f.movement.x, 1, accuracy: 1e-9)
        XCTAssertTrue(f.directions.contains(.right))
        XCTAssertTrue(f.held.contains(.attack))
        XCTAssertTrue(f.pressed.contains([.attack,.jump]))
        XCTAssertTrue(f.released.contains(.jump))
        XCTAssertTrue(state.consume().pressed.isEmpty)
    }
    func testResizeAndCancellationDoNotStick() throws {
        let state = try XCTUnwrap(TouchState())
        XCTAssertTrue(state.configure(landscape))
        let attack = try XCTUnwrap(state.circle(.attack))
        state.begin(finger: 2, at: attack.center)
        XCTAssertTrue(state.configure(landscape))
        XCTAssertEqual(state.consume().held, .attack)
        XCTAssertTrue(state.configure(TouchMetrics(viewWidth: 390, viewHeight: 844,
            logicalWidth: 1280, logicalHeight: 720, safeTop: 44, safeBottom: 20)))
        let f = state.consume()
        XCTAssertTrue(f.held.isEmpty)
        XCTAssertTrue(f.released.contains(.attack))
        XCTAssertEqual(f.movement, TouchPoint(0,0))
        state.end(finger: 2)
        XCTAssertTrue(state.consume().released.isEmpty)
    }
}
