import AppKit
import CoreText
import QuartzCore

enum FloatingEffect: String, CaseIterable {
    case classic
    case storm
    case reactor
    case aurora
    case pixel
    case blackHole
    case prism
    case warpGate
    case jellyfish
    case foxfire

    static let preferenceKey = "floatingWindowEffect"
    static let fullReadout = "100"
    static let pixelRate: Double = 10

    static func selected(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .classic
    }

    var title: String {
        switch self {
        case .classic: return tr("经典圆环", "Classic Ring")
        case .storm: return tr("雷暴电弧", "Thunder Arc")
        case .reactor: return tr("熔核仪表", "Reactor Gauge")
        case .aurora: return tr("极光流体", "Liquid Aurora")
        case .pixel: return tr("像素脉冲", "Pixel Pulse")
        case .blackHole: return tr("引力黑洞", "Gravitational Lens")
        case .prism: return tr("棱晶绽放", "Prism Bloom")
        case .warpGate: return tr("超空间跃迁", "Hyperspace Gate")
        case .jellyfish: return tr("幽海水母", "Abyssal Jellyfish")
        case .foxfire: return tr("九尾狐火", "Nine-Tailed Foxfire")
        }
    }

    func fittingSize(classicDiameter: CGFloat) -> NSSize {
        switch self {
        case .classic:
            return NSSize(width: classicDiameter, height: classicDiameter)
        case .storm, .reactor, .aurora, .pixel, .blackHole, .prism, .warpGate, .jellyfish, .foxfire:
            let diameter = max(76, classicDiameter + 21)
            return NSSize(width: diameter, height: diameter)
        }
    }
}

struct FloatingEffectFrame: Equatable {
    let effect: FloatingEffect
    let label: String
    let remaining: Int
    let visible: Bool
    let animates: Bool
    var darkDial = true
    var warning = false
    var showsPeriod = false
}

final class FloatingEffectRenderer: NSView {
    override var isFlipped: Bool { true }
    private(set) var currentFrame: FloatingEffectFrame?
    private(set) var elapsed: TimeInterval = 0
    var onFrame: ((TimeInterval) -> Void)?
    private var artwork: FloatingEffectArtwork?
    private let neon = FloatingNeonView(frame: .zero)
    private var previousFrameTime: TimeInterval?
    private var invalidateFrameSource: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        neon.wantsLayer = true
        neon.frame = bounds
        neon.autoresizingMask = [.width, .height]
        addSubview(neon)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var numberBottom: CGFloat? {
        guard let artwork else { return nil }
        let extent = artwork.radius + (artwork.effect == .classic ? 28 : 45)
        let scale = min(bounds.width, bounds.height) / (2 * extent)
        let digits = artwork.label.compactMap(\.wholeNumberValue)
        let pixelNumber = artwork.effect == .pixel && !digits.isEmpty && digits.count == artwork.label.count
        let halfHeight: CGFloat = pixelNumber ? 3.5 * (digits.count < 3 ? 5.5 : 4.4) : artwork.glyph.height / 2
        return bounds.midY + artwork.numberShift * scale - halfHeight * scale
    }

    var numberOffset: CGFloat {
        guard let artwork else { return 0 }
        let extent = artwork.radius + (artwork.effect == .classic ? 28 : 45)
        return artwork.numberShift * min(bounds.width, bounds.height) / (2 * extent)
    }

    func update(_ frame: FloatingEffectFrame) {
        guard currentFrame != frame else { return }
        let old = currentFrame
        currentFrame = frame
        if old?.effect != frame.effect {
            elapsed = 0
            previousFrameTime = nil
        }
        if old?.effect != frame.effect || old?.label != frame.label || old?.remaining != frame.remaining
            || old?.darkDial != frame.darkDial || old?.warning != frame.warning || old?.showsPeriod != frame.showsPeriod {
            artwork = FloatingEffectArtwork(frame: frame)
            neon.artwork = artwork
            neon.elapsed = elapsed
            neon.needsDisplay = true
            needsDisplay = true
        }
        updateFrameSource()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateFrameSource()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed {
            needsDisplay = true
            neon.needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        artwork?.drawFace(in: bounds, context: context)
    }

    private func updateFrameSource() {
        guard currentFrame?.animates == true, window?.isVisible == true else {
            invalidateFrameSource?()
            invalidateFrameSource = nil
            previousFrameTime = nil
            return
        }
        guard invalidateFrameSource == nil else { return }
        if #available(macOS 14, *) {
            let target = FrameTarget(renderer: self)
            let link = displayLink(target: target, selector: #selector(FrameTarget.tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            invalidateFrameSource = { link.invalidate() }
        } else {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                self?.animate(at: CACurrentMediaTime())
            }
            RunLoop.main.add(timer, forMode: .common)
            invalidateFrameSource = { timer.invalidate() }
        }
    }

    private func animate(at time: TimeInterval) {
        if let previousFrameTime {
            let priorElapsed = elapsed
            elapsed += max(0, time - previousFrameTime)
            if currentFrame?.effect != .pixel || Int(priorElapsed * FloatingEffect.pixelRate) != Int(elapsed * FloatingEffect.pixelRate) {
                neon.elapsed = elapsed
                neon.needsDisplay = true
            }
        }
        previousFrameTime = time
        onFrame?(time)
    }

    deinit { invalidateFrameSource?() }

    @available(macOS 14, *)
    private final class FrameTarget: NSObject {
        weak var renderer: FloatingEffectRenderer?
        init(renderer: FloatingEffectRenderer) { self.renderer = renderer }
        @objc func tick(_ link: CADisplayLink) { renderer?.animate(at: link.timestamp) }
    }
}

private final class FloatingNeonView: NSView {
    override var isFlipped: Bool { true }
    var artwork: FloatingEffectArtwork?
    var elapsed: TimeInterval = 0

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        artwork?.drawNeon(in: bounds, context: context, time: CGFloat(elapsed))
    }
}

