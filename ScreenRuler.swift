import AppKit

struct ScreenRulerGeometry {
    var start: NSPoint
    var end: NSPoint
    var length: CGFloat { hypot(end.x - start.x, end.y - start.y) }
    var angle: CGFloat { atan2(end.y - start.y, end.x - start.x) }
    var bounds: NSRect { NSRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y)) }
    var midpoint: NSPoint { NSPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2) }
    mutating func moveEnd(to point: NSPoint, movingStart: Bool, snap: Bool) {
        let anchor = movingStart ? end : start
        let delta = NSPoint(x: point.x - anchor.x, y: point.y - anchor.y)
        let angle = snap ? (atan2(delta.y, delta.x) / (.pi / 4)).rounded() * (.pi / 4) : atan2(delta.y, delta.x)
        let distance = hypot(delta.x, delta.y)
        let result = NSPoint(x: anchor.x + distance * cos(angle), y: anchor.y + distance * sin(angle))
        if movingStart { start = result } else { end = result }
    }
    func distanceToLine(_ point: NSPoint) -> CGFloat {
        let dx = end.x - start.x, dy = end.y - start.y
        let t = length == 0 ? 0 : max(0, min(1, ((point.x - start.x) * dx + (point.y - start.y) * dy) / (length * length)))
        return hypot(point.x - start.x - t * dx, point.y - start.y - t * dy)
    }
    func translated(x: CGFloat, y: CGFloat) -> Self {
        Self(start: NSPoint(x: start.x + x, y: start.y + y), end: NSPoint(x: end.x + x, y: end.y + y))
    }
}

/// Integrates backing pixels along a segment, including mixed-density displays.
struct ScreenRulerScale {
    struct Segment { let start: CGFloat; let end: CGFloat; let factor: CGFloat }
    let segments: [Segment]
    init(geometry: ScreenRulerGeometry, displays: [(NSRect, CGFloat)], physicalPixels: Bool) {
        let extent = geometry.length
        let dx = cos(geometry.angle), dy = sin(geometry.angle)
        var cuts: [CGFloat] = [0, extent]
        for (frame, _) in displays {
            if abs(dx) > 0.000001 {
                cuts += [(frame.minX - geometry.start.x) / dx, (frame.maxX - geometry.start.x) / dx].filter { $0 > 0 && $0 < extent }
            }
            if abs(dy) > 0.000001 {
                cuts += [(frame.minY - geometry.start.y) / dy, (frame.maxY - geometry.start.y) / dy].filter { $0 > 0 && $0 < extent }
            }
        }
        cuts = Array(Set(cuts)).sorted()
        segments = zip(cuts, cuts.dropFirst()).map { low, high in
            let middle = NSPoint(x: geometry.start.x + (low + high) / 2 * dx, y: geometry.start.y + (low + high) / 2 * dy)
            let factor = physicalPixels ? displays.first(where: { $0.0.contains(middle) })?.1 ?? 1 : 1
            return Segment(start: low, end: high, factor: factor)
        }
    }
    func value(at distance: CGFloat) -> CGFloat {
        segments.reduce(0) { $0 + max(0, min(distance, $1.end) - $1.start) * $1.factor }
    }
}

enum ScreenMeasureMode { case distance, size }

private final class ScreenRulerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class ScreenRulerController: NSObject {
    private(set) var panel: NSPanel?
    private(set) var rulerView: ScreenRulerView?
    var passthroughFrame: (() -> NSRect?)?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var screenObserver: NSObjectProtocol?

