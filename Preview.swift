import AppKit
import QuartzCore

func renderQuotaPreviews(to directory: URL) throws {
    checkPerimeterParticles()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let now = Date()
    func window(_ used: Double, minutes: Int = 10080, reset: TimeInterval = 86400 * 3 + 3600 * 4) -> QuotaWindow {
        QuotaWindow(["usedPercent": used, "windowDurationMins": minutes, "resetsAt": now.addingTimeInterval(reset).timeIntervalSince1970])!
    }
    let states: [(String, QuotaDisplayState)] = [
        ("normal", QuotaDisplayState(windows: [window(64)], lastUpdated: now)),
        ("dual", QuotaDisplayState(windows: [window(13, minutes: 300, reset: 3600 * 2), window(76)], lastUpdated: now)),
        ("low", QuotaDisplayState(windows: [window(94)], lastUpdated: now)),
        ("empty", QuotaDisplayState(windows: [window(100, reset: -10)], lastUpdated: now)),
        ("full", QuotaDisplayState(windows: [window(0)], lastUpdated: now)),
        ("loading", QuotaDisplayState(refreshing: true)),
        ("offline", QuotaDisplayState(windows: [window(64)], lastUpdated: now.addingTimeInterval(-180), error: "查询超时，保留上次数据；稍后自动重试。")),
        ("login", QuotaDisplayState(error: "请在 Codex 中登录后，再点刷新。")),
        ("update", QuotaDisplayState(windows: [window(64)], lastUpdated: now, availableVersion: "1.0.1")),
        ("refreshing", QuotaDisplayState(windows: [window(64)], lastUpdated: now, refreshing: true))
    ]
    var checked = 0
    for theme in [NSAppearance.Name.aqua, .darkAqua] {
        let appearance = NSAppearance(named: theme)!
        for (name, baseState) in states {
            var state = baseState
            if name != "loading" {
                state.tokenUsage = DailyTokenUsage(day: DateInterval(start: now, duration: 86400), total: 4_196_906)
                state.codeActivity = CodeActivitySnapshot(date: now, timeZone: displayTimeZone, projectCount: 11, repositories: [
                    CodeRepositoryActivity(path: "/Projects/example", projects: ["Example"], committed: CodeLineCounts(added: 102, modified: 13, deleted: 16), uncommitted: CodeLineCounts(added: name == "full" ? 1234567 : 528, modified: 109, deleted: 89))
                ])
            }
            if name == "offline" { state.codeActivityError = "Could not refresh projects" }
            let plans = ["normal": "plus", "dual": "pro", "low": "free", "empty": "go", "full": "enterprise", "update": "business", "refreshing": "future_long_membership_plan"]
            state.planType = plans[name]
            state.benefitReset = now.addingTimeInterval(86400 * 6 + 3600 * 20)
            state.benefitResetConfidence = 0.29
            state.benefitResetReason = usesEnglish ? "No official notice; estimated from recent reset intervals and capacity pressure." : "无明确预告；基于近期重置间隔、窄范围补发及容量压力推测。"
            let view = HoverSurface(frame: NSRect(x: 0, y: 0, width: 280, height: 216))
            view.expanded = true
            view.update(state: state, target: nil, refresh: nil, pin: nil, more: nil, hide: nil)
            if name == "dual" {
                let preferredSize = view.card.frame.size
                let contentBounds = view.card.bounds
                let availableSize = NSSize(width: 300, height: 500)
                precondition(preferredSize.width > contentBounds.width && preferredSize.height > contentBounds.height)
                view.card.fit(to: availableSize)
                precondition(view.card.frame.width <= availableSize.width && view.card.frame.height <= availableSize.height)
                let fittedBounds = view.card.bounds
                precondition(abs(fittedBounds.width - contentBounds.width) < 0.01 && abs(fittedBounds.height - contentBounds.height) < 0.01,
                             "Fitting the panel must preserve its content layout")
                view.card.fit(to: NSSize(width: 1000, height: 1000))
                precondition(view.card.frame.size == preferredSize)
            }
            view.setFrameSize(view.card.frame.size)
            let host = NSView(frame: view.frame)
            host.addSubview(view)
            view.appearance = appearance
            view.layoutSubtreeIfNeeded()
            for subview in view.card.subviews {
                precondition(view.card.bounds.contains(subview.frame), "Out of bounds: \(name), \(subview)")
                if let field = subview as? NSTextField, field.maximumNumberOfLines != 2 {
                    let textWidth = (field.stringValue as NSString).size(withAttributes: [.font: field.font!]).width
                    precondition(textWidth <= field.frame.width - 2, "Text clipped: \(name), \(field.stringValue), \(textWidth) > \(field.frame.width)")
                }
            }
            precondition(view.card.refreshButton.isEnabled != state.refreshing)
            let quit = view.card.quitButton!
            let notepad = view.card.notepadButton!
            let ruler = view.card.rulerButton!
            let picker = view.card.colorPickerButton!
            let calendar = view.card.calendarButton!
            let tools = [quit, notepad, ruler, picker, calendar]
            let fields = view.card.subviews.compactMap { $0 as? NSTextField }
            let toolsTitle = fields.first { $0.stringValue == tr("辅助工具", "Utilities") }!
            let freshness = fields.first { $0.stringValue == state.freshness }!
            precondition(quit.frame.minY == toolsTitle.frame.maxY + 16, "Tools must sit below their title")
            precondition(quit.frame.minX == 20 && calendar.frame.maxX == 260, "Tools must align with both content edges")
            let gap = notepad.frame.minX - quit.frame.maxX
            precondition(gap > 0)
            for (left, right) in zip(tools, tools.dropFirst()) {
                precondition(right.frame.minX == left.frame.maxX + gap && right.frame.minY == left.frame.minY)
            }
            precondition(freshness.frame.minY == quit.frame.maxY + 16 + 13, "Utilities must precede the update status with 16pt bottom padding")
            var activated: NSButton?
            view.card.onQuit = { activated = quit }
            view.card.onOpenNotepad = { activated = notepad }
            view.card.onOpenRuler = { activated = ruler }
            view.card.onOpenColorPicker = { activated = picker }
            view.card.onOpenCalendar = { activated = calendar }
            for button in tools {
                precondition(button.title.isEmpty)
                precondition(view.hitTest(button.convert(NSPoint(x: 18, y: 18), to: host)) === button)
                button.performClick(nil)
                precondition(activated === button, "Each icon must activate its matching action")
            }
            precondition((view.card.updateButton != nil) == (state.availableVersion != nil))
            if view.card.updateButton != nil {
                let versionLabel = view.card.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue.contains("v1.0.1") }!
                precondition(versionLabel.frame.minX == 20, "Update row must align with the left content edge")
                let freshness = view.card.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == state.freshness }!
                let updateGap = versionLabel.frame.minY - freshness.frame.maxY
                precondition(updateGap > 0 && updateGap <= 8, "Update row must sit closely below freshness")
            }
            let eye = view.card.reasonButton!
            for point in [NSPoint(x: 1, y: 1), NSPoint(x: 12, y: 12), NSPoint(x: 23, y: 23)] {
                precondition(view.card.button(at: eye.convert(point, to: view.card)) === eye, "Eye button must capture its full area")
                precondition(view.hitTest(eye.convert(point, to: host)) === eye, "Eye button must not start dragging")
            }
            var opened = false
            view.card.onShowReason = { _ in opened = true }
            eye.performClick(nil)
            precondition(opened, "Eye click must open the reason")
            precondition(!view.card.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains(state.benefitResetReason!) }, "Reason must stay hidden on the card")
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * 2, pixelsHigh: Int(view.bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = view.bounds.size
            appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
            let data = rep.representation(using: .png, properties: [:])!
            let filename = "\(theme == .aqua ? "light" : "dark")-\(name).png"
            try data.write(to: directory.appendingPathComponent(filename))
            checked += 1
            if name == "normal" {
                let event = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
                view.card.openSourceButton.mouseEntered(with: event)
                appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
                try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("link-hover-" + filename))
                view.card.openSourceButton.mouseExited(with: event)
                checked += 1
                for tool in tools { tool.mouseEntered(with: event) }
                appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
                try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("utilities-hover-" + filename))
                for tool in tools { tool.mouseExited(with: event) }
                checked += 1
            }
            if name == "normal", CommandLine.arguments.contains("--preview-motion") {
                let event = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
                eye.mouseEntered(with: event)
                for frame in 0..<24 {
                    if frame == 12 { eye.performClick(nil) }
                    RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 15.0))
                    appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
                    let motionName = String(format: "%@-eye-motion-%02d.png", theme == .aqua ? "light" : "dark", frame)
                    try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(motionName))
                }
                eye.mouseExited(with: event)
            }
            view.expanded = false
            view.update(state: state, target: nil, refresh: nil, pin: nil, more: nil, hide: nil)
            view.setFrameSize(view.capsule.frame.size)
            view.layoutSubtreeIfNeeded()
            let compact = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * 2, pixelsHigh: Int(view.bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            compact.size = view.bounds.size
            appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: compact) }
            try compact.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("capsule-" + filename))
            checked += 1
        }
    }
    let longReason = String(repeating: "A detailed forecast reason. 预测理由详情。\n", count: 100)
    let reasonController = ForecastReasonController(reason: longReason)
    precondition(reasonController.reasonText.string == longReason)
    precondition(reasonController.preferredContentSize.height <= 308)
    precondition(reasonController.reasonText.enclosingScrollView?.hasVerticalScroller == true)
    print("Rendered \(checked) previews; bounds, single-line text widths and refresh-button states passed.")
}