private struct FloatingEffectArtwork {
    let effect: FloatingEffect
    let darkDial: Bool
    let warning: Bool
    let numberShift: CGFloat
    let label: String
    let amount: CGFloat
    let line: CTLine
    let glyph: CGRect
    let radius: CGFloat
    private static let turn = 2 * CGFloat.pi
    private static let top = -CGFloat.pi / 2
    private static let standardFont = NSFont.systemFont(ofSize: 39, weight: .bold)
    private static let pixelFont = NSFont.monospacedSystemFont(ofSize: 38, weight: .bold)
    private static let referenceRadius: CGFloat = {
        // A full readout sets the same scale for every animated design.
        let line = readoutLine(FloatingEffect.fullReadout, font: standardFont)
        let advance = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let inkHeight = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).height
        return ceil(hypot(advance, inkHeight) / 2 + 21)
    }()

    init(frame: FloatingEffectFrame) {
        effect = frame.effect
        label = frame.label
        darkDial = frame.darkDial
        warning = frame.warning
        numberShift = frame.showsPeriod ? 6 : 0
        amount = CGFloat(frame.remaining) / 100
        let isPixel = effect == .pixel
        let enlarged = Int(frame.label).map { $0 < 100 } == true
        let font: NSFont
        if isPixel {
            font = enlarged ? NSFont.monospacedSystemFont(ofSize: 51, weight: .bold) : Self.pixelFont
        } else {
            font = enlarged ? NSFont.systemFont(ofSize: 52, weight: .bold) : Self.standardFont
        }
        line = Self.readoutLine(frame.label, font: font)
        glyph = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        radius = Self.referenceRadius
    }

    private static func readoutLine(_ label: String, font: NSFont) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]))
    }

    func drawFace(in bounds: CGRect, context: CGContext) {
        let paint = Painter(context: context, bounds: bounds, extent: radius + (effect == .classic ? 28 : 45), numberShift: numberShift)
        defer { paint.finish() }
        switch effect {
        case .classic: classicFace(paint)
        case .storm: stormFace(paint)
        case .reactor: reactorFace(paint)
        case .aurora: auroraFace(paint)
        case .pixel: pixelFace(paint)
        case .blackHole:
            core(paint, disc: [0x25182f, 0x100c1c, 0x04040b], track: 0x483345,
                 rim: [0xce4868, 0xffac6a, 0xffe1b6], ink: 0xfff4e8)
        case .prism:
            core(paint, disc: [0x31336c, 0x171534, 0x100f25], track: 0x483e69,
                 rim: [0x9976ff, 0x7bebff, 0xf6c9ff], ink: 0xf6f5ff)
        case .warpGate:
            core(paint, disc: [0x123653, 0x0a172b, 0x060e1c], track: 0x294559,
                 rim: [0x008dd9, 0x42ffe9, 0xc0ffff], ink: 0xe8ffff)
        case .jellyfish:
            core(paint, disc: [0x39396c, 0x1e2046, 0x13132f], track: 0x464067,
                 rim: [0xa16bda, 0xf2adf4, 0x9cf4fa], ink: 0xffedff)
        case .foxfire:
            core(paint, disc: [0x581834, 0x2c101e, 0x180910], track: 0x70404a,
                 rim: [0xff3c68, 0xff983e, 0xffed97], ink: 0xfff5d9)
        }
    }

    func drawNeon(in bounds: CGRect, context: CGContext, time: CGFloat) {
        let paint = Painter(context: context, bounds: bounds, extent: radius + (effect == .classic ? 28 : 45), numberShift: numberShift)
        defer { paint.finish() }
        switch effect {
        case .storm: stormNeon(paint, time: time)
        case .reactor: reactorNeon(paint, time: time)
        case .aurora: auroraNeon(paint, time: time)
        case .pixel: pixelNeon(paint, time: time)
        case .blackHole: accretionDisk(paint, time: time)
        case .prism: crystalBloom(paint, time: time)
        case .warpGate: hyperspace(paint, time: time)
        case .jellyfish: jellyfish(paint, time: time)
        case .foxfire: foxfire(paint, time: time)
        case .classic: moonOrbit(paint, time: time)
        }
    }

    private static func polar(_ radius: CGFloat, _ angle: CGFloat) -> CGPoint {
        CGPoint(x: radius * cos(angle), y: radius * sin(angle))
    }

    private func core(_ paint: Painter, disc: [UInt32], track: UInt32, rim: [UInt32], ink: UInt32) {
        paint.disc(radius, colors: disc)
        paint.gauge(radius, amount: amount, track: track, colors: rim, halo: rim[0])
        paint.number(line, glyph: glyph, color: ink, halo: rim[0])
    }

    private struct Painter {
        let context: CGContext
        private let scale: CGFloat
        let numberShift: CGFloat
        private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
        private static let emitterGradients: [UInt32: CGGradient] = {
            let colors: [UInt32] = [0x4edfff, 0xa581ff, 0xff6dea, 0xffb675,
                                    0x56ffb8, 0x40d8ff, 0xb19aff]
            return Dictionary(uniqueKeysWithValues: colors.map { hex in
                let glow = CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                                   green: CGFloat((hex >> 8) & 255) / 255,
                                   blue: CGFloat(hex & 255) / 255, alpha: 1)
                let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
                let transparent = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)
                let gradient = CGGradient(colorsSpace: space, colors: [white, glow, transparent] as CFArray,
                                          locations: [0, 0.25, 1])!
                return (hex, gradient)
            })
        }()

        init(context: CGContext, bounds: CGRect, extent: CGFloat, numberShift: CGFloat) {
            self.context = context
            self.numberShift = numberShift
            scale = min(bounds.width, bounds.height) / (2 * extent)
            context.saveGState()
            context.translateBy(x: bounds.midX, y: bounds.midY)
            context.scaleBy(x: scale, y: scale)
            context.setLineCap(.round)
            context.setLineJoin(.round)
        }

        func finish() { context.restoreGState() }

        private func gradient(_ colors: [CGColor], locations: [CGFloat]? = nil) -> CGGradient {
            CGGradient(colorsSpace: Self.space, colors: colors as CFArray, locations: locations)!
        }

        private func shadow(_ halo: UInt32, _ blur: CGFloat, alpha: CGFloat = 1) {
            if blur > 0 {
                context.setShadow(offset: .zero, blur: blur * scale, color: color(halo, alpha))
            }
        }

        func inside(_ radius: CGFloat, draw: () -> Void) {
            context.saveGState()
            context.addEllipse(in: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
            context.clip()
            draw()
            context.restoreGState()
        }

        func outside(_ radius: CGFloat, draw: () -> Void) {
            context.saveGState()
            context.beginPath()
            context.addRect(context.boundingBoxOfClipPath)
            context.addEllipse(in: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
            context.clip(using: .evenOdd)
            draw()
            context.restoreGState()
        }

        func fill(_ path: CGPath, color hex: UInt32, opacity: CGFloat = 1) {
            context.setFillColor(color(hex, opacity))
            context.addPath(path)
            context.fillPath()
        }

        static func shading(_ stops: [(UInt32, CGFloat)]) -> CGGradient {
            CGGradient(colorsSpace: space, colors: stops.map { color($0.0, $0.1) } as CFArray, locations: nil)!
        }

        func shade(_ path: CGPath, with gradient: CGGradient, from start: CGPoint, to end: CGPoint) {
            context.saveGState()
            context.addPath(path)
            context.clip()
            context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.restoreGState()
        }

        static func polygon(_ vertices: [CGPoint]) -> CGPath {
            let path = CGMutablePath()
            path.addLines(between: vertices)
            path.closeSubpath()
            return path
        }

        func facet(_ vertices: [CGPoint], color hex: UInt32, opacity: CGFloat = 1) {
            fill(Self.polygon(vertices), color: hex, opacity: opacity)
        }

        func dot(_ center: CGPoint, radius: CGFloat, color hex: UInt32, opacity: CGFloat = 1) {
            context.setFillColor(color(hex, opacity))
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        }

        func star(_ center: CGPoint, size: CGFloat, color hex: UInt32, opacity: CGFloat = 1) {
            let points = (0..<8).map { index -> CGPoint in
                let r = index.isMultiple(of: 2) ? size : 0.26 * size
                let tip = FloatingEffectArtwork.polar(r, CGFloat(index) * .pi / 4)
                return CGPoint(x: center.x + tip.x, y: center.y + tip.y)
            }
            facet(points, color: hex, opacity: opacity)
        }

        func disc(_ radius: CGFloat, colors: [UInt32]) {
            inside(radius) {
                let fill = gradient(colors.map { color($0) })
                context.drawRadialGradient(fill, startCenter: CGPoint(x: -0.4 * radius, y: -0.6 * radius),
                                           startRadius: 0, endCenter: .zero, endRadius: 1.08 * radius,
                                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        }

        func arc(_ radius: CGFloat, from start: CGFloat, to end: CGFloat, color hex: UInt32,
                 opacity: CGFloat = 1, width: CGFloat, glow: CGFloat = 0, halo: UInt32? = nil) {
            guard end > start else { return }
            context.saveGState()
            shadow(halo ?? hex, glow, alpha: halo == nil ? opacity : 1)
            context.setStrokeColor(color(hex, opacity))
            context.setLineWidth(width)
            context.beginPath()
            context.addArc(center: .zero, radius: radius, startAngle: start, endAngle: end, clockwise: false)
            context.strokePath()
            context.restoreGState()
        }

        func gauge(_ radius: CGFloat, amount: CGFloat, track: UInt32, colors: [UInt32], halo: UInt32, width: CGFloat = 9.5) {
            arc(radius, from: 0, to: FloatingEffectArtwork.turn, color: track, width: width)
            guard amount > 0 else { return }
            let end = FloatingEffectArtwork.top + amount * FloatingEffectArtwork.turn
            context.saveGState()
            shadow(halo, 9)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.saveGState()
            let path = CGMutablePath()
            path.addArc(center: .zero, radius: radius, startAngle: FloatingEffectArtwork.top, endAngle: end, clockwise: false)
            context.addPath(path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1))
            context.clip()
            context.drawLinearGradient(gradient(colors.map { color($0) }),
                                       start: CGPoint(x: -radius, y: radius), end: CGPoint(x: radius, y: -radius),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.restoreGState()
            context.endTransparencyLayer()
            context.restoreGState()
        }

        func trace<Points: Collection>(_ points: Points, color hex: UInt32, opacity: CGFloat = 1,
                                       width: CGFloat, glow: CGFloat = 0) where Points.Element == CGPoint {
            guard let first = points.first else { return }
            context.saveGState()
            shadow(hex, glow, alpha: opacity)
            context.setStrokeColor(color(hex, opacity))
            context.setLineWidth(width)
            context.beginPath()
            context.move(to: first)
            for point in points.dropFirst() { context.addLine(to: point) }
            context.strokePath()
            context.restoreGState()
        }

        func emitter(_ point: CGPoint, size: CGFloat, color hex: UInt32) {
            let fill = Self.emitterGradients[hex]!
            context.drawRadialGradient(fill, startCenter: point, startRadius: 0, endCenter: point, endRadius: size * 3, options: [])
            context.setFillColor(color(0xf8fcff))
            context.fillEllipse(in: CGRect(x: point.x - size * 0.3, y: point.y - size * 0.3, width: size * 0.6, height: size * 0.6))
        }

        func fill(_ rect: CGRect, color hex: UInt32, opacity: CGFloat = 1, glow: CGFloat = 0) {
            context.saveGState()
            shadow(hex, glow)
            context.setFillColor(color(hex, opacity))
            context.fill(rect)
            context.restoreGState()
        }

        func number(_ line: CTLine, glyph: CGRect, color hex: UInt32, halo: UInt32) {
            context.saveGState()
            shadow(halo, 10)
            context.scaleBy(x: 1, y: -1)
            context.setFillColor(color(hex))
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: -glyph.midX, y: -glyph.midY + numberShift)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }
}

private func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

extension FloatingEffectArtwork {
    private static let bellShading = Painter.shading([(0xb0ffff, 0.90), (0xaa9df9, 0.70), (0x7559b9, 0.48), (0x75d8ff, 0.84)])
    private static let flameShading = Painter.shading([(0xffdc72, 1), (0xff6339, 1), (0xfd2869, 0.94), (0xcf3795, 0.60)])

    private func accretionDisk(_ paint: Painter, time: CGFloat) {
        paint.context.rotate(by: -0.24 + 0.04 * sin(time * 0.6))
        let span = radius + 34
        func orbit(_ angle: CGFloat, lane: CGFloat) -> CGPoint {
            CGPoint(x: (span + lane) * cos(angle), y: 7 + (radius * 0.45 + lane) * sin(angle))
        }
        func band(_ start: CGFloat, _ end: CGFloat, lane: CGFloat, samples: Int) -> [CGPoint] {
            (0...samples).map { orbit(start + (end - start) * CGFloat($0) / CGFloat(samples), lane: lane) }
        }
        func drawBand(_ start: CGFloat, _ end: CGFloat) {
            let middle = band(start, end, lane: 0, samples: 48)
            paint.trace(middle, color: 0xb8415a, opacity: 0.82, width: 12, glow: 7)
            paint.trace(middle, color: 0xffaf66, width: 5)
            paint.trace(band(start, end, lane: -1.6, samples: 48), color: 0xfff0ce, width: 2)
            paint.trace(band(start, end, lane: 7, samples: 48), color: 0xec895e, opacity: 0.75, width: 1.6)
        }
        paint.outside(radius + 4) {
            // Gravitational lensing produces a second image of the far side above the disk.
            let colors: [UInt32] = [0xffdfa2, 0xff9357, 0xc25463]
            for (lane, color) in colors.enumerated() {
                let arc = (0...48).map { sample -> CGPoint in
                    let angle = .pi + CGFloat(sample) * .pi / 48
                    return CGPoint(x: (radius + 7 + CGFloat(lane) * 3) * cos(angle),
                                   y: 4 + (radius + 12 + CGFloat(lane) * 4) * sin(angle))
                }
                paint.trace(arc, color: color, opacity: 1 - 0.2 * CGFloat(lane),
                            width: lane == 1 ? 5 : 2.4, glow: lane == 1 ? 5 : 0)
            }
            drawBand(.pi, Self.turn)
        }
        drawBand(0, .pi)
        for index in 0..<6 {
            let angle = time * 1.55 + CGFloat(index) * Self.turn / 6
            let lane = CGFloat(index % 3 - 1) * 4
            let points = band(angle, angle + 0.38, lane: lane, samples: 7)
            func hotStreak() {
                paint.trace(points, color: 0xffe9ae, width: 2.8)
                if index.isMultiple(of: 2) {
                    paint.emitter(points[7], size: 2.4, color: 0xffb675)
                }
            }
            if sin(angle + 0.19) < 0 {
                paint.outside(radius + 4) { hotStreak() }
            } else {
                hotStreak()
            }
        }
    }

    private func crystalBloom(_ paint: Painter, time: CGFloat) {
        let colors: [(shadow: UInt32, light: UInt32)] = [(0x5751bb, 0xb2a2ff), (0x207ca7, 0x7cf5ff),
                                                         (0x984d9f, 0xffb9f1)]
        for index in 0..<9 {
            let phase = CGFloat(index) * Self.turn / 9
            let growth = (1 + sin(time * 1.8 - 2 * phase)) / 2
            let pair = colors[index % colors.count]
            let height = radius + 15 + (index.isMultiple(of: 3) ? 13 : 4) + 12 * growth
            let width: CGFloat = index.isMultiple(of: 3) ? 15 : 11
            paint.context.saveGState()
            paint.context.rotate(by: phase + 0.12 * sin(time * 0.65))
            let root = CGPoint(x: 0, y: -radius + 1)
            let tip = CGPoint(x: 8 * sin(phase + 0.6), y: -height)
            let left = CGPoint(x: -width, y: -radius - 11)
            let right = CGPoint(x: width, y: -radius - 13)
            let ridge = CGPoint(x: -2, y: -height + 12)
            let chip = CGPoint(x: width + 8, y: -radius - 14 - 6 * growth)
            let seam = CGPoint(x: width * 0.72, y: -radius - 5)
            paint.facet([root, chip, seam], color: pair.light, opacity: 0.84)
            paint.facet([seam, chip, CGPoint(x: width + 6, y: -radius - 1)], color: pair.shadow)
            paint.facet([root, left, tip, ridge], color: pair.shadow)
            paint.facet([root, ridge, tip, right], color: pair.light)
            paint.facet([left, tip, ridge], color: 0xe4ecff, opacity: 0.75)
            paint.trace([root, ridge, tip], color: 0xffffff, opacity: 0.35 + 0.6 * growth, width: 1.6)
            if index.isMultiple(of: 3) {
                let glint = 7 * growth * growth
                let x = tip.x, y = tip.y
                paint.facet([CGPoint(x: x - glint, y: y), CGPoint(x: x - 1, y: y - 1),
                             CGPoint(x: x, y: y - glint), CGPoint(x: x + 1, y: y - 1),
                             CGPoint(x: x + glint, y: y), CGPoint(x: x + 1, y: y + 1),
                             CGPoint(x: x, y: y + glint), CGPoint(x: x - 1, y: y + 1)], color: 0xedffff)
            }
            paint.context.restoreGState()
        }
    }

    private func hyperspace(_ paint: Painter, time: CGFloat) {
        // Each gate starts at the vanishing point and accelerates toward the viewer.
        paint.outside(radius + 3) {
            let corners = [CGPoint(x: -0.68, y: -1), CGPoint(x: 0.68, y: -1), CGPoint(x: 1, y: -0.68),
                           CGPoint(x: 1, y: 0.68), CGPoint(x: 0.68, y: 1), CGPoint(x: -0.68, y: 1),
                           CGPoint(x: -1, y: 0.68), CGPoint(x: -1, y: -0.68)]
            paint.context.rotate(by: -0.15 + 0.16 * sin(time * 0.55))
            for index in 0..<13 {
                let distance = (time * 0.8 + CGFloat(index) * 0.38).truncatingRemainder(dividingBy: 1)
                let angle = CGFloat(index) * Self.turn / 13
                let head = radius + 4 + 33 * distance * distance
                let trail = [Self.polar(head - 9 * distance, angle), Self.polar(head, angle)]
                paint.trace(trail, color: 0x8edfff, opacity: 0.7 * sin(.pi * distance), width: 1.8)
            }
            for index in 0..<4 {
                let progress = (time * 0.34 + CGFloat(index) / 4).truncatingRemainder(dividingBy: 1)
                let depth = progress * progress
                let side = radius * 0.74 + 50 * depth
                let light = sin(.pi * progress)
                paint.context.saveGState()
                paint.context.translateBy(x: -10 * (1 - depth), y: 6 * (1 - depth))
                paint.context.rotate(by: 0.31 * (1 - depth))
                let points = corners.map { CGPoint(x: side * $0.x, y: side * $0.y) }
                paint.trace(points + [points[0]], color: 0x1979da, opacity: light, width: 6 + 2 * depth, glow: 4)
                paint.trace(points + [points[0]], color: 0x59ffed, opacity: light, width: 2.8)
                for corner in stride(from: 1, to: corners.count, by: 2) {
                    let p = points[corner]
                    paint.trace([CGPoint(x: p.x * (1 - 0.18 * depth), y: p.y * (1 - 0.18 * depth)), p],
                                color: 0xadffff, opacity: light, width: 2)
                }
                paint.context.restoreGState()
            }
        }
    }

    private func jellyfish(_ paint: Painter, time: CGFloat) {
        let pulse = sin(time * 2.1)
        let width = radius + 16 + 5 * pulse
        let crown = -radius - 23 + 4 * pulse
        // The tentacles trail the bell's contraction, with a longer delay at their tips.
        paint.outside(radius + 2) {
            for index in -3...3 {
                let root = CGFloat(index) * 16
                let length = 69 + 12 * cos(CGFloat(index) * 2.1)
                let points = (0...18).map { sample -> CGPoint in
                    let t = CGFloat(sample) / 18
                    let sway = sin(time * 2.1 - t * 6 + CGFloat(index) * 0.65)
                    return CGPoint(x: root * (1 + 0.15 * t) + (3 + 9 * t) * sway,
                                   y: 12 + (length + 4 * pulse) * t)
                }
                let color: UInt32 = index.isMultiple(of: 2) ? 0xbc8dff : 0x6eebf7
                paint.trace(points, color: color, opacity: 0.70, width: index.isMultiple(of: 2) ? 5 : 3, glow: 4)
                paint.trace(points.suffix(5), color: 0xe6e2ff, width: 1.7)
                let bead = points[14 + abs(index) % 4]
                paint.emitter(bead, size: 1.6, color: 0xb19aff)
            }
        }
        func hem(_ unit: CGFloat) -> CGFloat {
            -29 + 29 * unit * unit + 3.5 * cos(unit * .pi * 3) + pulse * 2
        }
        let skirt = (0...36).map { index -> CGPoint in
            let unit = 1 - CGFloat(index) / 18
            return CGPoint(x: width * unit, y: hem(unit))
        }
        let bell = CGMutablePath()
        bell.move(to: skirt.last!)
        bell.addCurve(to: CGPoint(x: 0, y: crown), control1: CGPoint(x: -width, y: -47),
                      control2: CGPoint(x: -width * 0.55, y: crown - 2))
        bell.addCurve(to: skirt[0], control1: CGPoint(x: width * 0.55, y: crown - 2),
                      control2: CGPoint(x: width, y: -47))
        for point in skirt.dropFirst() { bell.addLine(to: point) }
        bell.closeSubpath()
        paint.shade(bell, with: Self.bellShading, from: CGPoint(x: -9, y: crown), to: CGPoint(x: 8, y: 0))
        paint.context.saveGState()
        paint.context.addPath(bell)
        paint.context.clip()
        for rib in -2...2 {
            let end = CGFloat(rib) * 0.40
            let points = (0...16).map { index -> CGPoint in
                let t = CGFloat(index) / 16
                return CGPoint(x: width * end * sin(t * .pi / 2),
                               y: crown + (hem(end) - crown) * t * t)
            }
            paint.trace(points, color: 0xf0b7ff, opacity: 0.65, width: 2.8, glow: 4)
        }
        paint.context.restoreGState()
        paint.trace(skirt, color: 0x91f7ff, width: 3.2, glow: 5)
    }

    private func foxfire(_ paint: Painter, time: CGFloat) {
        for index in 0..<9 {
            let phase = CGFloat(index) * Self.turn / 9
            let flicker = sin(time * 2.6 - 2 * phase)
            let length = 25 + 6 * flicker + 5 * cos(phase * 3)
            let curl = 16 + 8 * sin(time * 2 - phase)
            paint.context.saveGState()
            paint.context.rotate(by: phase + time * 0.24)
            paint.context.translateBy(x: 0, y: -radius - 1)
            func flame(width: CGFloat, height: CGFloat, bend: CGFloat) -> CGPath {
                let path = CGMutablePath()
                path.move(to: CGPoint(x: -width, y: 0))
                path.addCurve(to: CGPoint(x: bend, y: -height),
                              control1: CGPoint(x: -width * 1.2, y: -height * 0.85),
                              control2: CGPoint(x: bend + width * 0.35, y: -height * 0.57))
                path.addCurve(to: CGPoint(x: width, y: 0),
                              control1: CGPoint(x: bend + width * 0.5, y: -height * 0.53),
                              control2: CGPoint(x: width * 0.36, y: -height * 0.38))
                path.closeSubpath()
                return path
            }
            paint.shade(flame(width: 16, height: length, bend: curl), with: Self.flameShading,
                        from: .zero, to: CGPoint(x: curl, y: -length))
            paint.fill(flame(width: 8, height: length * 0.77, bend: curl * 0.61), color: 0xffbb56, opacity: 0.87)
            paint.fill(flame(width: 4, height: length * 0.50, bend: curl * 0.23), color: 0xffedbc)
            let ember = (time * 0.65 + CGFloat(index) / 9).truncatingRemainder(dividingBy: 1)
            let tip = CGPoint(x: curl + 5 * ember, y: -length - 9 * ember)
            paint.trace([CGPoint(x: tip.x - 2, y: tip.y + 3), tip], color: 0xffaa6c,
                        opacity: sin(.pi * ember), width: 2.5)
            paint.context.restoreGState()
        }
    }
}

extension FloatingEffectArtwork {
    private static let brass = Painter.shading([(0x63402b, 1), (0xffedbb, 1), (0xad8153, 1), (0x614538, 1), (0xf2c895, 1)])
    private static let moonlight = Painter.shading([(0xfffcec, 1), (0xffdaa1, 1), (0x956448, 1)])
    private static let steel = Painter.shading([(0xbec9cd, 1), (0x525865, 1), (0x232a37, 1), (0x808594, 1)])
    private static let ionMetal = Painter.shading([(0xaeedff, 1), (0x6c85ef, 1), (0x28234c, 1), (0x9970f2, 1)])

    private func classicFace(_ paint: Painter) {
        let bezel = radius + 10
        let circle = CGPath(ellipseIn: CGRect(x: -bezel, y: -bezel, width: 2 * bezel, height: 2 * bezel), transform: nil)
        paint.shade(circle, with: Self.brass, from: CGPoint(x: -bezel, y: -bezel), to: CGPoint(x: bezel, y: bezel))
        paint.disc(radius + 6, colors: darkDial ? [0x30494d, 0x14282e, 0x0b151c] : [0x465660, 0x263741, 0x14232b])
        for index in 0..<48 {
            let angle = Self.top + CGFloat(index) * Self.turn / 48
            let major = index.isMultiple(of: 4)
            paint.trace([Self.polar(radius + (major ? 0 : 3), angle), Self.polar(radius + 5, angle)],
                        color: major ? 0xffe3a8 : 0xbea984, width: major ? 2.5 : 1.3)
        }
        let rim: [UInt32]
        if warning || amount <= 0.25 {
            rim = !warning && amount <= 0.1 ? [0xfe6467, 0xffb691] : [0xffa94f, 0xffe2a6]
        } else {
            rim = [0x46c3a9, 0xc5ffdf]
        }
        paint.gauge(radius - 8, amount: amount, track: warning ? 0x79503d : 0x3b4c4e,
                    colors: rim, halo: rim[0], width: 5)
        paint.star(CGPoint(x: 0, y: -radius + 23), size: 6, color: 0xeaca8f)
        paint.number(line, glyph: glyph, color: 0xfff6e2, halo: 0x667875)
    }

    private func moonOrbit(_ paint: Painter, time: CGFloat) {
        let orbit = radius + 18
        let angle = time * 0.67 - 0.78
        paint.arc(orbit, from: 0, to: Self.turn, color: 0xae8f6b, opacity: 0.78, width: 1.5)
        paint.arc(orbit, from: angle - 0.86, to: angle, color: 0xffdf9a, width: 2.5, glow: 4)
        let moon = Self.polar(orbit, angle)
        paint.context.saveGState()
        paint.context.translateBy(x: moon.x, y: moon.y)
        paint.context.rotate(by: angle + 0.55)
        paint.dot(.zero, radius: 8.4, color: 0x483e42)
        let crescent = CGMutablePath()
        crescent.addArc(center: .zero, radius: 8.4, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        crescent.addQuadCurve(to: CGPoint(x: 0, y: -8.4), control: CGPoint(x: -6 + 4 * sin(angle), y: 0))
        crescent.closeSubpath()
        paint.shade(crescent, with: Self.moonlight, from: CGPoint(x: 3, y: -6), to: CGPoint(x: 4, y: 8))
        paint.context.restoreGState()
        paint.star(Self.polar(orbit, angle + .pi), size: 5.6, color: 0xffddb0)
    }

    private func stormFace(_ paint: Painter) {
        paint.disc(radius + 4, colors: [0x333679, 0x181b45, 0x0b1028])
        paint.gauge(radius - 2, amount: amount, track: 0x354166,
                    colors: [0x9964ff, 0x4acfff, 0xc7f6ff], halo: 0x647fff, width: 6)
        paint.number(line, glyph: glyph, color: 0xedfaff, halo: 0x627bff)
    }

    private func stormNeon(_ paint: Painter, time: CGFloat) {
        let colors: [UInt32] = [0x4edfff, 0xa581ff, 0xff6dea]
        for (index, color) in colors.enumerated() {
            let phase = CGFloat(index) * Self.turn / 3
            paint.context.saveGState()
            paint.context.rotate(by: phase + 0.1 * sin(time * 0.8) - 0.16)
            // A pair of beveled prongs feeds the arc into the next electrode.
            let tip = CGPoint(x: 11, y: -radius - 27)
            let elbow = CGPoint(x: -9, y: -radius - 18)
            let foot = CGPoint(x: -16, y: -radius + 2)
            let plate = [foot, CGPoint(x: -20, y: -radius - 14), CGPoint(x: 0, y: -radius - 35),
                         tip, CGPoint(x: -1, y: -radius - 13), CGPoint(x: 10, y: -radius - 15)]
            paint.shade(Painter.polygon(plate), with: Self.ionMetal, from: foot, to: tip)
            paint.trace([foot, elbow, plate[2], tip], color: color, width: 2.6)
            let wave = time * 3.4 + phase
            // The backtracking bends create the broad lightning silhouette even when paused.
            let span = Self.turn / 3
            let bolt = [tip, Self.polar(radius + 28, -1.29),
                        Self.polar(radius + 36 + 4 * sin(wave), -1.05),
                        Self.polar(radius + 11, -0.96 + 0.06 * sin(wave)),
                        Self.polar(radius + 23 + 5 * cos(wave), -0.61),
                        Self.polar(radius + 9, -0.68), Self.polar(radius + 29, -0.18),
                        Self.polar(radius + 17, 0.06 + 0.08 * cos(wave)),
                        Self.polar(radius + 13, Self.top + span - 0.25)]
            paint.trace(bolt, color: color, opacity: 0.30, width: 10, glow: 7)
            paint.trace(bolt, color: color, width: 4.6)
            paint.trace(bolt, color: 0xf3f6ff, width: 1.7)
            let charge = (time * 0.93 + CGFloat(index) / 3).truncatingRemainder(dividingBy: 1) * CGFloat(bolt.count - 1)
            let segment = Int(charge)
            let t = charge - CGFloat(segment)
            let start = bolt[segment], end = bolt[segment + 1]
            let spark = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            paint.emitter(spark, size: 3.1, color: color)
            paint.star(spark, size: 4, color: 0xf3f6ff)
            paint.trace([bolt[4], Self.polar(radius + 32, -0.63), Self.polar(radius + 38, -0.48)],
                        color: color, opacity: 0.75, width: 2.4)
            paint.emitter(tip, size: 3.2, color: color)
            paint.context.restoreGState()
        }
    }

    private func reactorFace(_ paint: Painter) {
        let casing = CGMutablePath()
        for corner in 0..<3 {
            let angle = Self.top + CGFloat(corner) * Self.turn / 3
            let start = Self.polar(radius + 35, angle - 0.17)
            if corner == 0 { casing.move(to: start) }
            casing.addQuadCurve(to: Self.polar(radius + 35, angle + 0.17),
                                control: Self.polar(radius + 45, angle))
            casing.addQuadCurve(to: Self.polar(radius + 35, angle + Self.turn / 3 - 0.17),
                                control: Self.polar(radius + 9, angle + .pi / 3))
        }
        casing.closeSubpath()
        paint.shade(casing, with: Self.steel, from: CGPoint(x: -45, y: -75), to: CGPoint(x: 61, y: 70))
        paint.disc(radius + 13, colors: [0x8d492c, 0x391e1c, 0x1b171e])
        for index in 0..<3 {
            paint.context.saveGState()
            paint.context.rotate(by: CGFloat(index) * Self.turn / 3)
            for slot in 0..<3 {
                let y = -radius - 18 - CGFloat(slot) * 5
                let width = 17 - CGFloat(slot) * 3
                paint.trace([CGPoint(x: -width, y: y), CGPoint(x: width, y: y)],
                            color: 0x241a20, width: 4.5)
                paint.trace([CGPoint(x: -width + 2, y: y), CGPoint(x: width - 2, y: y)],
                            color: slot == 1 ? 0xffcb72 : 0xee783f, width: 2)
            }
            paint.context.restoreGState()
        }
        paint.disc(radius - 6, colors: [0x522f2f, 0x2c1e23, 0x15141b])
        paint.gauge(radius - 7, amount: amount, track: 0x593a37,
                    colors: [0xff673f, 0xffa147, 0xffe7a1], halo: 0xef7441, width: 6.5)
        paint.number(line, glyph: glyph, color: 0xfff3da, halo: 0xb46537)
    }

    private func reactorNeon(_ paint: Painter, time: CGFloat) {
        for index in 0..<8 {
            let angle = -time * 0.97 + CGFloat(index) * Self.turn / 8
            let outer = radius + 12
            let inner = radius - 1
            let blade = CGMutablePath()
            blade.move(to: Self.polar(inner, angle))
            blade.addQuadCurve(to: Self.polar(outer, angle + 0.56), control: Self.polar(outer, angle + 0.20))
            blade.addLine(to: Self.polar(outer, angle + 0.89))
            blade.addQuadCurve(to: Self.polar(inner, angle + 0.22), control: Self.polar(inner + 3, angle + 0.62))
            blade.closeSubpath()
            paint.shade(blade, with: Self.steel, from: Self.polar(inner, angle), to: Self.polar(outer, angle + 0.66))
            paint.trace([Self.polar(inner + 1, angle + 0.04), Self.polar(outer - 1, angle + 0.43)],
                        color: 0xffbe72, width: 2.5)
        }
    }
}

extension FloatingEffectArtwork {
    private static let greenCurtain = Painter.shading([(0x6c83ff, 0.03), (0x46d9bc, 0.25), (0x71ffba, 0.90)])
    private static let violetCurtain = Painter.shading([(0x766bf7, 0.02), (0x997ae7, 0.30), (0xb498ff, 0.87)])

    private func auroraFace(_ paint: Painter) {
        let sky = radius + 10
        paint.disc(sky, colors: [0x243c61, 0x172943, 0x0a162c])
        paint.arc(sky, from: 0, to: Self.turn, color: 0x7199b8, opacity: 0.65, width: 2)
        paint.inside(sky - 1) {
            for index in 0..<36 {
                let angle = CGFloat(index) * 2.40
                let point = Self.polar(sky * sqrt((CGFloat(index) + 0.4) / 36), angle)
                if point.y < -15 || abs(point.x) > 44 {
                    paint.dot(point, radius: index.isMultiple(of: 5) ? 1.9 : 1, color: 0xd7ecff, opacity: 0.8)
                }
            }
            let ridge = [CGPoint(x: -90, y: 45), CGPoint(x: -66, y: 31), CGPoint(x: -49, y: 41),
                         CGPoint(x: -27, y: 22), CGPoint(x: -5, y: 40), CGPoint(x: 12, y: 34),
                         CGPoint(x: 39, y: 17), CGPoint(x: 64, y: 37), CGPoint(x: 89, y: 27)]
            paint.facet(ridge + [CGPoint(x: 90, y: 91), CGPoint(x: -90, y: 91)], color: 0x445375)
            for peak in [3, 6] {
                let point = ridge[peak]
                paint.facet([point, CGPoint(x: point.x + 12, y: point.y + 10), CGPoint(x: point.x + 3, y: point.y + 6),
                             CGPoint(x: point.x - 4, y: point.y + 9)], color: 0xa7d1dd)
            }
            paint.facet([CGPoint(x: -90, y: 42), CGPoint(x: -55, y: 49), CGPoint(x: -32, y: 39),
                         CGPoint(x: 1, y: 54), CGPoint(x: 47, y: 37), CGPoint(x: 90, y: 48),
                         CGPoint(x: 90, y: 92), CGPoint(x: -90, y: 92)], color: 0x142839)
        }
        // A low horizon dial leaves the entire northern sky open to the moving curtains.
        let start: CGFloat = 0.24
        let length = CGFloat.pi - 2 * start
        paint.arc(sky - 9, from: start, to: start + length, color: 0x3c535f, width: 5)
        paint.arc(sky - 9, from: start, to: start + length * amount, color: 0x89ffd1, width: 5, glow: 4)
        paint.number(line, glyph: glyph, color: 0xe2fff3, halo: 0x38877d)
    }

    private func auroraNeon(_ paint: Painter, time: CGFloat) {
        let sky = radius + 10
        paint.inside(sky - 1) {
            for band in 0..<2 {
                let front = band == 1
                let phase = time * (front ? 0.91 : 0.54) + (front ? 0 : 1.9)
                var edge: [CGPoint] = [], veil: [CGPoint] = []
                for sample in 0...48 {
                    let t = CGFloat(sample) / 48
                    let fold = 2.6 * .pi * t + phase
                    let x = (2 * t - 1) * (sky + 12) + 13 * sin(fold)
                    let y = (front ? -36.0 : -55.0) + 8 * cos(fold) + 9 * sin(4 * .pi * t - phase * 0.47)
                    let height = (front ? 24.0 : 15.0) + 10 * sin(.pi * t) + 5 * cos(2 * fold)
                    edge.append(CGPoint(x: x, y: y))
                    veil.append(CGPoint(x: x + 10 + 9 * sin(fold), y: y - height))
                }
                let curtain = Painter.polygon(edge + veil.reversed())
                let bounds = curtain.boundingBoxOfPath
                paint.shade(curtain, with: front ? Self.greenCurtain : Self.violetCurtain,
                            from: CGPoint(x: 0, y: bounds.minY + 3), to: CGPoint(x: 0, y: bounds.maxY - 5))
                let tint: UInt32 = front ? 0x8bffc5 : 0xb2a1ff
                paint.trace(edge, color: tint, opacity: 0.92, width: front ? 2.6 : 1.7, glow: 4)
                for i in stride(from: 2, to: edge.count, by: 3) {
                    paint.trace([edge[i], veil[i]], color: tint, opacity: 0.30, width: 1)
                }
            }
            for index in 0..<3 {
                let point = Self.polar(sky - 12 - CGFloat(index) * 7, -2.54 + CGFloat(index) * 0.92)
                paint.star(point, size: 2.7 + sin(time * 1.5 + CGFloat(index)), color: 0xd9fff5)
            }
        }
    }

    // Five-bit scanlines keep the arcade digits square at every quota value.
    private static let numeralRows: [[UInt8]] = [
        [14,17,19,21,25,17,14], [4,12,4,4,4,4,31], [14,17,1,2,4,8,31], [30,1,1,14,1,1,30],
        [2,6,10,18,31,2,2], [31,16,16,30,1,1,30], [14,16,16,30,17,17,14],
        [31,1,2,4,8,8,8], [14,17,17,14,17,17,14], [14,17,17,15,1,1,14]
    ]

    private func pixelFace(_ paint: Painter) {
        let unit: CGFloat = 5
        paint.context.saveGState()
        paint.context.scaleBy(x: unit, y: unit)
        func plate(_ points: [(Int, Int)], _ color: UInt32) {
            paint.facet(points.map { CGPoint(x: $0.0, y: $0.1) }, color: color)
        }
        // Stepped shoulders, wing pods and a recessed CRT are all drawn on one sprite grid.
        for side in [-1, 1] {
            paint.context.saveGState()
            paint.context.scaleBy(x: CGFloat(side), y: 1)
            plate([(7,-7),(10,-7),(10,-4),(12,-4),(12,-2),(14,-2),(14,-8),(16,-8),
                   (16,-5),(18,-5),(18,5),(17,5),(17,10),(12,10),(12,7),(8,7)], 0x493d77)
            plate([(12,-2),(14,-2),(14,-7),(16,-7),(16,-4),(17,-4),(17,3),(12,3)], 0x997bd5)
            plate([(12,0),(14,0),(14,-5),(15,-5),(15,2),(12,2)], 0xbff5ee)
            paint.fill(CGRect(x: 13, y: 5, width: 4, height: 2), color: 0xf388b0)
            paint.fill(CGRect(x: 13, y: 8, width: 3, height: 2), color: 0xfbc47e)
            paint.context.restoreGState()
        }
        plate([(-10,-8),(-8,-8),(-8,-11),(-5,-11),(-5,-13),(5,-13),(5,-11),(8,-11),
               (8,-8),(10,-8),(10,6),(8,6),(8,9),(5,9),(5,11),(-5,11),(-5,9),(-8,9),(-8,6),(-10,6)], 0x484164)
        plate([(-10,-7),(-8,-7),(-8,-10),(-5,-10),(-5,-12),(5,-12),(5,-10),(8,-10),
               (8,-7),(10,-7),(10,4),(8,4),(8,7),(-8,7),(-8,4),(-10,4)], 0x79d7b0)
        plate([(-9,-6),(-7,-6),(-7,-9),(7,-9),(7,-6),(9,-6),(9,4),(7,4),(7,6),
               (-7,6),(-7,4),(-9,4)], 0x162b39)
        paint.fill(CGRect(x: -4, y: -11, width: 8, height: 1), color: 0xd6ffe0)
        for row in stride(from: -7, through: 5, by: 2) {
            paint.fill(CGRect(x: -7, y: CGFloat(row), width: 14, height: 0.18), color: 0xb4eaa8, opacity: 0.14)
        }
        for index in 0..<10 {
            let x = CGFloat(index) * 1.45 - 7.1
            paint.fill(CGRect(x: x, y: 7, width: 1.1, height: 1.25), color: 0x27243d)
            let lit = max(0, min(1, 10 * amount - CGFloat(index)))
            if lit > 0 { paint.fill(CGRect(x: x, y: 7, width: 1.1 * lit, height: 1.25), color: 0xc4fc80) }
        }
        paint.context.restoreGState()
        let digits = label.compactMap(\.wholeNumberValue)
        guard !digits.isEmpty && digits.count == label.count else {
            paint.number(line, glyph: glyph, color: 0xe9ffd9, halo: 0x4e9a7a)
            return
        }
        let pixel: CGFloat = digits.count < 3 ? 5.5 : 4.4
        let left = -CGFloat(digits.count * 6 - 1) * pixel / 2
        for (i, digit) in digits.enumerated() {
            for (row, bits) in Self.numeralRows[digit].enumerated() {
                for col in 0..<5 where bits & (1 << (4 - col)) != 0 {
                    let x = left + CGFloat(i * 6 + col) * pixel
                    let y = (CGFloat(row) - 3.5) * pixel - numberShift
                    paint.fill(CGRect(x: x, y: y, width: pixel, height: pixel), color: 0xe9ffd9)
                }
            }
        }
    }

    private func pixelNeon(_ paint: Painter, time: CGFloat) {
        let frame = Int(time * CGFloat(FloatingEffect.pixelRate))
        paint.context.scaleBy(x: 5, y: 5)
        for side in [-1, 1] {
            let tick = frame + (side == 1 ? 3 : 0)
            let length = [4, 5, 6, 5, 3, 4][tick % 6]
            let x: CGFloat = side < 0 ? -16 : 13
            paint.fill(CGRect(x: x, y: 10, width: 3, height: 2), color: 0xffd48c)
            paint.fill(CGRect(x: x + 0.5, y: 12, width: 2, height: CGFloat(length - 2)), color: 0xff75a5)
            paint.fill(CGRect(x: x + 1, y: CGFloat(10 + length), width: 1, height: 1), color: 0x99bdff)
        }
        let beacon = CGFloat(frame % 8) - 4
        paint.fill(CGRect(x: beacon, y: -11, width: 1.5, height: 1), color: 0x66ffbb)
        let thrust = CGFloat([3, 4, 5, 5, 4, 3, 2][frame % 7])
        paint.fill(CGRect(x: -3, y: 11, width: 6, height: 2), color: 0x6e78eb)
        paint.fill(CGRect(x: -2, y: 12, width: 4, height: thrust), color: 0x9496ff)
        paint.fill(CGRect(x: -1, y: 11, width: 2, height: thrust), color: 0xafecff)
        paint.fill(CGRect(x: -1, y: 13 + thrust, width: 2, height: 1), color: 0x727be7)
    }
}
