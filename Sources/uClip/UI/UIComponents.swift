import AppKit
import Observation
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

// MARK: - Ultra-Thin Overlay ScrollView (macOS 15+)

private struct ThinScrollGeometry: Equatable, Sendable {
    let offsetY: CGFloat
    let contentHeight: CGFloat
    let viewportHeight: CGFloat
}

@MainActor
@Observable
private final class ThinScrollMetrics {
    var offsetY: CGFloat = 0
    var contentHeight: CGFloat = 0
    var viewportHeight: CGFloat = 0
    var isScrollingVisible: Bool = false

    @ObservationIgnored private var hasInitialized = false
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    var isScrollable: Bool {
        contentHeight > viewportHeight + 1.5 && viewportHeight > 1
    }

    var maxOffset: CGFloat {
        max(0, contentHeight - viewportHeight)
    }

    func update(_ geo: ThinScrollGeometry) {
        let offsetChanged = abs(geo.offsetY - offsetY) > 0.5
        offsetY = geo.offsetY
        contentHeight = geo.contentHeight
        viewportHeight = geo.viewportHeight

        guard hasInitialized else {
            hasInitialized = true
            return
        }

        if offsetChanged && isScrollable {
            revealTemporarily()
        } else if !isScrollable {
            hideTask?.cancel()
            hideTask = nil
            isScrollingVisible = false
        }
    }

    func revealTemporarily() {
        hideTask?.cancel()
        if !isScrollingVisible {
            isScrollingVisible = true
        }
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(850))
            guard let self, !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                self.isScrollingVisible = false
            }
        }
    }

    func cancelTimer() {
        hideTask?.cancel()
        hideTask = nil
    }
}

/// Drop-in replacement for SwiftUI `ScrollView` with a sleek 3.5pt overlay scrollbar.
/// Keeps scroll metrics isolated in an observable overlay so scrolling never re-evaluates list rows.
struct ThinScrollView<Content: View>: View {
    private let content: Content
    @State private var metrics = ThinScrollMetrics()
    @State private var scrollPosition = ScrollPosition(edge: .top)

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content
                .background(NativeScrollerHider())
        }
        .scrollIndicators(.hidden)
        .scrollPosition($scrollPosition)
        .onScrollGeometryChange(for: ThinScrollGeometry.self) { geo in
            ThinScrollGeometry(
                offsetY: geo.contentOffset.y + geo.contentInsets.top,
                contentHeight: geo.contentSize.height,
                viewportHeight: geo.containerSize.height
            )
        } action: { _, newValue in
            metrics.update(newValue)
        }
        .overlay(alignment: .trailing) {
            ThinScrollBarOverlay(metrics: metrics) { targetY in
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) {
                    scrollPosition.scrollTo(y: targetY)
                }
            }
        }
        .onDisappear {
            metrics.cancelTimer()
        }
    }
}

/// Ensures AppKit's underlying `NSScrollView` never displays macOS's thick `.legacy` scrollbar
/// gutter even when System Settings → Appearance → "Show scroll bars" is set to "Always" or a mouse is attached.
private struct NativeScrollerHider: NSViewRepresentable {
    func makeNSView(context: Context) -> HiderNSView {
        HiderNSView()
    }

    func updateNSView(_ nsView: HiderNSView, context: Context) {
        nsView.hideEnclosingScrollers()
    }

    final class HiderNSView: NSView {
        private weak var observedScrollView: NSScrollView?
        private var verticalObserver: NSKeyValueObservation?
        private var styleKVO: NSKeyValueObservation?
        nonisolated(unsafe) private var styleObserver: NSObjectProtocol?

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            hideEnclosingScrollers()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            hideEnclosingScrollers()
            DispatchQueue.main.async { [weak self] in
                self?.hideEnclosingScrollers()
            }
        }

        func hideEnclosingScrollers() {
            guard let scrollView = findEnclosingScrollView() else { return }
            applyHidden(to: scrollView)

            if observedScrollView !== scrollView {
                observedScrollView = scrollView
                verticalObserver = scrollView.observe(\.hasVerticalScroller, options: [.new]) { [weak self] sv, _ in
                    MainActor.assumeIsolated {
                        self?.applyHidden(to: sv)
                    }
                }
                styleKVO = scrollView.observe(\.scrollerStyle, options: [.new]) { [weak self] sv, _ in
                    MainActor.assumeIsolated {
                        self?.applyHidden(to: sv)
                    }
                }
                if styleObserver == nil {
                    styleObserver = NotificationCenter.default.addObserver(
                        forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                        object: nil,
                        queue: .main
                    ) { [weak self] _ in
                        MainActor.assumeIsolated {
                            if let sv = self?.observedScrollView {
                                self?.applyHidden(to: sv)
                            }
                        }
                    }
                }
            }
        }

