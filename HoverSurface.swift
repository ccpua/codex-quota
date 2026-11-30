import AppKit
import QuartzCore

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
    let perimeterParticles = QuotaPerimeterParticles()
    private let perimeterOverlay = QuotaParticleOverlay(frame: .zero)
    private var isResizing = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layer?.masksToBounds = true; layer?.cornerRadius = QuotaCapsuleView.height / 2
        autoresizingMask = [.width, .height]
        layerContentsRedrawPolicy = .duringViewResize
        perimeterOverlay.frame = bounds
        perimeterOverlay.autoresizingMask = [.width, .height]
        // A layer-hosting view keeps the animation layers separate from AppKit's backing layers.
        perimeterOverlay.layer = perimeterParticles.layer
        perimeterOverlay.wantsLayer = true
        addSubview(perimeterOverlay)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(perimeterEnvironmentChanged(_:)),
                                                           name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshPerimeterParticles()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        card?.needsDisplay = true
        capsule?.needsDisplay = true
        card?.subviews.forEach { $0.needsDisplay = true }
        refreshPerimeterParticles()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) { drawQuotaSurface(bounds, radius: min(20, bounds.height / 2)) }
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
        refreshPerimeterParticles()
    }
    @objc private func perimeterEnvironmentChanged(_ notification: Notification) { refreshPerimeterParticles() }
    func refreshPerimeterParticles() {
        guard !expanded, !isResizing, window?.isVisible == true else {
            perimeterParticles.stop()
            return
        }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        perimeterParticles.update(in: bounds, isDark: isDark,
                                  reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
    func update(state: QuotaDisplayState, target: AnyObject?, refresh: Selector?, pin: Selector?, more: Selector?, hide: Selector?, update: Selector? = nil) {
        card?.removeFromSuperview(); capsule?.removeFromSuperview()
        card = QuotaCardView(state: state, target: target, refresh: refresh, pin: pin, more: more, hide: hide, update: update)
        capsule = QuotaCapsuleView(state: state)
        card.onDrag = { [weak self] event in self?.beginDrag(with: event) }
        capsule.onDrag = { [weak self] event in self?.beginDrag(with: event) }
        card.wantsLayer = true; capsule.wantsLayer = true
        card.alphaValue = expanded ? 1 : 0
        capsule.alphaValue = expanded ? 0 : 1
        card.isHidden = !expanded
        capsule.isHidden = expanded
        addSubview(card, positioned: .below, relativeTo: perimeterOverlay)
        addSubview(capsule, positioned: .below, relativeTo: perimeterOverlay)
        needsLayout = true
    }
    func prepareImmediateLayout(expand: Bool) {
        isResizing = true
        perimeterParticles.stop()
        expanded = expand
        card.isHidden = false; capsule.isHidden = false
        layer?.cornerRadius = expand ? 20 : QuotaCapsuleView.height / 2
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
        refreshPerimeterParticles()
    }
}

private final class QuotaParticleOverlay: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class QuotaPerimeterParticles {
    private static let darkNeon: [CGColor] = [
        CGColor(srgbRed: 0.35, green: 0.93, blue: 0.76, alpha: 1),
        CGColor(srgbRed: 0.40, green: 0.84, blue: 1.00, alpha: 1),
        CGColor(srgbRed: 0.72, green: 0.59, blue: 1.00, alpha: 1),
        CGColor(srgbRed: 1.00, green: 0.48, blue: 0.78, alpha: 1),
        CGColor(srgbRed: 1.00, green: 0.83, blue: 0.41, alpha: 1)
    ]
    private static let lightNeon: [CGColor] = [
        CGColor(srgbRed: 0.00, green: 0.56, blue: 0.45, alpha: 1),
        CGColor(srgbRed: 0.00, green: 0.49, blue: 0.71, alpha: 1),
        CGColor(srgbRed: 0.47, green: 0.32, blue: 0.83, alpha: 1),
        CGColor(srgbRed: 0.78, green: 0.25, blue: 0.53, alpha: 1),
        CGColor(srgbRed: 0.69, green: 0.41, blue: 0.10, alpha: 1)
    ]
    let layer = CALayer()
    private let dots: [CALayer]
    private var isDark = false
    private var reduceMotion = false
    private var size = CGSize.zero
    private var isRunning = false
    private let trailLength = 3

    init() {
        let sizes: [CGFloat] = [3.6, 2.4, 1.6]
        let opacities: [Float] = [1, 0.68, 0.43]
        dots = (0..<3).flatMap { _ in
            zip(sizes, opacities).map { size, opacity in
                let dot = CALayer()
                dot.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                dot.cornerRadius = size / 2
                dot.opacity = opacity
                dot.isHidden = true
                dot.shadowPath = CGPath(ellipseIn: dot.bounds, transform: nil)
                dot.shadowOffset = .zero
                dot.shadowRadius = 2.5
                dot.shadowOpacity = 0.78
                return dot
            }
        }
        layer.isHidden = true
        dots.forEach { layer.addSublayer($0) }
    }

    func update(in bounds: CGRect, isDark: Bool, reduceMotion: Bool) {
        let inset: CGFloat = 3.5
        guard bounds.width > 2 * inset, bounds.height > 2 * inset else { stop(); return }
        let needsPath = !isRunning || size != bounds.size || self.reduceMotion != reduceMotion
        guard needsPath || self.isDark != isDark else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        self.isDark = isDark
        updateNeon(reduceMotion: reduceMotion)
        guard needsPath else { return }

        isRunning = true
        size = bounds.size
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.isHidden = false
        self.reduceMotion = reduceMotion
        let track = layer.bounds.insetBy(dx: inset, dy: inset)
        let radius = min(20 - inset, track.width / 2, track.height / 2)
        let path = CGPath(roundedRect: track, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let perimeter = 2 * (track.width + track.height - 4 * radius) + 2 * .pi * radius
        let duration = max(3.3, TimeInterval(perimeter / 85))
        let start = CACurrentMediaTime() - duration
        let stillPositions = [CGPoint(x: track.midX, y: track.maxY), CGPoint(x: track.minX, y: track.midY), CGPoint(x: track.maxX, y: track.midY)]
        for (index, dot) in dots.enumerated() {
            let group = index / trailLength
            let trail = index % trailLength
            dot.removeAnimation(forKey: "orbit")
            dot.position = stillPositions[group]
            dot.isHidden = reduceMotion && trail != 0
            guard !reduceMotion else { continue }
            let orbit = CAKeyframeAnimation(keyPath: "position")
            orbit.path = path
            orbit.calculationMode = .paced
            orbit.duration = duration
            orbit.repeatCount = .infinity
            orbit.beginTime = dot.convertTime(start, from: nil) - Double(group) * duration / Double(stillPositions.count) + Double(trail) * 0.075
            dot.add(orbit, forKey: "orbit")
        }
    }

    private func updateNeon(reduceMotion: Bool) {
        let colors = isDark ? Self.darkNeon : Self.lightNeon
        let cycle = colors + [colors[0]]
        let duration: CFTimeInterval = 6.0
        let start = CACurrentMediaTime() - duration
        for (index, dot) in dots.enumerated() {
            dot.removeAnimation(forKey: "neon")
            dot.backgroundColor = colors[0]
            dot.shadowColor = colors[0]
            guard !reduceMotion else { continue }

            let neon = CAAnimationGroup()
            neon.animations = ["backgroundColor", "shadowColor"].map { keyPath in
                let tint = CAKeyframeAnimation(keyPath: keyPath)
                tint.values = cycle
                tint.calculationMode = .linear
                tint.duration = duration
                return tint
            }
            neon.duration = duration
            neon.repeatCount = .infinity
            // Each group starts at a different hue, with its tail following slightly behind.
            let groupPhase = Double(index / trailLength) * duration / Double(dots.count / trailLength)
            let trailDelay = Double(index % trailLength) * 0.075
            neon.beginTime = dot.convertTime(start, from: nil) - groupPhase + trailDelay
            dot.add(neon, forKey: "neon")
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.isHidden = true
        for dot in dots {
            dot.isHidden = true
            dot.removeAllAnimations()
        }
        CATransaction.commit()
    }
}