    func toggle() {
        if panel?.isVisible == true { close() } else { show() }
    }
    func show() {
        if let panel, panel.isVisible { panel.orderFrontRegardless(); panel.makeKey(); return }
        let panel = ScreenRulerPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = tr("屏幕测量", "Measure")
        panel.isReleasedWhenClosed = false; panel.isFloatingPanel = true; panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = false
        panel.acceptsMouseMovedEvents = true; panel.isMovableByWindowBackground = false
        let view = ScreenRulerView(frame: .zero)
        view.onClose = { [weak self] in self?.close() }
        view.onGeometryChange = { [weak self] in self?.updateFrame() }
        panel.contentView = view
        self.panel = panel; rulerView = view
        updateFrame()
        panel.orderFrontRegardless(); panel.makeKey(); panel.makeFirstResponder(view)
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp, .rightMouseDragged]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in self?.updateMousePassthrough(); return event }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in self?.updateMousePassthrough() }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let view = self?.rulerView else { return }
            view.refreshScreens(); view.beginPlacement(clear: true)
        }
        updateMousePassthrough()
    }
    func close() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        localMonitor = nil; globalMonitor = nil; screenObserver = nil
        rulerView?.restoreMeasurementCursor()
        panel?.orderOut(nil); panel = nil; rulerView = nil
    }
    private func updateFrame() {
        guard let panel, let view = rulerView else { return }
        panel.setFrame(view.displayFrame, display: true)
        view.frame = NSRect(origin: .zero, size: panel.frame.size)
        view.needsDisplay = true
        updateMousePassthrough()
    }
    private func updateMousePassthrough() {
        guard let panel, let view = rulerView else { return }
        let mouse = NSEvent.mouseLocation
        let overLauncher = passthroughFrame?()?.contains(mouse) == true
        panel.ignoresMouseEvents = !view.isDragging && (overLauncher || (!view.isPlacing && !view.contains(mouse)))
    }
}

