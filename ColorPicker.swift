import AppKit

/// Screen colors are converted to 8-bit sRGB before exposing web color values.
struct PickedColor {
    let red: Int
    let green: Int
    let blue: Int
    init?(_ source: NSColor) {
        guard let color = source.usingColorSpace(.sRGB) else { return nil }
        let components = [color.redComponent, color.greenComponent, color.blueComponent]
        guard components.allSatisfy({ $0.isFinite }) else { return nil }
        let bytes = components.map { Int((min(1, max(0, $0)) * 255).rounded()) }
        red = bytes[0]; green = bytes[1]; blue = bytes[2]
    }
    var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
    var rgb: String { "rgb(\(red), \(green), \(blue))" }
    var color: NSColor { NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1) }
}

private final class ColorPickerPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

final class ColorPickerController {
    typealias Sampler = (@escaping (NSColor?) -> Void) -> Void
    private let sample: Sampler
    private var request: UUID?
    private(set) var panel: NSPanel?
    private(set) var resultView: ColorPickerResultView?
    private(set) var value: PickedColor?
    var onCopy: ((String) -> Void)?
    var isSampling: Bool { request != nil }

    init(sample: @escaping Sampler = { completion in NSColorSampler().show(selectionHandler: completion) }) {
        self.sample = sample
    }
    func toggle() {
        if isSampling || panel?.isVisible == true { close() } else { pick() }
    }
    func pick() {
        guard !isSampling else { return }
        let id = UUID()
        request = id
        let restore = panel?.isVisible == true
        panel?.orderOut(nil)
        sample { [weak self] selected in
            guard let self, self.request == id else { return }
            self.request = nil
            guard let selected, let value = PickedColor(selected) else {
                if restore { self.panel?.orderFrontRegardless() }
                return
            }
            self.value = value
            self.present(value)
        }
    }
    func close() {
        request = nil
        panel?.orderOut(nil); panel = nil; resultView = nil
    }
    private func present(_ value: PickedColor) {
        let view: ColorPickerResultView
        if let resultView { view = resultView; view.update(value) }
        else {
            view = ColorPickerResultView(value: value)
            view.onClose = { [weak self] in self?.close() }
            view.onPick = { [weak self] in self?.pick() }
            view.onCopy = { [weak self] text in
                guard let self else { return }
                if let onCopy = self.onCopy { onCopy(text) }
                else { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
            }
            let panel = ColorPickerPanel(contentRect: NSRect(origin: .zero, size: view.bounds.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = tr("颜色拾取器", "Color picker")
            panel.isReleasedWhenClosed = false; panel.isFloatingPanel = true; panel.hidesOnDeactivate = false
            panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true
            panel.isMovableByWindowBackground = true
            panel.onCancel = { [weak self] in self?.close() }
            panel.contentView = view
            self.panel = panel; resultView = view
        }
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame.insetBy(dx: 16, dy: 16)
            ?? NSRect(x: 16, y: 16, width: 1408, height: 868)
        panel.setFrameOrigin(NSPoint(x: min(max(mouse.x + 16, area.minX), area.maxX - panel.frame.width),
                                     y: min(max(mouse.y - panel.frame.height - 16, area.minY), area.maxY - panel.frame.height)))
        panel.orderFrontRegardless(); panel.makeKey(); panel.makeFirstResponder(view)
    }
}

private class ColorPickerButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

private final class ColorValueButton: ColorPickerButton {
    let format: String
    var value: String
    var copied = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    init(format: String, value: String, frame: NSRect) {
        self.format = format; self.value = value
        super.init(frame: frame)
        title = ""; isBordered = false; setButtonType(.momentaryChange)
        toolTip = tr("复制 \(format)", "Copy \(format)")
        setAccessibilityLabel(toolTip); setAccessibilityValue(value)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.10 : 0.045).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        let caption = format + (copied ? tr(" · 已复制", " · Copied") : "")
        (caption as NSString).draw(at: NSPoint(x: 10, y: 5), withAttributes: [.font: NSFont.systemFont(ofSize: 8, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor])
        (value as NSString).draw(at: NSPoint(x: 10, y: 19), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.labelColor])
        let symbol = NSImage(systemSymbolName: copied ? "checkmark" : "doc.on.doc", accessibilityDescription: nil)
        let icon = NSImage(size: NSSize(width: 10, height: 10), flipped: true) { rect in
            symbol?.draw(in: rect); NSColor.secondaryLabelColor.setFill(); rect.fill(using: .sourceAtop); return true
        }
        icon.draw(in: NSRect(x: bounds.width - 19, y: 6, width: 10, height: 10), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

final class ColorPickerResultView: NSView {
    override var isFlipped: Bool { true }
    private(set) var value: PickedColor
    let hexButton: NSButton
    let rgbButton: NSButton
    let pickButton: NSButton
    let closeButton: NSButton
    var onPick: (() -> Void)?
    var onClose: (() -> Void)?
    var onCopy: ((String) -> Void)?
    private var copyGeneration = 0

    init(value: PickedColor) {
        self.value = value
        hexButton = ColorValueButton(format: "HEX", value: value.hex, frame: NSRect(x: 96, y: 56, width: 168, height: 40))
        rgbButton = ColorValueButton(format: "RGB", value: value.rgb, frame: NSRect(x: 96, y: 112, width: 168, height: 40))
        pickButton = ColorPickerButton(title: tr("重新取色", "Pick another color"), target: nil, action: nil)
        closeButton = ColorPickerButton(title: "", target: nil, action: nil)
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 216))
        let title = NSTextField(labelWithString: tr("颜色拾取器", "Color picker"))
        title.frame = NSRect(x: 16, y: 16, width: 212, height: 18)
        title.font = .systemFont(ofSize: 12, weight: .semibold); addSubview(title)
        closeButton.frame = NSRect(x: 240, y: 12, width: 24, height: 24)
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        closeButton.imagePosition = .imageOnly; closeButton.contentTintColor = .secondaryLabelColor; closeButton.isBordered = false
        closeButton.toolTip = tr("关闭", "Close"); closeButton.setAccessibilityLabel(closeButton.toolTip)
        closeButton.target = self; closeButton.action = #selector(closeResult)
        pickButton.frame = NSRect(x: 16, y: 168, width: 248, height: 32)
        pickButton.bezelStyle = .rounded
        pickButton.image = NSImage(systemSymbolName: "eyedropper", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        pickButton.imagePosition = .imageLeading; pickButton.font = .systemFont(ofSize: 11, weight: .medium)
        pickButton.target = self; pickButton.action = #selector(pickAgain)
        hexButton.target = self; hexButton.action = #selector(copyHEX)
        rgbButton.target = self; rgbButton.action = #selector(copyRGB)
        for button in [hexButton, rgbButton, pickButton, closeButton] { addSubview(button) }
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func cancelOperation(_ sender: Any?) { onClose?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onClose?() } else { super.keyDown(with: event) }
    }
    func update(_ value: PickedColor) {
        self.value = value; copyGeneration += 1
        for (button, text) in [(hexButton, value.hex), (rgbButton, value.rgb)] {
            let cell = button as! ColorValueButton
            cell.value = text; cell.copied = false; cell.setAccessibilityValue(text)
        }
        needsDisplay = true
    }
    @objc private func closeResult() { onClose?() }
    @objc private func pickAgain() { onPick?() }
    @objc private func copyHEX() { copy(value.hex, button: hexButton) }
    @objc private func copyRGB() { copy(value.rgb, button: rgbButton) }
    private func copy(_ text: String, button: NSButton) {
        onCopy?(text)
        copyGeneration += 1
        let generation = copyGeneration
        (hexButton as! ColorValueButton).copied = button === hexButton
        (rgbButton as! ColorValueButton).copied = button === rgbButton
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.copyGeneration == generation else { return }
            (self.hexButton as! ColorValueButton).copied = false
            (self.rgbButton as! ColorValueButton).copied = false
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        drawQuotaSurface(bounds, radius: 16)
        let swatch = NSBezierPath(roundedRect: NSRect(x: 16, y: 56, width: 64, height: 96), xRadius: 10, yRadius: 10)
        value.color.setFill(); swatch.fill()
        NSColor.labelColor.withAlphaComponent(0.15).setStroke(); swatch.lineWidth = 0.5; swatch.stroke()
        let luminance = (CGFloat(value.red) * 0.2126 + CGFloat(value.green) * 0.7152 + CGFloat(value.blue) * 0.0722) / 255
        let ink: NSColor = luminance > 0.55 ? .black.withAlphaComponent(0.55) : .white.withAlphaComponent(0.8)
        ("sRGB" as NSString).draw(at: NSPoint(x: 27, y: 131), withAttributes: [.font: NSFont.systemFont(ofSize: 8, weight: .medium), .foregroundColor: ink])
    }
}
