// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// The menu-bar icon: the status symbol and, while an update found by a scheduled check waits (0.8.0, R54), a small
/// dot in the system accent colour at its top right. The dot is its own view over the template symbol, so the symbol
/// keeps the menu bar's light/dark rendering and the dot keeps its colour.
@MainActor
enum StatusIcon {
    static func apply(to button: NSButton, symbol: String, tint: NSColor?, dot: Bool, accessibilityLabel: String) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: accessibilityLabel)
        button.image?.isTemplate = tint == nil
        button.contentTintColor = tint
        let existing = button.subviews.first { $0 is UpdateDot }
        if dot, existing == nil {
            let view = UpdateDot(frame: UpdateDot.frame(in: button.bounds, flipped: button.isFlipped))
            view.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
            button.addSubview(view)
        } else if !dot {
            existing?.removeFromSuperview()
        }
    }
}

/// A 5 pt dot in the accent colour, just off the symbol's top right corner.
private final class UpdateDot: NSView {
    static let diameter: CGFloat = 5
    /// The dot's centre relative to the button's centre, in points (x right, y up).
    static let offset = CGPoint(x: 6, y: 5)

    static func frame(in bounds: CGRect, flipped: Bool) -> CGRect {
        let center = CGPoint(x: bounds.midX + offset.x, y: bounds.midY + (flipped ? -offset.y : offset.y))
        return CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }  // clicks go to the status item
}
