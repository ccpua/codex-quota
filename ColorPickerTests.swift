import AppKit

func runColorPickerTests() throws {
    precondition(PickedColor(.black)!.hex == "#000000")
    precondition(PickedColor(.white)!.hex == "#FFFFFF")
    let orange = NSColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1)
    let value = PickedColor(orange)!
    precondition(value.hex == "#FF8000" && value.rgb == "rgb(255, 128, 0)")
    let gray = PickedColor(NSColor(white: 0.5, alpha: 1))!
    precondition(gray.red == gray.green && gray.green == gray.blue)
    let clipped = PickedColor(NSColor(srgbRed: 1.2, green: -0.1, blue: 0.5, alpha: 1))!
    precondition(clipped.hex == "#FF0080")
    let p3 = PickedColor(NSColor(displayP3Red: 0.5, green: 0.3, blue: 0.2, alpha: 1))!
    precondition(p3.hex != "#804D33", "Display P3 samples must be converted to sRGB")

    var pending: [(NSColor?) -> Void] = []
    var starts = 0
    let controller = ColorPickerController { completion in starts += 1; pending.append(completion) }
    controller.pick(); controller.pick()
    precondition(starts == 1 && controller.isSampling, "Repeated clicks must not start multiple samplers")
    pending.removeFirst()(nil)
    precondition(!controller.isSampling && controller.panel == nil && controller.value == nil)
    controller.pick(); pending.removeFirst()(orange)
    precondition(controller.value?.hex == "#FF8000" && controller.panel?.isVisible == true)
    let panel = controller.panel!
    var copied: [String] = []
    controller.onCopy = { copied.append($0) }
    controller.resultView!.hexButton.performClick(nil)
    controller.resultView!.rgbButton.performClick(nil)
    precondition(copied == ["#FF8000", "rgb(255, 128, 0)"])
    controller.resultView!.pickButton.performClick(nil)
    precondition(controller.isSampling && !panel.isVisible)
    pending.removeFirst()(nil)
    precondition(panel.isVisible && controller.value?.hex == "#FF8000", "Cancelling must restore the previous result")
    controller.pick(); pending.removeFirst()(NSColor(srgbRed: 0, green: 0.25, blue: 1, alpha: 1))
    precondition(controller.panel === panel && controller.resultView!.value.hex == "#0040FF")
    controller.resultView!.hexButton.performClick(nil)
    precondition(copied.last == "#0040FF", "Copy buttons must follow the latest sample")
    controller.pick(); controller.close(); pending.removeFirst()(orange)
    precondition(controller.panel == nil && !controller.isSampling, "A late sampler callback must not reopen a closed tool")
    controller.pick(); pending.removeFirst()(.white)
    controller.resultView!.closeButton.performClick(nil)
    precondition(controller.panel == nil && controller.resultView == nil)

    controller.toggle(); pending.removeFirst()(orange)
    precondition(controller.panel?.isVisible == true)
    controller.toggle()
    precondition(controller.panel == nil && controller.resultView == nil, "Clicking the launcher again must close the result")
    controller.toggle()
    precondition(controller.isSampling)
    controller.toggle(); pending.removeFirst()(.white)
    precondition(!controller.isSampling && controller.panel == nil, "A cancelled pending request must not reopen the tool")

    let directory = URL(fileURLWithPath: "/private/tmp/codex-color-picker-previews")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for theme in [NSAppearance.Name.aqua, .darkAqua] {
        let view = ColorPickerResultView(value: value)
        let appearance = NSAppearance(named: theme)!
        view.appearance = appearance
        let host = NSView(frame: view.frame); host.addSubview(view)
        view.layoutSubtreeIfNeeded()
        for child in view.subviews { precondition(view.bounds.contains(child.frame)) }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 560, pixelsHigh: 432, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = view.bounds.size
        appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
        try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(theme == .aqua ? "light.png" : "dark.png"))
    }
    print("Passed: sRGB conversion, HEX/RGB formatting, clipping, sampler reentry/cancellation, copying, resampling and window lifecycle. Previews: \(directory.path)")
}
