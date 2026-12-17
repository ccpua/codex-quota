import AppKit

private final class NotepadWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // The accessory app has no Edit menu to dispatch these shortcuts.
        guard let editor = firstResponder as? NotepadTextView else { return super.performKeyEquivalent(with: event) }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (event.charactersIgnoringModifiers?.lowercased(), modifiers) {
        case ("a", .command): editor.selectAll(nil)
        case ("c", .command): editor.copy(nil)
        case ("x", .command): editor.cut(nil)
        case ("v", .command): editor.paste(nil)
        case ("z", .command): editor.undoManager?.undo()
        case ("z", [.command, .shift]): editor.undoManager?.redo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

private final class NotepadTitlebarView: NSView {
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        guard let button = subviews.first else { return }
        // SF Symbols are drawn slightly below the center of a borderless button.
        button.frame.origin.y = bounds.midY - button.frame.height / 2 + 1
    }
}

private func notepadContentRange(in text: NSString, within range: NSRange) -> NSRange? {
    guard range.length > 0 else { return nil }
    let content = CharacterSet.whitespacesAndNewlines.inverted
    let first = text.rangeOfCharacter(from: content, range: range)
    guard first.location != NSNotFound else { return nil }
    let last = text.rangeOfCharacter(from: content, options: .backwards, range: range)
    return NSRange(location: first.location, length: NSMaxRange(last) - first.location)
}

private final class NotepadLayoutManager: NSLayoutManager {
    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>, count rectCount: Int,
                                          forCharacterRange selection: NSRange, color: NSColor) {
        let selectionColors: [NSColor] = [.selectedTextBackgroundColor, .unemphasizedSelectedTextBackgroundColor,
                                          .selectedContentBackgroundColor, .unemphasizedSelectedContentBackgroundColor]
        guard selectionColors.contains(color),
              let textContainer = textContainers.first, let editor = textContainer.textView,
              selection.location != NSNotFound, selection.length > 0 else {
            super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: selection, color: color)
            return
        }
        // Keep AppKit's editing selection and limit its highlight to visible text on each row.
        let text = editor.string as NSString
        let origin = editor.textContainerOrigin
        let selectedGlyphs = glyphRange(forCharacterRange: selection, actualCharacterRange: nil)
        enumerateLineFragments(forGlyphRange: selectedGlyphs) { _, _, _, lineGlyphs, _ in
            let line = self.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)
            let portion = NSIntersectionRange(selection, line)
            guard let content = notepadContentRange(in: text, within: portion) else { return }
            let glyphs = self.glyphRange(forCharacterRange: content, actualCharacterRange: nil)
            self.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                         in: textContainer) { bounds, _ in
                bounds.offsetBy(dx: origin.x, dy: origin.y).fill()
            }
        }
    }
}

private final class NotepadTextView: NSTextView {
    var clipboard = NSPasteboard.general
    var onDropImages: (([URL], NSRange) -> Bool)?

    private func droppedImages(_ sender: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        return urls.filter { url in
            (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .image) == true
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if isEditable && !droppedImages(sender).isEmpty { return .copy }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if isEditable && !droppedImages(sender).isEmpty { return .copy }
        return super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if isEditable && !droppedImages(sender).isEmpty { return true }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let images = droppedImages(sender)
        guard isEditable && !images.isEmpty else { return super.performDragOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        let range = NSRange(location: characterIndexForInsertion(at: point), length: 0)
        return onDropImages?(images, range) ?? false
    }

    override func copy(_ sender: Any?) {
        let text = string as NSString
        let contents = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }.map { range in
            text.substring(with: range).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        }.joined(separator: "\n")
        guard !contents.trimmingCharacters(in: .newlines).isEmpty else { return }
        clipboard.clearContents()
        clipboard.setString(contents, forType: .string)
    }

    override func mouseDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.shift, .control, .option, .command])
        guard (event.clickCount == 2 || event.clickCount == 3), modifiers.isEmpty,
              let layoutManager, let textContainer else {
            super.mouseDown(with: event)
            return
        }

        let point = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let containerPoint = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
        var selection = NSRange(location: characterIndexForInsertion(at: point), length: 0)
        if glyph < layoutManager.numberOfGlyphs {
            var lineGlyphs = NSRange()
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &lineGlyphs)
            if containerPoint.y >= line.minY && containerPoint.y < line.maxY {
                let lineCharacters = layoutManager.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)
                selection = notepadContentRange(in: string as NSString, within: lineCharacters) ?? selection
            }
        }

        window?.makeFirstResponder(self)
        setSelectedRange(selection, affinity: .upstream, stillSelecting: false)
        if event.clickCount == 2 { copy(nil) }
    }
}

