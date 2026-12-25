#if canImport(UIKit)
import UIKit

/// Optional host-only adapter for a UIKit view. The view/controller forwards
/// its own touches methods and renders circles returned by TouchState.
/// Do not use simultaneously with SDL's native touch stream.
@MainActor public final class UIKitTouchAdapter {
    public let state: TouchState
    private var ids: [ObjectIdentifier: UInt64] = [:]
    private var nextID: UInt64 = 1

    public init(state: TouchState) { self.state = state }

    /// Host must enable view.isMultipleTouchEnabled. Call from layoutSubviews
    /// or viewSafeAreaInsetsDidChange when logical or view dimensions change.
    @discardableResult public func configure(view: UIView, logicalSize: CGSize) -> Bool {
        let b = view.bounds, i = view.safeAreaInsets
        return state.configure(TouchMetrics(
            viewWidth: Double(b.width), viewHeight: Double(b.height),
            logicalWidth: Double(logicalSize.width), logicalHeight: Double(logicalSize.height),
            safeTop: Double(i.top), safeLeft: Double(i.left),
            safeBottom: Double(i.bottom), safeRight: Double(i.right)))
    }
    private func point(_ touch: UITouch, in view: UIView) -> TouchPoint {
        let p = touch.location(in: view)
        return TouchPoint(Double(p.x - view.bounds.minX), Double(p.y - view.bounds.minY))
    }
    public func touchesBegan(_ touches: Set<UITouch>, in view: UIView) {
        for touch in touches {
            let key = ObjectIdentifier(touch)
            guard ids[key] == nil else { continue }
            let id = nextID
            nextID &+= 1
            if nextID == 0 { nextID = 1 }
            ids[key] = id
            state.begin(finger: id, at: point(touch, in: view))
        }
    }
    public func touchesMoved(_ touches: Set<UITouch>, in view: UIView) {
        for touch in touches {
            guard let id = ids[ObjectIdentifier(touch)] else { continue }
            state.move(finger: id, to: point(touch, in: view))
        }
    }
    public func touchesEnded(_ touches: Set<UITouch>, in view: UIView) {
        for touch in touches {
            guard let id = ids.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            state.move(finger: id, to: point(touch, in: view))
            state.end(finger: id)
        }
    }
    public func touchesCancelled(_ touches: Set<UITouch>) {
        for touch in touches {
            guard let id = ids.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            state.end(finger: id)
        }
    }
    public func cancelAll() {
        ids.removeAll(keepingCapacity: true)
        state.cancelAll()
    }
}
#endif
