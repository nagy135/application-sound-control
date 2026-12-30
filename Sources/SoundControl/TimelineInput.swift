import SwiftUI

/// A single event surface keeps wheel, pinch and drag coordinates in the same
/// space as the plot, without intercepting input in the rest of the window.
struct TimelineInput: NSViewRepresentable {
    let zoom: (Double, Double) -> Void
    let pan: (Double) -> Void
    let hover: (Double?) -> Void
    let preview: (ClosedRange<Double>?) -> Void
    let commit: () -> Void

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.input = self }

    final class Surface: NSView {
        var input: TimelineInput?
        private var tracking: NSTrackingArea?
        private var lastDragX: CGFloat?
        private var pinchAnchor: Double?
        private var selectionAnchor: Double?

        override var acceptsFirstResponder: Bool { true }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let window {
                NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
                cancelSelection()
            }
            super.viewWillMove(toWindow: newWindow)
            if let newWindow {
                NotificationCenter.default.addObserver(self, selector: #selector(windowResigned(_:)),
                    name: NSWindow.didResignKeyNotification, object: newWindow)
            }
        }

        @objc private func windowResigned(_ notification: Notification) { cancelSelection() }

        private func cancelSelection() {
            guard selectionAnchor != nil else { return }
            selectionAnchor = nil
            input?.preview(nil)
        }

        override func keyDown(with event: NSEvent) {
            if selectionAnchor != nil && event.keyCode == 53 { cancelSelection() }
            else { super.keyDown(with: event) }
        }

        override func cancelOperation(_ sender: Any?) {
            if selectionAnchor != nil { cancelSelection() }
            else { super.cancelOperation(sender) }
        }

        override func rightMouseDown(with event: NSEvent) {
            guard lastDragX == nil else { return }
            window?.makeFirstResponder(self)
            let x = fraction(event)
            selectionAnchor = x
            input?.hover(nil)
            input?.preview(x...x)
        }

        private func dragRange(from anchor: Double, to event: NSEvent) -> ClosedRange<Double> {
            let x = fraction(event)
            // Ignore small movements during an ordinary right click.
            guard abs(x - anchor) * bounds.width >= 4 else { return anchor...anchor }
            return min(anchor, x)...max(anchor, x)
        }

        override func rightMouseDragged(with event: NSEvent) {
            guard let selectionAnchor else { return }
            input?.preview(dragRange(from: selectionAnchor, to: event))
        }

        override func rightMouseUp(with event: NSEvent) {
            guard let anchor = selectionAnchor else { return }
            selectionAnchor = nil
            let range = dragRange(from: anchor, to: event)
            if range.lowerBound < range.upperBound {
                input?.preview(range)
                input?.commit()
            } else {
                input?.preview(nil)
            }
            if bounds.contains(convert(event.locationInWindow, from: nil)) { input?.hover(fraction(event)) }
        }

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
            guard selectionAnchor == nil else { return }
            lastDragX = event.locationInWindow.x
            if event.clickCount == 2 {
                input?.zoom(event.modifierFlags.contains(.option) ? 2 : 0.5, fraction(event))
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard selectionAnchor == nil else { return }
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
            guard selectionAnchor == nil else { return }
            if event.phase == .began || pinchAnchor == nil { pinchAnchor = fraction(event) }
            input?.zoom(exp(-event.magnification * 2), pinchAnchor ?? fraction(event))
            if event.phase == .ended || event.phase == .cancelled { pinchAnchor = nil }
        }

        override func scrollWheel(with event: NSEvent) {
            guard selectionAnchor == nil else { return }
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