final class NotepadController: NSObject, NSWindowDelegate, NSSplitViewDelegate, NSTextViewDelegate {
    private static let editorWidth: CGFloat = 760
    private static let minimumPaneWidth: CGFloat = 220
    private var fileURL: URL
    private let clipboard: NSPasteboard
    private(set) var window: NSWindow?
    private var editor: NotepadTextView?
    private var editorScroll: NSScrollView?
    private var preview: NotepadPreview?
    private var split: NSSplitView?
    private var modeButton: NSButton?
    private var previewFrame: NSRect?
    private var editSize: NSSize?
    private var savedText = ""
    private var pendingSave: DispatchWorkItem?

    init(fileURL: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Codex Quota", isDirectory: true).appendingPathComponent("Notepad.md"),
         clipboard: NSPasteboard = .general) {
        self.fileURL = fileURL
        self.clipboard = clipboard
    }

    func show() {
        if window == nil {
            do {
                savedText = try loadNote()
                try makeWindow()
            } catch {
                showError(error, message: tr("无法打开 Markdown 记事本", "Couldn’t open Markdown Notepad"))
                return
            }
        }

        guard let window else { return }
        let reopening = !window.isVisible && !window.isMiniaturized
        if reopening { setEditing(false) }
        updateTitle()
        if window.isMiniaturized { window.deminiaturize(nil) }
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() throws {
        let window = NotepadWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 320),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.delegate = self

        let split = NSSplitView(frame: window.contentView?.bounds ?? .zero)
        split.isVertical = true
        split.dividerStyle = .thin
        split.delegate = self
        split.autoresizingMask = [.width, .height]
        let preview = try NotepadPreview(attachments: attachmentsDirectory)
        preview.markdown = savedText
        preview.view.frame = split.bounds
        split.addArrangedSubview(preview.view)
        window.contentView = split

        let scroll = NSScrollView(frame: split.bounds)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let editor = NotepadTextView(usingTextLayoutManager: false)
        editor.clipboard = clipboard
        editor.textContainer?.replaceLayoutManager(NotepadLayoutManager())
        editor.frame.size = scroll.contentSize
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.textContainerInset = NSSize(width: 16, height: 16)
        editor.string = savedText
        editor.delegate = self
        editor.registerForDraggedTypes(editor.registeredDraggedTypes + [.fileURL])
        editor.onDropImages = { [weak self] urls, range in
            self?.insertImages(urls, at: range) ?? false
        }
        scroll.documentView = editor

        let button = NSButton(title: "", target: self, action: #selector(toggleMode))
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = .secondaryLabelColor
        button.frame = NSRect(x: 0, y: 2, width: 28, height: 26)
        let accessory = NSTitlebarAccessoryViewController()
        // The glyph sits about 6 points inside the hit area, leaving 16 points of visible trailing space.
        accessory.view = NotepadTitlebarView(frame: NSRect(x: 0, y: 0, width: button.frame.width + 10, height: 28))
        accessory.view.addSubview(button)
        accessory.layoutAttribute = .right
        window.addTitlebarAccessoryViewController(accessory)
        window.center()

        self.window = window
        self.editor = editor
        editorScroll = scroll
        self.preview = preview
        self.split = split
        modeButton = button
    }

    @objc private func toggleMode() {
        setEditing(editorScroll?.superview == nil)
    }

    private func setEditing(_ editing: Bool) {
        guard let window, let split, let editorScroll else { return }
        let frame = window.frame
        window.contentMinSize = NSSize(width: editing ? 2 * Self.minimumPaneWidth + 1 : 280, height: 180)
        guard editing != (editorScroll.superview != nil) else { return }
        if editing {
            previewFrame = frame
            let size = editSize ?? NSSize(width: max(Self.editorWidth, frame.width), height: frame.height)
            let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame
            let width = min(size.width, visible.width)
            let height = min(size.height, visible.height)
            let x = min(max(frame.midX - width / 2, visible.minX), visible.maxX - width)
            let y = min(max(frame.maxY - height, visible.minY), visible.maxY - height)
            window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
            split.insertArrangedSubview(editorScroll, at: 0)
            split.adjustSubviews()
            split.setPosition(split.bounds.midX, ofDividerAt: 0)
            window.initialFirstResponder = editor
            window.makeFirstResponder(editor)
        } else {
            editSize = frame.size
            window.makeFirstResponder(nil)
            window.initialFirstResponder = nil
            editorScroll.removeFromSuperview()
            if let previewFrame {
                window.setFrame(previewFrame, display: true)
                if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(previewFrame) }) { window.center() }
            }
            preview?.view.frame = split.bounds
        }
        updateModeButton()
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat,
                   ofSubviewAt dividerIndex: Int) -> CGFloat {
        proposedMinimumPosition + Self.minimumPaneWidth
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat,
                   ofSubviewAt dividerIndex: Int) -> CGFloat {
        proposedMaximumPosition - Self.minimumPaneWidth
    }

    func textDidChange(_ notification: Notification) {
        preview?.markdown = editor?.string ?? ""
        window?.isDocumentEdited = editor?.string != savedText
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in try? self?.save() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { finishEditing() }

    func finishEditing() -> Bool {
        do {
            try save()
            return true
        } catch {
            showError(error, message: tr("无法保存记事本", "Couldn’t save Notepad"))
            return false
        }
    }

    func updateTitle() {
        window?.title = tr("Markdown 记事本", "Markdown Notepad")
        updateModeButton()
        editor?.setAccessibilityLabel(tr("Markdown 源文本", "Markdown Source"))
        preview?.view.setAccessibilityLabel(tr("Markdown 预览", "Markdown Preview"))
    }

    private func updateModeButton() {
        guard let modeButton else { return }
        let editing = editorScroll?.superview != nil
        let hint = editing ? tr("切换到预览模式", "Switch to Preview Mode") : tr("切换到编辑模式", "Switch to Edit Mode")
        modeButton.image = NSImage(systemSymbolName: editing ? "eye" : "square.and.pencil", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: editing ? 12 : 14, weight: .regular))
        modeButton.toolTip = hint
        modeButton.setAccessibilityLabel(hint)
    }

    private func loadNote() throws -> String {
        // Keep writing to the newest existing note, preserving the other version if both exist.
        let alternateExtension = fileURL.pathExtension == "md" ? "txt" : "md"
        let alternateURL = fileURL.deletingPathExtension().appendingPathExtension(alternateExtension)
        let currentDate = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let alternateDate = (try? alternateURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
           alternateDate > (currentDate ?? .distantPast) {
            fileURL = alternateURL
        }
        do {
            return try String(contentsOf: fileURL, encoding: .utf8)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return ""
        }
    }

    private var attachmentsDirectory: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("Notepad Images", isDirectory: true)
    }

    private func insertImages(_ urls: [URL], at range: NSRange) -> Bool {
        guard !urls.isEmpty, let editor, editor.window != nil else { return false }
        var attachments: [URL] = []
        do {
            try FileManager.default.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)
            for url in urls {
                attachments.append(try NotepadImages.importImage(url, into: attachmentsDirectory))
            }
        } catch {
            for url in attachments { try? FileManager.default.removeItem(at: url) }
            showError(error, message: tr("无法添加图片", "Couldn’t Add Image"))
            return false
        }
        let markdown = zip(urls, attachments).map { original, attachment in
            let name = original.deletingPathExtension().lastPathComponent
                .components(separatedBy: .newlines).joined(separator: " ")
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "[", with: "\\[")
                .replacingOccurrences(of: "]", with: "\\]")
            return "![\(name)](Notepad%20Images/\(attachment.lastPathComponent))"
        }.joined(separator: "\n")
        window?.makeFirstResponder(editor)
        editor.insertText(markdown, replacementRange: range)
        return true
    }

    private func save() throws {
        pendingSave?.cancel()
        pendingSave = nil
        guard let text = editor?.string, text != savedText else { return }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: fileURL, atomically: true, encoding: .utf8)
        savedText = text
        window?.isDocumentEdited = false
    }

    private func showError(_ error: Error, message: String) {
        let alert = NSAlert(error: error)
        alert.messageText = message
        alert.runModal()
    }
}