private func checkPerimeterParticles() {
    let particles = QuotaPerimeterParticles()
    let compact = CGRect(x: 0, y: 0, width: 65, height: QuotaCapsuleView.height)
    let widerCapsule = CGRect(x: 0, y: 0, width: 105, height: QuotaCapsuleView.height)
    func orbits() -> [CAKeyframeAnimation] {
        (particles.layer.sublayers ?? []).compactMap { $0.animation(forKey: "orbit") as? CAKeyframeAnimation }
    }
    func neonAnimations() -> [CAAnimationGroup] {
        (particles.layer.sublayers ?? []).compactMap { $0.animation(forKey: "neon") as? CAAnimationGroup }
    }

    particles.update(in: compact, isDark: true, reduceMotion: false)
    let compactOrbits = orbits()
    let compactNeon = neonAnimations()
    precondition(!particles.layer.isHidden && compactOrbits.count == 9)
    precondition(compactOrbits.allSatisfy {
        guard let path = $0.path else { return false }
        return compact.contains(path.boundingBoxOfPath) && $0.calculationMode == .paced && $0.repeatCount == .infinity
    })
    precondition(compactNeon.count == 9 && compactNeon.allSatisfy {
        let tints = ($0.animations ?? []).compactMap { $0 as? CAKeyframeAnimation }
        return $0.repeatCount == .infinity && tints.compactMap(\.keyPath) == ["backgroundColor", "shadowColor"]
            && tints.allSatisfy { $0.calculationMode == .linear && $0.values?.count == 6 }
    })
    particles.update(in: compact, isDark: true, reduceMotion: false)
    precondition(orbits().map(\.beginTime) == compactOrbits.map(\.beginTime), "Refresh must keep the orbit phases")
    precondition(neonAnimations().map(\.beginTime) == compactNeon.map(\.beginTime), "Refresh must keep the neon phases")

    particles.update(in: widerCapsule, isDark: false, reduceMotion: false)
    precondition(orbits().first?.path?.boundingBoxOfPath.width ?? 0 > compact.width)

    particles.update(in: widerCapsule, isDark: false, reduceMotion: true)
    precondition(orbits().isEmpty && neonAnimations().isEmpty)
    precondition(particles.layer.sublayers?.filter { !$0.isHidden }.count == 3)
    particles.stop()
    precondition(particles.layer.isHidden && orbits().isEmpty)
}

func checkHiddenPerimeterParticles(in surface: HoverSurface) {
    let dots = surface.perimeterParticles.layer.sublayers ?? []
    precondition(!dots.isEmpty && dots.allSatisfy { $0.isHidden && ($0.animationKeys() ?? []).isEmpty },
                 "An expanded panel must hide the particles and stop their animations")
}

func checkVisiblePerimeterParticles(in surface: HoverSurface) {
    surface.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    let overlay = surface.perimeterParticles.layer
    guard overlay.superlayer != nil, !overlay.isHidden, let dot = overlay.sublayers?.first else {
        preconditionFailure("A visible capsule must show perimeter particles")
    }
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    guard let first = dot.presentation(), let firstColor = first.backgroundColor, let firstGlow = first.shadowColor else {
        preconditionFailure("A visible particle must have a rendered color and position")
    }
    let firstPosition = first.position
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    guard let current = dot.presentation(), let currentColor = current.backgroundColor, let currentGlow = current.shadowColor else {
        preconditionFailure("The particle must stay visible during its orbit")
    }
    precondition(current.position != firstPosition, "The rendered particle must move around the capsule")
    precondition(currentColor != firstColor && currentGlow != firstGlow, "The dot and its glow must change color")
}
