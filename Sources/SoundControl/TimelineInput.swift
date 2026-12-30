import SwiftUI

/// A single event surface keeps wheel, pinch and drag coordinates in the same
/// space as the plot, without intercepting input in the rest of the window.
struct TimelineInput: NSViewRepresentable {
    let zoom: (Double, Double) -> Void
    let pan: (Double) -> Void
    let hover: (Double?) -> Void

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.input = self }

    final class Surface: NSView {
        var input: TimelineInput?
        private var tracking: NSTrackingArea?
        private var lastDragX: CGFloat?
        private var pinchAnchor: Double?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow,
                .mouseMoved, .mouseEnteredAndExited], owner: self)
            addTrackingArea(area)
            tracking = area
        }

        private func fraction(_ event: NSEvent) -> Double {
            min(1, max(0, convert(event.locationInWindow, from: nil).x / max(1, bounds.width)))
        }

        override func mouseEntered(with event: NSEvent) { input?.hover(fraction(event)) }
        override func mouseMoved(with event: NSEvent) { input?.hover(fraction(event)) }
        override func mouseExited(with event: NSEvent) { input?.hover(nil) }

        override func mouseDown(with event: NSEvent) {
            lastDragX = event.locationInWindow.x
            if event.clickCount == 2 {
                input?.zoom(event.modifierFlags.contains(.option) ? 2 : 0.5, fraction(event))
            }
        }

        override func mouseDragged(with event: NSEvent) {
            let x = event.locationInWindow.x
            if let previous = lastDragX { input?.pan((previous - x) / max(1, bounds.width)) }
            lastDragX = x
            input?.hover(fraction(event))
        }

        override func mouseUp(with event: NSEvent) {
            lastDragX = nil
            if !bounds.contains(convert(event.locationInWindow, from: nil)) { input?.hover(nil) }
        }

        override func magnify(with event: NSEvent) {
            if event.phase == .began || pinchAnchor == nil { pinchAnchor = fraction(event) }
            input?.zoom(exp(-event.magnification * 2), pinchAnchor ?? fraction(event))
            if event.phase == .ended || event.phase == .cancelled { pinchAnchor = nil }
        }

        override func scrollWheel(with event: NSEvent) {
            let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
            if abs(dx) > abs(dy) || event.modifierFlags.contains(.shift) {
                let delta = abs(dx) > abs(dy) ? dx : dy
                input?.pan(-delta * (event.hasPreciseScrollingDeltas ? 1 : 22) / max(1, bounds.width))
            } else if event.momentumPhase.isEmpty && dy != 0 {
                let scale = event.hasPreciseScrollingDeltas ? 0.007 : 0.18
                input?.zoom(exp(-min(1, max(-1, dy * scale))), fraction(event))
            }
        }
    }
}
