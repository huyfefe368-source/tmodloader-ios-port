import CTouchState

/// Original, standalone input wrapper. No dependencies on Terraria, SDL,
/// graphics, native code generation, or system-wide input injection.
/// Confine one instance to a single event/game thread.
public struct TouchPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}
public struct TouchRect: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public var center: TouchPoint { TouchPoint(x + width / 2, y + height / 2) }
}
public struct TouchCircle: Equatable, Sendable {
    public let center: TouchPoint
    public let radius: Double
}
public struct TouchMetrics: Equatable, Sendable {
    public let viewWidth: Double, viewHeight: Double
    public let logicalWidth: Double, logicalHeight: Double
    public let safeTop: Double, safeLeft: Double, safeBottom: Double, safeRight: Double
    public init(viewWidth: Double, viewHeight: Double,
                logicalWidth: Double, logicalHeight: Double,
                safeTop: Double = 0, safeLeft: Double = 0,
                safeBottom: Double = 0, safeRight: Double = 0) {
        self.viewWidth = viewWidth
        self.viewHeight = viewHeight
        self.logicalWidth = logicalWidth
        self.logicalHeight = logicalHeight
        self.safeTop = safeTop
        self.safeLeft = safeLeft
        self.safeBottom = safeBottom
        self.safeRight = safeRight
    }
    fileprivate var native: TMLIMetrics {
        var m = TMLIMetrics()
        m.view_width = viewWidth; m.view_height = viewHeight
        m.logical_width = logicalWidth; m.logical_height = logicalHeight
        m.safe_top = safeTop; m.safe_left = safeLeft
        m.safe_bottom = safeBottom; m.safe_right = safeRight
        return m
    }
}
public enum TouchControl: UInt32, CaseIterable, Sendable {
    case joystick = 0, jump, attack, interact, inventory
}
public struct TouchActions: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let jump = Self(rawValue: 1 << 0)
    public static let attack = Self(rawValue: 1 << 1)
    public static let interact = Self(rawValue: 1 << 2)
    public static let inventory = Self(rawValue: 1 << 3)
}
public struct TouchDirections: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let left = Self(rawValue: 1 << 0)
    public static let right = Self(rawValue: 1 << 1)
    public static let up = Self(rawValue: 1 << 2)
    public static let down = Self(rawValue: 1 << 3)
}
public struct TouchSnapshot: Equatable, Sendable {
    /// Game-style coordinates (positive Y is UP).
    public let movement: TouchPoint
    public let directions: TouchDirections
    public let held: TouchActions
    public let pressed: TouchActions
    public let released: TouchActions
    /// Inverse-mapped pointer, logical game coordinates (positive Y DOWN).
    public let aim: TouchPoint?
    public let aimHeld: Bool
    public let aimPressed: Bool
    public let aimReleased: Bool
}
public final class TouchState {
    private let state: OpaquePointer

    public static var abiVersion: UInt32 { tmli_input_abi_version() }
    public init?() {
        guard let s = tmli_input_create() else { return nil }
        state = s
    }
    deinit { tmli_input_destroy(state) }

    /// Returns false if metrics are invalid. Changed geometry cancels inputs;
    /// no-op geometry updates preserve existing touches. UIKit points are not
    /// multiplied by display scale. The renderer may use a separate pixel size.
    @discardableResult public func configure(_ metrics: TouchMetrics) -> Bool {
        var m = metrics.native
        return tmli_input_configure(state, &m) != 0
    }
    public var renderRect: TouchRect? {
        var value = TMLIRect()
        guard tmli_input_render_rect(state, &value) != 0 else { return nil }
        return TouchRect(x: value.x, y: value.y, width: value.width, height: value.height)
    }
    public var safeRect: TouchRect? {
        var value = TMLIRect()
        guard tmli_input_safe_rect(state, &value) != 0 else { return nil }
        return TouchRect(x: value.x, y: value.y, width: value.width, height: value.height)
    }
    public func circle(_ control: TouchControl) -> TouchCircle? {
        var value = TMLICircle()
        guard tmli_input_control(state, control.rawValue, &value) != 0 else { return nil }
        return TouchCircle(center: TouchPoint(value.x, value.y), radius: value.radius)
    }
    public func logicalPoint(_ point: TouchPoint) -> TouchPoint? {
        var x = 0.0, y = 0.0
        guard tmli_input_logical_point(state, point.x, point.y, &x, &y) != 0 else { return nil }
        return TouchPoint(x, y)
    }
    /// For SDL window-normalized input; the helper intentionally doesn't clamp.
    public func windowPoint(normalized: TouchPoint) -> TouchPoint? {
        var x = 0.0, y = 0.0
        guard tmli_input_window_point(state, normalized.x, normalized.y, &x, &y) != 0 else { return nil }
        return TouchPoint(x, y)
    }
    public func begin(device: UInt64 = 0, finger: UInt64, at point: TouchPoint) {
        tmli_input_begin(state, device, finger, point.x, point.y)
    }
    public func move(device: UInt64 = 0, finger: UInt64, to point: TouchPoint) {
        tmli_input_move(state, device, finger, point.x, point.y)
    }
    public func end(device: UInt64 = 0, finger: UInt64) {
        tmli_input_end(state, device, finger)
    }
    /// On app deactivation, pause, focus loss, scene change, etc. Clears
    /// pre-interruption pending presses but emits release edges for held inputs.
    public func cancelAll() { tmli_input_cancel_all(state) }

    /// Exactly once per game update. A short tap between updates retains
    /// both edges. Multiple same-action transitions in one update coalesce.
    public func consume() -> TouchSnapshot {
        var f = TMLIFrame()
        tmli_input_consume(state, &f)
        return TouchSnapshot(
            movement: TouchPoint(f.move_x, f.move_y),
            directions: TouchDirections(rawValue: f.directions),
            held: TouchActions(rawValue: f.buttons_held),
            pressed: TouchActions(rawValue: f.buttons_pressed),
            released: TouchActions(rawValue: f.buttons_released),
            aim: f.aim_valid != 0 ? TouchPoint(f.aim_x, f.aim_y) : nil,
            aimHeld: f.aim_held != 0,
            aimPressed: f.aim_pressed != 0,
            aimReleased: f.aim_released != 0
        )
    }
}