final class ScreenRulerView: NSView {
    private static let measurementCursor: NSCursor = {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            let orange = NSColor(srgbRed: 1, green: 0.49, blue: 0.32, alpha: 1)
            let ring = NSBezierPath(ovalIn: NSRect(x: 3, y: 3, width: 10, height: 10))
            NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1).setFill(); ring.fill()
            orange.setStroke(); ring.lineWidth = 1.8; ring.stroke()
            orange.setFill(); NSBezierPath(ovalIn: NSRect(x: 7, y: 7, width: 2, height: 2)).fill()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 8, y: 8))
    }()
    enum Control: CaseIterable { case distance, size, new, copy, unit, close }
    private enum Drag { case start, end, crossA, crossB, body, toolbar, creation }
    var geometry = ScreenRulerGeometry(start: .zero, end: .zero)
    private(set) var mode: ScreenMeasureMode = .distance
    private(set) var hasMeasurement = false
    private(set) var isPlacing = true
    private(set) var isDragging = false
    var physicalPixels = true
    var onClose: (() -> Void)?
    var onGeometryChange: (() -> Void)?
    var onCopy: ((String) -> Void)?
    var workArea = NSRect(x: 0, y: 0, width: 1440, height: 900)
    var desktopArea = NSRect(x: 0, y: 0, width: 1440, height: 900)
    private var toolbarOrigin: NSPoint?
    private var initialToolbarOrigin = NSPoint.zero
    private var backup: ScreenRulerGeometry?
    private var initialGeometry: ScreenRulerGeometry?
    private var dragOrigin = NSPoint.zero
    private var drag: Drag = .end
    private var selected: Drag = .end
    private var hovered: Control?
    private var pointer: NSPoint?
    private var tracking: NSTrackingArea?
    private var copiedUntil: TimeInterval = 0
    private let orange = NSColor(srgbRed: 1, green: 0.49, blue: 0.32, alpha: 1)
    private let paper = NSColor(srgbRed: 0.94, green: 0.95, blue: 0.98, alpha: 1)
    private let muted = NSColor(srgbRed: 0.57, green: 0.60, blue: 0.66, alpha: 1)
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        refreshScreens()
        toolTip = tr("拖动屏幕测量；拖动锚点微调；拖动测量线整体移动。L 测距，R 宽高，N 重测，C 复制；Tab 切换锚点；方向键微调；Esc 取消或关闭。", "Drag anywhere to measure. Drag anchors to adjust or the line to move. L: distance, R: size, N: new, C: copy; Tab: switch anchor; arrows: nudge; Esc: cancel or close.")
        setAccessibilityElement(true); setAccessibilityRole(.group)
        setAccessibilityLabel(tr("屏幕测量", "Measure")); setAccessibilityHelp(toolTip)
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: tr("测量距离", "Measure distance"), handler: { [weak self] in self?.setMode(.distance); return true }),
            NSAccessibilityCustomAction(name: tr("测量宽高", "Measure size"), handler: { [weak self] in self?.setMode(.size); return true }),
            NSAccessibilityCustomAction(name: tr("重新测量", "New measurement"), handler: { [weak self] in self?.beginPlacement(); return true }),
            NSAccessibilityCustomAction(name: tr("复制读数", "Copy measurement"), handler: { [weak self] in self?.copyMeasurement(); return true }),
            NSAccessibilityCustomAction(name: tr("关闭", "Close"), handler: { [weak self] in self?.onClose?(); return true })
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    func refreshScreens() {
        let screens = NSScreen.screens
        desktopArea = screens.map(\.frame).reduce(screens.first?.frame ?? desktopArea) { $0.union($1) }
        workArea = (screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame ?? workArea
        toolbarOrigin = nil
    }
    var toolbarFrame: NSRect {
        clamped(NSRect(origin: toolbarOrigin ?? NSPoint(x: workArea.midX - 188, y: workArea.minY + 24), size: NSSize(width: 376, height: 108)), to: workArea.insetBy(dx: 16, dy: 16))
    }
    func controlRect(_ control: Control) -> NSRect {
        let rect: NSRect
        switch control {
        case .distance: rect = NSRect(x: 16, y: 32, width: 108, height: 32)
        case .size: rect = NSRect(x: 124, y: 32, width: 108, height: 32)
        case .new: rect = NSRect(x: 248, y: 32, width: 32, height: 32)
        case .copy: rect = NSRect(x: 296, y: 32, width: 32, height: 32)
        case .unit: rect = NSRect(x: 280, y: 76, width: 40, height: 20)
        case .close: rect = NSRect(x: 336, y: 76, width: 24, height: 20)
        }
        return rect.offsetBy(dx: toolbarFrame.minX, dy: toolbarFrame.minY)
    }
    var displays: [(NSRect, CGFloat)] { NSScreen.screens.map { ($0.frame, $0.backingScaleFactor) } }
    func measuredLength(_ segment: ScreenRulerGeometry) -> CGFloat {
        ScreenRulerScale(geometry: segment, displays: displays, physicalPixels: physicalPixels).value(at: segment.length)
    }
    var lengthValue: CGFloat { measuredLength(geometry) }
    var sizeValues: NSSize {
        NSSize(width: measuredLength(ScreenRulerGeometry(start: geometry.start, end: NSPoint(x: geometry.end.x, y: geometry.start.y))),
               height: measuredLength(ScreenRulerGeometry(start: geometry.start, end: NSPoint(x: geometry.start.x, y: geometry.end.y))))
    }
    private var unit: String { physicalPixels ? "px" : "pt" }
    private func number(_ value: CGFloat) -> String { String(format: abs(value - value.rounded()) < 0.05 ? "%.0f" : "%.1f", Double(value)) }
    private var angleLabel: String { String(format: "%.1f°", Double(abs(geometry.angle) < 0.0008 ? 0 : -geometry.angle * 180 / .pi)) }
    var measurementText: String {
        mode == .distance ? "\(number(lengthValue)) \(unit) · \(angleLabel)" : "\(number(sizeValues.width)) × \(number(sizeValues.height)) \(unit)"
    }
    var readoutFrame: NSRect {
        let text = mode == .distance ? number(lengthValue) : "\(number(sizeValues.width)) × \(number(sizeValues.height))"
        let width = max(164, ceil((text as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .medium)]).width) + 64)
        let size = NSSize(width: width, height: 64)
        let center = geometry.midpoint
        let above: NSRect
        let below: NSRect
        if mode == .distance {
            let normal = NSPoint(x: -sin(geometry.angle), y: cos(geometry.angle))
            let support = abs(normal.x) * size.width / 2 + abs(normal.y) * size.height / 2 + 16
            above = NSRect(x: center.x + normal.x * support - size.width / 2, y: center.y + normal.y * support - size.height / 2, width: size.width, height: size.height)
            below = NSRect(x: center.x - normal.x * support - size.width / 2, y: center.y - normal.y * support - size.height / 2, width: size.width, height: size.height)
        } else {
            above = NSRect(x: center.x - size.width / 2, y: geometry.bounds.maxY + 16, width: size.width, height: size.height)
            below = NSRect(x: center.x - size.width / 2, y: geometry.bounds.minY - 16 - size.height, width: size.width, height: size.height)
        }
        let area = workArea.insetBy(dx: 16, dy: 16)
        return [above, below].first { area.contains($0) && !$0.intersects(toolbarFrame) } ?? clamped(above, to: area)
    }
    var displayFrame: NSRect {
        if isPlacing { return desktopArea.integral }
        return geometry.bounds.insetBy(dx: -40, dy: -40).union(readoutFrame.insetBy(dx: -12, dy: -12)).union(toolbarFrame.insetBy(dx: -12, dy: -12)).integral
    }
    private func clamped(_ rect: NSRect, to area: NSRect) -> NSRect {
        NSRect(x: min(max(rect.minX, area.minX), max(area.minX, area.maxX - rect.width)), y: min(max(rect.minY, area.minY), max(area.minY, area.maxY - rect.height)), width: rect.width, height: rect.height)
    }
    func contains(_ screen: NSPoint) -> Bool {
        if toolbarFrame.contains(screen) { return true }
        guard hasMeasurement || isDragging else { return false }
        if readoutFrame.contains(screen) { return true }
        if let _ = anchor(at: screen) { return true }
        if mode == .distance { return geometry.distanceToLine(screen) <= 8 }
        return geometry.bounds.insetBy(dx: -7, dy: -7).contains(screen)
    }
    private func anchor(at point: NSPoint) -> Drag? {
        var candidates: [(Drag, NSPoint)] = [(.start, geometry.start), (.end, geometry.end)]
        if mode == .size {
            candidates += [(.crossA, NSPoint(x: geometry.start.x, y: geometry.end.y)), (.crossB, NSPoint(x: geometry.end.x, y: geometry.start.y))]
        }
        func distance(_ candidate: (Drag, NSPoint)) -> CGFloat { hypot(point.x - candidate.1.x, point.y - candidate.1.y) }
        guard let closest = candidates.min(by: { distance($0) < distance($1) }), distance(closest) <= 12 else { return nil }
        return closest.0
    }
    func setMode(_ mode: ScreenMeasureMode) {
        if self.mode != mode { selected = .end }
        self.mode = mode; onGeometryChange?()
    }
    func beginPlacement(clear: Bool = false) {
        if !isPlacing || clear { backup = clear || !hasMeasurement ? nil : geometry }
        if clear { hasMeasurement = false }
        isPlacing = true; isDragging = false; pointer = nil; copiedUntil = 0
        onGeometryChange?()
    }
    func cancelOrClose() {
        if isPlacing, let backup {
            geometry = backup; self.backup = nil; hasMeasurement = true; isPlacing = false; isDragging = false
            onGeometryChange?()
        } else { onClose?() }
    }
    func copyMeasurement() {
        guard hasMeasurement && !isPlacing else { return }
        if let onCopy { onCopy(measurementText) }
        else { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(measurementText, forType: .string) }
        copiedUntil = ProcessInfo.processInfo.systemUptime + 1.8
        needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in self?.needsDisplay = true }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .cursorUpdate, .mouseMoved, .mouseEnteredAndExited], owner: self)
        addTrackingArea(area); tracking = area
    }
    override func cursorUpdate(with event: NSEvent) { updatePointer(event) }
    override func mouseMoved(with event: NSEvent) { updatePointer(event) }
    override func mouseExited(with event: NSEvent) { restoreMeasurementCursor(); hovered = nil; pointer = nil; needsDisplay = true }
    fileprivate func restoreMeasurementCursor() {
        if NSCursor.current == Self.measurementCursor { NSCursor.arrow.set() }
    }
    private func location(_ event: NSEvent) -> NSPoint { window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation }
    private func updateCursor(at point: NSPoint) {
        if isDragging {
            if drag == .toolbar || drag == .body { NSCursor.closedHand.set() }
            else { Self.measurementCursor.set() }
        } else if Control.allCases.contains(where: { controlRect($0).contains(point) }) {
            NSCursor.pointingHand.set()
        } else if toolbarFrame.contains(point) {
            NSCursor.openHand.set()
        } else if isPlacing || anchor(at: point) != nil {
            Self.measurementCursor.set()
        } else {
            NSCursor.openHand.set()
        }
    }
    private func updatePointer(_ event: NSEvent) {
        let point = location(event)
        let previous = pointer
        let previousControl = hovered
        hovered = Control.allCases.first { controlRect($0).contains(point) }
        pointer = point
        updateCursor(at: point)
        let origin = window?.frame.origin ?? displayFrame.origin
        if previousControl != hovered { setNeedsDisplay(toolbarFrame.insetBy(dx: -12, dy: -12).offsetBy(dx: -origin.x, dy: -origin.y)) }
        if isPlacing {
            for position in [previous, point].compactMap({ $0 }) {
                setNeedsDisplay(NSRect(x: position.x - 176 - origin.x, y: position.y - 48 - origin.y, width: 352, height: 128))
            }
        }
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeKey(); window?.makeFirstResponder(self)
        let point = location(event)
        if let control = Control.allCases.first(where: { controlRect($0).contains(point) }) {
            switch control {
            case .distance: setMode(.distance)
            case .size: setMode(.size)
            case .new: beginPlacement()
            case .copy: copyMeasurement()
            case .unit: physicalPixels.toggle(); onGeometryChange?()
            case .close: onClose?()
            }
            return
        }
        dragOrigin = point; initialGeometry = geometry; initialToolbarOrigin = toolbarFrame.origin
        if toolbarFrame.contains(point) { drag = .toolbar }
        else if isPlacing {
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) { workArea = screen.visibleFrame; toolbarOrigin = nil }
            geometry = ScreenRulerGeometry(start: point, end: point); drag = .creation
        } else { drag = anchor(at: point) ?? .body; selected = drag }
        isDragging = true; updateCursor(at: point); onGeometryChange?()
    }
    override func mouseDragged(with event: NSEvent) {
        guard isDragging, let original = initialGeometry else { return }
        let point = location(event)
        let dx = point.x - dragOrigin.x, dy = point.y - dragOrigin.y
        let shift = event.modifierFlags.contains(.shift)
        switch drag {
        case .toolbar: toolbarOrigin = NSPoint(x: initialToolbarOrigin.x + dx, y: initialToolbarOrigin.y + dy)
        case .body: geometry = original.translated(x: dx, y: dy)
        case .creation:
            geometry.end = point
            if shift { constrainEnd(anchor: geometry.start, point: point) }
        case .start, .end:
            geometry = original
            let anchor = drag == .start ? original.start : original.end
            let target = NSPoint(x: anchor.x + dx, y: anchor.y + dy)
            if mode == .distance { geometry.moveEnd(to: target, movingStart: drag == .start, snap: shift) }
            else if drag == .start { geometry.start = target } else { geometry.end = target }
        case .crossA: geometry = original; geometry.start.x += dx; geometry.end.y += dy
        case .crossB: geometry = original; geometry.end.x += dx; geometry.start.y += dy
        }
        if drag != .toolbar, let screen = NSScreen.screens.first(where: { $0.frame.contains(geometry.midpoint) }), screen.visibleFrame != workArea {
            workArea = screen.visibleFrame; toolbarOrigin = nil
        }
        onGeometryChange?()
        updateCursor(at: point)
    }
    private func constrainEnd(anchor: NSPoint, point: NSPoint) {
        if mode == .distance { geometry.moveEnd(to: point, movingStart: false, snap: true) }
        else {
            let side = max(abs(point.x - anchor.x), abs(point.y - anchor.y))
            geometry.end = NSPoint(x: anchor.x + (point.x < anchor.x ? -side : side), y: anchor.y + (point.y < anchor.y ? -side : side))
        }
    }
    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        if drag == .creation, geometry.length >= 0.5 {
            hasMeasurement = true; isPlacing = false; backup = nil; selected = .end
        }
        isDragging = false; initialGeometry = nil; onGeometryChange?()
        updatePointer(event)
    }
    override func keyDown(with event: NSEvent) {
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if event.keyCode == 53 { cancelOrClose(); return }
        if key == "n" { beginPlacement(); return }
        if key == "l" { setMode(.distance); return }
        if key == "r" { setMode(.size); return }
        if key == "c" { copyMeasurement(); return }
        if event.keyCode == 48 { selected = selected == .start ? .end : .start; needsDisplay = true; return }
        guard hasMeasurement && !isPlacing else { return }
        let anchor = selected == .start ? geometry.start : geometry.end
        let scale = physicalPixels ? NSScreen.screens.first(where: { $0.frame.contains(anchor) })?.backingScaleFactor ?? 1 : 1
        let step: CGFloat = (event.modifierFlags.contains(.shift) ? 10 : 1) / scale
        var offset = NSPoint.zero
        switch event.keyCode {
        case 123: offset.x = -step
        case 124: offset.x = step
        case 125: offset.y = -step
        case 126: offset.y = step
        default: super.keyDown(with: event); return
        }
        switch selected {
        case .start: geometry.start.x += offset.x; geometry.start.y += offset.y
        case .end: geometry.end.x += offset.x; geometry.end.y += offset.y
        case .crossA: geometry.start.x += offset.x; geometry.end.y += offset.y
        case .crossB: geometry.end.x += offset.x; geometry.start.y += offset.y
        default: geometry = geometry.translated(x: offset.x, y: offset.y)
        }
        onGeometryChange?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let origin = window?.frame.origin ?? displayFrame.origin
        context.saveGState(); defer { context.restoreGState() }
        context.translateBy(x: -origin.x, y: -origin.y)
        if isPlacing { NSColor.black.withAlphaComponent(0.025).setFill(); desktopArea.fill() }
        if hasMeasurement || (isDragging && drag == .creation) { drawMeasurement(); drawReadout() }
        if isPlacing && !isDragging, let pointer, !toolbarFrame.contains(pointer) {
            let pointerArea = NSScreen.screens.first { $0.frame.contains(pointer) }?.visibleFrame ?? workArea
            let hint = NSRect(x: min(pointer.x + 20, pointerArea.maxX - 156), y: min(pointer.y + 20, pointerArea.maxY - 36), width: 140, height: 28)
            surface(hint, radius: 7)
            label(tr("拖动以测量", "Drag to measure"), rect: hint.insetBy(dx: 10, dy: 7), size: 10, color: paper)
        }
        drawToolbar()
        setAccessibilityValue(hasMeasurement ? measurementText : tr("拖动屏幕开始测量", "Drag on screen to measure"))
    }
    private func drawMeasurement() {
        if mode == .distance {
            stroke(geometry.start, geometry.end, color: .black.withAlphaComponent(0.6), width: 3)
            stroke(geometry.start, geometry.end, color: orange, width: 1)
            drawAnchor(geometry.start, name: "A", active: selected == .start)
            drawAnchor(geometry.end, name: "B", active: selected == .end)
        } else {
            let b = geometry.bounds
            orange.withAlphaComponent(0.04).setFill(); b.fill()
            NSColor.black.withAlphaComponent(0.45).setStroke(); let under = NSBezierPath(rect: b); under.lineWidth = 3; under.stroke()
            orange.setStroke(); let edge = NSBezierPath(rect: b); edge.lineWidth = 1; edge.setLineDash([5, 4], count: 2, phase: 0); edge.stroke()
            let corners: [(Drag, NSPoint)] = [(.start, geometry.start), (.end, geometry.end), (.crossA, NSPoint(x: geometry.start.x, y: geometry.end.y)), (.crossB, NSPoint(x: geometry.end.x, y: geometry.start.y))]
            for (corner, point) in corners {
                let rect = NSRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
                (corner == selected ? orange : NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1)).setFill(); rect.fill()
                orange.setStroke(); NSBezierPath(rect: rect).stroke()
            }
        }
    }
    private func drawAnchor(_ point: NSPoint, name: String?, active: Bool) {
        let ring = NSBezierPath(ovalIn: NSRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10))
        NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1).setFill(); ring.fill()
        orange.setStroke(); ring.lineWidth = active ? 1.8 : 1; ring.stroke()
        orange.setFill(); NSBezierPath(ovalIn: NSRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2)).fill()
        if let name {
            let closeAnchors = geometry.length < 48
            let tag = NSRect(x: point.x + (closeAnchors && name == "A" ? -36 : 16), y: point.y + (closeAnchors ? -9 : 10), width: 20, height: 18)
            surface(tag, radius: 4)
            label(name, rect: tag.insetBy(dx: 3, dy: 3), size: 8, color: paper, weight: .semibold, alignment: .center)
        }
    }
    private func drawReadout() {
        let rect = readoutFrame
        surface(rect, radius: 10)
        label(mode == .distance ? tr("距离", "DISTANCE") : tr("宽 × 高", "WIDTH × HEIGHT"), rect: NSRect(x: rect.minX + 16, y: rect.maxY - 22, width: rect.width - 32, height: 12), size: 8, color: orange, weight: .semibold)
        let text = mode == .distance ? number(lengthValue) : "\(number(sizeValues.width)) × \(number(sizeValues.height))"
        let width = ceil((text as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .medium)]).width)
        label(text, rect: NSRect(x: rect.minX + 16, y: rect.minY + 12, width: width, height: 25), size: 20, color: paper, weight: .medium)
        label(unit, rect: NSRect(x: rect.minX + 16 + width + 6, y: rect.minY + 16, width: 24, height: 14), size: 10, color: muted)
        if mode == .distance { label(angleLabel, rect: NSRect(x: rect.maxX - 74, y: rect.maxY - 22, width: 58, height: 12), size: 9, color: muted, alignment: .right) }
    }
    private func drawToolbar() {
        let b = toolbarFrame
        surface(b, radius: 16)
        orange.setFill(); NSBezierPath(roundedRect: NSRect(x: b.minX + 16, y: b.maxY - 26, width: 3, height: 9), xRadius: 1.5, yRadius: 1.5).fill()
        label("MEASURE", rect: NSRect(x: b.minX + 26, y: b.maxY - 28, width: 120, height: 14), size: 10, color: paper, weight: .semibold, kern: 1.8)
        NSColor.white.withAlphaComponent(0.055).setFill()
        NSBezierPath(roundedRect: NSRect(x: b.minX + 16, y: b.minY + 32, width: 216, height: 32), xRadius: 8, yRadius: 8).fill()
        for control in Control.allCases {
            let rect = controlRect(control)
            let active = (control == .distance && mode == .distance) || (control == .size && mode == .size)
            if active || hovered == control {
                (active ? orange : NSColor.white.withAlphaComponent(0.08)).setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6).fill()
            }
            let color: NSColor = active ? NSColor(calibratedWhite: 0.08, alpha: 1) : control == .copy && (!hasMeasurement || isPlacing) ? muted.withAlphaComponent(0.35) : paper
            if control == .unit { label(unit, rect: rect.insetBy(dx: 0, dy: 4), size: 10, color: muted, alignment: .center) }
            else if control == .distance || control == .size {
                icon(control == .distance ? "arrow.up.right" : "rectangle.dashed", rect: NSRect(x: rect.minX + 12, y: rect.midY - 6, width: 12, height: 12), color: color)
                label(control == .distance ? tr("测距", "Distance") : tr("宽高", "Size"), rect: NSRect(x: rect.minX + 32, y: rect.midY - 7, width: rect.width - 38, height: 14), size: 11, color: color, weight: .medium)
            } else {
                let symbol = control == .new ? "plus.viewfinder" : control == .copy ? "doc.on.doc" : "xmark"
                icon(symbol, rect: NSRect(x: rect.midX - 6, y: rect.midY - 6, width: 12, height: 12), color: color)
            }
        }
        let hint: String
        if ProcessInfo.processInfo.systemUptime < copiedUntil { hint = tr("已复制测量结果", "Measurement copied") }
        else if isPlacing { hint = tr("拖动屏幕开始 · Shift 约束 · Esc 取消", "Drag to measure · Shift to constrain · Esc to cancel") }
        else { hint = tr("拖动锚点微调 · N 重测 · C 复制", "Drag anchors to adjust · N new · C copy") }
        label(hint, rect: NSRect(x: b.minX + 16, y: b.minY + 11, width: b.width - 32, height: 12), size: 9, color: muted)
    }
    private func surface(_ rect: NSRect, radius: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.24); shadow.shadowBlurRadius = 10; shadow.shadowOffset = NSSize(width: 0, height: -3); shadow.set()
        NSColor(srgbRed: 0.075, green: 0.085, blue: 0.11, alpha: 0.97).setFill(); path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.12).setStroke(); path.lineWidth = 0.75; path.stroke()
    }
    private func stroke(_ a: NSPoint, _ b: NSPoint, color: NSColor, width: CGFloat) {
        let path = NSBezierPath(); path.move(to: a); path.line(to: b); color.setStroke(); path.lineWidth = width; path.stroke()
    }
    private func icon(_ symbol: String, rect: NSRect, color: NSColor) {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium)) else { return }
        let tinted = NSImage(size: rect.size, flipped: false) { bounds in image.draw(in: bounds); color.setFill(); bounds.fill(using: .sourceAtop); return true }
        tinted.draw(in: rect)
    }
    private func label(_ text: String, rect: NSRect, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular, alignment: NSTextAlignment = .left, kern: CGFloat = 0) {
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = alignment; paragraph.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: rect, withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph, .kern: kern])
    }
}