        private func findEnclosingScrollView() -> NSScrollView? {
            if let direct = enclosingScrollView {
                return direct
            }
            var node: NSView? = superview
            while let current = node {
                if let sv = current as? NSScrollView {
                    return sv
                }
                node = current.superview
            }
            return nil
        }

        private func applyHidden(to scrollView: NSScrollView) {
            if scrollView.scrollerStyle != .overlay {
                scrollView.scrollerStyle = .overlay
            }
            if scrollView.hasVerticalScroller {
                scrollView.hasVerticalScroller = false
            }
            if scrollView.hasHorizontalScroller {
                scrollView.hasHorizontalScroller = false
            }
            scrollView.autohidesScrollers = true
            scrollView.verticalScroller?.isHidden = true
            scrollView.verticalScroller?.alphaValue = 0
            scrollView.horizontalScroller?.isHidden = true
            scrollView.horizontalScroller?.alphaValue = 0
        }

        deinit {
            verticalObserver?.invalidate()
            styleKVO?.invalidate()
            if let styleObserver {
                NotificationCenter.default.removeObserver(styleObserver)
            }
        }
    }
}

private struct ThinScrollBarOverlay: View {
    let metrics: ThinScrollMetrics
    let onScrollToY: (CGFloat) -> Void

    @State private var isHovered = false
    @State private var isDragging = false
    @State private var dragStartThumbY: CGFloat?

    private let verticalInset: CGFloat = 4
    private let rightInset: CGFloat = 2.5
    private let hitStripWidth: CGFloat = 12
    private let minThumbHeight: CGFloat = 28

    var body: some View {
        if metrics.isScrollable {
            let viewport = metrics.viewportHeight
            let trackHeight = max(1, viewport - verticalInset * 2)
            let rawThumb = trackHeight * (viewport / max(1, metrics.contentHeight))
            let thumbHeight = max(minThumbHeight, min(trackHeight, rawThumb))
            let travel = max(1, trackHeight - thumbHeight)
            let maxOffset = max(1, metrics.maxOffset)
            let progress = max(0, min(1, metrics.offsetY / maxOffset))
            let thumbY = verticalInset + progress * travel

            let expanded = isHovered || isDragging
            let thumbWidth: CGFloat = expanded ? 5.0 : 3.5
            let visible = metrics.isScrollingVisible || isHovered || isDragging
            let thumbOpacity: Double = isDragging ? 0.56 : (isHovered ? 0.42 : 0.26)

            ZStack(alignment: .topTrailing) {
                Color.clear
                    .frame(width: hitStripWidth, height: viewport)
                    .contentShape(Rectangle())

                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(thumbOpacity))
                    .frame(width: thumbWidth, height: thumbHeight)
                    .padding(.trailing, rightInset)
                    .offset(y: thumbY)
                    .opacity(visible ? 1 : 0)
                    .animation(.easeOut(duration: 0.14), value: expanded)
                    .animation(.easeOut(duration: 0.18), value: visible)
            }
            .frame(width: hitStripWidth, height: viewport, alignment: .topTrailing)
            .onHover { hovering in
                isHovered = hovering
                if !hovering && !isDragging {
                    metrics.revealTemporarily()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isDragging = true
                        let targetThumbY: CGFloat
                        if let startThumbY = dragStartThumbY {
                            targetThumbY = startThumbY + (value.location.y - value.startLocation.y)
                        } else {
                            let hitThumb = value.startLocation.y >= (thumbY - 6)
                                && value.startLocation.y <= (thumbY + thumbHeight + 6)
                            if hitThumb {
                                dragStartThumbY = thumbY
                                targetThumbY = thumbY + (value.location.y - value.startLocation.y)
                            } else {
                                let jumped = max(
                                    verticalInset,
                                    min(verticalInset + travel, value.location.y - thumbHeight * 0.5)
                                )
                                dragStartThumbY = jumped
                                targetThumbY = jumped
                            }
                        }

                        let clampedY = max(verticalInset, min(verticalInset + travel, targetThumbY))
                        let ratio = (clampedY - verticalInset) / travel
                        onScrollToY(ratio * maxOffset)
                    }
                    .onEnded { _ in
                        isDragging = false
                        dragStartThumbY = nil
                        metrics.revealTemporarily()
                    }
            )
        }
    }
}
