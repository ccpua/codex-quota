import AppKit

func previewScreenRulerTools() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let controller = ScreenRulerController()
    let colorPicker = ColorPickerController()
    let surface = HoverSurface(frame: NSRect(x: 0, y: 0, width: 280, height: 500))
    surface.expanded = true
    surface.update(state: QuotaDisplayState(), target: nil, refresh: nil, pin: nil, more: nil, hide: nil)
    surface.card.onOpenRuler = { controller.toggle() }
    surface.card.onOpenColorPicker = { colorPicker.toggle() }
    let panel = NSPanel(contentRect: NSRect(x: 60, y: 180, width: 280, height: surface.card.contentHeight), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    panel.title = "Measure QA"; panel.isReleasedWhenClosed = false; panel.contentView = surface; panel.orderFrontRegardless()
    app.run(); controller.close(); colorPicker.close()
}

func runScreenRulerTests() throws {
    func near(_ actual: CGFloat, _ expected: CGFloat) { precondition(abs(actual - expected) < 0.0001, "\(actual) != \(expected)") }
    let displays: [(NSRect, CGFloat)] = [(NSRect(x: -1000, y: -500, width: 1000, height: 1000), 1), (NSRect(x: 0, y: -500, width: 1000, height: 1000), 2)]
    for line in [ScreenRulerGeometry(start: NSPoint(x: -300, y: 100), end: NSPoint(x: 300, y: 100)), ScreenRulerGeometry(start: NSPoint(x: 300, y: 100), end: NSPoint(x: -300, y: 100))] {
        near(ScreenRulerScale(geometry: line, displays: displays, physicalPixels: true).value(at: line.length), 900)
        near(ScreenRulerScale(geometry: line, displays: displays, physicalPixels: false).value(at: line.length), 600)
        near(line.distanceToLine(NSPoint(x: 0, y: 120)), 20)
    }
    var line = ScreenRulerGeometry(start: .zero, end: NSPoint(x: 100, y: 0))
    line.moveEnd(to: NSPoint(x: 120, y: 100), movingStart: false, snap: true)
    near(line.angle, .pi / 4)
    line.moveEnd(to: .zero, movingStart: false, snap: false); near(line.length, 0)
    line.moveEnd(to: NSPoint(x: 0.5, y: 0), movingStart: false, snap: false); near(line.length, 0.5)
    near(ScreenRulerScale(geometry: ScreenRulerGeometry(start: .zero, end: .zero), displays: displays, physicalPixels: true).value(at: 0), 0)

    let controller = ScreenRulerController(); controller.show()
    let panel = controller.panel!, view = controller.rulerView!
    precondition(view.isPlacing && !view.hasMeasurement)
    controller.show(); precondition(controller.panel === panel)
    let area = NSScreen.main!.visibleFrame
    let start = NSPoint(x: area.minX + 180, y: area.midY + 100)
    let end = NSPoint(x: start.x + 300, y: start.y - 120)
    func mouse(_ type: NSEvent.EventType, _ screen: NSPoint, shift: Bool = false) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: screen), modifierFlags: shift ? .shift : [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    func key(_ keyCode: UInt16, text: String = "", shift: Bool = false) {
        view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? .shift : [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: keyCode)!)
    }
    func click(_ control: ScreenRulerView.Control) {
        let rect = view.controlRect(control); view.mouseDown(with: mouse(.leftMouseDown, NSPoint(x: rect.midX, y: rect.midY)))
    }
    func drag(_ from: NSPoint, _ to: NSPoint, shift: Bool = false) {
        view.mouseDown(with: mouse(.leftMouseDown, from)); view.mouseDragged(with: mouse(.leftMouseDragged, to, shift: shift)); view.mouseUp(with: mouse(.leftMouseUp, to))
    }
    drag(start, end)
    precondition(view.hasMeasurement && !view.isPlacing)
    near(view.geometry.start.x, start.x); near(view.geometry.end.y, end.y)
    let old = view.geometry
    drag(old.end, NSPoint(x: old.end.x + 20, y: old.end.y + 40))
    near(view.geometry.end.x, old.end.x + 20); near(view.geometry.end.y, old.end.y + 40)
    near(view.geometry.start.x, old.start.x)
    let beforeNudge = view.geometry.end.x
    key(124)
    let density = NSScreen.screens.first { $0.frame.contains(view.geometry.end) }?.backingScaleFactor ?? 1
    near(view.geometry.end.x, beforeNudge + 1 / density)
    key(48)
    let startBefore = view.geometry.start.y
    key(126, shift: true); near(view.geometry.start.y, startBefore + 10 / density)
    key(45, text: "n"); precondition(view.isPlacing)
    let preserved = view.geometry
    key(53); precondition(!view.isPlacing && view.hasMeasurement)
    precondition(view.geometry.start == preserved.start && view.geometry.end == preserved.end)
    key(45, text: "n")
    view.mouseDown(with: mouse(.leftMouseDown, start))
    view.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: start.x + 70, y: start.y - 20)))
    key(45, text: "n"); key(53)
    precondition(view.geometry.start == preserved.start && view.geometry.end == preserved.end, "Repeated new/cancel must restore the saved measurement")
    var copied = ""
    view.onCopy = { copied = $0 }
    click(.copy); precondition(copied == view.measurementText)
    click(.unit); precondition(!view.physicalPixels)
    click(.size); precondition(view.mode == .size)
    click(.new); precondition(view.isPlacing)
    let boxStart = NSPoint(x: area.minX + 160, y: area.midY + 100)
    let boxEnd = NSPoint(x: boxStart.x + 240, y: boxStart.y - 140)
    drag(boxStart, boxEnd)
    near(view.sizeValues.width, 240); near(view.sizeValues.height, 140)
    precondition(view.measurementText == "240 × 140 pt")
    precondition(view.contains(view.geometry.midpoint), "Box interiors must capture dragging")
    let beforeInteriorDrag = view.geometry
    let interior = view.geometry.midpoint
    drag(interior, NSPoint(x: interior.x + 24, y: interior.y - 18))
    near(view.geometry.start.x, beforeInteriorDrag.start.x + 24)
    near(view.geometry.start.y, beforeInteriorDrag.start.y - 18)
    near(view.geometry.end.x, beforeInteriorDrag.end.x + 24)
    near(view.geometry.end.y, beforeInteriorDrag.end.y - 18)
    near(view.sizeValues.width, 240); near(view.sizeValues.height, 140)
    precondition(!view.contains(NSPoint(x: view.geometry.bounds.maxX + 24, y: view.geometry.bounds.midY)), "Outside the box must still pass clicks through")
    let cross = NSPoint(x: view.geometry.start.x, y: view.geometry.end.y)
    drag(cross, NSPoint(x: cross.x - 20, y: cross.y - 10))
    near(view.sizeValues.width, 260); near(view.sizeValues.height, 150)
    click(.new)
    drag(boxStart, boxEnd, shift: true)
    near(view.sizeValues.width, view.sizeValues.height)
    let readout = view.readoutFrame
    let beforeMove = view.geometry
    drag(NSPoint(x: readout.midX, y: readout.midY), NSPoint(x: readout.midX + 15, y: readout.midY + 10))
    near(view.geometry.start.x, beforeMove.start.x + 15)
    near(view.geometry.end.y, beforeMove.end.y + 10)
    let beforeToolbar = view.toolbarFrame
    let header = NSPoint(x: beforeToolbar.minX + 160, y: beforeToolbar.maxY - 20)
    let untouched = view.geometry
    drag(header, NSPoint(x: header.x + 25, y: header.y + 25))
    precondition(view.geometry.start == untouched.start && view.geometry.end == untouched.end)
    near(view.toolbarFrame.minX, beforeToolbar.minX + 25)

    let directory = URL(fileURLWithPath: "/private/tmp/codex-measure-previews")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    // A fixed canvas makes previews comparable while exercising the real NSView drawing.
    let canvas = NSRect(x: area.minX + 32, y: area.minY + 16, width: min(840, area.width - 64), height: min(600, area.height - 32))
    view.physicalPixels = true
    for (name, mode, a, b) in [
        ("distance", ScreenMeasureMode.distance, NSPoint(x: canvas.minX + 100, y: canvas.minY + 330), NSPoint(x: canvas.maxX - 100, y: canvas.minY + 330)),
        ("diagonal", .distance, NSPoint(x: canvas.minX + 120, y: canvas.minY + 430), NSPoint(x: canvas.maxX - 130, y: canvas.minY + 220)),
        ("size", .size, NSPoint(x: canvas.minX + 150, y: canvas.minY + 440), NSPoint(x: canvas.maxX - 150, y: canvas.minY + 230)),
        ("small", .distance, NSPoint(x: canvas.midX, y: canvas.minY + 330), NSPoint(x: canvas.midX + 1, y: canvas.minY + 330))
    ] {
        view.workArea = canvas
        view.setMode(mode); view.beginPlacement()
        drag(a, b)
        if name == "small" {
            let originalStart = view.geometry.start
            let endpoint = view.geometry.end
            drag(endpoint, NSPoint(x: endpoint.x + 1, y: endpoint.y))
            precondition(view.geometry.start == originalStart, "Nearby anchors must select the nearest endpoint")
            near(view.geometry.end.x, endpoint.x + 1)
        }
        view.workArea = canvas
        panel.setFrame(canvas, display: true); view.frame = NSRect(origin: .zero, size: canvas.size)
        view.needsDisplay = true
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width) * 2, pixelsHigh: Int(canvas.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = canvas.size; view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name + ".png"))
        for (background, white) in [("light", CGFloat(0.95)), ("dark", CGFloat(0.13))] {
            let result = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: rep.pixelsWide, pixelsHigh: rep.pixelsHigh, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let context = NSGraphicsContext(bitmapImageRep: result)!.cgContext
            let rect = CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh)
            context.setFillColor(CGColor(gray: white, alpha: 1)); context.fill(rect)
            context.setStrokeColor(CGColor(gray: background == "light" ? 0.4 : 0.8, alpha: 0.06)); context.setLineWidth(1)
            for x in stride(from: 0, through: rep.pixelsWide, by: 48) { context.move(to: CGPoint(x: x, y: 0)); context.addLine(to: CGPoint(x: x, y: rep.pixelsHigh)); context.strokePath() }
            for y in stride(from: 0, through: rep.pixelsHigh, by: 48) { context.move(to: CGPoint(x: 0, y: y)); context.addLine(to: CGPoint(x: rep.pixelsWide, y: y)); context.strokePath() }
            context.draw(rep.cgImage!, in: rect)
            try result.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name + "-" + background + ".png"))
        }
        precondition(canvas.contains(view.toolbarFrame))
        precondition(canvas.contains(view.readoutFrame))
    }
    controller.close(); precondition(controller.panel == nil && controller.rulerView == nil)
    controller.toggle()
    precondition(controller.panel?.isVisible == true)
    controller.toggle()
    precondition(controller.panel == nil && controller.rulerView == nil)
    let mouse = NSEvent.mouseLocation
    controller.passthroughFrame = { NSRect(x: mouse.x - 20, y: mouse.y - 20, width: 40, height: 40) }
    controller.toggle()
    precondition(controller.panel?.ignoresMouseEvents == true, "The launcher must remain clickable during placement")
    controller.toggle()
    controller.passthroughFrame = nil
    controller.toggle()
    precondition(controller.panel?.ignoresMouseEvents == false, "Placement must capture the rest of the screen")
    controller.toggle()
    print("Passed: drag-to-measure, anchor editing, pixel nudges, cancellation, copy, size mode, square constraint, movement, panel lifecycle and mixed-display scaling. Previews: \(directory.path)")
}
