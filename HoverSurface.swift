import AppKit

final class HoverSurface: NSView {
    override var isFlipped: Bool { true }
    var onHover: ((Bool) -> Void)?
    var onDragStart: (() -> Void)?
    var onDragEnd: (() -> Void)?
    var anchorRight = true { didSet { needsLayout = true } }
    var expanded = false
    var card: QuotaCardView!
    var capsule: QuotaCapsuleView!
    private var tracking: NSTrackingArea?
    private var isResizing = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layer?.masksToBounds = true
        autoresizingMask = [.width, .height]
        layerContentsRedrawPolicy = .duringViewResize
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(motionPreferenceChanged(_:)),
                                                           name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshFloatingEffects()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        card?.needsDisplay = true
        capsule?.needsDisplay = true
        card?.subviews.forEach { $0.needsDisplay = true }
        refreshFloatingEffects()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let card, !card.isHidden, card.alphaValue > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.cgContext.setAlpha(card.alphaValue)
        drawQuotaSurface(bounds, radius: min(20, bounds.height / 2))
        NSGraphicsContext.restoreGraphicsState()
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking = tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(tracking!)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        var view: NSView? = hit
        while let candidate = view, candidate !== self {
            if candidate is NSButton { return candidate }
            view = candidate.superview
        }
        return self
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func mouseDown(with event: NSEvent) {
        beginDrag(with: event)
    }
    private func beginDrag(with event: NSEvent) {
        // Never start window dragging from a control, even if an event reaches
        // this fallback through another view during a transition.
        if let card = card,
           let button = card.button(at: card.convert(event.locationInWindow, from: nil)) {
            if button.isEnabled { button.mouseDown(with: event) }
            return
        }
        onDragStart?()
        guard let window = window else { onDragEnd?(); return }
        let start = NSEvent.mouseLocation
        let origin = window.frame.origin
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { break }
            let current = NSEvent.mouseLocation
            window.setFrameOrigin(NSPoint(x: origin.x + current.x - start.x,
                                          y: origin.y + current.y - start.y))
        }
        onDragEnd?()
    }
    override func rightMouseDown(with event: NSEvent) { onHover?(true) }
    override func layout() {
        super.layout()
        if let card = card { card.setFrameOrigin(NSPoint(x: anchorRight ? bounds.width - card.frame.width : 0, y: 0)) }
        if let capsule = capsule { capsule.setFrameOrigin(NSPoint(x: anchorRight ? bounds.width - capsule.frame.width : 0, y: 0)) }
        needsDisplay = true
        refreshFloatingEffects()
    }
    @objc private func motionPreferenceChanged(_ notification: Notification) { refreshFloatingEffects() }
    func refreshFloatingEffects() {
        let visible = !expanded && !isResizing && window?.isVisible == true
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let animates = capsule?.state.animatesFloatingEffect == true
        capsule?.updateEffectActivity(visible: visible, animates: animates && !reduceMotion)
    }
    func setFloatingEffect(_ effect: FloatingEffect) {
        capsule.update(state: capsule.state, effect: effect)
        needsLayout = true
    }
    func update(state: QuotaDisplayState, target: AnyObject?, refresh: Selector?, pin: Selector?, more: Selector?, hide: Selector?,
                update: Selector? = nil, effect: FloatingEffect = .classic) {
        card?.removeFromSuperview()
        card = QuotaCardView(state: state, target: target, refresh: refresh, pin: pin, more: more, hide: hide, update: update)
        if let capsule {
            capsule.update(state: state, effect: effect)
        } else {
            capsule = QuotaCapsuleView(state: state, effect: effect)
            capsule.onDrag = { [weak self] event in self?.beginDrag(with: event) }
            capsule.wantsLayer = true
            addSubview(capsule)
        }
        card.onDrag = { [weak self] event in self?.beginDrag(with: event) }
        card.wantsLayer = true
        card.alphaValue = expanded ? 1 : 0
        capsule.alphaValue = expanded ? 0 : 1
        card.isHidden = !expanded
        capsule.isHidden = expanded
        addSubview(card, positioned: .below, relativeTo: capsule)
        needsLayout = true
        refreshFloatingEffects()
    }
    func prepareImmediateLayout(expand: Bool) {
        isResizing = expanded || expand
        expanded = expand
        if isResizing { refreshFloatingEffects() }
        card.isHidden = false; capsule.isHidden = false
        layer?.cornerRadius = expand ? 20 : 0
    }
    func finishImmediateLayout() {
        isResizing = false
        card.isHidden = !expanded; capsule.isHidden = expanded
        for view in card.subviews {
            view.alphaValue = 1
            view.layer?.setAffineTransform(.identity)
        }
        needsDisplay = true
        needsLayout = true
        refreshFloatingEffects()
    }
}
