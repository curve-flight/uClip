import AppKit
import SwiftUI

enum SplitAxis {
    case horizontal // Left | Right (vertical divider line, resizes horizontally)
    case vertical   // Top / Bottom (horizontal divider line, resizes vertically)
}

/// Pure AppKit split divider handle:
/// - Hardware-managed cursor via `resetCursorRects` (zero cursor flicker)
/// - Screen-space delta tracking via `mouseDown`/`mouseDragged` (zero SwiftUI coordinate jitter)
/// - Double-click to reset to default proportion
struct NativeSplitHandle: NSViewRepresentable {
    let axis: SplitAxis
    let onDragBegin: () -> Void
    let onDragDelta: (CGFloat) -> Void
    let onDragEnd: (CGFloat) -> Void
    let onDoubleClick: () -> Void

    func makeNSView(context: Context) -> SplitHandleNSView {
        let view = SplitHandleNSView(axis: axis)
        view.onDragBegin = onDragBegin
        view.onDragDelta = onDragDelta
        view.onDragEnd = onDragEnd
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: SplitHandleNSView, context: Context) {
        nsView.onDragBegin = onDragBegin
        nsView.onDragDelta = onDragDelta
        nsView.onDragEnd = onDragEnd
        nsView.onDoubleClick = onDoubleClick
    }

    final class SplitHandleNSView: NSView {
        let axis: SplitAxis
        var onDragBegin: (() -> Void)?
        var onDragDelta: ((CGFloat) -> Void)?
        var onDragEnd: ((CGFloat) -> Void)?
        var onDoubleClick: (() -> Void)?

        private var isHovered = false
        private var isDragging = false
        private var dragStartPoint: NSPoint = .zero
        private var lastDelta: CGFloat = 0
        private var trackingArea: NSTrackingArea?

        init(axis: SplitAxis) {
            self.axis = axis
            super.init(frame: .zero)
            wantsLayer = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            let cursor: NSCursor = (axis == .horizontal) ? .resizeLeftRight : .resizeUpDown
            addCursorRect(bounds, cursor: cursor)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            isHovered = true
            needsDisplay = true
        }

        override func mouseExited(with event: NSEvent) {
            isHovered = false
            needsDisplay = true
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                onDoubleClick?()
                return
            }
            dragStartPoint = NSEvent.mouseLocation
            lastDelta = 0
            isDragging = true
            needsDisplay = true
            onDragBegin?()
        }

        override func mouseDragged(with event: NSEvent) {
            guard isDragging else { return }
            let delta = computeDelta(from: NSEvent.mouseLocation)
            if abs(delta - lastDelta) >= 0.5 {
                lastDelta = delta
                onDragDelta?(delta)
            }
        }

        override func mouseUp(with event: NSEvent) {
            guard isDragging else { return }
            let delta = computeDelta(from: NSEvent.mouseLocation)
            isDragging = false
            needsDisplay = true
            onDragEnd?(delta)
        }

        private func computeDelta(from current: NSPoint) -> CGFloat {
            (axis == .horizontal)
                ? (current.x - dragStartPoint.x)
                : (dragStartPoint.y - current.y)
        }

        override func draw(_ dirtyRect: NSRect) {
            // Subtle 0.5pt native hairline
            NSColor.labelColor.withAlphaComponent(0.10).setFill()
            if axis == .horizontal {
                NSRect(x: floor(bounds.midX), y: 0, width: 0.5, height: bounds.height).fill()
            } else {
                NSRect(x: 0, y: floor(bounds.midY), width: bounds.width, height: 0.5).fill()
            }

            guard isHovered || isDragging else { return }

            let pillColor = isDragging
                ? NSColor.controlAccentColor.withAlphaComponent(0.85)
                : NSColor.labelColor.withAlphaComponent(0.26)
            pillColor.setFill()

            let pillRect: NSRect
            if axis == .horizontal {
                pillRect = NSRect(x: bounds.midX - 1.25, y: bounds.midY - 20, width: 2.5, height: 40)
            } else {
                pillRect = NSRect(x: bounds.midX - 20, y: bounds.midY - 1.25, width: 40, height: 2.5)
            }
            NSBezierPath(roundedRect: pillRect, xRadius: 1.25, yRadius: 1.25).fill()
        }
    }
}

/// Unified minimal Apple-style icon button used across header, detail bar, and overlays.
struct IconActionButton: View {
    let systemName: String
    let help: String
    var isActive: Bool = false
    var activeColor: Color = .accentColor
    var tint: Color = .secondary
    var compact: Bool = false
    var circularMaterial: Bool = false
    let action: () -> Void

    @State private var hovered = false

    private var boxSize: CGFloat {
        if circularMaterial { return 26 }
        return compact ? 24 : 28
    }

    private var iconFontSize: CGFloat {
        if circularMaterial { return 12 }
        return compact ? 11.5 : 13
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconFontSize, weight: .medium))
                .foregroundStyle(isActive ? activeColor : (hovered ? Color.primary : tint))
                .frame(width: boxSize, height: boxSize)
                .background(backgroundView)
                .overlay {
                    if circularMaterial {
                        Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.6)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovered = $0 }
    }

    @ViewBuilder
    private var backgroundView: some View {
        if circularMaterial {
            Circle().fill(.ultraThinMaterial)
        } else if isActive {
            RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(activeColor.opacity(0.14))
        } else if hovered {
            RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(Color.primary.opacity(0.075))
        } else {
            Color.clear
        }
    }
}

struct FooterHint: View {
    let key: String
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4.5)
                .padding(.vertical, 1)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }
}
